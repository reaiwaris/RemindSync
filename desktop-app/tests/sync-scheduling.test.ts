// @vitest-environment node
/**
 * 同步节奏：只在「数据变了」时同步，没有定时轮询。
 *
 * 用户的原话是「一定要避免网盘被限流，重要数据不及时传输可不行……电脑也是
 * 增删改数据的时候同步才对」。这一组测试盯的就是那几条承诺：
 *
 *  1. 没有改动时反复 focus / blur 不产生任何请求；
 *  2. 改一条任务后，30 秒防抖窗口里恰好一轮同步（连点几下不会打出一串）；
 *  3. 503 冷却期里自动触发（改动、焦点）不发请求；
 *  4. 快照维护只在「这一轮确实有新的 oplog」之后判断一次。
 *
 * 用 node 环境（不是 jsdom）：libsodium 的 `crypto_auth` 对 jsdom 那种跨 realm
 * 的 Uint8Array 会报 unsupported input type，而这条链路上 `fileNameFor` 每次同步
 * 都要走一遍。窗口事件用一个最小 EventTarget 顶上——同步引擎要的只有
 * `addEventListener` / `removeEventListener` / `visibilityState`。
 */

import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { MemoryStore, MetaKey, mergeOps } from '../src/core/db';
import { SyncEngine, QUICK_CHECK_INTERVAL_MS, RATE_LIMIT_COOLDOWN_MS, pushVault } from '../src/core/sync';
import { KDF_TEST, createVault, deriveSubkeys } from '../src/core/crypto';
import { buildOp, createTaskEntries, firstKey, taskDocId } from '../src/core/crdt';
import { HlcClock } from '../src/core/hlc';
import { startMockWebdav } from './mock-webdav';
import type { MockWebdav } from './mock-webdav';
import type { Manifest, SyncState, Vault, WebdavConfig } from '../src/core/types';
import type { Subkeys } from '../src/core/crypto';

/**
 * 最小窗口环境：同步引擎只在 start() 里挂 focus / online / visibilitychange。
 * node 没有 window，装一个 EventTarget 就能把「真实事件」这条路也测到。
 */
const windowTarget = new EventTarget();
const documentTarget = Object.assign(new EventTarget(), { visibilityState: 'visible' });
(globalThis as unknown as { window: EventTarget }).window = windowTarget;
(globalThis as unknown as { document: EventTarget & { visibilityState: string } }).document = documentTarget;

let mock: MockWebdav;
let vault: Vault;
let keys: Subkeys;
let rootCounter = 0;
const running: SyncEngine[] = [];

beforeAll(async () => {
  mock = await startMockWebdav();
  const created = await createVault('passphrase-for-scheduling-tests', 'test', KDF_TEST);
  vault = created.vault;
  keys = await deriveSubkeys(created.masterKey);
});

afterAll(async () => {
  await mock.close();
});

afterEach(() => {
  for (const engine of running.splice(0)) engine.stop();
  mock.forceStatus = null;
  documentTarget.visibilityState = 'visible';
  vi.useRealTimers();
});

function nextRoot(): string {
  rootCounter += 1;
  return `rs-schedule-${rootCounter}`;
}

function config(root: string): WebdavConfig {
  return { url: mock.url, username: '', password: '', root, mode: 'direct' };
}

/**
 * 一块**已经存在密钥**的网盘目录。
 *
 * 电脑端从 1.3.89 起不再自己创建 `vault.bin`（那是手机的职责），所以测试里
 * 必须先模拟「手机已经建好并同步过一次」，否则引擎会正确地报
 * `sync.vault_missing` 而不是开始同步。
 */
async function seededConfig(root: string): Promise<WebdavConfig> {
  const cfg = config(root);
  await pushVault(cfg, vault, fetch);
  return cfg;
}

interface Device {
  engine: SyncEngine;
  store: MemoryStore;
}

function makeDevice(
  states: SyncState[] = [],
  quickCheckEnabled?: () => boolean,
  fetchImpl: typeof fetch = fetch,
): Device {
  const store = new MemoryStore();
  const clock = new HlcClock({ deviceId: 'aaaaaaaaaaaaaaaa', physicalNow: () => Date.now() });
  const engine = new SyncEngine({
    store,
    getConfig: () => deviceConfig,
    getKeys: () => keys,
    getVault: () => vault,
    deviceId: 'aaaaaaaaaaaaaaaa',
    deviceName: 'scheduler-test',
    fetchImpl,
    quickCheckEnabled,
    callbacks: {
      onState: (state) => states.push(state),
      onObserveHlc: (hlc) => clock.observe(hlc),
    },
  });
  running.push(engine);
  return { engine, store };
}

/** 每个测试自己的同步根；`makeDevice` 之前设置。 */
let deviceConfig: WebdavConfig = { url: '', username: '', password: '', root: 'unset', mode: 'direct' };

async function createTask(store: MemoryStore, title: string): Promise<string> {
  const clock = new HlcClock({ deviceId: 'aaaaaaaaaaaaaaaa', physicalNow: () => Date.now() });
  const id = `task-${title.replace(/\s+/g, '-')}`;
  const op = buildOp(
    { deviceId: 'aaaaaaaaaaaaaaaa', clock },
    taskDocId(id),
    'create',
    createTaskEntries({ id, listId: 'list-1', title, order: firstKey(), createdAt: Date.now() }),
  );
  await mergeOps(store, [op]);
  await store.outboxPut([op]);
  return id;
}

async function sleep(ms: number): Promise<void> {
  await new Promise((resolve) => setTimeout(resolve, ms));
}

async function waitFor(check: () => boolean | Promise<boolean>, timeoutMs = 5000): Promise<void> {
  const started = Date.now();
  while (!(await check())) {
    if (Date.now() - started > timeoutMs) throw new Error('timed out waiting for sync');
    await sleep(10);
  }
}

/**
 * 「跑了一轮」的计数：一次 run 会发好几次状态（checking / downloading /
 * uploading），它们的状态都是 `syncing`，所以只数**进入** syncing 的那一次。
 */
function runs(states: SyncState[]): number {
  let count = 0;
  for (let index = 0; index < states.length; index += 1) {
    if (states[index].status === 'syncing' && states[index - 1]?.status !== 'syncing') count += 1;
  }
  return count;
}

describe('事件驱动的同步节奏', () => {
  it('没有改动时，反复 focus / blur 不产生任何请求', async () => {
    deviceConfig = await seededConfig(nextRoot());
    const { engine } = makeDevice();
    await engine.start(); // 从没同步过 → 启动这一轮会联网
    expect(engine.getState().status).toBe('synced');

    const before = mock.requestCount.total;
    expect(before).toBeGreaterThan(0);

    // 用户来回切窗口：不应该有任何请求（距上次成功同步还不到 30 分钟）。
    for (let index = 0; index < 6; index += 1) {
      window.dispatchEvent(new Event('blur'));
      window.dispatchEvent(new Event('focus'));
      await sleep(10);
    }
    await engine.syncIfNeeded('focus');
    expect(mock.requestCount.total).toBe(before);
    expect(engine.getState().pendingCount).toBe(0);
  });

  it('距上次成功同步超过 30 分钟，启动时补一轮（仍然不是定时器）', async () => {
    deviceConfig = await seededConfig(nextRoot());
    const { engine, store } = makeDevice();
    // 上次成功是 31 分钟前：旧的 lastSyncedAt 存在 meta 里，模拟一台刚打开的电脑。
    await store.setMeta(MetaKey.lastSyncedAt, Date.now() - 31 * 60_000);

    const before = mock.requestCount.total;
    await engine.start();
    expect(mock.requestCount.total).toBeGreaterThan(before);
    expect(engine.getState().lastSyncedAt).toBeGreaterThan(Date.now() - 60_000);
  });

  it('30 秒防抖：连着改三下只排一轮，29 秒内不发请求', async () => {
    vi.useFakeTimers();
    deviceConfig = await seededConfig(nextRoot());
    const { engine } = makeDevice();
    const run = vi.fn(async () => engine.getState());
    (engine as unknown as { syncNow: typeof run }).syncNow = run;

    engine.schedule();
    engine.schedule();
    engine.schedule();

    await vi.advanceTimersByTimeAsync(29_000);
    expect(run).not.toHaveBeenCalled();

    await vi.advanceTimersByTimeAsync(1_100);
    expect(run).toHaveBeenCalledTimes(1);
  });

  it('改一条任务：一轮同步推上去，然后安静下来', async () => {
    deviceConfig = await seededConfig(nextRoot());
    const states: SyncState[] = [];
    const { engine, store } = makeDevice(states);
    await engine.start();

    await createTask(store, 'one edited task');
    const beforeRuns = runs(states);

    // 用一个很短的防抖代替真实 30 秒（逻辑同一条路径：schedule → 一轮）。
    engine.schedule(0);
    await waitFor(() => runs(states) > beforeRuns);
    await waitFor(() => engine.getState().status === 'synced');

    expect(runs(states)).toBe(beforeRuns + 1);
    expect(await store.outboxAll()).toHaveLength(0);

    // 再等一会儿：没有新的改动就不会有第二轮。
    const afterRuns = runs(states);
    await sleep(120);
    expect(runs(states)).toBe(afterRuns);
  });

  it('503 冷却期内，改动和焦点都不发请求', async () => {
    deviceConfig = await seededConfig(nextRoot());
    const { engine, store } = makeDevice();
    await engine.start();

    mock.forceStatus = 503;
    try {
      await engine.syncNow('test');
    } finally {
      mock.forceStatus = null;
    }
    expect(engine.getState().status).toBe('error');
    expect(engine.getState().nextRetryAt ?? 0).toBeGreaterThan(Date.now() + RATE_LIMIT_COOLDOWN_MS - 60_000);

    const before = mock.requestCount.total;
    await createTask(store, 'queued during cooldown');
    engine.schedule(10);
    await sleep(120);
    window.dispatchEvent(new Event('focus'));
    await sleep(120);
    await engine.syncIfNeeded('focus');
    await sleep(50);

    // 一个请求都没有：冷却期里连「改了一条任务」也要等冷却结束那一次补跑。
    expect(mock.requestCount.total).toBe(before);
    expect(engine.getState().pendingCount).toBe(1);
  });

  it('快照维护只在有新的 oplog 之后判断，不会空转重复触发', async () => {
    deviceConfig = await seededConfig(nextRoot());
    const { engine, store } = makeDevice();
    const maintain = vi.fn();
    const original = engine.maybeMaintain.bind(engine);
    engine.maybeMaintain = async (manifest: Manifest, subkeys: Subkeys) => {
      maintain();
      return original(manifest, subkeys);
    };

    await engine.start();
    expect(maintain).toHaveBeenCalledTimes(0);

    await createTask(store, 'first push');
    await engine.syncNow('test');
    expect(maintain).toHaveBeenCalledTimes(1);

    // 什么都没变：不再判断快照。
    await engine.syncNow('test');
    expect(maintain).toHaveBeenCalledTimes(1);

    await createTask(store, 'second push');
    await engine.syncNow('test');
    expect(maintain).toHaveBeenCalledTimes(2);
  });
});

/**
 * 「及时同步」：可见时每 8 分钟只 GET 一次 manifest.bin。
 *
 * 这一组测试不碰真实网络（除非明确要数请求）：用 fake timers 走计时器，
 * 把 quickCheck / syncNow 换成 spy，这样断言的是「什么时候发请求」而不是
 * 「网络多久返回」。
 */
describe('及时同步：8 分钟一次的轻量 manifest 检查', () => {
  it('可见时每 8 分钟检查一次；不可见不检查，回到前台恢复', async () => {
    vi.useFakeTimers();
    deviceConfig = await seededConfig(nextRoot());
    const { engine } = makeDevice();
    const noSync = vi.fn(async () => engine.getState());
    (engine as unknown as { syncIfNeeded: typeof noSync }).syncIfNeeded = noSync;
    const check = vi.fn(async () => false);
    (engine as unknown as { quickCheck: typeof check }).quickCheck = check;

    await engine.start();

    await vi.advanceTimersByTimeAsync(QUICK_CHECK_INTERVAL_MS - 1);
    expect(check).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(1);
    expect(check).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(QUICK_CHECK_INTERVAL_MS);
    expect(check).toHaveBeenCalledTimes(2);

    // 最小化 / 后台 / 锁屏：计时器停掉，时间再走也不检查。
    documentTarget.visibilityState = 'hidden';
    documentTarget.dispatchEvent(new Event('visibilitychange'));
    await vi.advanceTimersByTimeAsync(QUICK_CHECK_INTERVAL_MS * 3);
    expect(check).toHaveBeenCalledTimes(2);

    // 回到前台：重新开始 8 分钟计时。
    documentTarget.visibilityState = 'visible';
    documentTarget.dispatchEvent(new Event('visibilitychange'));
    await vi.advanceTimersByTimeAsync(QUICK_CHECK_INTERVAL_MS);
    expect(check).toHaveBeenCalledTimes(3);
  });

  it('manifest 没变化时只发 1 个请求，不跑完整同步', async () => {
    deviceConfig = await seededConfig(nextRoot());
    const calls: string[] = [];
    const countingFetch: typeof fetch = (input, init) => {
      calls.push(`${init?.method ?? 'GET'} ${String(input)}`);
      return fetch(input, init);
    };
    const { engine } = makeDevice([], undefined, countingFetch);
    await engine.start(); // 首轮完整同步会写一遍 manifest
    expect(engine.getState().status).toBe('synced');

    calls.length = 0;
    const changed = await engine.quickCheck();

    expect(changed).toBe(false);
    // 就一个 GET manifest.bin：没有 presence、PROPFIND、vault。
    expect(calls).toHaveLength(1);
    expect(calls[0]).toMatch(/^GET .*manifest\.bin$/);
    expect(engine.getState().status).toBe('synced');

    // stop() 之后再手动调也不会发请求（没有计时器残留）。
    engine.stop();
    calls.length = 0;
    expect(await engine.quickCheck()).toBe(false);
    expect(calls).toHaveLength(0);
  });

  it('发现远端版本变化才升级成完整同步', async () => {
    const root = nextRoot();
    deviceConfig = await seededConfig(root);
    const { engine, store } = makeDevice();
    await engine.start();

    // 第二台设备改了数据并推上去。
    const other = makeDevice();
    await other.engine.start();
    const id = await createTask(other.store, 'from the other device');
    await other.engine.syncNow('test');

    // 第一台：轻量检查发现 version 变了 → 跑完整同步 → 拉到那张任务。
    expect(await engine.quickCheck()).toBe(true);
    await waitFor(async () => (await store.allDocs()).some((doc) => doc.id === taskDocId(id)));
    await waitFor(() => engine.getState().status === 'synced');
  });

  it('503 冷却期里不检查 manifest', async () => {
    deviceConfig = await seededConfig(nextRoot());
    const { engine } = makeDevice();
    await engine.start();

    mock.forceStatus = 503;
    try {
      await engine.syncNow('test');
    } finally {
      mock.forceStatus = null;
    }
    expect(engine.getState().status).toBe('error');
    expect(engine.getState().nextRetryAt ?? 0).toBeGreaterThan(Date.now() + RATE_LIMIT_COOLDOWN_MS - 60_000);

    const before = mock.requestCount.total;
    expect(await engine.quickCheck()).toBe(false);
    expect(mock.requestCount.total).toBe(before);
  });

  it('开关关掉后完全不轮询', async () => {
    vi.useFakeTimers();
    deviceConfig = await seededConfig(nextRoot());
    const { engine } = makeDevice([], () => false);
    const noSync = vi.fn(async () => engine.getState());
    (engine as unknown as { syncIfNeeded: typeof noSync }).syncIfNeeded = noSync;
    const check = vi.fn(async () => false);
    (engine as unknown as { quickCheck: typeof check }).quickCheck = check;

    await engine.start();
    // start() 自己那一轮完整同步和这个开关无关；之后才是「纯事件驱动」。
    noSync.mockClear();
    engine.refreshQuickCheck();
    await vi.advanceTimersByTimeAsync(QUICK_CHECK_INTERVAL_MS * 6);

    expect(noSync).not.toHaveBeenCalled();
    expect(check).not.toHaveBeenCalled();
  });

  it('一轮完整同步结束后重置 8 分钟计时', async () => {
    vi.useFakeTimers();
    deviceConfig = await seededConfig(nextRoot());
    const { engine } = makeDevice();
    const noSync = vi.fn(async () => engine.getState());
    (engine as unknown as { syncIfNeeded: typeof noSync }).syncIfNeeded = noSync;
    const check = vi.fn(async () => false);
    (engine as unknown as { quickCheck: typeof check }).quickCheck = check;
    (engine as unknown as { runPass: () => Promise<{ bytes: number; ops: number }> }).runPass =
      vi.fn(async () => ({ bytes: 0, ops: 0 }));

    await engine.start();
    await vi.advanceTimersByTimeAsync(4 * 60_000);
    expect(check).not.toHaveBeenCalled();

    // 同步这一轮结束时把计时器清零：再等 4 分钟仍然不该查。
    await engine.syncNow('test');
    await vi.advanceTimersByTimeAsync(4 * 60_000);
    expect(check).not.toHaveBeenCalled();

    // 从上一次同步结束算满 8 分钟才查（已过 4 分钟，再补 5 分钟）。
    await vi.advanceTimersByTimeAsync(5 * 60_000);
    expect(check).toHaveBeenCalledTimes(1);
  });
});

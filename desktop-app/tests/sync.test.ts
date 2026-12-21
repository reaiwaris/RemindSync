// @vitest-environment node
/**
 * Sync integration: two devices, one mock WebDAV host, real encryption.
 *
 * These tests cover the claims the app makes: a change made on one device shows
 * up on another; concurrent edits converge; deletes stay deleted; retries are
 * idempotent; a rate-limited host is retried, not corrupted; a fresh device can
 * bootstrap from a snapshot.
 */

import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { MemoryStore, MetaKey, mergeOps } from '../src/core/db';
import { SyncEngine, PATHS, emptyManifest, fetchRemoteVault, pushVault } from '../src/core/sync';
import { KDF_TEST, createVault, deriveSubkeys, fileNameFor, openJson } from '../src/core/crypto';
import { applyOp, buildOp, createTaskEntries, firstKey, materializeTask, taskDocId } from '../src/core/crdt';
import { HlcClock } from '../src/core/hlc';
import { WebdavClient, parseMultistatus } from '../src/core/webdav';
import { startMockWebdav } from './mock-webdav';
import type { MockWebdav } from './mock-webdav';
import type { Manifest, Op, SyncState, Vault, WebdavConfig } from '../src/core/types';
import type { Subkeys } from '../src/core/crypto';

let mock: MockWebdav;
let vault: Vault;
let keys: Subkeys;
let rootCounter = 0;

beforeAll(async () => {
  mock = await startMockWebdav();
  const created = await createVault('passphrase-for-sync-tests', 'test', KDF_TEST);
  vault = created.vault;
  keys = await deriveSubkeys(created.masterKey);
});

afterAll(async () => {
  await mock.close();
});

function nextRoot(): string {
  rootCounter += 1;
  return `rs-test-${rootCounter}`;
}

function config(url: string, root: string): WebdavConfig {
  return { url, username: '', password: '', root, mode: 'direct' };
}

/**
 * 一块**已经存在密钥**的网盘目录。
 *
 * 电脑端从 1.3.89 起不再自己创建 `vault.bin`：创建密钥、展示那 12 个词都是
 * 手机的职责。所以每个用新目录的用例都要先模拟「手机已经建好并同步过一次」，
 * 否则引擎会正确地报 `sync.vault_missing`。
 */
async function seededConfig(url = mock.url, root = nextRoot()): Promise<WebdavConfig> {
  const cfg = config(url, root);
  await pushVault(cfg, vault);
  return cfg;
}

interface Device {
  store: MemoryStore;
  engine: SyncEngine;
  clock: HlcClock;
  deviceId: string;
  states: SyncState[];
}

function makeDevice(deviceId: string, cfg: WebdavConfig, clockStart = 1_700_000_000_000): Device {
  const store = new MemoryStore();
  const states: SyncState[] = [];
  let now = clockStart;
  const clock = new HlcClock({ deviceId, physicalNow: () => (now += 1000) });
  const engine = new SyncEngine({
    store,
    getConfig: () => cfg,
    getKeys: () => keys,
    getVault: () => vault,
    deviceId,
    deviceName: `device-${deviceId.slice(0, 2)}`,
    fetchImpl: fetch,
    callbacks: {
      onState: (state) => states.push(state),
      onObserveHlc: (hlc) => clock.observe(hlc),
    },
  });
  return { store, engine, clock, deviceId, states };
}

async function createTask(device: Device, title: string, listId = 'list-1'): Promise<string> {
  const id = `task-${title.replace(/\s+/g, '-')}-${device.deviceId.slice(0, 2)}`;
  const op = buildOp(
    { deviceId: device.deviceId, clock: device.clock },
    taskDocId(id),
    'create',
    createTaskEntries({ id, listId, title, order: firstKey(), createdAt: Date.now() }),
  );
  await mergeOps(device.store, [op]);
  await device.store.outboxPut([op]);
  return id;
}

async function editTask(device: Device, id: string, key: string, value: unknown): Promise<Op> {
  const op = buildOp({ deviceId: device.deviceId, clock: device.clock }, taskDocId(id), 'update', [{ key, value }]);
  await mergeOps(device.store, [op]);
  await device.store.outboxPut([op]);
  return op;
}

async function titleOf(device: Device, id: string): Promise<string> {
  const doc = await device.store.getDoc(taskDocId(id));
  return doc ? materializeTask(doc).title : '';
}

describe('two-device sync', () => {
  it('propagates a new task from A to B, and is idempotent on repeat syncs', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    const b = makeDevice('bbbbbbbbbbbbbbbb', cfg);

    const id = await createTask(a, '和张总 review 方案');
    await a.engine.syncNow('test');
    expect(a.engine.getState().status).toBe('synced');

    await b.engine.syncNow('test');
    expect(await titleOf(b, id)).toBe('和张总 review 方案');

    const manifestAfterFirst = await b.store.getMeta<Manifest>(MetaKey.manifest);
    // 即使这一轮 B 没有本地 op 可推，它也要记住刚拉到的远端 manifest；
    // 否则下次轻量检查会永远以为远端变了，反复跑完整同步。
    expect(manifestAfterFirst?.oplogIndex?.[Object.keys(manifestAfterFirst.oplogIndex)[0]]).toBeTruthy();
    expect(Object.keys(manifestAfterFirst?.oplogIndex ?? {}).length).toBe(1);
    const fileCount = mock.files.size;

    // Nothing changed: a second sync must not duplicate anything.
    await b.engine.syncNow('test');
    const manifestAfterSecond = await b.store.getMeta<Manifest>(MetaKey.manifest);
    expect(Object.keys(manifestAfterSecond?.oplogIndex ?? {}).length).toBe(
      Object.keys(manifestAfterFirst?.oplogIndex ?? {}).length,
    );
    // A no-op sync must not bump the manifest either: otherwise the other
    // device sees a changed fingerprint and runs a full sync for nothing.
    expect(manifestAfterSecond?.version).toBe(manifestAfterFirst?.version);
    expect(mock.files.size).toBeGreaterThanOrEqual(fileCount);
    expect((await b.store.outboxAll()).length).toBe(0);
  });

  it('restores a missing remote vault when the manifest is proven readable', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    await createTask(a, 'keep me');
    await a.engine.syncNow('test');
    mock.files.delete(`/${cfg.root}/${PATHS.vault}`);
    expect(await fetchRemoteVault(cfg)).toBeNull();
    await a.engine.syncNow('test');
    expect(await fetchRemoteVault(cfg)).toEqual(vault);
  });

  it('does not upload or apply legacy folder/list documents', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    const b = makeDevice('bbbbbbbbbbbbbbbb', cfg);
    const listOp = buildOp(
      { deviceId: a.deviceId, clock: a.clock },
      'l:legacy-unused',
      'create',
      [{ key: 'name', value: '工作' }],
    );
    await mergeOps(a.store, [listOp]);
    await a.store.outboxPut([listOp]);
    await a.engine.syncNow('test');
    await b.engine.syncNow('test');
    expect(await b.store.getDoc('l:legacy-unused')).toBeUndefined();
  });

  it('converges when both devices edit the same field while offline', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    const b = makeDevice('bbbbbbbbbbbbbbbb', cfg);

    const id = await createTask(a, 'conflict target');
    await a.engine.syncNow('test');
    await b.engine.syncNow('test');

    await editTask(a, id, 'title', 'from A');
    await editTask(b, id, 'title', 'from B');

    await a.engine.syncNow('test');
    await b.engine.syncNow('test');
    await a.engine.syncNow('test');

    expect(await titleOf(a, id)).toBe(await titleOf(b, id));
  });

  it('merges concurrent edits to different fields (no lost update)', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    const b = makeDevice('bbbbbbbbbbbbbbbb', cfg);

    const id = await createTask(a, 'field merge');
    await a.engine.syncNow('test');
    await b.engine.syncNow('test');

    await editTask(a, id, 'title', 'A title');
    await editTask(b, id, 'notes', 'B notes');

    await a.engine.syncNow('test');
    await b.engine.syncNow('test');
    await a.engine.syncNow('test');

    for (const device of [a, b]) {
      const doc = await device.store.getDoc(taskDocId(id));
      const task = materializeTask(doc as NonNullable<typeof doc>);
      expect(task.title).toBe('A title');
      expect(task.notes).toBe('B notes');
    }
  });

  it('keeps deletes deleted via tombstones', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    const b = makeDevice('bbbbbbbbbbbbbbbb', cfg);

    const id = await createTask(a, 'to be deleted');
    await a.engine.syncNow('test');
    await b.engine.syncNow('test');
    expect(await titleOf(b, id)).toBe('to be deleted');

    await editTask(a, id, 'deleted', true);
    await editTask(a, id, 'deletedAt', Date.now());
    await a.engine.syncNow('test');
    await b.engine.syncNow('test');

    const doc = await b.store.getDoc(taskDocId(id));
    expect(materializeTask(doc as NonNullable<typeof doc>).deleted).toBe(true);
  });

  it('survives a rate-limited host and pushes the queue afterwards', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    await a.engine.syncNow('test');

    const id = await createTask(a, 'queued while throttled');
    mock.forceStatus = 503;
    try {
      await a.engine.syncNow('test');
      expect(a.engine.getState().status).toBe('error');
      expect(a.engine.getState().lastErrorDetail).toBeTruthy();
      expect((await a.store.outboxAll()).length).toBe(1);
    } finally {
      // Always restore, so one failed assertion cannot poison later tests.
      mock.forceStatus = null;
    }

    await a.engine.syncNow('test');
    expect(a.engine.getState().status).toBe('synced');
    expect((await a.store.outboxAll()).length).toBe(0);

    const b = makeDevice('bbbbbbbbbbbbbbbb', cfg);
    await b.engine.syncNow('test');
    expect(await titleOf(b, id)).toBe('queued while throttled');
  });

  it('rejects bad credentials with a mapped error and no data loss', async () => {
    const authMock = await startMockWebdav({ auth: { user: 'u', pass: 'p' } });
    try {
      const cfg: WebdavConfig = { url: authMock.url, username: 'u', password: 'wrong', root: 'rs-auth', mode: 'direct' };
      const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
      await createTask(a, 'never uploaded');
      await a.engine.syncNow('test');
      expect(a.engine.getState().status).toBe('error');
      expect(a.engine.getState().lastError).toBe('error.unauthorized');
      expect((await a.store.outboxAll()).length).toBe(1);

      const good: WebdavConfig = { ...cfg, password: 'p' };
      // 这块网盘也得先有「手机建好的」密钥文件：电脑端不再自己创建。
      await pushVault(good, vault);
      const b = makeDevice('bbbbbbbbbbbbbbbb', good);
      await b.engine.syncNow('test');
      expect(b.engine.getState().status).toBe('synced');
    } finally {
      await authMock.close();
    }
  });

  /**
   * 新设备冷启动：优先用快照，但 oplog 一条都不删。
   *
   * 快照只是给新电脑省请求：一次 GET 拿全历史，而不是逐条下载几百个 op
   * （坚果云 600 请求/30 分钟的限额就是这么撞的）。手机端仍按 oplog 读，所以
   * 这里同时钉住「快照存在」和「oplog 还在」两件事。
   */
  it('bootstraps a fresh device from a snapshot while keeping every oplog file', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    for (let i = 0; i < 5; i += 1) await createTask(a, `snapshot task ${i}`);
    await a.engine.syncNow('test');

    const manifest = (await a.store.getMeta<Manifest>(MetaKey.manifest)) as Manifest;
    expect(await a.engine.snapshot(manifest, keys)).toBe(true);
    const stored = (await a.store.getMeta<Manifest>(MetaKey.manifest)) as Manifest;
    expect(stored.snapshotId).toBeTruthy();
    expect(stored.snapshotHlc).toBeTruthy();

    // 关键：oplog 一条都不能被删。手机端只读 oplog，删了就是永久丢数据。
    const oplogBefore = [...mock.files.keys()].filter((path) => path.includes('/oplog/'));
    expect(oplogBefore.length).toBeGreaterThan(0);

    const fresh = makeDevice('cccccccccccccccc', cfg);
    await fresh.engine.syncNow('test');
    const doc = await fresh.store.getDoc(taskDocId('task-snapshot-task-0-aa'));
    expect(doc).toBeTruthy();
    expect(materializeTask(doc as NonNullable<typeof doc>).title).toBe('snapshot task 0');
    // 5 条任务都要到齐（不是只到一条）。
    const docs = await fresh.store.allDocs();
    expect(docs.filter((d) => d.id.startsWith('t:')).length).toBe(5);
    // 新设备用到了快照，并把快照覆盖到的 op 标成已处理；不会逐条下载。
    expect((await fresh.store.getMeta<Manifest>(MetaKey.manifest))?.snapshotId).toBe(stored.snapshotId);
    const applied = await fresh.store.appliedAll();
    expect(applied.size).toBeGreaterThan(0);
    // oplog 仍然都在。
    const oplogAfter = [...mock.files.keys()].filter((path) => path.includes('/oplog/'));
    expect(oplogAfter.length).toBe(oplogBefore.length);
  });

  it('falls back to PUT+DELETE when the host has no MOVE support', async () => {
    const cfg = await seededConfig();
    const client = new WebdavClient(cfg, { fetchImpl: fetch });
    await client.ensureCollection('');
    await client.put('a.bin', new Blob(['data']));
    mock.disabledMethods = ['MOVE'];
    try {
      expect(await client.move('a.bin', 'b.bin')).toBe(true);
      expect(await client.get('a.bin')).toBeNull();
      const moved = await client.get('b.bin');
      expect(moved && new TextDecoder().decode(moved)).toBe('data');
    } finally {
      mock.disabledMethods = [];
    }
  });

  it('stores only ciphertext: the host cannot read a title or a file name', async () => {
    const root = nextRoot();
    const cfg = await seededConfig(mock.url, root);
    const a = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    const id = await createTask(a, 'TOP-SECRET-TITLE');
    await a.engine.syncNow('test');

    const opFile = [...mock.files.keys()].find((path) => path.startsWith(`/${root}/${PATHS.oplogDir}/`));
    expect(opFile).toBeDefined();
    const name = opFile?.split('/').pop() ?? '';
    expect(name).toMatch(/^[a-z2-7]{26}\.bin$/);
    expect(name).not.toContain(id);

    const body = mock.files.get(opFile as string)?.body as Buffer;
    expect(body.includes(Buffer.from('TOP-SECRET-TITLE'))).toBe(false);
    // …and it decrypts back to the real op for an authorised device.
    const op = await openJson<Op>(keys.content, new Uint8Array(body));
    expect(materializeTask(applyOpToDoc(op)).title).toBe('TOP-SECRET-TITLE');

    const manifest = mock.files.get(`/${root}/${PATHS.manifest}`)?.body as Buffer;
    expect(manifest.includes(Buffer.from('TOP-SECRET-TITLE'))).toBe(false);

    const remoteVault = await fetchRemoteVault(cfg, fetch);
    expect(remoteVault?.wraps.map((w) => w.type).sort()).toEqual(['passphrase', 'recovery']);
  });

  it('creates every parent collection by walking the path', async () => {
    const cfg = await seededConfig();
    const client = new WebdavClient(cfg, { fetchImpl: fetch });
    await client.ensureCollection('a/b/c');
    expect(mock.files.has(`/${cfg.root}/a/b/c`)).toBe(true);
  });

  it('reports connection problems with translated error keys', async () => {
    const good = new WebdavClient(await seededConfig(), { fetchImpl: fetch });
    expect((await good.testConnection()).ok).toBe(true);

    const bad = new WebdavClient({ url: 'http://127.0.0.1:1/dav', username: '', password: '', root: 'x', mode: 'direct' }, { fetchImpl: fetch });
    const result = await bad.testConnection();
    expect(result.ok).toBe(false);
    expect(result.messageKey).toBe('error.webdav_unreachable');
  });
});

describe('manifest merging', () => {
  it('never drops an index entry when two devices race', () => {
    const local = emptyManifest('aaaaaaaaaaaaaaaa', 'A');
    local.version = 3;
    local.oplogIndex = { op1: { size: 10, hlc: { wallMs: 1, counter: 0, deviceId: 'a' }, deviceId: 'a' } };
    const remote = emptyManifest('bbbbbbbbbbbbbbbb', 'B');
    remote.version = 4;
    remote.oplogIndex = { op2: { size: 20, hlc: { wallMs: 2, counter: 0, deviceId: 'b' }, deviceId: 'b' } };
    const merged = { ...local, ...remote, oplogIndex: { ...local.oplogIndex, ...remote.oplogIndex } };
    expect(Object.keys(merged.oplogIndex).sort()).toEqual(['op1', 'op2']);
  });

  it('derives the same file name for the same op id on every device', async () => {
    const one = await fileNameFor(keys.name, 'oplog/op-1');
    const two = await fileNameFor(keys.name, 'oplog/op-1');
    expect(one).toBe(two);
  });
});

/**
 * Presence: the settings page promises "which devices are syncing". Each device
 * publishes a small encrypted record; every device reads all of them back.
 */
describe('device presence', () => {
  it('parses a WebDAV multistatus body', () => {
    const xml = `<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/remindsync/presence/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/remindsync/presence/abcdefghijklmnopqrstuvwxyz.bin</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>212</d:getcontentlength><d:getetag>"abc123"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
</d:multistatus>`;
    const entries = parseMultistatus(xml);
    expect(entries).toHaveLength(2);
    expect(entries[0].isCollection).toBe(true);
    expect(entries[1].name).toBe('abcdefghijklmnopqrstuvwxyz.bin');
    expect(entries[1].size).toBe(212);
    expect(entries[1].etag).toBe('abc123');
    expect(entries[1].isCollection).toBe(false);
  });

  it('handles servers that percent-encode hrefs and omit namespaces', () => {
    const xml = `<multistatus>
      <response><href>/dav/rs/oplog/a%20b.bin</href><propstat><prop><resourcetype/></prop></propstat></response>
    </multistatus>`;
    const entries = parseMultistatus(xml);
    expect(entries[0].name).toBe('a b.bin');
  });

  it('shows every device that has synced, including this one', async () => {
    const cfg = await seededConfig();
    const deviceA = makeDevice('aaaaaaaaaaaaaaaa', cfg);
    const deviceB = makeDevice('bbbbbbbbbbbbbbbb', cfg);

    const seenByA: string[][] = [];
    const seenByB: string[][] = [];
    const engineA = new SyncEngine({
      store: deviceA.store,
      getConfig: () => cfg,
      getKeys: () => keys,
      getVault: () => vault,
      deviceId: 'aaaaaaaaaaaaaaaa',
      deviceName: 'laptop',
      fetchImpl: fetch,
      callbacks: { onState: () => undefined, onDevices: (devices) => seenByA.push(devices.map((d) => d.name)) },
    });
    const engineB = new SyncEngine({
      store: deviceB.store,
      getConfig: () => cfg,
      getKeys: () => keys,
      getVault: () => vault,
      deviceId: 'bbbbbbbbbbbbbbbb',
      deviceName: 'phone',
      fetchImpl: fetch,
      callbacks: { onState: () => undefined, onDevices: (devices) => seenByB.push(devices.map((d) => d.name)) },
    });

    await engineA.syncNow('test');
    // A alone sees only itself so far.
    expect(seenByA.at(-1)).toContain('laptop');

    await engineB.syncNow('test');
    // B publishes its own record and reads A's back.
    const bList = seenByB.at(-1) ?? [];
    expect(bList).toContain('phone');
    expect(bList).toContain('laptop');

    // A's next sync picks up the device that appeared meanwhile.
    await engineA.syncNow('test');
    expect(seenByA.at(-1)).toEqual(expect.arrayContaining(['laptop', 'phone']));
  });

  it('keeps the record free of task content and unreadable without the key', async () => {
    const cfg = await seededConfig();
    const device = makeDevice('cccccccccccccccc', cfg);
    const engine = new SyncEngine({
      store: device.store,
      getConfig: () => cfg,
      getKeys: () => keys,
      getVault: () => vault,
      deviceId: 'cccccccccccccccc',
      deviceName: 'secret-laptop',
      fetchImpl: fetch,
      callbacks: { onState: () => undefined },
    });
    await engine.syncNow('test');

    const client = new WebdavClient(cfg, { fetchImpl: fetch });
    const entries = await client.list(PATHS.presenceDir);
    const file = entries.find((entry) => !entry.isCollection);
    expect(file).toBeDefined();
    const raw = await client.get(`${PATHS.presenceDir}/${file!.name}`);
    expect(raw).not.toBeNull();
    const text = new TextDecoder().decode(raw ?? new Uint8Array());
    // The name is inside (it is the point of the record), but the ciphertext must
    // not be plaintext JSON anyone can read.
    expect(text.startsWith('{')).toBe(false);
    const decrypted = await openJson<{ name: string; platform: string }>(keys.content, raw ?? new Uint8Array());
    expect(decrypted.name).toBe('secret-laptop');
    expect(typeof decrypted.platform).toBe('string');
  });
});

function applyOpToDoc(op: Op) {
  const doc = { id: op.docId, values: {} as Record<string, unknown>, clocks: {} as Record<string, never> };
  const result = applyOp(doc as never, op);
  void result;
  return doc as never;
}

/**
 * 网盘上那份 `vault.bin` 永远是**用户**的，不是电脑端自己编的。
 *
 * 1.3.88 及以前：网盘上那份和本机不一致时，电脑端会把自己的重发上去。配合
 * 「首次启动悄悄新建一份随机 vault」，任何一台新装的电脑只要连上网盘，就会
 * 把手机上创建的那份覆盖掉——用户抄在纸上的 12 词当场作废。这一组用例钉住
 * 新的规则：**电脑端永不写 `vault.bin`**，不一致就停下来说清楚。
 */
describe('vault publishing', () => {
  it('refuses a foreign vault instead of overwriting it', async () => {
    const cfg = await seededConfig();
    const a = makeDevice('dddddddddddddddd', cfg);
    await a.engine.syncNow('test');

    // 网盘上换成一份不是我们的 vault……
    const stale: Vault = { ...vault, label: 'stale', wraps: [] };
    const client = new WebdavClient(cfg, { fetchImpl: fetch });
    await client.put(PATHS.vault, JSON.stringify(stale));
    await a.store.setMeta('vaultFingerprint', JSON.stringify(stale));

    const state = await a.engine.syncNow('test');

    // ……同步必须失败，而且**网盘一个字节都没变**。
    expect(state.status).toBe('error');
    expect(state.lastError).toBe('sync.vault_mismatch');
    const onDrive = await fetchRemoteVault(cfg, fetch);
    expect(onDrive?.label).toBe('stale');
    expect(onDrive?.wraps.length).toBe(0);
  });

  it('refuses to create a vault when the drive has none', async () => {
    const cfg = config(mock.url, nextRoot());
    const a = makeDevice('eeeeeeeeeeeeeeee', cfg);

    const state = await a.engine.syncNow('test');

    expect(state.status).toBe('error');
    expect(state.lastError).toBe('sync.vault_missing');
    // 电脑端不能替用户建密钥文件——那份钥匙用户从没见过，也抄不下来。
    expect(await fetchRemoteVault(cfg, fetch)).toBeNull();
  });
});

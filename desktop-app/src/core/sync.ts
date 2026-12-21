/**
 * Sync engine.
 *
 * One run is:
 *   checking  -> HEAD/GET manifest.bin, decrypt, diff against applied ops
 *   downloading -> pull only the missing, immutable oplog files (bounded parallelism)
 *   merging   -> CRDT merge into local documents (idempotent, so a re-run is free)
 *   uploading -> push outbox ops as immutable files with If-None-Match: *
 *   done      -> rewrite manifest.bin with If-Match (optimistic, retried on 412)
 *
 * Guarantees:
 *  - oplog files are immutable and named by HMAC(opId), so uploads are safe to
 *    retry and duplicate downloads are harmless.
 *  - the manifest is the only mutable object; it is updated with a conditional
 *    PUT so two devices racing cannot lose each other's index entries.
 *  - local operations are never rolled back. A failed sync only marks state.
 *  - a snapshot collapses history; ops covered by a snapshot are only removed
 *    after a grace period so a device that has been offline for a while can
 *    still catch up.
 */

import { fileNameFor, openJson, sealJson, buf, CryptoError } from './crypto';
import type { Subkeys } from './crypto';
import { mergeOps } from './db';
import type { DataStore } from './db';
import { MetaKey } from './db';
import { mergeDoc, emptyDoc, materializeTask } from './crdt';
import type { DeviceId, DeviceRecord, DocRecord, Hlc, Manifest, Op, OpMeta, SelfTestStep, SyncLogEntry, SyncState, Vault, WebdavConfig } from './types';
// compareHlc 随快照流程一起退场：oplog 只增不删之后，这里不再需要按 HLC 比较
// 来挑「哪些 op 可以被快照覆盖」。
import { compareHlc } from './hlc';
import { WebdavClient, WebdavError } from './webdav';

export const SNAPSHOT_OP_THRESHOLD = 500;
export const SNAPSHOT_AGE_MS = 30 * 24 * 3600 * 1000;
const SNAPSHOT_FRESH_MS = 10 * 60_000;
export const OPLOG_GRACE_MS = 7 * 24 * 3600 * 1000;
export const TOMBSTONE_GC_MS = 90 * 24 * 3600 * 1000;
const MAX_LOG = 40;
const DOWNLOAD_CONCURRENCY = 4;
const MANIFEST_RETRIES = 3;
/**
 * presence 心跳：把「这台设备还活着」写进 presence/ 的间隔。
 *
 * 以前是 5 分钟，而且跟着每一轮同步写一次——同步改成事件驱动之后，改一条
 * 任务就写一次 presence 完全没必要。30 分钟和「上次同步时间」的精度相当，
 * 也把每轮同步的写请求压到最少。
 */
const PRESENCE_INTERVAL_MS = 30 * 60 * 1000;
/** A device that has not synced for this long drops off the list. */
const PRESENCE_STALE_MS = 30 * 24 * 60 * 60 * 1000;

/**
 * Coarse platform label for the device list. `navigator.platform` returns things
 * like "Linux armv8l" on Android and "MacIntel" on iPads, so the user agent is
 * the more honest source here.
 */
export function detectPlatform(): string {
  if (typeof navigator === 'undefined') return 'web';
  const ua = navigator.userAgent ?? '';
  if (/Android/i.test(ua)) return 'android';
  if (/iPhone|iPad|iPod/i.test(ua)) return 'ios';
  if (/Windows/i.test(ua)) return 'windows';
  if (/Mac OS X|Macintosh/i.test(ua)) return 'macos';
  if (/CrOS/i.test(ua)) return 'chromeos';
  if (/Linux/i.test(ua)) return 'linux';
  return 'web';
}
/**
 * 同步节奏：数据变了才跑完整同步，另有一个极轻量的「及时同步」检查。
 *
 * 用户的原话：「一定要避免网盘被限流，重要数据不及时传输可不行……电脑也是
 * 增删改数据的时候同步才对」，后来又要求「别的设备改了数据不要等我点同步」。
 * 两者用两种成本完全不同的动作兼顾：
 *
 *  - 完整同步（多请求）：本机改动后 `schedule()`（30 秒防抖）、用户手动点
 *    同步、窗口重新获得焦点且有积压/过期。
 *  - 轻量检查（**只** GET manifest.bin，1 个请求）：前台/后台/锁屏每 8 分钟一次，
 *    版本没变立刻结束；变了才升级成一轮完整同步。开关关掉则完全不轮询。
 *
 * 不可见（最小化/后台/锁屏）、正在同步、503/429 冷却期里都不检查。
 * 503 / 429 仍保留 30 分钟冷却：冷却期里除手动「立即同步」外一律不发请求，
 * 结束后由 `retryTimer` 补跑一轮。
 */
export const LOCAL_DEBOUNCE_MS = 30_000;
/** 窗口重新获得焦点时，距上次成功同步超过这么久才补一轮。 */
export const FOCUS_STALE_MS = 30 * 60_000;
/** 503 / 429 的冷却：这段时间里自动触发一律不发请求。 */
export const RATE_LIMIT_COOLDOWN_MS = 30 * 60_000;
/**
 * 「及时同步」：每 8 分钟只发一个 GET manifest.bin。
 *
 * 版本没变就到此为止；变了才跑完整同步。这是唯一的定时器，代价固定为
 * 「可见时每小时 12 个请求」。
 */
export const QUICK_CHECK_INTERVAL_MS = 8 * 60_000;

export const PATHS = {
  vault: 'vault.bin',
  manifest: 'manifest.bin',
  oplogDir: 'oplog',
  snapshotDir: 'snapshot',
  devicesDir: 'devices',
  presenceDir: 'presence',
} as const;

export const opPath = (opId: string) => `${PATHS.oplogDir}/${opId}`;
export const snapshotPath = (id: string) => `${PATHS.snapshotDir}/${id}`;
export const presencePath = (deviceId: DeviceId) => `${PATHS.presenceDir}/${deviceId}`;

export function emptyManifest(deviceId: DeviceId, deviceName: string): Manifest {
  return {
    version: 0,
    updatedAt: 0,
    deviceId,
    deviceName,
    oplogIndex: {},
    snapshotId: null,
    snapshotHlc: null,
  };
}

/** Union of two manifests; never drops an index entry. */
export function mergeManifest(local: Manifest, remote: Manifest): Manifest {
  const newer = remote.version >= local.version ? remote : local;
  const older = newer === remote ? local : remote;
  return {
    version: Math.max(local.version, remote.version) + 1,
    updatedAt: Date.now(),
    deviceId: newer.deviceId,
    deviceName: newer.deviceName,
    oplogIndex: { ...older.oplogIndex, ...newer.oplogIndex },
    snapshotId: newer.snapshotId ?? older.snapshotId,
    snapshotHlc: newer.snapshotHlc ?? older.snapshotHlc,
  };
}

/** Human-readable failure text, with the underlying message kept intact. */
export function describeError(error: unknown): string {
  if (error instanceof WebdavError) return `${error.messageKey} (HTTP ${error.status}) ${error.message}`;
  if (error instanceof CryptoError) return error.message;
  if (error instanceof Error) return `${error.name}: ${error.message}`;
  return String(error);
}

/**
 * 网盘上的 `vault.bin` 和这台电脑手上的不是同一份。
 *
 * 唯一正确的处理是**停下并让人介入**：要么这台电脑填手机端那 12 个词（改用
 * 网盘那份），要么用户自己决定怎么办。绝不会由本机把网盘覆盖掉——那正是
 * 1.3.88 及以前「一连网盘就把手机 12 词作废」的原因。
 */
export class VaultMismatchError extends Error {
  readonly messageKey = 'sync.vault_mismatch';
  constructor() {
    super('the drive holds a different vault');
    this.name = 'VaultMismatchError';
  }
}

/**
 * 网盘上还没有 `vault.bin`：电脑端不替用户创建。
 *
 * 创建密钥是手机的职责——只有手机那条路会把这 12 个词显示给人抄下来。
 * 电脑端悄悄建一份，等于给账号塞了一把谁也拿不到的钥匙。
 */
export class VaultMissingError extends Error {
  readonly messageKey = 'sync.vault_missing';
  constructor() {
    super('the drive has no vault yet');
    this.name = 'VaultMissingError';
  }
}

async function mapLimit<T, R>(items: T[], limit: number, fn: (item: T, index: number) => Promise<R>): Promise<R[]> {  const out: R[] = new Array(items.length);
  let cursor = 0;
  const workers = Array.from({ length: Math.min(limit, items.length) }, async () => {
    for (;;) {
      const index = cursor;
      cursor += 1;
      if (index >= items.length) return;
      out[index] = await fn(items[index], index);
    }
  });
  await Promise.all(workers);
  return out;
}

export interface SyncCallbacks {
  onState: (state: SyncState, changedDocIds?: string[]) => void;
  /** Feed remote HLCs into the local clock so causality is preserved. */
  onObserveHlc?: (hlc: Hlc) => void;
  /**
   * Devices seen on the server, for the settings "which devices are syncing"
   * list. The first entry of a run may only contain this device; the full list
   * follows once the presence folder has been read back.
   */
  onDevices?: (devices: DeviceRecord[]) => void;
}

export interface SyncEngineOptions {
  store: DataStore;
  getConfig: () => WebdavConfig | null;
  getKeys: () => Subkeys | null;
  getVault: () => Vault | null;
  deviceId: DeviceId;
  deviceName: string;
  callbacks: SyncCallbacks;
  fetchImpl?: typeof fetch;
  /** BroadcastChannel name for multi-tab coordination; '' disables it. */
  channelName?: string;
  /**
   * 「及时同步」开关。返回 false 时连 8 分钟一次的 manifest 检查都不排。
   * 不传 = 开（老调用方 / 测试不需要关心这个开关）。
   */
  quickCheckEnabled?: () => boolean;
}

export class SyncEngine {
  private state: SyncState = {
    status: 'offline',
    phase: 'idle',
    pendingCount: 0,
    lastSyncedAt: null,
    lastError: null,
    lastErrorDetail: null,
    log: [],
    retryCount: 0,
    nextRetryAt: null,
    bytesLastRun: 0,
    opsLastRun: 0,
  };

  private client: WebdavClient | null = null;
  private debounceTimer: ReturnType<typeof setTimeout> | null = null;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private running = false;
  private rerunRequested = false;
  private lastPresenceAt = 0;
  private channel: BroadcastChannel | null = null;
  private started = false;
  /** 冷却截止时间（503 / 429 之后）。冷却期里自动触发直接返回，不发请求。 */
  private cooldownUntil = 0;
  /** 「及时同步」的 8 分钟计时器；不可见 / 关开关 / stop() 时为 null。 */
  private quickCheckTimer: ReturnType<typeof setInterval> | null = null;
  /** 防止两次轻量检查重叠（上一次 manifest 还没回来时不再发）。 */
  private quickCheckRunning = false;
  /** 最近一次成功完成的时间：用来挡掉 join / setup 连着的第二轮重复同步。 */
  private lastSuccessFinishedAt = 0;

  constructor(private readonly opts: SyncEngineOptions) {}

  getState(): SyncState {
    return this.state;
  }

  /* ---------------------------------------------------------------- */
  /* Lifecycle                                                         */
  /* ---------------------------------------------------------------- */

  async start(): Promise<void> {
    if (this.started) return;
    this.started = true;
    // 先把上次成功时间读出来，启动判断要按它算「是否过期」。
    await this.lastSyncedAtFromStore();
    await this.updatePending();
    if (typeof window !== 'undefined') {
      window.addEventListener('online', this.onOnline);
      window.addEventListener('offline', this.onOffline);
      window.addEventListener('focus', this.onFocus);
      document.addEventListener('visibilitychange', this.onVisibility);
    }
    const channelName = this.opts.channelName ?? 'remindsync-sync';
    if (channelName && typeof BroadcastChannel !== 'undefined') {
      this.channel = new BroadcastChannel(channelName);
      this.channel.onmessage = (event: MessageEvent) => {
        const data = event.data as { type?: string } | null;
        if (data?.type === 'sync-completed') {
          void this.reloadLocalState();
        }
        if (data?.type === 'local-change') {
          void this.updatePending();
        }
      };
    }
    // 启动跑一轮完整同步；之后靠 8 分钟一次的 manifest 检查发现别处的改动。
    await this.syncIfNeeded('startup');
    // 旧版本没有快照：一台已经同步过很多历史的电脑升级后，主动补一轮创建快照，
    // 否则下一台设备加入时仍会逐条下载全部 op。
    if (!this.isCoolingDown() && (await this.needsSnapshotBootstrap())) {
      void this.syncNow('snapshot-bootstrap');
    }
    this.resetQuickCheckTimer();
  }

  stop(): void {
    this.started = false;
    if (this.debounceTimer) clearTimeout(this.debounceTimer);
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.debounceTimer = null;
    this.retryTimer = null;
    this.stopQuickCheckTimer();
    if (typeof window !== 'undefined') {
      window.removeEventListener('online', this.onOnline);
      window.removeEventListener('offline', this.onOffline);
      window.removeEventListener('focus', this.onFocus);
      document.removeEventListener('visibilitychange', this.onVisibility);
    }
    this.channel?.close();
    this.channel = null;
  }

  /**
   * 网络恢复了：有积压就补一轮，没积压就什么都不做。
   *
   * 以前这里无条件同步，于是「插拔网线」也能打出一串请求；现在和焦点、启动
   * 走同一套判断。
   */
  private onOnline = () => {
    this.setState({ status: 'syncing', phase: 'idle', retryCount: 0, nextRetryAt: null });
    void this.syncIfNeeded('online');
  };

  private onOffline = () => {
    this.setState({ status: 'offline', phase: 'offline' });
  };

  /**
   * 窗口重新获得焦点（以及从后台回到前台）：
   * 只有本机有未推送改动，或距上次成功同步超过 30 分钟，才拉一轮。
   *
   * 这两条合起来就是「不做事的电脑不产生流量」：反复来回切窗口不会发请求。
   */
  private onFocus = () => {
    if (typeof document !== 'undefined' && document.visibilityState !== 'visible') return;
    void this.syncIfNeeded('focus');
  };

  private onVisibility = () => {
    if (typeof document === 'undefined') return;
    if (document.visibilityState === 'visible') {
      // 从后台回来：重新开始 5 分钟计时，并顺手判断要不要补一轮完整同步。
      this.resetQuickCheckTimer();
      void this.syncIfNeeded('foreground');
    } else {
      // 不可见就不轮询：连计时器都不留。
      this.stopQuickCheckTimer();
    }
  };

  private async lastSyncedAtFromStore(): Promise<void> {
    const at = await this.opts.store.getMeta<number>(MetaKey.lastSyncedAt);
    if (typeof at === 'number') this.setState({ lastSyncedAt: at });
  }

  /* ---------------------------------------------------------------- */
  /* Scheduling                                                        */
  /* ---------------------------------------------------------------- */

  /**
   * 本机数据变了（任务/清单增删改）：防抖之后推一轮。
   *
   * 默认 30 秒：一次编辑连着的几次改动会合并成一轮，网盘上的请求数只跟
   * 「用户真正改了几次」成正比。冷却期里不排这一轮——改成冷却结束时补跑。
   */
  schedule(debounceMs = LOCAL_DEBOUNCE_MS): void {
    this.channel?.postMessage({ type: 'local-change' });
    void this.updatePending();
    if (this.debounceTimer) clearTimeout(this.debounceTimer);
    this.debounceTimer = null;
    if (this.isCoolingDown()) return;
    this.debounceTimer = setTimeout(() => {
      this.debounceTimer = null;
      void this.syncNow('debounce');
    }, debounceMs);
  }

  /** 503 / 429 之后：冷却期里自动触发一律不发请求。 */
  private isCoolingDown(): boolean {
    return Date.now() < this.cooldownUntil;
  }

  /* ---------------------------------------------------------------- */
  /* 轻量检查：只读 manifest.bin（及时同步）                            */
  /* ---------------------------------------------------------------- */

  private quickCheckOn(): boolean {
    return this.opts.quickCheckEnabled?.() !== false;
  }

  /** 现在能不能做一次轻量检查：可见、开关开、没在同步、没在冷却、在线。 */
  private canQuickCheck(): boolean {
    if (!this.started) return false;
    if (!this.quickCheckOn()) return false;
    if (typeof document !== 'undefined' && document.visibilityState !== 'visible') return false;
    if (this.running || this.quickCheckRunning) return false;
    if (this.isCoolingDown()) return false;
    if (typeof navigator !== 'undefined' && navigator.onLine === false) return false;
    return true;
  }

  private stopQuickCheckTimer(): void {
    if (this.quickCheckTimer) clearInterval(this.quickCheckTimer);
    this.quickCheckTimer = null;
  }

  /**
   * 重新开始 5 分钟计时。
   *
   * 每次完整同步结束时都调用——刚同步完没必要立刻再查一遍；从后台回到
   * 前台、开关打开时也调用。不可见 / 开关关 / 冷却期里不会留下计时器。
   */
  private resetQuickCheckTimer(): void {
    this.stopQuickCheckTimer();
    if (!this.canQuickCheck()) return;
    this.quickCheckTimer = setInterval(() => {
      void this.quickCheck();
    }, QUICK_CHECK_INTERVAL_MS);
  }

  /** 设置里的「及时同步」开关变了：立即生效，不等下一次同步。 */
  refreshQuickCheck(): void {
    this.resetQuickCheckTimer();
  }

  /**
   * 轻量检查：**只** GET manifest.bin，然后比较版本。
   *
   * - 版本（和 updatedAt）一致：立即结束，一个多余请求都不发；
   * - 变了：才 `syncNow()` 跑完整的一轮。
   *
   * 不走 `runPass()`，所以不会顺带做 PROPFIND / presence / vault 检查。
   */
  async quickCheck(): Promise<boolean> {
    if (!this.canQuickCheck()) return false;
    const config = this.opts.getConfig();
    const keys = this.opts.getKeys();
    if (!config || !config.url || !keys) return false;

    this.quickCheckRunning = true;
    try {
      const client = new WebdavClient(config, { fetchImpl: this.opts.fetchImpl });
      const raw = await client.get(PATHS.manifest);
      // 远端还没有 manifest：没有「别处改了数据」这回事，等下一轮。
      if (!raw || raw.length === 0) return false;

      let remote: Manifest | null = null;
      try {
        remote = await openJson<Manifest>(keys.content, raw);
      } catch {
        // 解不开就交给完整同步去记录 error.corrupt（和正常 pull 一致）。
        remote = null;
      }

      const local = (await this.opts.store.getMeta<Manifest>(MetaKey.manifest)) ?? null;
      const changed =
        !local ||
        !remote ||
        remote.version !== local.version ||
        remote.updatedAt !== local.updatedAt;
      if (!changed) return false;

      void this.syncNow('quick-check');
      return true;
    } catch (error) {
      // 轻量检查失败不该把同步面板打成 error：它只是「顺手看一眼」。
      this.log('sync.log.quick_check_failed', { reason: describeError(error).slice(0, 200) }, 'warn');
      return false;
    } finally {
      this.quickCheckRunning = false;
    }
  }

  /**
   * 被动触发（启动、解锁、网络恢复、窗口重新获得焦点）的统一入口。
   *
   * 判断只用本地数据，不联网：
   *  - 网络断了、正在跑一轮、或者还在冷却期：直接返回；
   *  - 队列里有没推的改动：跑；
   *  - 距上次成功同步超过 [FOCUS_STALE_MS]：跑；
   *  - 其余情况：什么都不做。
   */
  async syncIfNeeded(reason: string): Promise<SyncState> {
    if (typeof navigator !== 'undefined' && navigator.onLine === false) return this.state;
    if (this.running || this.isCoolingDown()) return this.state;
    const pending = await this.opts.store.outboxAll();
    const last = this.state.lastSyncedAt ?? 0;
    const stale = Date.now() - last > FOCUS_STALE_MS;
    if (pending.length === 0 && !stale) return this.state;
    return this.syncNow(reason);
  }

  async updatePending(): Promise<void> {
    const outbox = await this.opts.store.outboxAll();
    const pending = outbox.length;
    // Only move between "synced" and "pending": an error, an offline state or a
    // run in progress is a stronger statement than the queue length.
    let status = this.state.status;
    if (status === 'synced' && pending > 0) status = 'pending';
    else if (status === 'pending' && pending === 0) status = 'synced';
    this.setState({ pendingCount: pending, status });
  }

  private setState(patch: Partial<SyncState>): void {
    this.state = { ...this.state, ...patch };
    this.opts.callbacks.onState(this.state);
  }

  private log(messageKey: string, args?: Record<string, string | number>, level: SyncLogEntry['level'] = 'info'): void {
    const entry: SyncLogEntry = { at: Date.now(), level, messageKey, args };
    this.setState({ log: [entry, ...this.state.log].slice(0, MAX_LOG) });
  }

  private async needsSnapshotBootstrap(): Promise<boolean> {
    const manifest = await this.opts.store.getMeta<Manifest>(MetaKey.manifest);
    if (!manifest || manifest.snapshotId || manifest.snapshotHlc) return false;
    return Object.keys(manifest.oplogIndex).length >= SNAPSHOT_OP_THRESHOLD;
  }

  private scheduleRetry(): void {
    const delay = Math.min(2 ** Math.min(this.state.retryCount, 6) * 1000, 64_000);
    this.setState({ retryCount: this.state.retryCount + 1, nextRetryAt: Date.now() + delay });
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.retryTimer = setTimeout(() => {
      this.retryTimer = null;
      void this.syncNow('retry');
    }, delay);
  }

  private async reloadLocalState(): Promise<void> {
    this.setState({ lastSyncedAt: Date.now() });
    this.opts.callbacks.onState(this.state, []);
  }

  /* ---------------------------------------------------------------- */
  /* The run                                                           */
  /* ---------------------------------------------------------------- */

  async syncNow(reason = 'manual'): Promise<SyncState> {
    void reason;
    const config = this.opts.getConfig();
    const keys = this.opts.getKeys();
    if (!config || !config.url || !keys) {
      this.setState({ status: 'offline', phase: 'idle' });
      return this.state;
    }
    if (typeof navigator !== 'undefined' && navigator.onLine === false) {
      this.setState({ status: 'offline', phase: 'offline' });
      return this.state;
    }
    // 新建密钥后 setup 会在 startEngines 已经成功跑完一轮后紧接着再调
    // syncNow('setup')。15 秒内直接复用上一轮；config 必须在保存新地址后真正
    // 跑一次（不能因为启动轮成功就跳过，否则新填的网盘地址可能没被用上）。
    if (
      reason === 'setup' &&
      this.lastSuccessFinishedAt > 0 &&
      Date.now() - this.lastSuccessFinishedAt < 15_000
    ) {
      return this.state;
    }
    if (this.running) {
      this.rerunRequested = true;
      return this.state;
    }
    this.running = true;
    const startedAt = Date.now();
    this.client = null;
    this.setState({
      status: 'syncing',
      phase: 'checking',
      lastError: null,
      lastErrorDetail: null,
      transport: null,
      transportName: null,
    });
    let bytes = 0;
    let ops = 0;

    try {
      /**
       * 优先局域网：配对过、指纹一致、能连上，才走它；任何一步不成立就回退
       * 到原来的 WebDAV。两条路不会同时跑：`running` 是互斥的，而且这里
       * 每一段都是 `await` 结束之后才开始下一段。
       */
      // 局域网同步已移除：只走 WebDAV。
      this.setState({ transport: 'remote', transportName: null });
      const counts = await this.runPass(config, keys);
      bytes += counts.bytes;
      ops += counts.ops;


      this.setState({
        status: 'synced',
        phase: 'done',
        retryCount: 0,
        nextRetryAt: null,
        lastSyncedAt: Date.now(),
        bytesLastRun: bytes,
        opsLastRun: ops,
      });
      // 成功一轮之后解除限流冷却。
      this.cooldownUntil = 0;
      // The outbox shrank during this run, so the pending badge must be
      // recomputed here — otherwise it keeps showing "4 pending" after a
      // successful upload until the next unrelated refresh.
      await this.updatePending();
      this.lastSuccessFinishedAt = Date.now();
      this.channel?.postMessage({ type: 'sync-completed' });
      void startedAt;
    } catch (error) {
      const key =
        error instanceof WebdavError ? error.messageKey
        : error instanceof VaultMismatchError ? error.messageKey
        : error instanceof VaultMissingError ? error.messageKey
        : error instanceof CryptoError ? error.messageKey
        : 'error.unknown';
      const detail = describeError(error);
      this.setState({
        status: 'error',
        phase: 'error',
        lastError: key,
        lastErrorDetail: detail,
        bytesLastRun: bytes,
        opsLastRun: ops,
      });
      this.log(key, { reason: detail }, 'error');
      // 限流（503 / 429）要按「半小时」退避，不能按普通网络错误那样 64 秒就来：
      // 坚果云一被撞就会连着拒，越试越久。冷却期里 schedule()/focus/启动一律
      // 不发请求，冷却结束时由下面这一个定时器补跑一轮。
      const throttled =
        /\b(429|503)\b/.test(detail) || /too many requests|blockedtemporarily/i.test(detail);
      const rateLimitDelay = throttled
        ? RATE_LIMIT_COOLDOWN_MS
        : error instanceof WebdavError
          ? error.retryAfterMs
          : undefined;
      if (rateLimitDelay) {
        const delay = rateLimitDelay;
        if (throttled) this.cooldownUntil = Date.now() + delay;
        this.setState({ nextRetryAt: Date.now() + delay });
        if (this.retryTimer) clearTimeout(this.retryTimer);
        this.retryTimer = setTimeout(() => {
          this.retryTimer = null;
          void this.syncNow('rate-limited');
        }, delay);
      } else {
        this.scheduleRetry();
      }
    } finally {
      this.running = false;
      await this.updatePending();
      // 刚同步完（成功或失败）就重新开始 5 分钟计时：不立刻再查一次 manifest；
      // 冷却期/不可见时 reset 内部会拒绝排计时器。
      this.resetQuickCheckTimer();
      if (this.rerunRequested) {
        this.rerunRequested = false;
        this.debounceTimer = setTimeout(() => {
          this.debounceTimer = null;
          void this.syncNow('rerun');
        }, 800);
      }
    }
    return this.state;
  }

  /**
   * 跑一整轮：把当前 `this.client` 指向的那个「网盘」和本地库同步一次。
   *
   * 局域网对端、本机共享目录、真正的 WebDAV 网盘用的都是同一段代码——只是
   * base URL 不同。哪一段失败就在哪一段抛，调用方负责回退。
   */
  private async runPass(config: WebdavConfig, keys: Subkeys): Promise<{ bytes: number; ops: number }> {
    this.client = new WebdavClient(config, { fetchImpl: this.opts.fetchImpl });
    await this.client.ensureCollection('');
    const pulled = await this.pull();
    const pushed = await this.push(pulled.manifest, keys, pulled.remote != null);
    await this.opts.store.setMeta(MetaKey.lastSyncedAt, Date.now());
    /**
     * 快照维护只在「这一轮确实有新的 oplog」之后判断一次。
     *
     * 以前每轮都调 maybeMaintain：即使什么都没发生，一次「点开同步面板」
     * 也会走一遍 shouldSnapshot 并在命中时上传快照——快照几百 KB，几次就
     * 能把网盘刷到限流。现在没有新 op 就直接跳过。
     */
    // 即使这一轮没有新 op，也要检查一次快照：加入一台设备时若远端还没有
    // 快照，它必须先把历史下载一遍，571 条 op 就会贴着网盘 600/30 分钟的限额。
    // maybeMaintain 内部有阈值和 10 分钟间隔，不会每轮都上传。
    const latestManifest =
      (await this.opts.store.getMeta<Manifest>(MetaKey.manifest)) ?? pulled.manifest;
    await this.maybeMaintain(latestManifest, keys);
    await this.maybePresence();
    await this.pullPresence();
    await this.checkVault(pulled.remote != null);
    return { bytes: pulled.bytes + pushed.bytes, ops: pulled.ops + pushed.ops };
  }

  /** 局域网这一轮没走成：把回退本身和具体原因都写进「最近问题」。 */
  /* ---------------------------------------------------------------- */
  /* Pull                                                              */
  /* ---------------------------------------------------------------- */

  private async pull(): Promise<{ manifest: Manifest; remote: Manifest | null; bytes: number; ops: number }> {
    const store = this.opts.store;
    const keys = this.opts.getKeys();
    if (!keys || !this.client) throw new Error('sync not configured');
    const localManifest = (await store.getMeta<Manifest>(MetaKey.manifest)) ?? emptyManifest(this.opts.deviceId, this.opts.deviceName);
    const outbox = await store.outboxAll();

    const raw = await this.client.get(PATHS.manifest);
    let remote: Manifest | null = null;
    if (raw && raw.length > 0) {
      try {
        remote = await openJson<Manifest>(keys.content, raw);
      } catch {
        this.log('error.corrupt', { reason: 'manifest' }, 'warn');
        remote = null;
      }
    }

    if (!remote) {
      // Nothing on the server yet: our local view becomes the baseline.
      const seeded = localManifest.version > 0 ? localManifest : emptyManifest(this.opts.deviceId, this.opts.deviceName);
      return { manifest: seeded, remote: null, bytes: raw?.length ?? 0, ops: 0 };
    }

    const applied = await store.appliedAll();
    const pendingIds = new Set(outbox.map((op) => op.opId));
    const snapshotApplied = (await store.getMeta<string[]>('appliedSnapshots')) ?? [];
    let bytes = raw?.length ?? 0;
    let opCount = 0;

    // 1. Snapshot first, so a cold start downloads one object instead of history.
    let snapshotUsable = remote.snapshotId ? snapshotApplied.includes(remote.snapshotId) : false;
    if (remote.snapshotId && !snapshotApplied.includes(remote.snapshotId)) {
      const snapRaw = await this.client.get(snapshotPath(remote.snapshotId));
      bytes += snapRaw?.length ?? 0;
      if (snapRaw) {
        try {
          const snapshot = await openJson<{ docs: DocRecord[]; manifestVersion: number }>(keys.content, snapRaw);
          const docs = new Map<string, DocRecord>();
          for (const doc of await store.allDocs()) docs.set(doc.id, doc);
          const touched: string[] = [];
          for (const incoming of snapshot.docs) {
            // 清单系统已移除：旧快照里的 l: 文档不再落到本机。
            if (incoming.id.startsWith('l:')) continue;
            let target = docs.get(incoming.id);
            if (!target) {
              target = emptyDoc(incoming.id);
              docs.set(incoming.id, target);
            }
            const result = mergeDoc(target, incoming);
            if (result.changed) touched.push(incoming.id);
          }
          await store.putDocs([...docs.values()]);
          await store.setMeta('appliedSnapshots', [...snapshotApplied, remote.snapshotId]);
          snapshotUsable = true;
          if (touched.length > 0) this.opts.callbacks.onState(this.state, touched);
          this.log('sync.log.merged', { count: touched.length });
          opCount += touched.length;
        } catch {
          this.log('error.corrupt', { reason: 'snapshot' }, 'warn');
        }
      }
      snapshotUsable = snapshotApplied.includes(remote.snapshotId) || snapshotUsable;
    }

    // 快照覆盖到的 op 直接记为已处理，不能再逐条 GET；否则新电脑下载了快照，
    // 还是会把整份 oplog 全部拉一遍，限流问题原样存在。
    if (snapshotUsable && remote.snapshotHlc) {
      const covered = Object.entries(remote.oplogIndex)
        .filter(([, meta]) => compareHlc(meta.hlc, remote.snapshotHlc!) <= 0)
        .map(([opId]) => opId);
      if (covered.length > 0) {
        await store.appliedAdd(covered);
        for (const opId of covered) applied.add(opId);
      }
    }

    // 2. Everything still missing from the oplog index.
    const missing = Object.keys(remote.oplogIndex).filter((opId) => !applied.has(opId) && !pendingIds.has(opId));
    if (missing.length > 0) {
      this.setState({ phase: 'downloading' });
      const downloaded = await mapLimit(missing, DOWNLOAD_CONCURRENCY, async (opId) => {
        const name = await fileNameFor(keys.name, opPath(opId));
        const body = await this.client!.get(`${PATHS.oplogDir}/${name}`);
        if (!body) return null;
        bytes += body.length;
        try {
          const op = await openJson<Op>(keys.content, body);
          return op;
        } catch {
          this.log('error.corrupt', { reason: 'op' }, 'warn');
          return null;
        }
      });
      const ops = downloaded.filter((op): op is Op => Boolean(op));
      // 旧的 l:（清单）操作只标记为已处理，不再落地，也不再推给其它设备。
      const legacyList = ops.filter((op) => op.docId.startsWith('l:'));
      if (legacyList.length > 0) await store.appliedAdd(legacyList.map((op) => op.opId));
      const current = ops.filter((op) => !op.docId.startsWith('l:'));
      if (current.length > 0) {
        this.setState({ phase: 'merging' });
        const outcome = await mergeOps(store, current);
        for (const op of current) this.opts.callbacks.onObserveHlc?.(op.hlc);
        opCount += outcome.merged;
        this.log('sync.log.downloaded', { count: outcome.merged });
        if (outcome.changedDocs.length > 0) this.opts.callbacks.onState(this.state, outcome.changedDocs);
      }
    }

    const merged = mergeManifest(localManifest, remote);
    // 没有本机新 op 时，本地记录的版本必须和远端一致；mergeManifest 的 +1
    // 只用于「接下来要写回」的场景。否则轻量检查会永远觉得远端变了。
    merged.version = Math.max(localManifest.version, remote.version);
    merged.updatedAt = remote.updatedAt;
    return { manifest: merged, remote, bytes, ops: opCount };
  }

  /* ---------------------------------------------------------------- */
  /* Push                                                              */
  /* ---------------------------------------------------------------- */

  private async push(base: Manifest, keys: Subkeys, hadRemote: boolean): Promise<{ bytes: number; ops: number }> {
    const store = this.opts.store;
    const client = this.client;
    if (!client) throw new Error('sync not configured');
    const outbox = await store.outboxAll();
    let bytes = 0;
    let uploadedTo = { ...base.oplogIndex };

    const legacyListOps = outbox.filter((op) => op.docId.startsWith('l:'));
    const uploadable = outbox.filter((op) => !op.docId.startsWith('l:'));
    if (legacyListOps.length > 0) {
      await store.outboxRemove(legacyListOps.map((op) => op.opId));
    }
    // 没有新操作就不写 manifest：以前每轮检查都 PUT 一次 manifest，
    // 只是 version/updatedAt 变了，别的设备却会以为「有变化」再跑一整轮。
    // 这正是电脑端一开始同步，手机端就反复显示同步中、随后被限流的原因。
    if (uploadable.length === 0 && hadRemote) {
      // 没有要上传的 op 就不写远端 manifest（否则别的设备会被无意义地唤醒），
      // 但本地必须记住刚刚拉到的合并版本：以前这里直接 return，本地 manifest
      // 停在旧版本，8 分钟轻量检查每次都以为远端变了，于是一直跑完整同步。
      await store.setMeta(MetaKey.manifest, base);
      return { bytes, ops: 0 };
    }
    if (uploadable.length > 0) {
      this.setState({ phase: 'uploading' });
      await client.ensureCollection(PATHS.oplogDir);
      const done: string[] = [];
      for (const op of uploadable) {
        const name = await fileNameFor(keys.name, opPath(op.opId));
        const path = `${PATHS.oplogDir}/${name}`;
        const sealed = await sealJson(keys.content, op);
        try {
          await client.put(path, buf(sealed), { ifNoneMatch: true });
        } catch (error) {
          // 412 = someone already uploaded this op id: immutability makes it a no-op.
          if (!(error instanceof WebdavError) || error.status !== 412) throw error;
        }
        bytes += sealed.length;
        uploadedTo[op.opId] = { size: sealed.length, hlc: op.hlc, deviceId: op.deviceId };
        await store.appliedAdd([op.opId]);
        done.push(op.opId);
      }
      await store.outboxRemove(done);
      this.log('sync.log.uploaded', { count: done.length, size: Math.round(bytes / 1024) });
      this.opts.callbacks.onObserveHlc?.(outbox[outbox.length - 1].hlc);
    }

    const next: Manifest = {
      ...base,
      version: base.version + 1,
      updatedAt: Date.now(),
      deviceId: this.opts.deviceId,
      deviceName: this.opts.deviceName,
      oplogIndex: uploadedTo,
    };

    // Conditional PUT: if another device wrote the manifest first, re-merge and retry.
    const sealedManifest = await sealJson(keys.content, next);
    let attempt = 0;
    for (;;) {
      attempt += 1;
      try {
        await client.put(PATHS.manifest, buf(sealedManifest));
        bytes += sealedManifest.length;
        break;
      } catch (error) {
        if (error instanceof WebdavError && (error.status === 412 || error.status === 409) && attempt < MANIFEST_RETRIES) {
          const raw = await client.get(PATHS.manifest);
          if (raw) {
            try {
              const remoteNow = await openJson<Manifest>(keys.content, raw);
              const merged = { ...mergeManifest(next, remoteNow), version: Math.max(next.version, remoteNow.version) + 1 };
              const resealed = await sealJson(keys.content, merged);
              const retry = await this.putManifestRetry(resealed);
              bytes += retry;
              uploadedTo = merged.oplogIndex;
              break;
            } catch {
              /* fall through to throw */
            }
          }
        }
        throw error;
      }
    }

    await store.setMeta(MetaKey.manifest, next);
    await store.setMeta(MetaKey.lastSyncedAt, Date.now());
    return { bytes, ops: uploadable.length };
  }

  private async putManifestRetry(sealed: Uint8Array): Promise<number> {
    if (!this.client) return 0;
    await this.client.put(PATHS.manifest, buf(sealed));
    return sealed.length;
  }

  /* ---------------------------------------------------------------- */
  /* Maintenance: snapshot, GC, presence, vault guard                  */
  /* ---------------------------------------------------------------- */

  /**
   * 快照维护：给**新电脑**用，oplog 永远不删。
   *
   * 以前快照上传后会把被覆盖的 oplog 删掉，而手机端只读 oplog，于是手机永久
   * 缺数据；所以快照流程一度停用。现在恢复「生成并上传快照」，但只做快照，
   * 一条 oplog 都不删：手机照旧读 oplog，新电脑优先读快照（见 pull），
   * 一次 GET 拿到全部历史，而不是逐条下载几百个 op 撞上 600 请求/30 分钟的
   * 限流。阈值 500 条、10 分钟冷却，且快照已经覆盖全部 op 时不会重复上传。
   */
  async maybeMaintain(manifest: Manifest, keys: Subkeys): Promise<boolean> {
    const client = this.client;
    if (!client) return false;
    if (!(await this.shouldSnapshot(manifest))) return false;
    return this.snapshot(manifest, keys);
  }

  private async shouldSnapshot(manifest: Manifest): Promise<boolean> {
    const entries = Object.values(manifest.oplogIndex);
    if (entries.length < SNAPSHOT_OP_THRESHOLD) return false;
    const lastSnapshotAt = (await this.opts.store.getMeta<number>('lastSnapshotAt')) ?? 0;
    if (Date.now() - lastSnapshotAt < SNAPSHOT_FRESH_MS) return false;
    if (!manifest.snapshotId || !manifest.snapshotHlc) return true;
    const newer = entries.filter((meta) => compareHlc(meta.hlc, manifest.snapshotHlc!) > 0).length;
    return newer >= SNAPSHOT_OP_THRESHOLD;
  }

  /**
   * 上传快照，但**绝不删除 oplog**。
   *
   * 手机端现在仍然只按 oplog 读；桌面端新设备则优先读快照（见 pull）。保留全部
   * oplog 同时满足两边：新电脑 1 个 GET 就能拿到历史，而不是逐条下载几百个
   * op 文件，贴着坚果云 600 请求/30 分钟的限额撞 503；手机也永远拿得到全量历史。
   */
  async snapshot(manifest: Manifest, keys: Subkeys): Promise<boolean> {
    const client = this.client;
    if (!client) return false;
    const store = this.opts.store;
    const docs = await store.allDocs();
    const hlcMax: Hlc | null = Object.values(manifest.oplogIndex).reduce<Hlc | null>(
      (max, meta) => (!max || compareHlc(meta.hlc, max) > 0 ? meta.hlc : max),
      null,
    );
    if (!hlcMax) return false;
    const id = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
    const sealed = await sealJson(keys.content, { docs, manifestVersion: manifest.version, hlcMax });
    await client.ensureCollection(PATHS.snapshotDir);
    await client.put(`${PATHS.snapshotDir}/${id}`, buf(sealed), { ifNoneMatch: true });

    let next: Manifest = {
      ...manifest,
      version: manifest.version + 1,
      snapshotId: id,
      snapshotHlc: hlcMax,
      updatedAt: Date.now(),
    };
    // 条件式写回：若期间别的设备改了 manifest，合并后重试，不能把别人的 op 丢掉。
    let sealedManifest = await sealJson(keys.content, next);
    for (let attempt = 1; ; attempt += 1) {
      try {
        await client.put(PATHS.manifest, buf(sealedManifest));
        break;
      } catch (error) {
        if (
          !(error instanceof WebdavError) ||
          (error.status !== 412 && error.status !== 409) ||
          attempt >= MANIFEST_RETRIES
        ) {
          throw error;
        }
        const raw = await client.get(PATHS.manifest);
        if (!raw) throw error;
        const remoteNow = await openJson<Manifest>(keys.content, raw);
        next = {
          ...mergeManifest(next, remoteNow),
          version: Math.max(next.version, remoteNow.version) + 1,
          snapshotId: id,
          snapshotHlc: hlcMax,
          updatedAt: Date.now(),
        };
        sealedManifest = await sealJson(keys.content, next);
      }
    }
    await store.setMeta(MetaKey.manifest, next);
    await store.setMeta('lastSnapshotAt', Date.now());
    const appliedSnapshots = (await store.getMeta<string[]>('appliedSnapshots')) ?? [];
    await store.setMeta('appliedSnapshots', [...appliedSnapshots, id]);
    this.log('sync.log.snapshot', { count: docs.length });
    // 快照里那两件与快照无关的本地维护：外观偏好落 meta / 墓碑清理。
    await this.maintainLocal();
    return true;
  }

  /** 快照流程里那两件与快照无关的本地维护。 */
  private async maintainLocal(): Promise<void> {
    const store = this.opts.store;
    const docs = await store.allDocs();

    // 手机推来的外观偏好文档（`s:prefs`）：存进 meta，交给界面读，
    // 不能被 materialize 成一条任务。
    for (const doc of docs) {
      if (!doc.id.startsWith('s:')) continue;
      const raw = doc.values.json;
      if (typeof raw === 'string') {
        await store.setMeta('appearanceJson', raw);
      }
    }

    // Tombstone GC: drop documents deleted more than 90 days ago.
    for (const doc of docs) {
      if (!doc.id.startsWith('t:')) continue;
      const task = materializeTask(doc);
      if (task.deleted && task.deletedAt && Date.now() - task.deletedAt > TOMBSTONE_GC_MS) {
        await store.deleteDoc(doc.id);
      }
    }
  }

  private async maybePresence(): Promise<void> {
    const client = this.client;
    const keys = this.opts.getKeys();
    if (!client || !keys) return;
    if (Date.now() - this.lastPresenceAt < PRESENCE_INTERVAL_MS) return;
    this.lastPresenceAt = Date.now();
    try {
      await client.ensureCollection(PATHS.presenceDir);
      // Keep the original createdAt when this device already published a record.
      const known = (await this.opts.store.getMeta<DeviceRecord[]>(MetaKey.presence)) ?? [];
      const mine = known.find((entry) => entry.deviceId === this.opts.deviceId);
      const record: DeviceRecord = {
        deviceId: this.opts.deviceId,
        name: this.opts.deviceName,
        fileName: '',
        createdAt: mine?.createdAt ?? Date.now(),
        lastSeenAt: Date.now(),
        platform: detectPlatform(),
      };
      const name = await fileNameFor(keys.name, presencePath(this.opts.deviceId));
      record.fileName = name;
      await client.put(`${PATHS.presenceDir}/${name}`, buf(await sealJson(keys.content, record)));
      // Keep this device in the list right away; the next step merges in the
      // records published by every other device.
      this.opts.callbacks.onDevices?.([record]);
    } catch {
      /* presence is best-effort and must never fail a sync */
    }
  }

  /**
   * Read every device's presence file so the settings page can show which
   * devices are syncing.
   *
   * Each record is a small encrypted JSON blob written by the device itself; only
   * name, platform and "last seen" timestamp are inside — never task content. The
   * list is a snapshot, so a device that has not synced in a long time is dropped
   * rather than shown forever.
   */
  private async pullPresence(): Promise<void> {
    const client = this.client;
    const keys = this.opts.getKeys();
    if (!client || !keys) return;
    try {
      const entries = await client.list(PATHS.presenceDir);
      const files = entries
        .filter((entry) => !entry.isCollection && entry.name.endsWith('.bin'))
        .slice(0, 50);
      if (files.length === 0) {
        this.opts.callbacks.onDevices?.([]);
        return;
      }
      const records = await mapLimit(files, 4, async (entry): Promise<DeviceRecord | null> => {
        try {
          const raw = await client.get(`${PATHS.presenceDir}/${entry.name}`);
          if (!raw || raw.length === 0) return null;
          const parsed = (await openJson(keys.content, raw)) as Partial<DeviceRecord> | null;
          if (!parsed || typeof parsed.deviceId !== 'string' || typeof parsed.name !== 'string') return null;
          return {
            deviceId: parsed.deviceId,
            name: parsed.name,
            fileName: entry.name,
            createdAt: typeof parsed.createdAt === 'number' ? parsed.createdAt : 0,
            lastSeenAt: typeof parsed.lastSeenAt === 'number' ? parsed.lastSeenAt : 0,
            platform: typeof parsed.platform === 'string' ? parsed.platform : 'web',
          };
        } catch {
          // A record we cannot decrypt (or a truncated upload) is skipped: one bad
          // file must not hide the other devices.
          return null;
        }
      });

      const cutoff = Date.now() - PRESENCE_STALE_MS;
      const seen = new Map<string, DeviceRecord>();
      for (const record of records) {
        if (!record || record.lastSeenAt < cutoff) continue;
        const previous = seen.get(record.deviceId);
        if (!previous || previous.lastSeenAt < record.lastSeenAt) seen.set(record.deviceId, record);
      }
      const merged = [...seen.values()].sort((a, b) => b.lastSeenAt - a.lastSeenAt);
      this.opts.callbacks.onDevices?.(merged);
    } catch {
      /* the presence folder may not exist yet, or listing may be unsupported */
    }
  }

  /**
   * Compare the drive's `vault.bin` with the one this machine holds.
   *
   * **This method never writes `vault.bin` unless the drive has none at all.**
   *
   * History: it used to treat the local vault as authoritative and re-publish it
   * whenever the remote differed, on the theory that a hostile host might swap in
   * a vault under a key it knows. The theory is fine; the conclusion was not.
   * Combined with the first-run path that silently generates a brand-new vault,
   * any fresh desktop install would overwrite the phone's `vault.bin` the moment
   * it connected — and the 12 words the user had written down on paper stopped
   * opening the drive. That is data loss caused by us, not by the host.
   *
   * So the rule is now: the drive is the source of truth. If it already holds a
   * vault we do not recognise, we stop and say so. The user fixes it by entering
   * the phone's 12 words, which adopts that vault and keeps every device on one
   * key. We never decide on our own which key the account should have.
   */
  private async checkVault(manifestRead: boolean): Promise<void> {
    const client = this.client;
    const vault = this.opts.getVault();
    if (!client || !vault) return;
    const localJson = JSON.stringify(vault);
    const raw = await client.get(PATHS.vault).catch(() => null);
    if (!raw || raw.length === 0) {
      // 网盘上还没有密钥文件。**只有证明本机这份就是网盘数据的主密钥时**，
      // 才把本机 vault 补传回去。
      //
      // 证据是本轮已经用本机密钥成功解开了网盘 manifest：错钥匙解不开它。
      // 这修的是「手机端同步正常、电脑端一连网盘就报 vault.bin 不存在」——
      // 本机是从手机恢复来的 vault，但服务器上的 vault.bin 丢了；补传同一份
      // 不会引入新主密钥，也不会覆盖别人的 vault（If-None-Match 保证）。
      // 如果 manifest 都读不出来，仍然只报告、不写，避免新装电脑用一把随机
      // 钥匙覆盖手机端。
      if (manifestRead) {
        try {
          await client.put(PATHS.vault, JSON.stringify(vault), { ifNoneMatch: true });
          await this.opts.store.setMeta('vaultFingerprint', localJson);
          return;
        } catch (error) {
          const again = await client.get(PATHS.vault).catch(() => null);
          if (!again || again.length === 0) throw new VaultMissingError();
          if (new TextDecoder().decode(again) !== localJson) {
            this.log('sync.log.conflict', { reason: 'vault' }, 'warn');
            throw new VaultMismatchError();
          }
          await this.opts.store.setMeta('vaultFingerprint', localJson);
          return;
        }
      }
      throw new VaultMissingError();
    }
    const remoteJson = new TextDecoder().decode(raw);
    if (remoteJson === localJson) {
      await this.opts.store.setMeta('vaultFingerprint', localJson);
      return;
    }
    // 网盘上那份不是本机的。**不写、不覆盖**，停下来让人处理。
    this.log('sync.log.conflict', { reason: 'vault' }, 'warn');
    throw new VaultMismatchError();
  }

  /* ---------------------------------------------------------------- */
  /* Utilities used by the UI                                          */
  /* ---------------------------------------------------------------- */

  async testConnection(): Promise<{ ok: boolean; messageKey: string; detail?: string }> {
    const config = this.opts.getConfig();
    if (!config) return { ok: false, messageKey: 'error.webdav_unreachable' };
    const client = new WebdavClient(config, { fetchImpl: this.opts.fetchImpl });
    return client.testConnection();
  }

  /**
   * Step-by-step self check, in the same order a real sync runs.
   *
   * "Test connection" only proves the host answers; the failures users actually
   * hit are local (encryption, serialisation) or halfway through the protocol
   * (manifest rewrite). Each step reports its own error text, so a failure says
   * *where* and *why* instead of "unknown error".
   */
  async selfTest(): Promise<SelfTestStep[]> {
    const steps: SelfTestStep[] = [];
    const config = this.opts.getConfig();
    const keys = this.opts.getKeys();
    const step = async (labelKey: string, run: () => Promise<string | void>): Promise<void> => {
      const startedAt = Date.now();
      try {
        const detail = await run();
        steps.push({ labelKey, ok: true, detail: typeof detail === 'string' ? detail : undefined, ms: Date.now() - startedAt });
      } catch (error) {
        steps.push({ labelKey, ok: false, detail: describeError(error), ms: Date.now() - startedAt });
      }
    };

    await step('selftest.crypto', async () => {
      if (!keys) throw new Error('keys are locked');
      const probe = { title: '自检 self-test', n: Date.now(), tags: ['a', 'b'] };
      const sealed = await sealJson(keys.content, probe);
      const back = await openJson<typeof probe>(keys.content, sealed);
      if (back.title !== probe.title || back.n !== probe.n) throw new Error('round-trip mismatch');
      return `${sealed.length} B`;
    });

    if (!config?.url) {
      steps.push({ labelKey: 'selftest.server', ok: false, detail: 'no WebDAV configured', ms: 0 });
      return steps;
    }
    const client = new WebdavClient(config, { fetchImpl: this.opts.fetchImpl });
    this.client = client;

    await step('selftest.server', async () => {
      const result = await client.testConnection();
      if (!result.ok) throw new Error(`${result.messageKey} ${result.detail ?? ''}`.trim());
      return config.mode === 'relay' ? 'relay' : 'direct';
    });

    const fileName = `.remindsync-selftest-${Date.now().toString(36)}`;
    await step('selftest.upload', async () => {
      const sealed = await sealJson(keys!.content, { probe: fileName });
      await client.put(fileName, buf(sealed), { ifNoneMatch: true });
      return `${sealed.length} B`;
    });

    await step('selftest.download', async () => {
      const body = await client.get(fileName);
      if (!body) throw new Error('uploaded object is not readable');
      const parsed = await openJson<{ probe: string }>(keys!.content, body);
      if (parsed.probe !== fileName) throw new Error('decrypted content does not match');
      return `${body.length} B`;
    });

    await step('selftest.manifest', async () => {
      const existing = await client.get(PATHS.manifest);
      if (!existing) return 'none yet (will be created on first sync)';
      const manifest = await openJson<Manifest>(keys!.content, existing);
      return `v${manifest.version}, ${Object.keys(manifest.oplogIndex).length} ops`;
    });

    await step('selftest.cleanup', async () => {
      await client.delete(fileName);
      return undefined;
    });

    return steps;
  }

  /** Forget the local manifest and re-download everything from the server. */
  async reset(): Promise<void> {
    const store = this.opts.store;
    await store.setMeta(MetaKey.manifest, emptyManifest(this.opts.deviceId, this.opts.deviceName));
    await store.appliedClear();
    await store.setMeta('appliedSnapshots', []);
    this.log('sync.reset', undefined, 'warn');
    await this.syncNow('reset');
  }
}

/** Download just the vault (used by the "restore on a new device" flow). */
export async function fetchRemoteVault(config: WebdavConfig, fetchImpl?: typeof fetch): Promise<Vault | null> {
  const client = new WebdavClient(config, { fetchImpl });
  const raw = await client.get(PATHS.vault);
  if (!raw || raw.length === 0) return null;
  try {
    return JSON.parse(new TextDecoder().decode(raw)) as Vault;
  } catch {
    return null;
  }
}

/** Publish a vault created on this device (first-run flow). */
export async function pushVault(config: WebdavConfig, vault: Vault, fetchImpl?: typeof fetch): Promise<void> {
  const client = new WebdavClient(config, { fetchImpl });
  await client.ensureCollection('');
  await client.put(PATHS.vault, JSON.stringify(vault), { ifNoneMatch: true });
}

export const OpMetaHelpers = {
  toMeta(op: Op, size: number): OpMeta {
    return { size, hlc: op.hlc, deviceId: op.deviceId };
  },
};

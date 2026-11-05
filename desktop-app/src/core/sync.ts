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
import type { DeviceId, DeviceRecord, DocRecord, Hlc, Manifest, Op, OpMeta, SelfTestStep, SyncLogEntry, SyncProblem, SyncState, Vault, WebdavConfig } from './types';
import { compareHlc } from './hlc';
import { WebdavClient, WebdavError } from './webdav';
import { lanCheck, lanConfigFor, selectLanPeer } from './lan';
import type { LanPeer, LanSettings } from './lan';

export const SNAPSHOT_OP_THRESHOLD = 500;
export const SNAPSHOT_AGE_MS = 30 * 24 * 3600 * 1000;
export const OPLOG_GRACE_MS = 7 * 24 * 3600 * 1000;
export const TOMBSTONE_GC_MS = 90 * 24 * 3600 * 1000;
const MAX_LOG = 40;
const DOWNLOAD_CONCURRENCY = 4;
const MANIFEST_RETRIES = 3;
const PRESENCE_INTERVAL_MS = 5 * 60 * 1000;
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
 * Idle poll cadence: 15 minutes, matching the phone.
 *
 * The desktop used to poll every 60s (easing to 4 min). Two devices doing that
 * are what trips Jianguoyun's per-request limit; the phone now waits 15 minutes
 * between automatic passes, and the desktop has to be no more eager — a local
 * edit or a remote change still syncs immediately through `schedule()`.
 */
export const POLL_MIN_MS = 15 * 60_000;
export const POLL_MAX_MS = 15 * 60_000;
// 切到托盘/后台也保持 15 分钟这一档；桌面端没有手机那种「后台不发请求」的
// 生命周期，固定同一档比另设一个数更容易解释。
const POLL_HIDDEN_MS = 15 * 60_000;
/** 503 / 429 的冷却：这段时间里连轮询都按 30 分钟排，别越撞越久。 */
export const RATE_LIMIT_COOLDOWN_MS = 30 * 60_000;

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
   * 局域网优先：每次同步先看有没有已配对、指纹一致的设备。
   *
   * 返回 null/未开启时行为和以前完全一样——只走 WebDAV。
   */
  getLan?: () => LanSettings | null;
  /** 本机同步密钥指纹；拿不到（未解锁）就不走局域网。 */
  getFingerprint?: () => Promise<string | null>;
  /**
   * 本机共享目录的对端信息。对端推进 lan-share 的改动，要先由本机把它当
   * 网盘拉回本地库，否则「手机 → 电脑」只会停在磁盘上。
   */
  getSelfPeer?: () => LanPeer | null;
  /** 局域网请求走同源中继（桌面/浏览器）还是直连（测试/原生）。 */
  lanMode?: 'relay' | 'direct';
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
  private pollTimer: ReturnType<typeof setInterval> | null = null;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private running = false;
  private rerunRequested = false;
  private lastPresenceAt = 0;
  private channel: BroadcastChannel | null = null;
  private started = false;
  /**
   * Poll cadence. Consumer DAV hosts rate-limit aggressively (Jianguoyun allows
   * roughly 600 requests / 30 min), so an idle device backs off instead of
   * hammering the manifest every 30s; any local change or remote edit resets it.
   */
  private pollIntervalMs = POLL_MIN_MS;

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
    this.lastSyncedAtFromStore();
    this.updatePending();
    if (typeof window !== 'undefined') {
      window.addEventListener('online', this.onOnline);
      window.addEventListener('offline', this.onOffline);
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
    this.startPolling();
    await this.syncNow('startup');
  }

  stop(): void {
    this.started = false;
    if (this.debounceTimer) clearTimeout(this.debounceTimer);
    if (this.pollTimer) clearInterval(this.pollTimer);
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.debounceTimer = null;
    this.pollTimer = null;
    this.retryTimer = null;
    if (typeof window !== 'undefined') {
      window.removeEventListener('online', this.onOnline);
      window.removeEventListener('offline', this.onOffline);
      document.removeEventListener('visibilitychange', this.onVisibility);
    }
    this.channel?.close();
    this.channel = null;
  }

  private onOnline = () => {
    this.setState({ status: 'syncing', phase: 'idle', retryCount: 0, nextRetryAt: null });
    void this.syncNow('online');
  };

  private onOffline = () => {
    this.setState({ status: 'offline', phase: 'offline' });
  };

  private onVisibility = () => {
    if (document.visibilityState === 'visible') {
      this.startPolling();
      void this.syncNow('foreground');
    } else {
      this.startPolling();
    }
  };

  private startPolling(): void {
    if (this.pollTimer) clearInterval(this.pollTimer);
    const visible = typeof document === 'undefined' || document.visibilityState === 'visible';
    const interval = visible ? this.pollIntervalMs : POLL_HIDDEN_MS;
    this.pollTimer = setInterval(() => {
      void this.syncNow('poll');
    }, interval);
  }

  /** Widen the idle interval after a quiet run, reset it after any activity. */
  private tunePolling(hadActivity: boolean): void {
    const next = hadActivity
      ? POLL_MIN_MS
      : Math.min(POLL_MAX_MS, Math.round(this.pollIntervalMs * 1.6));
    if (next === this.pollIntervalMs) return;
    this.pollIntervalMs = next;
    this.startPolling();
  }

  private async lastSyncedAtFromStore(): Promise<void> {
    const at = await this.opts.store.getMeta<number>(MetaKey.lastSyncedAt);
    if (typeof at === 'number') this.setState({ lastSyncedAt: at });
  }

  /* ---------------------------------------------------------------- */
  /* Scheduling                                                        */
  /* ---------------------------------------------------------------- */

  /** Called after every local mutation: debounce, then push. */
  schedule(debounceMs = 2000): void {
    this.channel?.postMessage({ type: 'local-change' });
    if (this.debounceTimer) clearTimeout(this.debounceTimer);
    this.debounceTimer = setTimeout(() => {
      this.debounceTimer = null;
      void this.syncNow('debounce');
    }, debounceMs);
    if (this.pollIntervalMs !== POLL_MIN_MS) {
      this.pollIntervalMs = POLL_MIN_MS;
      this.startPolling();
    }
    void this.updatePending();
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
      const lanSettings = this.opts.getLan?.() ?? null;
      const fingerprint = (await this.opts.getFingerprint?.()) ?? null;
      const peer = selectLanPeer(lanSettings, fingerprint);
      let lanDone = false;

      /**
       * 先把自己的共享目录当网盘读一遍。
       *
       * 手机配对到电脑时，电脑这边可能没有「已配对设备」；但手机已经把它
       * 的改动推进了 lan-share。只靠与 peer 的同步会让这些改动停在磁盘上，
       * 所以只要局域网开着、共享端在跑，就先跟自己的共享目录同步一轮。
       */
      const self = this.opts.getSelfPeer?.() ?? null;
      if (lanSettings?.enabled && self && self.secret && self.keyFingerprint) {
        try {
          const counts = await this.runPass(lanConfigFor(self, { mode: this.lanMode }), keys);
          bytes += counts.bytes;
          ops += counts.ops;
        } catch (error) {
          this.recordProblem('sync.log.lan_self_failed', { reason: describeError(error).slice(0, 200) });
        }
      }

      if (peer) {
        this.setState({ transport: 'lan', transportName: peer.name });
        const check = await lanCheck(peer, { mode: this.lanMode, fetchImpl: this.opts.fetchImpl });
        if (check.ok) {
          try {
            const counts = await this.runPass(lanConfigFor(peer, { mode: this.lanMode }), keys);
            bytes += counts.bytes;
            ops += counts.ops;
            lanDone = true;
          } catch (error) {
            this.noteLanFallback(peer.name, 'lan.error.sync_failed', {}, describeError(error));
          }
        } else {
          this.noteLanFallback(peer.name, check.messageKey, check.args ?? {}, check.detail);
        }
      }

      if (!lanDone) {
        this.setState({ transport: 'remote', transportName: null });
        const counts = await this.runPass(config, keys);
        bytes += counts.bytes;
        ops += counts.ops;
      }

      this.setState({
        status: 'synced',
        phase: 'done',
        retryCount: 0,
        nextRetryAt: null,
        lastSyncedAt: Date.now(),
        bytesLastRun: bytes,
        opsLastRun: ops,
      });
      // Stay quiet when nothing happened: the diagnostics log should show events,
      // not one "already up to date" line every poll.
      this.tunePolling(ops > 0);
      // The outbox shrank during this run, so the pending badge must be
      // recomputed here — otherwise it keeps showing "4 pending" after a
      // successful upload until the next unrelated refresh.
      await this.updatePending();
      this.channel?.postMessage({ type: 'sync-completed' });
      void startedAt;
    } catch (error) {
      const key = error instanceof WebdavError ? error.messageKey : error instanceof CryptoError ? error.messageKey : 'error.unknown';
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
      // 坚果云一被撞就会连着拒，越试越久。同时把轮询拉长到最慢档，别让后台
      // 定时器在冷却期里继续敲门。
      const throttled =
        /\b(429|503)\b/.test(detail) || /too many requests|blockedtemporarily/i.test(detail);
      const rateLimitDelay = throttled
        ? RATE_LIMIT_COOLDOWN_MS
        : error instanceof WebdavError
          ? error.retryAfterMs
          : undefined;
      if (rateLimitDelay) {
        const delay = rateLimitDelay;
        if (throttled) {
          // 冷却期内轮询也按同一个 30 分钟排；下一次自动请求正好在冷却结束时。
          this.pollIntervalMs = RATE_LIMIT_COOLDOWN_MS;
          this.startPolling();
        }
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

  private get lanMode(): 'relay' | 'direct' {
    return this.opts.lanMode ?? 'relay';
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
    const pushed = await this.push(pulled.manifest, keys);
    await this.opts.store.setMeta(MetaKey.lastSyncedAt, Date.now());
    await this.maybeMaintain(pulled.manifest, keys);
    await this.maybePresence();
    await this.pullPresence();
    await this.checkVault();
    return { bytes: pulled.bytes + pushed.bytes, ops: pulled.ops + pushed.ops };
  }

  /** 局域网这一轮没走成：把回退本身和具体原因都写进「最近问题」。 */
  private noteLanFallback(
    name: string,
    messageKey: string,
    args: Record<string, string | number>,
    detail?: string,
  ): void {
    this.recordProblem('sync.log.lan_fallback', { name });
    this.recordProblem(messageKey, args, detail);
  }

  private recordProblem(
    messageKey: string,
    args?: Record<string, string | number>,
    detail?: string,
  ): void {
    const entry: SyncProblem = { at: Date.now(), messageKey, args, detail };
    const problems = [entry, ...(this.state.problems ?? [])].slice(0, 5);
    this.setState({ problems });
    this.log(messageKey, args, 'warn');
  }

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
            let target = docs.get(incoming.id);
            if (!target) {
              target = emptyDoc(incoming.id);
              docs.set(incoming.id, target);
            }
            const result = mergeDoc(target, incoming);
            if (result.changed) touched.push(incoming.id);
          }
          await store.putDocs(snapshot.docs.map((d) => docs.get(d.id)).filter((d): d is DocRecord => Boolean(d)));
          await store.setMeta('appliedSnapshots', [...snapshotApplied, remote.snapshotId]);
          if (touched.length > 0) this.opts.callbacks.onState(this.state, touched);
          this.log('sync.log.merged', { count: touched.length });
          opCount += touched.length;
        } catch {
          this.log('error.corrupt', { reason: 'snapshot' }, 'warn');
        }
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
      if (ops.length > 0) {
        this.setState({ phase: 'merging' });
        const outcome = await mergeOps(store, ops);
        for (const op of ops) this.opts.callbacks.onObserveHlc?.(op.hlc);
        opCount += outcome.merged;
        this.log('sync.log.downloaded', { count: outcome.merged });
        if (outcome.changedDocs.length > 0) this.opts.callbacks.onState(this.state, outcome.changedDocs);
      }
    }

    const merged = mergeManifest(localManifest, remote);
    return { manifest: merged, remote, bytes, ops: opCount };
  }

  /* ---------------------------------------------------------------- */
  /* Push                                                              */
  /* ---------------------------------------------------------------- */

  private async push(base: Manifest, keys: Subkeys): Promise<{ bytes: number; ops: number }> {
    const store = this.opts.store;
    const client = this.client;
    if (!client) throw new Error('sync not configured');
    const outbox = await store.outboxAll();
    let bytes = 0;
    let uploadedTo = { ...base.oplogIndex };

    if (outbox.length > 0) {
      this.setState({ phase: 'uploading' });
      await client.ensureCollection(PATHS.oplogDir);
      const done: string[] = [];
      for (const op of outbox) {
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
    return { bytes, ops: outbox.length };
  }

  private async putManifestRetry(sealed: Uint8Array): Promise<number> {
    if (!this.client) return 0;
    await this.client.put(PATHS.manifest, buf(sealed));
    return sealed.length;
  }

  /* ---------------------------------------------------------------- */
  /* Maintenance: snapshot, GC, presence, vault guard                  */
  /* ---------------------------------------------------------------- */

  /** Collapse the oplog into a snapshot once it grows, then GC old ops. */
  async maybeMaintain(manifest: Manifest, keys: Subkeys): Promise<boolean> {
    const client = this.client;
    if (!client) return false;
    const stale = await this.shouldSnapshot(manifest);
    if (!stale) return false;
    try {
      return await this.snapshot(manifest, keys);
    } catch (error) {
      // 快照失败（限流、网络、权限）之后**必须**把时间戳写掉再抛：
      // 否则 lastSnapshotAt 永远停在上次成功那一刻，shouldSnapshot 每轮都返回
      // true，于是每一轮同步都要重新传一遍快照——几次就能把网盘刷到限流，
      // 而限流又让快照继续失败，形成自己喂自己的死循环。
      await this.opts.store.setMeta('lastSnapshotAt', Date.now());
      this.log('sync.log.snapshot', { count: -1 });
      throw error;
    }
  }

  private async shouldSnapshot(manifest: Manifest): Promise<boolean> {
    const entries = Object.values(manifest.oplogIndex);
    if (entries.length === 0) return false;
    if (entries.length > SNAPSHOT_OP_THRESHOLD) return true;
    const oldest = entries.reduce((min, meta) => Math.min(min, meta.hlc.wallMs), Number.POSITIVE_INFINITY);
    const lastSnapshotAt = (await this.opts.store.getMeta<number>('lastSnapshotAt')) ?? 0;
    return Date.now() - oldest > SNAPSHOT_AGE_MS && Date.now() - lastSnapshotAt > SNAPSHOT_AGE_MS / 4;
  }

  async snapshot(manifest: Manifest, keys: Subkeys): Promise<boolean> {
    const client = this.client;
    if (!client) return false;
    const store = this.opts.store;
    const docs = await store.allDocs();
    const hlcMax: Hlc | null = Object.values(manifest.oplogIndex).reduce<Hlc | null>(
      (max, meta) => (!max || compareHlc(meta.hlc, max) > 0 ? meta.hlc : max),
      null,
    );
    const id = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
    const sealed = await sealJson(keys.content, { docs, manifestVersion: manifest.version, hlcMax });
    await client.ensureCollection(PATHS.snapshotDir);
    await client.put(`${PATHS.snapshotDir}/${id}`, buf(sealed), { ifNoneMatch: true });

    const next: Manifest = { ...manifest, version: manifest.version + 1, snapshotId: id, snapshotHlc: hlcMax, updatedAt: Date.now() };
    await client.put(PATHS.manifest, buf(await sealJson(keys.content, next)));
    await store.setMeta(MetaKey.manifest, next);
    await store.setMeta('lastSnapshotAt', Date.now());
    const appliedSnapshots = (await store.getMeta<string[]>('appliedSnapshots')) ?? [];
    await store.setMeta('appliedSnapshots', [...appliedSnapshots, id]);
    this.log('sync.log.snapshot', { count: docs.length });

    // GC: ops covered by the snapshot, older than the grace period.
    if (hlcMax) {
      const removable = Object.entries(next.oplogIndex).filter(
        ([, meta]) => compareHlc(meta.hlc, hlcMax) <= 0 && Date.now() - meta.hlc.wallMs > OPLOG_GRACE_MS,
      );
      for (const [opId] of removable.slice(0, 200)) {
        const name = await fileNameFor(keys.name, opPath(opId));
        await client.delete(`${PATHS.oplogDir}/${name}`).catch(() => undefined);
      }
    }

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
    return true;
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
   * A host that swaps vault.bin could hand the user a vault under the attacker's
   * key, which would silently re-encrypt everything to a key they know. We keep
   * our own vault and re-publish it whenever the drive holds something else.
   *
   * Re-publishing on *every* difference matters: the old version only did it when
   * the remote had changed since we last looked, so a drive that was left holding
   * one stale foreign vault stayed wrong forever. The desktop went on syncing with
   * its own key, and every other device — the phone — fetched that stale file and
   * reported "同步密钥不正确，或数据已损坏", because in fact no key opens it.
   */
  private async checkVault(): Promise<void> {
    const client = this.client;
    const vault = this.opts.getVault();
    if (!client || !vault) return;
    const localJson = JSON.stringify(vault);
    const raw = await client.get(PATHS.vault).catch(() => null);
    if (!raw || raw.length === 0) {
      await client.put(PATHS.vault, localJson, { ifNoneMatch: true }).catch(() => undefined);
      await this.opts.store.setMeta('vaultFingerprint', localJson);
      return;
    }
    const remoteJson = new TextDecoder().decode(raw);
    if (remoteJson === localJson) {
      await this.opts.store.setMeta('vaultFingerprint', localJson);
      return;
    }
    this.log('sync.log.conflict', { reason: 'vault' }, 'warn');
    // Our own vault is authoritative; re-publish it so the host cannot pin a foreign one.
    await client.put(PATHS.vault, localJson).catch(() => undefined);
    await this.opts.store.setMeta('vaultFingerprint', localJson);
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

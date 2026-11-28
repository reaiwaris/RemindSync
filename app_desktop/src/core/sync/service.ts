/**
 * 云同步服务。
 *
 * 这一层把「协议内核」和「界面」隔开：
 *
 *   · 协议内核（`sync.ts` / `crypto.ts` / `crdt.ts` / `webdav.ts`）是**协议权威**，
 *     和手机端 `app_flutter/lib/sync/` 说的是同一套话：同一个 `vault.bin`、
 *     同一套 Argon2id 派生、同一个信封格式、同一种 op。
 *   · 这一层负责桌面端自己的事：把 `TaskItem` 翻译成文档、把文档翻译回来、
 *     管住本地库（IndexedDB）、把状态告诉界面。
 *
 * ## 两端怎么对上
 *
 * | 概念       | 电脑端                          | 手机端                              |
 * | ---------- | ------------------------------- | ----------------------------------- |
 * | 保险库     | `vault.bin`（`wrapAlg` + `wraps`）| `vault.bin`（同一个结构）             |
 * | 钥匙       | 12 词恢复码 / 主口令            | 12 词恢复码 / 主口令                 |
 * | 任务       | `t:<uuid>` 文档                 | `t:<uuid>` 文档                      |
 * | 外观       | `s:prefs`（只有四支颜色）        | `s:prefs`                            |
 * | 目录       | `<地址>/<同步目录>`             | `<地址>/<同步目录>`                  |
 */

import { buildOp, taskDocId } from './crdt';
import {
  createVault,
  deriveSubkeys,
  isRecoveryWellFormed,
  keyFingerprint,
  normalizeRecovery,
  unlockVault,
  unlockVaultWithRecovery,
} from './crypto';
import { MetaKey, loadVault, mergeOps, openStore } from './db';
import { HlcClock } from './hlc';
import { PATHS, SyncEngine, describeError, fetchRemoteVault, pushVault } from './sync';
import { WebdavClient } from './webdav';
import { diffFields, fieldsToTask, taskToFields } from './adapter';
import type { Subkeys } from './crypto';
import type { DataStore } from './db';
import type { DeviceRecord, DocRecord, Op, SyncState, Vault, WebdavConfig } from './types';
import type { SyncSettings } from '../prefs';
import type { TaskItem } from '../task';

/** 本机在网盘上的样子：状态 + 设备 + 钥匙指纹。 */
export interface SyncStatus {
  /** 服务是否已经初始化完。 */
  ready: boolean;
  /** 网盘地址、账号、应用密码都填了没有。 */
  configured: boolean;
  /** 本地（或网盘上）有没有保险库。 */
  hasVault: boolean;
  /** 保险库已经打开、主密钥在手。 */
  unlocked: boolean;
  /** 主密钥指纹，用来核对「是不是同一把钥匙」。 */
  fingerprint: string | null;
  deviceId: string;
  deviceName: string;
  /** 实际用上的同步目录（发现出来的那个）。 */
  resolvedRoot: string;
  /** 同步引擎的状态。 */
  state: SyncState;
  /** 网盘上看见的设备。 */
  devices: DeviceRecord[];
  /** 正在做一件用户看得见的慢事（建保险库、首次同步……）。 */
  busy: boolean;
  /**
   * 「界面上一次看到的样子」准备好了没有。
   *
   * 没准备好之前不要往网盘上写：那时候还不知道哪些改动是本机的、
   * 哪些是刚从网盘上拉下来的。
   */
  baselineReady: boolean;
  /** 给用户看的一句话结果。 */
  message: string;
}

export interface DiagnosticStep {
  ok: boolean;
  label: string;
  detail: string;
}

const EMPTY_STATE: SyncState = {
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

function newDeviceId(): string {
  const bytes = new Uint8Array(6);
  crypto.getRandomValues(bytes);
  const suffix = Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
  return `desktop-${suffix}`;
}

function defaultDeviceName(): string {
  if (typeof navigator === 'undefined') return '这台电脑';
  const agent = navigator.userAgent ?? '';
  if (/Windows/i.test(agent)) return 'Windows 电脑';
  if (/Mac OS X/i.test(agent)) return 'Mac';
  if (/Android/i.test(agent)) return 'Android 设备';
  if (/iPhone|iPad|iPod/i.test(agent)) return 'iPhone / iPad';
  if (/Linux/i.test(agent)) return 'Linux 电脑';
  return '这台电脑';
}

/**
 * 候选同步目录，最可能是电脑端那个的排在前面。
 *
 * 和手机端 `sync_controller.dart` 的 `_candidateRoots` 一样：
 * 地址自己带路径（`.../dav`）就不再猜；只填了主机名才先试 `dav/` 那一支。
 * 返回的是**相对地址**的路径，可以直接拼到地址后面。
 */
export function candidateRoots(settings: SyncSettings): string[] {
  const url = settings.url.trim().replace(/\/+$/, '');
  const typed = settings.root.trim().replace(/^\/+|\/+$/g, '');
  const names = typed.length > 0 ? [typed] : ['remindsync', ''];

  let path = '';
  try {
    path = new URL(url).pathname;
  } catch {
    path = '';
  }
  const prefixes = path === '' || path === '/' ? ['dav', ''] : [''];

  const roots: string[] = [];
  for (const prefix of prefixes) {
    for (const name of names) {
      const root = [prefix, name].filter((part) => part.length > 0).join('/');
      if (root.length > 0 && !roots.includes(root)) roots.push(root);
    }
  }
  return roots;
}

/** 界面上「同步中」那类状态的变化。 */
export type StatusListener = (status: SyncStatus) => void;
/** 远端来了新任务。 */
export type TaskListener = (tasks: TaskItem[]) => void;

export class SyncService {
  private store: DataStore | null = null;
  private vault: Vault | null = null;
  private masterKey: Uint8Array | null = null;
  private keys: Subkeys | null = null;
  private clock: HlcClock | null = null;
  private engine: SyncEngine | null = null;
  private config: WebdavConfig | null = null;
  private settings: SyncSettings = { url: '', username: '', password: '', root: '', credential: '', deviceName: '' };
  private deviceId = '';
  private deviceName = '';
  private resolvedRoot = '';
  private fingerprint: string | null = null;
  /** 界面上一次看到的样子——本地改动拿它当基准。 */
  private baselineFields = new Map<string, Record<string, unknown>>();
  /** 基准准备好了没有：没准备好之前不要往网盘上写。 */
  private baselineReady = false;
  private reloadTimer: ReturnType<typeof setTimeout> | null = null;
  private statusListeners = new Set<StatusListener>();
  private taskListeners = new Set<TaskListener>();

  private status: SyncStatus = {
    ready: false,
    configured: false,
    hasVault: false,
    unlocked: false,
    fingerprint: null,
    deviceId: '',
    deviceName: '',
    resolvedRoot: '',
    state: EMPTY_STATE,
    devices: [],
    busy: false,
    baselineReady: false,
    message: '',
  };

  /* ---------------------------------------------------------------- */
  /* 订阅                                                              */
  /* ---------------------------------------------------------------- */

  onStatus(listener: StatusListener): () => void {
    this.statusListeners.add(listener);
    listener(this.status);
    return () => {
      this.statusListeners.delete(listener);
    };
  }

  onTasks(listener: TaskListener): () => void {
    this.taskListeners.add(listener);
    return () => {
      this.taskListeners.delete(listener);
    };
  }

  getStatus(): SyncStatus {
    return this.status;
  }

  private emit(): void {
    for (const listener of this.statusListeners) {
      try {
        listener(this.status);
      } catch {
        // 一个订阅者出错不该拖垮同步。
      }
    }
  }

  /* ---------------------------------------------------------------- */
  /* 启动                                                              */
  /* ---------------------------------------------------------------- */

  /**
   * 打开本地库、把设备信息读出来。
   *
   * 这一步**不联网**：没有钥匙就什么也做不了，先把本地的状态摆好。
   */
  async init(settings: SyncSettings): Promise<SyncStatus> {
    const previousUrl = this.settings.url.trim().replace(/\/+$/, '');
    const previousRoot = this.settings.root.trim();
    this.settings = { ...settings };
    this.store = await openStore();

    this.deviceId = (await this.store.getMeta<string>(MetaKey.deviceId)) ?? newDeviceId();
    await this.store.setMeta(MetaKey.deviceId, this.deviceId);
    this.deviceName =
      settings.deviceName.trim() ||
      (await this.store.getMeta<string>(MetaKey.deviceName)) ||
      defaultDeviceName();
    await this.store.setMeta(MetaKey.deviceName, this.deviceName);

    const clockState = await this.store.getMeta<{ wallMs: number; counter: number }>(MetaKey.clock);
    this.clock = new HlcClock({ deviceId: this.deviceId });
    this.clock.restore(clockState ? { ...clockState, deviceId: this.deviceId } : null);

    this.vault = await loadVault(this.store);
    this.config = this.buildConfig(this.resolvedRoot || this.settings.root.trim());

    const urlChanged =
      previousUrl !== this.settings.url.trim().replace(/\/+$/, '') ||
      previousRoot !== this.settings.root.trim();
    if (urlChanged && this.isConfigured()) {
      this.resolvedRoot = '';
      await this.resolveRoot();
      this.config = this.buildConfig();
    }

    this.status = {
      ...this.status,
      ready: true,
      configured: this.isConfigured(),
      hasVault: Boolean(this.vault),
      unlocked: Boolean(this.keys),
      fingerprint: this.fingerprint,
      deviceId: this.deviceId,
      deviceName: this.deviceName,
      resolvedRoot: this.resolvedRoot,
    };
    this.emit();
    return this.status;
  }

  /**
   * 改了网盘设置之后调用。
   *
   * 不动保险库、不动钥匙——只是把新地址接上去，地址变了就重新找一次目录。
   */
  async configure(settings: SyncSettings): Promise<void> {
    const urlChanged =
      settings.url.trim() !== this.settings.url.trim() ||
      settings.root.trim() !== this.settings.root.trim();
    this.settings = { ...settings };
    this.config = this.buildConfig(this.resolvedRoot || settings.root.trim());
    this.status = { ...this.status, configured: this.isConfigured() };
    this.emit();

    if (urlChanged) {
      this.resolvedRoot = '';
      await this.resolveRoot();
      this.config = this.buildConfig();
    }
    // 已经解锁了就重启引擎，让它用上新地址。
    if (this.keys) await this.startEngine();
  }

  private requireStore(): DataStore {
    if (!this.store) throw new Error('同步还没准备好');
    return this.store;
  }

  private isConfigured(): boolean {
    const s = this.settings;
    return s.url.trim().length > 0 && s.username.trim().length > 0 && s.password.length > 0;
  }

  /**
   * 同步目录的发现顺序。
   *
   * 坚果云的 WebDAV 挂在 `/dav` 下面，而另一台设备可能只填了裸主机名——
   * 两边各写各的文件夹，永远同步不到一起。挨个试一遍，谁真的有
   * `vault.bin` 谁就是对的。
   */
  async resolveRoot(): Promise<string> {
    if (!this.isConfigured()) {
      this.resolvedRoot = this.settings.root.trim();
      return this.resolvedRoot;
    }
    for (const root of candidateRoots(this.settings)) {
      const client = new WebdavClient(this.buildConfig(root));
      try {
        const body = await client.get(PATHS.vault);
        if (body && body.length > 0) {
          this.resolvedRoot = root;
          this.status = { ...this.status, resolvedRoot: root };
          this.emit();
          return root;
        }
      } catch {
        // 试下一个。
      }
    }
    // 一个都没有：停在用户填的那个目录上，让「解锁」那一步去说
    // 「这里没有密钥文件」，而不是把地址悄悄换成猜出来的那个。
    this.resolvedRoot = this.settings.root.trim();
    this.status = { ...this.status, resolvedRoot: this.resolvedRoot };
    this.emit();
    return this.resolvedRoot;
  }

  private buildConfig(root?: string): WebdavConfig {
    const s = this.settings;
    const base = s.url.trim().replace(/\/+$/, '');
    return {
      url: base,
      username: s.username.trim(),
      password: s.password,
      root: (root ?? this.resolvedRoot ?? s.root).trim().replace(/^\/+|\/+$/g, ''),
      // 桌面端走本机中继：浏览器没法直接对第三方 WebDAV 发 PROPFIND。
      mode: 'relay',
      relayBase: typeof window !== 'undefined' ? window.location.origin : '',
    };
  }

  /* ---------------------------------------------------------------- */
  /* 钥匙                                                              */
  /* ---------------------------------------------------------------- */

  /**
   * 用「12 词恢复码」或「主口令」打开保险库。
   *
   * 两种凭据用的是同一个输入框：12 个有效单词是一份恢复码，
   * 否则就当口令处理。和手机端 `VaultFile.unlockWithCredential` 一个口径。
   */
  private async openVault(vault: Vault, credential: string): Promise<Uint8Array> {
    const words = normalizeRecovery(credential);
    if (isRecoveryWellFormed(words)) return unlockVaultWithRecovery(vault, words);
    return unlockVault(vault, credential);
  }

  /** 新建一个保险库，把 12 词恢复码交出去。 */
  async createVault(passphrase: string): Promise<string[]> {
    const store = this.requireStore();
    this.status = { ...this.status, busy: true, message: '正在建保险库…' };
    this.emit();
    try {
      await this.resolveRoot();
      this.config = this.buildConfig();

      const created = await createVault(passphrase, this.deviceName);
      this.vault = created.vault;
      this.masterKey = created.masterKey;
      this.keys = await deriveSubkeys(created.masterKey);
      this.fingerprint = await keyFingerprint(created.masterKey);
      await store.setMeta(MetaKey.vault, created.vault);

      // 保险库是协议里唯一明文存的文件，先把它推上去，
      // 否则另一台设备连「钥匙文件在不在」都答不上来。
      if (this.config) await pushVault(this.config, created.vault);

      this.status = {
        ...this.status,
        busy: false,
        hasVault: true,
        unlocked: true,
        fingerprint: this.fingerprint,
        message: '保险库建好了，把这 12 个词记下来',
      };
      this.emit();
      await this.startEngine();
      return created.recoveryWords;
    } catch (error) {
      this.status = { ...this.status, busy: false, message: `建保险库失败：${describeError(error)}` };
      this.emit();
      throw error;
    }
  }

  /** 打开保险库；网盘上还没同步过就先从网盘把保险库拿下来。 */
  async unlock(credential: string): Promise<void> {
    const store = this.requireStore();
    this.status = { ...this.status, busy: true, message: '正在解锁…' };
    this.emit();
    try {
      await this.resolveRoot();
      this.config = this.buildConfig();

      /**
       * 两把钥匙都试：
       *   ① 本机缓存的那份 vault.bin
       *   ② 网盘上现在那份
       *
       * 以前只试本机缓存。手机重新生成过恢复码之后，网盘上是新的、本机还留着旧的，
       * 于是「检查密钥」说能打开、「解锁」却报错——两个地方看的是不同的文件。
       * 现在两张都试，谁的钥匙对得上就用谁，并把它写回本机。
       */
      const remote = this.config ? await fetchRemoteVault(this.config).catch(() => null) : null;
      const candidates: Vault[] = [];
      if (this.vault) candidates.push(this.vault);
      if (remote) candidates.push(remote);
      if (candidates.length === 0) {
        throw new Error('网盘上还没有同步密钥：请先在另一台设备上同步一次，或者在这里新建一个');
      }

      let masterKey: Uint8Array | null = null;
      let used: Vault | null = null;
      let lastError: unknown = null;
      for (const candidate of candidates) {
        try {
          masterKey = await this.openVault(candidate, credential);
          used = candidate;
          break;
        } catch (error) {
          lastError = error;
        }
      }
      if (!masterKey || !used) throw lastError ?? new Error('钥匙打不开网盘上的保险库');
      if (used !== this.vault) {
        // 本机那份是旧的：换成网盘上这份，下次就不用再跑一遍这个循环。
        this.vault = used;
        await store.setMeta(MetaKey.vault, used);
      }

      this.masterKey = masterKey;
      this.keys = await deriveSubkeys(masterKey);
      this.fingerprint = await keyFingerprint(masterKey);

      this.status = {
        ...this.status,
        busy: false,
        hasVault: true,
        unlocked: true,
        fingerprint: this.fingerprint,
        message: '解锁了',
      };
      this.emit();
      await this.startEngine();
      await this.syncNow('unlock');
    } catch (error) {
      this.status = { ...this.status, busy: false, message: `解锁失败：${describeError(error)}` };
      this.emit();
      throw error;
    }
  }

  /**
   * 用已经记下的主密钥直接恢复解锁状态（启动时用）。
   *
   * 主密钥由 Electron 的 safeStorage 加密存在本机，这里只负责把它接上：
   * 派生内容/文件名子密钥、算指纹、起引擎、同步一次。
   * 打不开（换机器、换用户）就当没发生，静默回到未解锁。
   */
  async adoptMasterKey(masterKey: Uint8Array): Promise<boolean> {
    try {
      await this.resolveRoot();
      this.config = this.buildConfig();
      this.masterKey = masterKey;
      this.keys = await deriveSubkeys(masterKey);
      this.fingerprint = await keyFingerprint(masterKey);
      this.status = {
        ...this.status,
        busy: false,
        hasVault: true,
        unlocked: true,
        fingerprint: this.fingerprint,
        message: '已用本机记住的密钥解锁',
      };
      this.emit();
      await this.startEngine();
      return true;
    } catch {
      this.masterKey = null;
      this.keys = null;
      this.fingerprint = null;
      this.status = { ...this.status, unlocked: false };
      this.emit();
      return false;
    }
  }

  /** 当前主密钥（用来交给 safeStorage 记住）；未解锁时为 null。 */
  currentMasterKey(): Uint8Array | null {
    return this.masterKey ?? null;
  }

  /**
   * 同步诊断：把「为什么连不上」拆开说清楚。
   *
   * 用户遇到的情况通常是三种，界面上必须能分清：
   *  1. 网盘上根本没有 vault.bin（手机还没同步过）
   *  2. 有 vault.bin，但它不是手机上那份（以前测试留下的）
   *  3. vault.bin 对，但填的 12 个词 / 口令不对
   * 以前这三种都报「同步密钥不对」，等于什么都没说。
   */
  async explainVault(credential: string): Promise<string> {
    const lines: string[] = [];
    try {
      await this.resolveRoot();
      this.config = this.buildConfig();
    } catch (error) {
      return `连不上网盘：${describeError(error)}`;
    }
    if (!this.config) return '还没填网盘地址和账号。';

    lines.push(`服务器：${this.config.url}`);
    lines.push(`目录：${this.config.root || '（根目录）'}`);

    let remote: Vault | null = null;
    try {
      remote = await fetchRemoteVault(this.config);
    } catch (error) {
      return `${lines.join('\n')}\n读取 vault.bin 失败：${describeError(error)}`;
    }

    if (!remote) {
      lines.push('网盘上没有 vault.bin —— 手机还没同步过，或者同步目录填错了。');
      return lines.join('\n');
    }

    const wraps = remote.wraps ?? [];
    lines.push(
      `网盘上的 vault.bin：${wraps.length} 把锁（${wraps.map((wrap) => wrap.type).join(' / ') || '空'}）`,
    );
    if (remote.createdAt) {
      lines.push(`创建时间：${new Date(remote.createdAt).toLocaleString('zh-CN', { hour12: false })}`);
    }
    lines.push(`本机指纹：${this.fingerprint ?? '（未解锁）'}`);

    const words = normalizeRecovery(credential);
    const asWords = isRecoveryWellFormed(words);
    lines.push(`你填的：${asWords ? `12 个词（解开后 ${words.length} 个）` : '看起来是主口令'}`);

    try {
      const masterKey = this.openVault ? await this.openVault(remote, credential) : await unlockVault(remote, credential);
      const fingerprint = await keyFingerprint(masterKey);
      lines.push(`这把钥匙能打开网盘上的 vault.bin，指纹 ${fingerprint}。`);
      lines.push('结论：密钥没问题，可以直接点「解锁」。');
    } catch (error) {
      lines.push(`打不开：${describeError(error)}`);
      if (asWords) {
        lines.push('结论：这 12 个词和网盘上那份 vault.bin 不是一套。');
        lines.push('可能原因：网盘上是以前测试留下的库；或者手机上重新生成过恢复码。');
        lines.push('办法：在手机上「设置 → 云同步」重新生成恢复码，把新的 12 个词抄过来。');
      } else {
        lines.push('结论：这个口令打不开网盘上的库——它可能是用 12 个词建的，直接粘 12 个词。');
      }
    }
    return lines.join('\n');
  }

  /** 忘掉钥匙（保险库本身留在网盘上）。 */
  async lock(): Promise<void> {
    this.masterKey?.fill(0);
    this.masterKey = null;
    this.keys = null;
    this.fingerprint = null;
    this.engine?.stop();
    this.engine = null;
    this.status = {
      ...this.status,
      unlocked: false,
      fingerprint: null,
      state: EMPTY_STATE,
      message: '已锁定',
    };
    this.emit();
  }

  /* ---------------------------------------------------------------- */
  /* 引擎                                                              */
  /* ---------------------------------------------------------------- */

  private async startEngine(): Promise<void> {
    const store = this.requireStore();
    this.engine?.stop();
    this.engine = new SyncEngine({
      store,
      getConfig: () => this.config,
      getKeys: () => this.keys,
      getVault: () => this.vault,
      deviceId: this.deviceId,
      deviceName: this.deviceName,
      callbacks: {
        onState: (state, changedDocIds) => {
          this.status = { ...this.status, state };
          if (changedDocIds && changedDocIds.some((id) => id.startsWith('t:'))) {
            this.scheduleReload();
          }
          this.emit();
        },
        onObserveHlc: (hlc) => {
          this.clock?.observe(hlc);
          void this.persistClock();
        },
        onDevices: (devices) => {
          this.status = { ...this.status, devices };
          this.emit();
        },
      },
    });
    await this.engine.start();

    /**
     * 建立「界面基准」。
     *
     * **这是「界面上改的东西能推上去」的前置条件。** `useSync` 里那道
     * 「任务变了 → saveTasks」的 effect 第一件事就是看 `baselineReady`，
     * 没就绪就直接返回。以前只有**手动解锁**那条路会把它置起来
     * （`useSync.unlock` 自己调了 `mergeLocalTasks`），而启动时的静默解锁
     * （[adoptMasterKey]）和新建保险库（[createVault]）都不会。
     *
     * 后果很隐蔽：那两种情况下，用户在界面上加的任务、改的标题**一条都进不了
     * 文档库**，outbox 因此一直是空的 —— 而 outbox 为空正是「已同步」的判据。
     * 界面显示同步正常，手机端却永远收不到，而手机端推上来的东西这边照样能
     * 拉到（拉取不看这个标志）。表现出来就是「只有电脑→手机不同步」。
     *
     * 这里只**建立基准**，不把文档库的任务推给界面：界面手里那份可能还带着
     * 文档库里没有的任务（离线加的），提前覆盖掉，它们就再也没机会进文档库
     * 了。合并交给调用方的 `mergeLocalTasks`——那正是它的职责。
     */
    await this.loadTasks();
  }

  private async persistClock(): Promise<void> {
    if (!this.clock || !this.store) return;
    const peek = this.clock.peek();
    await this.store.setMeta(MetaKey.clock, { wallMs: peek.wallMs, counter: peek.counter });
  }

  /** 立刻同步一次。 */
  async syncNow(reason = 'manual'): Promise<SyncState> {
    if (!this.engine) throw new Error('还没解锁，没法同步');
    const state = await this.engine.syncNow(reason);
    // 同步成功就把上一次的错误清掉：
    // 否则会出现「同步完成」和「同步异常」同时挂在界面上。
    const clean = state.status === 'error' || state.lastError
      ? {}
      : { lastError: null, lastErrorDetail: null };
    this.status = { ...this.status, state, ...clean };
    this.emit();
    return state;
  }

  /**
   * 自检：把「连接 → 写入 → 密钥文件」挨个问一遍。
   *
   * 和手机端的 `diagnose()` 一样，每一步都答一个问题、报一个原因，
   * 用户不用去猜是哪一环断了。
   */
  async diagnose(): Promise<DiagnosticStep[]> {
    const steps: DiagnosticStep[] = [];
    if (!this.isConfigured()) {
      steps.push({ ok: false, label: '填写网盘', detail: '还缺服务器地址、账号或应用密码' });
      return steps;
    }
    await this.resolveRoot();
    const config = this.buildConfig();
    const client = new WebdavClient(config);

    // 1. 连得上吗
    try {
      await client.propfind('', '0');
      steps.push({ ok: true, label: '连接网盘', detail: `服务器认得这个账号（${config.root || '地址本身'}）` });
    } catch (error) {
      steps.push({ ok: false, label: '连接网盘', detail: describeError(error) });
      return steps;
    }

    // 2. 写得进去吗
    const probe = '.remindsync-probe';
    try {
      await client.put(probe, new TextEncoder().encode('ok'));
      await client.delete(probe);
      steps.push({ ok: true, label: '写入权限', detail: '可以写入网盘' });
    } catch (error) {
      steps.push({ ok: false, label: '写入权限', detail: describeError(error) });
    }

    // 3. 钥匙文件在不在
    try {
      const body = await client.get(PATHS.vault);
      steps.push(
        body && body.length > 0
          ? { ok: true, label: '同步密钥文件', detail: `网盘上找到了同步密钥（${body.length} 字节）` }
          : { ok: false, label: '同步密钥文件', detail: '网盘上还没有同步密钥：先在这台电脑上同步一次' },
      );
    } catch (error) {
      steps.push({ ok: false, label: '同步密钥文件', detail: describeError(error) });
    }
    return steps;
  }

  /* ---------------------------------------------------------------- */
  /* 任务：本地 ⇄ 文档                                                  */
  /* ---------------------------------------------------------------- */

  /**
   * 把文档库里的任务读出来。
   *
   * `previous` 用来保住用户已经看惯的顺序：认得的任务留在原位，
   * 新来的按分数索引排在后面。
   */
  async loadTasks(previous: TaskItem[] = []): Promise<TaskItem[]> {
    const store = this.requireStore();
    const docs = await store.allDocs();
    const tasks: TaskItem[] = [];
    for (const doc of docs) {
      if (!doc.id.startsWith('t:')) continue;
      const task = fieldsToTask(doc.id.slice(2), doc.values);
      if (task) tasks.push(task);
    }
    tasks.sort((a, b) => {
      const ao = orderOf(a.id);
      const bo = orderOf(b.id);
      return ao < bo ? -1 : ao > bo ? 1 : 0;
    });
    if (previous.length === 0) return this.rememberBaseline(tasks);

    const position = new Map(previous.map((task, index) => [task.id, index]));
    return this.rememberBaseline(
      tasks
        .map((task, index) => ({ task, index }))
        .sort((a, b) => {
          const pa = position.get(a.task.id);
          const pb = position.get(b.task.id);
          if (pa !== undefined && pb !== undefined) return pa - pb;
          if (pa !== undefined) return -1;
          if (pb !== undefined) return 1;
          return a.index - b.index;
        })
        .map((entry) => entry.task),
    );
  }

  /**
   * 记住「界面上一次看到的样子」。
   *
   * 本地改动是拿它当基准比的，而不是拿文档比：文档可能刚刚被别的设备改了，
   * 拿文档比会把那些改动当成「本机改的」再推回去，把人家的版本盖掉。
   */
  private rememberBaseline(tasks: TaskItem[]): TaskItem[] {
    this.baselineFields = new Map(tasks.map((task) => [task.id, taskToFields(task)]));
    this.baselineReady = true;
    this.status = { ...this.status, baselineReady: true };
    this.emit();
    return tasks;
  }

  /**
   * 把界面上的任务写回文档库。
   *
   * 只写真正变了的字段：一条 op 就是一次「这几个字段变了」，
   * 别的设备收到后按字段时间戳合并，两边同时改也不会互相覆盖。
   */
  async saveTasks(tasks: TaskItem[]): Promise<void> {
    const store = this.requireStore();
    if (!this.keys || !this.clock) return;

    const docs = new Map<string, DocRecord>();
    for (const doc of await store.allDocs()) docs.set(doc.id, doc);

    const builder = { deviceId: this.deviceId, clock: this.clock };
    const ops: Op[] = [];
    const seen = new Set<string>();

    for (const task of tasks) {
      seen.add(task.id);
      const docId = taskDocId(task.id);
      const doc = docs.get(docId);
      const next = taskToFields(task);
      if (!doc) {
        ops.push(
          buildOp(
            builder,
            docId,
            'create',
            Object.entries(next).map(([key, value]) => ({ key, value })),
          ),
        );
        continue;
      }
      const changes = diffFields(this.baselineFields.get(task.id) ?? doc.values, next);
      if (changes.length > 0) ops.push(buildOp(builder, docId, 'update', changes));
    }

    // 本地没了但文档还在的：留个墓碑，别的设备才知道它被删了。
    for (const [id, doc] of docs) {
      if (!id.startsWith('t:')) continue;
      if (seen.has(id.slice(2))) continue;
      if (doc.values.deleted === true) continue;
      ops.push(
        buildOp(builder, id, 'delete', [
          { key: 'deleted', value: true },
          { key: 'deletedAt', value: Date.now() },
        ]),
      );
    }

    if (ops.length === 0) return;
    await mergeOps(store, ops);
    await store.outboxPut(ops);
    await this.persistClock();
    this.engine?.schedule();
  }

  /**
   * 把「只有本机有」的任务并进文档库。
   *
   * 两边都有同一个任务时**以库里的为准**：库里那份刚跟网盘对过，
   * 可能是手机上的新版本。反过来把本机的旧版本推上去，只会把手机上
   * 刚改的东西盖掉。
   */
  async mergeLocalTasks(local: TaskItem[]): Promise<TaskItem[]> {
    const store = this.requireStore();
    if (!this.keys || !this.clock) return local;

    const docs = new Map<string, DocRecord>();
    for (const doc of await store.allDocs()) docs.set(doc.id, doc);

    const builder = { deviceId: this.deviceId, clock: this.clock };
    const ops: Op[] = [];
    for (const task of local) {
      const docId = taskDocId(task.id);
      if (docs.has(docId)) continue;
      const fields = taskToFields(task);
      ops.push(
        buildOp(
          builder,
          docId,
          'create',
          Object.entries(fields).map(([key, value]) => ({ key, value })),
        ),
      );
    }
    if (ops.length > 0) {
      await mergeOps(store, ops);
      await store.outboxPut(ops);
      await this.persistClock();
      this.engine?.schedule();
    }
    return this.loadTasks(local);
  }

  /** 把本机的优先级颜色推上去（只有四支颜色）。 */
  async pushAppearance(json: string): Promise<void> {
    const store = this.requireStore();
    if (!this.keys || !this.clock) return;
    const builder = { deviceId: this.deviceId, clock: this.clock };
    const op = buildOp(builder, 's:prefs', 'update', [{ key: 'json', value: json }]);
    await mergeOps(store, [op]);
    await store.outboxPut([op]);
    await this.persistClock();
    this.engine?.schedule();
  }

  private scheduleReload(): void {
    if (this.reloadTimer) clearTimeout(this.reloadTimer);
    this.reloadTimer = setTimeout(() => {
      this.reloadTimer = null;
      void this.reloadTasks();
    }, 180);
  }

  private async reloadTasks(): Promise<void> {
    if (this.taskListeners.size === 0) return;
    try {
      const tasks = await this.loadTasks();
      for (const listener of this.taskListeners) {
        try {
          listener(tasks);
        } catch {
          // 一个订阅者出错不该拖垮同步。
        }
      }
    } catch {
      // 读不出来就等下一轮。
    }
  }

  /** 引擎之外手动刷新一次任务列表。 */
  async refreshTasks(): Promise<TaskItem[]> {
    return this.loadTasks();
  }

  /** 停掉一切（关窗口时用）。 */
  dispose(): void {
    if (this.reloadTimer) clearTimeout(this.reloadTimer);
    this.reloadTimer = null;
    this.engine?.stop();
    this.engine = null;
    this.masterKey?.fill(0);
    this.masterKey = null;
    this.keys = null;
  }
}

/** 和手机端一样的顺序键。 */
function orderOf(taskId: string): string {
  let hash = 0x811c9dc5;
  for (let index = 0; index < taskId.length; index += 1) {
    hash = Math.imul(hash ^ taskId.charCodeAt(index), 0x01000193) >>> 0;
  }
  const alphabet = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  let value = hash;
  let out = '';
  for (let index = 0; index < 12; index += 1) {
    out += alphabet[value % alphabet.length];
    value = Math.floor(value / alphabet.length);
  }
  return out;
}

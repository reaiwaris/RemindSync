/**
 * Application store: the single place that owns mutable state and talks to the
 * core modules (crypto, CRDT, storage, sync, reminders).
 *
 * Flow of a user action:
 *   action -> build op(s) with a fresh HLC -> merge locally (optimistic, the UI
 *   never waits) -> append to the outbox -> debounce a sync -> recompute the
 *   notification window -> toast with undo.
 *
 * The master key lives in memory only. A reload therefore requires the
 * passphrase again, which is the honest default for an encrypted app.
 */

import { useSyncExternalStore } from 'react';
import {
  CryptoError,
  changePassphrase,
  createVault,
  deriveSubkeys,
  estimateStrength,
  fromB64,
  isRecoveryWellFormed,
  keyFingerprint,
  regenerateRecovery,
  toB64,
  unlockVault,
  unlockVaultWithRecovery,
} from '../core/crypto';
import type { Subkeys } from '../core/crypto';
import { HlcClock } from '../core/hlc';
import { REQUIRE_LICENSE_FOR_SYNC, entitlementOf, verifyLicense } from '../core/license';
import type { Entitlement, EntitlementStatus } from '../core/license';
import {
  APPEARANCE_META_KEY,
  applyAppearance,
  defaultAppearance,
  normalizeAppearance,
  readAppearance,
  resolveAppearanceSettings,
} from '../core/appearance';
import type { Appearance } from '../core/appearance';
import { rememberLook } from '../core/accent';
import {
  buildOp,
  createTaskEntries,
  diffTask,
  firstKey,
  keyBetween,
  listDocId,
  materializeList,
  materializeTask,
  subKey,
  taskDocId,
  uuid,
} from '../core/crdt';
import { planDelete } from '../core/delete';
import type { DeleteScope } from '../core/delete';
import { MemoryStore, MetaKey, mergeOps, openStore } from '../core/db';
import type { DataStore } from '../core/db';
import { SyncEngine, fetchRemoteVault, pushVault } from '../core/sync';
import { AI_DEFAULTS, AudioRecorder, parseWithAi, speechRecognitionAvailable, startSpeechRecognition, testAi, transcribeAudio } from '../core/ai';
import { isSoundMode, previewSound, type SoundMode } from '../audio';
import { isNativeApp, ensureNativeNotificationSetup, openExactAlarmSettings } from '../native';
import { isStaticSite } from '../site';
import {
  desktopAvailable,
  desktopBridge,
  desktopInfo,
  desktopLanStart,
  desktopLanStatus,
  desktopLanStop,
  setCloseToTray,
  setNativeTheme,
  setOpenAtLogin,
} from '../desktop';
import { emptyLanServerStatus, emptyLanState, lanCheck, lanPair, normalizeLanSettings } from '../core/lan';
import type { LanCheck, LanPairResult, LanSettings, LanState } from '../core/lan';
import { clearNativeSecret, loadNativeSecret, nativeSecretStore, saveNativeSecret } from '../device-key';
import type { SpeechSession } from '../core/ai';
import { ReminderScheduler, forceReloadLatest, notificationPermission, notificationSupported } from '../core/reminders';
import { buildIcs } from '../core/ics';
import { backupFileName, createBackup, downloadText, restoreBackup } from '../core/backup';
import { parseInput } from '../core/parser';
import { currentTimezone, noteDayKey } from '../core/time';
import { detectLocale, resolveLocale } from '../i18n';
import type {
  AiConfig,
  AiTaskDraft,
  DashRange,
  Density,
  DeviceId,
  DocRecord,
  Locale,
  Manifest,
  NotificationPlanItem,
  Op,
  Priority,
  SelfTestStep,
  SyncState,
  Task,
  TaskList,
  ThemeMode,
  Toast,
  Vault,
  WebdavConfig,
} from '../core/types';

/** 新建任务的默认提醒：提前 5 分钟（与手机端、任务编辑器一致）。 */
const DEFAULT_REMINDER_SECS = 300;

export type ViewName =
  | 'today'
  | 'folders'
  | 'lists'
  | 'calendar'
  | 'search'
  | 'dashboard'
  | 'completed'
  | 'trash'
  | 'settings';

export interface ToastInput {
  messageKey: string;
  args?: Record<string, string | number>;
  actionKey?: string;
  actionPayload?: unknown;
  ttl?: number;
}

export interface AppState {
  ready: boolean;
  initializing: boolean;
  hasVault: boolean;
  locked: boolean;
  /** True once first-run setup (or a restore) has finished. */
  onboarded: boolean;
  tasks: Task[];
  lists: TaskList[];
  locale: Locale;
  /** 生效主题：未授权时固定为 system，授权后回到用户选择。 */
  theme: ThemeMode;
  resolvedTheme: 'light' | 'dark';
  /** 生效密度：未授权时固定为 standard。 */
  density: Density;
  /** 用户选择并持久化的主题/密度，授权与否都原样保留。 */
  storedTheme: ThemeMode;
  storedDensity: Density;
  /** 生效的背景/毛玻璃/圆角/主题色（未授权时是应用默认值）。 */
  appearance: Appearance;
  /** 用户选择并持久化的外观，永远保留。 */
  storedAppearance: Appearance;
  weekStartMonday: boolean;
  /** Reminder sound: OS notification sound, the app's own chime, or silent. */
  notificationSound: SoundMode;
  sync: SyncState;
  devices: Array<{ deviceId: DeviceId; name: string; lastSeenAt: number; platform?: string; thisDevice?: boolean }>;
  webdav: WebdavConfig | null;
  /** 局域网优先开关、已配对设备、本机共享端状态。 */
  lan: LanState;
  /** 「及时同步」：应用可见时每 5 分钟只查一次 manifest（默认开）。 */
  quickSync: boolean;
  manifest: Manifest | null;
  view: ViewName;
  activeListId: string | null;
  editingTaskId: string | null;
  /**
   * 打开详情时正在看的是哪一天（日历传选中那天，其它页面为 null = 今天）。
   *
   * 「只删这一次」必须删用户看着的那一天，不能写死今天——在日历里删明天
   * 却跳过今天，那一天的卡当然还在，看着就像「删不掉」。
   */
  editingTaskDayAt: number | null;
  quickAddOpen: boolean;
  toasts: Toast[];
  notifications: { supported: boolean; permission: NotificationPermission | 'unsupported' };
  watched: NotificationPlanItem[];
  deviceId: DeviceId;
  deviceName: string;
  storageKind: 'indexeddb' | 'memory';
  now: number;
  lastError: string | null;
  /** Optional AI assistant configuration (off by default). */
  ai: AiConfig;
  /** Set while a self-check is running, so the UI can disable the button. */
  selfTesting: boolean;
  selfTest: SelfTestStep[] | null;
  /** A newer build has installed and is waiting to take over. */
  updateReady: boolean;
  /** True while a forced reload is in flight. */
  updating: boolean;
  /** Dictation state, shared by the quick-add bar and the settings page. */
  voice: { state: 'idle' | 'listening' | 'transcribing'; text: string; errorKey: string | null };
  /** Desktop shell (Electron) capabilities; all false in a plain browser. */
  desktop: {
    available: boolean;
    closeToTray: boolean;
    openAtLogin: boolean;
    version: string | null;
    electron: string | null;
    secureStorage: boolean;
    stayUnlocked: boolean;
    /** Absolute path of the executable that autostart points at. */
    loginItemPath: string | null;
  };
  /** True while the desktop shell is decrypting the stored device key. */
  autoUnlocking: boolean;
  /** Mobile notification readiness, filled in on launch. */
  nativeNotifications: { granted: boolean; exactAlarms: boolean; needsSettings: boolean };
  /**
   * 离线激活状态（爱发电买断码）。
   *
   * `info` 是**验签后**的许可信息；每次启动都从 meta 里读出原文重新验签，
   * 所以手改本地文件伪造不出已激活。
   */
  license: { info: import('../core/license').LicenseInfo; activatedAt: string } | null;
  /** 试用起点（首次运行写入）。 */
  trialStartedAt: string | null;
}


export class AppStore {
  private state: AppState = {
    ready: false,
    initializing: true,
    hasVault: false,
    locked: true,
    license: null,
    trialStartedAt: null,
    onboarded: false,
    tasks: [],
    lists: [],
    locale: 'zh-Hans',
    theme: 'system',
    resolvedTheme: 'light',
    density: 'standard',
    storedTheme: 'system',
    storedDensity: 'standard',
    appearance: { ...defaultAppearance },
    storedAppearance: { ...defaultAppearance },
    weekStartMonday: true,
    notificationSound: 'system',
    sync: {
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
    },
    devices: [],
    webdav: null,
    lan: { ...emptyLanState, server: { ...emptyLanServerStatus } },
    quickSync: true,
    manifest: null,
    view: 'today',
    activeListId: null,
    editingTaskId: null,
    editingTaskDayAt: null,
    quickAddOpen: false,
    toasts: [],
    notifications: { supported: notificationSupported(), permission: notificationPermission() },
    watched: [],
    deviceId: '',
    deviceName: '',
    storageKind: 'memory',
    now: Date.now(),
    lastError: null,
    ai: AI_DEFAULTS,
    selfTesting: false,
    selfTest: null,
    updateReady: false,
    updating: false,
    voice: { state: 'idle', text: '', errorKey: null },
    desktop: {
      available: false,
      closeToTray: true,
      openAtLogin: false,
      version: null,
      electron: null,
      secureStorage: false,
      stayUnlocked: false,
      loginItemPath: null,
    },
    autoUnlocking: false,
    nativeNotifications: { granted: false, exactAlarms: true, needsSettings: false },
  };

  private listeners = new Set<() => void>();
  private store: DataStore = new MemoryStore();
  private vault: Vault | null = null;
  private masterKey: Uint8Array | null = null;
  private keys: Subkeys | null = null;
  private clock: HlcClock | null = null;
  private engine: SyncEngine | null = null;
  private scheduler: ReminderScheduler | null = null;
  private tickTimer: ReturnType<typeof setInterval> | null = null;
  private mediaQuery: MediaQueryList | null = null;
  private history: Op[] = [];

  /* ---------------------------------------------------------------- */
  /* Subscription plumbing                                             */
  /* ---------------------------------------------------------------- */

  subscribe = (listener: () => void): (() => void) => {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  };

  getState = (): AppState => this.state;

  private emit(patch: Partial<AppState>): void {
    this.state = { ...this.state, ...patch };
    for (const listener of this.listeners) listener();
  }

  /* ---------------------------------------------------------------- */
  /* Boot                                                              */
  /* ---------------------------------------------------------------- */

  async init(): Promise<void> {
    const store = await openStore();
    this.store = store;
    // 「最近删除」只承诺一天：启动时把过期的彻底删掉，别让它悄悄堆着。
    await this.purgeTrash().catch(() => {});
    const deviceId = (await store.getMeta<DeviceId>(MetaKey.deviceId)) ?? randomDeviceId();
    await store.setMeta(MetaKey.deviceId, deviceId);
    const deviceName = (await store.getMeta<string>(MetaKey.deviceName)) ?? defaultDeviceName();
    await store.setMeta(MetaKey.deviceName, deviceName);
    const clockState = await store.getMeta<{ wallMs: number; counter: number; deviceId: DeviceId }>(MetaKey.clock);
    this.clock = new HlcClock({ deviceId });
    this.clock.restore(clockState ? { ...clockState, deviceId } : null);

    const vault = await store.getMeta<Vault>(MetaKey.vault);
    this.vault = vault ?? null;
    const storedTheme = (await store.getMeta<ThemeMode>(MetaKey.theme)) ?? 'system';
    const locale = (await store.getMeta<Locale>(MetaKey.locale)) ?? detectLocale();
    const storedDensity = (await store.getMeta<Density>(MetaKey.density)) ?? 'standard';
    // 外观的存储值只读出来；真正生效的那一份要等许可状态出来再算。
    const storedAppearance = await readAppearance(store);
    const effectiveAppearance = resolveAppearanceSettings(
      { theme: storedTheme, density: storedDensity, visual: storedAppearance },
      this.fullAccess,
    );
    const weekStart = (await store.getMeta<'monday' | 'sunday'>(MetaKey.weekStart)) ?? 'monday';
    // 「及时同步」默认开：只有明确存成 false 才关。
    const quickSync = (await store.getMeta<boolean>(MetaKey.quickSync)) !== false;
    const storedWebdav = (await store.getMeta<WebdavConfig>(MetaKey.webdav)) ?? null;
    // 静态网站没有本机中继：以前保存过的 relay 配置也要切回直连，否则保存后
    // 会把请求发到同源的 /dav，托管商回 405 Not Allowed。
    const webdav = storedWebdav && isStaticSite ? { ...storedWebdav, mode: 'direct' as const } : storedWebdav;
    // 局域网设置坏掉时回到「默认关」，绝不让一行 JSON 挡住启动。
    const lanSettings = normalizeLanSettings(await store.getMeta<LanSettings>(MetaKey.lan));
    const manifest = (await store.getMeta<Manifest>(MetaKey.manifest)) ?? null;
    const storedDevices = (await store.getMeta<AppState['devices']>(MetaKey.presence)) ?? [];    // Re-mark the current device on load: the persisted list predates this run,
    // and the flag is what the settings page uses to say "this device".
    const devices = storedDevices
      .map((entry) => ({ ...entry, thisDevice: entry.deviceId === deviceId }))
      .sort((a, b) => Number(b.thisDevice ?? false) - Number(a.thisDevice ?? false) || b.lastSeenAt - a.lastSeenAt);
    /**
     * Self-heal a half-finished guided setup.
     *
     * `createVault` deliberately does not mark onboarding complete — the recovery
     * code still has to be shown. But if the app is closed during that walkthrough
     * (or the vault came from a restore), the next launch would land on the very
     * first setup screen with a vault already in place: the passphrase step cannot
     * succeed and there is no way forward. A vault means the account exists, so
     * the remaining screens are informational; the recovery code stays available
     * from Settings → Security.
     */
    let onboarded = (await store.getMeta<boolean>(MetaKey.onboarded)) === true;
    if (vault && !onboarded) {
      onboarded = true;
      await store.setMeta(MetaKey.onboarded, true);
    }
    const ai = { ...AI_DEFAULTS, ...((await store.getMeta<Partial<AiConfig>>(MetaKey.ai)) ?? {}) };
    const storedSound = await store.getMeta<SoundMode>(MetaKey.notificationSound);
    const notificationSound: SoundMode = isSoundMode(storedSound) ? storedSound : 'system';

    this.emit({
      ready: true,
      initializing: false,
      hasVault: Boolean(vault),
      locked: Boolean(vault),
      onboarded,
      deviceId,
      deviceName,
      theme: effectiveAppearance.theme,
      locale,
      density: effectiveAppearance.density,
      storedTheme,
      storedDensity,
      appearance: effectiveAppearance.visual,
      storedAppearance,
      weekStartMonday: weekStart !== 'sunday',
      quickSync,
      webdav,
      lan: { ...lanSettings, server: { ...emptyLanServerStatus } },
      manifest,
      devices,
      storageKind: store.kind,
      resolvedTheme: resolveTheme(effectiveAppearance.theme),
      ai,
      notificationSound,
    });

    this.watchSystemTheme();
    this.applyDocumentTheme();
    applyAppearance(effectiveAppearance.visual);
    this.tickTimer = setInterval(() => this.onTick(), 30_000);

    /**
     * 许可状态在启动时读一次并**重新验签**。
     *
     * 这一步以前漏了：`loadLicense()` 写得完整，却没有任何地方调用——于是激活
     * 只在当次会话有效，重启就回到未激活，试用起点也从不落盘（永远「还剩 3 天」）。
     * 放在 ready 之后、同步引擎启动之前，权益判断在整条链路上就已经是最终值。
     */
    await this.loadLicense();

    // 已解锁时才能拿到指纹；锁着启动时也先把服务端拉起来（配对会返回
    // 409，界面会显示「先在电脑上成功同步一次」），解锁后再补指纹。
    if (lanSettings.enabled) void this.ensureLanServer();
  }

  /**
   * 每 30 秒检查一次权益是否变化（主要是试用在运行中到期）。
   *
   * `entitlementOf` 是按当前时间现算的，所以不主动检查的话，界面会一直停在
   * 「试用中」的外观和强提醒上，直到下次重启才降级。
   */
  private lastFullAccess: boolean | null = null;

  private onTick(): void {
    const status = this.entitlementStatus;
    const changed = this.lastFullAccess !== null && this.lastFullAccess !== status.fullAccess;
    this.lastFullAccess = status.fullAccess;
    if (changed) {
      this.refreshAppearanceForEntitlement();
      // 已排程的强提醒要按新权益重新下发给系统，而不只是影响新建的。
      void this.scheduler?.reschedule().then(() => this.emit({ watched: this.scheduler?.getWatched() ?? [] }));
      if (!this.syncAllowed) {
        // 试用在运行中到期：后台同步必须马上停，不能界面说「需要激活」，
        // 后台还在往网盘写。
        this.engine?.stop();
        this.engine = null;
        void this.stopLanServer();
        this.emit({
          sync: {
            ...this.state.sync,
            status: 'offline',
            phase: 'idle',
            lastError: 'license.sync_off',
            lastErrorDetail: 'settings://license',
          },
        });
      }
    }
    this.emit({ now: Date.now() });
  }

  /**
   * 按当前权益重算生效外观。授权 → 恢复用户存储值；未授权 → 应用默认值。
   *
   * 唯一的入口：启动、激活、取消激活、运行中到期都走这里，界面只读生效值。
   */
  private refreshAppearanceForEntitlement(): void {
    const next = resolveAppearanceSettings(
      {
        theme: this.state.storedTheme,
        density: this.state.storedDensity,
        visual: this.state.storedAppearance,
      },
      this.fullAccess,
    );
    this.emit({
      theme: next.theme,
      density: next.density,
      appearance: next.visual,
      resolvedTheme: resolveTheme(next.theme),
    });
    this.applyDocumentTheme();
    applyAppearance(next.visual);
  }

  private watchSystemTheme(): void {
    if (typeof window === 'undefined' || !window.matchMedia) return;
    this.mediaQuery = window.matchMedia('(prefers-color-scheme: dark)');
    this.mediaQuery.addEventListener('change', () => {
      if (this.state.theme === 'system') {
        this.emit({ resolvedTheme: resolveTheme('system') });
        this.applyDocumentTheme();
      }
    });
  }

  private applyDocumentTheme(): void {
    if (typeof document === 'undefined') return;
    const root = document.documentElement;
    root.dataset.theme = this.state.resolvedTheme;
    root.dataset.density = this.state.density;
    // 同一份值再写进 localStorage：下一次启动的第一帧直接就是深色/紧凑，
    // 不用等数据库解密和 React 挂载（存储值的真相仍然在库里）。
    rememberLook(this.state.resolvedTheme, this.state.density);
    // <html lang> 只接受具体语言：'system' 先解析成 zh-Hans / en。
    root.lang = resolveLocale(this.state.locale);
    // The page is only part of the window: the desktop shell draws the frame and
    // title bar, so it needs to know the choice too.
    void setNativeTheme(this.state.resolvedTheme);
  }


  /* ------------------------------------------------------------------ */
  /* 许可证（离线激活码）                                                */
  /* ------------------------------------------------------------------ */

  /**
   * 从本地读回激活码并**重新验签**。
   *
   * 只存原文、不存解析结果：手改文件里的 code 会验签失败，界面回到未激活。
   */
  async loadLicense(): Promise<void> {
    // 首次运行写下试用起点；之后无论怎么重启都按这个时间算。
    const started = await this.store.getMeta<string>(MetaKey.licenseTrial);
    const trialStartedAt = started ?? new Date().toISOString();
    if (!started) await this.store.setMeta(MetaKey.licenseTrial, trialStartedAt);
    this.emit({ trialStartedAt });
    try {
      const raw = await this.store.getMeta<string>(MetaKey.license);
      if (!raw) {
        this.emit({ license: null });
        return;
      }
      const parsed = JSON.parse(raw) as { code?: string; activated_at?: string };
      if (!parsed.code) {
        this.emit({ license: null });
        return;
      }
      const info = await verifyLicense(parsed.code);
      this.emit({
        license: { info, activatedAt: parsed.activated_at ?? info.issuedAt },
      });
    } catch {
      // 验签失败 / 文件损坏：当作未激活，不阻塞启动。
      this.emit({ license: null });
    } finally {
      // 许可结论落定后再算一次生效外观：试用到期的用户一启动看到的就是
      // 默认外观，而他的存储值原封不动地留着。
      this.lastFullAccess = this.entitlementStatus.fullAccess;
      this.refreshAppearanceForEntitlement();
    }
  }

  /** 输入激活码：验签通过才落盘。失败抛 LicenseError，界面按 code 出文案。 */
  async activateLicense(
    code: string,
    orderTail?: string,
  ): Promise<import('../core/license').LicenseInfo> {
    const info = await verifyLicense(code, { orderTail });
    const payload = JSON.stringify({ code: code.trim(), activated_at: new Date().toISOString() });
    await this.store.setMeta(MetaKey.license, payload);
    this.emit({ license: { info, activatedAt: new Date().toISOString() } });
    // 激活后立刻恢复用户原来的外观和强提醒设置——不需要用户重设一遍。
    this.lastFullAccess = this.entitlementStatus.fullAccess;
    this.refreshAppearanceForEntitlement();
    this.rescheduleReminders();
    // 激活之后把同步引擎放开，下次同步就不必再等。
    if (this.state.webdav) await this.startEngines();
    return info;
  }

  /** 换机 / 排障用：删掉本地激活码。 */
  async deactivateLicense(): Promise<void> {
    await this.store.setMeta(MetaKey.license, null);
    this.emit({ license: null });
    this.lastFullAccess = this.entitlementStatus.fullAccess;
    this.refreshAppearanceForEntitlement();
    this.rescheduleReminders();
    // 取消激活后同步必须立刻停：否则引擎会带着「已授权」的旧假设继续跑，
    // 用户在界面上看到「需要激活」，后台却还在往网盘写。
    if (!this.syncAllowed) {
      this.engine?.stop();
      this.engine = null;
      this.emit({
        sync: {
          ...this.state.sync,
          status: 'offline',
          phase: 'idle',
          lastError: 'license.sync_off',
          lastErrorDetail: 'settings://license',
        },
      });
    }
  }

  /** 是否已激活（同步功能的前提）。 */
  get licensed(): boolean {
    return this.state.license !== null;
  }

  /**
   * 同步能不能用：闸门没开（REQUIRE_LICENSE_FOR_SYNC=false）或者已经激活。
   *
   * 开卖时把 `src/core/license.ts` 里的常量改成 true 即可——那时未激活的用户
   * 会保留全部本地功能，只是不再连网盘。
   */
  get syncAllowed(): boolean {
    return !REQUIRE_LICENSE_FOR_SYNC || this.fullAccess;
  }

  /**
   * 当前权益：试用 / 免费 / 已激活，以及每一项付费功能能不能用。
   *
   * 界面只读这个（而不是自己判断日期），所以「试用到期」在同步面板、外观设置
   * 和许可证区块里永远是同一个结论。
   */
  get entitlementStatus(): EntitlementStatus {
    return entitlementOf({ licensed: this.licensed, trialStartedAt: this.state.trialStartedAt });
  }

  get entitlement(): Entitlement {
    return this.entitlementStatus.kind;
  }

  /** 试用还剩几天（3 → 0）。已激活时返回 0。 */
  get trialDaysLeft(): number {
    return this.entitlementStatus.trialDaysLeft;
  }

  /** 全功能（同步、外观自定义、强提醒）能不能用：试用期内或已激活。 */
  get fullAccess(): boolean {
    return this.entitlementStatus.fullAccess;
  }

  /** 外观自定义（主题/语言之外的观感选项）要不要激活。 */
  get appearanceAllowed(): boolean {
    return this.entitlementStatus.canCustomizeAppearance;
  }

  /** Run the crypto side of first-time setup. Returns the recovery words to show. */
  async createVault(passphrase: string, kdfBase?: Omit<import('../core/types').KdfParams, 'salt'>): Promise<string[]> {
    const created = await createVault(passphrase, this.state.deviceName, kdfBase);
    this.vault = created.vault;
    this.masterKey = created.masterKey;
    this.keys = await deriveSubkeys(created.masterKey);
    await this.store.setMeta(MetaKey.vault, created.vault);
    // 同时留下 12 个词：设置 → 关于里的「查看恢复码」要能显示**当前**这一组，
    // 而不是每次查看都重新生成、把用户抄在纸上的旧码作废。
    await this.store.setMeta('recoveryWords', created.recoveryWords.join(' '));
    this.emit({ hasVault: true, locked: false });
    await this.ensureDefaultLists();
    await this.startEngines();
    /**
     * 第一轮同步失败**不能**把首次设置卡死。
     *
     * 网盘上已经有一份别人（手机）的 vault 时，这一轮会按设计报错停下——那是
     * 正确行为，但错误一旦冒泡出去，调用方的 `completeOnboarding()` 就不会执行，
     * 应用停在「没完成首次设置」的半截状态。这里只记录，不阻断。
     */
    if (this.state.webdav) await this.engine?.syncNow('setup').catch(() => undefined);
    return created.recoveryWords;
  }

  /**
   * Called when the last onboarding step is accepted.
   *
   * [backgroundSync]：连上就进应用，数据在后台拉。恢复分支用它——同步可能要
   * 几秒到几十秒，把用户按在一个进度页上没有任何好处。
   */
  async completeOnboarding(opts: { backgroundSync?: boolean } = {}): Promise<void> {
    await this.store.setMeta(MetaKey.onboarded, true);
    this.emit({ onboarded: true });
    if (opts.backgroundSync) {
      void this.syncNow().catch(() => {});
      return;
    }
    await this.syncNow();
  }

  async unlock(passphrase: string, opts: { keepUnlocked?: boolean } = {}): Promise<void> {
    if (!this.vault) throw new CryptoError('auth.no_vault', 'no vault');
    const masterKey = await unlockVault(this.vault, passphrase);
    await this.finishUnlock(masterKey, opts.keepUnlocked === true);
  }

  async unlockWithRecovery(words: string[]): Promise<void> {
    if (!this.vault) throw new CryptoError('auth.no_vault', 'no vault');
    const masterKey = await unlockVaultWithRecovery(this.vault, words);
    await this.finishUnlock(masterKey, false);
  }

  /**
   * Convenience for the native shells: if the user opted in, the master key is
   * held by the OS secret store (DPAPI/Keychain), so a restart does not demand
   * the passphrase again. Any failure clears the stored key and falls back to the
   * unlock screen.
   */
  async tryAutoUnlock(): Promise<boolean> {
    if (!this.vault || !this.state.locked) return false;
    this.emit({ autoUnlocking: true });
    try {
      const stored = await this.loadDeviceSecret();
      if (!stored) return false;
      const masterKey = fromB64(stored);
      if (masterKey.length !== 32) throw new Error('bad stored key');
      await this.finishUnlock(masterKey, false);
      return true;
    } catch {
      await this.clearDeviceSecret();
      return false;
    } finally {
      this.emit({ autoUnlocking: false });
    }
  }

  /* ---------------------------------------------------------------- */
  /* Device secret: "never ask again" on this device                   */
  /* ---------------------------------------------------------------- */

  /**
   * Read the stored master key: the OS keyring/Keychain when the platform has
   * one, otherwise the app's own storage. See SecretStoreKind for the trade-off.
   */
  private async loadDeviceSecret(): Promise<string | null> {
    const native = await loadNativeSecret();
    if (native) return native;
    return (await this.store.getMeta<string>(MetaKey.deviceSecret)) ?? null;
  }

  private async saveDeviceSecret(value: string): Promise<boolean> {
    if (await saveNativeSecret(value)) return true;
    // No OS store (browser, Android): remember it locally so the passphrase is
    // not requested on every launch.
    await this.store.setMeta(MetaKey.deviceSecret, value);
    return true;
  }

  private async clearDeviceSecret(): Promise<void> {
    await clearNativeSecret();
    await this.store.setMeta(MetaKey.deviceSecret, null);
  }

  /** True when this device can open the vault without asking for anything. */
  async hasDeviceSecret(): Promise<boolean> {
    return (await this.loadDeviceSecret()) !== null;
  }

  /**
   * Create the vault without asking the user for a passphrase.
   *
   * A random 32-byte secret is generated and used as the vault passphrase; the
   * user never sees or types it. The recovery code — shown once — is the only
   * human-readable way in, which is what makes "bind the drive on a new device"
   * possible without a password. The secret is immediately stored for automatic
   * unlock, so this device never asks again either.
   */
  async createVaultAutomatically(kdfBase?: Omit<import('../core/types').KdfParams, 'salt'>): Promise<string[]> {
    const secret = toB64(crypto.getRandomValues(new Uint8Array(32)));
    const words = await this.createVault(secret, kdfBase);
    if (this.masterKey) await this.saveDeviceSecret(toB64(this.masterKey));
    /**
     * 电脑端不对外提供自己的 12 词。
     *
     * 自动建库只是为了「本机能加密、能写本地数据」，不是给用户一把新钥匙。
     * 以前 createVault 会把 recoveryWords 留在 meta 里，于是设置页会显示一串
     * **电脑自己刚编出来**的词——和手机上那串不一样，拿去别的设备填必然打不开，
     * 用户还以为手机端坏了。词只该来自手机（由用户亲手输入）。
     */
    await this.store.setMeta('recoveryWords', null);
    await this.store.setMeta('vaultSource', 'local');
    this.emit({ desktop: { ...this.state.desktop, secureStorage: true, stayUnlocked: true } });
    return words;
  }

  /**
   * Enable/disable "stay unlocked on this device". Available wherever the OS
   * offers a secret store — or falls back to app storage so the passphrase is
   * never asked twice on the same device.
   */
  async setStayUnlocked(enabled: boolean): Promise<boolean> {
    if (!enabled) {
      await this.clearDeviceSecret();
      this.emit({ desktop: { ...this.state.desktop, stayUnlocked: false } });
      return false;
    }
    if (!this.masterKey) return false;
    const ok = await this.saveDeviceSecret(toB64(this.masterKey));
    this.emit({ desktop: { ...this.state.desktop, stayUnlocked: ok } });
    return ok;
  }

  private async finishUnlock(masterKey: Uint8Array, keepUnlocked = false): Promise<void> {
    this.masterKey = masterKey;
    this.keys = await deriveSubkeys(masterKey);
    this.emit({ locked: false });
    if (keepUnlocked) await this.setStayUnlocked(true);
    await this.startEngines();
    // 解锁本身不强制联网：有积压的改动、或者距上次同步很久了才补一轮。
    await this.engine?.syncIfNeeded('unlock');
  }

  /**
   * Adopt a vault that already lives on the server (new device): verify the
   * passphrase against it, then use it locally and pull everything.
   */
  async adoptVault(vault: Vault, passphrase: string): Promise<void> {
    const masterKey = await unlockVault(vault, passphrase);
    this.vault = vault;
    await this.store.setMeta(MetaKey.vault, vault);
    await this.store.setMeta('vaultFingerprint', JSON.stringify(vault));
    await this.store.setMeta(MetaKey.onboarded, true);
    this.emit({ onboarded: true });
    await this.finishUnlock(masterKey);
  }

  /**
   * Recover with the 12 words after forgetting the passphrase: unwrap the master
   * key, then wrap it again under a new passphrase so the stored ciphertext (and
   * therefore every file on the server) stays valid.
   */

  /**
   * 给这份数据设一个主口令（已经有就替换）。
   *
   * 主密钥不变，所以网盘上的任务文件一个字节都不用重传；12 词那一份也保留，
   * 两把钥匙同时有效。之后在别的设备上既能填 12 词，也能填主口令。
   */
  async setPassphrase(newPassphrase: string): Promise<void> {
    if (!this.vault || !this.masterKey) {
      throw new CryptoError('auth.no_vault', 'vault is locked');
    }
    if (newPassphrase.trim().length < 8) {
      throw new CryptoError('onboarding.pass.too_short', 'passphrase too short');
    }
    const rewrapped = await changePassphrase(this.vault, this.masterKey, newPassphrase.trim());
    this.vault = rewrapped;
    await this.store.setMeta(MetaKey.vault, rewrapped);
    const config = this.state.webdav;
    if (config?.url) await pushVault(config, rewrapped).catch(() => undefined);
  }

  async unlockWithRecoveryWordsAndRepass(vault: Vault, words: string[], newPassphrase: string): Promise<void> {
    if (newPassphrase.length < 8) throw new CryptoError('onboarding.pass.too_short', 'passphrase too short');
    const masterKey = await unlockVaultWithRecovery(vault, words);
    const rewrapped = await changePassphrase(vault, masterKey, newPassphrase);
    this.vault = rewrapped;
    await this.store.setMeta(MetaKey.vault, rewrapped);
    await this.store.setMeta(MetaKey.onboarded, true);
    this.emit({ onboarded: true });
    await this.finishUnlock(masterKey);
    const config = this.state.webdav;
    if (config?.url) await pushVault(config, rewrapped).catch(() => undefined);
  }

  /**
   * 用手机上的 12 个词解锁这台电脑，**不要本机口令**。
   *
   * 电脑端只有一把钥匙：手机上那 12 个词。填进来 → 解开网盘上的 vault → 主密钥
   * 留在本机（存进设备密钥库，下次开机自动解锁）→ 之后照常同步。
   *
   * 以前这里还要用户再设一个「这台电脑的密码」：那是多出来的第二把钥匙。用户会
   * 以为自己在这台电脑上设过什么口令，其实是手机上的主口令——两把钥匙同时存在，
   * 谁也说不清哪把是真的。现在电脑端只认那 12 个词，输入 + 保存就够了。
   *
   * 网盘上的 vault **原样**保存，不重新包装：主密钥没变，手机那份 12 词照旧有效，
   * 网盘上的任务文件一个字节都不用重传。
   */
  async unlockWithRecoveryWords(vault: Vault, words: string[]): Promise<void> {
    const masterKey = await unlockVaultWithRecovery(vault, words);
    this.vault = vault;
    await this.store.setMeta(MetaKey.vault, vault);
    await this.store.setMeta('vaultFingerprint', JSON.stringify(vault));
    // 记住这 12 个词本身。
    //
    // 以前只把解出来的主密钥存进设备密钥库，词本身丢掉：重启之后「同步密钥」
    // 那一栏是空的，用户看到的就是「我填的密钥被删了」，明明同步还在跑。
    // 词存在同一个 OS 密钥库里（和主密钥同等保护），重启后能原样填回去。
    await this.store.setMeta('recoveryWords', words.join(' '));
    await this.store.setMeta('vaultSource', 'remote');
    await this.store.setMeta(MetaKey.onboarded, true);
    this.emit({ onboarded: true });
    // keepUnlocked：把主密钥存进设备密钥库，这台电脑以后开机不用再问一次。
    await this.finishUnlock(masterKey, true);
  }

  /**
   * 忘掉这台电脑保存的钥匙。
   *
   * 桌面端的模型和手机一样：用 12 词解开一次之后，主密钥留在本机，之后开机
   * 自动解锁、照常同步。问题在于**界面上看不出来**——同步密钥那一栏是空的，
   * 同步却照样成功，用户会以为「没填密钥也能同步」。
   *
   * 所以给一个明确的动作：清掉本机那把钥匙并立刻上锁。下次同步必须重新填
   * 手机上那 12 个词。
   */
  async clearSavedKey(): Promise<void> {
    await this.clearDeviceSecret();
    // 词和钥匙是一体的：钥匙清了，词也不该再显示在输入框里。
    await this.store.setMeta('recoveryWords', null);
    this.lock();
  }

  lock(): void {
    this.masterKey?.fill(0);
    this.masterKey = null;
    this.keys = null;
    this.engine?.stop();
    this.engine = null;
    this.scheduler?.stop();
    this.scheduler = null;
    // 锁上就没有指纹了：共享端继续开着只会接受旧的 secret，不如关掉。
    void this.stopLanServer();
    this.emit({ locked: true, tasks: [], lists: [] });
  }

  private async startEngines(): Promise<void> {
    if (!this.clock) return;
    /**
     * 本地数据和提醒与许可无关，必须无条件先跑起来。
     *
     * 这里以前是「未授权 → 直接 return」，于是试用到期后一启动：任务列表空着、
     * 提醒也不排，用户看到的是一个数据全丢的软件。授权的闸门只该拦**网盘**，
     * 不该拦「把自己存在本机的东西读出来」。
     */
    await this.refreshDocs();
    await this.startScheduler();

    if (!this.syncAllowed) {
      // 未激活：不启动同步，并把原因写进同步状态——用户点开同步面板时
      // 看到的是「需要激活」，而不是一条神秘的离线。
      this.engine?.stop();
      this.engine = null;
      await this.stopLanServer();
      this.emit({
        sync: {
          ...this.state.sync,
          status: 'offline',
          phase: 'idle',
          lastError: 'license.sync_off',
          lastErrorDetail: 'settings://license',
        },
      });
      return;
    }
    // 共享端要在引擎启动前就绪：对端推进来的改动要靠 selfPeer 拉回本地库。
    await this.ensureLanServer();
    if (this.engine) this.engine.stop();
    this.engine = new SyncEngine({
      store: this.store,
      getConfig: () => this.state.webdav,
      getKeys: () => this.keys,
      getVault: () => this.vault,
      deviceId: this.state.deviceId,
      deviceName: this.state.deviceName,
      quickCheckEnabled: () => this.state.quickSync,
      callbacks: {
        onState: (sync, changed) => {
          this.emit({ sync });
          if (changed && changed.length > 0) void this.refreshDocs();
          void this.scheduler?.reschedule().then(() => this.emit({ watched: this.scheduler?.getWatched() ?? [] }));
        },
        onObserveHlc: (hlc) => {
          this.clock?.observe(hlc);
          void this.persistClock();
        },
        /**
         * Device list for the settings page. Persisted so the list is still there
         * after a restart (offline), and marked with which entry is this machine.
         */
        onDevices: (records) => {
          const devices = records
            .map((record) => ({ ...record, thisDevice: record.deviceId === this.state.deviceId }))
            .sort((a, b) => Number(b.thisDevice) - Number(a.thisDevice) || b.lastSeenAt - a.lastSeenAt);
          void this.store.setMeta(MetaKey.presence, devices);
          this.emit({ devices });
        },
      },
    });
    await this.engine.start();
    this.emit({ watched: this.scheduler?.getWatched() ?? [] });
  }

  /**
   * 提醒调度器：和同步引擎分开，因为「提醒」是免费功能。
   *
   * 以前它长在 startEngines 的尾巴上，未授权时那条提前 return 会把提醒一起
   * 掐掉——那正好是免费档最不该失去的东西。
   */
  private async startScheduler(): Promise<void> {
    if (!this.clock) return;
    if (this.scheduler) this.scheduler.stop();
    this.scheduler = new ReminderScheduler({
      store: this.store,
      getTasks: () => this.state.tasks,
      getLocale: () => resolveLocale(this.state.locale),
      getSound: () => this.state.notificationSound,
      canStrongReminder: () => this.entitlementStatus.canStrongReminder,
      onMissed: (items) => this.toast({ messageKey: 'task.toast.missed', args: { count: items.length }, ttl: 6000 }),
    });
    await this.scheduler.start();
    this.emit({ watched: this.scheduler.getWatched() });
  }

  private async persistClock(): Promise<void> {
    if (!this.clock) return;
    await this.store.setMeta(MetaKey.clock, { wallMs: this.clock.peek().wallMs, counter: this.clock.peek().counter });
  }

  async refreshDocs(): Promise<void> {
    const docs = await this.store.allDocs();
    const tasks: Task[] = [];
    const lists: TaskList[] = [];
    for (const doc of docs) {
      if (doc.id.startsWith('t:')) tasks.push(materializeTask(doc));
      else if (doc.id.startsWith('l:')) {
        const list = materializeList(doc);
        // Tombstoned lists stay in the store (so the delete keeps propagating),
        // but they are gone from the UI.
        if (!list.deleted) lists.push(list);
      }
    }
    lists.sort((a, b) => (a.order === b.order ? a.name.localeCompare(b.name) : a.order < b.order ? -1 : 1));
    this.emit({ tasks, lists, manifest: (await this.store.getMeta<Manifest>(MetaKey.manifest)) ?? null });
  }

  /* ---------------------------------------------------------------- */
  /* Lists                                                             */
  /* ---------------------------------------------------------------- */

  /**
   * 把本机所有文档重新推一遍（清单 + 任务，外观偏好除外）。
   *
   * ## 为什么需要这个动作
   *
   * 手机端只读 oplog、**不读快照**，而旧版本的桌面端会把「被快照覆盖、
   * 超过 7 天」的 oplog 文件从网盘删掉（见 `sync.ts` 里 `maybeMaintain`
   * 的注释）。已经删掉的那些，在手机那边就是永久缺失：manifest 的
   * `oplogIndex` 还留着 id，手机去 GET 一个不存在的文件，失败后静默跳过，
   * 于是「已同步」但数据从没到过。
   *
   * 停掉那个 GC 只能**止血**（以后不丢了），补不回历史。这里把当前所有
   * 文档按「全字段 update」重新发一遍：字段值原样不变，只是 HLC 变新——
   * 别的设备按字段级 LWW 会照常应用下来，于是两边重新对齐。
   *
   * 不动撤销栈：这不是用户的一次编辑，`history` 里冒出一条「重新上传」很怪。
   */
  async reuploadAll(): Promise<number> {
    const docs = await this.store.allDocs();
    const ops: Op[] = [];
    for (const doc of docs) {
      // 外观偏好走 `s:prefs` 自己的通道（sync.ts 里单独处理），别重复发。
      if (doc.id.startsWith('s:')) continue;
      const entries = Object.entries(doc.values).map(([key, value]) => ({ key, value }));
      // 空文档没有可发的东西（也没有字段时钟可比）。
      if (entries.length === 0) continue;
      ops.push(buildOp(this.builder(), doc.id, 'update', entries));
    }
    if (ops.length === 0) return 0;
    // 本地文档也要记下这些新时间戳，否则下一次本地编辑会拿着旧时钟去 diff，
    // 生成一堆「其实没变」的补丁。
    await mergeOps(this.store, ops);
    await this.store.outboxPut(ops);
    await this.persistClock();
    await this.refreshDocs();
    this.engine?.schedule();
    return ops.length;
  }

  async ensureDefaultLists(): Promise<void> {
    if (!this.clock) return;
    // 首次启动只放一条引导：一个「上手」清单 + 一条 2 小时后到期的任务。
    // 除此之外不预置任何数据；用户删掉之后也不再重建。
    if ((await this.store.getMeta<boolean>('onboardingSeeded')) === true) return;

    const order = firstKey();
    const listId = listDocId(uuid());
    const now = Date.now();

    await this.applyLocal(
      buildOp(this.builder(), listId, 'create', [
        { key: 'name', value: '上手' },
        { key: 'icon', value: 'list' },
        { key: 'createdAt', value: now },
        { key: 'order', value: order },
        { key: 'deleted', value: false },
      ]),
    );

    const taskId = taskDocId(uuid());
    const dueAt = now + 2 * 60 * 60 * 1000;
    await this.applyLocal(
      buildOp(this.builder(), taskId, 'create', [
        { key: 'title', value: '试试这条任务：左滑编辑，右滑完成' },
        { key: 'listId', value: listId },
        { key: 'dueAt', value: dueAt },
        { key: 'createdAt', value: now },
        { key: 'priority', value: 'none' },
        { key: 'completed', value: false },
        { key: 'deleted', value: false },
      ]),
    );

    await this.store.setMeta('onboardingSeeded', true);
  }

  private builder(): { deviceId: string; clock: HlcClock } {
    if (!this.clock) throw new Error('clock not ready');
    return { deviceId: this.state.deviceId, clock: this.clock };
  }

  async createList(name: string, icon = 'list'): Promise<string> {
    const id = uuid();
    const order = keyBetween(this.state.lists.at(-1)?.order ?? null, null) ?? firstKey();
    const op = buildOp(this.builder(), listDocId(id), 'create', [
      { key: 'name', value: name },
      { key: 'icon', value: icon },
      { key: 'createdAt', value: Date.now() },
      { key: 'order', value: order },
      { key: 'deleted', value: false },
    ]);
    await this.applyLocal(op);
    return id;
  }

  async renameList(id: string, name: string): Promise<void> {
    const op = buildOp(this.builder(), listDocId(id), 'update', [{ key: 'name', value: name }]);
    await this.applyLocal(op);
  }

  /** Change only the folder icon; an empty/`list` value returns to name recognition. */
  async setListIcon(id: string, icon: string): Promise<void> {
    const op = buildOp(this.builder(), listDocId(id), 'update', [{ key: 'icon', value: icon }]);
    await this.applyLocal(op);
  }

  async deleteList(id: string): Promise<void> {
    const tasks = this.state.tasks.filter((t) => t.listId === id && !t.deleted);
    for (const task of tasks) await this.deleteTask(task.id, { silent: true, skipSync: true });
    const op = buildOp(this.builder(), listDocId(id), 'delete', [{ key: 'deleted', value: true }]);
    await this.applyLocal(op);
    this.toast({ messageKey: 'task.toast.deleted' });
  }

  /* ---------------------------------------------------------------- */
  /* Tasks                                                             */
  /* ---------------------------------------------------------------- */

  private async applyLocal(op: Op, opts: { skipSync?: boolean } = {}): Promise<void> {
    await mergeOps(this.store, [op]);
    await this.store.outboxPut([op]);
    this.history.push(op);
    await this.persistClock();
    await this.refreshDocs();
    if (!opts.skipSync) this.engine?.schedule();
    void this.scheduler?.reschedule().then(() => this.emit({ watched: this.scheduler?.getWatched() ?? [] }));
  }

  nextOrderFor(listId: string | null): string {
    const scoped = this.state.tasks.filter((t) => !t.deleted && (!listId || t.listId === listId));
    const first = scoped.reduce<string | null>((min, t) => (min === null || t.order < min ? t.order : min), null);
    return keyBetween(null, first) ?? firstKey();
  }

  async addTask(input: {
    title: string;
    listId?: string | null;
    notes?: string;
    due?: Task['due'];
    priority?: Priority;
    tags?: string[];
    reminders?: Task['reminders'];
    subtasks?: string[];
    recurrence?: string | null;
    source?: Task['source'];
    strongReminder?: boolean;
  }): Promise<string> {
    const listId = input.listId ?? this.state.activeListId ?? this.state.lists[0]?.id ?? null;
    if (!listId) {
      const created = await this.createList('list.inbox');
      return this.addTask({ ...input, listId: created });
    }
    const id = uuid();
    const order = this.nextOrderFor(listId);
    const subtaskEntries = (input.subtasks ?? []).map((title, index) => ({
      id: uuid(),
      title,
      order: keyBetween(null, null) ?? `${firstKey()}${index}`,
      done: false,
    }));
    const op = buildOp(
      this.builder(),
      taskDocId(id),
      'create',
      createTaskEntries({
        id,
        listId,
        listName: this.state.lists.find((list) => list.id === listId)?.name,
        title: input.title.trim() || '—',
        notes: input.notes,
        due: input.due ?? null,
        priority: input.priority,
        tags: input.tags,
        // 有到期时间却没给提醒 → 默认「提前 5 分钟」。
        // 以前这里是 undefined，任务建出来 reminders 是空的：编辑器下拉却写着
        // 「准时」，看着像设过，同步到手机一条提醒都没有。
        reminders:
          input.reminders ??
          (input.due
            ? [{ id: uuid(), offsetSecs: DEFAULT_REMINDER_SECS, absolute: null, firedAt: null }]
            : undefined),
        subtasks: subtaskEntries,
        source: input.source ?? 'manual',
        order,
        createdAt: Date.now(),
        recurrence: input.recurrence ?? null,
        strongReminder: input.strongReminder === true,
      }),
    );
    await this.applyLocal(op);
    return id;
  }

  async updateTask(id: string, patch: Parameters<typeof diffTask>[1]): Promise<void> {
    const doc = await this.store.getDoc(taskDocId(id));
    if (!doc) return;
    const entries = diffTask(doc, patch);
    if (entries.length === 0) return;
    const op = buildOp(this.builder(), taskDocId(id), 'update', entries);
    await this.applyLocal(op);
  }

  async completeTask(id: string, done = true, dayAt?: number): Promise<void> {
    const task = this.state.tasks.find((t) => t.id === id);

    // 重复任务只记「这一天完成了」：状态仍然是 todo，date 也不动。
    //
    // 以前这里把状态改成 done 再 rollForward，于是日历上那一天空了、完成记录
    // 也没留下——和手机端修掉的是同一个数据丢失问题。
    //
    // `dayAt` 是这次操作针对的那一天：列表/今日不传（= 今天），日历里点某一天
    // 的钩子会传那天的 due.at —— 勾明天就只动明天的 key，今天保持原样。
    if (task?.recurrence) {
      const at = dayAt ?? Date.now();
      const key = dayKey(at);
      // 完成记录有两种写法：桌面写纯日期，手机写 `YYYY-MM-DDTHH:mm`。
      // 同一天只留一条，取消勾选时必须把带时刻的那条也去掉——否则手机上勾的
      // 那一天，桌面上怎么点都取消不掉（字段是那天一个 key，值 true）。
      const notes = (task.completedDays ?? []).filter((note) => noteDayKey(note) !== key);
      if (done) notes.push(key);
      await this.updateTask(id, { completedDays: notes.sort() });
      this.toast({
        messageKey: done ? 'task.toast.completed' : 'task.toast.restored',
        actionKey: 'task.action.undo',
        // 撤销也要针对同一天，否则在日历里勾掉明天、撤销却清掉了今天。
        actionPayload: { kind: 'complete', id, done: !done, dayAt: at },
        ttl: 5000,
        args: { count: 1 },
      });
      return;
    }

    await this.updateTask(id, {
      status: done ? 'done' : 'todo',
      completedAt: done ? Date.now() : null,
    });
    this.toast({
      messageKey: done ? 'task.toast.completed' : 'task.toast.restored',
      actionKey: 'task.action.undo',
      actionPayload: { kind: 'complete', id, done: !done },
      ttl: 5000,
      args: done ? { count: 1 } : undefined,
    });
    if (done) {
      // Recurring tasks roll forward instead of disappearing.
      const task = this.state.tasks.find((t) => t.id === id);
      if (task?.recurrence && task.due) await this.rollForward(task);
    }
  }

  private async rollForward(task: Task): Promise<void> {
    const next = nextOccurrence(task);
    if (!next) return;
    await this.updateTask(task.id, {
      status: 'todo',
      completedAt: null,
      due: { ...(task.due as NonNullable<Task['due']>), at: next },
    });
  }

  async deleteTask(id: string, opts: { silent?: boolean; skipSync?: boolean } = {}): Promise<void> {
    const op = buildOp(this.builder(), taskDocId(id), 'delete', [
      { key: 'deleted', value: true },
      { key: 'deletedAt', value: Date.now() },
    ]);
    await this.applyLocal(op, { skipSync: opts.skipSync });
    if (!opts.silent) {
      this.toast({
        messageKey: 'task.toast.deleted',
        actionKey: 'task.action.undo',
        actionPayload: { kind: 'delete', id },
        ttl: 5000,
      });
    }
  }

  /**
   * 「只删这一次」：把那一天记进 skippedDays，重复规则本身不动。
   *
   * 它**不**是删除：任务行还在、不进最近删除、也不产生墓碑；只是那一天不再
   * 出现在日历当天列表和今日/清单里。哪天删的就记哪天 —— 日历里删未来某天
   * 时传那天的时刻，不能拿「今天」顶替。
   */
  async skipTaskDay(id: string, dayAt?: number): Promise<boolean> {
    const task = this.state.tasks.find((t) => t.id === id);
    if (!task) return false;
    const plan = planDelete(task, 'thisOne', dayAt);
    if (plan.kind !== 'skip') return false;
    const skippedDays = plan.skippedDays ?? [];
    // 已经跳过这一天：不重复写一条 op，只当无事发生。
    if ((task.skippedDays ?? []).includes(plan.key)) return false;
    await this.updateTask(id, { skippedDays });
    this.toast({
      messageKey: 'task.toast.skipped',
      actionKey: 'task.action.undo',
      actionPayload: { kind: 'skip', id, dayAt: plan.day },
      ttl: 5000,
    });
    return true;
  }

  /** 撤销「只删这一次」：把那天从跳过集合里拿掉。 */
  async unskipTaskDay(id: string, dayAt?: number): Promise<void> {
    const task = this.state.tasks.find((t) => t.id === id);
    if (!task) return;
    const key = dayKey(dayAt ?? Date.now());
    // 跳过记录也是「某一天一个字段」：手机若写下带时刻的写法，也要能一起取消。
    const skippedDays = (task.skippedDays ?? []).filter((day) => noteDayKey(day) !== key);
    if (skippedDays.length === (task.skippedDays ?? []).length) return;
    await this.updateTask(id, { skippedDays });
  }

  /**
   * 界面上的删除入口统一走这里。
   *
   * 重复任务由调用方先问一句，再把范围传进来；一次性任务直接传 series 即可
   * （和原来的 deleteTask 完全一样）。
   */
  async deleteTaskScoped(id: string, scope: DeleteScope, dayAt?: number): Promise<void> {
    const task = this.state.tasks.find((t) => t.id === id);
    if (!task) return;
    const plan = planDelete(task, scope, dayAt);
    if (plan.kind === 'skip') {
      await this.skipTaskDay(id, dayAt);
      return;
    }
    await this.deleteTask(id);
  }

  /**
   * 清掉「最近删除」里超过一天的条目。
   *
   * 桌面端的墓碑本来留 90 天（同步需要一个比设备都长的窗口），
   * 但界面上只承诺一天：过期就本地彻底删掉，省空间，也不让用户
   * 以为还能捞回来。
   */
  async purgeTrash(keepMs = 24 * 60 * 60 * 1000): Promise<number> {
    const cutoff = Date.now() - keepMs;
    const doomed = this.state.tasks.filter(
      (task) => task.deleted && task.deletedAt && task.deletedAt < cutoff,
    );
    for (const task of doomed) {
      await this.store.deleteDoc(taskDocId(task.id)).catch(() => {});
    }
    return doomed.length;
  }

  async restoreTask(id: string): Promise<void> {
    await this.updateTask(id, { deleted: false, deletedAt: null });
  }

  async duplicateTask(id: string): Promise<string | null> {
    const task = this.state.tasks.find((t) => t.id === id);
    if (!task) return null;
    return this.addTask({
      title: task.title,
      listId: task.listId,
      notes: task.notes,
      due: task.due,
      priority: task.priority,
      tags: task.tags,
      reminders: task.reminders.map((r) => ({ ...r, id: uuid(), firedAt: null })),
      subtasks: task.subtasks.map((s) => s.title),
      recurrence: task.recurrence,
      source: task.source,
    });
  }

  async snoozeTask(id: string, ms: number): Promise<void> {
    const task = this.state.tasks.find((t) => t.id === id);
    if (!task) return;
    const base = task.due?.at && task.due.at > Date.now() ? task.due.at : Date.now();
    await this.updateTask(id, { due: { at: base + ms, isAllDay: false, tz: currentTimezone() } });
    this.toast({ messageKey: 'task.toast.updated' });
  }

  async addSubtask(taskId: string, title: string): Promise<void> {
    const doc = await this.store.getDoc(taskDocId(taskId));
    if (!doc) return;
    const task = materializeTask(doc);
    const last = task.subtasks.at(-1)?.order ?? null;
    const id = uuid();
    const order = keyBetween(last, null) ?? firstKey();
    const op = buildOp(this.builder(), taskDocId(taskId), 'update', [
      { key: subKey(id, 'title'), value: title },
      { key: subKey(id, 'order'), value: order },
      { key: subKey(id, 'done'), value: false },
    ]);
    await this.applyLocal(op);
  }

  async toggleSubtask(taskId: string, subtaskId: string, done: boolean): Promise<void> {
    const op = buildOp(this.builder(), taskDocId(taskId), 'update', [{ key: subKey(subtaskId, 'done'), value: done }]);
    await this.applyLocal(op);
  }

  async removeSubtask(taskId: string, subtaskId: string): Promise<void> {
    const op = buildOp(this.builder(), taskDocId(taskId), 'update', [{ key: subKey(subtaskId, 'title'), value: null }]);
    await this.applyLocal(op);
  }

  async reorderTask(id: string, before: string | null, after: string | null): Promise<void> {
    const order = keyBetween(before, after);
    if (!order) return;
    await this.updateTask(id, { order });
  }

  /** Undo the last op of this store instance (used by toast actions). */
  async undoLast(): Promise<void> {
    const op = this.history.pop();
    if (!op) return;
    const inverse = buildOp(
      this.builder(),
      op.docId,
      'update',
      op.patches.map((patch) => ({ key: patch.key, value: inverseOf(patch.value) })),
    );
    await this.applyLocal(inverse);
  }

  /* ---------------------------------------------------------------- */
  /* Parse + create from natural language                              */
  /* ---------------------------------------------------------------- */

  parse(text: string) {
    return parseInput(text, { now: Date.now(), locale: this.state.locale, tz: currentTimezone() });
  }

  async addFromParsed(text: string, listId?: string | null): Promise<string> {
    const result = this.parse(text);
    return this.addTask({
      title: result.title.value,
      listId,
      notes: result.notes?.value,
      due: result.due?.value ?? null,
      tags: result.tags.map((t) => t.value),
      reminders: result.reminders.map((r) => ({ id: uuid(), offsetSecs: r.value, absolute: null, firedAt: null })),
      subtasks: result.subtasks.map((s) => s.value),
      source: 'ai',
    });
  }

  /* ---------------------------------------------------------------- */
  /* Preferences                                                       */
  /* ---------------------------------------------------------------- */

  async setTheme(theme: ThemeMode): Promise<void> {
    // 存储值永远写；生效值按当前权益算。未授权时界面保持默认外观，
    // 但用户这次选择不会丢，激活后自动用回来。
    const next = resolveAppearanceSettings(
      { theme, density: this.state.storedDensity, visual: this.state.storedAppearance },
      this.fullAccess,
    );
    // Update first, persist after: the switch must feel instant, and a rapid
    // second tap must see the value the first tap already applied.
    this.emit({
      storedTheme: theme,
      theme: next.theme,
      resolvedTheme: resolveTheme(next.theme),
    });
    this.applyDocumentTheme();
    await this.store.setMeta(MetaKey.theme, theme);
  }

  /**
   * Cycle light -> dark -> system. Reads the current value from the store rather
   * than from a React render, so two fast taps cannot collapse into one change.
   */
  async cycleTheme(): Promise<ThemeMode> {
    const current = this.state.theme;
    const next: ThemeMode = current === 'light' ? 'dark' : current === 'dark' ? 'system' : 'light';
    await this.setTheme(next);
    return next;
  }

  async setLocale(locale: Locale): Promise<void> {
    this.emit({ locale });
    this.applyDocumentTheme();
    await this.store.setMeta(MetaKey.locale, locale);
  }

  async setDensity(density: Density): Promise<void> {
    const next = resolveAppearanceSettings(
      { theme: this.state.storedTheme, density, visual: this.state.storedAppearance },
      this.fullAccess,
    );
    this.emit({ storedDensity: density, density: next.density, appearance: next.visual });
    this.applyDocumentTheme();
    await this.store.setMeta(MetaKey.density, density);
  }

  /**
   * 保存完整外观（背景 / 毛玻璃 / 圆角 / 主题色）。
   *
   * 和主题、密度同一套规则：存储值照写，生效值看 fullAccess。目前设置页
   * 没有暴露这几项，但同步进来的 `s:prefs` 和将来的外观面板都走这里。
   */
  async setAppearance(next: Appearance): Promise<void> {
    const stored = normalizeAppearance(next);
    const effective = resolveAppearanceSettings(
      { theme: this.state.storedTheme, density: this.state.storedDensity, visual: stored },
      this.fullAccess,
    );
    this.emit({ storedAppearance: stored, appearance: effective.visual });
    applyAppearance(effective.visual);
    await this.store.setMeta(APPEARANCE_META_KEY, stored);
  }

  async setWeekStart(mondayFirst: boolean): Promise<void> {
    await this.store.setMeta(MetaKey.weekStart, mondayFirst ? 'monday' : 'sunday');
    this.emit({ weekStartMonday: mondayFirst });
  }

  /**
   * 「及时同步」：应用可见时每 5 分钟只读一次 manifest.bin。
   *
   * 关闭后就是纯事件驱动——只在数据改动、窗口回到前台或手动点同步时联网。
   */
  async setQuickSync(enabled: boolean): Promise<void> {
    await this.store.setMeta(MetaKey.quickSync, enabled);
    this.emit({ quickSync: enabled });
    this.engine?.refreshQuickCheck();
  }

  async setDeviceName(name: string): Promise<void> {
    await this.store.setMeta(MetaKey.deviceName, name);
    this.emit({ deviceName: name });
    // 共享端在对端看到的设备名来自主进程，改名后顺带更新一次。
    if (this.state.lan.enabled) void this.ensureLanServer();
  }

  /**
   * 切换页面。
   *
   * 这里**不再**顺手拉网盘。以前每切一次页面（3 秒节流）就同步一轮，用户
   * 点几下标签就能在网盘上打出一串 GET；而同步现在只在「数据变了 / 点立即
   * 同步 / 很久没同步后窗口重新获得焦点」时才发生——切页面不是数据变化。
   */
  setView(view: ViewName, activeListId: string | null = null): void {
    // 切页面时收起右栏：选中的那条任务只属于刚才那一页，不该跟着走到别处。
    this.emit({ view, activeListId, editingTaskId: null, editingTaskDayAt: null });
  }

  setEditingTask(id: string | null, dayAt: number | null = null): void {
    this.emit({ editingTaskId: id, editingTaskDayAt: id ? (dayAt ?? null) : null });
  }

  setQuickAdd(open: boolean): void {
    this.emit({ quickAddOpen: open });
  }

  /* ---------------------------------------------------------------- */
  /* WebDAV configuration                                              */
  /* ---------------------------------------------------------------- */

  async saveWebdav(config: WebdavConfig, opts: { sync?: boolean } = {}): Promise<void> {
    // The public static site has no relay; force direct so a stale relay choice
    // cannot turn into a 405 from the static host.
    const effective = isStaticSite ? { ...config, mode: 'direct' as const } : config;
    await this.store.setMeta(MetaKey.webdav, effective);
    this.emit({ webdav: effective });
    if (opts.sync !== false) await this.engine?.syncNow('config');
  }

  /* ---------------------------------------------------------------- */
  /* LAN-first sync                                                    */
  /* ---------------------------------------------------------------- */

  /** 本机同步密钥指纹；未解锁时为 null（配对会提示先成功同步一次）。 */
  private async lanFingerprint(): Promise<string | null> {
    if (!this.masterKey) return null;
    try {
      return await keyFingerprint(this.masterKey);
    } catch {
      return null;
    }
  }

  /**
   * 让主进程启动/更新共享端。浏览器里没有 `node:http`，只显示「仅桌面端」，
   * 客户端这一半（配对、检查、同步）仍然可用。
   */
  private async ensureLanServer(): Promise<void> {
    if (!this.state.lan.enabled) {
      await this.stopLanServer();
      return;
    }
    if (!desktopAvailable()) {
      this.emit({ lan: { ...this.state.lan, server: { ...emptyLanServerStatus } } });
      return;
    }
    const fingerprint = (await this.lanFingerprint()) ?? '';
    const status = await desktopLanStart({
      deviceId: this.state.deviceId,
      deviceName: this.state.deviceName || 'RemindSync',
      fingerprint,
    });
    this.emit({
      lan: {
        ...this.state.lan,
        server: status ?? { ...emptyLanServerStatus, error: 'desktop bridge unavailable' },
      },
    });
  }

  private async stopLanServer(): Promise<void> {
    if (!desktopAvailable()) {
      if (this.state.lan.server.running) {
        this.emit({ lan: { ...this.state.lan, server: { ...emptyLanServerStatus } } });
      }
      return;
    }
    const status = await desktopLanStop();
    this.emit({ lan: { ...this.state.lan, server: status ?? { ...emptyLanServerStatus } } });
  }

  /** 设置 → 同步 →「优先局域网」。默认关。 */
  async setLanEnabled(enabled: boolean): Promise<void> {
    const next: LanState = { ...this.state.lan, enabled };
    this.emit({ lan: next });
    await this.store.setMeta<LanSettings>(MetaKey.lan, { enabled, peers: next.peers });
    if (enabled) await this.ensureLanServer();
    else await this.stopLanServer();
  }

  /** 手动填对方 IP + 6 位码；成功后记住对方发来的长期 secret。 */
  async pairLanDevice(address: string, code: string): Promise<LanPairResult> {
    const fingerprint = (await this.lanFingerprint()) ?? '';
    const result = await lanPair({
      address,
      code,
      localDeviceId: this.state.deviceId,
      localName: this.state.deviceName || 'RemindSync',
      localFingerprint: fingerprint,
      // 渲染进程受 connect-src 'self' 限制，配对也走同源中继；原生壳直连。
      options: { mode: isNativeApp() ? 'direct' : 'relay' },
    });
    if (!result.peer) return result;
    const peer = result.peer;
    const peers = [...this.state.lan.peers.filter((existing) => existing.deviceId !== peer.deviceId), peer];
    const next: LanState = { ...this.state.lan, peers };
    this.emit({ lan: next });
    await this.store.setMeta<LanSettings>(MetaKey.lan, { enabled: next.enabled, peers });
    return result;
  }

  async removeLanPeer(deviceId: string): Promise<void> {
    const peers = this.state.lan.peers.filter((peer) => peer.deviceId !== deviceId);
    const next: LanState = { ...this.state.lan, peers };
    this.emit({ lan: next });
    await this.store.setMeta<LanSettings>(MetaKey.lan, { enabled: next.enabled, peers });
  }

  /** 「检测」按钮：能连上、认证通过、指纹一致才算可用。 */
  async checkLanPeer(deviceId: string): Promise<LanCheck> {
    const peer = this.state.lan.peers.find((entry) => entry.deviceId === deviceId);
    if (!peer) return { ok: false, messageKey: 'lan.error.no_peer' };
    return lanCheck(peer, { mode: isNativeApp() ? 'direct' : 'relay' });
  }

  /** 重新读主进程的共享端状态（配对码/地址/错误）。 */
  async refreshLanStatus(): Promise<void> {
    const status = await desktopLanStatus();
    if (!status) return;
    this.emit({ lan: { ...this.state.lan, server: status } });
  }

  async testConnection(config?: WebdavConfig): Promise<{ ok: boolean; messageKey: string; detail?: string }> {
    const target = config ?? this.state.webdav;
    if (!target) return { ok: false, messageKey: 'error.webdav_unreachable' };
    /**
     * Always a fresh engine.
     *
     * Reusing `this.engine` was a bug with a confusing symptom: that engine captured
     * the configuration it was constructed with, so testing a form the user had just
     * typed tested the *old* values — an empty username, usually — and reported
     * "connection failed" for a perfectly good drive. Building the probe from the
     * values in hand is the only way "test" can mean what it says.
     */
    const engine = new SyncEngine({
      store: this.store,
      getConfig: () => target,
      getKeys: () => this.keys,
      getVault: () => this.vault,
      deviceId: this.state.deviceId,
      deviceName: this.state.deviceName,
      // A probe must not touch sync state; it is not a sync.
      callbacks: { onState: () => undefined },
    });
    return engine.testConnection();
  }

  async syncNow(): Promise<void> {
    await this.ensureListNames();
    await this.engine?.syncNow('manual');
  }

  /* ---------------------------------------------------------------- */
  /* 同步密钥（第一台设备）                                             */
  /* ---------------------------------------------------------------- */

  /**
   * 网盘上有没有 `vault.bin`（同步密钥文件）。
   *
   * 「创建同步密钥」只对空网盘有意义：已有密钥时这个操作本质是**轮换**
   * 别人的钥匙，界面必须改成「用同步密钥连上」。设置页在用户展开连接设置、
   * 或者保存过配置之后主动调一次，不在后台定时探测。
   */
  async remoteVaultExists(): Promise<boolean> {
    const config = this.state.webdav;
    if (!config?.url) return false;
    try {
      return (await fetchRemoteVault(config)) !== null;
    } catch {
      // 读不到就当没有：真正的写入失败会有自己的错误文案。
      return false;
    }
  }

  /**
   * 网盘上还没有密钥时，用这台电脑创建第一份。
   *
   * 和手机端 `createVaultOnDrive` 同一套做法：
   *  - 已经有了就**绝不覆盖**（那可能是另一台设备的数据和一把还没抄下来的钥匙）；
   *  - 本机还没有 vault：随机主密钥 + 用户口令，建好后立刻发布；
   *  - 本机已有 vault（从引导流程过来的正常情况）：只是给这份密钥加一个
   *    用户记得住的口令，再把同一份 vault 发布到网盘——主密钥不变，12 个词照旧。
   *
   * 返回 12 个词，界面用打码 + 复制的方式展示。
   */
  async createSyncKey(passphrase: string): Promise<string[]> {
    const pass = passphrase.trim();
    if (pass.length < 8) throw new CryptoError('onboarding.pass.too_short', 'passphrase too short');
    const config = this.state.webdav;
    if (!config?.url) throw new CryptoError('vault.join.needs_dav', 'no webdav configured');
    // 再确认一次：创建是「第一台设备」才做的事，绝不覆盖网盘上已有的密钥。
    if (await this.remoteVaultExists()) throw new CryptoError('vault.create.exists', 'vault already exists');

    if (this.vault) {
      if (!this.masterKey) throw new CryptoError('auth.no_vault', 'vault is locked');
      // 口令只是多包一把钥匙；主密钥和 12 词都不动，网盘上的任务文件一个字节都不用重传。
      await this.setPassphrase(pass);
      /**
       * `setPassphrase` 内部的推送是 best-effort（失败不抛），而「创建同步密钥」
       * 必须让用户知道网盘上到底写成功没有：读回来核对一次。
       *  - 读不到 → 没写上去（网络/权限），提示重试；
       *  - 读到但不是这一份 → 网盘上已经有别人的密钥，绝不覆盖。
       */
      const vault = this.vault;
      const remote = await fetchRemoteVault(config).catch(() => null);
      if (!remote) throw new CryptoError('vault.create.publish_failed', 'vault was not published');
      if (JSON.stringify(remote) !== JSON.stringify(vault)) {
        throw new CryptoError('vault.create.exists', 'a different vault already exists');
      }
      await this.store.setMeta('vaultFingerprint', JSON.stringify(vault));
      const stored = await this.syncKeyWords();
      return stored ? stored.split(/\s+/).filter(Boolean) : [];
    }

    // 本机也没有 vault：这台就是第一台。createVault 内部会发布并跑第一轮同步。
    return this.createVault(pass);
  }

  /**
   * 给老任务补上 `listName`，让手机端能显示清单名而不是一串 UUID。
   *
   * 以前文档里只有 `listId`（本机内部的 uuid），手机端拿到它只能原样显示——
   * 任务行里就出现 `b062b5ef-be8e-4e11-…`。新任务创建时已经两个都写了，
   * 这里补的是「升级之前就存在」的那些。
   */
  private async ensureListNames(): Promise<void> {
    if (this.state.lists.length === 0) return;
    const byId = new Map(this.state.lists.map((list) => [list.id, list.name]));
    for (const task of this.state.tasks) {
      const doc = await this.store.getDoc(taskDocId(task.id));
      if (!doc) continue;
      const existing = doc.values.listName;
      if (typeof existing === 'string' && existing.length > 0) continue;
      const name = byId.get(task.listId ?? '');
      if (!name) continue;
      const op = buildOp(this.builder(), taskDocId(task.id), 'update', [
        { key: 'listName', value: name },
      ]);
      await this.applyLocal(op);
    }
  }

  async resetSync(): Promise<void> {
    await this.engine?.reset();
  }

  /* ---------------------------------------------------------------- */
  /* Backup / export                                                   */
  /* ---------------------------------------------------------------- */

  async exportBackup(passphrase: string): Promise<{ fileName: string; tasks: number }> {
    const { text, stats } = await createBackup(this.store, passphrase, this.state.deviceId, {
      // 备份保存的是用户的选择（存储值），不是降级后的生效值：换机恢复时
      // 这些偏好应当原样带过去，等激活后再生效。
      theme: this.state.storedTheme,
      locale: this.state.locale,
      density: this.state.storedDensity,
      weekStart: this.state.weekStartMonday ? 'monday' : 'sunday',
    });
    const fileName = backupFileName();
    downloadText(text, fileName);
    return { fileName, tasks: stats.tasks };
  }

  async importBackup(text: string, passphrase: string): Promise<{ tasks: number }> {
    const result = await restoreBackup(this.store, text, passphrase);
    await this.refreshDocs();
    this.engine?.schedule(1500);
    return { tasks: result.tasks };
  }

  exportIcs(): { fileName: string; events: number } {
    const ics = buildIcs(this.state.tasks, { calendarName: 'RemindSync' });
    const fileName = `remindsync-${new Date().toISOString().slice(0, 10)}.ics`;
    downloadText(ics, fileName, 'text/calendar');
    return { fileName, events: (ics.match(/BEGIN:VEVENT/g) ?? []).length };
  }

  async regenerateRecoveryCode(): Promise<string[]> {
    if (!this.vault || !this.masterKey) throw new CryptoError('auth.no_vault', 'locked');
    const { vault, recoveryWords } = await regenerateRecovery(this.vault, this.masterKey);
    this.vault = vault;
    await this.store.setMeta(MetaKey.vault, vault);
    // Keep the words so the 同步密钥 section can offer a copy button at any time
    // afterwards. They are the same secret the vault already protects: this file
    // sits next to the master key in the same profile.
    await this.store.setMeta('recoveryWords', recoveryWords.join(' '));
    // Publish it now, not on the next scheduled sync: the whole reason someone
    // regenerates the code is to type the new words into another device, and that
    // device can only unlock the vault the drive is actually holding.
    if (this.state.webdav) await this.engine?.syncNow('vault');
    return recoveryWords;
  }

  /** 上一次生成的 12 个词；没生成过就是 null。 */
  async syncKeyWords(): Promise<string | null> {
    return (await this.store.getMeta<string>('recoveryWords')) ?? null;
  }

  async wipeLocal(): Promise<void> {
    this.lock();
    if (this.tickTimer) {
      clearInterval(this.tickTimer);
      this.tickTimer = null;
    }
    await this.store.wipe();
    this.emit({
      hasVault: false,
      locked: true,
      tasks: [],
      lists: [],
      webdav: null,
      lan: { ...emptyLanState, server: { ...emptyLanServerStatus } },
      quickSync: true,
      manifest: null,
      devices: [],
    });
  }

  /** Reminder sound choice, persisted and applied to the running scheduler. */
  async setNotificationSound(mode: SoundMode): Promise<void> {
    this.emit({ notificationSound: mode });
    await this.store.setMeta(MetaKey.notificationSound, mode);
    if (mode === 'chime') previewSound('chime');
  }

  /** Desktop shell (no-ops in a browser)                               */
  /* ---------------------------------------------------------------- */

  async loadDesktopInfo(): Promise<void> {
    if (desktopAvailable()) {
      const info = await desktopInfo();
      if (!info) return;
      this.emit({
        desktop: {
          available: true,
          closeToTray: info.closeToTray,
          openAtLogin: info.openAtLogin,
          version: info.version,
          electron: info.electron,
          secureStorage: info.secureStorage,
          stayUnlocked: info.stayUnlocked,
          loginItemPath: info.loginItemPath ?? null,
        },
      });
      // First run registered autostart; say so rather than changing a system
      // setting silently.
      if (info.firstRunApplied) {
        this.toast({ messageKey: 'desktop.first_run_enabled', ttl: 12000 });
      }
      return;
    }

    // iOS: the Keychain fills the same role as the desktop keyring, so the
    // "stay unlocked" option must be offered (and reported) here too. Everywhere
    // else the app stores the secret itself — see SecretStoreKind.
    if (isNativeApp()) {
      const kind = await nativeSecretStore();
      if (kind !== 'keychain') return;
      const stored = (await loadNativeSecret()) !== null;
      this.emit({ desktop: { ...this.state.desktop, secureStorage: true, stayUnlocked: stored } });
      return;
    }

    // Browser (and any platform without an OS store): the app keeps the secret
    // locally so the passphrase is asked once, not on every launch.
    this.emit({
      desktop: { ...this.state.desktop, secureStorage: true, stayUnlocked: await this.hasDeviceSecret() },
    });
  }

  async setOpenAtLogin(enabled: boolean): Promise<void> {
    const applied = await setOpenAtLogin(enabled);
    const value = applied ?? enabled;
    this.emit({ desktop: { ...this.state.desktop, openAtLogin: value } });
    this.toast({ messageKey: value ? 'desktop.autostart_on' : 'desktop.autostart_off' });
  }

  async setCloseToTray(enabled: boolean): Promise<void> {
    const applied = await setCloseToTray(enabled);
    this.emit({ desktop: { ...this.state.desktop, closeToTray: applied ?? enabled } });
  }

  async quitDesktop(): Promise<void> {
    const bridge = desktopBridge();
    await bridge?.quit();
  }

  /* ---------------------------------------------------------------- */
  /* Updates                                                           */
  /* ---------------------------------------------------------------- */

  markUpdateReady(): void {
    if (this.state.updateReady) return;
    this.emit({ updateReady: true });
    this.toast({
      messageKey: 'update.available',
      actionKey: 'update.reload',
      actionPayload: { kind: 'reload' },
      ttl: 20000,
    });
  }

  /** Clear caches and reload, so the newest build is definitely the one running. */
  async reloadLatest(): Promise<void> {
    this.emit({ updating: true });
    await forceReloadLatest();
  }

  /* ---------------------------------------------------------------- */
  /* Self check                                                        */
  /* ---------------------------------------------------------------- */

  /** Run the step-by-step sync self check (see SyncEngine.selfTest). */
  async runSelfTest(): Promise<SelfTestStep[]> {
    const config = this.state.webdav;
    if (!config) {
      const steps: SelfTestStep[] = [{ labelKey: 'selftest.server', ok: false, detail: 'no WebDAV configured', ms: 0 }];
      this.emit({ selfTest: steps });
      return steps;
    }
    this.emit({ selfTesting: true, selfTest: null });
    const engine =
      this.engine ??
      new SyncEngine({
        store: this.store,
        getConfig: () => config,
        getKeys: () => this.keys,
        getVault: () => this.vault,
        deviceId: this.state.deviceId,
        deviceName: this.state.deviceName,
        callbacks: { onState: () => undefined },
      });
    try {
      const steps = await engine.selfTest();
      this.emit({ selfTest: steps });
      return steps;
    } finally {
      this.emit({ selfTesting: false });
    }
  }

  /* ---------------------------------------------------------------- */
  /* AI assistant (optional)                                           */
  /* ---------------------------------------------------------------- */

  async setAiConfig(patch: Partial<AiConfig>): Promise<void> {
    const next: AiConfig = { ...this.state.ai, ...patch };
    this.emit({ ai: next });
    await this.store.setMeta(MetaKey.ai, next);
  }

  async testAiConnection(): Promise<{ ok: boolean; detail: string }> {
    return testAi(this.state.ai);
  }

  /**
   * Ask the configured model to structure a sentence. Throws AiError, which the
   * caller turns into a readable message; the local parser remains the fallback.
   */
  async aiParse(text: string): Promise<AiTaskDraft[]> {
    const result = await parseWithAi(text, this.state.ai, { now: Date.now(), tz: currentTimezone() });
    return result.tasks;
  }

  /** Create one task per AI draft (used by the quick-add confirm card). */
  async addDrafts(drafts: AiTaskDraft[], listId?: string | null): Promise<string[]> {
    const ids: string[] = [];
    for (const draft of drafts) {
      /**
       * 标题为空的草稿直接跳过——手机端一直是这样（`if (title.isEmpty) continue`），
       * 桌面端以前漏了这一步。
       *
       * 后果很具体：模型偶尔会把一句话拆成「只有时间、没有标题」的一条，落库后
       * 就是一张「未命名任务」的卡片，再同步到手机上还是「未命名任务」。用户看到
       * 的就是「电脑端识别不到标题」。
       */
      if (!draft.title || !draft.title.trim()) continue;
      const reminders = (draft.reminderOffsets ?? []).map((seconds) => ({
        id: uuid(),
        offsetSecs: seconds,
        absolute: null,
        firedAt: null,
      }));
      ids.push(
        await this.addTask({
          title: draft.title.trim(),
          listId: listId ?? null,
          notes: draft.notes ?? undefined,
          due: draft.dueAt
            ? { at: draft.dueAt, isAllDay: draft.isAllDay === true, tz: currentTimezone() }
            : null,
          priority: draft.priority ?? 'none',
          tags: draft.tags ?? [],
          reminders,
          subtasks: draft.subtasks ?? [],
          recurrence: draft.recurrence ?? null,
          source: 'ai',
        }),
      );
    }
    return ids;
  }

  /* ---------------------------------------------------------------- */
  /* Voice input                                                       */
  /* ---------------------------------------------------------------- */

  private speech: SpeechSession | null = null;
  private recorder: AudioRecorder | null = null;

  voiceAvailable(): boolean {
    return speechRecognitionAvailable() || (AudioRecorder.supported() && Boolean(this.state.ai.asrModel));
  }

  /**
   * Start dictation. The browser's own recogniser is used when it exists (live,
   * no configuration); otherwise, and if a transcription model is configured,
   * audio is recorded and sent through the relay.
   */
  async startVoice(): Promise<void> {
    this.emit({ voice: { state: 'listening', text: '', errorKey: null } });
    const useBrowser = speechRecognitionAvailable();
    if (useBrowser) {
      const session = startSpeechRecognition(resolveLocale(this.state.locale), {
        onPartial: (text) => this.emit({ voice: { state: 'listening', text, errorKey: null } }),
        onFinal: (text) => {
          this.emit({ voice: { state: 'idle', text, errorKey: text ? null : 'voice.empty' } });
          this.speech = null;
        },
        onError: (reason) => {
          this.speech = null;
          // Fall back to the configured transcription service when possible.
          if (this.state.ai.asrModel && AudioRecorder.supported()) {
            this.emit({ voice: { state: 'idle', text: '', errorKey: null } });
            this.toast({ messageKey: 'voice.error', args: { reason }, ttl: 4000 });
            void this.recordAndTranscribe();
            return;
          }
          const key = reason === 'not-allowed' || reason === 'service-not-allowed' ? 'voice.denied' : 'voice.error';
          this.emit({ voice: { state: 'idle', text: '', errorKey: key } });
          this.toast({ messageKey: key, args: { reason }, ttl: 5000 });
        },
        onEnd: () => {
          this.speech = null;
          if (this.state.voice.state === 'listening') this.emit({ voice: { state: 'idle', text: this.state.voice.text, errorKey: null } });
        },
      });
      if (!session) {
        this.emit({ voice: { state: 'idle', text: '', errorKey: 'voice.unsupported' } });
        return;
      }
      this.speech = session;
      return;
    }

    if (this.state.ai.asrModel && AudioRecorder.supported()) {
      await this.recordAndTranscribe();
      return;
    }
    this.emit({ voice: { state: 'idle', text: '', errorKey: 'voice.unsupported' } });
    this.toast({ messageKey: 'voice.unsupported', ttl: 5000 });
  }

  stopVoice(): void {
    if (this.speech) {
      this.speech.stop();
      this.speech = null;
      return;
    }
    void this.finishRecording();
  }

  private async recordAndTranscribe(): Promise<void> {
    if (!AudioRecorder.supported()) {
      this.emit({ voice: { state: 'idle', text: '', errorKey: 'voice.unsupported' } });
      return;
    }
    try {
      this.recorder = new AudioRecorder();
      await this.recorder.start();
      this.emit({ voice: { state: 'listening', text: '', errorKey: null } });
    } catch (error) {
      this.recorder = null;
      const denied = error instanceof Error && /denied|NotAllowed/i.test(error.message);
      const key = denied ? 'voice.denied' : 'voice.error';
      this.emit({ voice: { state: 'idle', text: '', errorKey: key } });
      this.toast({ messageKey: key, args: { reason: error instanceof Error ? error.message : '' }, ttl: 5000 });
    }
  }

  private async finishRecording(): Promise<void> {
    const recorder = this.recorder;
    if (!recorder) return;
    this.recorder = null;
    this.emit({ voice: { state: 'transcribing', text: '', errorKey: null } });
    try {
      const blob = await recorder.stop();
      if (blob.size === 0) {
        this.emit({ voice: { state: 'idle', text: '', errorKey: 'voice.empty' } });
        return;
      }
      const text = await transcribeAudio(blob, this.state.ai, { language: this.state.locale });
      this.emit({ voice: { state: 'idle', text, errorKey: text ? null : 'voice.empty' } });
    } catch (error) {
      const reason = error instanceof Error ? error.message : String(error);
      this.emit({ voice: { state: 'idle', text: '', errorKey: 'voice.error' } });
      this.toast({ messageKey: 'voice.error', args: { reason: reason.slice(0, 120) }, ttl: 6000 });
    }
  }

  clearVoice(): void {
    if (this.state.voice.text) this.emit({ voice: { state: 'idle', text: '', errorKey: null } });
  }

  /* ---------------------------------------------------------------- */
  /* Notifications                                                     */
  /* ---------------------------------------------------------------- */

  async requestNotificationPermission(): Promise<NotificationPermission | 'unsupported'> {
    let permission: NotificationPermission | 'unsupported';
    if (this.scheduler) {
      permission = await this.scheduler.requestPermission();
    } else if (notificationSupported()) {
      // The first-run screen has no scheduler yet. Still honour the browser
      // permission request when the page is opened, so reminders can ring as
      // soon as the user starts using the app.
      permission = await Notification.requestPermission();
    } else {
      permission = 'unsupported';
    }
    this.emit({ notifications: { supported: notificationSupported(), permission } });
    return permission;
  }

  async sendTestNotification(): Promise<boolean> {
    return (await this.scheduler?.sendTestNotification()) ?? false;
  }

  /** The desktop shell delivered a reminder; record it so it is not repeated. */
  async markReminderDelivered(key: string, taskId: string): Promise<void> {
    await this.scheduler?.markDelivered(key, taskId);
  }

  /**
   * Mobile setup, run once per launch: ask for the notification permission (the
   * OS only shows the dialog while the app is in the foreground), make sure the
   * channel exists — on Android the channel owns the sound, so the app offers no
   * sound setting of its own — and report whether exact alarms are allowed.
   */
  async prepareNativeNotifications(): Promise<void> {
    if (!isNativeApp()) return;
    const state = await ensureNativeNotificationSetup();
    this.emit({
      notifications: { supported: true, permission: state.granted ? 'granted' : 'denied' },
      nativeNotifications: state,
    });
    if (state.granted) await this.rescheduleReminders();
  }

  /** Open the OS screen where exact alarms / notification settings live. */
  async openNativeNotificationSettings(): Promise<void> {
    if (!isNativeApp()) return;
    await openExactAlarmSettings();
  }

  async rescheduleReminders(): Promise<number> {
    const count = (await this.scheduler?.reschedule()) ?? 0;
    this.emit({ watched: this.scheduler?.getWatched() ?? [] });
    return count;
  }

  /** How many timers the native shell holds; null on platforms without one. */
  async armedReminderCount(): Promise<number | null> {
    return this.scheduler?.armedCount ?? null;
  }

  /**
   * Create a real reminder a minute from now, so the whole delivery path can be
   * verified on the spot.
   *
   * It creates an ordinary task with an ordinary reminder — no special casing —
   * because the point is to exercise exactly what a normal reminder does:
   * schedule, notification, sound, lock screen, tray.
   */
  async createTestReminder(secondsFromNow = 60): Promise<string> {
    const at = Date.now() + Math.max(10, secondsFromNow) * 1000;
    const listId = this.state.lists.find((list) => !list.deleted)?.id ?? null;
    const id = await this.addTask({
      title: this.state.locale === 'zh-Hans' ? '测试提醒（可以删掉）' : 'Test reminder (safe to delete)',
      listId,
      due: { at, isAllDay: false, tz: currentTimezone() },
      reminders: [{ id: uuid(), offsetSecs: 0, absolute: null, firedAt: null }],
      source: 'manual',
    });
    await this.rescheduleReminders();
    return id;
  }

  getNotificationPlan(): NotificationPlanItem[] {
    return this.state.watched;
  }

  /* ---------------------------------------------------------------- */
  /* Toasts                                                            */
  /* ---------------------------------------------------------------- */

  toast(input: ToastInput): string {
    const id = uuid();
    const toast: Toast = {
      id,
      messageKey: input.messageKey,
      args: input.args,
      actionKey: input.actionKey,
      actionPayload: input.actionPayload,
      createdAt: Date.now(),
      ttl: input.ttl ?? 3000,
    };
    this.emit({ toasts: [...this.state.toasts.slice(-3), toast] });
    setTimeout(() => this.dismissToast(id), toast.ttl);
    return id;
  }

  dismissToast(id: string): void {
    this.emit({ toasts: this.state.toasts.filter((t) => t.id !== id) });
  }

  async runToastAction(toast: Toast): Promise<void> {
    const payload = toast.actionPayload as
      | { kind?: string; id?: string; done?: boolean; dayAt?: number }
      | undefined;
    this.dismissToast(toast.id);
    if (payload?.kind === 'reload') {
      await this.reloadLatest();
      return;
    }
    if (!payload?.id) return;
    if (payload.kind === 'delete') await this.restoreTask(payload.id);
    else if (payload.kind === 'complete') await this.completeTask(payload.id, payload.done === true, payload.dayAt);
    else if (payload.kind === 'skip') await this.unskipTaskDay(payload.id, payload.dayAt);
    else await this.undoLast();
  }

  /* ---------------------------------------------------------------- */
  /* Derived helpers                                                   */
  /* ---------------------------------------------------------------- */

  dashRange: DashRange = '7d';

  setDashRange(range: DashRange): void {
    this.dashRange = range;
    this.emit({});
  }

  stats() {
    return { tasks: this.state.tasks, locale: this.state.locale };
  }
}

function resolveTheme(theme: ThemeMode): 'light' | 'dark' {
  if (theme !== 'system') return theme;
  if (typeof window !== 'undefined' && window.matchMedia) {
    return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
  }
  return 'light';
}

function inverseOf(value: unknown): unknown {
  if (value === true) return false;
  if (value === false) return true;
  if (value === null) return null;
  return value;
}

function nextOccurrence(task: Task): number | null {
  if (!task.due || !task.recurrence) return null;
  const date = new Date(task.due.at);
  const rule = task.recurrence.toUpperCase();
  if (rule.includes('DAILY')) date.setDate(date.getDate() + 1);
  else if (rule.includes('WEEKLY')) date.setDate(date.getDate() + 7);
  else if (rule.includes('MONTHLY')) date.setMonth(date.getMonth() + 1);
  else return null;
  return date.getTime();
}

function randomDeviceId(): DeviceId {
  const bytes = new Uint8Array(8);
  if (typeof crypto !== 'undefined' && crypto.getRandomValues) crypto.getRandomValues(bytes);
  else for (let i = 0; i < bytes.length; i += 1) bytes[i] = Math.floor(Math.random() * 256);
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

function defaultDeviceName(): string {
  if (typeof navigator === 'undefined') return 'Web';
  const ua = navigator.userAgent;
  if (/iPhone|iPad/i.test(ua)) return 'iPhone';
  if (/Android/i.test(ua)) return 'Android';
  if (/Macintosh/i.test(ua)) return 'Mac';
  if (/Windows/i.test(ua)) return 'Windows PC';
  if (/Linux/i.test(ua)) return 'Linux';
  return 'Web browser';
}

export const appStore = new AppStore();

export function useApp<T>(selector: (state: AppState) => T): T {
  return useSyncExternalStore(
    appStore.subscribe,
    () => selector(appStore.getState()),
    () => selector(appStore.getState()),
  );
}

export { estimateStrength, isRecoveryWellFormed };
export type { DocRecord };

/** YYYY-MM-DD，和 completedDay:<day> 字段用同一个格式。 */
function dayKey(at: number): string {
  const date = new Date(at);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

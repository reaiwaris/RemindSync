/**
 * RemindSync — shared domain types.
 *
 * Everything the app stores locally lives in a *field-keyed LWW map* (see crdt.ts).
 * That gives us: idempotent merges, convergent replicas, no lost updates, and a
 * wire format (Op) that is small, immutable and append-only.
 */

export type Uuid = string;
/** 16 hex chars = 8 bytes, stable per browser profile. */
export type DeviceId = string;

/* ------------------------------------------------------------------ */
/* Hybrid Logical Clock                                                */
/* ------------------------------------------------------------------ */

export interface Hlc {
  /** Physical wall clock, ms since epoch. Used as primary comparand. */
  wallMs: number;
  /** Monotonic counter for events inside the same ms. */
  counter: number;
  /** Final tie-break so replicas always agree. */
  deviceId: DeviceId;
}

/* ------------------------------------------------------------------ */
/* Task model (materialised view handed to the UI)                     */
/* ------------------------------------------------------------------ */

export type Priority = 'none' | 'low' | 'medium' | 'high';
export type TaskStatus = 'todo' | 'done' | 'cancelled';
export type TaskSource = 'manual' | 'ai' | 'import';

export interface Due {
  /** Epoch ms of the due instant (for all-day tasks: local midnight). */
  at: number;
  isAllDay: boolean;
  /** IANA zone the task was authored in; null = floating (follows device). */
  tz: string | null;
}

export interface Reminder {
  id: Uuid;
  /** Offset before `due.at`, in seconds. Exactly one of offsetSecs/absolute is set. */
  offsetSecs: number | null;
  /** Absolute epoch ms. */
  absolute: number | null;
  label?: string;
  /** Set when the reminder already fired, so it never fires twice. */
  firedAt?: number | null;
}

export interface Subtask {
  id: Uuid;
  title: string;
  done: boolean;
  /** Fractional index used for ordering; concurrent inserts converge by (order, id). */
  order: string;
}

export interface Task {
  id: Uuid;
  listId: Uuid;
  title: string;
  notes: string;
  due: Due | null;
  /** RFC 5545 RRULE subset (FREQ=DAILY|WEEKLY|MONTHLY|YEARLY[;INTERVAL=n][;BYDAY=..]). */
  recurrence: string | null;
  priority: Priority;
  tags: string[];
  subtasks: Subtask[];
  reminders: Reminder[];
  status: TaskStatus;
  createdAt: number;
  completedAt: number | null;
  source: TaskSource;
  /** 强提醒（通知持续显示、不可忽略）。存储值；未授权时按普通通知发送。 */
  strongReminder?: boolean;
  /** Fractional index inside a list. */
  order: string;
  /**
   * 重复任务里已经完成过的那些天。
   *
   * 两种写法都在库里：桌面写 `YYYY-MM-DD`，手机写 `YYYY-MM-DDTHH:mm`
   * （`app_flutter` 的 `stampKey`）。读取一律用 `time.ts` 的 `noteDayKey` /
   * `hasDayNote` 按日期前缀比较，不要整串 `===`。
   */
  completedDays?: string[];
  /**
   * 重复任务里被单独跳过（删掉「这一次」）的那些天（YYYY-MM-DD）。
   *
   * 和 completedDays 同构：按天空集合、字段级 HLC、合并取并集。它只表示
   * 「这一天不需要这一次」，整串重复规则（recurrence / due）完全不动，
   * 所以明天及以后的实例照旧出现。
   */
  skippedDays?: string[];
  /** Tombstone: kept 90 days so a delete cannot be resurrected by a stale replica. */
  deleted: boolean;
  deletedAt: number | null;
  /** Highest HLC that touched this document — drives incremental pulls. */
  updatedAt: number;
}

export interface TaskList {
  id: Uuid;
  name: string;
  icon: string;
  createdAt: number;
  order: string;
  deleted: boolean;
}

/* ------------------------------------------------------------------ */
/* CRDT document + operations                                          */
/* ------------------------------------------------------------------ */

export type DocId = string; // "t:<uuid>" | "l:<uuid>"

export interface DocRecord {
  id: DocId;
  /** field key -> value. `null` is a tombstone for that field. */
  values: Record<string, unknown>;
  /** field key -> HLC of the write that produced `values[key]`. */
  clocks: Record<string, Hlc>;
}

export interface FieldPatch {
  key: string;
  value: unknown;
  hlc: Hlc;
}

export type OpKind = 'create' | 'update' | 'delete' | 'restore' | 'patch';

export interface Op {
  opId: Uuid;
  deviceId: DeviceId;
  hlc: Hlc;
  docId: DocId;
  kind: OpKind;
  patches: FieldPatch[];
  /** Wall-clock ms when the op was produced (diagnostics only). */
  ts: number;
}

/* ------------------------------------------------------------------ */
/* Sync protocol                                                       */
/* ------------------------------------------------------------------ */

export interface OpMeta {
  size: number;
  hlc: Hlc;
  deviceId: DeviceId;
}

export interface Manifest {
  /** Monotonic sync generation. */
  version: number;
  updatedAt: number;
  deviceId: DeviceId;
  deviceName: string;
  /** logical opId -> meta. */
  oplogIndex: Record<string, OpMeta>;
  snapshotId: Uuid | null;
  /** Snapshot covers every op with a strictly lower HLC. */
  snapshotHlc: Hlc | null;
}

export type SyncPhase =
  | 'idle'
  | 'checking'
  | 'downloading'
  | 'merging'
  | 'uploading'
  | 'done'
  | 'error'
  | 'offline';

/** The five-state indicator required by F-08. */
export type SyncStatus = 'synced' | 'syncing' | 'pending' | 'offline' | 'error';

export interface SyncState {
  status: SyncStatus;
  phase: SyncPhase;
  pendingCount: number;
  lastSyncedAt: number | null;
  /** i18n key for the last failure (shown as-is when there is no detail). */
  lastError: string | null;
  /** Raw message of the last failure — the part that actually helps debugging. */
  lastErrorDetail: string | null;
  /** Rolling diagnostics for the sync log view. */
  log: SyncLogEntry[];
  retryCount: number;
  nextRetryAt: number | null;
  bytesLastRun: number;
  opsLastRun: number;
  /** 本轮实际用的通道：局域网 / 网盘；还没跑过是 null。 */
  transport?: 'lan' | 'remote' | null;
  /** transport === 'lan' 时的设备名。 */
  transportName?: string | null;
  /** 最近的非致命问题（例如局域网失败后回退网盘的原因），最新在前。 */
  problems?: SyncProblem[];
}

/**
 * 一条「最近问题」。
 *
 * 用 i18n key + args 而不是拼好的句子：界面切语言时旧记录也跟着变。
 * [detail] 放原始错误（HTTP 状态、系统错误），只用于排查。
 */
export interface SyncProblem {
  at: number;
  messageKey: string;
  args?: Record<string, string | number>;
  detail?: string;
}

export interface SelfTestStep {
  /** i18n key describing what was attempted. */
  labelKey: string;
  ok: boolean;
  detail?: string;
  ms: number;
}

export interface SyncLogEntry {
  at: number;
  level: 'info' | 'warn' | 'error';
  /** i18n key + args, so the log stays bilingual. */
  messageKey: string;
  args?: Record<string, string | number>;
}

export interface WebdavConfig {
  /** Base URL of the DAV share, e.g. https://dav.jianguoyun.com/dav */
  url: string;
  username: string;
  password: string;
  /** Root folder inside the DAV share. */
  root: string;
  /**
   * `relay` sends requests through the local relay (server/relay.mjs) so any
   * WebDAV host works despite missing CORS headers; `direct` talks to the host
   * itself and only works when it sends CORS headers.
   */
  mode: 'relay' | 'direct';
  /** Relay origin; empty = same origin that served the app. */
  relayBase?: string;
  /** Optional shared secret when the relay is exposed beyond localhost. */
  relayToken?: string;
  /**
   * Extra headers attached to every request made with this configuration.
   *
   * 局域网同步用它带 `x-remindsync-key: <同步密钥指纹>`；对端每个请求都要
   * 核对这个指纹，缺了就是 403。
   */
  headers?: Record<string, string>;
}

export interface DeviceRecord {
  deviceId: DeviceId;
  name: string;
  /** HMAC-derived file name on the server. */
  fileName: string;
  createdAt: number;
  lastSeenAt: number;
  platform: string;
}

/* ------------------------------------------------------------------ */
/* Vault (key material)                                                */
/* ------------------------------------------------------------------ */

export interface KdfParams {
  alg: 'argon2id13';
  salt: string; // base64
  opslimit: number;
  memlimit: number;
}

export interface KeyWrap {
  type: 'passphrase' | 'recovery';
  kdf?: KdfParams;
  nonce: string; // base64
  ciphertext: string; // base64
}

export interface Vault {
  version: 1;
  createdAt: number;
  /** AES-256-KW when the platform has it, otherwise XChaCha20-Poly1305. */
  wrapAlg: 'AES-KW' | 'XCHACHA20-POLY1305';
  wraps: KeyWrap[];
  /** Public, non-secret hint so the user recognises the vault. */
  label: string;
}

/* ------------------------------------------------------------------ */
/* AI parser                                                           */
/* ------------------------------------------------------------------ */

export interface ParsedField<T> {
  value: T;
  /** 0..1 — below the threshold the UI marks it with a dashed underline. */
  confidence: number;
  /** The slice of the input this value came from, for highlighting. */
  span?: [number, number];
}

export interface ParseResult {
  raw: string;
  title: ParsedField<string>;
  due: ParsedField<Due> | null;
  reminders: ParsedField<number>[]; // offsets in seconds
  tags: ParsedField<string>[];
  subtasks: ParsedField<string>[];
  notes: ParsedField<string> | null;
  /** True when nothing but the raw text could be understood. */
  degraded: boolean;
}

/* ------------------------------------------------------------------ */
/* Dashboard                                                           */
/* ------------------------------------------------------------------ */

export type DashRange = '7d' | '30d' | 'all';

export interface DashboardData {
  range: DashRange;
  /** "YYYY-MM-DD" -> completed count. */
  completionTrend: Array<{ date: string; completed: number; created: number }>;
  statusDistribution: Array<{ key: 'todo' | 'done' | 'overdue' | 'cancelled'; count: number }>;
  tagDistribution: Array<{ tag: string; count: number }>;
  /** [weekday 0-6, hour 0-23, count] */
  heatmap: Array<[number, number, number]>;
  priorityDistribution: Array<{ key: Priority; count: number }>;
  completionRate: number;
  streakDays: number;
  avgLeadMinutes: number;
  totalTasks: number;
}

/* ------------------------------------------------------------------ */
/* Misc                                                                */
/* ------------------------------------------------------------------ */

export interface Toast {
  id: string;
  messageKey: string;
  args?: Record<string, string | number>;
  actionKey?: string;
  actionPayload?: unknown;
  createdAt: number;
  /** ms; action toasts live longer. */
  ttl: number;
}

export type ThemeMode = 'light' | 'dark' | 'system';
/** 列表密度：纯观感选项，未授权时回落到 standard。 */
export type Density = 'compact' | 'standard' | 'relaxed';
export type Locale =
  | 'zh-Hans'
  | 'zh-Hant'
  | 'ja'
  | 'es'
  | 'fr'
  | 'de'
  | 'en'
  | 'system';

/**
 * Optional AI assistant. Off by default: the app is fully functional with local
 * rules only. When enabled, requests are relayed by the local process to the
 * endpoint the user configured, so the page keeps a `connect-src 'self'` policy
 * and the API key never appears in a URL or a log line.
 */
export interface AiConfig {
  enabled: boolean;
  /** e.g. https://api.openai.com/v1 — OpenAI-compatible chat/transcription API. */
  baseUrl: string;
  apiKey: string;
  model: string;
  /** Speech-to-text model; empty = use only the browser's speech API. */
  asrModel: string;
}

export interface AiTaskDraft {
  title: string;
  dueAt?: number | null;
  isAllDay?: boolean;
  reminderOffsets?: number[] | null;
  tags?: string[] | null;
  subtasks?: string[] | null;
  notes?: string | null;
  priority?: Priority | null;
  recurrence?: string | null;
}

export interface AiParseResult {
  tasks: AiTaskDraft[];
  model: string;
  /** Raw assistant text, kept for the "why did it say that" view. */
  raw: string;
}

export interface NotificationPlanItem {
  taskId: Uuid;
  taskTitle: string;
  reminderId: Uuid;
  fireAt: number;
  /** 用户是否给这条任务开了强提醒（存储值；是否真的强提醒还要看权益）。 */
  strong?: boolean;
}

export interface BackupPayload {
  kind: 'remindsync-backup';
  version: 1;
  exportedAt: number;
  deviceId: DeviceId;
  docs: DocRecord[];
  lists: DocRecord[];
  manifest: Manifest | null;
}

/**
 * CRDT layer: every task/list is an *LWW map* keyed by field name, where each
 * field carries the HLC of the write that produced it.
 *
 * Why this shape:
 *  - applying an op is one comparison per field, so merges are idempotent,
 *    commutative and associative => all replicas converge (tested).
 *  - no lost updates: two devices editing different fields both win.
 *  - the same two devices editing the *same* field resolve deterministically by
 *    HLC, and the loser is preserved in the op log for the conflict view.
 *
 * Sets and lists on top of the map:
 *  - tags: LWW-element-set. `tag:<name> = true` adds, `tag:<name> = null`
 *    removes; concurrent add/remove resolves by HLC instead of being lost.
 *  - subtasks: keys `sub:<id>.title|done|order`. Membership is the presence of
 *    a non-null `sub:<id>.title`; ordering uses fractional index keys so
 *    concurrent inserts interleave deterministically by (order, id).
 */

import { compareHlc, HlcClock } from './hlc';
import { dayKey, noteDayKey } from './time';
import type {
  DocId,
  DocRecord,
  Due,
  FieldPatch,
  Hlc,
  Op,
  OpKind,
  Priority,
  Reminder,
  Subtask,
  Task,
  TaskList,
  TaskSource,
  TaskStatus,
  Uuid,
} from './types';

export const F = {
  title: 'title',
  notes: 'notes',
  due: 'due',
  recurrence: 'recurrence',
  priority: 'priority',
  status: 'status',
  completedAt: 'completedAt',
  createdAt: 'createdAt',
  listId: 'listId',
  /** 清单的可读名字：光有 id，另一端只能显示一串 UUID。 */
  listName: 'listName',
  source: 'source',
  /** 强提醒开关（按任务存；未授权时调度层降级为普通通知）。 */
  strongReminder: 'strongReminder',
  order: 'order',
  deleted: 'deleted',
  deletedAt: 'deletedAt',
  updatedAt: 'updatedAt',
  reminders: 'reminders',
  name: 'name',
  icon: 'icon',
} as const;

export const tagKey = (name: string) => `tag:${name}`;
export const subKey = (id: Uuid, field: 'title' | 'done' | 'order') => `sub:${id}.${field}`;

/**
 * 重复任务的「某一天」字段。
 *
 * completedDay 记「这一天做完了」，skippedDay 记「这一天不需要这一次」。
 * 两者都是一天一个字段（值 true / null），所以并发合并是**集合并集**：
 * 两台设备各删一天，合并后两天都不出现；同一天并发增删才按 HLC 定胜负。
 */
const completedDayKey = (day: string) => `completedDay:${day}`;
const skippedDayKey = (day: string) => `skippedDay:${day}`;
const COMPLETED_DAY_PREFIX = 'completedDay:';
const SKIPPED_DAY_PREFIX = 'skippedDay:';

const SUB_TITLE_RE = /^sub:([^.]+)\.title$/;

/* ------------------------------------------------------------------ */
/* Fractional index ordering                                           */
/* ------------------------------------------------------------------ */

const ALPHABET = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
const KEY_WIDTH = 12;
const BASE = BigInt(ALPHABET.length);
const KEY_MAX = BASE ** BigInt(KEY_WIDTH);

export function encodeKey(n: bigint): string {
  let out = '';
  let v = n;
  for (let i = 0; i < KEY_WIDTH; i += 1) {
    out = ALPHABET[Number(v % BASE)] + out;
    v /= BASE;
  }
  return out;
}

export function decodeKey(s: string | null | undefined): bigint {
  if (!s) return 0n;
  let v = 0n;
  for (const ch of s) {
    const idx = ALPHABET.indexOf(ch);
    if (idx < 0) return 0n;
    v = v * BASE + BigInt(idx);
  }
  return v;
}

/** First order key of an empty list. */
export function firstKey(): string {
  return encodeKey(KEY_MAX / 2n);
}

/**
 * A key strictly between `a` and `b` (null = open end).
 * Returns null when the gap is exhausted; the caller then rebalances the list.
 */
export function keyBetween(a: string | null, b: string | null): string | null {
  const lo = a ? decodeKey(a) : 0n;
  const hi = b ? decodeKey(b) : KEY_MAX;
  if (hi - lo < 2n) return null;
  return encodeKey(lo + (hi - lo) / 2n);
}

/** Evenly spaced keys for the whole list — used only when a gap runs out. */
export function rebalance(count: number): string[] {
  const step = KEY_MAX / BigInt(count + 1);
  return Array.from({ length: count }, (_, i) => encodeKey(step * BigInt(i + 1)));
}

/* ------------------------------------------------------------------ */
/* Documents                                                           */
/* ------------------------------------------------------------------ */

export const taskDocId = (id: Uuid): DocId => `t:${id}`;
export const listDocId = (id: Uuid): DocId => `l:${id}`;
export const isTaskDoc = (id: DocId) => id.startsWith('t:');
export const docUuid = (id: DocId) => id.slice(2);

export function emptyDoc(id: DocId): DocRecord {
  return { id, values: {}, clocks: {} };
}

export interface ApplyResult {
  changed: boolean;
  /** Field keys whose value actually changed (drives UI diffing). */
  changedKeys: string[];
}

/** Merge one op into a document. Idempotent: applying twice is a no-op. */
export function applyOp(doc: DocRecord, op: Op): ApplyResult {
  const changedKeys: string[] = [];
  for (const patch of op.patches) {
    const current = doc.clocks[patch.key];
    if (current && compareHlc(patch.hlc, current) <= 0) continue;
    const previous = doc.values[patch.key];
    const next = patch.value === undefined ? null : patch.value;
    if (!sameValue(previous, next)) changedKeys.push(patch.key);
    doc.values[patch.key] = next;
    doc.clocks[patch.key] = patch.hlc;
  }
  return { changed: changedKeys.length > 0, changedKeys };
}

/** Merge a whole document into another (used by backup import and snapshots). */
export function mergeDoc(target: DocRecord, incoming: DocRecord): ApplyResult {
  const changedKeys: string[] = [];
  for (const [key, hlc] of Object.entries(incoming.clocks)) {
    const current = target.clocks[key];
    if (current && compareHlc(hlc, current) <= 0) continue;
    if (!sameValue(target.values[key], incoming.values[key])) changedKeys.push(key);
    target.values[key] = incoming.values[key];
    target.clocks[key] = hlc;
  }
  return { changed: changedKeys.length > 0, changedKeys };
}

function sameValue(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (a === null || a === undefined || b === null || b === undefined) return false;
  if (typeof a !== typeof b) return false;
  if (typeof a === 'object') return JSON.stringify(a) === JSON.stringify(b);
  return false;
}

/* ------------------------------------------------------------------ */
/* Materialisation (doc -> UI view)                                    */
/* ------------------------------------------------------------------ */

const asString = (v: unknown, fallback = ''): string => (typeof v === 'string' ? v : fallback);
const asNumber = (v: unknown, fallback = 0): number => (typeof v === 'number' && Number.isFinite(v) ? v : fallback);
const asBool = (v: unknown): boolean => v === true;

function asDue(v: unknown): Due | null {
  if (!v || typeof v !== 'object') return null;
  const d = v as Partial<Due>;
  if (typeof d.at !== 'number') return null;
  return { at: d.at, isAllDay: d.isAllDay === true, tz: typeof d.tz === 'string' ? d.tz : null };
}

function asReminders(v: unknown): Reminder[] {
  if (!Array.isArray(v)) return [];
  const out: Reminder[] = [];
  for (const item of v) {
    if (!item || typeof item !== 'object') continue;
    const r = item as Partial<Reminder>;
    if (typeof r.id !== 'string') continue;
    out.push({
      id: r.id,
      offsetSecs: typeof r.offsetSecs === 'number' ? r.offsetSecs : null,
      absolute: typeof r.absolute === 'number' ? r.absolute : null,
      label: typeof r.label === 'string' ? r.label : undefined,
      firedAt: typeof r.firedAt === 'number' ? r.firedAt : null,
    });
  }
  return out;
}

export function materializeTask(doc: DocRecord): Task {
  const v = doc.values;
  const subtasks: Subtask[] = [];
  for (const [key, value] of Object.entries(v)) {
    const m = SUB_TITLE_RE.exec(key);
    if (!m || typeof value !== 'string') continue;
    const id = m[1];
    subtasks.push({
      id,
      title: value,
      done: asBool(v[subKey(id, 'done')]),
      order: asString(v[subKey(id, 'order')], ''),
    });
  }
  subtasks.sort((a, b) => (a.order === b.order ? a.id.localeCompare(b.id) : a.order < b.order ? -1 : 1));

  const tags: string[] = [];
  const completedDays: string[] = [];
  const skippedDays: string[] = [];
  for (const [key, value] of Object.entries(v)) {
    if (key.startsWith(COMPLETED_DAY_PREFIX) && value === true) {
      completedDays.push(key.slice(COMPLETED_DAY_PREFIX.length));
    }
    if (key.startsWith(SKIPPED_DAY_PREFIX) && value === true) {
      skippedDays.push(key.slice(SKIPPED_DAY_PREFIX.length));
    }
    if (key.startsWith('tag:') && value === true) tags.push(key.slice(4));
  }
  tags.sort((a, b) => a.localeCompare(b));

  const status = asString(v[F.status], 'todo') as TaskStatus;
  return {
    id: docUuid(doc.id),
    listId: asString(v[F.listId]),
    title: asString(v[F.title], ''),
    notes: asString(v[F.notes], ''),
    due: asDue(v[F.due]),
    recurrence: typeof v[F.recurrence] === 'string' ? (v[F.recurrence] as string) : null,
    priority: asString(v[F.priority], 'none') as Priority,
    tags,
    completedDays: completedDays.sort(),
    skippedDays: skippedDays.sort(),
    subtasks,
    reminders: asReminders(v[F.reminders]),
    status: status === 'done' || status === 'cancelled' ? status : 'todo',
    createdAt: asNumber(v[F.createdAt]),
    completedAt: typeof v[F.completedAt] === 'number' ? (v[F.completedAt] as number) : null,
    source: asString(v[F.source], 'manual') as TaskSource,
    strongReminder: asBool(v[F.strongReminder]),
    order: asString(v[F.order], firstKey()),
    deleted: asBool(v[F.deleted]),
    deletedAt: typeof v[F.deletedAt] === 'number' ? (v[F.deletedAt] as number) : null,
    updatedAt: maxClockMs(doc),
  };
}

export function materializeList(doc: DocRecord): TaskList {
  return {
    id: docUuid(doc.id),
    name: asString(doc.values[F.name]),
    icon: asString(doc.values[F.icon], 'list'),
    createdAt: asNumber(doc.values[F.createdAt]),
    order: asString(doc.values[F.order], firstKey()),
    deleted: asBool(doc.values[F.deleted]),
  };
}

function maxClockMs(doc: DocRecord): number {
  let max = 0;
  for (const hlc of Object.values(doc.clocks)) if (hlc.wallMs > max) max = hlc.wallMs;
  return max;
}

/* ------------------------------------------------------------------ */
/* Op construction                                                     */
/* ------------------------------------------------------------------ */

let opCounter = 0;

export function newOpId(seed?: string): string {
  if (seed) return seed;
  opCounter += 1;
  const rnd =
    typeof crypto !== 'undefined' && 'randomUUID' in crypto
      ? crypto.randomUUID()
      : `${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;
  return `${rnd}-${opCounter.toString(36)}`;
}

export function uuid(): Uuid {
  if (typeof crypto !== 'undefined' && 'randomUUID' in crypto) return crypto.randomUUID();
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const val = c === 'x' ? r : (r & 0x3) | 0x8;
    return val.toString(16);
  });
}

export interface OpBuilder {
  deviceId: string;
  clock: HlcClock;
}

export function buildOp(
  builder: OpBuilder,
  docId: DocId,
  kind: OpKind,
  entries: Array<{ key: string; value: unknown }>,
  hlc?: Hlc,
): Op {
  const stamp = hlc ?? builder.clock.tick();
  const patches: FieldPatch[] = entries.map((e) => ({ key: e.key, value: e.value, hlc: stamp }));
  return {
    opId: newOpId(),
    deviceId: builder.deviceId,
    hlc: stamp,
    docId,
    kind,
    patches,
    ts: Date.now(),
  };
}

/** Field entries that create a brand-new task document. */
export function createTaskEntries(input: {
  id: Uuid;
  listId: Uuid;
  /** 清单名。手机端只认名字，所以电脑端两个都写。 */
  listName?: string;
  title: string;
  notes?: string;
  due?: Due | null;
  priority?: Priority;
  tags?: string[];
  reminders?: Reminder[];
  subtasks?: Array<{ id: Uuid; title: string; order: string; done?: boolean }>;
  source?: TaskSource;
  strongReminder?: boolean;
  order: string;
  createdAt: number;
  recurrence?: string | null;
}): Array<{ key: string; value: unknown }> {
  const entries: Array<{ key: string; value: unknown }> = [
    { key: F.title, value: input.title },
    { key: F.notes, value: input.notes ?? '' },
    { key: F.due, value: input.due ?? null },
    { key: F.recurrence, value: input.recurrence ?? null },
    { key: F.listId, value: input.listId },
    { key: F.listName, value: input.listName ?? '' },
    { key: F.priority, value: input.priority ?? 'none' },
    { key: F.status, value: 'todo' },
    { key: F.createdAt, value: input.createdAt },
    { key: F.source, value: input.source ?? 'manual' },
    { key: F.strongReminder, value: input.strongReminder === true },
    { key: F.order, value: input.order },
    { key: F.deleted, value: false },
    { key: F.reminders, value: input.reminders ?? [] },
  ];
  for (const tag of input.tags ?? []) entries.push({ key: tagKey(tag), value: true });
  for (const st of input.subtasks ?? []) {
    entries.push({ key: subKey(st.id, 'title'), value: st.title });
    entries.push({ key: subKey(st.id, 'order'), value: st.order });
    entries.push({ key: subKey(st.id, 'done'), value: st.done === true });
  }
  return entries;
}

/** Diff a desired task state against a document into a minimal patch list. */
export function diffTask(
  doc: DocRecord,
  next: Partial<{
    title: string;
    notes: string;
    due: Due | null;
    recurrence: string | null;
    priority: Priority;
    status: TaskStatus;
    completedAt: number | null;
    listId: Uuid;
    order: string;
    deleted: boolean;
    deletedAt: number | null;
    reminders: Reminder[];
    tags: string[];
    completedDays: string[];
    skippedDays: string[];
    strongReminder: boolean;
  }>,
): Array<{ key: string; value: unknown }> {
  const current = materializeTask(doc);
  const out: Array<{ key: string; value: unknown }> = [];
  const put = (key: string, value: unknown, oldValue: unknown) => {
    if (!sameValue(value, oldValue)) out.push({ key, value });
  };

  if (next.title !== undefined) put(F.title, next.title, current.title);
  if (next.notes !== undefined) put(F.notes, next.notes, current.notes);
  if (next.due !== undefined) put(F.due, next.due, current.due);
  if (next.recurrence !== undefined) put(F.recurrence, next.recurrence, current.recurrence);
  if (next.priority !== undefined) put(F.priority, next.priority, current.priority);
  if (next.status !== undefined) put(F.status, next.status, current.status);
  if (next.completedAt !== undefined) put(F.completedAt, next.completedAt, current.completedAt);
  if (next.listId !== undefined) put(F.listId, next.listId, current.listId);
  if (next.order !== undefined) put(F.order, next.order, current.order);
  if (next.deleted !== undefined) put(F.deleted, next.deleted, current.deleted);
  if (next.deletedAt !== undefined) put(F.deletedAt, next.deletedAt, current.deletedAt);
  if (next.reminders !== undefined) put(F.reminders, next.reminders, current.reminders);
  if (next.strongReminder !== undefined) put(F.strongReminder, next.strongReminder, current.strongReminder === true);
  if (next.completedDays !== undefined) {
    const beforeDone = new Set<string>(current.completedDays ?? []);
    const afterDone = new Set<string>(next.completedDays);
    for (const day of afterDone) if (!beforeDone.has(day)) out.push({ key: completedDayKey(day), value: true });
    for (const day of beforeDone) if (!afterDone.has(day)) out.push({ key: completedDayKey(day), value: null });
  }
  // 「只删这一次」和勾选同构：只 patch 那一天，绝不整体覆盖数组。
  if (next.skippedDays !== undefined) {
    const beforeSkipped = new Set<string>(current.skippedDays ?? []);
    const afterSkipped = new Set<string>(next.skippedDays);
    for (const day of afterSkipped) if (!beforeSkipped.has(day)) out.push({ key: skippedDayKey(day), value: true });
    for (const day of beforeSkipped) if (!afterSkipped.has(day)) out.push({ key: skippedDayKey(day), value: null });
  }
  if (next.tags !== undefined) {
    const before = new Set(current.tags);
    const after = new Set(next.tags);
    for (const tag of after) if (!before.has(tag)) out.push({ key: tagKey(tag), value: true });
    for (const tag of before) if (!after.has(tag)) out.push({ key: tagKey(tag), value: null });
  }
  return out;
}

/** Reminder offsets that should fire for a task, incl. recurrence expansion. */
export function reminderFireTimes(
  task: Task,
  from: number,
  until: number,
  limit = 64,
): Array<{ reminderId: Uuid; fireAt: number; occurrenceAt: number }> {
  if (!task.due || task.status !== 'todo') return [];
  const out: Array<{ reminderId: Uuid; fireAt: number; occurrenceAt: number }> = [];
  const occurrences = expandOccurrences(task, from, until);
  for (const occurrence of occurrences) {
    for (const reminder of task.reminders) {
      const fireAt =
        reminder.absolute !== null
          ? reminder.absolute
          : occurrence + (reminder.offsetSecs === null ? 0 : -reminder.offsetSecs * 1000);
      if (fireAt >= from && fireAt <= until) {
        out.push({ reminderId: reminder.id, fireAt, occurrenceAt: occurrence });
      }
    }
    if (out.length >= limit) break;
  }
  out.sort((a, b) => a.fireAt - b.fireAt);
  return out.slice(0, limit);
}

/**
 * Expand a task's due instants inside [from, until].
 * Supports the RRULE subset FREQ=DAILY|WEEKLY|MONTHLY|YEARLY with INTERVAL, plus
 * BYDAY for weekly rules — enough for real use without pulling in a full
 * RFC 5545 engine.
 *
 * 两个坑，都会让「每天」的任务永远停在第一次到期日：
 *  1. `parseRrule()` 认不出来的规则以前直接退回**只有 `due.at` 那一次**——日期
 *     停在建任务那天，永远「逾期 · 11月6日」；
 *  2. 展开是从 `due.at` 一步步往后走的，`guard` 是**迭代次数**上限。任务建得够久
 *     之前（每天的任务攒十几年、或规则是每月/每年），走到上限还没进 `from`
 *     窗口，返回空——今天那一次就不见了。
 *
 * 所以：规则解析放宽（见 `parseRrule`），并且按「步长」直接跳到窗口前一次再走，
 * 让 guard 只负责兜底死循环，而不是限制能展开多久以前的任务。
 */
export function expandOccurrences(task: Task, from: number, until: number, cap = 128): number[] {
  if (!task.due) return [];
  const base = task.due.at;
  // 被单独跳过的那一天不生成实例：日历、提醒、导出都走这个函数，一处过滤就够了。
  const skipped = new Set((task.skippedDays ?? []).map((day) => noteDayKey(day) ?? day));
  if (!task.recurrence) return base >= from && base <= until ? [base] : base > until ? [] : [base];

  const rule = parseRrule(task.recurrence);
  if (!rule) return base >= from ? [base] : [];
  const out: number[] = [];
  const cursor = new Date(base);
  fastForward(cursor, rule, base, from);
  let guard = 0;
  while (guard < 4000 && out.length < cap) {
    guard += 1;
    const at = cursor.getTime();
    if (at > until) break;
    if (at >= from && matchesRule(cursor, rule, base) && !skipped.has(dayKey(at))) out.push(at);
    advance(cursor, rule);
  }
  return out;
}

interface Rrule {
  freq: 'DAILY' | 'WEEKLY' | 'MONTHLY' | 'YEARLY';
  interval: number;
  byDay: number[];
}

/**
 * Parse the RRULE subset the clients write.
 *
 * 桌面和手机（`app_flutter/lib/sync/task_document.dart`）都写 `FREQ=...`，但历史
 * 数据和别的客户端里还有 `RRULE:FREQ=DAILY`、`DAILY`、`{"freq":"daily"}` 这类写法。
 *
 * 以前这里只认严格的 `FREQ=<X>`，而且只认 DAILY|WEEKLY|MONTHLY：认不出来就返回
 * null，`expandOccurrences()` 于是只给回 `due.at` 一次，而卡片上的「每天」是按
 * 子串认的——规则显示的和大写解析的脱节，正是「永远停在 11月6日」的来源。
 */
export function parseRrule(raw: string): Rrule | null {
  const text = raw.toUpperCase();
  const parts = new Map<string, string>();
  for (const chunk of text.replace(/^RRULE:/, '').split(';')) {
    const [k, v] = chunk.split('=');
    if (k && v) parts.set(k.trim(), v.trim());
  }
  // `FREQ` 也接受 JSON / 冒号写法：`{"freq":"daily"}`、`FREQ:DAILY`；再退一步按
  // 关键字子串认——和 `recurrenceKey()` 判断「每天 / 每周 / 每月」的口径一致。
  const loose = /FREQ["']?\s*[:=]\s*["']?(DAILY|WEEKLY|MONTHLY|YEARLY)/.exec(text)?.[1]
    ?? /(?:^|[^A-Z])(DAILY|WEEKLY|MONTHLY|YEARLY)(?:[^A-Z]|$)/.exec(text)?.[1];
  const freq = (parts.get('FREQ') ?? loose) as Rrule['freq'] | undefined;
  if (freq !== 'DAILY' && freq !== 'WEEKLY' && freq !== 'MONTHLY' && freq !== 'YEARLY') return null;
  const interval = Math.max(1, Number.parseInt(parts.get('INTERVAL') ?? '1', 10) || 1);
  const days = ['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'];
  // BYDAY 可能在 parts 里（`BYDAY=MO,TU`），也可能被引号/冒号包着。
  const byDayRaw = parts.get('BYDAY') ?? /BYDAY["']?\s*[:=]\s*["']?([A-Z,]+)/.exec(text)?.[1] ?? '';
  const byDay = byDayRaw
    .split(',')
    .map((d) => days.indexOf(d.trim().slice(-2)))
    .filter((d) => d >= 0);
  return { freq, interval, byDay };
}

function matchesRule(date: Date, rule: Rrule, base: number): boolean {
  if (rule.freq !== 'WEEKLY' || rule.byDay.length === 0) return true;
  if (date.getTime() === base) return true;
  return rule.byDay.includes(date.getDay());
}

/**
 * 把游标直接挪到 `from` 之前最近的一次，避免从十几年前的第一次到期日一步步走。
 *
 * 用 `Date` 的本地日期加减（不是毫秒），这样夏令时切换不会把 07:25 变成 06:25。
 */
function fastForward(cursor: Date, rule: Rrule, base: number, from: number): void {
  if (from <= base) return;
  if (rule.freq === 'DAILY') {
    const step = rule.interval;
    const jumps = Math.floor((from - base) / (24 * 3600 * 1000) / step) - 1;
    if (jumps > 0) cursor.setDate(cursor.getDate() + jumps * step);
  } else if (rule.freq === 'WEEKLY' && rule.byDay.length <= 1) {
    const step = 7 * rule.interval;
    const jumps = Math.floor((from - base) / (24 * 3600 * 1000) / step) - 1;
    if (jumps > 0) cursor.setDate(cursor.getDate() + jumps * step);
  } else if (rule.freq === 'MONTHLY' || rule.freq === 'YEARLY') {
    const monthsPerStep = rule.freq === 'MONTHLY' ? rule.interval : 12 * rule.interval;
    const target = new Date(from);
    const months = (target.getFullYear() - new Date(base).getFullYear()) * 12
      + (target.getMonth() - new Date(base).getMonth());
    const jumps = Math.floor(months / monthsPerStep) - 1;
    if (jumps > 0) cursor.setMonth(cursor.getMonth() + jumps * monthsPerStep);
  }
}

function advance(date: Date, rule: Rrule): void {
  if (rule.freq === 'DAILY') date.setDate(date.getDate() + rule.interval);
  else if (rule.freq === 'WEEKLY') date.setDate(date.getDate() + (rule.byDay.length > 1 ? 1 : 7 * rule.interval));
  else if (rule.freq === 'MONTHLY') date.setMonth(date.getMonth() + rule.interval);
  else date.setFullYear(date.getFullYear() + rule.interval);
}

/* ------------------------------------------------------------------ */
/* Sorting helper used across views                                    */
/* ------------------------------------------------------------------ */

export function sortTasks(tasks: Task[], weekStartsMonday: boolean): Task[] {
  const startOfDay = (ms: number) => {
    const d = new Date(ms);
    d.setHours(0, 0, 0, 0);
    return d.getTime();
  };
  const today = startOfDay(Date.now());
  const weekStart = (() => {
    const d = new Date(today);
    const day = d.getDay();
    const delta = weekStartsMonday ? (day === 0 ? -6 : 1 - day) : -day;
    d.setDate(d.getDate() + delta);
    return d.getTime();
  })();
  return [...tasks].sort((a, b) => {
    const bucket = (t: Task) => {
      if (t.status === 'done') return 3;
      if (!t.due) return 2;
      if (t.due.at < Date.now()) return 0;
      return 1;
    };
    const ba = bucket(a);
    const bb = bucket(b);
    if (ba !== bb) return ba - bb;
    if (ba === 0 || ba === 1) {
      const av = a.due?.at ?? 0;
      const bv = b.due?.at ?? 0;
      // Overdue: most recent first. Upcoming: soonest first.
      if (av !== bv) return ba === 0 ? bv - av : av - bv;
    }
    if (ba === 3) {
      const av = a.completedAt ?? 0;
      const bv = b.completedAt ?? 0;
      if (av !== bv) return bv - av;
    }
    if (a.order !== b.order) return a.order < b.order ? -1 : 1;
    void weekStart;
    return a.createdAt - b.createdAt;
  });
}

/**
 * 「今日 / 清单」分组内的统一顺序：按 `due.at` **升序**（时间早的在前）。
 *
 *  - 没有时间的任务排最后；
 *  - 同一时刻按标题升序——用 `<` 比较 UTF-16 码位，和手机端 Dart 的
 *    `String.compareTo` 是同一套顺序；标题一样再按 id（两台设备上是同一个 uuid），
 *    所以同一批任务在桌面和手机上顺序一致；
 *  - 逾期组也按时间升序（以前是「最近漏的在前」）。
 */
export function sortByDueTime(tasks: Task[]): Task[] {
  return [...tasks].sort((a, b) => {
    const av = a.due ? a.due.at : null;
    const bv = b.due ? b.due.at : null;
    if (av === null && bv === null) return compareByTitle(a, b);
    if (av === null) return 1;
    if (bv === null) return -1;
    if (av !== bv) return av - bv;
    return compareByTitle(a, b);
  });
}

function compareByTitle(a: Task, b: Task): number {
  if (a.title !== b.title) return a.title < b.title ? -1 : 1;
  if (a.id !== b.id) return a.id < b.id ? -1 : 1;
  return 0;
}

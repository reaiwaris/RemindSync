/**
 * Local, rule-based natural-language parsing for quick task entry.
 *
 * Runs entirely on the device: no request, no model download, no cost, and it
 * works offline. Anything the rules cannot understand stays in the title, and
 * every extracted field carries a confidence so the confirm card can mark the
 * uncertain ones (dashed underline, never colour) for the user to check.
 *
 * Chinese and English share one pipeline: strip the easy things first (notes,
 * tags), then reminders, then date/time, then subtasks; whatever is left is the
 * title. Extraction order matters — "提前半小时" must be consumed before the
 * clock pattern sees "半".
 */

import type { Due, Locale, ParseResult, ParsedField } from './types';

export interface ParseContext {
  /** Epoch ms that relative phrases are resolved against. */
  now: number;
  locale: Locale;
  /** IANA zone of the device; stored on the Due so a travelling user's dates stay sane. */
  tz: string;
}

const CN_DIGIT: Record<string, number> = {
  零: 0, 〇: 0, 一: 1, 壹: 1, 二: 2, 两: 2, 貳: 2, 三: 3, 四: 4, 五: 5, 六: 6, 七: 7, 八: 8, 九: 9,
};

const CN_NUM = '[零〇一二两三四五六七八九十0-9]+';

const WEEKDAY_CN: Record<string, number> = {
  一: 1, 二: 2, 三: 3, 四: 4, 五: 5, 六: 6, 日: 0, 天: 0, 七: 0,
};

const WEEKDAY_EN: Record<string, number> = {
  sunday: 0, sun: 0, monday: 1, mon: 1, tuesday: 2, tue: 2, tues: 2, wednesday: 3, wed: 3,
  thursday: 4, thu: 4, thur: 4, thurs: 4, friday: 5, fri: 5, saturday: 6, sat: 6,
};

const MONTH_EN: Record<string, number> = {
  jan: 0, january: 0, feb: 1, february: 1, mar: 2, march: 2, apr: 3, april: 3, may: 4, jun: 5, june: 5,
  jul: 6, july: 6, aug: 7, august: 7, sep: 8, sept: 8, september: 8, oct: 9, october: 9, nov: 10, november: 10, dec: 11, december: 11,
};

/** Day-part defaults: a phrase like "明天下午" implies an hour. */
const DAY_PARTS: Array<{ re: RegExp; hour: number; pm: boolean }> = [
  { re: /(凌晨)/, hour: 5, pm: false },
  { re: /(早上|早晨|清晨|上午|morning)/i, hour: 9, pm: false },
  { re: /(中午|正午|noon|midday)/i, hour: 12, pm: false },
  { re: /(下午|午后|afternoon)/i, hour: 14, pm: true },
  { re: /(傍晚)/, hour: 18, pm: true },
  { re: /(晚上|今晚|夜里|夜晚|tonight|evening|night)/i, hour: 20, pm: true },
];

interface Extraction {
  text: string;
  due: { at: number; isAllDay: boolean; explicitDate: boolean } | null;
  reminders: Array<{ offset: number; confidence: number; span?: [number, number] }>;
  tags: ParsedField<string>[];
  subtasks: ParsedField<string>[];
  notes: ParsedField<string> | null;
  /** pm-ness of the day part that won, for bare-hour clocks like "晚上八点". */
  dayPartPm?: boolean;
}

/* ------------------------------------------------------------------ */
/* Entry point                                                         */
/* ------------------------------------------------------------------ */

export function parseInput(raw: string, ctx: ParseContext): ParseResult {
  const working = normalize(raw);
  const extraction: Extraction = {
    text: working,
    due: null,
    reminders: [],
    tags: [],
    subtasks: [],
    notes: null,
  };

  extractNotes(extraction);
  extractTags(extraction);
  extractReminders(extraction);
  extractDue(extraction, ctx);
  extractSubtasks(extraction);

  const title = cleanupTitle(extraction.text);
  const degraded =
    !extraction.due && extraction.reminders.length === 0 && extraction.tags.length === 0 && extraction.subtasks.length === 0;

  // A reminder without a due date cannot fire: drop it rather than lie.
  const reminders: ParsedField<number>[] = extraction.due
    ? extraction.reminders.map((r) => ({ value: r.offset, confidence: r.confidence, span: r.span }))
    : [];

  const due: ParsedField<Due> | null = extraction.due
    ? {
        value: { at: extraction.due.at, isAllDay: extraction.due.isAllDay, tz: ctx.tz },
        confidence: extraction.due.explicitDate ? 0.95 : 0.8,
      }
    : null;

  return {
    raw,
    title: {
      value: title || raw.trim(),
      confidence: title && title !== raw.trim() ? (extraction.due ? 1 : 0.8) : title ? 0.8 : 0.3,
      span: [0, raw.length],
    },
    due,
    reminders,
    tags: extraction.tags,
    subtasks: extraction.subtasks,
    notes: extraction.notes,
    degraded,
  };
}

/* ------------------------------------------------------------------ */
/* Normalisation + small utilities                                     */
/* ------------------------------------------------------------------ */

function normalize(raw: string): string {
  return raw
    .normalize('NFKC')
    .replace(/[：]/g, ':')
    .replace(/[＃]/g, '#')
    .replace(/\s+/g, ' ')
    .trim();
}

function cut(state: Extraction, start: number, end: number): void {
  state.text = `${state.text.slice(0, start)} ${state.text.slice(end)}`;
}

/** Find all matches of a pattern, with their capture groups. */
function matches(text: string, re: RegExp): Array<{ match: RegExpExecArray; groups: string[] }> {
  const out: Array<{ match: RegExpExecArray; groups: string[] }> = [];
  const pattern = new RegExp(re.source, re.flags.includes('g') ? re.flags : `${re.flags}g`);
  let match = pattern.exec(text);
  while (match) {
    out.push({ match, groups: match.slice(1) });
    if (match.index === pattern.lastIndex) pattern.lastIndex += 1;
    match = pattern.exec(text);
  }
  return out;
}

function cnNumber(input: string): number | null {
  const text = input.trim();
  if (!text) return null;
  if (/^\d+$/.test(text)) return Number.parseInt(text, 10);
  if (text === '半') return 0.5;
  let total = 0;
  let section = 0;
  let seen = false;
  for (const ch of text) {
    if (ch === '十') {
      section = (section === 0 ? 1 : section) * 10;
      total += section;
      section = 0;
      seen = true;
    } else if (ch in CN_DIGIT) {
      section = CN_DIGIT[ch];
      seen = true;
    } else {
      return null;
    }
  }
  return seen ? total + section : null;
}

function localDate(y: number, m: number, d: number, hour = 0, minute = 0): number {
  return new Date(y, m, d, hour, minute, 0, 0).getTime();
}

function parts(ms: number): { y: number; m: number; d: number } {
  const date = new Date(ms);
  return { y: date.getFullYear(), m: date.getMonth(), d: date.getDate() };
}

function addDaysLocal(ms: number, days: number): number {
  const date = new Date(ms);
  date.setDate(date.getDate() + days);
  return date.getTime();
}

function startOfDayLocal(ms: number): number {
  const date = new Date(ms);
  date.setHours(0, 0, 0, 0);
  return date.getTime();
}

/* ------------------------------------------------------------------ */
/* Notes, tags                                                         */
/* ------------------------------------------------------------------ */

const NOTES_RE = /[「“"']([^」”"']{1,200})[」”"']/;

function extractNotes(state: Extraction): void {
  const match = NOTES_RE.exec(state.text);
  if (!match) return;
  state.notes = { value: match[1].trim(), confidence: 0.8, span: [match.index, match.index + match[0].length] };
  cut(state, match.index, match.index + match[0].length);
}

const TAGS_RE = /#([\p{L}\p{N}_-]{1,24})/gu;

function extractTags(state: Extraction): void {
  const found = matches(state.text, TAGS_RE);
  for (const { match, groups } of found) {
    const tag = groups[0].trim();
    if (tag) state.tags.push({ value: tag, confidence: 0.95, span: [match.index, match.index + match[0].length] });
  }
  for (const { match } of [...found].reverse()) cut(state, match.index, match.index + match[0].length);
}

/* ------------------------------------------------------------------ */
/* Reminders                                                           */
/* ------------------------------------------------------------------ */

type OffsetUnit = 'minute' | 'hour' | 'day' | 'week';

function offsetSeconds(unit: OffsetUnit, amount: number): number {
  const base = unit === 'minute' ? 60 : unit === 'hour' ? 3600 : unit === 'day' ? 86400 : 604800;
  return Math.round(amount * base);
}

function unitSeconds(unit: string): OffsetUnit | null {
  if (/^(分|分钟|分鐘|min|mins|minute|minutes)$/.test(unit)) return 'minute';
  if (/^(小时|钟头|個?小时|h|hr|hrs|hour|hours)$/.test(unit)) return 'hour';
  if (/^(天|日|day|days)$/.test(unit)) return 'day';
  if (/^(周|星期|个?星期|礼拜|week|weeks|wk|wks)$/.test(unit)) return 'week';
  return null;
}

const CN_REMINDER_RE = new RegExp(
  `(?:提前|事先|预先)\\s*(半|${CN_NUM})?\\s*(分钟|分鐘|分|小时|钟头|天|日|周|星期|礼拜|个星期)`,
  'g',
);
const CN_ONTIME_RE = /(准点|准时|到时候|到点)/g;
const EN_REMINDER_RE =
  /(?:(\d+|half an?|an?|one|two|three|four|five|ten|fifteen|thirty)\s*(minutes?|mins?|min|hours?|hrs?|hr|days?|weeks?|wks?)\s*(?:before|ahead|early|prior))|(?:(before|ahead of)\s*(?:time|due))/gi;
const EN_ONTIME_RE = /\b(at the time|on time|at due time|exactly at)\b/gi;

function extractReminders(state: Extraction): void {
  for (const { match, groups } of matches(state.text, CN_REMINDER_RE)) {
    const amountText = groups[0];
    const unitText = groups[1];
    const unit = unitSeconds(unitText);
    if (!unit) continue;
    let amount: number | null;
    let confidence = 0.9;
    if (!amountText) amount = 1;
    else if (amountText === '半') {
      amount = 0.5;
      confidence = 0.7;
      if (unit === 'day' || unit === 'week') continue;
    } else amount = cnNumber(amountText);
    if (amount === null || amount <= 0) continue;
    state.reminders.push({
      offset: offsetSeconds(unit, amount),
      confidence,
      span: [match.index, match.index + match[0].length],
    });
  }
  for (const { match } of matches(state.text, CN_ONTIME_RE)) {
    state.reminders.push({ offset: 0, confidence: 0.6, span: [match.index, match.index + match[0].length] });
  }
  for (const { match, groups } of matches(state.text, EN_REMINDER_RE)) {
    const rawAmount = groups[0] ?? '';
    const unitText = groups[1] ?? 'minute';
    const unit = unitSeconds(unitText.toLowerCase());
    if (!unit) continue;
    let amount: number | null;
    let confidence = 0.9;
    if (/half an?/i.test(rawAmount)) {
      amount = 0.5;
      confidence = 0.7;
    } else if (/^an?$|^one$/i.test(rawAmount.trim())) amount = 1;
    else amount = Number.parseInt(rawAmount, 10);
    if (amount === null || !Number.isFinite(amount) || amount <= 0) continue;
    state.reminders.push({
      offset: offsetSeconds(unit, amount),
      confidence,
      span: [match.index, match.index + match[0].length],
    });
  }
  for (const { match } of matches(state.text, EN_ONTIME_RE)) {
    state.reminders.push({ offset: 0, confidence: 0.6, span: [match.index, match.index + match[0].length] });
  }

  // Remove the reminder text now that it is recorded (last first, so earlier
  // spans stay valid).
  const spans = state.reminders
    .map((reminder) => reminder.span)
    .filter((span): span is [number, number] => Boolean(span))
    .sort((a, b) => b[0] - a[0]);
  for (const [start, end] of spans) cut(state, start, end);
}

/* ------------------------------------------------------------------ */
/* Date + time                                                         */
/* ------------------------------------------------------------------ */

const CN_DATE_RE = new RegExp(
  [
    '(大后天|后天|明天|明日|今天|今日|昨晚|昨天|今晚)',
    '((?:下|本|这|这个)?(?:个)?(?:周|星期|礼拜)([一二三四五六日天七]))',
    `(${CN_NUM})个?(分钟|小时|钟头|天|日|周|星期)后`,
    '(\\d{1,4})年(\\d{1,2})月(\\d{1,2})[日号]',
    '(\\d{1,2})月(\\d{1,2})[日号]',
    '(月底|月末)',
  ].join('|'),
  'g',
);

const EN_DATE_RE = new RegExp(
  [
    '\\b(day after tomorrow|tomorrow night|tomorrow|tonight|today|yesterday)\\b',
    '\\b(next|this|coming)?\\s*(sunday|monday|tuesday|wednesday|thursday|friday|saturday|sun|mon|tue|tues|wed|thu|thur|thurs|fri|sat)\\b',
    '\\bin\\s+(\\d+|a|an|one|two|three|four|five|six|seven|eight|nine|ten)\\s*(minutes?|mins?|hours?|hrs?|days?|weeks?)\\b',
    '\\b(\\d{4})-(\\d{1,2})-(\\d{1,2})\\b',
    '\\b(jan|january|feb|february|mar|march|apr|april|may|jun|june|jul|july|aug|august|sep|sept|september|oct|october|nov|november|dec|december)\\.?\\s*(\\d{1,2})\\b',
    '\\b(\\d{1,2})\\s+(jan|january|feb|february|mar|march|apr|april|may|jun|june|jul|july|aug|august|sep|sept|september|oct|october|nov|november|dec|december)\\b',
    '\\bnext\\s+(week|month)\\b',
  ].join('|'),
  'gi',
);

const CN_CLOCK_RE = new RegExp(`(${CN_NUM})\\s*[点时時](?:(半|一刻|三刻)|(${CN_NUM})\\s*分?)?`, 'g');
const CLOCK_RE = /(\d{1,2}):(\d{2})/g;
const EN_CLOCK_RE = /\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b/gi;
const EN_AT_RE = /\bat\s+(\d{1,2})(?::(\d{2}))?\b/gi;
const WORD_CLOCK_RE = /\b(noon|midnight)\b/gi;

function extractDue(state: Extraction, ctx: ParseContext): void {
  const now = ctx.now;
  const todayStart = startOfDayLocal(now);

  let dateBase: number | null = null;
  let explicitDate = false;
  let dateSpan: [number, number] | null = null;

  /* --- Chinese date words --- */
  for (const { match, groups } of matches(state.text, CN_DATE_RE)) {
    // Group order follows the alternation above:
    // 1 absolute day, 2 weekday phrase, 3 weekday char, 4 amount, 5 unit,
    // 6 y, 7 mo, 8 d, 9 mo2, 10 d2, 11 month-end.
    const [absolute, weekdayPhrase, weekdayChar, relativeAmount, relativeUnit, y, mo, d, mo2, d2, monthEnd] = groups;
    let base: number | null = null;
    let explicit = true;

    if (absolute) {
      if (absolute === '今天' || absolute === '今日' || absolute === '今晚') base = todayStart;
      else if (absolute === '明天' || absolute === '明日') base = addDaysLocal(todayStart, 1);
      else if (absolute === '后天') base = addDaysLocal(todayStart, 2);
      else if (absolute === '大后天') base = addDaysLocal(todayStart, 3);
      else if (absolute === '昨天' || absolute === '昨晚') base = addDaysLocal(todayStart, -1);
    } else if (weekdayPhrase) {
      const target = WEEKDAY_CN[weekdayChar] ?? 0;
      const modifier = weekdayPhrase.startsWith('下')
        ? 'next'
        : weekdayPhrase.startsWith('本') || weekdayPhrase.startsWith('这')
          ? 'this'
          : 'auto';
      base = weekdayBase(todayStart, target, modifier);
    } else if (relativeAmount) {
      const amount = cnNumber(relativeAmount);
      const unit = unitSeconds(relativeUnit);
      // "3小时后" is relative to now; "3天后" is relative to the start of today.
      if (amount !== null && unit) base = addRelative(unit === 'minute' || unit === 'hour' ? now : todayStart, amount, unit);
      explicit = false;
    } else if (y && mo && d) {
      base = localDate(Number.parseInt(y, 10), Number.parseInt(mo, 10) - 1, Number.parseInt(d, 10));
    } else if (mo2 && d2) {
      const p = parts(now);
      base = localDate(p.y, Number.parseInt(mo2, 10) - 1, Number.parseInt(d2, 10));
    } else if (monthEnd) {
      const p = parts(now);
      base = localDate(p.y, p.m, new Date(p.y, p.m + 1, 0).getDate());
    }

    if (base !== null) {
      dateBase = base;
      explicitDate = explicit;
      dateSpan = [match.index, match.index + match[0].length];
    }
  }

  /* --- English date words --- */
  for (const { match, groups } of matches(state.text, EN_DATE_RE)) {
    // Group order follows the alternation above:
    // 1 day word, 2 modifier, 3 weekday, 4 in-amount, 5 in-unit,
    // 6 y, 7 m, 8 d, 9 month name, 10 day, 11 day, 12 month name, 13 next week|month.
    const word = (groups[0] ?? '').toLowerCase();
    const modifier = (groups[1] ?? '').toLowerCase();
    const weekday = (groups[2] ?? '').toLowerCase();
    const relAmount = groups[3];
    const relUnit = groups[4];
    const y = groups[5];
    const mo = groups[6];
    const d = groups[7];
    const mo2 = groups[8];
    const d2 = groups[9];
    const nextUnit = groups[12];

    let base: number | null = null;
    let explicit = true;
    if (word) {
      if (word === 'today' || word === 'tonight') base = todayStart;
      else if (word === 'tomorrow' || word === 'tomorrow night') base = addDaysLocal(todayStart, 1);
      else if (word === 'day after tomorrow') base = addDaysLocal(todayStart, 2);
      else if (word === 'yesterday') base = addDaysLocal(todayStart, -1);
    } else if (weekday) {
      const target = WEEKDAY_EN[weekday] ?? 0;
      base = weekdayBase(todayStart, target, modifier === 'next' ? 'next' : modifier === 'this' ? 'this' : 'auto');
    } else if (relAmount && relUnit) {
      const amount = /^\d+$/.test(relAmount) ? Number.parseInt(relAmount, 10) : cnNumber(relAmount) ?? 1;
      const unit = unitSeconds(relUnit);
      if (unit) base = addRelative(unit === 'minute' || unit === 'hour' ? now : todayStart, amount, unit);
      explicit = false;
    } else if (y && mo && d) {
      base = localDate(Number.parseInt(y, 10), Number.parseInt(mo, 10) - 1, Number.parseInt(d, 10));
    } else if (mo && d2) {
      const month = MONTH_EN[mo.toLowerCase()];
      if (month !== undefined) base = localDate(parts(now).y, month, Number.parseInt(d2, 10));
    } else if (d && mo2) {
      const month = MONTH_EN[mo2.toLowerCase()];
      if (month !== undefined) base = localDate(parts(now).y, month, Number.parseInt(d, 10));
    } else if (nextUnit) {
      base = addDaysLocal(todayStart, nextUnit.toLowerCase() === 'week' ? 7 : 30);
      explicit = false;
    }

    if (base !== null) {
      dateBase = base;
      explicitDate = explicit;
      dateSpan = [match.index, match.index + match[0].length];
    }
  }

  /* --- Day part (早上 / 下午 / 晚上 / morning / afternoon / …) --- */
  let dayPartHour: number | null = null;
  let dayPartSpan: [number, number] | null = null;
  state.dayPartPm = false;
  for (const part of DAY_PARTS) {
    const match = part.re.exec(state.text);
    if (!match) continue;
    const span: [number, number] = [match.index, match.index + match[0].length];
    if (!dayPartSpan || span[1] > dayPartSpan[1]) {
      dayPartHour = part.hour;
      dayPartSpan = span;
      state.dayPartPm = part.pm;
    }
  }
  const dayPartPm = state.dayPartPm === true;

  /* --- Clock --- */
  let hour: number | null = null;
  let minute = 0;
  let clockSpan: [number, number] | null = null;
  const consider = (h: number, m: number, span: [number, number], pm = false): void => {
    if (clockSpan && span[1] <= clockSpan[1]) return;
    hour = pm && h < 12 ? h + 12 : h;
    minute = m;
    clockSpan = span;
  };

  for (const { match, groups } of matches(state.text, CLOCK_RE)) {
    consider(Number.parseInt(groups[0], 10), Number.parseInt(groups[1], 10), [match.index, match.index + match[0].length]);
  }
  for (const { match, groups } of matches(state.text, CN_CLOCK_RE)) {
    const h = cnNumber(groups[0]);
    if (h === null) continue;
    let m = 0;
    if (groups[1] === '半') m = 30;
    else if (groups[1] === '一刻') m = 15;
    else if (groups[1] === '三刻') m = 45;
    else if (groups[2]) m = cnNumber(groups[2]) ?? 0;
    consider(h, m, [match.index, match.index + match[0].length], dayPartPm);
  }
  for (const { match, groups } of matches(state.text, EN_CLOCK_RE)) {
    consider(
      Number.parseInt(groups[0], 10),
      groups[1] ? Number.parseInt(groups[1], 10) : 0,
      [match.index, match.index + match[0].length],
      (groups[2] ?? '').toLowerCase() === 'pm',
    );
  }
  for (const { match, groups } of matches(state.text, EN_AT_RE)) {
    consider(
      Number.parseInt(groups[0], 10),
      groups[1] ? Number.parseInt(groups[1], 10) : 0,
      [match.index, match.index + match[0].length],
      dayPartPm,
    );
  }
  for (const { match, groups } of matches(state.text, WORD_CLOCK_RE)) {
    consider(groups[0].toLowerCase() === 'noon' ? 12 : 0, 0, [match.index, match.index + match[0].length]);
  }

  // `hour`/`minute` are written inside the `consider` closure above, so TypeScript
  // cannot narrow them here — re-read them through explicitly typed locals.
  const clockHour: number | null = hour;
  const clockMinute: number = minute;
  const hasClock = clockHour !== null;
  const hasDayPart = dayPartHour !== null;
  if (!dateBase && !hasClock && !hasDayPart) return;

  let at: Date;
  let isAllDay: boolean;
  if (clockHour !== null) {
    at = new Date(dateBase ?? todayStart);
    at.setHours(clockHour, clockMinute, 0, 0);
    isAllDay = false;
  } else if (dayPartHour !== null) {
    at = new Date(dateBase ?? todayStart);
    at.setHours(dayPartHour, 0, 0, 0);
    isAllDay = false;
  } else {
    at = new Date(dateBase ?? todayStart);
    isAllDay = true;
  }

  let resolved = at.getTime();
  let explicit = explicitDate;
  if (resolved < now && !explicitDate) {
    // "3pm" said in the evening means tomorrow, not the past.
    resolved = addDaysLocal(resolved, 1);
  } else if (resolved < now && explicitDate) {
    explicit = false; // keep the date, but flag it: the user may have meant last week
  }

  // Remove every consumed fragment so none of it leaks into the title.
  const spans = [dateSpan, dayPartSpan, clockSpan].filter((span): span is [number, number] => Boolean(span));
  for (const [start, end] of spans.sort((a, b) => b[0] - a[0])) cut(state, start, end);
  // Tidy particles stranded by the removals ("在明天" -> "在").
  state.text = state.text.replace(/(?:^|\s)(?:的|在|于|at|on|by)\s+/gi, ' ');

  state.due = { at: resolved, isAllDay, explicitDate: explicit };
}

/** Monday-first index of a JS weekday (0 = Sunday). */
function mondayIndex(jsWeekday: number): number {
  return (jsWeekday + 6) % 7;
}

/**
 * Resolve a weekday reference.
 *  - `this` : the weekday inside the current Monday-first week
 *  - `next` : the weekday inside the following week ("下周三" on a Thursday is
 *             the Wednesday of next week, not today + 13 days)
 *  - `auto` : the next time that weekday comes round, today included
 */
function weekdayBase(todayStart: number, target: number, modifier: 'auto' | 'next' | 'this'): number {
  const monday = addDaysLocal(todayStart, -mondayIndex(new Date(todayStart).getDay()));
  if (modifier === 'this') return addDaysLocal(monday, mondayIndex(target));
  if (modifier === 'next') return addDaysLocal(monday, 7 + mondayIndex(target));
  const delta = (target - new Date(todayStart).getDay() + 7) % 7;
  return addDaysLocal(todayStart, delta);
}

function addRelative(base: number, amount: number, unit: OffsetUnit): number {
  if (unit === 'minute') return base + amount * 60_000;
  if (unit === 'hour') return base + amount * 3600_000;
  if (unit === 'day') return addDaysLocal(base, amount);
  return addDaysLocal(base, amount * 7);
}

/* ------------------------------------------------------------------ */
/* Subtasks                                                            */
/* ------------------------------------------------------------------ */

const CN_SUBTASK_RE =
  /(?:顺便|记得|别忘(?:了)?|还要|另外|同时|以及|还有|并且)(?:提醒我|帮我)?(带|买|拿|取|订|准备|交|发|打印|写|做)([^，,。;；!！?？]{1,40})/g;
const EN_SUBTASK_RE =
  /\b(?:also|and|don'?t forget to|remember to|plus)\s+(bring|buy|get|pick up|call|send|prepare|print|write|submit)\s+([^,.!?;]{1,60})/gi;
const SPLIT_RE = /[、,，]|\s+and\s+|\s*\+\s*|以及|还有|和|跟/;

function extractSubtasks(state: Extraction): void {
  const consume = (match: RegExpExecArray, verb: string, rest: string): void => {
    const items = rest
      .split(SPLIT_RE)
      .map((piece) => piece.trim())
      .filter(Boolean);
    for (const item of items.slice(0, 5)) {
      const value = `${verb}${/^[a-z]/i.test(verb) ? ' ' : ''}${item}`.trim();
      state.subtasks.push({ value, confidence: 0.6, span: [match.index, match.index + match[0].length] });
    }
    cut(state, match.index, match.index + match[0].length);
  };

  for (const { match, groups } of [...matches(state.text, CN_SUBTASK_RE)].reverse()) {
    if (groups[0] && groups[1]) consume(match, groups[0], groups[1]);
  }
  for (const { match, groups } of [...matches(state.text, EN_SUBTASK_RE)].reverse()) {
    if (groups[0] && groups[1]) consume(match, groups[0], groups[1]);
  }
}

/* ------------------------------------------------------------------ */
/* Title cleanup                                                       */
/* ------------------------------------------------------------------ */

const FILLER_PREFIX = /^(?:请|帮我|帮忙|麻烦|记得|别忘了|别忘|提醒我|提醒|我要|我需要|我想|需要|要)\s*/;
const FILLER_PREFIX_EN =
  /^(?:please\s+|remind me to\s+|remind me\s+|i need to\s+|i want to\s+|i have to\s+|don'?t forget to\s+|note to self:?\s*)+/i;
const FILLER_SUFFIX = /\s*(?:提醒我|提醒|谢谢|thanks|please)\s*$/;

function cleanupTitle(text: string): string {
  let out = text
    .replace(/[，,]{2,}/g, '，')
    .replace(/\s+/g, ' ')
    .replace(/^[\s，,、。;；:：-]+/, '')
    .replace(/[\s，,、。;；:：-]+$/, '')
    .trim();
  for (let i = 0; i < 3; i += 1) {
    const before = out;
    out = out
      .replace(FILLER_PREFIX_EN, '')
      .replace(FILLER_PREFIX, '')
      .replace(FILLER_SUFFIX, '')
      .trim();
    out = out.replace(/^[\s，,、。;；:：-]+/, '').replace(/[\s，,、。;；:：-]+$/, '').trim();
    if (out === before) break;
  }
  // Only a *trailing* conjunction is filler: a leading 和/跟 means "with" and is
  // part of the task ("和张总review方案").
  out = out.replace(/\s*[和跟与]$/, '').trim();
  return out;
}

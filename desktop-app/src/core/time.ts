/**
 * Locale-aware date, time and number formatting.
 *
 * All of it goes through `Intl`, so switching language at runtime changes the
 * formats too (date order, 12h vs 24h, weekday names) with no per-language
 * string tables to maintain.
 */

import type { Locale } from './types';

export const localeTag = (locale: Locale): string => (locale === 'zh-Hans' ? 'zh-Hans-CN' : 'en-US');

export function formatDate(ms: number, locale: Locale, style: 'full' | 'long' | 'medium' | 'short' = 'medium'): string {
  return new Intl.DateTimeFormat(localeTag(locale), {
    year: 'numeric',
    month: style === 'full' ? 'long' : 'short',
    day: 'numeric',
    weekday: style === 'full' || style === 'long' ? 'short' : undefined,
  }).format(new Date(ms));
}

export function formatMonthDay(ms: number, locale: Locale): string {
  return new Intl.DateTimeFormat(localeTag(locale), { month: 'short', day: 'numeric' }).format(new Date(ms));
}

export function formatTime(ms: number, locale: Locale): string {
  return new Intl.DateTimeFormat(localeTag(locale), { hour: '2-digit', minute: '2-digit' }).format(new Date(ms));
}

export function formatMonth(ms: number, locale: Locale): string {
  return new Intl.DateTimeFormat(localeTag(locale), { year: 'numeric', month: 'long' }).format(new Date(ms));
}

export function formatWeekday(ms: number, locale: Locale, width: 'short' | 'narrow' = 'short'): string {
  return new Intl.DateTimeFormat(localeTag(locale), { weekday: width }).format(new Date(ms));
}

export function formatRelative(ms: number, locale: Locale, now = Date.now()): string {
  const diff = ms - now;
  const abs = Math.abs(diff);
  const rtf = new Intl.RelativeTimeFormat(localeTag(locale), { numeric: 'auto' });
  const minute = 60_000;
  const hour = 60 * minute;
  const day = 24 * hour;
  if (abs < minute) return rtf.format(Math.round(diff / 1000), 'second');
  if (abs < hour) return rtf.format(Math.round(diff / minute), 'minute');
  if (abs < day) return rtf.format(Math.round(diff / hour), 'hour');
  if (abs < 30 * day) return rtf.format(Math.round(diff / day), 'day');
  if (abs < 365 * day) return rtf.format(Math.round(diff / (30 * day)), 'month');
  return rtf.format(Math.round(diff / (365 * day)), 'year');
}

export function formatNumber(value: number, locale: Locale, digits = 0): string {
  return new Intl.NumberFormat(localeTag(locale), { maximumFractionDigits: digits, minimumFractionDigits: digits }).format(value);
}

export function formatDurationShort(seconds: number, locale: Locale): string {
  const abs = Math.abs(seconds);
  if (abs < 3600) return `${Math.round(abs / 60)}${locale === 'zh-Hans' ? ' 分' : 'm'}`;
  if (abs < 86400) {
    const hours = abs / 3600;
    return `${Number.isInteger(hours) ? hours : hours.toFixed(1)}${locale === 'zh-Hans' ? ' 小时' : 'h'}`;
  }
  const days = abs / 86400;
  return `${Number.isInteger(days) ? days : days.toFixed(1)}${locale === 'zh-Hans' ? ' 天' : 'd'}`;
}

/* ------------------------------------------------------------------ */
/* Calendar arithmetic (local time, DST-safe via the Date object)      */
/* ------------------------------------------------------------------ */

export function startOfDay(ms: number): number {
  const d = new Date(ms);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

export function endOfDay(ms: number): number {
  const d = new Date(ms);
  d.setHours(23, 59, 59, 999);
  return d.getTime();
}

export function addDays(ms: number, days: number): number {
  const d = new Date(ms);
  d.setDate(d.getDate() + days);
  return d.getTime();
}

export function addMonths(ms: number, months: number): number {
  const d = new Date(ms);
  d.setMonth(d.getMonth() + months);
  return d.getTime();
}

export function startOfWeek(ms: number, mondayFirst: boolean): number {
  const d = new Date(startOfDay(ms));
  const day = d.getDay();
  const delta = mondayFirst ? (day === 0 ? -6 : 1 - day) : -day;
  return addDays(d.getTime(), delta);
}

export function startOfMonth(ms: number): number {
  const d = new Date(ms);
  d.setDate(1);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

export function endOfMonth(ms: number): number {
  const d = new Date(ms);
  d.setMonth(d.getMonth() + 1, 0);
  d.setHours(23, 59, 59, 999);
  return d.getTime();
}

export function isSameDay(a: number, b: number): boolean {
  return startOfDay(a) === startOfDay(b);
}

/** "YYYY-MM-DD" in local time — used as a stable bucket key. */
export function dayKey(ms: number): string {
  const d = new Date(ms);
  const m = `${d.getMonth() + 1}`.padStart(2, '0');
  const day = `${d.getDate()}`.padStart(2, '0');
  return `${d.getFullYear()}-${m}-${day}`;
}

/**
 * 「某一天」记录里的日期部分。
 *
 * 同一个字段有两种写法，必须都认：
 *  - 桌面写的是纯日期 `2026-11-09`（同步字段 `completedDay:2026-11-09`）；
 *  - 手机写的是带时刻的时间戳 `2026-11-09T07:25`（`app_flutter/lib/model/task.dart`
 *    的 `stampKey`，同步字段 `completedDay:2026-11-09T07:25`）。
 *
 * 以前这里按整串 `===` 比较，手机报上来的完成在桌面上永远对不上那一天。
 */
export function noteDayKey(note: string): string | null {
  const match = /^(\d{4}-\d{2}-\d{2})/.exec(note.trim());
  return match ? match[1] : null;
}

/** `days`（completedDays / skippedDays）里有没有落在 `at` 那一天的记录。 */
export function hasDayNote(days: readonly string[] | undefined, at: number): boolean {
  if (!days || days.length === 0) return false;
  const key = dayKey(at);
  for (const note of days) if (noteDayKey(note) === key) return true;
  return false;
}

/** 6x7 grid of day timestamps covering the month that contains `ms`. */
export function monthMatrix(ms: number, mondayFirst: boolean): number[][] {
  const first = startOfWeek(startOfMonth(ms), mondayFirst);
  const weeks: number[][] = [];
  for (let w = 0; w < 6; w += 1) {
    const row: number[] = [];
    for (let d = 0; d < 7; d += 1) row.push(addDays(first, w * 7 + d));
    weeks.push(row);
  }
  return weeks;
}

export function currentTimezone(): string {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  } catch {
    return 'UTC';
  }
}

/** Value for <input type="datetime-local"> in local time. */
export function toDateTimeLocalValue(ms: number): string {
  const d = new Date(ms);
  const pad = (n: number) => `${n}`.padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export function fromDateTimeLocalValue(value: string): number | null {
  if (!value) return null;
  const ms = new Date(value).getTime();
  return Number.isFinite(ms) ? ms : null;
}

export function toDateValue(ms: number): string {
  const d = new Date(ms);
  const pad = (n: number) => `${n}`.padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}

export function fromDateValue(value: string): number | null {
  if (!value) return null;
  const [y, m, d] = value.split('-').map((n) => Number.parseInt(n, 10));
  if (!y || !m || !d) return null;
  return new Date(y, m - 1, d, 0, 0, 0, 0).getTime();
}

/**
 * Calendar export (.ics).
 *
 * Why this exists: a web app cannot be trusted to ring while it is closed. An
 * .ics file with VALARM entries is delivered by the phone's own calendar, which
 * *is* reliable. So the app keeps its own notification window, and offers this
 * as the belt-and-braces path for the alarms that really must not be missed.
 */

import { expandOccurrences } from './crdt';
import type { Task } from './types';

export interface IcsOptions {
  /** Days of occurrences to emit from now. */
  horizonDays?: number;
  /** Default alarm offset in minutes before the due time (used when a task has no reminder). */
  defaultAlarmMinutes?: number;
  calendarName?: string;
  now?: number;
}

const CRLF = '\r\n';

function fold(line: string): string {
  // RFC 5545: no line longer than 75 octets; continuations start with a space.
  const bytes = new TextEncoder().encode(line);
  if (bytes.length <= 75) return line;
  const out: string[] = [];
  let current = '';
  let length = 0;
  for (const char of line) {
    const charLen = new TextEncoder().encode(char).length;
    if (length + charLen > 73) {
      out.push(current);
      current = '';
      length = 0;
    }
    current += char;
    length += charLen;
  }
  out.push(current);
  return out.join(`${CRLF} `);
}

function escapeText(value: string): string {
  return value
    .replace(/\\/g, '\\\\')
    .replace(/;/g, '\\;')
    .replace(/,/g, '\\,')
    .replace(/\r?\n/g, '\\n');
}

function stamp(ms: number): string {
  return new Date(ms).toISOString().replace(/[-:]/g, '').replace(/\.\d{3}/, '');
}

function dateOnly(ms: number): string {
  const d = new Date(ms);
  const pad = (n: number) => `${n}`.padStart(2, '0');
  return `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}`;
}

export function buildIcs(tasks: Task[], opts: IcsOptions = {}): string {
  const now = opts.now ?? Date.now();
  const horizon = now + (opts.horizonDays ?? 365) * 24 * 3600 * 1000;
  const defaultAlarm = opts.defaultAlarmMinutes ?? 10;
  const lines: string[] = [
    'BEGIN:VCALENDAR',
    'VERSION:2.0',
    'PRODID:-//RemindSync//RemindSync 1.0//EN',
    'CALSCALE:GREGORIAN',
    'METHOD:PUBLISH',
    `X-WR-CALNAME:${escapeText(opts.calendarName ?? 'RemindSync')}`,
  ];

  for (const task of tasks) {
    if (task.deleted || task.status !== 'todo' || !task.due) continue;
    const occurrences = task.recurrence ? expandOccurrences(task, now - 24 * 3600 * 1000, horizon) : [task.due.at];
    for (const at of occurrences) {
      if (at < now - 24 * 3600 * 1000) continue;
      const uid = `${task.id}-${at}@remindsync`;
      lines.push('BEGIN:VEVENT');
      lines.push(`UID:${uid}`);
      lines.push(`DTSTAMP:${stamp(now)}`);
      if (task.due.isAllDay) {
        lines.push(`DTSTART;VALUE=DATE:${dateOnly(at)}`);
        lines.push(`DTEND;VALUE=DATE:${dateOnly(at + 24 * 3600 * 1000)}`);
      } else {
        lines.push(`DTSTART:${stamp(at)}`);
        lines.push(`DTEND:${stamp(at + 30 * 60 * 1000)}`);
      }
      lines.push(`SUMMARY:${escapeText(task.title || 'RemindSync')}`);
      const description: string[] = [];
      if (task.notes) description.push(task.notes);
      if (task.subtasks.length > 0) {
        description.push(task.subtasks.map((s) => `${s.done ? '[x]' : '[ ]'} ${s.title}`).join('\n'));
      }
      if (description.length > 0) lines.push(`DESCRIPTION:${escapeText(description.join('\n\n'))}`);
      if (task.tags.length > 0) lines.push(`CATEGORIES:${task.tags.map(escapeText).join(',')}`);
      const priority = task.priority === 'high' ? 1 : task.priority === 'medium' ? 5 : task.priority === 'low' ? 9 : 0;
      if (priority > 0) lines.push(`PRIORITY:${priority}`);
      const reminders = task.reminders.length > 0 ? task.reminders : [{ offsetSecs: defaultAlarm * 60, absolute: null }];
      for (const reminder of reminders) {
        const minutes =
          reminder.absolute !== null ? Math.max(0, Math.round((at - reminder.absolute) / 60000)) : Math.max(0, Math.round((reminder.offsetSecs ?? 0) / 60));
        lines.push('BEGIN:VALARM');
        lines.push('ACTION:DISPLAY');
        lines.push(`DESCRIPTION:${escapeText(task.title || 'RemindSync')}`);
        lines.push(`TRIGGER:-PT${minutes}M`);
        lines.push('END:VALARM');
      }
      lines.push('END:VEVENT');
    }
  }

  lines.push('END:VCALENDAR');
  return `${lines.map(fold).join(CRLF)}${CRLF}`;
}

// @vitest-environment node
/**
 * Backup file + calendar export.
 */

import { describe, expect, it } from 'vitest';
import { MemoryStore, mergeOps } from '../src/core/db';
import { createBackup, restoreBackup, BackupError } from '../src/core/backup';
import { buildIcs } from '../src/core/ics';
import { buildOp, createTaskEntries, firstKey, materializeTask, taskDocId } from '../src/core/crdt';
import { HlcClock } from '../src/core/hlc';
import { KDF_TEST } from '../src/core/crypto';
import type { Task } from '../src/core/types';

async function storeWith(titles: string[]): Promise<MemoryStore> {
  const store = new MemoryStore();
  let now = 1_700_000_000_000;
  const clock = new HlcClock({ deviceId: 'aaaaaaaaaaaaaaaa', physicalNow: () => (now += 1000) });
  for (const title of titles) {
    const id = `task-${title}`;
    const op = buildOp(
      { deviceId: 'aaaaaaaaaaaaaaaa', clock },
      taskDocId(id),
      'create',
      createTaskEntries({ id, listId: 'l1', title, order: firstKey(), createdAt: Date.now() }),
    );
    await mergeOps(store, [op]);
  }
  return store;
}

describe('encrypted backup', () => {
  it('round-trips through export and import', async () => {
    const source = await storeWith(['交方案', 'buy milk']);
    const { text, stats } = await createBackup(source, 'backup-passphrase', 'aaaaaaaaaaaaaaaa', {}, KDF_TEST);
    expect(stats.tasks).toBe(2);

    // The file must not leak titles.
    expect(text).not.toContain('交方案');
    expect(text).not.toContain('buy milk');
    expect(JSON.parse(text).magic).toBe('remindsync-backup');

    const target = new MemoryStore();
    const result = await restoreBackup(target, text, 'backup-passphrase');
    expect(result.tasks).toBe(2);
    const docs = await target.allDocs();
    expect(docs.map((doc) => materializeTask(doc).title).sort()).toEqual(['buy milk', '交方案']);
  });

  it('rejects a wrong passphrase and a corrupted file', async () => {
    const source = await storeWith(['secret task']);
    const { text } = await createBackup(source, 'right-passphrase', 'aaaaaaaaaaaaaaaa', {}, KDF_TEST);
    await expect(restoreBackup(new MemoryStore(), text, 'wrong-passphrase')).rejects.toBeInstanceOf(BackupError);
    await expect(restoreBackup(new MemoryStore(), '{"magic":"nope"}', 'x')).rejects.toBeInstanceOf(BackupError);
    await expect(restoreBackup(new MemoryStore(), 'not json at all', 'x')).rejects.toBeInstanceOf(BackupError);
  });

  it('merges instead of overwriting: a newer local edit survives an old backup', async () => {
    const source = await storeWith(['report']);
    const { text } = await createBackup(source, 'backup-passphrase', 'aaaaaaaaaaaaaaaa', {}, KDF_TEST);

    // The live store has a newer edit for the same document.
    let now = 1_800_000_000_000;
    const clock = new HlcClock({ deviceId: 'bbbbbbbbbbbbbbbb', physicalNow: () => (now += 1000) });
    const live = new MemoryStore();
    const older = buildOp(
      { deviceId: 'aaaaaaaaaaaaaaaa', clock: new HlcClock({ deviceId: 'aaaaaaaaaaaaaaaa', physicalNow: () => 1_700_000_000_000 }) },
      taskDocId('task-report'),
      'create',
      createTaskEntries({ id: 'task-report', listId: 'l1', title: 'report', order: firstKey(), createdAt: 1 }),
    );
    await mergeOps(live, [older]);
    const newer = buildOp({ deviceId: 'bbbbbbbbbbbbbbbb', clock }, taskDocId('task-report'), 'update', [
      { key: 'title', value: 'report (edited after the backup)' },
    ]);
    await mergeOps(live, [newer]);

    await restoreBackup(live, text, 'backup-passphrase');
    const doc = await live.getDoc(taskDocId('task-report'));
    expect(materializeTask(doc as NonNullable<typeof doc>).title).toBe('report (edited after the backup)');
  });

  it('carries the appearance settings across', async () => {
    const source = await storeWith(['x']);
    const { text } = await createBackup(source, 'backup-passphrase', 'aaaaaaaaaaaaaaaa', { theme: 'dark', locale: 'en' }, KDF_TEST);
    const target = new MemoryStore();
    await restoreBackup(target, text, 'backup-passphrase');
    expect(await target.getMeta('theme')).toBe('dark');
    expect(await target.getMeta('locale')).toBe('en');
  });
});

describe('calendar export', () => {
  const base: Task = {
    id: 'task-1',
    listId: 'l1',
    title: '交季度报告; 附,件',
    notes: 'line one\nline two',
    due: { at: new Date(2026, 2, 6, 15, 0).getTime(), isAllDay: false, tz: 'Asia/Shanghai' },
    recurrence: null,
    priority: 'high',
    tags: ['工作'],
    subtasks: [{ id: 's1', title: '打印', done: false, order: firstKey() }],
    reminders: [
      { id: 'r1', offsetSecs: 1800, absolute: null },
      { id: 'r2', offsetSecs: 0, absolute: null },
    ],
    status: 'todo',
    createdAt: 0,
    completedAt: null,
    source: 'manual',
    order: firstKey(),
    deleted: false,
    deletedAt: null,
    updatedAt: 0,
  };

  it('emits VALARM entries so the OS calendar can ring', () => {
    const ics = buildIcs([base], { now: new Date(2026, 2, 1).getTime() });
    expect(ics.startsWith('BEGIN:VCALENDAR\r\n')).toBe(true);
    expect(ics.trimEnd().endsWith('END:VCALENDAR')).toBe(true);
    expect((ics.match(/BEGIN:VEVENT/g) ?? []).length).toBe(1);
    expect((ics.match(/BEGIN:VALARM/g) ?? []).length).toBe(2);
    expect(ics).toContain('TRIGGER:-PT30M');
    expect(ics).toContain('TRIGGER:-PT0M');
    expect(ics).toContain('PRIORITY:1');
    expect(ics).toContain('CATEGORIES:工作');
  });

  it('escapes reserved characters and folds long lines', () => {
    const ics = buildIcs([{ ...base, notes: `line one\nline two ${'x'.repeat(400)}` }], { now: 0 });
    expect(ics).toContain('交季度报告\\; 附\\,件');
    expect(ics).toContain('line one\\nline two');
    for (const line of ics.split('\r\n')) expect(new TextEncoder().encode(line).length).toBeLessThanOrEqual(75);
  });

  it('writes all-day events as DATE values and skips completed work', () => {
    const allDay: Task = { ...base, due: { at: new Date(2026, 3, 1).getTime(), isAllDay: true, tz: null } };
    const ics = buildIcs([allDay, { ...base, id: 'done', status: 'done' }], { now: new Date(2026, 2, 1).getTime() });
    expect(ics).toContain('DTSTART;VALUE=DATE:20260401');
    expect((ics.match(/BEGIN:VEVENT/g) ?? []).length).toBe(1);
  });

  it('falls back to a default alarm when a task has no reminder', () => {
    const ics = buildIcs([{ ...base, reminders: [] }], { now: 0, defaultAlarmMinutes: 15 });
    expect(ics).toContain('TRIGGER:-PT15M');
  });
});

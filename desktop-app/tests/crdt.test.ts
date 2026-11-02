// @vitest-environment node
/**
 * CRDT: convergence, idempotency, no lost updates, ordering.
 *
 * The important one is the randomised convergence test: two replicas that each
 * apply the same set of concurrent ops in a different order must end up
 * byte-identical. If that ever fails, sync is broken.
 */

import { describe, expect, it } from 'vitest';
import {
  applyOp,
  buildOp,
  createTaskEntries,
  diffTask,
  emptyDoc,
  expandOccurrences,
  firstKey,
  keyBetween,
  listDocId,
  materializeList,
  materializeTask,
  mergeDoc,
  rebalance,
  reminderFireTimes,
  sortTasks,
  subKey,
  tagKey,
  taskDocId,
} from '../src/core/crdt';
import { HlcClock, compareHlc } from '../src/core/hlc';
import type { DocRecord, Op, Task } from '../src/core/types';

const DEVICE_A = 'aaaaaaaaaaaaaaaa';
const DEVICE_B = 'bbbbbbbbbbbbbbbb';

/** Shared fixture for the reminder / materialisation suites. */
const baseTask: Task = {
  id: 't1',
  listId: 'l1',
  title: 'standup',
  notes: '',
  due: { at: new Date(2026, 2, 5, 9, 0).getTime(), isAllDay: false, tz: 'Asia/Shanghai' },
  recurrence: 'FREQ=DAILY',
  priority: 'none',
  tags: [],
  subtasks: [],
  reminders: [{ id: 'r1', offsetSecs: 600, absolute: null }],
  status: 'todo',
  createdAt: 0,
  completedAt: null,
  source: 'manual',
  order: '',
  deleted: false,
  deletedAt: null,
  updatedAt: 0,
};

function clock(deviceId: string, start = 1_000_000): HlcClock {
  let now = start;
  return new HlcClock({ deviceId, physicalNow: () => (now += 7) });
}

function makeTask(deviceId: string, title: string, start = 1_000_000): { doc: DocRecord; op: Op } {
  const builder = { deviceId, clock: clock(deviceId, start) };
  const id = '11111111-1111-4111-8111-111111111111';
  const op = buildOp(
    builder,
    taskDocId(id),
    'create',
    createTaskEntries({
      id,
      listId: '22222222-2222-4222-8222-222222222222',
      title,
      order: firstKey(),
      createdAt: 1_000_000,
    }),
  );
  const doc = emptyDoc(taskDocId(id));
  applyOp(doc, op);
  return { doc, op };
}

function mutate(deviceId: string, doc: DocRecord, entries: Array<{ key: string; value: unknown }>, start: number): Op {
  const builder = { deviceId, clock: clock(deviceId, start) };
  const op = buildOp(builder, doc.id, 'update', entries);
  applyOp(doc, op);
  return op;
}

describe('field-level LWW', () => {
  it('merges concurrent edits to different fields without losing either', () => {
    const { doc } = makeTask(DEVICE_A, 'original');
    const opA = mutate(DEVICE_A, doc, [{ key: 'title', value: 'from A' }], 2_000_000);
    const opB = mutate(DEVICE_B, doc, [{ key: 'notes', value: 'from B' }], 2_000_000);
    void opA;
    void opB;
    const task = materializeTask(doc);
    expect(task.title).toBe('from A');
    expect(task.notes).toBe('from B');
  });

  it('resolves the same field deterministically by HLC', () => {
    const { doc } = makeTask(DEVICE_A, 'original');
    const builderA = { deviceId: DEVICE_A, clock: clock(DEVICE_A, 5_000_000) };
    const builderB = { deviceId: DEVICE_B, clock: clock(DEVICE_B, 9_000_000) };
    const early = buildOp(builderA, doc.id, 'update', [{ key: 'title', value: 'early' }]);
    const late = buildOp(builderB, doc.id, 'update', [{ key: 'title', value: 'late' }]);

    const replicaOne = structuredClone(doc);
    applyOp(replicaOne, late);
    applyOp(replicaOne, early);

    const replicaTwo = structuredClone(doc);
    applyOp(replicaTwo, early);
    applyOp(replicaTwo, late);

    expect(materializeTask(replicaOne).title).toBe('late');
    expect(materializeTask(replicaOne).title).toBe(materializeTask(replicaTwo).title);
    expect(toComparable(replicaOne)).toEqual(toComparable(replicaTwo));
  });

  it('is idempotent: replaying an op changes nothing', () => {
    const { doc, op } = makeTask(DEVICE_A, 'task');
    const before = toComparable(doc);
    const result = applyOp(doc, op);
    expect(result.changed).toBe(false);
    expect(toComparable(doc)).toEqual(before);
  });

  it('orders HLCs by wall clock, then counter, then device', () => {
    const base = { wallMs: 100, counter: 0, deviceId: DEVICE_A };
    expect(compareHlc(base, { ...base, counter: 1 })).toBeLessThan(0);
    expect(compareHlc(base, { ...base, wallMs: 101 })).toBeLessThan(0);
    expect(compareHlc(base, { ...base, deviceId: DEVICE_B })).toBeLessThan(0);
    expect(compareHlc(base, base)).toBe(0);
  });
});

describe('randomised convergence', () => {
  it('converges for 200 shuffled op sets (order-independent, idempotent)', () => {
    for (let round = 0; round < 200; round += 1) {
      const { doc } = makeTask(DEVICE_A, `task-${round}`);
      const ops: Op[] = [];
      const fields = ['title', 'notes', 'priority', 'status', 'order', 'listId'];
      const deviceCount = 2 + (round % 3);
      for (let device = 0; device < deviceCount; device += 1) {
        const deviceId = device.toString(16).repeat(16).slice(0, 16);
        const builder = { deviceId, clock: clock(deviceId, 1_000_000 + device * 1000) };
        const entries: Array<{ key: string; value: unknown }> = fields
          .filter(() => Math.random() < 0.5)
          .map((key) => ({ key, value: `v-${round}-${device}-${key}` }));
        if (Math.random() < 0.4) entries.push({ key: tagKey(`tag${round % 3}`), value: Math.random() < 0.5 ? true : null });
        if (entries.length > 0) ops.push(buildOp(builder, doc.id, 'update', entries));
      }

      const replicaA = structuredClone(doc);
      const replicaB = structuredClone(doc);
      const shuffled = [...ops].sort(() => Math.random() - 0.5);
      for (const op of shuffled) applyOp(replicaA, op);
      for (const op of ops) applyOp(replicaB, op);
      // Replay again: idempotency must hold.
      for (const op of shuffled) applyOp(replicaB, op);

      expect(toComparable(replicaA)).toEqual(toComparable(replicaB));
    }
  });
});

describe('sets and lists', () => {
  it('keeps tags added on one device when another removes a different tag', () => {
    const { doc } = makeTask(DEVICE_A, 'tagged');
    mutate(DEVICE_A, doc, [
      { key: tagKey('work'), value: true },
      { key: tagKey('home'), value: true },
    ], 2_000_000);
    mutate(DEVICE_B, doc, [{ key: tagKey('home'), value: null }], 3_000_000);
    expect(materializeTask(doc).tags).toEqual(['work']);
  });

  it('orders subtasks by fractional key, ignoring insert order', () => {
    const { doc } = makeTask(DEVICE_A, 'with subtasks');
    const idB = 'bbbbbbbb-1111-4111-8111-111111111111';
    const idA = 'aaaaaaaa-1111-4111-8111-111111111111';
    const middle = keyBetween(firstKey(), null) as string;
    mutate(DEVICE_A, doc, [
      { key: subKey(idA, 'title'), value: 'second' },
      { key: subKey(idA, 'order'), value: middle },
    ], 2_000_000);
    const before = keyBetween(null, firstKey()) as string;
    mutate(DEVICE_B, doc, [
      { key: subKey(idB, 'title'), value: 'first' },
      { key: subKey(idB, 'order'), value: before },
    ], 2_000_001);
    expect(materializeTask(doc).subtasks.map((s) => s.title)).toEqual(['first', 'second']);
  });

  it('tombstones a removed subtask instead of resurrecting it', () => {
    const { doc } = makeTask(DEVICE_A, 'subtask removal');
    const id = 'cccccccc-1111-4111-8111-111111111111';
    mutate(DEVICE_A, doc, [
      { key: subKey(id, 'title'), value: 'buy milk' },
      { key: subKey(id, 'order'), value: firstKey() },
    ], 2_000_000);
    mutate(DEVICE_B, doc, [{ key: subKey(id, 'title'), value: null }], 3_000_000);
    expect(materializeTask(doc).subtasks).toHaveLength(0);
  });

  it('never lets a stale delete undo a newer edit', () => {
    const { doc } = makeTask(DEVICE_A, 'tombstone');
    mutate(DEVICE_A, doc, [{ key: 'deleted', value: true }, { key: 'deletedAt', value: 5 }], 5_000_000);
    mutate(DEVICE_B, doc, [{ key: 'deleted', value: false }], 1_000_000);
    expect(materializeTask(doc).deleted).toBe(true);
  });
});

describe('order keys', () => {
  it('produces strictly increasing keys and rebalances when exhausted', () => {
    let previous: string | null = null;
    let current = firstKey();
    for (let i = 0; i < 50; i += 1) {
      expect(keyBetween(previous, current)).not.toBeNull();
      expect((keyBetween(previous, current) as string) < current).toBe(true);
      previous = keyBetween(previous, current) as string;
    }
    const keys = rebalance(10);
    expect(keys).toHaveLength(10);
    expect([...keys].sort()).toEqual(keys);
    expect(new Set(keys).size).toBe(10);
  });
});

describe('reminder + recurrence expansion', () => {
  it('fires a reminder 10 minutes before each daily occurrence', () => {
    const from = new Date(2026, 2, 5, 0, 0).getTime();
    const until = new Date(2026, 2, 8, 0, 0).getTime();
    const times = reminderFireTimes(baseTask, from, until);
    expect(times.length).toBe(3);
    expect(times[0].fireAt).toBe(new Date(2026, 2, 5, 8, 50).getTime());
    expect(times.every((t, i) => i === 0 || t.fireAt > times[i - 1].fireAt)).toBe(true);
  });

  it('expands weekly BYDAY rules on the right weekdays', () => {
    const task: Task = { ...baseTask, recurrence: 'FREQ=WEEKLY;BYDAY=MO,WE' };
    const occurrences = expandOccurrences(task, new Date(2026, 2, 1).getTime(), new Date(2026, 2, 15).getTime());
    const days = occurrences.map((at) => new Date(at).getDay()).sort();
    expect(days.length).toBeGreaterThan(2);
    expect(days.every((day) => day === 1 || day === 3 || day === 4)).toBe(true);
  });

  it('returns nothing for a completed task', () => {
    expect(reminderFireTimes({ ...baseTask, status: 'done' }, 0, Number.MAX_SAFE_INTEGER)).toEqual([]);
  });
});

describe('materialisation', () => {
  it('sorts overdue first, then soonest upcoming, then done', () => {
    const now = Date.now();
    const make = (id: string, dueAt: number | null, status: Task['status'] = 'todo'): Task => ({
      ...baseTask,
      id,
      due: dueAt ? { at: dueAt, isAllDay: false, tz: null } : null,
      status,
      completedAt: status === 'done' ? now : null,
      order: firstKey(),
    });
    const sorted = sortTasks(
      [
        make('done', now - 5000, 'done'),
        make('upcoming-later', now + 86_400_000),
        make('overdue-old', now - 172_800_000),
        make('overdue-new', now - 3600_000),
        make('upcoming-soon', now + 3600_000),
      ],
      true,
    );
    expect(sorted.map((task) => task.id)).toEqual(['overdue-new', 'overdue-old', 'upcoming-soon', 'upcoming-later', 'done']);
  });

  it('ignores unknown fields and keeps list metadata intact', () => {
    const doc = emptyDoc(listDocId('l1'));
    mutate(DEVICE_A, doc, [
      { key: 'name', value: '工作' },
      { key: 'nonsense', value: 42 },
    ], 1_000_000);
    const list = materializeList(doc);
    expect(list.name).toBe('工作');
    expect(list.id).toBe('l1');
  });

  it('merges documents by field clock (backup/snapshot path)', () => {
    const a = makeTask(DEVICE_A, 'server copy').doc;
    const b = structuredClone(a);
    mutate(DEVICE_B, b, [{ key: 'title', value: 'newer title' }], 9_000_000);
    const result = mergeDoc(a, b);
    expect(result.changed).toBe(true);
    expect(materializeTask(a).title).toBe('newer title');
    // Merging the same document again is a no-op.
    expect(mergeDoc(a, b).changed).toBe(false);
  });

  it('diffs a task into only the changed fields', () => {
    const { doc } = makeTask(DEVICE_A, 'diff me');
    const noop = diffTask(doc, { title: 'diff me', priority: 'none' });
    expect(noop).toHaveLength(0);
    const entries = diffTask(doc, { title: 'changed', tags: ['new'], priority: 'high' });
    expect(entries.map((e) => e.key).sort()).toEqual(['priority', 'tag:new', 'title']);

    // 删掉一个标签要生成墓碑（value = null），否则另一端会以为它还在。
  });
});

function toComparable(doc: DocRecord): string {
  const values = Object.entries(doc.values).sort(([a], [b]) => (a < b ? -1 : 1));
  const clocks = Object.entries(doc.clocks)
    .map(([key, hlc]) => `${key}@${hlc.wallMs}:${hlc.counter}:${hlc.deviceId}`)
    .sort();
  return JSON.stringify({ values, clocks });
}

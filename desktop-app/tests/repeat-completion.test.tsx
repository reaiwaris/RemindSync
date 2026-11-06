/**
 * 重复任务「按天完成」。
 *
 * 用户报的 bug：勾掉今天这一次，日历里明天/后天……全都跟着变成已完成。
 * 根因是 UI 拿「今天」这个 key 去判断每一个日历格子。这里把三件事钉住：
 *   1. completedDays 走字段级 HLC，增删是集合语义（并集），不是整块覆盖；
 *   2. 列表按今天、日历按那一天，各自只认自己的 key；
 *   3. 撤销/恢复只影响操作的那一天。
 */

import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, render } from '@testing-library/react';
import { TaskCard, isDoneOn, isOverdue } from '../src/components/TaskCard';
import {
  applyOp,
  buildOp,
  createTaskEntries,
  diffTask,
  emptyDoc,
  firstKey,
  materializeTask,
  mergeDoc,
  taskDocId,
} from '../src/core/crdt';
import { HlcClock } from '../src/core/hlc';
import { KDF_TEST } from '../src/core/crypto';
import { occurrenceMap } from '../src/core/stats';
import { addDays, dayKey } from '../src/core/time';
import { AppStore } from '../src/state/store';
import type { DocRecord, Op, Task } from '../src/core/types';

const DEVICE_A = 'aaaaaaaaaaaaaaaa';
const DEVICE_B = 'bbbbbbbbbbbbbbbb';
const TASK_ID = '11111111-1111-4111-8111-111111111111';

/** 固定的一天，避免测试在午夜前后抖。 */
const DAY1 = new Date(2026, 10, 6, 9, 0).getTime(); // 2026-11-06 09:00 local
const DAY2 = addDays(DAY1, 1);
const DAY3 = addDays(DAY1, 2);
const KEY1 = dayKey(DAY1);
const KEY2 = dayKey(DAY2);
const KEY3 = dayKey(DAY3);

function task(over: Partial<Task> = {}): Task {
  return {
    id: TASK_ID,
    listId: 'l1',
    title: '起床',
    notes: '',
    due: { at: DAY1, isAllDay: false, tz: 'Asia/Shanghai' },
    recurrence: 'FREQ=DAILY',
    priority: 'none',
    tags: [],
    subtasks: [],
    reminders: [],
    status: 'todo',
    createdAt: DAY1 - 86_400_000,
    completedAt: null,
    source: 'manual',
    order: 'a',
    deleted: false,
    deletedAt: null,
    updatedAt: DAY1,
    ...over,
  };
}

function clock(deviceId: string, start = 1_000_000): HlcClock {
  let now = start;
  return new HlcClock({ deviceId, physicalNow: () => (now += 7) });
}

function builder(deviceId: string, start: number) {
  return { deviceId, clock: clock(deviceId, start) };
}

/** 一份带重复任务的 CRDT 文档。 */
function makeDoc(): DocRecord {
  const id = TASK_ID;
  const op = buildOp(
    builder(DEVICE_A, 1_000_000),
    taskDocId(id),
    'create',
    createTaskEntries({
      id,
      listId: 'l1',
      title: '起床',
      recurrence: 'FREQ=DAILY',
      due: { at: DAY1, isAllDay: false, tz: 'Asia/Shanghai' },
      order: firstKey(),
      createdAt: 1_000_000,
    }),
  );
  const doc = emptyDoc(taskDocId(id));
  applyOp(doc, op);
  return doc;
}

/** 某台设备勾/取消某一天：只 patch 那一天，绝不整体覆盖 completedDays。 */
function setDay(doc: DocRecord, deviceId: string, day: string, done: boolean, start: number): Op {
  return buildOp(builder(deviceId, start), doc.id, 'update', [
    { key: `completedDay:${day}`, value: done ? true : null },
  ]);
}

afterEach(() => cleanup());

describe('重复任务按天完成（纯函数）', () => {
  it('勾今天 → 今天完成、明天未完成、后天未完成', () => {
    const t = task({ completedDays: [KEY1] });

    expect(isDoneOn(t, DAY1)).toBe(true);
    expect(isDoneOn(t, DAY2)).toBe(false);
    expect(isDoneOn(t, DAY3)).toBe(false);
  });

  it('再勾明天 → 今天和明天都完成，后天仍未完成', () => {
    const t = task({ completedDays: [KEY1, KEY2] });

    expect(isDoneOn(t, DAY1)).toBe(true);
    expect(isDoneOn(t, DAY2)).toBe(true);
    expect(isDoneOn(t, DAY3)).toBe(false);
  });

  it('取消今天 → 明天仍然完成', () => {
    const t = task({ completedDays: [KEY2] });

    expect(isDoneOn(t, DAY1)).toBe(false);
    expect(isDoneOn(t, DAY2)).toBe(true);
  });

  it('完成当天那一次不算逾期；第二天那一次仍未完成才算逾期', () => {
    const doneToday = task({ completedDays: [KEY1] });
    expect(isOverdue(doneToday, DAY1)).toBe(false);

    // 同一条任务放到明天看：今天那个 key 代表不了明天的这一次。
    expect(isOverdue(doneToday, DAY2)).toBe(true);
    // 但把明天勾掉之后，明天也不逾期。
    expect(isOverdue(task({ completedDays: [KEY1, KEY2] }), DAY2)).toBe(false);
  });

  it('一次性任务仍然按 status 判断，completedDays 不参与', () => {
    const oneOff = task({ recurrence: null, status: 'done' });
    expect(isDoneOn(oneOff, DAY1)).toBe(true);
    expect(isDoneOn(oneOff, DAY3)).toBe(true); // 一次性任务没有「别的天」

    const open = task({ recurrence: null, completedDays: [KEY1] });
    expect(isDoneOn(open, DAY1)).toBe(false);
    expect(isOverdue(open, DAY1 + 3_600_000)).toBe(true);
  });
});

describe('日历按天渲染', () => {
  it('勾了今天，只有今天那一格有完成标记', () => {
    const t = task({ completedDays: [KEY1], due: { at: DAY1, isAllDay: false, tz: null } });
    const events = occurrenceMap([t], DAY1 - 86_400_000, addDays(DAY1, 3));

    // occurrenceMap 会把重复任务展开成每天一条，due.at 就是那一天。
    const marked = [...events.entries()]
      .filter(([, list]) => list.some((occurrence) => isDoneOn(occurrence, occurrence.due!.at)))
      .map(([day]) => day)
      .sort();

    expect(marked).toEqual([KEY1]);
    expect(marked).not.toContain(KEY2);
    expect(marked).not.toContain(KEY3);
  });

  it('卡片拿到 dayAt 时按那一天渲染，而不是拿今天去套所有天', () => {
    const t = task({ completedDays: [KEY1] });

    const today = render(<TaskCard task={t} onOpen={() => undefined} dayAt={DAY1} />);
    expect(today.container.querySelector('.task')?.getAttribute('data-done')).toBe('true');

    const tomorrow = render(<TaskCard task={t} onOpen={() => undefined} dayAt={DAY2} />);
    expect(tomorrow.container.querySelector('.task')?.getAttribute('data-done')).toBe('false');

    const after = render(<TaskCard task={t} onOpen={() => undefined} dayAt={DAY3} />);
    expect(after.container.querySelector('.task')?.getAttribute('data-done')).toBe('false');
  });

  it('列表视角（不传 dayAt）按今天判断，而不是按 due 的历史日期', () => {
    // 明天勾掉、今天没勾：列表里的「今天这一次」必须是未完成。
    // 用真实今天构造，避免测试日期和系统日期不一致。
    const now = Date.now();
    const later = task({
      due: { at: addDays(now, -1), isAllDay: false, tz: null },
      completedDays: [dayKey(addDays(now, 1))],
    });
    const card = render(<TaskCard task={later} onOpen={() => undefined} />);
    expect(card.container.querySelector('.task')?.getAttribute('data-done')).toBe('false');
  });
});

describe('completedDays 进入 CRDT：字段级 HLC + 集合语义', () => {
  it('两台设备各勾一天，合并后是并集（不是后写覆盖）', () => {
    const base = makeDoc();
    const a = structuredClone(base);
    const b = structuredClone(base);

    applyOp(a, setDay(a, DEVICE_A, KEY1, true, 2_000_000));
    applyOp(b, setDay(b, DEVICE_B, KEY2, true, 3_000_000));

    mergeDoc(a, b);
    mergeDoc(b, a);

    expect(materializeTask(a).completedDays).toEqual([KEY1, KEY2]);
    expect(materializeTask(b).completedDays).toEqual([KEY1, KEY2]);
  });

  it('删掉一天不会连带删掉另一天', () => {
    const base = makeDoc();
    const a = structuredClone(base);
    const b = structuredClone(base);

    applyOp(a, setDay(a, DEVICE_A, KEY1, true, 2_000_000));
    applyOp(a, setDay(a, DEVICE_A, KEY2, true, 2_000_001));
    applyOp(b, setDay(b, DEVICE_B, KEY1, false, 3_000_000));

    mergeDoc(a, b);

    expect(materializeTask(a).completedDays).toEqual([KEY2]);
  });

  it('同一天并发增删按 HLC 收敛，两个副本结果一致', () => {
    const base = makeDoc();
    const add = setDay(base, DEVICE_A, KEY1, true, 2_000_000);
    const remove = setDay(base, DEVICE_B, KEY1, false, 3_000_000);

    const one = structuredClone(base);
    applyOp(one, add);
    applyOp(one, remove);

    const two = structuredClone(base);
    applyOp(two, remove);
    applyOp(two, add);

    expect(materializeTask(one).completedDays).toEqual([]);
    expect(materializeTask(two).completedDays).toEqual([]);
  });

  it('diffTask 只为变动的日期生成 patch，不写整个数组', () => {
    const doc = makeDoc();

    const added = diffTask(doc, { completedDays: [KEY1, KEY2] });
    expect(added).toEqual([
      { key: `completedDay:${KEY1}`, value: true },
      { key: `completedDay:${KEY2}`, value: true },
    ]);
    applyOp(doc, buildOp(builder(DEVICE_A, 4_000_000), doc.id, 'update', added));

    const removed = diffTask(doc, { completedDays: [KEY2] });
    expect(removed).toEqual([{ key: `completedDay:${KEY1}`, value: null }]);
    // 没有变动的字段不会出现在 patch 里。
    expect(diffTask(doc, { completedDays: [KEY1, KEY2] })).toEqual([]);
  });
});

describe('勾选/撤销只影响那一天（store 集成）', () => {
  it('勾今天、勾明天、取消今天，三步里完成集合始终按天独立', async () => {
    const store = new AppStore();
    await store.init();
    try {
      await store.createVault('repeat-completion-test', KDF_TEST);
      const due = Date.now();
      const id = await store.addTask({
        title: '起床',
        due: { at: due, isAllDay: false, tz: 'Asia/Shanghai' },
        recurrence: 'FREQ=DAILY',
      });
      const keyToday = dayKey(due);
      const keyTomorrow = dayKey(addDays(due, 1));

      // 1) 勾今天：状态仍是 todo，只多出今天这个 key。
      await store.completeTask(id, true);
      let saved = store.getState().tasks.find((t) => t.id === id)!;
      expect(saved.status).toBe('todo');
      expect(saved.completedDays).toEqual([keyToday]);
      expect(isDoneOn(saved, due)).toBe(true);
      expect(isDoneOn(saved, addDays(due, 1))).toBe(false);
      expect(isDoneOn(saved, addDays(due, 2))).toBe(false);

      // 2) 第二天在日历里勾明天那一次：两天都在，后天仍未完成。
      await store.completeTask(id, true, addDays(due, 1));
      saved = store.getState().tasks.find((t) => t.id === id)!;
      expect(saved.completedDays).toEqual([keyToday, keyTomorrow]);
      expect(isDoneOn(saved, due)).toBe(true);
      expect(isDoneOn(saved, addDays(due, 1))).toBe(true);
      expect(isDoneOn(saved, addDays(due, 2))).toBe(false);

      // 3) 撤销今天那一次：明天仍然完成。
      await store.completeTask(id, false, due);
      saved = store.getState().tasks.find((t) => t.id === id)!;
      expect(saved.completedDays).toEqual([keyTomorrow]);
      expect(isDoneOn(saved, due)).toBe(false);
      expect(isDoneOn(saved, addDays(due, 1))).toBe(true);
    } finally {
      // init() 里有 30 秒的时钟计时器；测试结束要收掉，别让进程挂着。
      clearInterval((store as unknown as { tickTimer?: ReturnType<typeof setInterval> }).tickTimer);
    }
  }, 30_000);
});

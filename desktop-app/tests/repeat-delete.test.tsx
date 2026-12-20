/**
 * 「只删这一次」：删重复任务时不能整串删掉。
 *
 * 用户原话：「重复任务勾掉已经解决了，但是删除的话还是会全删除」。
 * 重复任务在库里只有一行（`recurrence` 描述整串），所以「删这一天」必须是
 * 按天跳过（`skippedDays`），而不是软删任务。
 *
 * 这个文件钉住四件事：
 *   1. 决策是纯函数：只有重复任务才需要二选一，范围决定写 skippedDays 还是软删；
 *   2. skippedDays 走字段级 HLC，合并是集合并集（和 completedDays 同构）；
 *   3. 各视图的过滤：日历当天列表 / 今日 / 清单里，跳过的那天不出现，其它天照旧；
 *   4. 整串删除仍然进「最近删除」并能恢复；「只删这一次」不产生回收站条目。
 */

import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { TaskCard, isOverdue } from '../src/components/TaskCard';
import { groupTaskWindows } from '../src/views/TasksViews';
import { occurrenceMap } from '../src/core/stats';
import { isSkippedOn, needsDeleteScopeChoice, planDelete } from '../src/core/delete';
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
import { addDays, dayKey } from '../src/core/time';
import { AppStore, appStore } from '../src/state/store';
import { translate } from '../src/i18n';
import type { DocRecord, Op, Task } from '../src/core/types';

const DEVICE_A = 'aaaaaaaaaaaaaaaa';
const DEVICE_B = 'bbbbbbbbbbbbbbbb';
const TASK_ID = '22222222-2222-4222-8222-222222222222';
const ONE_OFF_ID = '33333333-3333-4333-8333-333333333333';

/** 固定的一天，避免测试在午夜前后抖。 */
const DAY1 = new Date(2026, 10, 6, 9, 0).getTime(); // 2026-11-06 09:00 local
const DAY2 = addDays(DAY1, 1);
const DAY3 = addDays(DAY1, 2);
const KEY1 = dayKey(DAY1);
const KEY2 = dayKey(DAY2);
const KEY3 = dayKey(DAY3);
/** 当天 10:00：09:00 的任务已经逾期，落到「逾期」段，便于断言。 */
const LATER_SAME_DAY = DAY1 + 3_600_000;
const LATER_NEXT_DAY = DAY2 + 3_600_000;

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

/** 某台设备跳过某一天：只 patch 那一天，绝不整体覆盖数组。 */
function skipDay(doc: DocRecord, deviceId: string, day: string, skipped = true, start = 2_000_000): Op {
  return buildOp(builder(deviceId, start), doc.id, 'update', [
    { key: `skippedDay:${day}`, value: skipped ? true : null },
  ]);
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe('删除范围的决策（纯函数）', () => {
  it('只有带日期的重复任务才需要二选一', () => {
    expect(needsDeleteScopeChoice(task())).toBe(true);
    // 一次性任务：整串就是这一条，直接删，行为不变。
    expect(needsDeleteScopeChoice(task({ recurrence: null }))).toBe(false);
    // 重复但没日期：展开不出别的实例，也直接删。
    expect(needsDeleteScopeChoice(task({ due: null }))).toBe(false);
  });

  it('「只删这一次」= 把那一天加进 skippedDays，重复规则不动', () => {
    const plan = planDelete(task({ skippedDays: [KEY3] }), 'thisOne', DAY1);

    expect(plan.kind).toBe('skip');
    expect(plan.key).toBe(KEY1);
    // 并集：原来跳过的第三天还在。
    expect(plan.skippedDays).toEqual([KEY1, KEY3]);
    // 不是删除：任务本身、重复规则、日期都不在计划里。
    expect(plan).not.toHaveProperty('recurrence');
    expect(plan).not.toHaveProperty('deleted');
  });

  it('「删除整个重复任务」= 走原来的软删除', () => {
    const plan = planDelete(task(), 'series', DAY1);

    expect(plan.kind).toBe('trash');
    expect(plan.skippedDays).toBeUndefined();
  });

  it('isSkippedOn 只认那一天，一次性任务永远不跳过', () => {
    const skipped = task({ skippedDays: [KEY1] });
    expect(isSkippedOn(skipped, DAY1)).toBe(true);
    expect(isSkippedOn(skipped, DAY2)).toBe(false);
    expect(isSkippedOn(task({ recurrence: null, skippedDays: [KEY1] }), DAY1)).toBe(false);
  });
});

describe('skippedDays 进入 CRDT：字段级 HLC + 集合并集', () => {
  it('两台设备各删一天，合并后是并集（不是后写覆盖）', () => {
    const base = makeDoc();
    const a = structuredClone(base);
    const b = structuredClone(base);

    applyOp(a, skipDay(a, DEVICE_A, KEY1, true, 2_000_000));
    applyOp(b, skipDay(b, DEVICE_B, KEY2, true, 3_000_000));

    mergeDoc(a, b);
    mergeDoc(b, a);

    expect(materializeTask(a).skippedDays).toEqual([KEY1, KEY2]);
    expect(materializeTask(b).skippedDays).toEqual([KEY1, KEY2]);
  });

  it('删掉一天不会连带删掉另一天', () => {
    const base = makeDoc();
    const a = structuredClone(base);
    const b = structuredClone(base);

    applyOp(a, skipDay(a, DEVICE_A, KEY1, true, 2_000_000));
    applyOp(a, skipDay(a, DEVICE_A, KEY2, true, 2_000_001));
    applyOp(b, skipDay(b, DEVICE_B, KEY1, false, 3_000_000));

    mergeDoc(a, b);

    expect(materializeTask(a).skippedDays).toEqual([KEY2]);
  });

  it('同一天并发「删这一次」和「取消跳过」按 HLC 收敛，两个副本结果一致', () => {
    const base = makeDoc();
    const skip = skipDay(base, DEVICE_A, KEY1, true, 2_000_000);
    const unskip = skipDay(base, DEVICE_B, KEY1, false, 3_000_000);

    const one = structuredClone(base);
    applyOp(one, skip);
    applyOp(one, unskip);

    const two = structuredClone(base);
    applyOp(two, unskip);
    applyOp(two, skip);

    expect(materializeTask(one).skippedDays).toEqual([]);
    expect(materializeTask(two).skippedDays).toEqual([]);
  });

  it('diffTask 只为变动的日期生成 patch，不写整个数组', () => {
    const doc = makeDoc();

    const added = diffTask(doc, { skippedDays: [KEY1, KEY2] });
    expect(added).toEqual([
      { key: `skippedDay:${KEY1}`, value: true },
      { key: `skippedDay:${KEY2}`, value: true },
    ]);
    applyOp(doc, buildOp(builder(DEVICE_A, 4_000_000), doc.id, 'update', added));

    expect(diffTask(doc, { skippedDays: [KEY2] })).toEqual([{ key: `skippedDay:${KEY1}`, value: null }]);
    expect(diffTask(doc, { skippedDays: [KEY1, KEY2] })).toEqual([]);
    // 跳过和完成是两套字段：跳过某天不会顺手把完成记录写一遍。
    expect(diffTask(doc, { completedDays: [] })).toEqual([]);
  });
});

describe('视图过滤：跳过的那天不出现，别的天照旧', () => {
  it('日历当天列表里没有它，前一天和后面几天都正常', () => {
    const skippedToday = task({ skippedDays: [KEY1] });
    const events = occurrenceMap([skippedToday], addDays(DAY1, -1), addDays(DAY1, 3));

    expect(events.has(KEY1)).toBe(false);
    expect(events.has(KEY2)).toBe(true);
    expect(events.has(KEY3)).toBe(true);
  });

  it('今日/清单：今天不显示，明天仍然显示，任务本身还在', () => {
    const skippedToday = task({ skippedDays: [KEY1] });

    const onTheDay = groupTaskWindows([skippedToday], LATER_SAME_DAY, true);
    expect(onTheDay.overdue).toHaveLength(0);
    expect(onTheDay.today).toHaveLength(0);
    expect(onTheDay.completed).toHaveLength(0);
    // 这一天被跳过了，但整串还在：下一次（明天）照旧出现在「近三日」。
    expect(onTheDay.next3.map((entry) => dayKey(entry.due!.at))).toEqual([KEY2]);

    // 第二天再看：重复规则没动过，所以它照旧出现在列表里。
    const nextDay = groupTaskWindows([skippedToday], LATER_NEXT_DAY, true);
    const visible = [...nextDay.overdue, ...nextDay.today, ...nextDay.next3];
    expect(visible.map((entry) => entry.id)).toContain(TASK_ID);
  });

  it('没有跳过记录的日子完全不受影响（对照组）', () => {
    const normal = task();
    // 重复任务的逾期只在「那一天」算：当天 10:00 看 09:00 这一次，它已经过点
    // 还没勾 → 在「逾期」里，而不是因为没有跳过就留在「今日」。
    const windows = groupTaskWindows([normal], LATER_SAME_DAY, true);
    expect(windows.today).toHaveLength(0);
    expect(windows.overdue.map((entry) => dayKey(entry.due!.at))).toEqual([KEY1]);
    expect(isOverdue(normal, LATER_SAME_DAY)).toBe(true);
    expect(occurrenceMap([normal], DAY1, addDays(DAY1, 1)).has(KEY1)).toBe(true);
  });
});

describe('删除入口（store 集成）', () => {
  it('先删今天这一次：不进回收站，明天照旧；再删整串：进回收站、可恢复', async () => {
    const store = new AppStore();
    await store.init();
    try {
      await store.createVault('repeat-delete-test', KDF_TEST);
      // 固定的一天：避免测试在午夜前后跨天，`laterToday` 变成明天。
      const due = new Date(2026, 10, 6, 9, 0).getTime();
      const id = await store.addTask({
        title: '起床',
        due: { at: due, isAllDay: false, tz: 'Asia/Shanghai' },
        recurrence: 'FREQ=DAILY',
      });
      const keyToday = dayKey(due);
      const tomorrow = addDays(due, 1);
      const laterToday = due + 3_600_000;

      // 1) 只删这一次：任务还在、没进回收站，只多了一个跳过 key。
      await store.deleteTaskScoped(id, 'thisOne', due);
      let saved = store.getState().tasks.find((t) => t.id === id)!;
      expect(saved.deleted).toBe(false);
      expect(saved.deletedAt).toBeNull();
      expect(saved.skippedDays).toEqual([keyToday]);
      expect(isSkippedOn(saved, due)).toBe(true);
      expect(isSkippedOn(saved, tomorrow)).toBe(false);
      // 回收站里没有它（「只删这一次」不产生回收站条目）。
      const trashed = store.getState().tasks.filter((t) => t.deleted && t.deletedAt);
      expect(trashed).toHaveLength(0);

      // 今天不显示；明天那一次照旧进「近三日」，明天当天再看就在「今日」。
      const onTheDay = groupTaskWindows(store.getState().tasks, laterToday, true);
      expect(onTheDay.today).toHaveLength(0);
      expect(onTheDay.overdue).toHaveLength(0);
      expect(onTheDay.next3.map((entry) => dayKey(entry.due!.at))).toEqual([dayKey(tomorrow)]);
      const nextDay = groupTaskWindows(store.getState().tasks, tomorrow, true);
      expect(nextDay.today.map((entry) => entry.id)).toContain(id);
      expect(nextDay.overdue).toHaveLength(0);

      // 2) 再删整个重复任务：整串消失、进回收站。
      await store.deleteTaskScoped(id, 'series', tomorrow);
      saved = store.getState().tasks.find((t) => t.id === id)!;
      expect(saved.deleted).toBe(true);
      expect(saved.deletedAt).not.toBeNull();
      expect(store.getState().tasks.filter((t) => t.deleted && t.deletedAt)).toHaveLength(1);
      expect(groupTaskWindows(store.getState().tasks, tomorrow, true).overdue).toHaveLength(0);

      // 3) 恢复：任务回来，之前跳过的那一天仍然跳过（那是另一件事的记录）。
      await store.restoreTask(id);
      saved = store.getState().tasks.find((t) => t.id === id)!;
      expect(saved.deleted).toBe(false);
      expect(saved.skippedDays).toEqual([keyToday]);
      expect(groupTaskWindows(store.getState().tasks, tomorrow, true).today.map((entry) => entry.id)).toContain(id);
    } finally {
      clearInterval((store as unknown as { tickTimer?: ReturnType<typeof setInterval> }).tickTimer);
    }
  }, 30_000);

  it('撤销「只删这一次」把那一天还回来', async () => {
    const store = new AppStore();
    await store.init();
    try {
      await store.createVault('repeat-unskip-test', KDF_TEST);
      const due = new Date(2026, 10, 6, 9, 0).getTime();
      const id = await store.addTask({
        title: '起床',
        due: { at: due, isAllDay: false, tz: 'Asia/Shanghai' },
        recurrence: 'FREQ=DAILY',
      });

      await store.skipTaskDay(id, due);
      expect(store.getState().tasks.find((t) => t.id === id)!.skippedDays).toEqual([dayKey(due)]);

      await store.unskipTaskDay(id, due);
      expect(store.getState().tasks.find((t) => t.id === id)!.skippedDays).toEqual([]);
      // 撤销之后，今天这一次回到「今日」（取 09:00 之前的一刻，还没到点）。
      expect(groupTaskWindows(store.getState().tasks, due - 3_600_000, true).today.map((entry) => entry.id)).toEqual([id]);
    } finally {
      clearInterval((store as unknown as { tickTimer?: ReturnType<typeof setInterval> }).tickTimer);
    }
  }, 30_000);

  it('一次性任务删除流程不变：不需要二选一，也不留跳过记录', async () => {
    const store = new AppStore();
    await store.init();
    try {
      await store.createVault('one-off-delete-test', KDF_TEST);
      const id = await store.addTask({ title: '交水费', due: { at: Date.now(), isAllDay: true, tz: null } });
      const before = store.getState().tasks.find((t) => t.id === id)!;
      expect(needsDeleteScopeChoice(before)).toBe(false);

      await store.deleteTask(id);
      const saved = store.getState().tasks.find((t) => t.id === id)!;
      expect(saved.deleted).toBe(true);
      expect(saved.skippedDays ?? []).toEqual([]);
    } finally {
      clearInterval((store as unknown as { tickTimer?: ReturnType<typeof setInterval> }).tickTimer);
    }
  }, 30_000);
});

describe('删除入口（界面）', () => {
  const label = (key: string) => translate(appStore.getState().locale, key);

  it('重复任务点删除先问：两个选项都在，选「只删这一次」删的是那一天', async () => {
    const spy = vi.spyOn(AppStore.prototype, 'deleteTaskScoped').mockResolvedValue(undefined);
    render(<TaskCard task={task()} onOpen={() => undefined} dayAt={DAY1} />);

    fireEvent.click(document.querySelector('.task__action--danger') as HTMLButtonElement);

    const dialog = await waitFor(() => {
      const element = screen.getByRole('dialog');
      expect(element).toBeTruthy();
      return element;
    });
    expect(dialog.querySelectorAll('button.btn').length).toBeGreaterThanOrEqual(2);

    fireEvent.click(screen.getByRole('button', { name: label('task.delete_scope.this_one') }));
    await waitFor(() => expect(spy).toHaveBeenCalledWith(TASK_ID, 'thisOne', DAY1));
  });

  it('选「删除整个重复任务」删的是整串', async () => {
    const spy = vi.spyOn(AppStore.prototype, 'deleteTaskScoped').mockResolvedValue(undefined);
    render(<TaskCard task={task()} onOpen={() => undefined} dayAt={DAY2} />);

    fireEvent.click(document.querySelector('.task__action--danger') as HTMLButtonElement);
    fireEvent.click(await screen.findByRole('button', { name: label('task.delete_scope.title') }));
    fireEvent.click(await screen.findByRole('option', { name: label('task.delete_scope.series') }));
    fireEvent.click(await screen.findByRole('button', { name: label('task.delete_scope.series') }));

    await waitFor(() => expect(spy).toHaveBeenCalledWith(TASK_ID, 'series', DAY2));
  });

  it('一次性任务删除不出现二选一弹窗，直接走原来的删除', async () => {
    const spy = vi.spyOn(AppStore.prototype, 'deleteTask').mockResolvedValue(undefined);
    render(
      <TaskCard
        task={task({ id: ONE_OFF_ID, recurrence: null, due: { at: DAY1, isAllDay: true, tz: null } })}
        onOpen={() => undefined}
      />,
    );

    fireEvent.click(document.querySelector('.task__action--danger') as HTMLButtonElement);
    expect(screen.queryByRole('dialog')).toBeNull();
    // 退场动画 180ms 之后才真正调 store。
    await waitFor(() => expect(spy).toHaveBeenCalledWith(ONE_OFF_ID), { timeout: 2000 });
    expect(spy).toHaveBeenCalledTimes(1);
  });
});

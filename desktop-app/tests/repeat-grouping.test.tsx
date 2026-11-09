/**
 * 重复任务在「今日 / 清单」里按**它出现的那一天**分组。
 *
 * 用户实测：每天 07:25 的「起床」在日历上 11 月 7 日、8 日……每天都有，但
 * 「今日」和「清单」两页都看不见它；今天那一次勾掉之后，明天那一次也不出现。
 *
 * 根因在 `groupTaskWindows`：它拿 `task.due.at`（建任务时第一次的时刻）去比，
 * 于是「每天」的任务第二天就永远落在「逾期」、七天后直接掉出所有分组；而
 * 「今天已完成」又把整条任务塞进 `completed`，今日/清单两页根本不渲染那一组。
 *
 * 这里钉住四件事：
 *   1. 今天这一次（还没到点，或已经勾掉）→ 在「今天」组；今天这一次过点还没勾
 *      → 在「逾期」；
 *   2. 明天那一次 → 在「近三日」，按明天的日期显示；
 *   3. 昨天及更早漏掉的实例跨天之后**不再算逾期**（和手机端一致），那天的记录
 *      仍然留在日历里；
 *   4. 分组的日期和日历（occurrenceMap）展开出来的是同一天、同一时刻。
 */

import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, waitFor } from '@testing-library/react';
import { TaskCard } from '../src/components/TaskCard';
import { groupTaskWindows } from '../src/views/TasksViews';
import { occurrenceMap } from '../src/core/stats';
import { addDays, dayKey } from '../src/core/time';
import { AppStore } from '../src/state/store';
import type { Task } from '../src/core/types';

const TASK_ID = '44444444-4444-4444-8444-444444444444';

/** 固定时刻，避免测试在午夜前后抖：2026-11-08 12:00（本地）。 */
const NOW = new Date(2026, 10, 8, 12, 0).getTime();
/** 「起床」是每天 07:25。 */
const TODAY = new Date(2026, 10, 8, 7, 25).getTime();
const YESTERDAY = addDays(TODAY, -1);
const TOMORROW = addDays(TODAY, 1);
const KEY_TODAY = dayKey(TODAY);

function wakeUp(over: Partial<Task> = {}): Task {
  return {
    id: TASK_ID,
    listId: 'l1',
    title: '起床',
    notes: '',
    due: { at: TODAY, isAllDay: false, tz: 'Asia/Shanghai' },
    recurrence: 'FREQ=DAILY',
    priority: 'none',
    tags: [],
    subtasks: [],
    reminders: [],
    status: 'todo',
    createdAt: TODAY,
    completedAt: null,
    source: 'manual',
    order: 'a',
    deleted: false,
    deletedAt: null,
    updatedAt: TODAY,
    ...over,
  };
}

/** 只把「订阅这一组」里的卡片按日期取出来，方便断言。 */
const daysOf = (list: Task[]): string[] => list.map((entry) => dayKey(entry.due!.at));

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe('重复任务按发生的那一天分组', () => {
  it('今天这一次还没到点（没做完）→ 出现在「今天」组', () => {
    // 固定看 2026-11-08 06:00：07:25 那一次还没到。
    const early = new Date(2026, 10, 8, 6, 0).getTime();
    const windows = groupTaskWindows([wakeUp()], early, true);

    expect(windows.today.map((entry) => entry.id)).toEqual([TASK_ID]);
    // 卡片代表今天这一次，不是建任务那天的日期。
    expect(daysOf(windows.today)).toEqual([KEY_TODAY]);
    expect(windows.overdue).toHaveLength(0);
  });

  it('今天这一次过了点还没勾 → 进「逾期」组（只算今天这一次）', () => {
    const windows = groupTaskWindows([wakeUp()], NOW, true);

    expect(windows.today).toHaveLength(0);
    expect(daysOf(windows.overdue)).toEqual([KEY_TODAY]);
  });

  it('今天这一次已完成 → 仍然在「今天」组，而且是勾选状态', () => {
    const windows = groupTaskWindows([wakeUp({ completedDays: [KEY_TODAY] })], NOW, true);

    expect(windows.today).toHaveLength(1);
    expect(daysOf(windows.today)).toEqual([KEY_TODAY]);
    // 不再沉进「已完成」：今日/清单两页都不渲染那一组，塞进去就等于消失。
    expect(windows.completed).toHaveLength(0);

    const row = windows.today[0];
    const card = render(<TaskCard task={row} onOpen={() => undefined} dayAt={row.due?.at} />);
    expect(card.container.querySelector('.task')?.getAttribute('data-done')).toBe('true');
    expect(card.container.querySelector('.task__check')?.getAttribute('data-checked')).toBe('true');
  });

  it('明天那一次 → 出现在「近三日」，日期是明天', () => {
    const windows = groupTaskWindows([wakeUp({ completedDays: [KEY_TODAY] })], NOW, true);

    expect(daysOf(windows.next3)).toEqual([dayKey(TOMORROW)]);
    // 明天这一次还没做，卡片是未勾选的。
    const row = windows.next3[0];
    const card = render(<TaskCard task={row} onOpen={() => undefined} dayAt={row.due?.at} />);
    expect(card.container.querySelector('.task')?.getAttribute('data-done')).toBe('false');
  });

  it('完成今天这一次后：今天那条保持勾选可见，明天那条同时出现在「近三日」', () => {
    const windows = groupTaskWindows([wakeUp({ completedDays: [KEY_TODAY] })], NOW, true);

    expect(windows.today).toHaveLength(1);
    expect(daysOf(windows.today)).toEqual([KEY_TODAY]);
    expect(daysOf(windows.next3)).toEqual([dayKey(TOMORROW)]);
  });

  it('昨天漏掉的那一次 → 跨天之后不再进「逾期」（仍留在日历里）', () => {
    const task = wakeUp({
      due: { at: YESTERDAY, isAllDay: false, tz: 'Asia/Shanghai' },
      createdAt: YESTERDAY,
    });
    const windows = groupTaskWindows([task], NOW, true);

    // 逾期里只有「今天这一次」（07:25 已过、还没勾），没有昨天那一次。
    expect(daysOf(windows.overdue)).toEqual([KEY_TODAY]);
    // 昨天那一次仍然留在日历里。
    expect(occurrenceMap([task], addDays(NOW, -7), addDays(NOW, 16)).has(dayKey(YESTERDAY))).toBe(true);
  });

  it('漏掉好几天也不堆进逾期：只有「今天这一次」算逾期', () => {
    const fiveDaysAgo = addDays(TODAY, -5);
    const windows = groupTaskWindows(
      [wakeUp({ due: { at: fiveDaysAgo, isAllDay: false, tz: 'Asia/Shanghai' }, createdAt: fiveDaysAgo })],
      NOW,
      true,
    );

    expect(windows.overdue).toHaveLength(1);
    expect(daysOf(windows.overdue)).toEqual([KEY_TODAY]);
  });

  it('今天这一次被单独跳过：今天不显示，明天那一次照旧出现在「近三日」', () => {
    const windows = groupTaskWindows([wakeUp({ skippedDays: [KEY_TODAY] })], NOW, true);

    expect(windows.today).toHaveLength(0);
    expect(windows.overdue).toHaveLength(0);
    expect(daysOf(windows.next3)).toEqual([dayKey(TOMORROW)]);
  });

  it('和日历对得上：分组里的每一条都是日历展开的同一天、同一时刻', () => {
    const task = wakeUp({
      due: { at: YESTERDAY, isAllDay: false, tz: 'Asia/Shanghai' },
      createdAt: YESTERDAY,
    });
    const windows = groupTaskWindows([task], NOW, true);
    const calendar = occurrenceMap([task], addDays(NOW, -7), addDays(NOW, 16));

    const visible = [...windows.overdue, ...windows.today, ...windows.next3, ...windows.next7, ...windows.next15];
    expect(visible.length).toBeGreaterThan(0);
    for (const row of visible) {
      const at = row.due!.at;
      expect(calendar.has(dayKey(at))).toBe(true);
      // 时分跟着重复规则走（07:25），不是建任务那一刻。
      expect(new Date(at).getHours()).toBe(7);
      expect(new Date(at).getMinutes()).toBe(25);
    }

    // 「下一次」就是日历上今天之后的第一天。
    const nextCalendarDay = [...calendar.keys()].sort().find((key) => key > KEY_TODAY);
    expect(daysOf(windows.next3)).toEqual([nextCalendarDay]);
  });

  it('一次性任务的口径不变：逾期仍按时刻算', () => {
    const oneOff = wakeUp({
      recurrence: null,
      due: { at: new Date(2026, 10, 8, 9, 0).getTime(), isAllDay: false, tz: null },
    });
    expect(groupTaskWindows([oneOff], NOW, true).overdue).toHaveLength(1);
  });

  it('「今天」和「近三日」两行勾的是各自那一天的 key', async () => {
    const spy = vi.spyOn(AppStore.prototype, 'completeTask').mockResolvedValue(undefined);
    const windows = groupTaskWindows([wakeUp({ completedDays: [KEY_TODAY] })], NOW, true);
    const todayRow = windows.today[0];
    const tomorrowRow = windows.next3[0];

    // 今天那一条已经是勾上的：再点一次是「取消今天」。
    const todayCard = render(<TaskCard task={todayRow} onOpen={() => undefined} dayAt={todayRow.due?.at} />);
    fireEvent.click(todayCard.container.querySelector('.task__check') as HTMLButtonElement);
    await waitFor(() => expect(spy).toHaveBeenCalledWith(TASK_ID, false, TODAY));

    // 明天那一条还没勾：点一下只写明天，不会顺手把今天也写一遍。
    const tomorrowCard = render(
      <TaskCard task={tomorrowRow} onOpen={() => undefined} dayAt={tomorrowRow.due?.at} />,
    );
    fireEvent.click(tomorrowCard.container.querySelector('.task__check') as HTMLButtonElement);
    await waitFor(() => expect(spy).toHaveBeenCalledWith(TASK_ID, true, TOMORROW));
  });
});

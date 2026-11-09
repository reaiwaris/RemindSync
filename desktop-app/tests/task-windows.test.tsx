/**
 * 「今日 / 清单」的分组口径：重复任务的逾期只在**那一天**算，组内按时间升序。
 *
 * 用户实测（2026-11-09）：桌面「清单」页把 11/8 漏掉的「每天」任务挂在「逾期」，
 * 手机端同一批任务在「今日」里、没有作为逾期出现。手机端的规则是「某一次逾期
 * 只在当天显示，跨天之后不再算逾期」，桌面照此执行：
 *   1. 重复任务昨天及更早漏掉的实例 → 不进「逾期」组（日历里仍能看到）；
 *   2. 重复任务今天这一次过了时间还没做 → 进「逾期」组；
 *   3. 一次性任务逾期规则不变（过点就一直留在逾期）；
 *   4. 各组内按 due.at 升序，没有时间的排最后；
 *   5. 同一时刻按标题排序，输入顺序不影响结果（两端一致）。
 *
 * 全部固定在 2026-11-09 10:00（本地）。
 */

import { describe, expect, it } from 'vitest';
import { groupTaskWindows } from '../src/views/TasksViews';
import { sortByDueTime } from '../src/core/crdt';
import { dayKey } from '../src/core/time';
import type { Task } from '../src/core/types';

/** 固定时刻：2026-11-09（周一）10:00，本地时区。 */
const NOW = new Date(2026, 10, 9, 10, 0).getTime();

/** 2026 年 `month` 月 `day` 日 `hour`:`minute`（本地）。 */
const at = (month: number, day: number, hour: number, minute = 0): number =>
  new Date(2026, month - 1, day, hour, minute).getTime();

function makeTask(over: Partial<Task> & { id: string }): Task {
  const base: Task = {
    id: over.id,
    listId: 'l1',
    title: '任务',
    notes: '',
    due: null,
    recurrence: null,
    priority: 'none',
    tags: [],
    subtasks: [],
    reminders: [],
    status: 'todo',
    createdAt: at(11, 6, 9),
    completedAt: null,
    source: 'manual',
    order: 'a',
    deleted: false,
    deletedAt: null,
    updatedAt: at(11, 6, 9),
  };
  return { ...base, ...over };
}

/** 每组里每张卡片代表的日期。 */
const daysOf = (list: Task[]): string[] => list.map((entry) => dayKey(entry.due!.at));

describe('重复任务的逾期只在当天算（和手机端一致）', () => {
  it('每天重复：11/8 漏掉的那一次跨天之后不出现「逾期」组', () => {
    const bed = makeTask({
      id: 'bed',
      title: '睡前读书',
      due: { at: at(11, 6, 22, 30), isAllDay: false, tz: 'Asia/Shanghai' },
      recurrence: 'FREQ=DAILY',
    });
    const windows = groupTaskWindows([bed], NOW, true);

    // 11/7、11/8 都漏了，但跨天之后不再算逾期。
    expect(windows.overdue).toHaveLength(0);
    // 今天这一次（11/9 22:30）还没到点，在「今天」。
    expect(daysOf(windows.today)).toEqual(['2026-11-09']);

    // 昨天那一次也不在别的组里以逾期身份出现。
    const visible = [
      ...windows.overdue,
      ...windows.today,
      ...windows.next3,
      ...windows.next7,
      ...windows.next15,
    ];
    expect(visible.map((entry) => dayKey(entry.due!.at))).not.toContain('2026-11-08');
  });

  it('每天重复：11/9 09:00 这一次未完成、已过点 → 出现在「逾期」组', () => {
    const training = makeTask({
      id: 'training',
      title: '记录今天训练重量',
      due: { at: at(11, 6, 9, 0), isAllDay: false, tz: 'Asia/Shanghai' },
      recurrence: 'FREQ=DAILY',
    });
    const windows = groupTaskWindows([training], NOW, true);

    expect(daysOf(windows.overdue)).toEqual(['2026-11-09']);
    expect(new Date(windows.overdue[0].due!.at).getHours()).toBe(9);
    expect(windows.overdue[0].due!.at).toBe(at(11, 9, 9, 0));
    expect(windows.today).toHaveLength(0);
  });

  it('一次性任务：11/8 20:00 未完成 → 仍然留在「逾期」组', () => {
    const deliver = makeTask({
      id: 'deliver',
      title: '投递',
      due: { at: at(11, 8, 20, 0), isAllDay: false, tz: 'Asia/Shanghai' },
    });
    const windows = groupTaskWindows([deliver], NOW, true);

    expect(windows.overdue.map((entry) => entry.id)).toEqual(['deliver']);
    expect(daysOf(windows.overdue)).toEqual(['2026-11-08']);
  });
});

describe('组内按 due.at 升序', () => {
  it('逾期 / 今天 / 近三日 / 近七日 / 近十五日 各自按时间升序', () => {
    const tasks = [
      // 逾期：11/7 20:00 早于 11/8 20:00
      makeTask({ id: 'o2', title: '逾期二', due: { at: at(11, 8, 20), isAllDay: false, tz: null } }),
      makeTask({ id: 'o1', title: '逾期一', due: { at: at(11, 7, 20), isAllDay: false, tz: null } }),
      // 今天：12:00 早于 18:00
      makeTask({ id: 't2', title: '今天二', due: { at: at(11, 9, 18), isAllDay: false, tz: null } }),
      makeTask({ id: 't1', title: '今天一', due: { at: at(11, 9, 12), isAllDay: false, tz: null } }),
      // 近三日：11/10 早于 11/11
      makeTask({ id: 'n3b', title: '三日二', due: { at: at(11, 11, 8), isAllDay: false, tz: null } }),
      makeTask({ id: 'n3a', title: '三日一', due: { at: at(11, 10, 15), isAllDay: false, tz: null } }),
      // 近七日：11/13 早于 11/14
      makeTask({ id: 'n7b', title: '七日二', due: { at: at(11, 14, 9), isAllDay: false, tz: null } }),
      makeTask({ id: 'n7a', title: '七日一', due: { at: at(11, 13, 9), isAllDay: false, tz: null } }),
      // 近十五日：11/17 早于 11/21
      makeTask({ id: 'n15b', title: '十五日二', due: { at: at(11, 21, 9), isAllDay: false, tz: null } }),
      makeTask({ id: 'n15a', title: '十五日一', due: { at: at(11, 17, 9), isAllDay: false, tz: null } }),
    ];
    const windows = groupTaskWindows(tasks, NOW, true);

    expect(windows.overdue.map((entry) => entry.id)).toEqual(['o1', 'o2']);
    expect(windows.today.map((entry) => entry.id)).toEqual(['t1', 't2']);
    expect(windows.next3.map((entry) => entry.id)).toEqual(['n3a', 'n3b']);
    expect(windows.next7.map((entry) => entry.id)).toEqual(['n7a', 'n7b']);
    expect(windows.next15.map((entry) => entry.id)).toEqual(['n15a', 'n15b']);
  });

  it('没有时间的任务排在最后', () => {
    const sorted = sortByDueTime([
      makeTask({ id: 'no-due', title: '没有时间' }),
      makeTask({ id: 'later', title: '晚一点', due: { at: at(11, 9, 18), isAllDay: false, tz: null } }),
      makeTask({ id: 'earlier', title: '早一点', due: { at: at(11, 9, 9), isAllDay: false, tz: null } }),
    ]);

    expect(sorted.map((entry) => entry.id)).toEqual(['earlier', 'later', 'no-due']);
  });
});

describe('同一时刻按标题排序', () => {
  it('标题升序，且输入顺序不影响结果（两端顺序一致）', () => {
    const same = at(11, 9, 15);
    const make = (title: string, id: string): Task =>
      makeTask({ id, title, due: { at: same, isAllDay: false, tz: null } });

    const forward = groupTaskWindows(
      [make('Charlie', 'c'), make('Alpha', 'a'), make('Bravo', 'b')],
      NOW,
      true,
    );
    const backward = groupTaskWindows(
      [make('Bravo', 'b'), make('Charlie', 'c'), make('Alpha', 'a')],
      NOW,
      true,
    );

    expect(forward.today.map((entry) => entry.title)).toEqual(['Alpha', 'Bravo', 'Charlie']);
    expect(backward.today.map((entry) => entry.title)).toEqual(['Alpha', 'Bravo', 'Charlie']);
  });
});

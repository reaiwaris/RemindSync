/**
 * 重复任务「按发生的那一天」展开 + 手机端完成记录在桌面端的判定。
 *
 * 用户实测（2026-11-09 周一）：桌面上所有「每天」的任务都显示成
 * 「逾期 · 11月6日 07:25 · 每天」——11月6日是它们第一次到期的那天；而手机上
 * 今天这一次在「今日」里，其中一些已经在手机上报过完成，桌面却一条都没体现。
 *
 * 这里用**固定日期**（2026-11-09 10:00 本地，第一次到期 11-06 07:25）钉住：
 *   1. 今天这一次进「今天」，卡片显示的是 11/9 07:25，不是 11/6；
 *   2. 11/8 没做 → 进「逾期」，日期是 11/8；
 *   3. completedDays 里有 11/9（桌面 `YYYY-MM-DD` 或手机 `YYYY-MM-DDTHH:mm`）
 *      → 今天那条是勾选状态，仍在今天组，且不算逾期；
 *   4. 11/8 已经完成过（两种写法）→ 不再作为逾期项出现；
 *   5. 每周重复同样按下一次出现日推进；
 *   6. 规则解析放宽（`FREQ=YEARLY`、`RRULE:` 前缀、JSON/小写写法）后不再退回
 *      「只有第一次」那一次。
 */

import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, render } from '@testing-library/react';
import { TaskCard, dueLabel, isDoneOn, isOverdue } from '../src/components/TaskCard';
import { groupTaskWindows } from '../src/views/TasksViews';
import { applyOp, buildOp, emptyDoc, expandOccurrences, materializeTask, parseRrule, taskDocId } from '../src/core/crdt';
import { HlcClock } from '../src/core/hlc';
import { computeDashboard } from '../src/core/stats';
import { createTranslator } from '../src/i18n';
import { dayKey } from '../src/core/time';
import type { Task } from '../src/core/types';

const TASK_ID = '55555555-5555-4555-8555-555555555555';

/** 固定时刻：2026-11-09（周一）10:00，本地时区。 */
const NOW = new Date(2026, 10, 9, 10, 0).getTime();
/** 「起床」：每天 07:25，第一次到期 2026-11-06。 */
const FIRST = new Date(2026, 10, 6, 7, 25).getTime();
const TODAY = new Date(2026, 10, 9, 7, 25).getTime();
const NEXT_WEEK = new Date(2026, 10, 13, 7, 25).getTime();

const t = createTranslator('zh-Hans');

function wakeUp(over: Partial<Task> = {}): Task {
  return {
    id: TASK_ID,
    listId: 'l1',
    title: '起床',
    notes: '',
    due: { at: FIRST, isAllDay: false, tz: 'Asia/Shanghai' },
    recurrence: 'FREQ=DAILY',
    priority: 'none',
    tags: [],
    subtasks: [],
    reminders: [],
    status: 'todo',
    createdAt: FIRST,
    completedAt: null,
    source: 'manual',
    order: 'a',
    deleted: false,
    deletedAt: null,
    updatedAt: FIRST,
    ...over,
  };
}

/** 某一组里每张卡片代表的日期。 */
const days = (list: Task[]): string[] => list.map((entry) => dayKey(entry.due!.at));

afterEach(() => cleanup());

describe('每天重复：今天这一次按今天的日期出现', () => {
  it('11/6 首次到期，11/9 在「今天」组，卡片显示 11/9 07:25 而不是 11/6', () => {
    const windows = groupTaskWindows([wakeUp()], NOW, true);

    expect(windows.today).toHaveLength(1);
    expect(days(windows.today)).toEqual(['2026-11-09']);
    const at = windows.today[0].due!.at;
    expect(new Date(at).getHours()).toBe(7);
    expect(new Date(at).getMinutes()).toBe(25);
    // 今天的实例只显示时刻；既不能退回建任务的 11/6，也不能是别的日子。
    expect(dueLabel(windows.today[0], 'zh-Hans', t, NOW)).toBe('07:25');
    expect(dayKey(windows.today[0].due!.at)).not.toBe('2026-11-06');
  });

  it('11/8 没做 → 进「逾期」，日期显示 11/8', () => {
    const windows = groupTaskWindows([wakeUp()], NOW, true);

    expect(windows.overdue).toHaveLength(1);
    expect(days(windows.overdue)).toEqual(['2026-11-08']);
    const row = windows.overdue[0];
    expect(isOverdue(row, NOW, row.due!.at)).toBe(true);
    // 卡片上的日期来自这一次的实例（11/8），不是建任务的 11/6。
    const label = dueLabel(row, 'zh-Hans', t, NOW);
    expect(label).toContain('07:25');
    expect(label).toMatch(/昨天|11月8日/);
    expect(label).not.toContain('11月6日');
  });

  it('明天（11/10）这一次在「近三日」，日期是 11/10', () => {
    const windows = groupTaskWindows([wakeUp()], NOW, true);

    expect(days(windows.next3)).toEqual(['2026-11-10']);
  });

  it('跨年的老任务也一路展开到今天（不是只给第一次到期那一次）', () => {
    const task = wakeUp({ due: { at: new Date(2019, 0, 1, 7, 25).getTime(), isAllDay: false, tz: null } });
    const occurrences = expandOccurrences(task, new Date(2026, 10, 2).getTime(), new Date(2026, 10, 10, 12).getTime());

    expect(occurrences.length).toBeGreaterThanOrEqual(8);
    expect(dayKey(occurrences[occurrences.length - 1])).toBe('2026-11-10');
  });
});

describe('手机报的完成（completedDays 带时刻）在桌面上生效', () => {
  it('completedDays 含 11/9（桌面写法）→ 勾选、仍在今天组、不算逾期', () => {
    const windows = groupTaskWindows([wakeUp({ completedDays: ['2026-11-09'] })], NOW, true);

    expect(windows.today).toHaveLength(1);
    expect(days(windows.today)).toEqual(['2026-11-09']);
    const row = windows.today[0];
    expect(isDoneOn(row, row.due!.at)).toBe(true);
    expect(isOverdue(row, NOW, row.due!.at)).toBe(false);

    const card = render(<TaskCard task={row} onOpen={() => undefined} dayAt={row.due?.at} />);
    expect(card.container.querySelector('.task')?.getAttribute('data-done')).toBe('true');
    expect(card.container.querySelector('.task__check')?.getAttribute('data-checked')).toBe('true');
  });

  it('completedDays 含 11/9T07:25（手机写法）→ 同样算完成，不是逾期', () => {
    const windows = groupTaskWindows([wakeUp({ completedDays: ['2026-11-09T07:25'] })], NOW, true);

    expect(windows.today).toHaveLength(1);
    const row = windows.today[0];
    expect(isDoneOn(row, TODAY)).toBe(true);
    expect(isOverdue(row, NOW, row.due!.at)).toBe(false);
  });

  it('completedDays 含 11/8（两种写法）→ 那一项不再进「逾期」', () => {
    for (const note of ['2026-11-08', '2026-11-08T19:45']) {
      const windows = groupTaskWindows([wakeUp({ completedDays: [note] })], NOW, true);
      expect(windows.overdue, note).toHaveLength(0);
      // 今天这一次还没做，照旧在「今天」。
      expect(days(windows.today), note).toEqual(['2026-11-09']);
    }
  });

  it('11/8 完成、11/9 也完成：今天那条是勾选状态，逾期里什么都没有', () => {
    const windows = groupTaskWindows(
      [wakeUp({ completedDays: ['2026-11-08T19:45', '2026-11-09T07:25'] })],
      NOW,
      true,
    );

    expect(windows.overdue).toHaveLength(0);
    expect(days(windows.today)).toEqual(['2026-11-09']);
    expect(isDoneOn(windows.today[0], TODAY)).toBe(true);
  });

  it('统计口径也认带时刻的完成记录', () => {
    const data = computeDashboard([wakeUp({ completedDays: ['2026-11-09T07:25'] })], '7d', NOW);
    const bucket = data.completionTrend.find((point) => point.date === '2026-11-09');
    expect(bucket?.completed).toBe(1);
  });

  it('文档里手机写的 completedDay:…T… 落到 Task.completedDays，分组按天生效', () => {
    // 手机（app_flutter）把完成记录同步成 `completedDay:2026-11-08T19:45` 这种
    // 带时刻的字段；桌面 materializeTask 只剥前缀，所以 Task.completedDays 里
    // 就是带时刻的字符串——判定必须按日期前缀，不能整串比。
    const doc = emptyDoc(taskDocId(TASK_ID));
    applyOp(
      doc,
      buildOp({ deviceId: 'dddddddddddddddd', clock: new HlcClock({ deviceId: 'dddddddddddddddd', physicalNow: () => 1_000_000 }) }, taskDocId(TASK_ID), 'create', [
        { key: 'title', value: '起床' },
        { key: 'due', value: { at: FIRST, isAllDay: false, tz: null } },
        { key: 'recurrence', value: 'FREQ=DAILY' },
        { key: 'status', value: 'todo' },
        { key: 'completedDay:2026-11-08T19:45', value: true },
        { key: 'completedDay:2026-11-09T07:25', value: true },
      ]),
    );
    const parsed = materializeTask(doc);
    expect(parsed.completedDays).toEqual(['2026-11-08T19:45', '2026-11-09T07:25']);
    expect(isDoneOn(parsed, TODAY)).toBe(true);
    expect(isDoneOn(parsed, new Date(2026, 10, 8, 7, 25).getTime())).toBe(true);

    const windows = groupTaskWindows([parsed], NOW, true);
    expect(windows.overdue).toHaveLength(0);
    expect(days(windows.today)).toEqual(['2026-11-09']);
  });
});

describe('每周重复：按下一次出现日推进', () => {
  const weekly = (over: Partial<Task> = {}): Task =>
    wakeUp({ recurrence: 'FREQ=WEEKLY', ...over });

  it('11/6（周五）那一串：今天没有实例，逾期 11/6，下一次 11/13 在「近七日」', () => {
    const windows = groupTaskWindows([weekly()], NOW, true);

    expect(windows.today).toHaveLength(0);
    expect(days(windows.overdue)).toEqual(['2026-11-06']);
    expect(days(windows.next7)).toEqual(['2026-11-13']);
  });

  it('11/6 已（在手机）完成 → 不再逾期，11/13 仍然出现在「近七日」', () => {
    for (const note of ['2026-11-06', '2026-11-06T07:25']) {
      const windows = groupTaskWindows([weekly({ completedDays: [note] })], NOW, true);
      expect(windows.overdue, note).toHaveLength(0);
      expect(days(windows.next7), note).toEqual(['2026-11-13']);
    }
  });

  it('展开出来的下一次就是 11/13 07:25（同一时刻，不是建任务那天）', () => {
    const occurrences = expandOccurrences(
      weekly(),
      new Date(2026, 10, 2).getTime(),
      new Date(2026, 10, 20).getTime(),
    );
    expect(occurrences.map((at) => dayKey(at))).toEqual(['2026-11-06', '2026-11-13']);
    expect(occurrences[1]).toBe(NEXT_WEEK);
  });
});

describe('规则解析放宽：不再因为认不出规则就只给第一次', () => {
  it('认 FREQ=DAILY / YEARLY，也认 RRULE: 前缀、小写和 JSON 写法', () => {
    expect(parseRrule('FREQ=DAILY')?.freq).toBe('DAILY');
    expect(parseRrule('FREQ=WEEKLY;BYDAY=MO,WE')?.byDay).toEqual([1, 3]);
    expect(parseRrule('FREQ=YEARLY')?.freq).toBe('YEARLY');
    expect(parseRrule('RRULE:FREQ=DAILY')?.freq).toBe('DAILY');
    expect(parseRrule('freq=daily')?.freq).toBe('DAILY');
    expect(parseRrule('{"freq":"daily"}')?.freq).toBe('DAILY');
    // 认不出来的仍然返回 null，由调用方决定怎么兜底。
    expect(parseRrule('从不下班')).toBeNull();
  });

  it('FREQ=YEARLY 会往前走，不是永远停在第一次到期那一年', () => {
    const yearly = wakeUp({
      recurrence: 'FREQ=YEARLY',
      due: { at: new Date(2025, 10, 6, 7, 25).getTime(), isAllDay: false, tz: null },
    });
    const occurrences = expandOccurrences(
      yearly,
      new Date(2026, 10, 1).getTime(),
      new Date(2026, 10, 30).getTime(),
    );
    expect(occurrences).toHaveLength(1);
    expect(dayKey(occurrences[0])).toBe('2026-11-06');
    expect(occurrences[0]).toBe(FIRST);
  });

  it('YEARLY 的任务在 11/9 停在 2026-11-06（前进了一年），不是 2025 年那次', () => {
    const yearly = wakeUp({
      recurrence: 'FREQ=YEARLY',
      due: { at: new Date(2025, 10, 6, 7, 25).getTime(), isAllDay: false, tz: null },
    });
    const windows = groupTaskWindows([yearly], NOW, true);
    expect(days(windows.overdue)).toEqual(['2026-11-06']);
    expect(windows.today).toHaveLength(0);
  });
});

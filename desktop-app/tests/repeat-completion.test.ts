import { describe, expect, it } from 'vitest';
import { isDoneOn, isOverdue } from '../src/components/TaskCard';
import type { Task } from '../src/core/types';

function dayKey(at: number): string {
  const date = new Date(at);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

function task(over: Partial<Task> = {}): Task {
  return {
    id: 't1',
    listId: 'l1',
    title: '起床',
    notes: '',
    // 一分钟前（而不是一小时前）：否则凌晨跑测试时 due 会落到昨天，
    // 「完成当天那一次」就变成「完成的是别的天」，测试会莫名其妙红。
    due: { at: Date.now() - 60 * 1000, isAllDay: false, tz: 'Asia/Shanghai' },
    recurrence: 'FREQ=DAILY',
    priority: 'none',
    tags: [],
    subtasks: [],
    reminders: [],
    status: 'todo',
    createdAt: Date.now() - 86400000,
    completedAt: null,
    source: 'manual',
    order: 'a',
    deleted: false,
    deletedAt: null,
    updatedAt: Date.now(),
    ...over,
  };
}

describe('repeat completion (desktop)', () => {
  it('完成当天的那一次不算逾期', () => {
    const t = task();
    const today = dayKey(Date.now());
    const done = { ...t, completedDays: [today] };

    expect(isDoneOn(done, done.due!.at)).toBe(true);
    expect(isOverdue(done)).toBe(false);
    // 未完成的重复任务仍然逾期（due 在过去）。
    expect(isOverdue(t)).toBe(true);
  });

  it('只记那一天：别的日期没被标成完成', () => {
    const t = task();
    const today = dayKey(Date.now());
    const done = { ...t, completedDays: [today] };

    expect(isDoneOn(done, done.due!.at - 86400000)).toBe(false);
    expect(isDoneOn(done, done.due!.at + 86400000)).toBe(false);
  });

  it('一次性任务仍按 status 判断', () => {
    const oneOff = task({ recurrence: null, status: 'done' });
    expect(isDoneOn(oneOff, oneOff.due!.at)).toBe(true);

    const open = task({ recurrence: null });
    expect(isDoneOn(open, open.due!.at)).toBe(false);
    expect(isOverdue(open)).toBe(true);
  });
});

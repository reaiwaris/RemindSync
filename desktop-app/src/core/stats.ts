/**
 * Dashboard aggregation. Computed locally from the decrypted task set — nothing
 * about the user's habits ever leaves the device.
 */

import { expandOccurrences } from './crdt';
import type { DashRange, DashboardData, Priority, Task } from './types';
import { addDays, dayKey, startOfDay } from './time';

export function rangeStart(range: DashRange, now: number): number {
  if (range === '7d') return startOfDay(addDays(now, -6));
  if (range === '30d') return startOfDay(addDays(now, -29));
  return 0;
}

export function computeDashboard(
  tasks: Task[],
  range: DashRange,
  now = Date.now(),
  weekStartsMonday = true,
): DashboardData {
  const alive = tasks.filter((t) => !t.deleted);
  const from = rangeStart(range, now);
  const to = now;

  /* Completion trend: one bucket per day, completed + created. */
  const buckets = new Map<string, { completed: number; created: number }>();
  const days = range === '7d' ? 7 : range === '30d' ? 30 : 90;
  for (let i = days - 1; i >= 0; i -= 1) {
    buckets.set(dayKey(addDays(now, -i)), { completed: 0, created: 0 });
  }
  for (const task of alive) {
    if (task.completedAt && task.completedAt >= from) {
      bumpDay(buckets, task.completedAt, 'completed');
    }
    // 重复任务的按天完成记录：每天算一次完成。
    for (const day of task.completedDays ?? []) {
      const at = Date.parse(`${day}T12:00:00`);
      if (!Number.isNaN(at) && at >= from) bumpDay(buckets, at, 'completed');
    }
    if (task.createdAt >= from) bumpDay(buckets, task.createdAt, 'created');
  }
  const completionTrend = [...buckets.entries()].map(([date, v]) => ({ date, ...v }));

  /* Status distribution (whole set, not just the range: it is a snapshot). */
  let todo = 0;
  let done = 0;
  let cancelled = 0;
  let overdue = 0;
  for (const task of alive) {
    // 重复任务：这一次已经勾掉，就算「已完成」的一次（状态仍是 todo）。
    const doneThisTime =
      Boolean(task.recurrence) &&
      Boolean(task.due) &&
      dayKeyOf(task.due!.at) !== null &&
      (task.completedDays ?? []).includes(dayKeyOf(task.due!.at)!);
    if (task.status === 'done' || doneThisTime) done += 1;
    else if (task.status === 'cancelled') cancelled += 1;
    else {
      todo += 1;
      if (task.due && task.due.at < now) overdue += 1;
    }
  }

  /* Tag distribution. */
  const tagCounts = new Map<string, number>();
  for (const task of alive) {
    if (task.status === 'done') continue;
    for (const tag of task.tags) tagCounts.set(tag, (tagCounts.get(tag) ?? 0) + 1);
  }
  const tagDistribution = [...tagCounts.entries()]
    .map(([tag, count]) => ({ tag, count }))
    .sort((a, b) => b.count - a.count)
    .slice(0, 8);

  /* Priority distribution. */
  const priorityOrder: Priority[] = ['high', 'medium', 'low', 'none'];
  const priorityDistribution = priorityOrder.map((key) => ({
    key,
    count: alive.filter((t) => t.status === 'todo' && t.priority === key).length,
  }));

  /* Heatmap: (weekday, hour) of completion timestamps. */
  const heat = new Map<string, number>();
  for (const task of alive) {
    if (!task.completedAt) continue;
    const d = new Date(task.completedAt);
    const key = `${d.getDay()}:${d.getHours()}`;
    heat.set(key, (heat.get(key) ?? 0) + 1);
  }
  const heatmap: Array<[number, number, number]> = [];
  const ordered = weekStartsMonday ? [1, 2, 3, 4, 5, 6, 0] : [0, 1, 2, 3, 4, 5, 6];
  ordered.forEach((weekday, rowIndex) => {
    for (let hour = 0; hour < 24; hour += 1) {
      heatmap.push([hour, rowIndex, heat.get(`${weekday}:${hour}`) ?? 0]);
    }
  });

  /* Completion rate + lead time, over tasks that had a due date. */
  const withDue = alive.filter((t) => t.due && (t.status === 'done' || t.status === 'cancelled' || t.due.at < now));
  const leadTimes = alive
    .filter((t) => t.status === 'done' && t.completedAt && t.due)
    .map((t) => ((t.due as NonNullable<Task['due']>).at - (t.completedAt as number)) / 60000);
  const avgLeadMinutes = leadTimes.length > 0 ? leadTimes.reduce((a, b) => a + b, 0) / leadTimes.length : 0;
  const finished = alive.filter((t) => t.status === 'done').length;
  const completionRate = withDue.length > 0 ? Math.min(1, finished / Math.max(withDue.length, finished)) : finished > 0 ? 1 : 0;

  /* Streak: consecutive days (ending today or yesterday) with a completion. */
  const completedDays = new Set(alive.filter((t) => t.completedAt).map((t) => dayKey(t.completedAt as number)));
  let streakDays = 0;
  let cursor = startOfDay(now);
  if (!completedDays.has(dayKey(cursor))) cursor = addDays(cursor, -1);
  while (completedDays.has(dayKey(cursor))) {
    streakDays += 1;
    cursor = addDays(cursor, -1);
  }

  void to;
  return {
    range,
    completionTrend,
    statusDistribution: [
      { key: 'todo', count: todo },
      { key: 'done', count: done },
      { key: 'overdue', count: overdue },
      { key: 'cancelled', count: cancelled },
    ],
    tagDistribution,
    heatmap,
    priorityDistribution,
    completionRate,
    streakDays,
    avgLeadMinutes,
    totalTasks: alive.filter((t) => t.status !== 'cancelled').length,
  };
}

function bumpDay(buckets: Map<string, { completed: number; created: number }>, at: number, field: 'completed' | 'created'): void {
  const key = dayKey(at);
  const bucket = buckets.get(key);
  if (bucket) bucket[field] += 1;
}

/** Upcoming load for the calendar view: occurrences per day inside a window. */
export function occurrenceMap(tasks: Task[], from: number, to: number): Map<string, Task[]> {
  const map = new Map<string, Task[]>();
  for (const task of tasks) {
    if (task.deleted || task.status === 'done') continue;
    if (!task.due) continue;
    const occurrences = task.recurrence ? expandOccurrences(task, from, to) : task.due.at >= from && task.due.at <= to ? [task.due.at] : [];
    for (const at of occurrences) {
      const key = dayKey(at);
      const list = map.get(key) ?? [];
      list.push({ ...task, due: { ...task.due, at } });
      map.set(key, list);
    }
  }
  for (const list of map.values()) list.sort((a, b) => (a.due?.at ?? 0) - (b.due?.at ?? 0));
  return map;
}

/** YYYY-MM-DD（本地），和 completedDays 里的格式一致。 */
function dayKeyOf(at: number): string | null {
  if (!Number.isFinite(at)) return null;
  const date = new Date(at);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

/**
 * Task row.
 *
 * Deliberately quiet: a thin priority bar, one line of meta, and a square check on
 * the right. Desktop tasks are **click only** — there is no swipe layer, no
 * drag-to-complete, nothing that can be triggered by accident while moving the
 * pointer across the list. Actions are buttons you aim at.
 *
 * Completion and deletion animate: the row sinks and fades for 180 ms before the
 * store is told, so the list does not jump. The check itself is a rounded square
 * that fills black and pops in with the check mark.
 */

import { useEffect, useRef, useState } from 'react';
import { AlertTriangle, Bell, Check, Clock, ListTree, Pencil, Tag, Trash2 } from 'lucide-react';
import { resolveLocale } from '../i18n';
import { useT } from '../i18n/useT';
import type { ResolvedLocale } from '../i18n';
import { formatMonthDay, formatTime, isSameDay, addDays, startOfDay } from '../core/time';
import type { Task } from '../core/types';
import { appStore, useApp } from '../state/store';

export function dueLabel(
  task: Task,
  locale: ResolvedLocale,
  t: ReturnType<typeof useT>,
  now = Date.now(),
): string | null {
  if (!task.due) return null;
  const due = task.due.at;
  const today = startOfDay(now);
  if (task.due.isAllDay) {
    if (isSameDay(due, today)) return t('task.due_today');
    if (isSameDay(due, addDays(today, 1))) return t('task.due_tomorrow');
    if (isSameDay(due, addDays(today, -1))) return t('task.due_yesterday');
    return formatMonthDay(due, locale);
  }
  const time = formatTime(due, locale);
  if (isSameDay(due, today)) return time;
  if (isSameDay(due, addDays(today, 1))) return `${t('task.due_tomorrow')} ${time}`;
  if (isSameDay(due, addDays(today, -1))) return `${t('task.due_yesterday')} ${time}`;
  return `${formatMonthDay(due, locale)} ${time}`;
}

/** YYYY-MM-DD（本地时区）。 */
function dayKeyOf(at: number): string {
  const date = new Date(at);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

/** 重复任务在这一天是否已经完成（完成记录在 completedDays 里）。 */
export function isDoneOn(task: Task, at: number): boolean {
  if (!task.recurrence) return task.status === 'done';
  return (task.completedDays ?? []).includes(dayKeyOf(at));
}

export function isOverdue(task: Task, now = Date.now()): boolean {
  if (task.status !== 'todo' || !task.due) return false;
  // 重复任务：那一次已经勾掉了，就不算逾期。
  if (isDoneOn(task, task.due.at)) return false;
  return task.due.at < now;
}

/** How long the exit animation runs before the store drops the row. */
const LEAVE_MS = 180;

export function TaskCard({
  task,
  selected,
  onOpen,
  showList,
}: {
  task: Task;
  selected?: boolean;
  onOpen: (id: string) => void;
  showList?: boolean;
}) {
  const t = useT();
  const locale = useApp((s) => s.locale);
  const lists = useApp((s) => s.lists);
  const now = useApp((s) => s.now);
  const list = lists.find((l) => l.id === task.listId);
  const listName = list ? (list.name.includes('.') ? t(list.name) : list.name) : null;
  // 重复任务的完成是按天记的：今天完成过就显示成已完成，但卡片不消失。
  const todayKey = (() => {
    const now = new Date();
    const pad = (n: number) => String(n).padStart(2, '0');
    return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
  })();
  // 重复任务有两个视角：
  //  · 列表里看「现在」——今天勾掉就算完成；
  //  · 日历里看「那一天」——那一刻的 due.at 就是那一天（occurrenceMap 已展开）。
  const completedDays = task.completedDays ?? [];
  const done =
    task.status === 'done' ||
    (Boolean(task.recurrence) &&
      (completedDays.includes(todayKey) ||
        (task.due != null && completedDays.includes(dayKeyOf(task.due.at)))));
  const overdue = isOverdue(task, now);
  const label = dueLabel(task, resolveLocale(locale), t, now);
  const doneSubtasks = task.subtasks.filter((s) => s.done).length;

  // 'complete' | 'delete' | null while the exit animation plays.
  const [leaving, setLeaving] = useState<'complete' | 'delete' | null>(null);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => () => {
    if (timer.current) clearTimeout(timer.current);
  }, []);

  function leave(kind: 'complete' | 'delete') {
    if (leaving) return;
    setLeaving(kind);
    timer.current = setTimeout(() => {
      if (kind === 'complete') void appStore.completeTask(task.id, !done);
      else void appStore.deleteTask(task.id);
    }, LEAVE_MS);
  }

  return (
    <div
      className="task"
      data-priority={task.priority}
      data-done={done}
      data-selected={selected ? 'true' : 'false'}
      data-leaving={leaving ?? 'false'}
      role="button"
      tabIndex={0}
      onClick={() => onOpen(task.id)}
      onKeyDown={(event) => {
        if (event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          onOpen(task.id);
        }
      }}
    >
      <span className="task__priority" aria-hidden />

      <div className="task__body">
        <div className="task__title">
          <span>{task.title || t('task.untitled')}</span>
        </div>
        <div className="task__meta">
          {label ? (
            <span>
              {overdue ? <AlertTriangle size={14} aria-hidden /> : <Clock size={14} aria-hidden />}
              {overdue ? `${t('task.overdue')} · ${label}` : label}
              {task.recurrence ? ` · ${t('task.recurrence.' + recurrenceKey(task.recurrence))}` : ''}
            </span>
          ) : null}
          {showList && listName ? <span>{listName}</span> : null}
          {task.tags.map((tag) => (
            <span className="tag" key={tag}>
              <Tag size={11} aria-hidden />
              {tag}
            </span>
          ))}
          {task.reminders.length > 0 ? (
            <span>
              <Bell size={14} aria-hidden />
              {task.reminders.length}
            </span>
          ) : null}
          {task.subtasks.length > 0 ? (
            <span>
              <ListTree size={14} aria-hidden />
              {t('task.detail.subtask_progress', { done: doneSubtasks, total: task.subtasks.length })}
            </span>
          ) : null}
        </div>
      </div>

      {/* 只在悬停/聚焦时出现：不悬停时整行是干净的一条。 */}
      <div className="task__actions" onClick={(event) => event.stopPropagation()}>
        <button
          type="button"
          className="task__action"
          aria-label={t('task.action.edit')}
          onClick={() => onOpen(task.id)}
        >
          <Pencil size={16} />
        </button>
        <button
          type="button"
          className="task__action task__action--danger"
          aria-label={t('task.action.delete')}
          onClick={() => leave('delete')}
        >
          <Trash2 size={16} />
        </button>
      </div>

      {/* 右侧的圆角方形对钩：点一下完成，打勾本身有弹性动画。 */}
      <button
        type="button"
        className="task__check"
        data-checked={done ? 'true' : 'false'}
        aria-label={done ? t('task.action.uncomplete') : t('task.action.complete')}
        aria-pressed={done}
        onClick={(event) => {
          event.stopPropagation();
          leave('complete');
        }}
      >
        <Check size={16} strokeWidth={3} />
      </button>
    </div>
  );
}

export function recurrenceKey(rrule: string): 'daily' | 'weekly' | 'monthly' | 'none' {
  const upper = rrule.toUpperCase();
  if (upper.includes('DAILY')) return 'daily';
  if (upper.includes('WEEKLY')) return 'weekly';
  if (upper.includes('MONTHLY')) return 'monthly';
  return 'none';
}

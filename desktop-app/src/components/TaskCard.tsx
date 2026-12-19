/**
 * Task row.
 *
 * Deliberately quiet: a small priority dot, one line of meta, and a square check
 * on the left. Desktop tasks are **click only** — there is no swipe layer, no
 * drag-to-complete, nothing that can be triggered by accident while moving the
 * pointer across the list. Actions are buttons you aim at.
 *
 * Completion and deletion animate: the check first pops in, then the row sinks
 * and fades before the store is told, so the list does not jump.
 */

import { useEffect, useRef, useState } from 'react';
import { AlertTriangle, Bell, Check, Clock, ListTree, Pencil, Tag, Trash2 } from 'lucide-react';
import { resolveLocale } from '../i18n';
import { useT } from '../i18n/useT';
import type { ResolvedLocale } from '../i18n';
import { formatMonthDay, formatTime, hasDayNote, isSameDay, addDays, startOfDay } from '../core/time';
import { isSkippedOn, needsDeleteScopeChoice } from '../core/delete';
import { DeleteTaskDialog } from './DeleteTaskDialog';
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

/**
 * 重复任务在 `at` 那一天的**那一次**是否已经完成。
 *
 * 一次性任务没有「哪一天」的概念，仍然只看 status；重复任务必须按天查
 * completedDays —— 用全局 status 判断正是「勾一天、往后全勾上」的来源。
 *
 * `completedDays` 里两种写法并存：桌面写 `YYYY-MM-DD`，手机写
 * `YYYY-MM-DDTHH:mm`（见 `core/time.ts` 的 `noteDayKey`），所以按日期前缀比，
 * 不能整串 `===`——否则手机勾掉的那一天在桌面上永远是没做。
 */
export function isDoneOn(task: Task, at: number): boolean {
  if (!task.recurrence) return task.status === 'done';
  return hasDayNote(task.completedDays, at);
}

/**
 * 逾期判断。
 *
 * 列表里的重复任务代表「今天这一次」，所以不传 `dayAt` 时按今天查；
 * 日历里传那一天的 `dayAt`，就只有那一天没做才标逾期。
 */
export function isOverdue(task: Task, now = Date.now(), dayAt?: number): boolean {
  if (task.status !== 'todo' || !task.due) return false;
  // 那一次已经勾掉了，就不算逾期。
  if (isDoneOn(task, dayAt ?? now)) return false;
  // 这一天被单独跳过（删除了「这一次」）：它不该再冒出来标红。
  if (isSkippedOn(task, dayAt ?? now)) return false;
  return task.due.at < now;
}

/** How long the exit animation runs before the store drops the row. */
const LEAVE_MS = 180;

export function TaskCard({
  task,
  selected,
  onOpen,
  showList,
  /** 卡片代表哪一天：日历传那一天，已完成列表传完成日；不传就是今天。 */
  dayAt,
}: {
  task: Task;
  selected?: boolean;
  /** 打开详情：带上这张卡代表的那一天，编辑面板里的「只删这一次」才落在同一天。 */
  onOpen: (id: string, dayAt?: number) => void;
  showList?: boolean;
  dayAt?: number;
}) {
  const t = useT();
  const locale = useApp((s) => s.locale);
  const lists = useApp((s) => s.lists);
  const now = useApp((s) => s.now);
  const list = lists.find((l) => l.id === task.listId);
  const listName = list ? (list.name.includes('.') ? t(list.name) : list.name) : null;
  // 重复任务的两个视角：
  //  · 列表里看「现在」——按今天这个 key 判断；
  //  · 日历里看「那一天」——按那天这个 key 判断（occurrenceMap 已展开）。
  // 绝不能拿「今天」去判断日历上的每一天，否则勾今天会把往后全部标成完成。
  const done = isDoneOn(task, dayAt ?? now);
  const overdue = isOverdue(task, now, dayAt);
  const label = dueLabel(task, resolveLocale(locale), t, now);
  const doneSubtasks = task.subtasks.filter((s) => s.done).length;

  // 'complete' | 'delete' | null while the exit animation plays.
  const [leaving, setLeaving] = useState<'completing' | 'complete' | 'delete' | null>(null);
  /** 重复任务的删除要先问「只删这一次 / 删整串」。 */
  const [askDelete, setAskDelete] = useState(false);
  const timers = useRef<Array<ReturnType<typeof setTimeout>>>([]);
  const later = (ms: number, run: () => void) => {
    const id = setTimeout(run, ms);
    timers.current.push(id);
  };
  useEffect(() => () => {
    for (const id of timers.current) clearTimeout(id);
    timers.current = [];
  }, []);

  function leave(kind: 'complete' | 'delete') {
    if (leaving) return;
    if (kind === 'complete') {
      // 先让勾选框把勾画出来、弹一下，再退场；用户能看清「完成了」，
      // 不会觉得卡片是被点击直接抹掉的。
      setLeaving('completing');
      later(220, () => {
        setLeaving('complete');
        later(LEAVE_MS, () => void appStore.completeTask(task.id, !done, dayAt));
        // 重复任务 / 列表仍保留这张卡时，把退场状态收回来。
        later(520, () => setLeaving(null));
      });
    } else {
      setLeaving('delete');
      later(LEAVE_MS, () => void appStore.deleteTask(task.id));
    }
  }

  /** 删除按钮：重复任务先弹二选一，一次性任务照旧直接删。 */
  function requestDelete(): void {
    if (needsDeleteScopeChoice(task)) setAskDelete(true);
    else leave('delete');
  }

  const showMore =
    (showList && Boolean(listName)) ||
    task.tags.length > 0 ||
    task.reminders.length > 0 ||
    task.subtasks.length > 0;

  return (
    <>
      <div
        className="task"
        data-priority={task.priority}
        data-done={done}
        data-selected={selected ? 'true' : 'false'}
        data-leaving={leaving ?? 'false'}
        role="button"
        tabIndex={0}
        onClick={() => onOpen(task.id, dayAt)}
        onKeyDown={(event) => {
          if (event.key === 'Enter' || event.key === ' ') {
            event.preventDefault();
            onOpen(task.id, dayAt);
          }
        }}
      >
        {/* 左侧的圆角方形对钩：点一下完成，打勾本身有弹性动画。 */}
        <button
          type="button"
          className="task__check"
          data-checked={done || leaving === 'completing' || leaving === 'complete' ? 'true' : 'false'}
          aria-label={done ? t('task.action.uncomplete') : t('task.action.complete')}
          aria-pressed={done || leaving === 'completing' || leaving === 'complete'}
          onClick={(event) => {
            event.stopPropagation();
            leave('complete');
          }}
        >
          <Check size={16} strokeWidth={3} />
        </button>

        <div className="task__body">
          <div className="task__title">
            {task.priority !== 'none' ? <i className="task__dot" aria-hidden /> : null}
            <span>{task.title || t('task.untitled')}</span>
          </div>
          {/*
            元信息分两组：主信息（逾期 / 时间 / 重复）永远先保住，其余（清单、
            标签、铃铛、子任务）放在一个可裁的组里。窄容器下后者从右往左被裁掉，
            而不是把这一行挤成两行、把右侧的勾选框顶出去。
          */}
          <div className="task__meta">
            {label ? (
              <span className="task__meta__primary">
                {overdue ? <AlertTriangle size={14} aria-hidden /> : <Clock size={14} aria-hidden />}
                {overdue ? `${t('task.overdue')} · ${label}` : label}
                {task.recurrence ? ` · ${t('task.recurrence.' + recurrenceKey(task.recurrence))}` : ''}
              </span>
            ) : null}
            {showMore ? (
              <span className="task__meta__more">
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
            onClick={() => onOpen(task.id, dayAt)}
          >
            <Pencil size={16} />
          </button>
          <button
            type="button"
            className="task__action task__action--danger"
            aria-label={t('task.action.delete')}
            onClick={requestDelete}
          >
            <Trash2 size={16} />
          </button>
        </div>

      </div>

      {/* 弹窗必须放在卡片外面：卡片有 overflow: hidden，放里面会被裁掉。 */}
      {askDelete ? (
        <DeleteTaskDialog task={task} dayAt={dayAt} onClose={() => setAskDelete(false)} />
      ) : null}
    </>
  );
}

export function recurrenceKey(rrule: string): 'daily' | 'weekly' | 'monthly' | 'yearly' | 'none' {
  const upper = rrule.toUpperCase();
  if (upper.includes('DAILY')) return 'daily';
  if (upper.includes('WEEKLY')) return 'weekly';
  if (upper.includes('MONTHLY')) return 'monthly';
  if (upper.includes('YEARLY')) return 'yearly';
  return 'none';
}

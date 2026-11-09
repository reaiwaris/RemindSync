/**
 * Today and Lists views.
 *
 * Both render the same sectioned task list: overdue first (most recent first),
 * then today, then upcoming, with completed items collapsed behind a toggle.
 */

import { useMemo } from 'react';
import { CalendarCheck, CheckCircle, Plus } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { TaskCard, isDoneOn } from '../components/TaskCard';
import { Button, EmptyState } from '../components/primitives';
import { QuickAdd } from '../components/QuickAdd';
import { addDays, noteDayKey, startOfDay } from '../core/time';
import { expandOccurrences, sortTasks } from '../core/crdt';
import { isSkippedOn } from '../core/delete';
import type { Task } from '../core/types';

export interface TaskWindows {
  overdue: Task[];
  today: Task[];
  next3: Task[];
  next7: Task[];
  next15: Task[];
  completed: Task[];
}

const DAY_MS = 24 * 60 * 60 * 1000;

/** 把卡片代表的「那一天」写回 due.at：显示、勾选、删「这一次」都落在那天。 */
function asOccurrence(task: Task, at: number): Task {
  return { ...task, due: { ...(task.due as NonNullable<Task['due']>), at } };
}

/** 两个本地日零点差几天（用日期算，避开夏令时的 23/25 小时）。 */
function dayGap(start: number, at: number): number {
  return Math.round((startOfDay(at) - start) / DAY_MS);
}

/**
 * 重复任务按**发生的那一天**进组。
 *
 * 以前这里拿 `task.due.at`（建任务时第一次的日期）去分组，于是：
 *  - 「每天」的任务第二天还在用第一天的时刻，永远落在「逾期」，七天后直接掉出
 *    所有分组——日历上天天有，今日/清单里却没有；
 *  - 今天勾掉后又把整条任务塞进 `completed`，而今日/清单两页根本不渲染这一组，
 *    于是「今天完成 → 明天那次不出现」。
 *
 * 现在和日历走同一套展开（`expandOccurrences`，`skippedDays` 也在里面过滤）：
 *  - 今天这一次进「今天」，**已完成也留着**（勾选状态可见）；
 *  - 之前漏掉的那一次（最近的一次）进「逾期」，更早的算历史；
 *  - 未来最近的那一次按它落在哪一天进「近三日 / 近七日 / 近十五日」。
 */
function placeRecurring(
  task: Task,
  start: number,
  in15: number,
  windows: Pick<TaskWindows, 'overdue' | 'today' | 'next3' | 'next7' | 'next15'>,
): void {
  const occurrences = expandOccurrences(task, addDays(start, -7), in15);
  let todayAt: number | null = null;
  let futureAt: number | null = null;
  let missedAt: number | null = null;
  for (const at of occurrences) {
    const gap = dayGap(start, at);
    if (gap < 0) {
      // 之前漏掉的几次里只留最近一次：一条「每天」不该在逾期里堆七行。
      if (missedAt === null || at > missedAt) missedAt = at;
    } else if (gap === 0) {
      todayAt = at;
    } else if (gap <= 14 && futureAt === null) {
      futureAt = at;
    }
  }
  if (todayAt !== null) windows.today.push(asOccurrence(task, todayAt));
  // 最近漏掉的那一次如果已经勾掉了，它就是**完成记录**、不是逾期：
  // 按那一天判断（`completedDays` 里桌面写纯日期、手机写带时刻），
  // 不能拿今天或 due.at 去查，也不能往前再补一条更早的。
  if (missedAt !== null && !isDoneOn(task, missedAt)) windows.overdue.push(asOccurrence(task, missedAt));
  if (futureAt !== null) {
    const gap = dayGap(start, futureAt);
    if (gap <= 2) windows.next3.push(asOccurrence(task, futureAt));
    else if (gap <= 6) windows.next7.push(asOccurrence(task, futureAt));
    else if (gap <= 14) windows.next15.push(asOccurrence(task, futureAt));
  }
}

/**
 * 「今日 / 清单」两页的分段。
 *
 * 抽成纯函数是为了能测：只有把 `now` 传进来，才能验证「删了今天这一次，
 * 今天不显示、明天仍然显示」——不然测试只能等系统时钟走到明天。
 */
export function groupTaskWindows(tasks: Task[], now: number, weekStartMonday: boolean): TaskWindows {
  const alive = tasks.filter((t) => !t.deleted);
  const start = startOfDay(now);
  const todayEnd = addDays(start, 1);
  const in3 = addDays(start, 3);
  const in7 = addDays(start, 7);
  const in15 = addDays(start, 15);
  const overdue: Task[] = [];
  const today: Task[] = [];
  const next3: Task[] = [];
  const next7: Task[] = [];
  const next15: Task[] = [];
  const completed: Task[] = [];
  for (const task of alive) {
    if (!task.due) continue;
    if (task.recurrence) {
      // 旧数据里整串被标成 done 的重复任务：仍然当作「已完成」处理。
      if (task.status === 'done') {
        completed.push(task);
        continue;
      }
      placeRecurring(task, start, in15, { overdue, today, next3, next7, next15 });
      continue;
    }
    // 一次性任务的口径完全不变（逾期按时刻算）。
    // 「只删这一次」：那一天被跳过，当天就不该出现在今日/清单里。
    // 只影响这一天——明天再算时它自然又回到列表上（重复规则没动过）。
    if (isSkippedOn(task, now)) continue;
    if (task.status === 'done') {
      completed.push(task);
      continue;
    }
    // 逾期按**时刻**算：今天 21:25 的任务，22:00 看它就已经逾期，
    // 不能因为还属于「今天」就藏进今日段——清单页没有今日段，它会整条消失。
    // 更早的历史（超过七天）不再堆上来。
    const at = task.due.at;
    if (at < now) {
      if (at >= addDays(start, -7)) overdue.push(task);
    } else if (at < todayEnd) today.push(task);
    else if (at < in3) next3.push(task);
    else if (at < in7) next7.push(task);
    else if (at < in15) next15.push(task);
  }
  const sort = (list: Task[]) => sortTasks(list, weekStartMonday);
  return {
    overdue: sort(overdue),
    today: sort(today),
    next3: sort(next3),
    next7: sort(next7),
    next15: sort(next15),
    completed: sort(completed),
  };
}

function useWindows(): TaskWindows {
  const tasks = useApp((s) => s.tasks);
  const weekStartMonday = useApp((s) => s.weekStartMonday);
  return useMemo(() => groupTaskWindows(tasks, Date.now(), weekStartMonday), [tasks, weekStartMonday]);
}

function Section({
  title,
  tasks,
  onOpen,
  showList,
  dayAtFor,
}: {
  title: string;
  tasks: Task[];
  /** 打开详情时带上这一行代表的那一天：勾选 / 删「这一次」都只动那天。 */
  onOpen: (id: string, dayAt?: number) => void;
  showList?: boolean;
  /** 已完成列表按天展开，同一任务会有多行：每行要知道自己代表哪一天。 */
  dayAtFor?: (task: Task) => number | undefined;
}) {
  if (tasks.length === 0) return null;
  return (
    <section className="section">
      <div className="section__head">
        <span>{title}</span>
        <span className="dim">{tasks.length}</span>
      </div>
      <div className="list-panel">
        <div className="tasklist stagger">
          {tasks.map((task) => {
            // 重复任务的每一行代表展开后的那一次；一次性任务就是它自己的日期。
            const dayAt = dayAtFor?.(task) ?? task.due?.at;
            return (
              <TaskCard
                // 重复任务同一天只出现一次，但不同天会出现多行，key 要带上那一天。
                key={`${task.id}:${task.completedAt ?? task.due?.at ?? ''}`}
                task={task}
                selected={false}
                onOpen={(id) => onOpen(id, dayAt)}
                showList={showList}
                dayAt={dayAt}
              />
            );
          })}
        </div>
      </div>
    </section>
  );
}


export function TodayView() {
  const t = useT();
  const groups = useWindows();
  const openEditor = (id: string, dayAt?: number) => appStore.setEditingTask(id, dayAt ?? null);
  const activeListId = useApp((s) => s.activeListId);

  const openCount =
    groups.overdue.length + groups.today.length + groups.next3.length;

  return (
    <div className="content__inner">
      <div style={{ marginBottom: 'var(--space-5)' }}>
        <QuickAdd listId={activeListId} autoFocus={false} />
      </div>

      {openCount === 0 && groups.completed.length === 0 ? (
        <EmptyState
          icon={<CalendarCheck size={48} strokeWidth={1.5} />}
          title={t('task.empty.title')}
          subtitle={t('task.empty.subtitle')}
          action={
            <Button variant="primary" onClick={() => appStore.setQuickAdd(true)}>
              <Plus size={16} />
              {t('task.empty.action')}
            </Button>
          }
        />
      ) : null}

      {/* 这一页只回答「今天还剩什么」：逾期 → 今日 → 已完成。
          近三日 / 更远的事留给日历页，否则今天的清单会被未来的事冲淡。 */}
      <Section title={t('today.overdue')} tasks={groups.overdue} onOpen={openEditor} />
      <Section title={t('today.today')} tasks={groups.today} onOpen={openEditor} />
      <Section title={t('today.next_three_days')} tasks={groups.next3} onOpen={openEditor} />
      <Section title={t('today.next_seven_days')} tasks={groups.next7} onOpen={openEditor} />
      {/* 这一页不放已完成：完成的事有自己的入口，天天挂在下面只会把今天的事推走。 */}
    </div>
  );
}

export function ListsView() {
  const t = useT();
  const openEditor = (id: string, dayAt?: number) => appStore.setEditingTask(id, dayAt ?? null);
  const windows = useWindows();

  const total =
    windows.overdue.length +
    windows.next3.length +
    windows.next7.length +
    windows.next15.length;

  return (
    <div className="content__inner">
      {/* 这一页只有三段任务：近七天逾期 → 近三日 → 近七日。
          搜索和标签筛选都在「搜索」页，这里不再放第二个输入框。 */}
      {/* 和下面的数据留 10px。 */}
      <div style={{ marginBottom: 10 }}>
        <QuickAdd />
      </div>

      {total === 0 && windows.completed.length === 0 ? (
        <EmptyState
          icon={<CheckCircle size={48} strokeWidth={1.5} />}
          title={t('task.empty.title')}
          subtitle={t('task.empty.subtitle')}
        />
      ) : null}

      <Section title={t('today.overdue')} tasks={windows.overdue} onOpen={openEditor} />
      <Section title={t('today.next_three_days')} tasks={windows.next3} onOpen={openEditor} />
      <Section title={t('today.next_seven_days')} tasks={windows.next7} onOpen={openEditor} />
      <Section title={t('today.next_fifteen_days')} tasks={windows.next15} onOpen={openEditor} />
    </div>
  );
}

/**
 * 已完成：最近做完的事，按「今天 / 近七日 / 更早」分组。
 *
 * 以前它折在「清单」页最下面、还要点一下才展开；现在它是顶部那排图标里的
 * 一个入口，和今日、清单平级。
 */
export function CompletedView() {
  const t = useT();
  const tasks = useApp((s) => s.tasks);
  const weekStartMonday = useApp((s) => s.weekStartMonday);
  const openEditor = (id: string, dayAt?: number) => appStore.setEditingTask(id, dayAt ?? null);

  const groups = useMemo(() => {
    // 完成记录有两个来源：一次性任务的 status/completedAt，以及重复任务的
    // completedDays（某一天完成了）。后者按天展开成一条已完成记录。
    const done: Task[] = [];
    for (const task of tasks) {
      if (task.deleted) continue;
      if (!task.recurrence) {
        if (task.status === 'done') done.push(task);
        continue;
      }
      // 重复任务按天出现：completedDays 里每个 key 一条记录，同一天只会有一条。
      // key 有两种写法（桌面 `YYYY-MM-DD`、手机 `YYYY-MM-DDTHH:mm`），先归一成
      // 日期再排重，否则手机勾的那一天会解析失败、从「已完成」里整条消失。
      const seen = new Set<string>();
      for (const note of task.completedDays ?? []) {
        const day = noteDayKey(note);
        if (!day || seen.has(day)) continue;
        seen.add(day);
        const at = Date.parse(`${day}T12:00:00`);
        if (Number.isNaN(at)) continue;
        // 这一行代表「完成的那一天」：日期也换成那一天，否则卡片会显示建任务
        // 那天的日期（11月6日），和「今天完成」的列表对不上。
        const due = task.due ? { ...task.due, at } : null;
        done.push({ ...task, due, status: 'done', completedAt: at });
      }
    }
    const start = startOfDay(Date.now());
    const weekAgo = addDays(start, -7);
    const today: Task[] = [];
    const week: Task[] = [];
    const older: Task[] = [];
    for (const task of done) {
      const at = task.completedAt ?? task.due?.at ?? 0;
      if (at >= start) today.push(task);
      else if (at >= weekAgo) week.push(task);
      else older.push(task);
    }
    return {
      today: sortTasks(today, weekStartMonday),
      week: sortTasks(week, weekStartMonday),
      older: sortTasks(older, weekStartMonday),
    };
  }, [tasks, weekStartMonday]);

  const total = groups.today.length + groups.week.length + groups.older.length;
  // 重复任务的每一行代表 completedDays 里的那一天；一次性任务没有「哪一天」。
  const dayAtFor = (task: Task): number | undefined =>
    task.recurrence ? (task.completedAt ?? undefined) : undefined;

  return (
    <div className="content__inner">
      {total === 0 ? (
        <EmptyState
          icon={<CheckCircle size={48} strokeWidth={1.5} />}
          title={t('today.completed')}
          subtitle={t('task.empty.subtitle')}
        />
      ) : null}
      <Section title={t('today.today')} tasks={groups.today} onOpen={openEditor} showList dayAtFor={dayAtFor} />
      <Section title={t('today.next_seven_days')} tasks={groups.week} onOpen={openEditor} showList dayAtFor={dayAtFor} />
      <Section title={t('list.all')} tasks={groups.older.slice(0, 200)} onOpen={openEditor} showList dayAtFor={dayAtFor} />
    </div>
  );
}

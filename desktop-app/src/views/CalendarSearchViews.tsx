/**
 * Calendar and search.
 *
 * Calendar v2:
 *  - month grid with today as a filled pill, muted neighbouring months, at most
 *    three chips per day plus "+N", and a hover "+" that creates a task on that
 *    day directly;
 *  - week and day views as a real time grid: 24 hour rows, events positioned by
 *    their due time, all-day work marked in the header;
 *  - one shared toolbar, so switching modes keeps the anchor date.
 *
 * Everything is still monochrome: the priority is a bar, "done" is a
 * strike-through, "today" is contrast — never colour.
 */

import { useMemo, useState } from 'react';
import { CalendarDays, ChevronLeft, ChevronRight, Plus, Search as SearchIcon } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { occurrenceMap } from '../core/stats';
import type { Priority } from '../core/types';
import {
  addDays,
  addMonths,
  dayKey,
  formatMonth,
  formatMonthDay,
  formatTime,
  isSameDay,
  monthMatrix,
  startOfDay,
  startOfMonth,
} from '../core/time';
import { TaskEditor } from '../components/TaskEditor';
import { TaskCard } from '../components/TaskCard';
import { Button, EmptyState } from '../components/primitives';


export function CalendarView() {
  const t = useT();
  const tasks = useApp((s) => s.tasks);
  const weekStartMonday = useApp((s) => s.weekStartMonday);
  const locale = useApp((s) => s.locale);
  const editingTaskId = useApp((s) => s.editingTaskId);
  const [anchor, setAnchor] = useState(() => startOfDay(Date.now()));
  const [selected, setSelected] = useState(() => startOfDay(Date.now()));

  const weekdayKeys = useMemo(() => {
    const base = weekStartMonday
      ? ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']
      : ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
    return base.map((key) => t(`calendar.weekday.${key}`));
  }, [t, weekStartMonday]);

  const days = useMemo(() => monthMatrix(anchor, weekStartMonday).flat(), [anchor, weekStartMonday]);
  const from = days[0];
  const to = addDays(days[days.length - 1], 1);
  const events = useMemo(() => occurrenceMap(tasks, from, to), [tasks, from, to]);
  const openEditor = (id: string) => appStore.setEditingTask(id);

  const step = (direction: number) => setAnchor(addMonths(anchor, direction));

  /** Create a task on the selected day and open the editor on it. */
  const addAt = async (at: number, isAllDay: boolean) => {
    const id = await appStore.addTask({
      title: t('task.untitled'),
      listId: appStore.getState().activeListId,
      due: { at, isAllDay, tz: null },
    });
    appStore.setEditingTask(id);
  };

  const monthStart = startOfMonth(anchor);
  const selectedEvents = (events.get(dayKey(selected)) ?? []).filter((task) => !task.deleted);
  const title = formatMonth(monthStart, locale);

  return (
    <div className="content__inner content--wide">
      <div className="cal cal--split">
        <div className="cal__main">
          <div className="cal__toolbar">
            <button type="button" className="iconbtn" aria-label={t('common.back')} onClick={() => step(-1)}>
              <ChevronLeft size={20} />
            </button>
            <span className="cal__title">{title}</span>
            <button type="button" className="iconbtn" aria-label={t('onboarding.next')} onClick={() => step(1)}>
              <ChevronRight size={20} />
            </button>
            <Button
              small
              variant="text"
              onClick={() => {
                const today = startOfDay(Date.now());
                setAnchor(today);
                setSelected(today);
              }}
            >
              {t('calendar.today')}
            </Button>
            <div className="topbar__spacer" />
          </div>

          <div className="cal__weekdays">
            {weekdayKeys.map((label) => (
              <div key={label}>{label}</div>
            ))}
          </div>
          <div className="cal__grid">
            {days.map((day) => {
              const dayEvents = events.get(dayKey(day)) ?? [];
              const dayPriority: Priority | null = dayEvents.some((task) => task.priority === 'high')
                ? 'high'
                : dayEvents.some((task) => task.priority === 'medium')
                  ? 'medium'
                  : dayEvents.length > 0
                    ? 'low'
                    : null;
              return (
                <div
                  key={day}
                  className="cal__day"
                  data-outside={!isSameDay(startOfMonth(day), monthStart)}
                  data-today={isSameDay(day, Date.now())}
                  data-selected={isSameDay(day, selected)}
                  data-priority={dayPriority ?? undefined}
                  role="button"
                  tabIndex={0}
                  onClick={() => setSelected(day)}
                  onKeyDown={(event) => {
                    if (event.key === 'Enter') setSelected(day);
                  }}
                >
                  <div className="row row--between">
                    <span className="cal__daynum">{new Date(day).getDate()}</span>
                  </div>
                  {dayEvents.slice(0, 3).map((task, index) => (
                    <span
                      className="cal__chip"
                      key={`${task.id}-${index}`}
                      data-priority={task.priority}
                      data-done={task.status === 'done'}
                      onClick={(event) => {
                        // 点格子里的条目也只是选中这一天：详情在右边列表里点开，
                        // 免得在月历上误触就跳进编辑。
                        event.stopPropagation();
                        setSelected(day);
                      }}
                    >
                      {task.due?.isAllDay ? t('calendar.all_day') : formatTime(task.due?.at ?? day, locale)} {task.title}
                    </span>
                  ))}
                  {dayEvents.length > 3 ? <span className="cal__more">{t('calendar.more', { count: dayEvents.length - 3 })}</span> : null}
                </div>
              );
            })}
          </div>
        </div>

        {/* 右栏：选中那天的清单，或者正在编辑的那张表单——都在这里，不再弹窗。 */}
        <aside className="cal__side">
          {editingTaskId ? (
            <TaskEditor inline />
          ) : (
            <>
              <div className="cal__sidehead">
                <div className="stack" style={{ gap: 2 }}>
                  <span className="cal__sidedate">{formatMonthDay(selected, locale)}</span>
                  <span className="dim" style={{ fontSize: 'var(--fs-caption)' }}>
                    {t('calendar.event_count', { count: selectedEvents.length })}
                  </span>
                </div>
                <div className="topbar__spacer" />
                <Button small onClick={() => void addAt(selected, true)}>
                  <Plus size={14} />
                  {t('task.new')}
                </Button>
              </div>

              {selectedEvents.length === 0 ? (
                <EmptyState icon={<CalendarDays size={36} strokeWidth={1.5} />} title={t('calendar.empty')} />
              ) : (
                <div className="tasklist">
                  {selectedEvents.map((task) => (
                    <TaskCard key={task.id} task={task} onOpen={openEditor} showList />
                  ))}
                </div>
              )}
            </>
          )}
        </aside>
      </div>
    </div>
  );
}

export function SearchView() {
  const t = useT();
  const tasks = useApp((s) => s.tasks);
  const [query, setQuery] = useState('');
  const [status, setStatus] = useState<'any' | 'todo' | 'done'>('any');
  const [tag, setTag] = useState<string>('any');

  const allTags = useMemo(() => [...new Set(tasks.filter((x) => !x.deleted).flatMap((x) => x.tags))].sort(), [tasks]);

  const results = useMemo(() => {
    const needle = query.trim().toLowerCase();
    return tasks.filter((task) => {
      if (task.deleted) return false;
      // 重复任务「今天勾掉的那一次」也算已完成，筛选时口径要和卡片一致。
      const doneNow =
        task.status === 'done' ||
        (Boolean(task.recurrence) &&
          (task.completedDays ?? []).includes(todayKey()));
      if (status === 'todo' && doneNow) return false;
      if (status === 'done' && !doneNow) return false;
      if (tag !== 'any' && !task.tags.includes(tag)) return false;
      if (!needle) return true;
      // Local full-text-ish search: title, notes, tags, subtasks.
      return (
        task.title.toLowerCase().includes(needle) ||
        task.notes.toLowerCase().includes(needle) ||
        task.tags.some((x) => x.toLowerCase().includes(needle)) ||
        task.subtasks.some((s) => s.title.toLowerCase().includes(needle))
      );
    });
  }, [tasks, query, status, tag]);

  const filtersActive = status !== 'any' || tag !== 'any' || query.trim().length > 0;

  return (
    <div className="content__inner">
      <div className="quickadd" style={{ marginBottom: 'var(--space-3)' }}>
        <SearchIcon size={18} aria-hidden className="dim" />
        <input
          value={query}
          autoFocus
          placeholder={t('search.placeholder')}
          aria-label={t('search.placeholder')}
          onChange={(event) => setQuery(event.target.value)}
        />
      </div>

      {/* 筛选用胶囊，不再用系统下拉：原生 select 的弹出层样式和应用完全不搭。 */}
      <div className="row" style={{ flexWrap: 'wrap', gap: 'var(--space-2)', marginBottom: 'var(--space-4)' }}>
        {([
          ['any', t('search.filter.none')],
          ['todo', t('dashboard.status.todo')],
          ['done', t('dashboard.status.done')],
        ] as const).map(([value, label]) => (
          <button
            key={value}
            type="button"
            className="tag tag--button"
            aria-pressed={status === value}
            style={
              status === value
                ? { borderColor: 'var(--border-strong)', color: 'var(--text-primary)' }
                : undefined
            }
            onClick={() => setStatus(value)}
          >
            {label}
          </button>
        ))}
        <span style={{ width: 1, background: 'var(--border-default)', margin: '0 var(--space-1)' }} />
        <button
          type="button"
          className="tag tag--button"
          aria-pressed={tag === 'any'}
          style={tag === 'any' ? { borderColor: 'var(--border-strong)', color: 'var(--text-primary)' } : undefined}
          onClick={() => setTag('any')}
        >
          {t('search.filter.tag')} · {t('search.filter.none')}
        </button>
        {allTags.map((value) => (
          <button
            key={value}
            type="button"
            className="tag tag--button"
            aria-pressed={tag === value}
            style={tag === value ? { borderColor: 'var(--border-strong)', color: 'var(--text-primary)' } : undefined}
            onClick={() => setTag(value)}
          >
            {value}
          </button>
        ))}
        {filtersActive ? (
          <Button
            small
            variant="text"
            onClick={() => {
              setQuery('');
              setStatus('any');
              setTag('any');
            }}
          >
            {t('search.clear')}
          </Button>
        ) : null}
        <span className="dim" style={{ marginLeft: 'auto', fontSize: 'var(--fs-caption)' }}>
          {t('search.count', { count: results.length })}
        </span>
      </div>

      {results.length === 0 ? (
        <EmptyState icon={<SearchIcon size={44} strokeWidth={1.5} />} title={t('search.empty')} />
      ) : (
        <div className="list-panel">
          <div className="tasklist stagger">
            {results.slice(0, 100).map((task) => (
              <TaskCard key={task.id} task={task} onOpen={(id) => appStore.setEditingTask(id)} showList />
            ))}
          </div>
        </div>
      )}
    </div>
  );
}

/** 今天的 YYYY-MM-DD（本地时区）。 */
function todayKey(): string {
  const now = new Date();
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`;
}

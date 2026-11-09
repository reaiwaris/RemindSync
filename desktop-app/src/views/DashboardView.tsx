/**
 * Dashboard: the monochrome analytics view.
 *
 * Everything is computed from the local task set. The layout is a metric strip,
 * two chart rows and a GitHub-style completion calendar, so the answer to "how
 * am I doing" is visible before any interaction; the range switch and the metric
 * switch change what the trend line shows without a reload.
 *
 * Charts are lazy-loaded with this view (see App.tsx), so the chart library
 * never costs the first paint.
 */

import { useEffect, useMemo, useRef, useState } from 'react';
import { BarChart3, Download } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { computeDashboard } from '../core/stats';
import {
  Chart,
  completionTrendOption,
  heatmapOption,
  monoDark,
  monoLight,
  priorityRadarOption,
  statusPieOption,
  tagBarOption,
  tagCompletionOption,
  weekdayBarOption,
} from '../charts/MonoCharts';
import { Button, EmptyState, Segmented } from '../components/primitives';
import type { DashRange, Task } from '../core/types';
import { addDays, dayKey, formatDurationShort, formatNumber, hasDayNote, startOfDay } from '../core/time';

type Metric = 'completed' | 'created';

function RollingNumber({ value, decimals = 0 }: { value: number; decimals?: number }) {
  const locale = useApp((s) => s.locale);
  const [display, setDisplay] = useState(value);
  const fromRef = useRef(value);

  useEffect(() => {
    const from = fromRef.current;
    const start = performance.now();
    let frame = 0;
    const step = (now: number) => {
      const progress = Math.min(1, (now - start) / 600);
      const eased = 1 - (1 - progress) ** 3;
      setDisplay(from + (value - from) * eased);
      if (progress < 1) frame = requestAnimationFrame(step);
      else fromRef.current = value;
    };
    frame = requestAnimationFrame(step);
    return () => cancelAnimationFrame(frame);
  }, [value]);

  return <span>{formatNumber(display, locale, decimals)}</span>;
}

/**
 * Completion calendar: one column per week, GitHub style, pure DOM.
 *
 * The week count is derived from the available width so the grid always spans
 * the panel instead of leaving half of it empty; cells stay at 10px with a 2px
 * gutter (see .heatcal) to keep it dense and scannable.
 */
function CompletionCalendar({ tasks }: { tasks: Task[] }) {
  const t = useT();
  const weekStartMonday = useApp((s) => s.weekStartMonday);
  const ref = useRef<HTMLDivElement>(null);
  const [weeks, setWeeks] = useState(26);

  useEffect(() => {
    const element = ref.current;
    if (!element) return undefined;
    const CELL = 10;
    const GAP = 2;
    const measure = () => {
      const width = element.clientWidth;
      if (width <= 0) return;
      setWeeks(Math.max(12, Math.min(53, Math.floor((width + GAP) / (CELL + GAP)))));
    };
    measure();
    if (typeof ResizeObserver === 'undefined') return undefined;
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);

  const today = startOfDay(Date.now());
  const startOffset = weekStartMonday ? (new Date(today).getDay() === 0 ? -6 : 1 - new Date(today).getDay()) : -new Date(today).getDay();

  const counts = useMemo(() => {
    const map = new Map<string, number>();
    for (const task of tasks) {
      if (!task.completedAt || task.deleted) continue;
      const key = dayKey(task.completedAt);
      map.set(key, (map.get(key) ?? 0) + 1);
    }
    return map;
  }, [tasks]);

  const cells: Array<{ day: number; count: number }> = [];
  const first = addDays(today, startOffset - (weeks - 1) * 7);
  for (let i = 0; i < weeks * 7; i += 1) {
    const day = addDays(first, i);
    cells.push({ day, count: counts.get(dayKey(day)) ?? 0 });
  }
  const max = Math.max(1, ...cells.map((cell) => cell.count));

  return (
    <div ref={ref}>
      <div className="heatcal" role="img" aria-label={`${t('chart.streak_calendar')} · ${weeks}`}>
        {cells.map((cell) => (
          <span
            key={cell.day}
            className="heatcal__cell"
            title={`${dayKey(cell.day)} · ${cell.count}`}
            style={{
              background:
                cell.count === 0
                  ? undefined
                  : `color-mix(in srgb, var(--text-primary) ${Math.max(20, Math.round((cell.count / max) * 100))}%, var(--bg-active))`,
              outline: cell.day === today ? '1px solid var(--border-strong)' : undefined,
            }}
          />
        ))}
      </div>
      <div className="heatcal__legend">
        <span>{t('chart.less')}</span>
        {[0.2, 0.45, 0.7, 1].map((ratio) => (
          <span
            key={ratio}
            className="heatcal__cell"
            style={{ background: `color-mix(in srgb, var(--text-primary) ${Math.round(ratio * 100)}%, var(--bg-active))` }}
          />
        ))}
        <span>{t('chart.more')}</span>
      </div>
    </div>
  );
}

export function DashboardView() {
  const t = useT();
  const tasks = useApp((s) => s.tasks);
  const locale = useApp((s) => s.locale);
  const theme = useApp((s) => s.resolvedTheme);
  const weekStartMonday = useApp((s) => s.weekStartMonday);
  const [range, setRange] = useState<DashRange>('7d');
  const [metric, setMetric] = useState<Metric>('completed');
  const palette = theme === 'dark' ? monoDark : monoLight;

  const data = useMemo(() => computeDashboard(tasks, range, Date.now(), weekStartMonday), [tasks, range, weekStartMonday]);
  const alive = useMemo(() => tasks.filter((task) => !task.deleted), [tasks]);

  const weekdayLoad = useMemo(() => {
    const order = weekStartMonday ? [1, 2, 3, 4, 5, 6, 0] : [0, 1, 2, 3, 4, 5, 6];
    const labels = order.map((day) => t(`calendar.weekday.${['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'][day]}`));
    const counts = order.map(() => 0);
    for (const task of alive) {
      if (!task.due || task.status === 'done') continue;
      // 重复任务今天勾掉的那一次不再计入「这一天的负载」。
      // 完成记录可能是桌面的 `YYYY-MM-DD`，也可能是手机的 `YYYY-MM-DDTHH:mm`。
      if (task.recurrence && hasDayNote(task.completedDays, Date.now())) continue;
      const index = order.indexOf(new Date(task.due.at).getDay());
      if (index >= 0) counts[index] += 1;
    }
    return labels.map((label, index) => ({ label, count: counts[index] }));
  }, [alive, t, weekStartMonday]);

  const tagCompletion = useMemo(() => {
    const map = new Map<string, { done: number; open: number }>();
    for (const task of alive) {
      for (const tag of task.tags) {
        const entry = map.get(tag) ?? { done: 0, open: 0 };
        const doneNow =
          task.status === 'done' ||
          (Boolean(task.recurrence) && hasDayNote(task.completedDays, Date.now()));
        if (doneNow) entry.done += 1;
        else entry.open += 1;
        map.set(tag, entry);
      }
    }
    return [...map.entries()]
      .map(([tag, value]) => ({ tag, ...value }))
      .sort((a, b) => b.done + b.open - (a.done + a.open))
      .slice(0, 6);
  }, [alive]);

  // 「今天完成」既包括一次性任务的 completedAt，也包括重复任务按天记的完成
  // （手机把完成记成 `YYYY-MM-DDTHH:mm`，所以按日期比，不能整串比）。
  const nowMs = Date.now();
  const completedToday = alive.filter((task) => {
    if (task.completedAt && dayKey(task.completedAt) === dayKey(nowMs)) return true;
    return Boolean(task.recurrence) && hasDayNote(task.completedDays, nowMs);
  }).length;
  const weekDone = useMemo(() => {
    const weekStart = startOfDay(addDays(Date.now(), weekStartMonday ? -((new Date().getDay() + 6) % 7) : -new Date().getDay()));
    return alive.filter((task) => task.completedAt && task.completedAt >= weekStart).length;
  }, [alive, weekStartMonday]);

  const trendOption = useMemo(
    () =>
      completionTrendOption(data.completionTrend, palette, { completed: t('dashboard.completed_series'), created: t('dashboard.created_series') }, metric),
    [data.completionTrend, palette, t, metric],
  );
  const pieOption = useMemo(
    () =>
      statusPieOption(
        data.statusDistribution.filter((entry) => entry.count > 0).map((entry) => ({ name: t(`dashboard.status.${entry.key}`), value: entry.count })),
        palette,
      ),
    [data.statusDistribution, palette, t],
  );
  const tagOption = useMemo(() => tagBarOption(data.tagDistribution, palette), [data.tagDistribution, palette]);
  const heatOption = useMemo(() => {
    const labels = weekStartMonday ? ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'] : ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
    return heatmapOption(data.heatmap, labels.map((key) => t(`calendar.weekday.${key}`)), palette);
  }, [data.heatmap, palette, t, weekStartMonday]);
  const priorityOption = useMemo(
    () => priorityRadarOption(data.priorityDistribution.map((entry) => ({ key: t(`task.priority.${entry.key}`), count: entry.count })), palette),
    [data.priorityDistribution, palette, t],
  );
  const weekdayOption = useMemo(() => weekdayBarOption(weekdayLoad, palette), [weekdayLoad, palette]);
  const tagCompletionChart = useMemo(
    () => tagCompletionOption(tagCompletion, palette, { done: t('dashboard.status.done'), open: t('dashboard.status.todo') }),
    [tagCompletion, palette, t],
  );

  const metricTotal = useMemo(
    () => (metric === 'completed' ? data.completionTrend.reduce((sum, d) => sum + d.completed, 0) : data.completionTrend.reduce((sum, d) => sum + d.created, 0)),
    [data.completionTrend, metric],
  );
  const dailyAverage = data.completionTrend.length > 0 ? metricTotal / data.completionTrend.length : 0;

  const exportData = () => {
    const rows: string[] = ['section,key,value'];
    for (const point of data.completionTrend) rows.push(`trend,${point.date},${point.completed}/${point.created}`);
    for (const entry of data.statusDistribution) rows.push(`status,${entry.key},${entry.count}`);
    for (const entry of data.tagDistribution) rows.push(`tag,${entry.tag},${entry.count}`);
    for (const entry of tagCompletion) rows.push(`tag_completion,${entry.tag},${entry.done}/${entry.open}`);
    rows.push(`summary,completion_rate,${Math.round(data.completionRate * 100)}`);
    rows.push(`summary,streak_days,${data.streakDays}`);
    rows.push(`summary,avg_lead_minutes,${Math.round(data.avgLeadMinutes)}`);
    const blob = new Blob([rows.join('\n')], { type: 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = `remindsync-stats-${dayKey(Date.now())}.csv`;
    document.body.appendChild(anchor);
    anchor.click();
    anchor.remove();
    setTimeout(() => URL.revokeObjectURL(url), 4000);
    appStore.toast({ messageKey: 'chart.export_done' });
  };

  const hasData = alive.length > 0;

  return (
    <div className="content__inner content--wide">
      <div className="cal__toolbar" style={{ marginBottom: 'var(--space-4)' }}>
        <Segmented
          label={t('dashboard.title')}
          value={range}
          onChange={(next) => {
            setRange(next);
            appStore.setDashRange(next);
          }}
          options={[
            { value: '7d', label: t('dashboard.range.7d') },
            { value: '30d', label: t('dashboard.range.30d') },
            { value: 'all', label: t('dashboard.range.all') },
          ]}
        />
        <div className="metrictoggle">
          <Segmented
            label={t('chart.metric.completed')}
            value={metric}
            onChange={(next) => setMetric(next)}
            options={[
              { value: 'completed', label: t('chart.metric.completed') },
              { value: 'created', label: t('chart.metric.created') },
            ]}
          />
        </div>
        <div className="topbar__spacer" />
        <Button small variant="text" onClick={exportData}>
          <Download size={14} />
          {t('chart.export')}
        </Button>
      </div>

      {!hasData ? (
        <EmptyState icon={<BarChart3 size={48} strokeWidth={1.5} />} title={t('dashboard.empty')} />
      ) : (
        <>
          <div className="statgrid" style={{ marginBottom: 'var(--space-4)' }}>
            <div className="statcard" style={{ alignItems: 'center' }}>
              <div className="ring" style={{ ['--value' as string]: Math.round(data.completionRate * 100) }}>
                <div className="ring__inner">{Math.round(data.completionRate * 100)}%</div>
              </div>
              <span className="statcard__label">{t('stat.completion_rate')}</span>
            </div>
            <div className="statcard">
              <span className="statcard__value">
                <RollingNumber value={weekDone} />
              </span>
              <span className="statcard__label">{t('dashboard.completed_series')} · {t('calendar.week_load')}</span>
            </div>
            <div className="statcard">
              <span className="statcard__value">
                <RollingNumber value={completedToday} />
              </span>
              <span className="statcard__label">{t('common.today')}</span>
            </div>
            <div className="statcard">
              <span className="statcard__value">
                <RollingNumber value={data.streakDays} />
              </span>
              <span className="statcard__label">{t('stat.streak', { count: data.streakDays })}</span>
            </div>
            <div className="statcard">
              <span className="statcard__value">
                {data.avgLeadMinutes === 0 ? '—' : formatDurationShort(Math.abs(Math.round(data.avgLeadMinutes)) * 60, locale)}
              </span>
              <span className="statcard__label">{t('stat.avg_lead_label')}</span>
            </div>
            <div className="statcard">
              <span className="statcard__value">
                <RollingNumber value={data.totalTasks} />
              </span>
              <span className="statcard__label">{t('stat.total')}</span>
            </div>
          </div>

          <div className="grid2">
            <div className="panel">
              <h3 className="panel__title">
                {t('dashboard.completion_trend')} · {metric === 'completed' ? t('chart.metric.completed') : t('chart.metric.created')}
              </h3>
              <Chart option={trendOption} theme={palette} height={210} ariaLabel={t('dashboard.completion_trend')} />
              <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
                {t('chart.avg')} {formatNumber(dailyAverage, locale, 1)} · {t('dashboard.range.' + range)} · {metricTotal}
              </div>
            </div>

            <div className="panel">
              <h3 className="panel__title">{t('dashboard.status_distribution')}</h3>
              <div className="row" style={{ gap: 'var(--space-4)' }}>
                <div style={{ flex: 1 }}>
                  <Chart option={pieOption} theme={palette} height={190} ariaLabel={t('dashboard.status_distribution')} />
                </div>
                <div className="stack" style={{ minWidth: 120 }}>
                  {data.statusDistribution.map((entry) => (
                    <div className="row row--between" key={entry.key}>
                      <span className="muted" style={{ fontSize: 'var(--fs-caption)' }}>
                        {t(`dashboard.status.${entry.key}`)}
                      </span>
                      <strong>
                        <RollingNumber value={entry.count} />
                      </strong>
                    </div>
                  ))}
                </div>
              </div>
            </div>

            <div className="panel">
              <h3 className="panel__title">{t('chart.load_by_weekday')}</h3>
              <Chart option={weekdayOption} theme={palette} height={180} ariaLabel={t('chart.load_by_weekday')} />
            </div>

            <div className="panel">
              <h3 className="panel__title">{t('dashboard.by_tag')}</h3>
              {data.tagDistribution.length === 0 ? (
                <div className="dim" style={{ fontSize: 'var(--fs-caption)' }}>
                  {t('dashboard.empty')}
                </div>
              ) : (
                <Chart option={tagOption} theme={palette} height={Math.max(160, data.tagDistribution.length * 32)} ariaLabel={t('dashboard.by_tag')} />
              )}
            </div>

            <div className="panel">
              <h3 className="panel__title">{t('chart.tag_completion')}</h3>
              {tagCompletion.length === 0 ? (
                <div className="dim" style={{ fontSize: 'var(--fs-caption)' }}>
                  {t('dashboard.empty')}
                </div>
              ) : (
                <Chart option={tagCompletionChart} theme={palette} height={Math.max(170, tagCompletion.length * 32)} ariaLabel={t('chart.tag_completion')} />
              )}
            </div>

            <div className="panel">
              <h3 className="panel__title">{t('dashboard.priority')}</h3>
              <Chart option={priorityOption} theme={palette} height={170} ariaLabel={t('dashboard.priority')} />
            </div>
          </div>

          <div className="panel" style={{ marginTop: 'var(--space-4)' }}>
            <h3 className="panel__title">{t('dashboard.heatmap')}</h3>
            <Chart option={heatOption} theme={palette} height={190} ariaLabel={t('dashboard.heatmap')} />
          </div>

          <div className="panel" style={{ marginTop: 'var(--space-4)' }}>
            <h3 className="panel__title">{t('chart.streak_calendar')}</h3>
            <CompletionCalendar tasks={alive} />
          </div>
        </>
      )}
    </div>
  );
}


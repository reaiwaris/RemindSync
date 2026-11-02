/**
 * ECharts in strict monochrome (design doc §10.3).
 *
 * Only the pieces we use are imported, so the bundle stays reasonable. The theme
 * is applied via `setOption` on an existing instance, which keeps the theme
 * switch animation continuous instead of re-creating the chart.
 */

import { useEffect, useRef } from 'react';
import * as echarts from 'echarts/core';
import { BarChart, HeatmapChart, LineChart, PieChart } from 'echarts/charts';
import { GridComponent, LegendComponent, TooltipComponent, VisualMapComponent } from 'echarts/components';
import { CanvasRenderer } from 'echarts/renderers';
import type { EChartsCoreOption } from 'echarts/core';

echarts.use([LineChart, BarChart, PieChart, HeatmapChart, GridComponent, TooltipComponent, LegendComponent, VisualMapComponent, CanvasRenderer]);

export const monoLight = {
  color: ['#0A0A0A', '#666666', '#999999', '#D4D4D4', '#F5F5F5'],
  backgroundColor: 'transparent',
  textStyle: { color: '#0A0A0A', fontFamily: 'Inter, -apple-system, system-ui, sans-serif', fontSize: 12 },
  axisLine: '#E5E5E5',
  axisLabel: '#999999',
  splitLine: '#F5F5F5',
  tooltipBg: '#0A0A0A',
  tooltipFg: '#FFFFFF',
  legend: '#666666',
  heatLow: '#F5F5F5',
  heatHigh: '#0A0A0A',
};

export const monoDark = {
  ...monoLight,
  color: ['#F5F5F5', '#A0A0A0', '#666666', '#3A3A3A', '#1A1A1A'],
  textStyle: { ...monoLight.textStyle, color: '#F5F5F5' },
  axisLine: '#262626',
  axisLabel: '#666666',
  splitLine: '#1A1A1A',
  tooltipBg: '#F5F5F5',
  tooltipFg: '#0A0A0A',
  legend: '#A0A0A0',
  heatLow: '#1A1A1A',
  heatHigh: '#F5F5F5',
};

export type MonoTheme = typeof monoLight;

function baseOption(theme: MonoTheme): EChartsCoreOption {
  return {
    backgroundColor: 'transparent',
    // The palette must be set here, not only in the per-chart options: series
    // that do not specify their own colour would otherwise fall back to
    // ECharts' default rainbow, which breaks the monochrome rule.
    color: theme.color,
    textStyle: theme.textStyle,
    grid: { left: 4, right: 8, top: 24, bottom: 4, containLabel: true },
    tooltip: {
      backgroundColor: theme.tooltipBg,
      borderWidth: 0,
      textStyle: { color: theme.tooltipFg, fontSize: 12 },
      borderRadius: 8,
      padding: [8, 12],
      extraCssText: 'box-shadow: 0 4px 12px rgba(0,0,0,.15);',
    },
    legend: {
      textStyle: { color: theme.legend, fontSize: 12 },
      icon: 'circle',
      itemWidth: 8,
      itemHeight: 8,
      top: 0,
      right: 0,
    },
  };
}

export function Chart({
  option,
  theme,
  height = 200,
  ariaLabel,
}: {
  option: EChartsCoreOption;
  theme: MonoTheme;
  height?: number;
  ariaLabel: string;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const chartRef = useRef<echarts.ECharts | null>(null);

  useEffect(() => {
    if (!ref.current) return undefined;
    const chart = echarts.init(ref.current, undefined, { renderer: 'canvas' });
    chartRef.current = chart;
    const observer = new ResizeObserver(() => chart.resize());
    observer.observe(ref.current);
    return () => {
      observer.disconnect();
      chart.dispose();
      chartRef.current = null;
    };
  }, []);

  useEffect(() => {
    const chart = chartRef.current;
    if (!chart) return;
    chart.setOption({ ...baseOption(theme), ...option }, { notMerge: false, lazyUpdate: true });
  }, [option, theme]);

  return <div className="chart" style={{ height }} ref={ref} role="img" aria-label={ariaLabel} />;
}

/**
 * Trend line for one metric at a time.
 *
 * Drawing "completed" and "created" on a shared axis made the smaller series
 * collapse onto zero whenever a batch was created (27 created vs 1 completed).
 * The metric switch already exists, so the chart follows it and keeps a
 * readable scale.
 */
export function completionTrendOption(
  data: Array<{ date: string; completed: number; created: number }>,
  theme: MonoTheme,
  labels: { completed: string; created: string },
  metric: 'completed' | 'created' = 'completed',
): EChartsCoreOption {
  return {
    xAxis: {
      type: 'category',
      data: data.map((d) => d.date.slice(5)),
      axisLine: { lineStyle: { color: theme.axisLine } },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
      splitLine: { show: false },
      boundaryGap: false,
    },
    yAxis: {
      type: 'value',
      minInterval: 1,
      axisLine: { show: false },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
      splitLine: { lineStyle: { color: theme.splitLine, type: 'dashed' } },
    },
    series: [
      {
        name: metric === 'completed' ? labels.completed : labels.created,
        type: 'line',
        smooth: true,
        symbol: 'circle',
        symbolSize: 7,
        lineStyle: { width: 2 },
        areaStyle: { opacity: 0.08 },
        data: data.map((d) => (metric === 'completed' ? d.completed : d.created)),
        animationDuration: 800,
        animationEasing: 'cubicOut',
        markLine: {
          silent: true,
          symbol: 'none',
          lineStyle: { color: theme.splitLine, type: 'dashed', width: 1 },
          label: { show: false },
          data: [{ type: 'average' }],
        },
      },
    ],
  };
}

export function statusPieOption(
  data: Array<{ name: string; value: number }>,
  theme: MonoTheme,
): EChartsCoreOption {
  return {
    series: [
      {
        type: 'pie',
        radius: ['60%', '80%'],
        center: ['50%', '52%'],
        label: { show: false },
        labelLine: { show: false },
        itemStyle: { borderWidth: 0 },
        data,
        animationDuration: 700,
      },
    ],
    tooltip: { trigger: 'item', backgroundColor: theme.tooltipBg, borderWidth: 0, textStyle: { color: theme.tooltipFg } },
  };
}

export function tagBarOption(data: Array<{ tag: string; count: number }>, theme: MonoTheme): EChartsCoreOption {
  return {
    grid: { left: 4, right: 24, top: 8, bottom: 4, containLabel: true },
    xAxis: {
      type: 'value',
      minInterval: 1,
      axisLine: { show: false },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
      splitLine: { lineStyle: { color: theme.splitLine, type: 'dashed' } },
    },
    yAxis: {
      type: 'category',
      inverse: true,
      data: data.map((d) => d.tag),
      axisLine: { lineStyle: { color: theme.axisLine } },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
    },
    series: [
      {
        type: 'bar',
        barWidth: '56%',
        itemStyle: { borderRadius: [0, 4, 4, 0] },
        data: data.map((d) => d.count),
        label: { show: true, position: 'right', color: theme.axisLabel, fontSize: 11 },
        animationDuration: 700,
      },
    ],
  };
}

export function heatmapOption(
  data: Array<[number, number, number]>,
  weekdayLabels: string[],
  theme: MonoTheme,
): EChartsCoreOption {
  const max = data.reduce((m, [, , v]) => Math.max(m, v), 0);
  return {
    grid: { left: 4, right: 8, top: 8, bottom: 24, containLabel: true },
    xAxis: {
      type: 'category',
      data: Array.from({ length: 24 }, (_, hour) => (hour % 3 === 0 ? `${hour}` : '')),
      splitArea: { show: false },
      axisLine: { lineStyle: { color: theme.axisLine } },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 10 },
    },
    yAxis: {
      type: 'category',
      data: weekdayLabels,
      splitArea: { show: false },
      axisLine: { show: false },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 10 },
    },
    visualMap: {
      show: false,
      min: 0,
      max: Math.max(1, max),
      inRange: { color: [theme.heatLow, theme.heatHigh] },
    },
    series: [
      {
        type: 'heatmap',
        data,
        itemStyle: { borderWidth: 2, borderColor: 'transparent' },
        emphasis: { itemStyle: { borderColor: theme.heatHigh } },
        animationDuration: 600,
      },
    ],
    tooltip: {
      position: 'top',
      backgroundColor: theme.tooltipBg,
      borderWidth: 0,
      textStyle: { color: theme.tooltipFg, fontSize: 12 },
    },
  };
}

export function priorityRadarOption(
  data: Array<{ key: string; count: number }>,
  theme: MonoTheme,
): EChartsCoreOption {
  return {
    grid: { left: 4, right: 24, top: 8, bottom: 4, containLabel: true },
    xAxis: {
      type: 'value',
      minInterval: 1,
      axisLine: { show: false },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
      splitLine: { lineStyle: { color: theme.splitLine, type: 'dashed' } },
    },
    yAxis: {
      type: 'category',
      inverse: true,
      data: data.map((d) => d.key),
      axisLine: { lineStyle: { color: theme.axisLine } },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
    },
    series: [
      {
        type: 'bar',
        barWidth: '46%',
        itemStyle: { borderRadius: [0, 4, 4, 0] },
        data: data.map((d) => d.count),
        animationDuration: 700,
      },
    ],
  };
}

/** Load per weekday — where the week actually gets busy. */
export function weekdayBarOption(
  data: Array<{ label: string; count: number }>,
  theme: MonoTheme,
): EChartsCoreOption {
  return {
    grid: { left: 4, right: 8, top: 16, bottom: 4, containLabel: true },
    xAxis: {
      type: 'category',
      data: data.map((d) => d.label),
      axisLine: { lineStyle: { color: theme.axisLine } },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
    },
    yAxis: {
      type: 'value',
      minInterval: 1,
      axisLine: { show: false },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
      splitLine: { lineStyle: { color: theme.splitLine, type: 'dashed' } },
    },
    series: [
      {
        type: 'bar',
        barWidth: '52%',
        itemStyle: { borderRadius: [4, 4, 0, 0] },
        data: data.map((d) => d.count),
        animationDuration: 700,
      },
    ],
  };
}

/** Completed vs still-open per tag, stacked so the ratio is readable. */
export function tagCompletionOption(
  data: Array<{ tag: string; done: number; open: number }>,
  theme: MonoTheme,
  labels: { done: string; open: string },
): EChartsCoreOption {
  return {
    grid: { left: 4, right: 16, top: 20, bottom: 4, containLabel: true },
    legend: { data: [labels.done, labels.open], textStyle: { color: theme.legend, fontSize: 11 }, icon: 'circle', itemWidth: 8, itemHeight: 8 },
    xAxis: {
      type: 'value',
      minInterval: 1,
      axisLine: { show: false },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
      splitLine: { lineStyle: { color: theme.splitLine, type: 'dashed' } },
    },
    yAxis: {
      type: 'category',
      inverse: true,
      data: data.map((d) => d.tag),
      axisLine: { lineStyle: { color: theme.axisLine } },
      axisTick: { show: false },
      axisLabel: { color: theme.axisLabel, fontSize: 11 },
    },
    series: [
      {
        name: labels.done,
        type: 'bar',
        stack: 'total',
        barWidth: '52%',
        itemStyle: { color: theme.color[0] },
        data: data.map((d) => d.done),
        animationDuration: 700,
      },
      {
        name: labels.open,
        type: 'bar',
        stack: 'total',
        itemStyle: { color: theme.color[3], borderRadius: [0, 4, 4, 0] },
        data: data.map((d) => d.open),
        animationDuration: 700,
      },
    ],
  };
}

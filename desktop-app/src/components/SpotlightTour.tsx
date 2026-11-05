/**
 * 聚光灯新手引导。
 *
 * 五步，目标都是界面上真实存在的元素：左侧「今日」、快速添加、「清单」、
 * 「日历」，最后一步指向「设置 → 同步」。定位走 `getBoundingClientRect()`，
 * 不是写死的坐标，所以窗口大小、侧栏折叠、手机底栏都不会让它指错地方。
 *
 * 状态只存在 localStorage：第一次进入主界面时自动出现一次，跳过或看完就写入
 * 已看标记；设置里的「重新观看引导」删掉标记并广播一个事件，让已经挂载的
 * 引导组件重新开始，不必刷新页面。
 */

import { useCallback, useEffect, useLayoutEffect, useState } from 'react';
import { Button } from './primitives';
import { appStore } from '../state/store';
import { useT } from '../i18n/useT';

/** localStorage 键。带版本号：将来步骤变了可以换一个新键。 */
export const TOUR_STORAGE_KEY = 'remindsync.tour.v1';

/** 「重新观看引导」的事件名。 */
export const TOUR_RESTART_EVENT = 'remindsync:tour-restart';

interface TourStep {
  id: string;
  /**
   * 目标选择器，按优先级排列。
   *
   * 同一个动作在桌面侧栏、顶栏和手机底栏各有一个入口；哪一个真的可见
   * （`getBoundingClientRect()` 非零）就指哪一个。第一个只是「最想要的位置」。
   */
  targets: string[];
  titleKey: string;
  bodyKey: string;
  /**
   * 进入这一步之前做的动作。
   *
   * 最后一步指「设置 → 同步」：先切到设置页，同步卡片才会出现在 DOM 里；
   * 没激活时卡片本来就不存在，会退回侧栏的设置入口（见 targets 的第二项）。
   */
  prepare?: () => void;
}

const STEPS: TourStep[] = [
  {
    id: 'today',
    targets: ['[data-tour="nav-today"]'],
    titleKey: 'tour.today.title',
    bodyKey: 'tour.today.body',
  },
  {
    id: 'quick-add',
    targets: ['[data-tour="quick-add"]'],
    titleKey: 'tour.quick_add.title',
    bodyKey: 'tour.quick_add.body',
  },
  {
    id: 'lists',
    targets: ['[data-tour="nav-lists"]'],
    titleKey: 'tour.lists.title',
    bodyKey: 'tour.lists.body',
  },
  {
    id: 'calendar',
    targets: ['[data-tour="nav-calendar"]'],
    titleKey: 'tour.calendar.title',
    bodyKey: 'tour.calendar.body',
  },
  {
    id: 'sync',
    // 设置页开着时直接指「同步」卡片；否则指侧栏/顶栏的设置入口。
    targets: ['[data-tour="settings-sync"]', '[data-tour="nav-settings"]'],
    titleKey: 'tour.sync.title',
    bodyKey: 'tour.sync.body',
    prepare: () => appStore.setView('settings'),
  },
];

/** 已经看过（跳过或走完）就返回 true。读不到存储时按「没看过」处理。 */
export function tourHasBeenSeen(): boolean {
  try {
    return localStorage.getItem(TOUR_STORAGE_KEY) === 'done';
  } catch {
    return false;
  }
}

function markTourSeen(): void {
  try {
    localStorage.setItem(TOUR_STORAGE_KEY, 'done');
  } catch {
    // 隐私模式拒绝写入也没关系：这次照样能走完，只是下次可能再出现。
  }
}

/**
 * 设置里的「重新观看引导」。
 *
 * 删标记 + 广播事件。事件让当前已经挂载的引导立即重开；删标记保证即使
 * 组件还没挂载（比如正在启动），下一次渲染也会命中「没看过」。
 */
export function restartSpotlightTour(): void {
  try {
    localStorage.removeItem(TOUR_STORAGE_KEY);
  } catch {
    // 同上：删不掉也不阻塞本次重新观看。
  }
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new Event(TOUR_RESTART_EVENT));
  }
}

interface Placement {
  left: number;
  top: number;
  width: number;
  height: number;
  bubbleLeft: number;
  bubbleTop: number;
}

const BUBBLE_WIDTH = 320;
/** 气泡高度只需要够排版估算用；实际高度由 CSS 决定。 */
const BUBBLE_HEIGHT = 210;
const GAP = 14;
const PADDING = 6;

/**
 * 按真实元素的位置算镂空框和气泡位置。
 *
 * 气泡默认在目标右侧；右边放不下就翻到左侧，再不行就贴着视口边缘。
 * 纵向居中，并夹在视口内，避免目标在屏幕底部时气泡跑出去。
 */
function positionFor(element: HTMLElement): Placement {
  const rect = element.getBoundingClientRect();
  const width = rect.width + PADDING * 2;
  const height = rect.height + PADDING * 2;
  const left = rect.left - PADDING;
  const top = rect.top - PADDING;
  const viewportWidth = window.innerWidth || 1024;
  const viewportHeight = window.innerHeight || 768;
  const bubbleWidth = Math.min(BUBBLE_WIDTH, viewportWidth - 24);

  let bubbleLeft = left + width + GAP;
  if (bubbleLeft + bubbleWidth > viewportWidth - 12) {
    bubbleLeft = left - bubbleWidth - GAP;
  }
  if (bubbleLeft < 12) {
    bubbleLeft = Math.max(12, Math.min(left, viewportWidth - bubbleWidth - 12));
  }

  let bubbleTop = top + height / 2 - BUBBLE_HEIGHT / 2;
  const maxTop = Math.max(12, viewportHeight - BUBBLE_HEIGHT - 12);
  bubbleTop = Math.min(Math.max(12, bubbleTop), maxTop);

  return { left, top, width, height, bubbleLeft, bubbleTop };
}

/**
 * 找到第一个真正可见的目标。
 *
 * 侧栏在手机上、底栏在桌面上都是 `display: none`：同一个 `data-tour` 会有
 * 好几个副本，`getBoundingClientRect()` 为 0 的那些先跳过。全都没尺寸时
 * （例如 jsdom 没有布局）退回第一个存在的元素——引导仍然出现，只是位置
 * 由测试自己决定。
 */
function findTarget(step: TourStep): HTMLElement | null {
  let fallback: HTMLElement | null = null;
  for (const selector of step.targets) {
    const elements = Array.from(document.querySelectorAll<HTMLElement>(selector));
    for (const element of elements) {
      if (!fallback) fallback = element;
      const rect = element.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) return element;
    }
  }
  return fallback;
}

export function SpotlightTour() {
  const t = useT();
  const [active, setActive] = useState(() => !tourHasBeenSeen());
  const [index, setIndex] = useState(0);
  const [zone, setZone] = useState<Placement | null>(null);
  /**
   * 每次「重新观看」加一。
   *
   * 如果引导本来就是打开的（active 和 index 都没变），只把 zone 清空不会
   * 重新触发定位 effect；这个数字保证 effect 一定会再跑一次。
   */
  const [runId, setRunId] = useState(0);

  const finish = useCallback(() => {
    markTourSeen();
    setActive(false);
  }, []);

  // 设置里点「重新观看引导」：从头再来，不用刷新页面。
  useEffect(() => {
    const onRestart = () => {
      setIndex(0);
      setRunId((value) => value + 1);
      setZone(null);
      setActive(true);
    };
    window.addEventListener(TOUR_RESTART_EVENT, onRestart);
    return () => window.removeEventListener(TOUR_RESTART_EVENT, onRestart);
  }, []);

  // Esc 和「跳过」等价：都算看过了。
  useEffect(() => {
    if (!active) return undefined;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') finish();
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [active, finish]);

  /**
   * 定位当前步骤。
   *
   * 用 layout effect 而不是 effect：在浏览器绘制之前量好位置，避免先闪一下
   * 错误的位置。目标不存在就跳过这一步；最后一步也找不到时只关闭，不写
   * 「已看」——下次启动还会再试一次。
   */
  useLayoutEffect(() => {
    if (!active) return;
    const step = STEPS[index];
    if (!step) {
      setActive(false);
      return;
    }

    const target = findTarget(step);
    if (!target) {
      if (index + 1 < STEPS.length) setIndex(index + 1);
      else setActive(false);
      return;
    }

    target.scrollIntoView?.({ block: 'center', inline: 'center' });
    setZone(positionFor(target));

    const remeasure = () => setZone(positionFor(target));
    window.addEventListener('resize', remeasure);
    // 用户滚动页面时元素会动；capture 才能收到内部滚动容器的 scroll。
    window.addEventListener('scroll', remeasure, true);
    return () => {
      window.removeEventListener('resize', remeasure);
      window.removeEventListener('scroll', remeasure, true);
    };
  }, [active, index, runId]);

  if (!active || !zone) return null;
  const step = STEPS[index];
  if (!step) return null;
  const last = index === STEPS.length - 1;

  return (
    <div className="tour" role="dialog" aria-modal="true" aria-label={t('tour.label')} data-tour-active="true">
      {/* 镂空用一圈超大 box-shadow 把四周压暗；这比 SVG mask 少一层合成。 */}
      <div
        className="tour__spot"
        data-tour-step={step.id}
        aria-hidden="true"
        style={{ left: zone.left, top: zone.top, width: zone.width, height: zone.height }}
      />
      <div
        key={step.id}
        className="tour__bubble"
        data-tour-bubble="true"
        style={{ left: zone.bubbleLeft, top: zone.bubbleTop }}
      >
        <div className="tour__count">{t('tour.step', { current: index + 1, total: STEPS.length })}</div>
        <h3 className="tour__title">{t(step.titleKey)}</h3>
        <p className="tour__body">{t(step.bodyKey)}</p>
        <div className="tour__actions">
          <Button
            small
            variant="primary"
            data-tour-action={last ? 'done' : 'next'}
            onClick={() => {
              if (last) {
                finish();
                return;
              }
              const next = index + 1;
              // 先切视图，再让 layout effect 在新 DOM 上定位。
              STEPS[next]?.prepare?.();
              setIndex(next);
            }}
          >
            {last ? t('tour.done') : t('tour.next')}
          </Button>
          <Button small data-tour-action="skip" onClick={finish}>
            {t('tour.skip')}
          </Button>
        </div>
      </div>
    </div>
  );
}

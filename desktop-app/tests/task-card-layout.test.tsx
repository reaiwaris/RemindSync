/**
 * 日历右栏卡片的布局契约。
 *
 * 用户截图里的问题：右栏只有 320~440px，卡片里长标题 + 「逾期 · 12:30 · 每天」
 * 一起挤，标题折行把卡片撑高，右侧勾选框被卡片的 overflow 裁掉。
 *
 * 这里做两件事：
 *   1. 渲染契约：在日历右栏的三种真实宽度下渲染，卡片结构是「标题单行 +
 *      主信息 + 可裁剪的次级信息 + 固定宽度勾选框」，且横向不溢出；
 *   2. CSS 契约：直接读 app.css 断言那几条规则还在（jsdom 不做布局，
 *      样式属性只能从源文件上锁，否则改回 flex-wrap 也没人发现）。
 *
 * 宽度换算（1024/1280/1440 桌面窗口 → 日历右栏卡片的容器宽度）：
 *   内容宽 = 窗口 - 侧栏 248 - 页面留白 2×24；
 *   ≤1100px 时 .cal--split 塌成一栏（右栏占满内容宽），更宽时按 1.55fr : 1fr
 *   分栏、右栏最小 320px，两栏间 16px；
 *   卡片宽 = 右栏 - 边框 1×2 - 内边距 16×2 - 列表右侧 2px。
 *   真实浏览器里的测量值：1024 → 693、1280 → 344、1440 → 390
 *   （scripts/card-layout-measure.mjs 会打印出来）。
 */

import { readFileSync } from 'node:fs';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, render } from '@testing-library/react';
import { TaskCard } from '../src/components/TaskCard';
import type { Task } from '../src/core/types';

const CSS = readFileSync(path.resolve(__dirname, '..', 'src', 'styles', 'app.css'), 'utf8');
/** 注释里也有 `;` 和 `{`，先去掉再解析，否则选择器和声明都会带上一段注释。 */
const CSS_WITHOUT_COMMENTS = CSS.replace(/\/\*[\s\S]*?\*\//g, '');

const SIDEBAR = 248;
const PAGE_GUTTER = 24;
const SPLIT_GAP = 16;
const SIDE_MIN = 320;
/** 日历页的 `.content--wide .content__inner` 上限（--page-width-wide）。 */
const PAGE_WIDTH_WIDE = 1100;
/** 右栏边框 1px×2 + 内边距 16px×2 + 列表右侧 2px。 */
const SIDE_CHROME = 1 * 2 + 16 * 2 + 2;
const SPLIT_RATIO = 1.55;

/** 某个窗口宽度下，日历右栏里卡片可用的宽度（px）。 */
function cardWidthAtViewport(viewport: number): number {
  const content = Math.min(viewport - SIDEBAR - PAGE_GUTTER * 2, PAGE_WIDTH_WIDE);
  // @media (max-width: 1100px)：日历塌成一栏，右栏占满内容宽。
  const side = viewport <= 1100 ? content : Math.max(SIDE_MIN, (content - SPLIT_GAP) / (SPLIT_RATIO + 1));
  return Math.round(side - SIDE_CHROME);
}

const VIEWPORTS = [1024, 1280, 1440] as const;

const LONG_TITLE = '把季度复盘、预算核对、以及下个月的排期全部整理成一份可以发给所有人的总结报告';

function task(over: Partial<Task> = {}): Task {
  return {
    id: '44444444-4444-4444-8444-444444444444',
    listId: 'l1',
    title: LONG_TITLE,
    notes: '',
    due: { at: new Date(2026, 10, 6, 12, 30).getTime(), isAllDay: false, tz: 'Asia/Shanghai' },
    recurrence: 'FREQ=DAILY',
    priority: 'high',
    tags: ['工作', '季度'],
    subtasks: [
      { id: 's1', title: '核对预算', done: true, order: 'a' },
      { id: 's2', title: '写总结', done: false, order: 'b' },
    ],
    reminders: [{ id: 'r1', offsetSecs: 600, absolute: null }],
    status: 'todo',
    createdAt: Date.now() - 86_400_000,
    completedAt: null,
    source: 'manual',
    order: 'a',
    deleted: false,
    deletedAt: null,
    updatedAt: Date.now(),
    ...over,
  };
}

/**
 * 把 app.css 里所有命中 [selector] 的规则块的声明合并成一张表。
 *
 * app.css 里同一个类会有多段（后写的覆盖前面的），所以合并比只取第一段更接近
 * 浏览器算出来的结果。只解析「选择器 { 声明 }」，@media 里的规则同样能命中。
 */
function declarationsFor(selector: string): Record<string, string> {
  const out: Record<string, string> = {};
  const rule = /([^{}]+)\{([^{}]*)\}/g;
  let match: RegExpExecArray | null;
  while ((match = rule.exec(CSS_WITHOUT_COMMENTS))) {
    const selectors = match[1].split(',').map((part) => part.trim());
    if (!selectors.includes(selector)) continue;
    for (const declaration of match[2].split(';')) {
      const index = declaration.indexOf(':');
      if (index < 0) continue;
      const property = declaration.slice(0, index).trim();
      const value = declaration.slice(index + 1).trim();
      if (property && value) out[property] = value;
    }
  }
  return out;
}

function renderInWidth(width: number, over: Partial<Task> = {}) {
  const sample = task(over);
  const view = render(
    <div style={{ width }} data-testid="side-column">
      <TaskCard task={sample} onOpen={() => undefined} showList dayAt={sample.due?.at} />
    </div>,
  );
  const card = view.container.querySelector('.task') as HTMLElement;
  return { view, card };
}

/** 卡片内部这几层都不该横向溢出（内容靠省略/裁剪，不靠撑开）。 */
function expectNoHorizontalOverflow(root: HTMLElement): void {
  const nodes = [root, ...Array.from(root.querySelectorAll<HTMLElement>('.task__body, .task__title, .task__title > span, .task__meta'))];
  for (const node of nodes) {
    expect(node.scrollWidth, `${node.className} 横向溢出`).toBeLessThanOrEqual(node.clientWidth);
  }
}

afterEach(() => cleanup());

describe('日历右栏卡片：三种窗口宽度下不溢出、不裁切', () => {
  it('1024 / 1280 / 1440 的右栏卡片宽度是真的会出现的三档（最窄那档仍未触及 320 断点）', () => {
    const widths = VIEWPORTS.map(cardWidthAtViewport);
    // 和 scripts/card-layout-measure.mjs 在真实 Chrome 里量到的 693 / 344 / 390 一致（±1px）。
    expect(widths).toEqual([692, 344, 389]);
    for (const width of widths) expect(width).toBeGreaterThanOrEqual(280);
  });

  it.each([...VIEWPORTS])('%i 窗口宽度下：无水平溢出、结构不变、勾选框与标题都在', (viewport) => {
    const width = cardWidthAtViewport(viewport);
    const { card } = renderInWidth(width);

    expectNoHorizontalOverflow(card);

    // 标题只有一个 span（单行省略的前提），文本没有被截断成多个节点。
    const title = card.querySelector('.task__title') as HTMLElement;
    const titleSpans = Array.from(title.children).filter((child) => child.tagName === 'SPAN');
    expect(titleSpans).toHaveLength(1);
    expect(titleSpans[0].textContent).toBe(LONG_TITLE);

    // 元信息：主信息（逾期/时间/重复）与可裁剪的次级信息各一组。
    expect(card.querySelectorAll('.task__meta > .task__meta__primary')).toHaveLength(1);
    expect(card.querySelectorAll('.task__meta > .task__meta__more')).toHaveLength(1);
    // 标签整块保留（不拆开、不压缩成半个）。
    expect(card.querySelectorAll('.task__meta__more > .tag').length).toBe(2);

    // 勾选框固定宽度，不是靠内容撑出来的。
    expect(card.querySelector('.task__check')).toBeTruthy();
    expect(card.querySelectorAll('.task__actions button').length).toBe(2);
  });

  it('窄到 240px 也不溢出（极窄侧栏 / 用户缩窗口）', () => {
    const { card } = renderInWidth(240);
    expectNoHorizontalOverflow(card);
    expect(card.querySelector('.task__check')).toBeTruthy();
  });

  it('长标题是单行省略，不靠换行撑高（CSS 契约）', () => {
    const title = declarationsFor('.task__title > span');
    expect(title['text-overflow']).toBe('ellipsis');
    expect(title['white-space']).toBe('nowrap');
    expect(title['overflow']).toBe('hidden');
    expect(title['min-width']).toBe('0');
    expect(title['word-break']).toBe('normal');
    // 标题容器本身也不能溢出：min-width: 0 才允许它缩到内容以下。
    const wrapper = declarationsFor('.task__title');
    expect(wrapper['min-width']).toBe('0');
    expect(wrapper['overflow']).toBe('hidden');

    // 右列自适应：flex: 1 + min-width: 0。
    const body = declarationsFor('.task__body');
    expect(body['flex']).toMatch(/^1/);
    expect(body['min-width']).toBe('0');
  });

  it('元信息不换行、主信息优先、次级信息整组可裁（CSS 契约）', () => {
    const meta = declarationsFor('.task__meta');
    expect(meta['flex-wrap']).toBe('nowrap');
    expect(meta['overflow']).toBe('hidden');
    expect(meta['min-width']).toBe('0');

    const primary = declarationsFor('.task__meta > .task__meta__primary');
    expect(primary['flex']).toBe('0 0 auto');
    expect(primary['text-overflow']).toBe('ellipsis');
    expect(primary['max-width']).toBe('100%');

    const more = declarationsFor('.task__meta > .task__meta__more');
    expect(more['flex']).toBe('0 1 auto');
    expect(more['min-width']).toBe('0');
    expect(more['overflow']).toBe('hidden');
    expect(more['display']).toBe('inline-flex');
  });

  it('勾选框固定宽度、卡片高度自适应（CSS 契约）', () => {
    const check = declarationsFor('.task__check');
    expect(check['flex']).toBe('0 0 auto');

    const actions = declarationsFor('.task__actions');
    expect(actions['flex']).toBe('0 0 auto');

    const card = declarationsFor('.task');
    expect(card['min-width']).toBe('0');
    // 卡片只允许内容撑高，不能写死 height 把内容裁掉。
    expect(card['height']).toBe('auto');
    expect(card['overflow']).toBe('hidden');
  });
});

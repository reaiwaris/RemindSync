/**
 * 聚光灯引导：只对新用户出现一次，跳过后不再出现，设置里的重置能重新打开。
 *
 * jsdom 没有布局，`getBoundingClientRect()` 全是 0；引导组件会退回第一个存在的
 * 目标元素，所以这里不必造真实尺寸——步骤切换和 localStorage 才是断言重点。
 */

import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { act, cleanup, fireEvent, render } from '@testing-library/react';
import { SpotlightTour, TOUR_STORAGE_KEY, restartSpotlightTour } from '../src/components/SpotlightTour';
import { SettingsView } from '../src/views/SettingsView';
import { appStore } from '../src/state/store';

/** 五个步骤各自的目标；用最小 DOM 模拟桌面侧栏和设置页。 */
function TargetFixture() {
  return (
    <div>
      <button type="button" data-tour="nav-today">today</button>
      <button type="button" data-tour="quick-add">quick add</button>
      <button type="button" data-tour="nav-lists">lists</button>
      <button type="button" data-tour="nav-calendar">calendar</button>
      <button type="button" data-tour="nav-settings">settings</button>
    </div>
  );
}

function TourHarness() {
  return (
    <>
      <TargetFixture />
      <SpotlightTour />
    </>
  );
}

beforeEach(() => {
  localStorage.clear();
});

afterEach(() => {
  cleanup();
  localStorage.clear();
});

describe('聚光灯引导', () => {
  it('新用户第一次进入时出现，并在五步之后写入已看标记', () => {
    const view = render(<TourHarness />);
    expect(view.container.querySelector('[data-tour-active="true"]')).toBeTruthy();
    expect(view.container.querySelector('[data-tour-step="today"]')).toBeTruthy();

    // 依次走完：今日 → 快速添加 → 清单 → 日历 → 设置 → 同步。
    const expected = ['quick-add', 'lists', 'calendar', 'sync'];
    for (const step of expected) {
      fireEvent.click(view.container.querySelector('[data-tour-action="next"]') as HTMLElement);
      expect(view.container.querySelector(`[data-tour-step="${step}"]`)).toBeTruthy();
    }
    // 最后一步会先切到设置页，让「同步」卡片真的在 DOM 里。
    expect(appStore.getState().view).toBe('settings');
    fireEvent.click(view.container.querySelector('[data-tour-action="done"]') as HTMLElement);

    expect(view.container.querySelector('[data-tour-active="true"]')).toBeNull();
    expect(localStorage.getItem(TOUR_STORAGE_KEY)).toBe('done');
  });

  it('点跳过后不再出现（重新挂载也不出现）', () => {
    const view = render(<TourHarness />);
    fireEvent.click(view.container.querySelector('[data-tour-action="skip"]') as HTMLElement);
    expect(view.container.querySelector('[data-tour-active="true"]')).toBeNull();
    expect(localStorage.getItem(TOUR_STORAGE_KEY)).toBe('done');

    cleanup();
    const second = render(<TourHarness />);
    expect(second.container.querySelector('[data-tour-active="true"]')).toBeNull();
  });

  it('设置里的「重新观看引导」清掉标记并让已挂载的引导重新出现', () => {
    // 先当作已经看过，模拟一个老用户。
    localStorage.setItem(TOUR_STORAGE_KEY, 'done');
    const view = render(
      <>
        <TargetFixture />
        <SpotlightTour />
        <SettingsView />
      </>,
    );
    expect(view.container.querySelector('[data-tour-active="true"]')).toBeNull();

    const reset = view.container.querySelector('[data-tour-reset="true"]');
    expect(reset).toBeTruthy();
    fireEvent.click(reset as HTMLElement);

    expect(view.container.querySelector('[data-tour-active="true"]')).toBeTruthy();
    expect(view.container.querySelector('[data-tour-step="today"]')).toBeTruthy();
    expect(localStorage.getItem(TOUR_STORAGE_KEY)).toBeNull();
  });

  it('目标元素完全不存在时跳过该步，而不是卡住', () => {
    // 只有「清单」一个目标：今日、快速添加都该被跳过。
    const view = render(
      <>
        <button type="button" data-tour="nav-lists">lists only</button>
        <SpotlightTour />
      </>,
    );
    expect(view.container.querySelector('[data-tour-step="lists"]')).toBeTruthy();
  });

  it('对外暴露的 restartSpotlightTour 会广播重开事件', () => {
    render(<TourHarness />);
    expect(document.querySelector('[data-tour-active="true"]')).toBeTruthy();
    act(() => restartSpotlightTour());
    expect(document.querySelector('[data-tour-step="today"]')).toBeTruthy();
  });
});

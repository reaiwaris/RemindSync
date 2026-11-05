/**
 * 许可证区块里的购买二维码。
 *
 * 只关心用户能看到什么：未激活（试用中 / 试用结束）时输入框下方出现二维码，
 * 已激活时整块不存在；图片加载失败换成占位说明。权益状态通过
 * `entitlementOf({ deliveryUnlocked: false })` 显式构造，和交付期开关无关。
 */

import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, fireEvent, render } from '@testing-library/react';
import { SettingsView } from '../src/views/SettingsView';
import { appStore } from '../src/state/store';
import { entitlementOf } from '../src/core/license';
import type { EntitlementStatus } from '../src/core/license';

const NOW = Date.parse('2026-11-01T12:00:00Z');
const DAY = 24 * 3600 * 1000;

function patchEntitlement(status: EntitlementStatus): void {
  Object.defineProperty(appStore, 'entitlementStatus', {
    configurable: true,
    get: () => status,
  });
}

function restoreEntitlement(): void {
  delete (appStore as unknown as { entitlementStatus?: unknown }).entitlementStatus;
}

// `trialStartedAt: null` 在 entitlementOf 里按「刚安装」算，所以手动把试用起点
// 放到几天前，得到的是真正的「试用结束、未激活」。
const expired = entitlementOf({
  licensed: false,
  trialStartedAt: new Date(NOW - 4 * DAY).toISOString(),
  now: NOW,
  deliveryUnlocked: false,
});
const trial = entitlementOf({
  licensed: false,
  trialStartedAt: new Date(NOW - DAY).toISOString(),
  now: NOW,
  deliveryUnlocked: false,
});
const paid = entitlementOf({ licensed: true, trialStartedAt: null, now: NOW, deliveryUnlocked: false });

afterEach(() => {
  cleanup();
  restoreEntitlement();
});

describe('购买激活码二维码', () => {
  it('未激活时在激活码输入框下方显示二维码', () => {
    // 先用一个确定「未激活且试用结束」的状态，避免依赖运行时日期。
    expect(expired.kind).toBe('free');
    expect(expired.canSync).toBe(false);
    patchEntitlement(expired);
    const view = render(<SettingsView />);

    const block = view.container.querySelector('[data-license-buy="true"]');
    expect(block).toBeTruthy();
    const image = view.container.querySelector('img[src="/images/buy-license.jpg"]');
    expect(image).toBeTruthy();
    // 位置：紧跟在激活码输入框之后。
    const input = view.container.querySelector('#license-code');
    expect(input).toBeTruthy();
    expect(input?.parentElement?.nextElementSibling).toBe(block);
    expect(block?.textContent).toContain('扫码购买激活码');
  });

  it('试用中也显示（还没买），但已激活时整块不存在', () => {
    expect(trial.kind).toBe('trial');
    patchEntitlement(trial);
    const trialView = render(<SettingsView />);
    expect(trialView.container.querySelector('[data-license-buy="true"]')).toBeTruthy();
    cleanup();

    patchEntitlement(paid);
    const paidView = render(<SettingsView />);
    // 区块还在（激活码输入框本来就是给换码用的），但购买二维码不能出现。
    expect(paidView.container.querySelector('#license-code')).toBeTruthy();
    expect(paidView.container.querySelector('[data-license-buy="true"]')).toBeNull();
    expect(paidView.container.querySelector('img[src="/images/buy-license.jpg"]')).toBeNull();
  });

  it('图片加载失败时显示占位说明', () => {
    patchEntitlement(expired);
    const view = render(<SettingsView />);
    const image = view.container.querySelector('img[src="/images/buy-license.jpg"]');
    expect(image).toBeTruthy();
    fireEvent.error(image as HTMLImageElement);
    expect(view.container.querySelector('[data-license-buy-fallback="true"]')).toBeTruthy();
    expect(view.container.querySelector('[data-license-buy-fallback="true"]')?.textContent).toContain(
      '二维码暂时加载不出来',
    );
  });

  it('点击缩略图打开大图弹窗', () => {
    patchEntitlement(trial);
    const view = render(<SettingsView />);
    const thumb = view.container.querySelector('.license-buy__thumb');
    expect(thumb).toBeTruthy();
    fireEvent.click(thumb as HTMLElement);
    expect(view.container.querySelector('.license-buy__zoom')).toBeTruthy();
  });
});

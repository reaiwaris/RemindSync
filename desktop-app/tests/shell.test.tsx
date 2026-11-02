/**
 * 应用外壳的结构测试：常驻侧栏 + 主区域 + 视图切换。
 *
 * 用一次真实引导流程把 App 带进主界面（和 ui.test 一样），然后再切视图
 * 断言结构。只认 DOM 骨架、不认文案：测试默认跑英文界面。
 *
 * 这份测试以前断言的是 `app--split / pane--left` 那一版两栏框架；现在的
 * App 是「侧栏 + 主区域」（`.app / .sidebar / .main`），所以这里跟着改，
 * 免得一条过时的测试永远红着、把真正的问题盖掉。
 */

import { beforeAll, describe, expect, it } from 'vitest';
import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { App } from '../src/App';
import { appStore } from '../src/state/store';
import { KDF_TEST } from '../src/core/crypto';

beforeAll(() => {
  const original = appStore.createVault.bind(appStore);
  appStore.createVault = (passphrase: string) => original(passphrase, KDF_TEST);
});

describe('应用外壳', () => {
  it('引导完成后有侧栏和主区域，日历/设置都能切换', async () => {
    render(<App />);

    // 走一遍引导，落到主界面。
    fireEvent.click(await screen.findByRole('button', { name: 'Start setup' }, { timeout: 20_000 }));
    fireEvent.click(
      await screen.findByRole('button', { name: 'Generate key and continue' }, { timeout: 20_000 }),
    );
    await waitFor(
      () => expect(document.querySelectorAll('.recovery-grid > span').length).toBe(12),
      { timeout: 30_000 },
    );
    fireEvent.click(document.querySelector('input[type="checkbox"]') as HTMLInputElement);
    fireEvent.click(screen.getByRole('button', { name: 'Next' }));
    fireEvent.click(await screen.findByRole('button', { name: 'Later' }));
    await waitFor(() => expect(document.getElementById('dav-url')).toBeNull());
    fireEvent.click(await screen.findByRole('button', { name: 'Start using it' }));
    await waitFor(() => expect(appStore.getState().onboarded).toBe(true));

    // 1. 今日：侧栏 + 主区域，导航项都在。
    await waitFor(() => expect(document.querySelector('.app')).toBeTruthy(), { timeout: 20_000 });
    const sidebar = document.querySelector('.sidebar');
    const main = document.querySelector('.main');
    expect(sidebar).toBeTruthy();
    expect(main).toBeTruthy();
    expect(main?.querySelector('.topbar__title')).toBeTruthy();
    expect(main?.querySelector('.content__inner')).toBeTruthy();
    expect(sidebar?.querySelectorAll('.navitem').length).toBeGreaterThanOrEqual(5);

    // 2. 日历：月历 + 右侧当天清单。
    appStore.setView('calendar');
    await waitFor(() => expect(document.querySelector('.cal.cal--split')).toBeTruthy());
    expect(document.querySelector('.cal__grid')).toBeTruthy();
    expect(document.querySelector('.cal__side')).toBeTruthy();

    // 3. 设置：主区域换成设置页，侧栏仍然在（桌面端不是抽屉）。
    appStore.setView('settings');
    await waitFor(() => expect(document.querySelectorAll('.section').length).toBeGreaterThan(0));
    expect(document.querySelector('.sidebar')).toBeTruthy();
    expect(document.querySelector('.main .topbar__title')?.textContent).toBe('Settings');

    // 4. 回到今日：任务输入框和内容区都在。
    appStore.setView('today');
    await waitFor(() => expect(document.querySelector('.content__inner')).toBeTruthy());
    expect(document.querySelector('.sidebar')).toBeTruthy();
  });
});

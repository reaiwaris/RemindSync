/**
 * 新框架的结构测试：左栏常驻、右栏公共区域、日历拆两半。
 *
 * 用一次真实引导流程把 App 带进主界面（和 ui.test 一样），然后再切视图
 * 断言结构。只认 DOM 骨架、不认文案：测试默认跑英文界面。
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

describe('双栏框架', () => {
  it('今日两栏、日历拆两半、设置收起左栏', async () => {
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

    // 1. 今日：左栏清单 + 右栏公共区域。
    await waitFor(() => expect(document.querySelector('.app--split')).toBeTruthy(), {
      timeout: 20_000,
    });
    const left = document.querySelector('.pane--left');
    const common = document.querySelector('.pane--common');
    expect(left).toBeTruthy();
    expect(common).toBeTruthy();
    expect(left?.querySelector('.pane__title')).toBeTruthy();
    expect(left?.querySelector('.pane__body')).toBeTruthy();
    expect(common?.querySelector('.topbar__title')).toBeTruthy();

    // 1b. 左面板的分组排两列（设计稿里逾期/近七日 与 近三日/近半月 并排）。
    expect(document.querySelectorAll('.pane--left .pane__cols').length).toBe(1);
    expect(document.querySelectorAll('.pane--left .pane__col').length).toBe(2);
    // 搜索框长在左面板头部（稿子的位置）。
    expect(document.querySelectorAll('.pane--left .panesearch__input').length).toBe(1);

    // 2. 日历：左栏是月历，右栏是当天清单。
    appStore.setView('calendar');
    await waitFor(() =>
      expect(document.querySelector('.pane--left .cal__grid')).toBeTruthy(),
    );
    expect(document.querySelector('.pane--common .cal__side')).toBeTruthy();

    // 3. 设置：左栏收起。
    appStore.setView('settings');
    await waitFor(() => expect(document.querySelector('.pane--left')).toBeNull());

    // 4. 回到今日：左栏自动回来。
    appStore.setView('today');
    await waitFor(() => expect(document.querySelector('.pane--left')).toBeTruthy());
  });
});

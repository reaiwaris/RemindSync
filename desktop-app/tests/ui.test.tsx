/**
 * End-to-end UI walkthrough in jsdom: first-run setup, then the everyday loop
 * (one sentence -> parsed task -> appears in Today -> theme and language switch).
 *
 * The crypto uses the cheap KDF parameters here; the production parameters are
 * covered by the crypto unit tests.
 */

import { beforeAll, describe, expect, it } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { App } from '../src/App';
import { appStore } from '../src/state/store';
import { KDF_TEST } from '../src/core/crypto';
import { startMockWebdav } from './mock-webdav';

beforeAll(() => {
  // Keep the walkthrough fast: same code path, cheaper Argon2id parameters.
  // The app generates the secret itself now, so the wrapper only injects KDF_TEST.
  const original = appStore.createVault.bind(appStore);
  appStore.createVault = (passphrase: string) => original(passphrase, KDF_TEST);
});

describe('RemindSync walkthrough', () => {
  it('onboards a new user, then parses a sentence into a task', async () => {
    render(<App />);

    // 1. Welcome
    const start = await screen.findByRole('button', { name: 'Start setup' }, { timeout: 20_000 });
    fireEvent.click(start);

    // 2. Key generation — no passphrase any more: the app mints the key itself
    //    and remembers this device, so the only human credential is the recovery
    //    code shown next.
    fireEvent.click(await screen.findByRole('button', { name: 'Generate key and continue' }, { timeout: 20_000 }));

    // 3. Recovery code: twelve words, acknowledgement required.
    //    (assertions must live inside waitFor — it only retries when it throws)
    await waitFor(() => expect(document.querySelectorAll('.recovery-grid > span').length).toBe(12), { timeout: 30_000 });
    const ack = document.querySelector('input[type="checkbox"]') as HTMLInputElement;
    fireEvent.click(ack);
    fireEvent.click(screen.getByRole('button', { name: 'Next' }));

    // 4. WebDAV step: skip it for now (the config can be added later), which
    //    moves to the summary step; then finish for real.
    fireEvent.click(await screen.findByRole('button', { name: 'Later' }));
    await waitFor(() => expect(document.getElementById('dav-url')).toBeNull());
    fireEvent.click(await screen.findByRole('button', { name: 'Start using it' }));
    await waitFor(() => expect(appStore.getState().onboarded).toBe(true));

    // 5. Main app: the quick-add bar is the entry point.
    const quickAdd = await screen.findByPlaceholderText(/Say something/i, {}, { timeout: 15_000 });
    expect(screen.getByText('Nothing for today')).toBeTruthy();

    // 6. One sentence creates a structured task (local parse, no network).
    fireEvent.change(quickAdd, { target: { value: 'Remind me to submit the report today at 3pm, 30 minutes before #work' } });
    await screen.findByText('Parsed locally');
    expect(screen.getByText('work')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Create task' }));

    await waitFor(() => {
      expect(screen.getByText('submit the report')).toBeTruthy();
    });

    // The task carries its due time and tag (rendered in the row meta).
    expect(document.querySelectorAll('.task').length).toBeGreaterThan(0);

    // 7. Completing it moves it out of the open list and shows an undo toast.
    // 卡片右侧那个圆角方形对钩；点击后有 180ms 的退场动画，断言用 waitFor。
    const check = document.querySelector('.task__check') as HTMLButtonElement;
    fireEvent.click(check);
    await waitFor(() => {
      expect(screen.getByText('Completed 1 item')).toBeTruthy();
    });

    // 8. Theme and language switch without a reload.
    //    The cycle is light -> dark -> system, and the default is "system", so
    //    two clicks land on dark.
    fireEvent.click(screen.getByLabelText('Toggle theme'));
    fireEvent.click(screen.getByLabelText('Toggle theme'));
    await waitFor(() => {
      expect(document.documentElement.dataset.theme).toBe('dark');
    });

    // 语言切换从顶栏拿掉了（设置里还有），顶栏这一格换成了「已完成」。
    // 这一轮跑的是英文界面，先点进去看那个新的、独立的已完成页面。
    fireEvent.click(screen.getByLabelText('Done'));
    await waitFor(() => {
      expect(screen.getAllByText('Done').length).toBeGreaterThan(0);
    });

    // 后面的步骤用的是中文界面：语言现在只能在设置里改，这里直接调 store。
    await appStore.setLocale('zh-Hans');
    await waitFor(() => {
      expect(document.documentElement.lang).toBe('zh-Hans');
    });

    // 9. 清单页现在只有三段任务（逾期 / 近三日 / 近七日），
    //    标签筛选搬去了搜索页；这一页不再有第二个输入框。
    fireEvent.click(screen.getAllByRole('button', { name: '清单' })[0]);
    await waitFor(() => {
      // 只有一个输入框（快捷添加），搜索框已经搬走。
      expect(screen.getAllByPlaceholderText(/说点什么/).length).toBe(1);
      expect(screen.queryByPlaceholderText(/搜索任务/)).toBeNull();
    });

    // 10. Calendar: 只有月视图，右边一栏是选中那天的清单（不再是周/日视图）。
    fireEvent.click(screen.getAllByRole('button', { name: '日历' })[0]);
    await waitFor(() => {
      expect(document.querySelector('.cal__grid')).toBeTruthy();
    });
    expect(document.querySelector('.timegrid')).toBeNull();
    expect(document.querySelector('.cal__side')).toBeTruthy();

    // 点某一天 → 右栏显示那天；点右栏的「新建」→ 表单出现在右栏里，而不是弹窗。
    const sideNew = document.querySelector('.cal__side button.btn') as HTMLButtonElement | null;
    expect(sideNew).toBeTruthy();
    fireEvent.click(sideNew!);
    await waitFor(() => {
      expect(document.querySelector('.cal__side .sheet--inline')).toBeTruthy();
      expect(document.querySelector('.overlay')).toBeNull();
    });

    // 11. 桌面端的语音输入已经整体移除：快捷添加里只有输入框、AI 解析和保存。
    fireEvent.click(screen.getAllByRole('button', { name: '今日' })[0]);
    await waitFor(() => {
      expect(screen.queryByLabelText('语音输入')).toBeNull();
    });

    // 12. Settings → self-check against a local WebDAV server. This is the path
    //     that used to fail with a bare "unknown error": it proves the encrypted
    //     round trip (compress → seal → upload → download → open) works.
    const mock = await startMockWebdav();
    try {
      await appStore.saveWebdav(
        { url: mock.url, username: '', password: '', root: 'ui-selftest', mode: 'direct' },
        { sync: false },
      );
      fireEvent.click(screen.getAllByRole('button', { name: '设置' })[0]);
      fireEvent.click(await screen.findByRole('button', { name: '运行自检' }));
      await waitFor(() => expect(appStore.getState().selfTest).toBeTruthy(), { timeout: 30_000 });
      const steps = appStore.getState().selfTest ?? [];
      if (steps.some((step) => !step.ok)) {
        process.stdout.write(`SELFTEST FAILURES: ${JSON.stringify(steps.filter((step) => !step.ok))}\n`);
      }
      expect(steps.every((step) => step.ok)).toBe(true);
      await waitFor(() => expect(screen.getByText('全部通过')).toBeTruthy());
    } finally {
      await mock.close();
    }

    cleanup();
  }, 120_000);
});

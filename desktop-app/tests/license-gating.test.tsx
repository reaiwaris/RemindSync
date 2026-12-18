/**
 * 授权降级的四件事：外观、强提醒、同步入口、激活恢复。
 *
 * 这里刻意不读 `FREE_FOR_DELIVERY`：所有权益判断都通过
 * `entitlementOf({ deliveryUnlocked: false })` 显式进入「真实收费模式」，
 * 所以交付期开关将来改成 false 时，这些断言仍然成立。
 */

import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, render } from '@testing-library/react';
import { TRIAL_DAYS, entitlementOf } from '../src/core/license';
import { defaultAppearance, defaultAppearanceSettings, resolveAppearanceSettings } from '../src/core/appearance';
import { ReminderScheduler, reminderStrength } from '../src/core/reminders';
import { SyncIndicator } from '../src/components/primitives';
import { SyncView } from '../src/views/SyncView';
import { SettingsView } from '../src/views/SettingsView';
import { appStore } from '../src/state/store';
import { MetaKey } from '../src/core/db';
import type { DataStore } from '../src/core/db';
import type { Task } from '../src/core/types';
import type { EntitlementStatus } from '../src/core/license';

const DAY = 24 * 3600 * 1000;
const NOW = Date.parse('2026-11-01T12:00:00Z');
const EXPIRED = new Date(NOW - TRIAL_DAYS * DAY).toISOString();

/** 用户亲手选过的一套外观，测试「存储值不能被动」。 */
const storedAppearance = {
  theme: 'dark' as const,
  density: 'compact' as const,
  visual: {
    background: 'data:image/png;base64,AAAA',
    blur: 24,
    cardAlpha: 0.8,
    largeAlpha: 0.9,
    radius: 22,
    glass: false,
    priorityHigh: '123456',
    priorityMedium: '234567',
    priorityLow: '345678',
    priorityNone: '456789',
  },
};

/** 未激活 + 试用结束（真实收费模式）。 */
const freeStatus = entitlementOf({
  licensed: false,
  trialStartedAt: EXPIRED,
  now: NOW,
  deliveryUnlocked: false,
});

/** 已激活（真实收费模式）。 */
const paidStatus = entitlementOf({
  licensed: true,
  trialStartedAt: EXPIRED,
  now: NOW,
  deliveryUnlocked: false,
});

describe('试用到期后的降级', () => {
  it('① 外观生效值回到默认，存储值原样保留', () => {
    expect(freeStatus.fullAccess).toBe(false);
    expect(freeStatus.canCustomizeAppearance).toBe(false);

    const effective = resolveAppearanceSettings(storedAppearance, freeStatus.fullAccess);
    expect(effective).toEqual(defaultAppearanceSettings);

    // 用户的选择没有被清掉：激活后还要用它。
    expect(storedAppearance.theme).toBe('dark');
    expect(storedAppearance.visual.radius).toBe(22);
    expect(storedAppearance.visual.background).toContain('data:image');
  });

  it('② 强提醒降级为普通通知（已排程的也按新权益重发）', async () => {
    expect(freeStatus.canStrongReminder).toBe(false);
    expect(reminderStrength(true, freeStatus.canStrongReminder)).toBe('normal');
    expect(reminderStrength(false, freeStatus.canStrongReminder)).toBe('normal');

    // 不仅纯函数：真的走一遍调度层，看下发给桌面壳的 payload。
    const sent: Array<{ strong?: boolean }> = [];
    (window as unknown as { remindsyncDesktop: unknown }).remindsyncDesktop = {
      isDesktop: true,
      notify: async () => true,
      scheduleReminders: async (items: Array<{ strong?: boolean }>) => {
        sent.push(...items);
        return { armed: items.length, received: items.length };
      },
    };

    let canStrong = freeStatus.canStrongReminder;
    const task: Task = {
      id: 'task-strong',
      listId: 'list-1',
      title: 'Standup',
      notes: '',
      due: { at: NOW + 3600_000, isAllDay: false, tz: null },
      recurrence: null,
      priority: 'none',
      tags: [],
      subtasks: [],
      reminders: [{ id: 'reminder-1', offsetSecs: 0, absolute: null }],
      status: 'todo',
      createdAt: NOW,
      completedAt: null,
      source: 'manual',
      strongReminder: true,
      order: 'a',
      deleted: false,
      deletedAt: null,
      updatedAt: NOW,
    };

    const scheduler = new ReminderScheduler({
      store: { firedAll: async () => [], firedPut: async () => undefined } as unknown as DataStore,
      getTasks: () => [task],
      getLocale: () => 'en',
      canStrongReminder: () => canStrong,
      now: () => NOW,
    });

    await scheduler.reschedule();
    expect(sent.length).toBeGreaterThan(0);
    expect(sent.at(-1)?.strong).toBe(false);

    // 激活后同一条已排程的提醒恢复强提醒，不需要用户重设。
    canStrong = paidStatus.canStrongReminder;
    await scheduler.reschedule();
    expect(sent.at(-1)?.strong).toBe(true);
  });

  it('③ fullAccess=false 时同步入口不渲染（不是灰显）', () => {
    const original = Object.getOwnPropertyDescriptor(appStore, 'entitlementStatus');
    const lockedStatus: EntitlementStatus = {
      ...freeStatus,
      canSync: false,
    };
    Object.defineProperty(appStore, 'entitlementStatus', {
      configurable: true,
      get: () => lockedStatus,
    });

    try {
      const indicator = render(<SyncIndicator />);
      expect(indicator.container.innerHTML).toBe('');
      cleanup();

      const page = render(<SyncView />);
      expect(page.container.innerHTML).toBe('');
      cleanup();

      // 设置页里的同步卡片：默认没有配置过 WebDAV，应当完全不出现；
      // 即便出现说明，也绝不能有「立即同步」按钮。
      const settings = render(<SettingsView />);
      expect(settings.container.querySelector('[data-sync-locked]')).toBeNull();
      expect(settings.container.textContent).not.toContain('立即同步');
      expect(settings.container.textContent).not.toContain('云同步需要激活');
      cleanup();
    } finally {
      if (original) Object.defineProperty(appStore, 'entitlementStatus', original);
      else delete (appStore as unknown as { entitlementStatus?: unknown }).entitlementStatus;
    }
  });

  it('④ 激活后外观、强提醒、同步全部恢复', () => {
    expect(paidStatus.fullAccess).toBe(true);
    expect(paidStatus.canSync).toBe(true);
    expect(paidStatus.canStrongReminder).toBe(true);

    // 存储值原样回来，不需要用户重设。
    expect(resolveAppearanceSettings(storedAppearance, paidStatus.fullAccess)).toEqual(storedAppearance);
    expect(reminderStrength(true, paidStatus.canStrongReminder)).toBe('strong');
  });

  /**
   * 模拟「把试用起点改到 3 天前再重启」：init 之后重新跑一遍许可载入，
   * 和启动时 loadLicense 走的是同一条路径。断言用户能看到的最终状态。
   */
  it('试用起点改为 3 天前：界面真实进入降级状态', async () => {
    await appStore.init();
    // 用户原来选过一套非默认外观，并已写进本地库。
    await appStore.setTheme('dark');
    await appStore.setDensity('compact');
    await appStore.setAppearance({ ...defaultAppearance, radius: 22, glass: false });

    const store = (appStore as unknown as { store: DataStore }).store;
    await store.setMeta(MetaKey.licenseTrial, EXPIRED);
    await appStore.loadLicense();
    // 解锁后会跑一次 startEngines：本地数据/提醒照常，同步引擎不启动。
    await (appStore as unknown as { startEngines: () => Promise<void> }).startEngines();

    const state = appStore.getState();
    // 生效值：默认外观。
    expect(state.theme).toBe('system');
    expect(state.density).toBe('standard');
    expect(state.appearance).toEqual(defaultAppearance);
    // 存储值：一样没丢。
    expect(state.storedTheme).toBe('dark');
    expect(state.storedDensity).toBe('compact');
    expect(state.storedAppearance.radius).toBe(22);
    expect(state.storedAppearance.glass).toBe(false);

    // 权益与后台：同步已被关掉。
    expect(appStore.entitlementStatus.fullAccess).toBe(false);
    expect(appStore.entitlementStatus.canSync).toBe(false);
    expect(appStore.getState().sync.lastError).toBe('license.sync_off');

    // 界面上同步入口真的不在了。
    const indicator = render(<SyncIndicator />);
    expect(indicator.container.innerHTML).toBe('');
    cleanup();

    // 设置页：没有同步卡片，许可证区块给出「停用了什么 / 仍可用什么 / 数据没丢」。
    const settings = render(<SettingsView />);
    // 「查看恢复码」入口已经从电脑端移除：12 词只在手机上生成，电脑只负责输入。
    expect(settings.container.querySelector('#about-recovery')).toBeNull();
    expect(settings.container.querySelector('[data-license-free="true"]')).toBeTruthy();
    expect(settings.container.textContent).toContain('Turned off');
    expect(settings.container.textContent).toContain('Nothing is lost');
    expect(settings.container.textContent).not.toContain('Sync now');
    cleanup();
  });

  /**
   * 走一次真实的验签 + 激活流程（用仓库里的测试私钥签码），确认三件事都恢复：
   * 外观回到用户存储值、强提醒权益回来、同步入口重新出现。
   */
  it('⑤ 真实激活后：外观、强提醒、同步入口全部恢复', async () => {
    const { createPrivateKey, sign } = await import('node:crypto');
    const { existsSync, readFileSync } = await import('node:fs');
    const keyPath = 'tools/keys/private_key.pem';
    if (!existsSync(keyPath)) return; // 没有测试私钥的环境跳过，不算失败。

    const payload = {
      v: 1,
      product: 'RemindSync',
      license_id: '550e8400-e29b-41d4-a716-446655440000',
      max_devices: 10,
      issued_at: '2026-11-01T00:00:00Z',
    };
    const bytes = Buffer.from(JSON.stringify(payload), 'utf8');
    const signature = sign(null, bytes, createPrivateKey(readFileSync(keyPath)));
    const b64 = (buf: Buffer) =>
      buf.toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    const code = `RSYNC1.${b64(bytes)}.${b64(signature)}`;

    await appStore.activateLicense(code);

    const state = appStore.getState();
    // 外观：用户原来的选择自动回来，不需要重设。
    expect(state.theme).toBe('dark');
    expect(state.density).toBe('compact');
    expect(state.storedAppearance.radius).toBe(22);
    expect(state.appearance.radius).toBe(22);
    expect(state.appearance.glass).toBe(false);
    // 权益：同步与强提醒都恢复。
    expect(appStore.entitlementStatus.fullAccess).toBe(true);
    expect(appStore.entitlementStatus.canSync).toBe(true);
    expect(appStore.entitlementStatus.canStrongReminder).toBe(true);

    // 同步入口重新渲染。
    const indicator = render(<SyncIndicator />);
    expect(indicator.container.querySelector('.sync')).toBeTruthy();
    cleanup();
  });
});

afterEach(() => {
  cleanup();
  delete (window as unknown as { remindsyncDesktop?: unknown }).remindsyncDesktop;
  // 这条文件里有一次真实 init()：把定时器和调度器收掉，避免残留句柄影响
  // 同一 worker 里的下一个测试文件。
  const internals = appStore as unknown as {
    scheduler?: { stop: () => void } | null;
    engine?: { stop: () => void } | null;
    tickTimer?: ReturnType<typeof setInterval> | null;
  };
  internals.scheduler?.stop();
  internals.scheduler = null;
  internals.engine?.stop();
  internals.engine = null;
  if (internals.tickTimer) {
    clearInterval(internals.tickTimer);
    internals.tickTimer = null;
  }
});

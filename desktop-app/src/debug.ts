/**
 * Console diagnostics.
 *
 * Exposes a small, read-mostly API on `window.remindsync` so a user (or a
 * headless browser driven over CDP) can answer "why did sync fail" without
 * opening devtools and reading a stack trace:
 *
 *   await remindsync.selfTest()   // step-by-step check, returns the failing step
 *   remindsync.state()            // sync state, error text, recent log
 *   remindsync.copyDiagnostics()  // everything above as text, ready to paste
 *
 * It deliberately cannot read task content: `state()` reports counts and
 * configuration, never titles, notes or key material.
 */

import { appStore } from './state/store';
import { APP_VERSION } from './version';
import { computeDashboard } from './core/stats';
import { CATCH_UP_MS, HORIZON_DAYS, notificationPermission, notificationSupported } from './core/reminders';
import { reminderFireTimes } from './core/crdt';
import { desktopAvailable } from './desktop';
import { isNativeApp } from './native';
import type { DashboardData, SelfTestStep, WebdavConfig } from './core/types';

export interface DiagnosticsSnapshot {
  version: string;
  app: {
    hasVault: boolean;
    locked: boolean;
    onboarded: boolean;
    storage: 'indexeddb' | 'memory';
    locale: string;
    theme: string;
    counts: { tasks: number; open: number; lists: number; pending: number };
  };
  sync: {
    status: string;
    phase: string;
    lastSyncedAt: number | null;
    lastError: string | null;
    lastErrorDetail: string | null;
    retryCount: number;
    bytesLastRun: number;
    opsLastRun: number;
    log: Array<{ at: number; level: string; messageKey: string; reason?: string }>;
  };
  webdav: { url: string; root: string; mode: string; username: string; hasPassword: boolean } | null;
  ai: { enabled: boolean; baseUrl: string; model: string; hasKey: boolean; asrModel: string };
  voice: { state: string; errorKey: string | null };
  environment: { userAgent: string; online: boolean; sw: boolean; timezone: string };
}

function snapshot(): DiagnosticsSnapshot {
  const state = appStore.getState();
  const tasks = state.tasks.filter((task) => !task.deleted);
  return {
    version: APP_VERSION,
    app: {
      hasVault: state.hasVault,
      locked: state.locked,
      onboarded: state.onboarded,
      storage: state.storageKind,
      locale: state.locale,
      theme: state.resolvedTheme,
      counts: {
        tasks: tasks.length,
        open: tasks.filter((task) => task.status !== 'done').length,
        lists: state.lists.length,
        pending: state.sync.pendingCount,
      },
    },
    sync: {
      status: state.sync.status,
      phase: state.sync.phase,
      lastSyncedAt: state.sync.lastSyncedAt,
      lastError: state.sync.lastError,
      lastErrorDetail: state.sync.lastErrorDetail,
      retryCount: state.sync.retryCount,
      bytesLastRun: state.sync.bytesLastRun,
      opsLastRun: state.sync.opsLastRun,
      log: state.sync.log.map((entry) => ({
        at: entry.at,
        level: entry.level,
        messageKey: entry.messageKey,
        reason: entry.args?.reason === undefined ? undefined : String(entry.args.reason),
      })),
    },
    webdav: state.webdav
      ? {
          url: state.webdav.url,
          root: state.webdav.root,
          mode: state.webdav.mode,
          username: state.webdav.username,
          hasPassword: state.webdav.password.length > 0,
        }
      : null,
    ai: {
      enabled: state.ai.enabled,
      baseUrl: state.ai.baseUrl,
      model: state.ai.model,
      hasKey: state.ai.apiKey.length > 0,
      asrModel: state.ai.asrModel,
    },
    voice: { state: state.voice.state, errorKey: state.voice.errorKey },
    environment: {
      userAgent: typeof navigator === 'undefined' ? 'n/a' : navigator.userAgent,
      online: typeof navigator === 'undefined' ? true : navigator.onLine,
      sw: typeof navigator !== 'undefined' && 'serviceWorker' in navigator,
      timezone: Intl.DateTimeFormat().resolvedOptions().timeZone ?? 'UTC',
    },
  };
}

function formatDiagnostics(snap: DiagnosticsSnapshot): string {
  const lines: string[] = [
    `RemindSync diagnostics — v${snap.version}`,
    `time: ${new Date().toISOString()}`,
    `app: storage=${snap.app.storage} locale=${snap.app.locale} theme=${snap.app.theme} vault=${snap.app.hasVault} locked=${snap.app.locked} onboarded=${snap.app.onboarded}`,
    `data: tasks=${snap.app.counts.tasks} open=${snap.app.counts.open} lists=${snap.app.counts.lists} pending=${snap.app.counts.pending}`,
    `sync: status=${snap.sync.status} phase=${snap.sync.phase} ops=${snap.sync.opsLastRun} bytes=${snap.sync.bytesLastRun} retry=${snap.sync.retryCount}`,
    `lastSync: ${snap.sync.lastSyncedAt ? new Date(snap.sync.lastSyncedAt).toISOString() : 'never'}`,
    `lastError: ${snap.sync.lastError ?? 'none'}`,
    `lastErrorDetail: ${snap.sync.lastErrorDetail ?? 'none'}`,
    `webdav: ${snap.webdav ? `${snap.webdav.mode} ${snap.webdav.url} root=${snap.webdav.root} user=${snap.webdav.username} pass=${snap.webdav.hasPassword}` : 'not configured'}`,
    `ai: enabled=${snap.ai.enabled} base=${snap.ai.baseUrl || 'none'} model=${snap.ai.model || 'none'} key=${snap.ai.hasKey} asr=${snap.ai.asrModel || 'none'}`,
    `env: online=${snap.environment.online} sw=${snap.environment.sw} tz=${snap.environment.timezone}`,
    `ua: ${snap.environment.userAgent}`,
    'log (newest first):',
  ];
  for (const entry of snap.sync.log.slice(0, 20)) {
    lines.push(`  ${new Date(entry.at).toISOString()} [${entry.level}] ${entry.messageKey}${entry.reason ? ` — ${entry.reason}` : ''}`);
  }
  return lines.join('\n');
}

export interface RemindsyncDebugApi {
  version: string;
  state: () => DiagnosticsSnapshot;
  text: () => string;
  selfTest: () => Promise<SelfTestStep[]>;
  syncNow: () => Promise<void>;
  addTask: (title: string) => Promise<string>;
  createVault: (passphrase: string) => Promise<string[]>;
  unlock: (passphrase: string) => Promise<void>;
  setWebdav: (config: WebdavConfig) => Promise<void>;
  copyDiagnostics: () => Promise<string>;
  /** Finish the guided setup programmatically (automation / screenshots). */
  finishOnboarding: () => Promise<void>;
  /** Dashboard numbers as computed right now — handy when a chart looks wrong. */
  stats: (range?: '7d' | '30d' | 'all') => DashboardData;
  /**
   * Give a task a reminder a few seconds from now.
   *
   * Exists so the *delivery* path can be tested end to end (desktop: main-process
   * timers + OS toast; mobile: AlarmManager) without waiting for a real clock.
   * Returns the exact fire time.
   */
  scheduleTestReminder: (taskId: string, secondsFromNow?: number) => Promise<number>;
  /** Which delivery channel the current platform will use, and how many timers are armed. */
  notificationStatus: () => Promise<{
    channel: 'desktop' | 'native' | 'web' | 'none';
    armed: number | null;
    watched: number;
    permission: string;
    exactAlarms?: boolean;
  }>;
  /**
   * Why a task's reminder is (or is not) scheduled: the raw inputs and the
   * computed fire times. Exists because "my reminder never went off" is otherwise
   * impossible to answer without reading the task by hand.
   */
  reminderDiagnostics: () => Array<{
    taskId: string;
    title: string;
    status: string;
    deleted: boolean;
    dueAt: number | null;
    dueIsAllDay: boolean;
    reminders: Array<{ offsetSecs: number | null; absolute: number | null }>;
    computedFireTimes: number[];
    excludedBecause: string | null;
  }>;
  /**
   * Create demo tasks spread over the last few weeks and complete some of them.
   * Local-only, for visual checks of the dashboard; it writes real tasks, so it
   * is not something to run on a diary you care about.
   */
  seedDemoData: (count?: number) => Promise<number>;
}

declare global {
  interface Window {
    remindsync?: RemindsyncDebugApi;
  }
}

export function installDebugApi(): void {
  if (typeof window === 'undefined') return;
  const api: RemindsyncDebugApi = {
    version: APP_VERSION,
    state: snapshot,
    text: () => formatDiagnostics(snapshot()),
    selfTest: () => appStore.runSelfTest(),
    syncNow: async () => {
      await appStore.syncNow();
    },
    addTask: (title: string) => appStore.addTask({ title }),
    createVault: (passphrase: string) => appStore.createVault(passphrase),
    unlock: (passphrase: string) => appStore.unlock(passphrase),
    setWebdav: (config: WebdavConfig) => appStore.saveWebdav(config),
    copyDiagnostics: async () => {
      const text = formatDiagnostics(snapshot());
      try {
        await navigator.clipboard.writeText(text);
      } catch {
        /* clipboard may be blocked; the text is returned anyway */
      }
      return text;
    },
    finishOnboarding: () => appStore.completeOnboarding(),
    stats: (range = '7d') => {
      const state = appStore.getState();
      return computeDashboard(state.tasks, range, Date.now(), state.weekStartMonday);
    },
    scheduleTestReminder: async (taskId, secondsFromNow = 90) => {
      const at = Date.now() + Math.max(5, secondsFromNow) * 1000;
      await appStore.updateTask(taskId, {
        due: { at, isAllDay: false, tz: null },
        reminders: [{ id: `test-${at}`, offsetSecs: 0, absolute: null }],
      });
      await appStore.rescheduleReminders();
      return at;
    },
    notificationStatus: async () => {
      const state = appStore.getState();
      const armed = await appStore.armedReminderCount();
      return {
        channel: desktopAvailable() ? 'desktop' : isNativeApp() ? 'native' : notificationSupported() ? 'web' : 'none',
        armed,
        watched: state.watched.length,
        permission: String(notificationPermission()),
        exactAlarms: state.nativeNotifications.exactAlarms,
      };
    },
    reminderDiagnostics: () => {
      const state = appStore.getState();
      const now = Date.now();
      const horizon = now + HORIZON_DAYS * 24 * 3600 * 1000;
      return state.tasks.map((task) => {
        const due = task.due as { at?: number; isAllDay?: boolean } | null;
        const reminders = task.reminders.map((reminder) => ({
          offsetSecs: reminder.offsetSecs,
          absolute: reminder.absolute,
        }));
        let excludedBecause: string | null = null;
        if (task.deleted) excludedBecause = 'deleted';
        else if (task.status !== 'todo') excludedBecause = `status=${task.status}`;
        else if (task.reminders.length === 0) excludedBecause = 'no reminders on the task';
        else if (!due?.at) excludedBecause = 'no due date (an offset reminder needs one)';
        const computed =
          excludedBecause === null
            ? reminderFireTimes(task, now - CATCH_UP_MS, horizon, 64).map((fire) => fire.fireAt)
            : [];
        if (excludedBecause === null && computed.length === 0) excludedBecause = 'fire times fall outside the 30-day window';
        return {
          taskId: task.id,
          title: task.title,
          status: task.status,
          deleted: task.deleted,
          dueAt: due?.at ?? null,
          dueIsAllDay: due?.isAllDay === true,
          reminders,
          computedFireTimes: computed,
          excludedBecause,
        };
      });
    },
    seedDemoData: async (count = 24) => {
      // Never double-seed: repeated automation runs would otherwise pile up
      // hundreds of demo tasks in the profile.
      const existing = appStore.getState().tasks.filter((task) => !task.deleted).length;
      if (existing > 5) return 0;
      const topics = [
        '提交季度报告',
        '和张总 review 方案',
        '给妈妈打电话',
        '买咖啡豆',
        '跑步 5 公里',
        '读《深度工作》',
        '整理桌面文件',
        '预约体检',
        '写周报',
        '核对账单',
        '学习 Rust 所有权',
        '整理照片',
      ];
      const tags = ['工作', '个人', '阅读', '健康'];
      const day = 24 * 3600 * 1000;
      const created: string[] = [];
      for (let index = 0; index < count; index += 1) {
        const title = topics[index % topics.length];
        const id = await appStore.addTask({
          title,
          tags: [tags[index % tags.length]],
          priority: index % 5 === 0 ? 'high' : index % 3 === 0 ? 'medium' : 'none',
          due: { at: Date.now() + ((index % 9) - 3) * day + 9 * 3600 * 1000, isAllDay: false, tz: null },
        });
        created.push(id);
      }
      // Spread completions over the last three weeks so the calendar has shape.
      for (let index = 0; index < created.length; index += 1) {
        if (index % 3 === 2) continue;
        await appStore.updateTask(created[index], {
          status: 'done',
          completedAt: Date.now() - ((index * 7) % 20) * day - index * 3600 * 1000,
        });
      }
      return created.length;
    },
  };
  window.remindsync = api;
}

/**
 * Reminder scheduling — the product's lifeline, and deliberately independent of
 * sync: sync decides *when a new task shows up*, notification scheduling decides
 * *whether the alarm rings on time*.
 *
 * Strategy (rolling window):
 *  - the full task set is local, so the whole plan can be recomputed at any time
 *  - always keep the next 30 days registered, capped at the platform limit
 *  - recompute on every mutation, on resume, on timezone/clock change
 *  - a fired reminder is recorded, so it can never fire twice
 *
 * Honest platform limits: a web app can only raise notifications while a page or
 * service worker is alive. We therefore (a) use Notification Triggers where the
 * browser has them, (b) catch up on reminders missed while the app was closed,
 * and (c) let the user export an .ics calendar whose alarms are delivered by the
 * OS instead — see ics.ts.
 */

import { reminderFireTimes } from './crdt';
import type { ResolvedLocale } from '../i18n';
import type { FiredRecord } from './db';
import type { DataStore } from './db';
import type { NotificationPlanItem, Task } from './types';
import { currentTimezone } from './time';
import { desktopAvailable, desktopNotify, scheduleDesktopReminders } from '../desktop';
import { isNativeApp, nativeNotificationPermission, requestNativeNotificationPermission, scheduleNativeReminders, showNativeNotification } from '../native';
import { playSound, type SoundMode } from '../audio';

export const HORIZON_DAYS = 30;
export const PLATFORM_LIMIT = 64;
/** Reminders missed by less than this while the app was closed still fire. */
export const CATCH_UP_MS = 90 * 60 * 1000;

export interface PlanOptions {
  horizonDays?: number;
  cap?: number;
}

/**
 * 一条提醒实际该以什么强度发出。
 *
 * 存储值（用户是否勾了强提醒）和权益（是否已激活/试用中）是两件事：
 * 关闭权益时强提醒必须**降级为普通系统通知**，而不是不响。纯函数，方便
 * 直接测「到期降级 / 激活恢复」。
 */
export type ReminderStrength = 'normal' | 'strong';

export function reminderStrength(storedStrong: boolean, canStrongReminder: boolean): ReminderStrength {
  return storedStrong && canStrongReminder ? 'strong' : 'normal';
}

export function buildNotificationPlan(tasks: Task[], now: number, opts: PlanOptions = {}): NotificationPlanItem[] {
  const horizon = now + (opts.horizonDays ?? HORIZON_DAYS) * 24 * 3600 * 1000;
  const cap = opts.cap ?? PLATFORM_LIMIT;
  const items: NotificationPlanItem[] = [];
  for (const task of tasks) {
    if (task.deleted || task.status !== 'todo' || task.reminders.length === 0) continue;
    for (const fire of reminderFireTimes(task, now - CATCH_UP_MS, horizon, cap)) {
      items.push({
        taskId: task.id,
        taskTitle: task.title,
        reminderId: fire.reminderId,
        fireAt: fire.fireAt,
        strong: task.strongReminder === true,
      });
      if (items.length >= cap * 4) break;
    }
  }
  items.sort((a, b) => a.fireAt - b.fireAt);
  return items.slice(0, cap);
}

export function notificationSupported(): boolean {
  return typeof window !== 'undefined' && 'Notification' in window;
}

export function notificationPermission(): NotificationPermission | 'unsupported' {
  if (desktopAvailable()) return 'granted';
  if (isNativeApp()) return 'granted';
  if (!notificationSupported()) return 'unsupported';
  return Notification.permission;
}

/** The desktop shell can always deliver: notifications come from the OS. */
function canDeliverNotifications(): boolean {
  return desktopAvailable() || (notificationSupported() && Notification.permission === 'granted');
}

/** Chrome-only experimental API; used when present so alarms survive a closed tab. */
function triggersSupported(): boolean {
  return typeof window !== 'undefined' && 'showTrigger' in Notification.prototype && 'TimestampTrigger' in window;
}

interface TriggerCtor {
  new (timestamp: number): unknown;
}

export interface ReminderSchedulerOptions {
  store: DataStore;
  getTasks: () => Task[];
  /** Current UI language, for the notification body. */
  getLocale: () => ResolvedLocale;
  getTheme?: () => 'light' | 'dark';
  /** Which sound a reminder should make; defaults to the system notification sound. */
  getSound?: () => SoundMode;
  /**
   * 强提醒权益。返回 false 时，所有强提醒都按普通系统通知发出——已排程的
   * 也一样，因为每次 reschedule 都会重新算一遍。
   */
  canStrongReminder?: () => boolean;
  onFired?: (item: NotificationPlanItem) => void;
  onMissed?: (items: NotificationPlanItem[]) => void;
  now?: () => number;
}

export class ReminderScheduler {
  private timers = new Map<string, ReturnType<typeof setTimeout>>();
  private watched: NotificationPlanItem[] = [];
  private tick: ReturnType<typeof setInterval> | null = null;
  private lastClockCheck = 0;
  private lastTimezone = currentTimezone();
  private fired = new Set<string>();
  /** How many timers the desktop shell has armed; surfaced in diagnostics. */
  private lastArmedCount: number | null = null;

  /** Timers armed in the native shell (null when the platform has none). */
  get armedCount(): number | null {
    return this.lastArmedCount;
  }
  private started = false;

  constructor(private readonly opts: ReminderSchedulerOptions) {}

  private now(): number {
    return this.opts.now ? this.opts.now() : Date.now();
  }

  private key(item: NotificationPlanItem): string {
    return `${item.taskId}:${item.reminderId}:${item.fireAt}`;
  }

  /** 这条提醒当前该不该以强提醒发出（存储值 + 权益）。 */
  private isStrong(item: NotificationPlanItem): boolean {
    const canStrong = this.opts.canStrongReminder ? this.opts.canStrongReminder() : true;
    return reminderStrength(item.strong === true, canStrong) === 'strong';
  }

  async start(): Promise<void> {
    if (this.started) return;
    this.started = true;
    const records = await this.opts.store.firedAll();
    for (const record of records) this.fired.add(record.id);
    await this.reschedule();
    this.tick = setInterval(() => void this.onTick(), 30_000);
    if (typeof document !== 'undefined') {
      document.addEventListener('visibilitychange', this.onVisible);
      window.addEventListener('focus', this.onVisible);
    }
  }

  stop(): void {
    this.started = false;
    for (const timer of this.timers.values()) clearTimeout(timer);
    this.timers.clear();
    if (this.tick) clearInterval(this.tick);
    this.tick = null;
    if (typeof document !== 'undefined') {
      document.removeEventListener('visibilitychange', this.onVisible);
      window.removeEventListener('focus', this.onVisible);
    }
  }

  private onVisible = () => {
    if (document.visibilityState === 'visible') void this.reschedule();
  };

  private async onTick(): Promise<void> {
    const now = this.now();
    // Detect clock jumps (device time tampering) and timezone changes: both
    // invalidate every computed fire time, so recompute immediately.
    if (this.lastClockCheck && Math.abs(now - this.lastClockCheck - 30_000) > 20_000) {
      await this.reschedule();
    }
    const tz = currentTimezone();
    if (tz !== this.lastTimezone) {
      this.lastTimezone = tz;
      await this.reschedule();
    }
    this.lastClockCheck = now;
    await this.fireDue();
  }

  /** Recompute the rolling window and arm timers for the near future. */
  async reschedule(): Promise<number> {
    const now = this.now();
    const tasks = this.opts.getTasks();
    const plan = buildNotificationPlan(tasks, now);
    this.watched = plan;

    // Mobile: hand the whole window to the OS. Android's AlarmManager fires the
    // reminders even when the app is closed, which timers in a page cannot do.
    if (isNativeApp()) {
      const permission = await nativeNotificationPermission();
      if (permission === 'granted' || permission === 'prompt') {
        const label = this.opts.getLocale() === 'zh-Hans' ? '任务提醒' : 'Task reminder';
        await scheduleNativeReminders(
          plan.map((item) => ({
            key: this.key(item),
            title: item.taskTitle || label,
            body: new Date(item.fireAt).toLocaleTimeString(this.opts.getLocale() === 'zh-Hans' ? 'zh-Hans-CN' : 'en-US', {
              hour: '2-digit',
              minute: '2-digit',
            }),
            at: item.fireAt,
            taskId: item.taskId,
            strong: this.isStrong(item),
          })),
        );
      }
      return plan.length;
    }

    for (const timer of this.timers.values()) clearTimeout(timer);
    this.timers.clear();

    if (!canDeliverNotifications()) return plan.length;

    // Desktop: the shell schedules and delivers these itself. Renderer timers are
    // throttled while the window is hidden (the tray-app default), and Electron
    // has no Notification Triggers, so anything beyond a few hours would simply
    // never fire. The main process uses Node timers and posts the toast directly.
    if (desktopAvailable()) {
      const zh = this.opts.getLocale() === 'zh-Hans';
      const armed = await scheduleDesktopReminders(
        plan.map((item) => ({
          key: this.key(item),
          fireAt: item.fireAt,
          title: item.taskTitle || (zh ? '任务提醒' : 'Task reminder'),
          body: new Date(item.fireAt).toLocaleTimeString(zh ? 'zh-Hans-CN' : 'en-US', { hour: '2-digit', minute: '2-digit' }),
          taskId: item.taskId,
          sound: this.opts.getSound?.() ?? 'system',
          strong: this.isStrong(item),
        })),
      );
      this.lastArmedCount = armed;
      await this.fireDue();
      return plan.length;
    }

    const triggerCtor = (globalThis as { TimestampTrigger?: TriggerCtor }).TimestampTrigger;
    const useTriggers = triggersSupported() && triggerCtor;

    for (const item of plan) {
      const key = this.key(item);
      if (this.fired.has(key)) continue;
      const delay = item.fireAt - now;
      if (delay <= 0) continue;
      // Far-future items only get a trigger (if available); near ones get timers.
      if (delay > 6 * 3600 * 1000) {
        if (useTriggers) this.registerTrigger(item, new triggerCtor(item.fireAt));
        continue;
      }
      const timer = setTimeout(() => void this.fire(item), delay);
      this.timers.set(key, timer);
    }
    await this.fireDue();
    return plan.length;
  }

  private async fireDue(): Promise<void> {
    const now = this.now();
    const due = this.watched.filter((item) => item.fireAt <= now && now - item.fireAt <= CATCH_UP_MS);
    for (const item of due) await this.fire(item);
    const missed = this.watched.filter((item) => item.fireAt < now - CATCH_UP_MS && !this.fired.has(this.key(item)));
    if (missed.length > 0) {
      const records: FiredRecord[] = missed.map((item) => ({
        id: this.key(item),
        taskId: item.taskId,
        reminderId: item.reminderId,
        fireAt: item.fireAt,
        firedAt: now,
      }));
      await this.opts.store.firedPut(records);
      for (const record of records) this.fired.add(record.id);
      this.opts.onMissed?.(missed);
    }
  }

  /** Record a reminder the native shell already delivered, so it is not repeated. */
  async markDelivered(key: string, taskId: string): Promise<void> {
    if (this.fired.has(key)) return;
    this.fired.add(key);
    const item = this.watched.find((candidate) => this.key(candidate) === key);
    await this.opts.store.firedPut([
      {
        id: key,
        taskId,
        reminderId: item?.reminderId ?? '',
        fireAt: item?.fireAt ?? this.now(),
        firedAt: this.now(),
      },
    ]);
  }

  private async fire(item: NotificationPlanItem): Promise<void> {
    const key = this.key(item);
    if (this.fired.has(key)) return;
    this.fired.add(key);
    const timer = this.timers.get(key);
    if (timer) {
      clearTimeout(timer);
      this.timers.delete(key);
    }
    await this.opts.store.firedPut([
      { id: key, taskId: item.taskId, reminderId: item.reminderId, fireAt: item.fireAt, firedAt: this.now() },
    ]);
    const title = item.taskTitle || (this.opts.getLocale() === 'zh-Hans' ? '任务提醒' : 'Task reminder');
    const body = new Date(item.fireAt).toLocaleTimeString(this.opts.getLocale() === 'zh-Hans' ? 'zh-Hans-CN' : 'en-US', {
      hour: '2-digit',
      minute: '2-digit',
    });

    const sound = this.opts.getSound?.() ?? 'system';

    // Desktop shell first: an OS notification fires even with the window closed,
    // which is the whole point of running the app in the tray.
    const delivered = await desktopNotify({ title, body, taskId: item.taskId, sound, strong: this.isStrong(item) });
    if (!delivered && isNativeApp()) {
      // Mobile: the notification was scheduled with the OS ahead of time, so the
      // only thing left to do here is play the app tone if the user asked for it.
      playSound(sound);
      this.opts.onFired?.(item);
      return;
    }
    playSound(sound);
    if (!delivered && notificationSupported() && Notification.permission === 'granted') {
      try {
        const registration = await navigator.serviceWorker?.getRegistration();
        const options: NotificationOptions = {
          body,
          tag: key,
          silent: sound !== 'system',
          // 强提醒：浏览器在用户处理前不自动收起；降级时就是普通通知。
          requireInteraction: this.isStrong(item),
          data: { taskId: item.taskId, url: `./#task=${item.taskId}` },
          icon: './icons/icon-192.png',
          badge: './icons/badge.png',
        };
        if (registration) await registration.showNotification(title, options);
        else new Notification(title, options);
      } catch {
        /* a blocked notification must not break the scheduler */
      }
    }
    this.opts.onFired?.(item);
  }

  private registerTrigger(item: NotificationPlanItem, trigger: unknown): void {
    const title = item.taskTitle;
    try {
      void navigator.serviceWorker?.getRegistration().then((registration) => {
        if (!registration) return;
        void registration.showNotification(title, {
          tag: this.key(item),
          data: { taskId: item.taskId },
          requireInteraction: this.isStrong(item),
          // eslint-disable-next-line @typescript-eslint/no-explicit-any
          showTrigger: trigger,
        } as NotificationOptions);
      });
    } catch {
      /* triggers are a progressive enhancement */
    }
  }

  async requestPermission(): Promise<NotificationPermission | 'unsupported'> {
    if (isNativeApp()) {
      const granted = await requestNativeNotificationPermission();
      if (granted) await this.reschedule();
      return granted ? 'granted' : 'denied';
    }
    if (!notificationSupported()) return 'unsupported';
    const result = await Notification.requestPermission();
    if (result === 'granted') await this.reschedule();
    return result;
  }

  /** Used by the settings "send a test notification" button. */
  async sendTestNotification(): Promise<boolean> {
    const zh = this.opts.getLocale() === 'zh-Hans';
    const body = zh ? '提醒通道正常，任务到点会准时通知你。' : 'Notifications are working. Reminders will arrive on time.';
    const sound = this.opts.getSound?.() ?? 'system';
    if (await desktopNotify({ title: 'RemindSync', body, sound })) {
      playSound(sound);
      return true;
    }
    if (isNativeApp()) return showNativeNotification('RemindSync', body);
    if (!notificationSupported() || Notification.permission !== 'granted') return false;
    playSound(sound);
    const registration = await navigator.serviceWorker?.getRegistration();
    const options: NotificationOptions = { body, tag: 'remindsync-test', icon: './icons/icon-192.png' };
    if (registration) await registration.showNotification('RemindSync', options);
    else new Notification('RemindSync', options);
    return true;
  }

  getWatched(): NotificationPlanItem[] {
    return this.watched;
  }
}

export interface ServiceWorkerHooks {
  /** Called when a newer worker has installed and is waiting to take over. */
  onUpdateReady?: () => void;
  /** Cache-busts the worker URL so a rebuilt app is never stuck behind it. */
  version?: string;
}

/**
 * Register the service worker and watch for a newer build.
 *
 * A stale worker serving an old `index.html` is how a user ends up running code
 * that has already been fixed, so updates are actively looked for: the worker
 * URL carries the app version, `updateViaCache: 'none'` skips the HTTP cache,
 * `update()` runs at boot, and an installed-but-waiting worker is reported to
 * the UI.
 */
export async function registerServiceWorker(hooks: ServiceWorkerHooks = {}): Promise<ServiceWorkerRegistration | null> {
  if (typeof navigator === 'undefined' || !('serviceWorker' in navigator)) return null;
  try {
    const url = hooks.version ? `./sw.js?v=${encodeURIComponent(hooks.version)}` : './sw.js';
    const registration = await navigator.serviceWorker.register(url, { scope: './', updateViaCache: 'none' });

    const reportWaiting = () => {
      if (registration.waiting && navigator.serviceWorker.controller) hooks.onUpdateReady?.();
    };
    reportWaiting();

    registration.addEventListener('updatefound', () => {
      const installing = registration.installing;
      if (!installing) return;
      installing.addEventListener('statechange', () => {
        if (installing.state === 'installed') reportWaiting();
      });
    });

    void registration.update().catch(() => undefined);
    return registration;
  } catch {
    return null;
  }
}

/**
 * Wipe the page caches and reload — the escape hatch for "I updated but the old
 * interface is still here". Task data lives in IndexedDB and on the drive, so
 * nothing user-visible is lost.
 */
export async function forceReloadLatest(): Promise<void> {
  if (typeof navigator === 'undefined') return;
  try {
    const registration = await navigator.serviceWorker?.getRegistration();
    await registration?.update();
    // Let a waiting worker activate, then drop every cache so the next load is
    // fetched fresh from the local relay.
    registration?.waiting?.postMessage({ type: 'skip-waiting' });
    if (typeof caches !== 'undefined') {
      const keys = await caches.keys();
      await Promise.all(keys.map((key) => caches.delete(key)));
    }
  } catch {
    /* reload anyway */
  }
  window.location.reload();
}

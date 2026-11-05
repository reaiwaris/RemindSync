/**
 * Native (Capacitor) integration for the web client.
 *
 * The same codebase runs in a browser, in the Electron shell and as an Android
 * app. This module is the only place that knows about the mobile shell, and
 * everything degrades to a no-op elsewhere.
 *
 * Two capabilities matter on a phone, and both fix a real limitation of the web
 * build:
 *
 *  - **Scheduled OS notifications.** Capacitor's LocalNotifications uses
 *    Android's AlarmManager, so a reminder fires even when the app is closed and
 *    the device is asleep — the browser could only ring while a page was alive.
 *  - **Native HTTP.** The relay exists because browsers cannot talk to a WebDAV
 *    host cross-origin. With `CapacitorHttp` enabled, requests go through
 *    Android's own HTTP stack, so the phone talks to the drive directly and no
 *    local server is needed.
 */

import { Capacitor, registerPlugin } from '@capacitor/core';

/**
 * The Keychain bridge implemented in ios/App/App/RemindSyncKeychainPlugin.swift.
 * Mirrors the desktop shell's device-key API so the "stay unlocked on this
 * device" feature has one implementation in the web layer and two thin native
 * backends.
 */
interface KeychainPlugin {
  isAvailable(): Promise<{ available: boolean }>;
  saveDeviceKey(options: { value: string }): Promise<{ saved: boolean }>;
  loadDeviceKey(): Promise<{ value?: string | null }>;
  clearDeviceKey(): Promise<{ cleared: boolean }>;
}

const Keychain = registerPlugin<KeychainPlugin>('RemindSyncKeychain');

/** True when the iOS/Keychain-backed secret store can be used. */
export async function keychainAvailable(): Promise<boolean> {
  if (nativePlatform() !== 'ios') return false;
  try {
    const result = await Keychain.isAvailable();
    return result.available === true;
  } catch {
    return false;
  }
}

export async function keychainSave(value: string): Promise<boolean> {
  try {
    const result = await Keychain.saveDeviceKey({ value });
    return result.saved === true;
  } catch {
    return false;
  }
}

export async function keychainLoad(): Promise<string | null> {
  try {
    const result = await Keychain.loadDeviceKey();
    return result.value ?? null;
  } catch {
    return null;
  }
}

export async function keychainClear(): Promise<boolean> {
  try {
    const result = await Keychain.clearDeviceKey();
    return result.cleared === true;
  } catch {
    return false;
  }
}

export function isNativeApp(): boolean {
  try {
    return Capacitor.isNativePlatform();
  } catch {
    return false;
  }
}

export function nativePlatform(): 'android' | 'ios' | 'web' {
  try {
    const platform = Capacitor.getPlatform();
    return platform === 'android' || platform === 'ios' ? platform : 'web';
  } catch {
    return 'web';
  }
}

export const isAndroid = (): boolean => nativePlatform() === 'android';

/* ------------------------------------------------------------------ */
/* Scheduled notifications                                             */
/* ------------------------------------------------------------------ */

type LocalNotificationsModule = typeof import('@capacitor/local-notifications');
let modulePromise: Promise<LocalNotificationsModule> | null = null;

function notifications(): Promise<LocalNotificationsModule> {
  if (!modulePromise) modulePromise = import('@capacitor/local-notifications');
  return modulePromise;
}

/** Android notification channel id used for ordinary reminders. */
export const REMINDER_CHANNEL = 'reminders-normal';
/** 强提醒使用单独的高优先级通道；未授权时不会走到这里。 */
export const STRONG_REMINDER_CHANNEL = 'reminders-strong';

/** Android requires a 32-bit int id; derive a stable one from our string key. */
export function nativeNotificationId(key: string): number {
  let hash = 2166136261;
  for (let index = 0; index < key.length; index += 1) {
    hash ^= key.charCodeAt(index);
    hash = Math.imul(hash, 16777619);
  }
  // Keep it positive and inside the signed 32-bit range Android accepts.
  return Math.abs(hash | 0) % 2147483647;
}

export interface NativeReminder {
  key: string;
  title: string;
  body: string;
  at: number;
  taskId: string;
  /** 是否以强提醒通道发出；由调度层按权益算好。 */
  strong?: boolean;
}

export async function nativeNotificationPermission(): Promise<'granted' | 'denied' | 'prompt' | 'unsupported'> {
  if (!isNativeApp()) return 'unsupported';
  try {
    const { LocalNotifications } = await notifications();
    const status = await LocalNotifications.checkPermissions();
    return status.display as 'granted' | 'denied' | 'prompt';
  } catch {
    return 'unsupported';
  }
}

export async function requestNativeNotificationPermission(): Promise<boolean> {
  if (!isNativeApp()) return false;
  try {
    const { LocalNotifications } = await notifications();
    const status = await LocalNotifications.requestPermissions();
    return status.display === 'granted';
  } catch {
    return false;
  }
}

/**
 * Replace the whole pending schedule with `items`.
 *
 * Wholesale replacement (rather than a diff) keeps this idempotent: the caller
 * recomputes the rolling window after every change, and the OS ends up with
 * exactly that set. Cancelling an id that is not scheduled is harmless.
 */
export async function scheduleNativeReminders(items: NativeReminder[]): Promise<number> {
  if (!isNativeApp()) return 0;
  try {
    const { LocalNotifications } = await notifications();

    const pending = await LocalNotifications.getPending();
    if (pending.notifications.length > 0) {
      await LocalNotifications.cancel({ notifications: pending.notifications.map((n) => ({ id: n.id })) });
    }

    if (items.length === 0) return 0;

    await LocalNotifications.createChannel({
      id: REMINDER_CHANNEL,
      name: '任务提醒',
      description: '任务的到点提醒',
      importance: 4,
      visibility: 1,
      vibration: true,
    });

    await LocalNotifications.createChannel({
      id: STRONG_REMINDER_CHANNEL,
      name: '强提醒',
      description: '需要激活的强提醒：更高优先级，直到你处理为止',
      importance: 5,
      visibility: 1,
      vibration: true,
    });

    await LocalNotifications.schedule({
      notifications: items.map((item) => ({
        id: nativeNotificationId(item.key),
        title: item.title,
        body: item.body,
        channelId: item.strong === true ? STRONG_REMINDER_CHANNEL : REMINDER_CHANNEL,
        schedule: { at: new Date(item.at), allowWhileIdle: true },
        extra: { taskId: item.taskId, key: item.key },
        smallIcon: undefined,
      })),
    });
    return items.length;
  } catch {
    return 0;
  }
}

export async function cancelAllNativeReminders(): Promise<void> {
  if (!isNativeApp()) return;
  try {
    const { LocalNotifications } = await notifications();
    const pending = await LocalNotifications.getPending();
    if (pending.notifications.length > 0) {
      await LocalNotifications.cancel({ notifications: pending.notifications.map((n) => ({ id: n.id })) });
    }
  } catch {
    /* nothing to cancel */
  }
}

/** Show an immediate native notification (used by the settings test button). */
export async function showNativeNotification(title: string, body: string): Promise<boolean> {
  if (!isNativeApp()) return false;
  try {
    const { LocalNotifications } = await notifications();
    await LocalNotifications.schedule({
      notifications: [
        {
          id: nativeNotificationId(`test-${Date.now()}`),
          title,
          body,
          channelId: REMINDER_CHANNEL,
          schedule: { at: new Date(Date.now() + 250) },
        },
      ],
    });
    return true;
  } catch {
    return false;
  }
}

/* ------------------------------------------------------------------ */
/* One-time mobile setup                                               */
/* ------------------------------------------------------------------ */

export interface NativeNotificationSetup {
  granted: boolean;
  /** Android 12+: exact alarms need their own permission, granted in Settings. */
  exactAlarms: boolean;
  /** Android 13+: the OS only shows the permission dialog in the foreground. */
  needsSettings: boolean;
}

/**
 * Ask for the notification permission, create the channel, and report the
 * exact-alarm state.
 *
 * Two Android realities drive this:
 *   - the permission dialog can only appear while the app is in the foreground,
 *     so it has to be requested at launch rather than from a timer;
 *   - from Android 12 an app needs "Alarms & reminders" to fire at an exact
 *     minute. Without it the system batches delivery, which is what "the
 *     reminder never arrived" usually means.
 *
 * The channel also owns the sound. Android lets the user pick it per channel, so
 * the app deliberately exposes no sound picker of its own — the system one is
 * authoritative.
 */
export async function ensureNativeNotificationSetup(): Promise<NativeNotificationSetup> {
  const result: NativeNotificationSetup = { granted: false, exactAlarms: true, needsSettings: false };
  if (!isNativeApp()) return result;
  try {
    const { LocalNotifications } = await notifications();

    const current = await LocalNotifications.checkPermissions();
    result.granted = current.display === 'granted';
    if (!result.granted) {
      const requested = await LocalNotifications.requestPermissions();
      result.granted = requested.display === 'granted';
    }
    result.needsSettings = !result.granted;

    await LocalNotifications.createChannel({
      id: REMINDER_CHANNEL,
      name: '任务提醒',
      description: '任务的到点提醒（声音与震动由系统通知设置决定）',
      importance: 4,
      visibility: 1,
      vibration: true,
    });

    await LocalNotifications.createChannel({
      id: STRONG_REMINDER_CHANNEL,
      name: '强提醒',
      description: '需要激活的强提醒：更高优先级，直到你处理为止',
      importance: 5,
      visibility: 1,
      vibration: true,
    });

    // Present on Android 12+, absent elsewhere — never let it break setup.
    const check = (LocalNotifications as unknown as { checkExactNotificationSetting?: () => Promise<{ exact_alarm?: string }> })
      .checkExactNotificationSetting;
    if (typeof check === 'function') {
      const state = await check.call(LocalNotifications);
      result.exactAlarms = state?.exact_alarm !== 'denied';
    }
  } catch {
    /* setup is best-effort; the settings screen shows what is missing */
  }
  return result;
}

/** Send the user to the OS screen for exact alarms / notification permission. */
export async function openExactAlarmSettings(): Promise<void> {
  if (!isNativeApp()) return;
  try {
    const { LocalNotifications } = await notifications();
    const open = (LocalNotifications as unknown as { changeExactNotificationSetting?: () => Promise<void> })
      .changeExactNotificationSetting;
    if (typeof open === 'function') {
      await open.call(LocalNotifications);
      return;
    }
  } catch {
    /* fall through to the app's own settings page */
  }
  try {
    const { App: CapacitorApp } = await import('@capacitor/app');
    void CapacitorApp;
  } catch {
    /* nothing else to try */
  }
}

/** Tapping a notification opens the task it belongs to. */
export async function onNativeNotificationTap(handler: (taskId: string) => void): Promise<() => void> {
  if (!isNativeApp()) return () => undefined;
  try {
    const { LocalNotifications } = await notifications();
    const handle = await LocalNotifications.addListener('localNotificationActionPerformed', (event) => {
      const taskId = (event.notification.extra as { taskId?: string } | undefined)?.taskId;
      if (taskId) handler(taskId);
    });
    return () => {
      void handle.remove();
    };
  } catch {
    return () => undefined;
  }
}

/* ------------------------------------------------------------------ */
/* Android back button                                                 */
/* ------------------------------------------------------------------ */

/**
 * Route the hardware back button through the app's own navigation.
 *
 * The handler returns true when it consumed the press (closing a sheet, leaving a
 * detail view). Returning false lets Android do its default: leave the app. This
 * is the difference between "back closes the dialog" and "back throws the user
 * out of the app mid-edit".
 */
export async function onAndroidBackButton(handler: () => boolean): Promise<() => void> {
  if (!isAndroid()) return () => undefined;
  try {
    const { App: CapacitorApp } = await import('@capacitor/app');
    const handle = await CapacitorApp.addListener('backButton', () => {
      if (!handler()) void CapacitorApp.exitApp();
    });
    return () => {
      void handle.remove();
    };
  } catch {
    return () => undefined;
  }
}

export async function exitNativeApp(): Promise<void> {
  if (!isNativeApp()) return;
  try {
    const { App: CapacitorApp } = await import('@capacitor/app');
    await CapacitorApp.exitApp();
  } catch {
    /* nothing to do */
  }
}

/**
 * Desktop (Electron) integration for the web client.
 *
 * The app is one codebase: this module is the only place that knows it might be
 * running inside the desktop shell. Everything degrades gracefully — in a plain
 * browser `desktopAvailable()` is false and the caller keeps using the web APIs.
 *
 * Why prefer the native path when it exists:
 *   - notifications come from the OS, so a reminder still fires after the window
 *     is closed (the app stays in the tray) — the single biggest reliability gap
 *     of the browser build;
 *   - launch-at-login and close-to-tray are real OS settings, not suggestions.
 */

import type { SoundMode } from './audio';
import type { LanServerStatus } from './core/lan';

export interface DesktopInfo {
  platform: string;
  version: string;
  electron: string;
  closeToTray: boolean;
  openAtLogin: boolean;
  notificationsSupported: boolean;
  /** True when the OS offers a keyring we can encrypt the device key with. */
  secureStorage: boolean;
  /** True when the master key is currently stored for automatic unlock. */
  stayUnlocked: boolean;
  /** True when this launch registered the app to start with the OS. */
  firstRunApplied: boolean;
  /** True when this launch is the hidden autostart: there is no visible window. */
  startedHidden: boolean;
  /** Absolute path of the running executable (what autostart points at). */
  loginItemPath: string;
}

/**
 * What the renderer reports back to the shell after booting.
 *
 * The shell cannot see the vault, the lock state or the guided setup — only the
 * renderer can. A hidden autostart stays hidden for a normal launch, but shows
 * the window once when the app would otherwise be running with nothing to do.
 */
export interface StartupReport {
  /** True when setup cannot proceed without the user (no vault, or still locked). */
  needsWindow: boolean;
  state: {
    hasVault: boolean;
    locked: boolean;
    onboarded: boolean;
    syncStatus: string;
  };
}

export type DesktopCommandChannel =
  | 'quick-add'
  | 'sync-now'
  | 'open-task'
  | 'close-to-tray'
  | 'login-item'
  /** The main process fired a reminder; the renderer records it as delivered. */
  | 'reminder-fired'
  /** The shell asks the web layer to play a synthesised tone. */
  | 'play-sound'
  /** Window maximized / restored, so the drawn title bar can swap its icon. */
  | 'window-state';

export interface DesktopCommand {
  channel: DesktopCommandChannel;
  payload?: unknown;
}

/** How a reminder should sound. One definition, shared with the audio module. */
export type ReminderSound = SoundMode;

interface DesktopBridge {
  isDesktop: true;
  info: () => Promise<DesktopInfo>;
  notify: (payload: {
    title: string;
    body?: string;
    taskId?: string;
    silent?: boolean;
    sound?: ReminderSound;
    /** 强提醒：关键通知，用户处理前不自动消失。 */
    strong?: boolean;
  }) => Promise<boolean>;
  setOpenAtLogin: (enabled: boolean) => Promise<boolean>;
  setCloseToTray: (enabled: boolean) => Promise<boolean>;
  saveDeviceKey: (value: string) => Promise<boolean>;
  loadDeviceKey: () => Promise<string | null>;
  clearDeviceKey: () => Promise<boolean>;
  show: () => Promise<boolean>;
  /** Report the post-boot state; the shell decides whether a hidden window must appear. */
  reportStartup: (payload: StartupReport) => Promise<{ hidden: boolean; revealed: boolean }>;
  quit: () => Promise<boolean>;
  /** Drawn title bar: the OS frame is gone, these replace its buttons. */
  minimize: () => Promise<boolean>;
  /** Returns the state *after* toggling: true = maximized. */
  toggleMaximize: () => Promise<boolean>;
  /** Same semantics as the native close button (may hide to the tray). */
  close: () => Promise<boolean>;
  isMaximized: () => Promise<boolean>;
  /** Drive the native window frame (title bar colour) from the app theme. */
  setTheme: (mode: 'light' | 'dark' | 'system') => Promise<{ source: string; dark: boolean }>;
  getTheme: () => Promise<{ source: string; dark: boolean }>;
  /** Arm reminders in the main process (renderer timers get throttled). */
  scheduleReminders: (
    items: Array<{
      key: string;
      fireAt: number;
      title: string;
      body?: string;
      taskId?: string;
      sound?: ReminderSound;
      strong?: boolean;
    }>,
  ) => Promise<{ armed: number; received: number }>;
  clearReminders: () => Promise<{ cleared: number }>;
  /** True when the OS will really show notifications (Windows can switch them off). */
  notificationHealth: () => Promise<{ toastsEnabled: boolean; balloonFallback: boolean; settingsHint: string }>;
  /** Open an OS settings page (ms-settings:…). */
  openSystemSettings: (page: string) => Promise<boolean>;
  /** Start/update the LAN share server (main process owns port 48620). */
  lanStart: (payload: {
    deviceId: string;
    deviceName: string;
    fingerprint: string;
  }) => Promise<LanServerStatus>;
  lanStop: () => Promise<LanServerStatus>;
  lanStatus: () => Promise<LanServerStatus>;
  onCommand: (handler: (command: DesktopCommand) => void) => () => void;
}

declare global {
  interface Window {
    remindsyncDesktop?: DesktopBridge;
  }
}

export function desktopBridge(): DesktopBridge | null {
  if (typeof window === 'undefined') return null;
  return window.remindsyncDesktop ?? null;
}

export function desktopAvailable(): boolean {
  return desktopBridge() !== null;
}

export async function desktopInfo(): Promise<DesktopInfo | null> {
  const bridge = desktopBridge();
  if (!bridge) return null;
  try {
    return await bridge.info();
  } catch {
    return null;
  }
}

/** Native notification; returns false when the shell is unavailable. */
export async function desktopNotify(payload: {
  title: string;
  body?: string;
  taskId?: string;
  silent?: boolean;
  sound?: ReminderSound;
  strong?: boolean;
}): Promise<boolean> {
  const bridge = desktopBridge();
  if (!bridge) return false;
  try {
    return await bridge.notify(payload);
  } catch {
    return false;
  }
}

export async function setOpenAtLogin(enabled: boolean): Promise<boolean | null> {
  const bridge = desktopBridge();
  if (!bridge) return null;
  return bridge.setOpenAtLogin(enabled);
}

export async function setCloseToTray(enabled: boolean): Promise<boolean | null> {
  const bridge = desktopBridge();
  if (!bridge) return null;
  return bridge.setCloseToTray(enabled);
}

/**
 * Keep the native window frame in step with the app theme.
 *
 * The renderer only controls the page: the title bar, window frame and
 * scrollbars are the OS's. On Windows an app that switches to dark while its
 * title bar stays white looks broken, so the theme choice is forwarded to the
 * main process, which sets `nativeTheme.themeSource`.
 */
export async function setNativeTheme(mode: 'light' | 'dark' | 'system'): Promise<void> {
  const bridge = desktopBridge();
  if (!bridge?.setTheme) return;
  try {
    await bridge.setTheme(mode);
  } catch {
    /* the window frame is cosmetic; never let it break theme switching */
  }
}

/** What the native layer currently uses; diagnostics only. */
export async function nativeThemeState(): Promise<{ source: string; dark: boolean } | null> {
  const bridge = desktopBridge();
  if (!bridge?.getTheme) return null;
  try {
    return await bridge.getTheme();
  } catch {
    return null;
  }
}

/**
 * Whether the desktop shell can actually deliver a notification.
 *
 * Windows has a system-wide notification switch; when it is off, every toast is
 * discarded silently. The shell falls back to a tray balloon, so reminders still
 * arrive — but the user should know why they look different.
 */
export async function notificationHealth(): Promise<{
  toastsEnabled: boolean;
  balloonFallback: boolean;
  settingsHint: string;
} | null> {
  const bridge = desktopBridge();
  if (!bridge?.notificationHealth) return null;
  try {
    return await bridge.notificationHealth();
  } catch {
    return null;
  }
}

/** Open a Windows settings page (e.g. ms-settings:notifications). */
export async function openSystemSettings(page: string): Promise<boolean> {
  const bridge = desktopBridge();
  if (!bridge) return false;
  try {
    await bridge.openSystemSettings(page);
    return true;
  } catch {
    return false;
  }
}

/* ------------------------------------------------------------------ */
/* LAN share server (main process)                                     */
/* ------------------------------------------------------------------ */

/**
 * 让主进程启动（或更新）局域网共享端。
 *
 * 只有桌面壳能做服务端：`node:http` 监听 48620、共享目录在 `userData/lan-share`，
 * 渲染进程拿不到端口和目录。普通浏览器返回 null，界面会提示「仅桌面端」。
 */
export async function desktopLanStart(payload: {
  deviceId: string;
  deviceName: string;
  fingerprint: string;
}): Promise<LanServerStatus | null> {
  const bridge = desktopBridge();
  if (!bridge?.lanStart) return null;
  try {
    return await bridge.lanStart(payload);
  } catch {
    return null;
  }
}

export async function desktopLanStop(): Promise<LanServerStatus | null> {
  const bridge = desktopBridge();
  if (!bridge?.lanStop) return null;
  try {
    return await bridge.lanStop();
  } catch {
    return null;
  }
}

export async function desktopLanStatus(): Promise<LanServerStatus | null> {
  const bridge = desktopBridge();
  if (!bridge?.lanStatus) return null;
  try {
    return await bridge.lanStatus();
  } catch {
    return null;
  }
}

/**
 * Arm reminders in the desktop shell.
 *
 * Returns the number of timers the main process accepted, or null in a browser.
 * Passing the whole plan every time is intentional: the main process replaces its
 * schedule wholesale, so a cancelled or edited reminder cannot linger.
 */
export async function scheduleDesktopReminders(
  items: Array<{
    key: string;
    fireAt: number;
    title: string;
    body?: string;
    taskId?: string;
    sound?: ReminderSound;
    strong?: boolean;
  }>,
): Promise<number | null> {
  const bridge = desktopBridge();
  if (!bridge?.scheduleReminders) return null;
  try {
    const result = await bridge.scheduleReminders(items);
    return result.armed;
  } catch {
    return null;
  }
}

/** Subscribe to tray menu / global shortcut commands coming from the shell. */
export function onDesktopCommand(handler: (command: DesktopCommand) => void): () => void {
  const bridge = desktopBridge();
  if (!bridge) return () => undefined;
  return bridge.onCommand(handler);
}

/**
 * Hand the shell the state it cannot see.
 *
 * Called once after the store has initialised and the "stay unlocked" key has
 * been tried: only then is it known whether this launch can work on its own. In
 * a plain browser there is no shell and this is a no-op.
 */
export async function reportDesktopStartup(
  report: StartupReport,
): Promise<{ hidden: boolean; revealed: boolean } | null> {
  const bridge = desktopBridge();
  if (!bridge?.reportStartup) return null;
  try {
    return await bridge.reportStartup(report);
  } catch {
    return null;
  }
}

/* ------------------------------------------------------------------ */
/* Stay-unlocked device key (OS keyring)                               */
/* ------------------------------------------------------------------ */

/** Store the master key encrypted by the OS keyring; false when unavailable. */
export async function saveDeviceKey(value: string): Promise<boolean> {
  const bridge = desktopBridge();
  if (!bridge) return false;
  try {
    return await bridge.saveDeviceKey(value);
  } catch {
    return false;
  }
}

export async function loadDeviceKey(): Promise<string | null> {
  const bridge = desktopBridge();
  if (!bridge) return null;
  try {
    return await bridge.loadDeviceKey();
  } catch {
    return null;
  }
}

export async function clearDeviceKey(): Promise<boolean> {
  const bridge = desktopBridge();
  if (!bridge) return false;
  try {
    return await bridge.clearDeviceKey();
  } catch {
    return false;
  }
}

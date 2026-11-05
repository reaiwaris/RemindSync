/**
 * Preload bridge.
 *
 * Exposes a deliberately tiny, explicit API to the renderer — no Node access, no
 * filesystem, no arbitrary IPC. The web client detects `window.remindsyncDesktop`
 * and uses it for notifications, launch-at-login and tray-related settings; in a
 * plain browser the same code falls back to the web Notification API.
 *
 * Plain JavaScript on purpose: this file is loaded directly by Electron, so it
 * cannot carry TypeScript syntax. The renderer-side types live in
 * src/desktop.ts.
 */

import { contextBridge, ipcRenderer } from 'electron';

contextBridge.exposeInMainWorld('remindsyncDesktop', {
  isDesktop: true,

  info: () => ipcRenderer.invoke('desktop:info'),

  /** Native OS notification — fires even when the window is closed. */
  notify: (payload) => ipcRenderer.invoke('desktop:notify', payload),

  setOpenAtLogin: (enabled) => ipcRenderer.invoke('desktop:set-login-item', enabled),

  setCloseToTray: (enabled) => ipcRenderer.invoke('desktop:set-close-to-tray', enabled),

  /** OS-keyring protected "stay unlocked on this device" storage. */
  saveDeviceKey: (value) => ipcRenderer.invoke('desktop:save-device-key', value),

  loadDeviceKey: () => ipcRenderer.invoke('desktop:load-device-key'),

  clearDeviceKey: () => ipcRenderer.invoke('desktop:clear-device-key'),

  show: () => ipcRenderer.invoke('desktop:show'),

  /**
   * Boot report: the shell started us hidden (autostart) and needs to know
   * whether this install can run without a window (vault present and unlocked)
   * or must show the setup / unlock screen once.
   */
  reportStartup: (payload) => ipcRenderer.invoke('desktop:report-startup', payload),

  /**
   * 自绘标题栏的三个按钮。
   *
   * 窗口是无边框的（Windows/Linux），系统不再提供最小化/最大化/关闭，这三个
   * 调用就是它们的替代品；`toggleMaximize` 返回操作后的状态，页面据此换图标。
   */
  minimize: () => ipcRenderer.invoke('desktop:window-minimize'),
  toggleMaximize: () => ipcRenderer.invoke('desktop:window-toggle-maximize'),
  close: () => ipcRenderer.invoke('desktop:window-close'),
  isMaximized: () => ipcRenderer.invoke('desktop:window-is-maximized'),

  /** Match the native window frame/title bar to the app's theme. */
  setTheme: (mode) => ipcRenderer.invoke('desktop:set-theme', mode),

  getTheme: () => ipcRenderer.invoke('desktop:get-theme'),

  /**
   * Reminder scheduling lives in the main process: renderer timers are throttled
   * while the window is hidden, which is the normal state for a tray app.
   */
  scheduleReminders: (items) => ipcRenderer.invoke('desktop:schedule-reminders', items),

  clearReminders: () => ipcRenderer.invoke('desktop:clear-reminders'),

  /** Whether the OS will really display our notifications. */
  notificationHealth: () => ipcRenderer.invoke('desktop:notification-health'),

  /** Open an OS settings page, e.g. ms-settings:notifications. */
  openSystemSettings: (page) => ipcRenderer.invoke('desktop:open-system-settings', page),

  /**
   * 局域网共享端（端口 48620，共享目录 userData/lan-share）。
   *
   * 服务端必须在主进程：渲染进程既不能监听端口，也不该知道共享目录在哪。
   */
  lanStart: (payload) => ipcRenderer.invoke('desktop:lan-start', payload),
  lanStop: () => ipcRenderer.invoke('desktop:lan-stop'),
  lanStatus: () => ipcRenderer.invoke('desktop:lan-status'),

  quit: () => ipcRenderer.invoke('desktop:quit'),

  /** Tray / global-shortcut commands pushed from the main process. */
  onCommand: (handler) => {
    const listener = (_event, command) => handler(command);
    ipcRenderer.on('desktop-command', listener);
    return () => ipcRenderer.removeListener('desktop-command', listener);
  },
});

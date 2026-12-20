/**
 * RemindSync desktop (Windows / macOS / Linux) — Electron main process.
 *
 * The web client is reused unchanged: this process hosts the same local relay
 * in-process (static app + `/dav` + `/ai` forwarding), then loads it in a
 * Chromium window. What the desktop build adds is exactly what a browser cannot
 * do well:
 *
 *   - **native notifications** from the main process, so a reminder fires even
 *     when the window is closed (the app lives in the tray);
 *   - a **tray icon** with quick actions and a close-to-tray behaviour;
 *   - a **global shortcut** to summon quick-add from anywhere;
 *   - **launch at login** — silently, in the tray, with no window at all — and
 *     single-instance handling.
 *
 * The relay only ever sees ciphertext, and the renderer keeps its strict
 * `connect-src 'self'` policy, because everything still goes through 127.0.0.1.
 */

import { app, BrowserWindow, Menu, Notification, Tray, globalShortcut, ipcMain, nativeImage, nativeTheme, safeStorage, shell } from 'electron';
import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { startRelay } from '../server/relay.mjs';
import { LAN_PORT, LAN_SHARE_DIR, LanServer } from './lan-server.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const PROJECT_ROOT = path.resolve(HERE, '..');
const DIST = path.join(PROJECT_ROOT, 'dist');
const ICON_PNG = path.join(PROJECT_ROOT, 'public', 'icons', 'icon-512.png');

const PORT = Number(process.env.RS_DESKTOP_PORT ?? 8791);
/** macOS keeps its native traffic lights; every other platform gets a drawn bar. */
const IS_MAC = process.platform === 'darwin';

/**
 * Windows keys notifications and taskbar grouping by this identifier, and it must
 * match the one written into the Start-menu shortcut (see applyFirstRunDefaults).
 * Development runs use a different id so testing cannot disturb an installed copy.
 */
const APP_ID = app.isPackaged ? 'com.remindsync.desktop' : 'com.remindsync.desktop.dev';

// Opt-in debugging port so the same CDP checks used for the browser build can
// inspect the desktop shell (see scripts/browser-check.mjs --attach).
if (process.env.RS_DEBUG_PORT) {
  app.commandLine.appendSwitch('remote-debugging-port', process.env.RS_DEBUG_PORT);
}

/**
 * Autostart must not steal focus (or the screen).
 *
 * The login item registers the app with `--hidden`, so this process starts,
 * builds its tray, starts syncing and arms reminders — and never shows a window
 * until the user asks for one from the tray. `--silent` is accepted as a synonym
 * because that is the name other launchers use, and `node scripts/desktop.mjs
 * --hidden` goes through the exact same path, which is what makes this testable
 * without a reboot.
 */
const HIDDEN_FLAGS = new Set(['--hidden', '--silent']);

function wantsHiddenLaunch(argv = process.argv) {
  return argv.slice(1).some((arg) => HIDDEN_FLAGS.has(String(arg).toLowerCase()));
}

/** @type {BrowserWindow | null} */
let window = null;
/** @type {Tray | null} */
let tray = null;
/** @type {Awaited<ReturnType<typeof startRelay>> | null} */
let relay = null;
/** @type {LanServer | null} */
let lanServer = null;
let quitting = false;
let closeToTray = true;
/** This launch came from the OS login item: build the window, never show it. */
let startHidden = false;
/** `ready-to-show` has fired, so a reveal can call `show()` immediately. */
let windowReady = false;
/** A hidden launch revealed itself once because setup still needs the user. */
let startupRevealed = false;
/** Mirrors whether a device key file exists, for the settings toggle. */
let pendingStayUnlocked = false;
/** True when this launch performed first-run setup (autostart registration). */
let firstRunApplied = false;

/* ------------------------------------------------------------------ */
/* Window                                                              */
/* ------------------------------------------------------------------ */

function createWindow() {
  window = new BrowserWindow({
    width: 1800,
    height: 1000,
    // 三栏 + 右侧列表再窄就挤成两行；不允许缩到 1000 以下。
    minWidth: 1000,
    minHeight: 700,
    show: false,
    /**
     * 自绘标题栏。
     *
     * 用户截图里的那条系统原生标题栏（白色底 + 系统最小化/最大化/关闭）和应用
     * 的深色界面完全割裂。这里在 Windows / Linux 上去掉系统边框，改由页面在
     * 顶部画一条跟随主题的标题栏；macOS 保留原生红绿灯（hiddenInset），页面
     * 只负责左侧留白和拖拽区。
     */
    frame: IS_MAC,
    ...(IS_MAC ? { titleBarStyle: 'hiddenInset' } : {}),
    backgroundColor: '#0a0a0a',
    title: 'RemindSync',
    icon: nativeImage.createFromPath(ICON_PNG),
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(HERE, 'preload.mjs'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
      spellcheck: false,
      /**
       * Reminders must not depend on a *visible* window.
       *
       * Chromium throttles timers in hidden/occluded pages (down to roughly one
       * wake-up per minute, and far worse after a while), which is exactly the
       * state this app spends its life in — it lives in the tray. The renderer
       * also hands the schedule to the main process (see scheduleReminders), but
       * disabling throttling keeps every other timer honest too: retry backoff,
       * the sync poll, the catch-up tick.
       */
      backgroundThrottling: false,
      // Reminder chimes must be able to play without a click first.
      autoplayPolicy: 'no-user-gesture-required',
    },
  });

  window.once('ready-to-show', () => {
    windowReady = true;
    if (startHidden && !startupRevealed) {
      process.stdout.write('RemindSync desktop: page is ready — window stays hidden (autostart)\n');
      return;
    }
    window?.show();
  });
  window.on('close', (event) => {
    if (quitting || !closeToTray) return;
    event.preventDefault();
    window?.hide();
  });
  window.on('closed', () => {
    window = null;
  });

  /**
   * 自绘标题栏要跟着窗口状态换图标（最大化 ↔ 还原）。
   *
   * 双击标题栏、Win+↑、系统菜单这些路径不经过页面，所以状态由主进程广播，
   * 页面只负责照着画。
   */
  const sendWindowState = () => {
    if (!window) return;
    window.webContents.send('desktop-command', {
      channel: 'window-state',
      payload: window.isMaximized(),
    });
  };
  window.on('maximize', sendWindowState);
  window.on('unmaximize', sendWindowState);
  window.on('enter-full-screen', sendWindowState);
  window.on('leave-full-screen', sendWindowState);

  // External links open in the user's browser, never inside the app shell.
  window.webContents.setWindowOpenHandler(({ url }) => {
    if (url.startsWith('http://127.0.0.1')) return { action: 'allow' };
    void shell.openExternal(url);
    return { action: 'deny' };
  });

  void window.loadURL(`http://127.0.0.1:${PORT}/`);
}

function showWindow(focus = true) {
  if (!window) {
    createWindow();
    return;
  }
  if (window.isMinimized()) window.restore();
  window.show();
  if (focus) window.focus();
}

/* ------------------------------------------------------------------ */
/* Launch at login                                                     */
/* ------------------------------------------------------------------ */

/**
 * The arguments the OS must pass when it starts us at login.
 *
 * `openAsHidden` was removed from Electron (the macOS login item is registered
 * through `SMAppService` now, and Windows never supported it), so the only
 * reliable way to start without a window is a real command-line argument.
 *
 * A development run is launched as `electron.exe <project>`; those arguments
 * have to be registered too, otherwise Windows would boot a bare Electron with
 * no app at all — which shows Electron's default welcome window instead of this
 * one. Registering the same pair keeps both builds honest.
 */
function loginItemArgs() {
  if (process.platform !== 'win32') return [];
  return app.isPackaged ? ['--hidden'] : [PROJECT_ROOT, '--hidden'];
}

/**
 * Read the login item.
 *
 * Electron only reports `openAtLogin` correctly when asked with the same
 * `path`/`args` the entry was written with, so every read goes through here.
 */
function loginItemSettings() {
  return app.getLoginItemSettings(
    process.platform === 'win32' ? { path: app.getPath('exe'), args: loginItemArgs() } : undefined,
  );
}

/**
 * What the "开机自动启动" checkbox shows.
 *
 * `executableWillLaunchAtLogin` ignores the arguments, so an entry written by an
 * older build (no `--hidden`) still reads as "on" — `ensureHiddenAutostart`
 * upgrades it instead of silently turning it off.
 */
function loginItemEnabled() {
  const settings = loginItemSettings();
  return Boolean(settings.openAtLogin || settings.executableWillLaunchAtLogin);
}

/** Write the login item, always carrying the hidden flag. Returns the new state. */
function setLoginItem(enabled) {
  app.setLoginItemSettings({
    openAtLogin: Boolean(enabled),
    ...(process.platform === 'win32' ? { path: app.getPath('exe'), args: loginItemArgs() } : {}),
  });
  return loginItemEnabled();
}

/**
 * Whether the OS launched us at login.
 *
 * macOS login items cannot carry arguments, so there the system's own answer is
 * the only signal that this is an autostart rather than a double-click.
 */
function launchedAtLogin() {
  if (!IS_MAC) return false;
  try {
    return app.getLoginItemSettings().wasOpenedAtLogin === true;
  } catch {
    return false;
  }
}

/**
 * Upgrade an autostart entry written without `--hidden`.
 *
 * Every build before this one registered the executable with no arguments, so an
 * existing install would keep popping the window at login even after updating.
 * Only an entry Windows would actually launch is rewritten: one the user turned
 * off in Task Manager is left exactly as they left it.
 */
function ensureHiddenAutostart() {
  if (process.platform !== 'win32' || process.env.RS_SKIP_FIRST_RUN === '1') return false;
  try {
    if (loginItemSettings().openAtLogin) return false;
    if (!app.getLoginItemSettings().executableWillLaunchAtLogin) return false;
    app.setLoginItemSettings({ openAtLogin: true, path: app.getPath('exe'), args: loginItemArgs() });
    process.stdout.write('RemindSync desktop: autostart entry upgraded to --hidden (no window at login)\n');
    return true;
  } catch (error) {
    process.stdout.write(`RemindSync desktop: could not upgrade the autostart entry (${String(error)})\n`);
    return false;
  }
}

/* ------------------------------------------------------------------ */
/* Tray                                                               */
/* ------------------------------------------------------------------ */

function buildTray() {
  const image = nativeImage.createFromPath(ICON_PNG).resize({ width: 16, height: 16 });
  tray = new Tray(image);
  tray.setToolTip('RemindSync');
  const menu = Menu.buildFromTemplate([
    { label: '打开 RemindSync', click: () => showWindow() },
    { label: '快速添加…', click: () => sendToRenderer('quick-add') },
    { type: 'separator' },
    { label: '立即同步', click: () => sendToRenderer('sync-now') },
    { type: 'separator' },
    {
      label: '关闭窗口时最小化到托盘',
      type: 'checkbox',
      checked: closeToTray,
      click: (item) => {
        closeToTray = item.checked;
        sendToRenderer('close-to-tray', closeToTray);
      },
    },
    {
      label: '开机自动启动',
      type: 'checkbox',
      checked: loginItemEnabled(),
      click: (item) => {
        setLoginItem(item.checked);
        sendToRenderer('login-item', item.checked);
      },
    },
    { type: 'separator' },
    {
      label: '退出',
      click: () => {
        quitting = true;
        app.quit();
      },
    },
  ]);
  tray.setContextMenu(menu);
  tray.on('click', () => showWindow());
  tray.on('double-click', () => showWindow());
  process.stdout.write(`RemindSync desktop: tray icon ready\n`);
  return menu;
}

function refreshTrayMenu() {
  if (!tray) return;
  const menu = tray.contextMenu;
  if (!menu) return;
  for (const item of menu.items) {
    if (item.label?.includes('最小化到托盘')) item.checked = closeToTray;
    if (item.label?.includes('开机自动启动')) item.checked = loginItemEnabled();
  }
}

function sendToRenderer(channel, payload) {
  showWindow(false);
  window?.webContents.send('desktop-command', { channel, payload });
}

/* ------------------------------------------------------------------ */
/* Reminder scheduling (main process)                                   */
/* ------------------------------------------------------------------ */

/**
 * Timers for upcoming reminders, keyed by the renderer's reminder key.
 *
 * This lives in the main process on purpose. A renderer's `setTimeout` is
 * throttled whenever its window is hidden — and this app is a tray app, so the
 * window is hidden nearly all the time. Node timers have no such restriction, so
 * a reminder fires on time with the window closed, the machine idle, and the app
 * sitting in the tray.
 */
const reminderTimers = new Map();

function clearReminderTimers() {
  for (const timer of reminderTimers.values()) clearTimeout(timer);
  reminderTimers.clear();
}

function scheduleReminderTimers(items) {
  clearReminderTimers();
  const now = Date.now();
  // Node's setTimeout overflows past ~24.8 days; the renderer re-sends the plan
  // on every sync and unlock, so anything longer is armed on a later pass.
  const MAX_DELAY = 24 * 24 * 60 * 60 * 1000;
  for (const item of items) {
    const delay = Number(item?.fireAt) - now;
    if (!Number.isFinite(delay) || delay <= 0 || delay > MAX_DELAY) continue;
    const key = String(item.key ?? `${item.taskId}:${item.fireAt}`);
    const timer = setTimeout(() => {
      reminderTimers.delete(key);
      showReminderNotification(item);
      // Tell the renderer so it records the reminder as fired; otherwise the next
      // reschedule would consider it still pending and fire a duplicate.
      window?.webContents.send('desktop-command', { channel: 'reminder-fired', payload: { key, taskId: item.taskId } });
    }, delay);
    reminderTimers.set(key, timer);
  }
  return reminderTimers.size;
}

/** A reminder is always a native notification, regardless of window state. */
function showReminderNotification(item) {
  const sound = item.sound ?? 'system';
  const title = String(item.title || 'RemindSync');
  const body = String(item.body ?? '');
  // 强提醒由渲染层按权益算好再下发：未激活时这里收到的就是 false，
  // 于是同一条已排程的提醒会以普通系统通知出现（仍然会响）。
  const strong = item.strong === true;

  // A chime/bell/pulse is synthesised by the web layer, so the OS notification
  // must stay silent or the user hears two sounds. The renderer is asked to play
  // it — forgetting that step is why "the bell makes no sound" happened.
  if (sound !== 'system') {
    window?.webContents.send('desktop-command', { channel: 'play-sound', payload: sound });
  }

  /**
   * Windows drops toasts outright when the system notification switch is off
   * (Settings → System → Notifications), with no error anywhere. The tray balloon
   * does not travel that pipeline, so it still reaches the user — which is the
   * difference between "the reminder is broken" and "the reminder arrived".
   */
  if (!windowsToastEnabled()) {
    try {
      tray?.displayBalloon({ title, content: body, iconType: 'info' });
      process.stdout.write(`RemindSync desktop: reminder balloon (system toasts are off) — ${title}\n`);
    } catch (error) {
      process.stdout.write(`RemindSync desktop: balloon failed (${String(error)})\n`);
    }
    return true;
  }

  if (!Notification.isSupported()) return false;
  const notification = new Notification({
    title,
    body,
    silent: sound !== 'system',
    icon: nativeImage.createFromPath(ICON_PNG),
    urgency: strong ? 'critical' : 'normal',
    timeoutType: strong ? 'never' : 'default',
  });
  notification.on('click', () => {
    showWindow();
    if (item.taskId) window?.webContents.send('desktop-command', { channel: 'open-task', payload: item.taskId });
  });
  notification.show();
  process.stdout.write(`RemindSync desktop: reminder shown — ${title} (sound: ${sound}, strong: ${strong})\n`);
  return true;
}

/**
 * Whether Windows will actually display a toast.
 *
 * `ToastEnabled` under PushNotifications is the system-wide switch; when it is 0
 * every app's toasts are discarded silently.
 */
function windowsToastEnabled() {
  if (process.platform !== 'win32') return true;
  try {
    const output = execFileSync(
      'reg',
      ['query', 'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\PushNotifications', '/v', 'ToastEnabled'],
      { encoding: 'utf8', windowsHide: true },
    );
    return /ToastEnabled\s+REG_DWORD\s+0x1/.test(output);
  } catch {
    // No key means the default (enabled).
    return true;
  }
}

/* ------------------------------------------------------------------ */
/* LAN share server (port 48620)                                       */
/* ------------------------------------------------------------------ */

/**
 * 共享目录放在 `userData/lan-share`，和数据库目录同级。
 *
 * 已配对设备发出去的 secret 存在 `userData/lan-server.json`（0600）：配对
 * 是「长期」的，重启后不该要求手机再配一次。
 */
function lanPaths() {
  const userData = app.getPath('userData');
  return {
    directory: path.join(userData, LAN_SHARE_DIR),
    stateFile: path.join(userData, 'lan-server.json'),
  };
}

function emptyLanStatus(error = null, overrides = {}) {
  return {
    running: false,
    port: LAN_PORT,
    addresses: [],
    pairingCode: null,
    fingerprint: '',
    error,
    selfPeer: null,
    ...overrides,
  };
}

function currentLanStatus() {
  if (!lanServer) return emptyLanStatus();
  return { ...lanServer.status(), selfPeer: lanServer.selfPeer };
}

async function startLanShare(payload) {
  const deviceId = typeof payload?.deviceId === 'string' ? payload.deviceId.slice(0, 128) : '';
  const deviceName = typeof payload?.deviceName === 'string' && payload.deviceName ? payload.deviceName.slice(0, 128) : 'RemindSync';
  const fingerprint = typeof payload?.fingerprint === 'string' ? payload.fingerprint.slice(0, 128) : '';

  try {
    if (lanServer) {
      lanServer.deviceId = deviceId;
      lanServer.deviceName = deviceName;
      lanServer.setFingerprint(fingerprint);
      if (!lanServer.running) await lanServer.start();
      return currentLanStatus();
    }
    const { directory, stateFile } = lanPaths();
    lanServer = new LanServer({ directory, stateFile, deviceId, deviceName, fingerprint });
    await lanServer.start();
    process.stdout.write(
      `RemindSync desktop: LAN share on ${lanServer.addresses.join(', ') || `port ${LAN_PORT}`}` +
        ` (pairing code ${lanServer.pairingCode})\n`,
    );
    return currentLanStatus();
  } catch (error) {
    process.stdout.write(`RemindSync desktop: LAN share failed (${String(error)})\n`);
    lanServer = null;
    return emptyLanStatus(String(error?.message || error));
  }
}

async function stopLanShare() {
  const server = lanServer;
  lanServer = null;
  if (server) await server.stop().catch(() => undefined);
  return emptyLanStatus();
}

/* ------------------------------------------------------------------ */
/* Renderer bridge                                                     */
/* ------------------------------------------------------------------ */

function registerIpc() {
  const deviceKeyFile = () => path.join(app.getPath('userData'), 'device-key.bin');

  ipcMain.handle('desktop:info', () => ({
    platform: process.platform,
    version: app.getVersion(),
    electron: process.versions.electron,
    closeToTray,
    openAtLogin: loginItemEnabled(),
    notificationsSupported: Notification.isSupported(),
    /** DPAPI (Windows) / Keychain (macOS) / libsecret (Linux) availability. */
    secureStorage: safeStorage.isEncryptionAvailable(),
    stayUnlocked: Boolean(pendingStayUnlocked),
    /** True when this launch registered the app to start with the OS. */
    firstRunApplied,
    /** True when this launch is the hidden autostart (there is no visible window). */
    startedHidden: startHidden,
    /** Where Windows records the autostart entry, shown in settings for trust. */
    loginItemPath: app.getPath('exe'),
  }));

  /**
   * "Stay unlocked on this device": the master key is encrypted with the OS
   * keyring before it ever touches the disk. It is an explicit opt-in, and the
   * UI states the trade-off — a program running as the same OS user could ask
   * the OS to decrypt it too.
   */
  ipcMain.handle('desktop:save-device-key', async (_event, value) => {
    if (!safeStorage.isEncryptionAvailable() || typeof value !== 'string' || value.length === 0) return false;
    await fs.writeFile(deviceKeyFile(), safeStorage.encryptString(value), { mode: 0o600 });
    pendingStayUnlocked = true;
    return true;
  });

  ipcMain.handle('desktop:load-device-key', async () => {
    try {
      const raw = await fs.readFile(deviceKeyFile());
      return safeStorage.decryptString(raw);
    } catch {
      return null;
    }
  });

  ipcMain.handle('desktop:clear-device-key', async () => {
    await fs.rm(deviceKeyFile(), { force: true });
    pendingStayUnlocked = false;
    return true;
  });

  ipcMain.handle('desktop:notify', (_event, payload) => {
    if (!Notification.isSupported()) return false;
    /**
     * Reminder sound: 'system' keeps the Windows notification chime, 'chime' asks
     * the renderer to play the app's own tone (so this notification is silent to
     * avoid doubling up), 'none' is silent.
     */
    const sound = payload?.sound ?? 'system';
    // 强提醒（按当前权益由渲染层决定）：关键通知 + 不自动超时。
    const strong = payload?.strong === true;
    const notification = new Notification({
      title: String(payload?.title ?? 'RemindSync'),
      body: String(payload?.body ?? ''),
      silent: sound !== 'system' || payload?.silent === true,
      icon: nativeImage.createFromPath(ICON_PNG),
      urgency: strong ? 'critical' : 'normal',
      timeoutType: strong ? 'never' : 'default',
    });
    notification.on('click', () => {
      showWindow();
      if (payload?.taskId) window?.webContents.send('desktop-command', { channel: 'open-task', payload: payload.taskId });
    });
    notification.show();
    return true;
  });

  ipcMain.handle('desktop:set-login-item', (_event, enabled) => {
    const applied = setLoginItem(enabled);
    refreshTrayMenu();
    return applied;
  });

  ipcMain.handle('desktop:set-close-to-tray', (_event, enabled) => {
    closeToTray = Boolean(enabled);
    refreshTrayMenu();
    return closeToTray;
  });

  ipcMain.handle('desktop:show', () => {
    showWindow();
    return true;
  });

  /**
   * What the renderer found after booting.
   *
   * The main process cannot know whether a vault exists, whether it could be
   * unlocked without the passphrase, or whether the guided setup was finished —
   * all of that lives in the renderer's store. A hidden autostart normally stays
   * hidden, but a fresh install (or a vault that still needs the user) has
   * nothing useful to do in the background: reminders cannot be armed and sync
   * cannot run. In exactly that case the window is shown once, so the app is not
   * silently sitting there doing nothing.
   *
   * This is deliberately *not* "if hidden, skip": a configured, auto-unlocking
   * install stays hidden; only a launch that needs the user reveals itself.
   */
  ipcMain.handle('desktop:report-startup', (_event, payload) => {
    const needsWindow = payload?.needsWindow === true;
    const state = payload?.state && typeof payload.state === 'object' ? payload.state : {};
    process.stdout.write(
      `RemindSync desktop: renderer ready (vault=${state.hasVault === true}, locked=${state.locked === true},` +
        ` onboarded=${state.onboarded === true}, sync=${String(state.syncStatus ?? 'unknown')},` +
        ` launch=${startHidden ? 'hidden' : 'visible'})\n`,
    );
    let revealed = false;
    if (startHidden && needsWindow && !startupRevealed) {
      startupRevealed = true;
      revealed = true;
      process.stdout.write('RemindSync desktop: setup still needs the user — showing the window once\n');
      // Before the first paint the `ready-to-show` handler does it instead, so the
      // window never flashes an empty page.
      if (windowReady) showWindow();
    }
    return { hidden: startHidden, revealed };
  });

  /* ------------------------- title bar (drawn by the page) ------------------------- */

  ipcMain.handle('desktop:window-minimize', () => {
    window?.minimize();
    return true;
  });

  /**
   * Maximize / restore.
   *
   * 双击标题栏、Win+↑ 在 Windows 上由系统直接处理；页面按钮走这里。返回操作
   * 之后的实际状态，页面据此换图标（不靠猜）。
   */
  ipcMain.handle('desktop:window-toggle-maximize', () => {
    if (!window) return false;
    if (window.isMaximized()) window.unmaximize();
    else window.maximize();
    return window.isMaximized();
  });

  /** 和原生关闭完全一致：尊重「关闭窗口时最小化到托盘」这个设置。 */
  ipcMain.handle('desktop:window-close', () => {
    window?.close();
    return true;
  });

  ipcMain.handle('desktop:window-is-maximized', () => Boolean(window?.isMaximized()));

  /**
   * Let the renderer drive the *native* appearance.
   *
   * The page can switch its own colours, but the window frame, the title bar and
   * the scrollbars are drawn by the OS. On Windows the title bar follows
   * `nativeTheme.themeSource`, so without this the app went dark while its title
   * bar stayed white. The window background is updated too, which is what shows
   * during a resize or before the first paint.
   */
  ipcMain.handle('desktop:set-theme', (_event, mode) => {
    const next = mode === 'dark' || mode === 'light' ? mode : 'system';
    nativeTheme.themeSource = next;
    const dark = nativeTheme.shouldUseDarkColors;
    window?.setBackgroundColor(dark ? '#0a0a0a' : '#ffffff');
    return { source: nativeTheme.themeSource, dark };
  });

  /** Read-only counterpart, so the theme bridge can be checked without changing it. */
  ipcMain.handle('desktop:get-theme', () => ({
    source: nativeTheme.themeSource,
    dark: nativeTheme.shouldUseDarkColors,
  }));

  /**
   * Hand the reminder plan to the main process.
   *
   * Each item: { key, fireAt, title, body, taskId, sound }. Returns how many
   * timers are now armed, which the diagnostics panel shows.
   */
  ipcMain.handle('desktop:schedule-reminders', (_event, items) => {
    const list = Array.isArray(items) ? items : [];
    return { armed: scheduleReminderTimers(list), received: list.length };
  });

  ipcMain.handle('desktop:clear-reminders', () => {
    const count = reminderTimers.size;
    clearReminderTimers();
    return { cleared: count };
  });

  /**
   * Report whether the OS will actually show our notifications, and where to fix
   * it. Reminders "not arriving" is usually this switch, so the settings screen
   * can say so instead of leaving the user guessing.
   */
  ipcMain.handle('desktop:notification-health', () => ({
    toastsEnabled: windowsToastEnabled(),
    balloonFallback: true,
    settingsHint: 'ms-settings:notifications',
  }));

  /** Open an OS settings page in the user's default handler. */
  ipcMain.handle('desktop:open-system-settings', (_event, page) => {
    if (typeof page !== 'string' || !/^(ms-settings:|x-apple\.systempreferences:)/.test(page)) return false;
    void shell.openExternal(page);
    return true;
  });

  /**
   * 局域网共享端：渲染进程只负责开关和展示，端口、目录、secret 都在主进程。
   *
   * `fingerprint` 每次都会重新下发：解锁/换同步密钥之后它才会出现，服务端
   * 拿不到指纹时配对返回 409，普通读写一律 403。
   */
  ipcMain.handle('desktop:lan-start', (_event, payload) => startLanShare(payload));
  ipcMain.handle('desktop:lan-stop', () => stopLanShare());
  ipcMain.handle('desktop:lan-status', () => currentLanStatus());

  ipcMain.handle('desktop:quit', () => {
    quitting = true;
    app.quit();
    return true;
  });
}

/* ------------------------------------------------------------------ */
/* Lifecycle                                                           */
/* ------------------------------------------------------------------ */

/**
 * First run: register the app to start with the system.
 *
 * A reminder tool that is not running cannot remind anyone, so this is on by
 * default rather than hidden in a menu — but it is a single checkbox away from
 * being turned off, and the UI says so on first launch.
 */
async function applyFirstRunDefaults() {
  try {
    // Automation (screenshots against a throwaway profile) must not touch the
    // real autostart registry.
    if (process.env.RS_SKIP_FIRST_RUN === '1') return false;
    const marker = path.join(app.getPath('userData'), 'desktop-installed.json');
    const exe = app.getPath('exe');

    if (existsSync(marker)) {
      const previous = await fs
        .readFile(marker, 'utf8')
        .then((raw) => JSON.parse(raw))
        .catch(() => null);
      // Same executable: leave the current setting exactly as the user left it —
      // if they turned autostart off, honour that.
      if (previous?.exe === exe) return false;
      // A different executable (moved bundle, or a dev run sharing the profile):
      // treat it as a fresh install and register this one.
    }

    // The portable build runs from wherever it was unpacked: register that exact
    // executable so the entry keeps working. `--hidden` is what keeps the window
    // out of the way at login (see loginItemArgs).
    app.setLoginItemSettings({ openAtLogin: true, path: exe, args: loginItemArgs() });

    /**
     * Create a Start-menu shortcut carrying our AppUserModelID.
     *
     * Windows will not display a toast for an app that has no shortcut with a
     * matching AUMID — the notification is dropped silently, which is exactly the
     * "reminders never appear" symptom. Writing the shortcut is also what makes
     * the app searchable in the Start menu, so it earns its place twice.
     */
    try {
      const shortcut = path.join(
        app.getPath('appData'),
        'Microsoft',
        'Windows',
        'Start Menu',
        'Programs',
        'RemindSync.lnk',
      );
      const created = shell.writeShortcutLink(shortcut, 'create', {
        target: exe,
        description: 'RemindSync',
        icon: exe,
        iconIndex: 0,
        appUserModelId: APP_ID,
      });
      process.stdout.write(
        created
          ? `RemindSync desktop: Start-menu shortcut created (notifications enabled)\n`
          : 'RemindSync desktop: could not create the Start-menu shortcut; notifications may not show\n',
      );
    } catch (error) {
      process.stdout.write(`RemindSync desktop: Start-menu shortcut failed (${String(error)})\n`);
    }

    await fs.writeFile(
      marker,
      `${JSON.stringify({ installedAt: new Date().toISOString(), version: app.getVersion(), exe }, null, 2)}\n`,
      'utf8',
    );
    process.stdout.write(`RemindSync desktop: registered to start at login (${exe})\n`);
    return true;
  } catch (error) {
    process.stdout.write(`RemindSync desktop: could not register autostart (${String(error)})\n`);
    return false;
  }
}

/**
 * A newer build must be able to take over from the older version that autostart
 * left running in the tray. The older process owns Electron's single-instance
 * lock, so a new copy launched by the user would silently exit. Kill only
 * hidden peer processes of this app whose version is not newer than ours.
 */
function stopOlderHiddenInstances() {
  if (process.platform !== 'win32' || !app.isPackaged) return;
  try {
    // -EncodedCommand avoids PowerShell's quoting rules mangling the CIM filter.
    const script =
      'Get-CimInstance Win32_Process -Filter "Name=\'RemindSync.exe\'" | ' +
      'Select-Object ProcessId,ExecutablePath | ConvertTo-Json -Compress';
    const encoded = Buffer.from(script, 'utf16le').toString('base64');
    const raw = execFileSync(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-EncodedCommand', encoded],
      { encoding: 'utf8', timeout: 8000, windowsHide: true },
    ).trim();
    if (!raw) return;
    const parsed = JSON.parse(raw);
    const peers = Array.isArray(parsed) ? parsed : [parsed];
    const current = String(app.getVersion());
    const compare = (a, b) => {
      const x = a.split('.').map(Number);
      const y = b.split('.').map(Number);
      for (let i = 0; i < Math.max(x.length, y.length); i += 1) {
        const d = (x[i] || 0) - (y[i] || 0);
        if (d !== 0) return d;
      }
      return 0;
    };
    const ids = [];
    for (const peer of peers) {
      if (!peer || Number(peer.ProcessId) === process.pid) continue;
      const executable = String(peer.ExecutablePath || '');
      if (!executable.toLowerCase().endsWith('remindsync.exe')) continue;
      const match = /RemindSync-(\d+\.\d+\.\d+)/i.exec(executable);
      if (!match || compare(match[1], current) >= 0) continue;
      ids.push(Number(peer.ProcessId));
    }
    if (ids.length === 0) return;
    execFileSync('taskkill', ['/F', ...ids.flatMap((id) => ['/PID', String(id)])], {
      stdio: 'ignore',
      windowsHide: true,
    });
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 400);
    process.stdout.write(`RemindSync desktop: stopped ${ids.length} older instance process(es) before taking the lock\n`);
  } catch (error) {
    process.stdout.write(`RemindSync desktop: could not check for older instances (${String(error)})\n`);
  }
}

stopOlderHiddenInstances();
const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
} else {
  app.on('second-instance', () => showWindow());

  app.whenReady().then(async () => {
    /**
     * Windows groups notifications and taskbar entries by this id, and Electron
     * keys the autostart registry entry off it too. Development runs get their
     * own id so that testing (which toggles the setting) can never clobber the
     * autostart entry of a properly installed copy.
     */
    app.setAppUserModelId(APP_ID);

    /**
     * Hidden when the OS started us, visible when a person did.
     *
     * `--hidden` is what the login item carries (and what
     * `node scripts/desktop.mjs --hidden` passes in for testing); on macOS the
     * login item has no arguments, so the system's `wasOpenedAtLogin` plays the
     * same role.
     */
    startHidden = wantsHiddenLaunch() || launchedAtLogin();
    if (startHidden) {
      process.stdout.write(
        `RemindSync desktop: starting hidden (${process.argv.slice(1).join(' ') || 'login item'}) — ` +
          'window is created but never shown; tray, sync and reminders run as usual\n',
      );
    }

    firstRunApplied = await applyFirstRunDefaults();
    ensureHiddenAutostart();

    relay = startRelay({ port: PORT, host: '127.0.0.1', dist: DIST, quiet: true });
    process.stdout.write(`RemindSync desktop: relay on http://127.0.0.1:${PORT}\n`);
    registerIpc();
    buildTray();
    createWindow();
    process.stdout.write(
      `RemindSync desktop: main window created (${startHidden ? 'hidden' : 'shown on first paint'})\n`,
    );

    // Summon quick-add from anywhere: Ctrl/Cmd+Shift+K.
    const accelerator = 'CommandOrControl+Shift+K';
    if (!globalShortcut.register(accelerator, () => sendToRenderer('quick-add'))) {
      process.stdout.write(`RemindSync desktop: could not register ${accelerator} (already taken)\n`);
    }

    app.on('activate', () => showWindow());
  });

  app.on('window-all-closed', () => {
    // The tray keeps the app (and therefore reminders) alive.
    if (!closeToTray) app.quit();
  });

  app.on('before-quit', () => {
    quitting = true;
  });

  app.on('will-quit', () => {
    globalShortcut.unregisterAll();
    clearReminderTimers();
    tray?.destroy();
    tray = null;
    void lanServer?.stop();
    lanServer = null;
    void relay?.close();
    relay = null;
  });
}

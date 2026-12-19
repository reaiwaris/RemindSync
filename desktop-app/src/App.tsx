/**
 * App shell: onboarding -> unlock -> main layout with views, detail panel,
 * keyboard shortcuts and the global quick-add.
 */

import { Suspense, lazy, useEffect, useMemo, useState } from 'react';
import {
  BarChart3,
  CalendarDays,
  CalendarCheck,
  CheckCheck,
  FolderOpen,
  Layers,
  List,
  Menu,
  Monitor,
  Moon,
  Plus,
  RefreshCw,
  Search,
  Settings as SettingsIcon,
  Sun,
} from 'lucide-react';
import { appStore, useApp } from './state/store';
import type { ViewName } from './state/store';
import { useT } from './i18n/useT';
import { OnboardingView, UnlockView } from './views/OnboardingView';
import { CompletedView, ListsView, TodayView } from './views/TasksViews';
import { CalendarView, SearchView } from './views/CalendarSearchViews';
import { SettingsView } from './views/SettingsView';
import { TrashView } from './views/TrashView';
import { FoldersView } from './views/FoldersView';
import { Skeleton } from './components/primitives';
import { TaskEditor } from './components/TaskEditor';
import { QuickAdd } from './components/QuickAdd';
import { SpotlightTour } from './components/SpotlightTour';
import { IconButton, Modal, SyncIndicator, Toasts } from './components/primitives';
import { formatDate } from './core/time';
import { notificationPermission, notificationSupported, registerServiceWorker } from './core/reminders';
import { desktopAvailable, onDesktopCommand, reportDesktopStartup } from './desktop';
import { applyAccent, readAccent } from './core/accent';
import { playSound, type SoundMode } from './audio';
import { isNativeApp, onAndroidBackButton, onNativeNotificationTap } from './native';
import { APP_VERSION } from './version';

// The chart library is heavy and only the dashboard needs it.
const DashboardView = lazy(() => import('./views/DashboardView').then((module) => ({ default: module.DashboardView })));

export function App() {
  const t = useT();
  const ready = useApp((s) => s.ready);
  const hasVault = useApp((s) => s.hasVault);
  const onboarded = useApp((s) => s.onboarded);
  const locked = useApp((s) => s.locked);
  const view = useApp((s) => s.view);
  const editingTaskId = useApp((s) => s.editingTaskId);
  const theme = useApp((s) => s.theme);
  const locale = useApp((s) => s.locale);
  const license = useApp((s) => s.license);
  const trialStartedAt = useApp((s) => s.trialStartedAt);
  // 订阅 30 秒一次的 now：试用可能在运行中到期，界面要跟着降级。
  const now = useApp((s) => s.now);
  /**
   * 顶栏那枚主题按钮也是外观控件：未授权时点了只会改存储值、界面不动，
   * 看起来就是坏的，所以整枚收起（设置页里同样隐藏主题与密度）。
   */
  const appearanceAllowed = useMemo(
    () => appStore.entitlementStatus.canCustomizeAppearance,
    [license, trialStartedAt, now],
  );
  const quickAddOpen = useApp((s) => s.quickAddOpen);
  const updateReady = useApp((s) => s.updateReady);
  const [collapsed, setCollapsed] = useState(false);

  /**
   * Haptic feedback on taps.
   *
   * The biggest difference between a WebView app and a native one is not the
   * visuals — it is that native controls answer a touch with a small buzz. This is
   * one delegated listener rather than a call threaded through every button, and it
   * is limited to coarse pointers so a desktop mouse never triggers it.
   */
  useEffect(() => {
    if (!window.matchMedia?.('(pointer: coarse)').matches) return undefined;
    if (typeof navigator.vibrate !== 'function') return undefined;
    const onPointerDown = (event: PointerEvent) => {
      const target = event.target as HTMLElement | null;
      if (!target?.closest('button, [role="button"], .taskitem, .chip, .tag--button, .tabbar__item')) return;
      navigator.vibrate(8);
    };
    document.addEventListener('pointerdown', onPointerDown, { passive: true });
    return () => document.removeEventListener('pointerdown', onPointerDown);
  }, []);

  /**
   * Apply the motion preference before anything animates.
   *
   * Set on <html> rather than a component so it also covers portals and the
   * notification toasts, which mount outside the app tree. Stored in localStorage
   * because it must survive a reload and has no business travelling between devices.
   */
  useEffect(() => {
    const stored = localStorage.getItem('remindsync.motion');
    document.documentElement.dataset.motion = stored === 'off' ? 'off' : 'on';
  }, []);

  /**
   * 强调色：和主题、密度走同一条规则——未授权时回到墨黑。
   *
   * 存储的是用户亲手选的那一个（localStorage），这里只决定「现在用不用」；
   * 试用到期后界面回到默认观感，但选择本身不会丢，激活后自动回来。
   */
  useEffect(() => {
    applyAccent(appearanceAllowed ? readAccent() : 'mono');
  }, [appearanceAllowed]);

  useEffect(() => {
    void appStore
      .init()
      .then(() => appStore.loadDesktopInfo())
      // Desktop: if the user opted into staying unlocked, decrypt the stored key
      // and skip the unlock screen entirely.
      .then(() => appStore.tryAutoUnlock())
      /**
       * Tell the shell whether this launch needs the user.
       *
       * An autostart launch stays hidden in the tray. The exception is an install
       * that cannot do anything by itself: no vault yet (setup has not happened)
       * or a vault that still needs the passphrase (sync and reminders cannot
       * run while locked). Only then does the shell show the window once — the
       * decision is made from the stored state, never from "the window is
       * hidden".
       */
      .then(() => {
        const state = appStore.getState();
        return reportDesktopStartup({
          needsWindow: !state.hasVault || state.locked,
          state: {
            hasVault: state.hasVault,
            locked: state.locked,
            onboarded: state.onboarded,
            syncStatus: state.sync.status,
          },
        });
      })
      // Mobile: ask for the notification permission while the app is in the
      // foreground, create the channel, and report the exact-alarm state. Doing
      // this once per launch is what makes reminders actually arrive on Android.
      .then(() => appStore.prepareNativeNotifications())
      // Browser (the public static site): ask for the Notification permission on
      // entering, instead of waiting until the user opens Settings.
      .then(() => {
        if (isNativeApp() || desktopAvailable()) return;
        if (notificationSupported() && notificationPermission() === 'default') {
          void appStore.requestNotificationPermission();
        }
      });
    void registerServiceWorker({ version: APP_VERSION, onUpdateReady: () => appStore.markUpdateReady() });

    // Commands from the desktop shell: tray menu and the global shortcut.
    const disposeDesktop = onDesktopCommand((command) => {
      switch (command.channel) {
        case 'quick-add':
          appStore.setQuickAdd(true);
          break;
        case 'sync-now':
          void appStore.syncNow();
          break;
        case 'open-task':
          if (typeof command.payload === 'string') appStore.setEditingTask(command.payload);
          break;
        case 'reminder-fired': {
          // The shell already delivered it; record it so a reschedule does not
          // fire the same reminder twice.
          const payload = command.payload as { key?: string; taskId?: string } | undefined;
          if (payload?.key) void appStore.markReminderDelivered(payload.key, payload.taskId ?? '');
          break;
        }
        case 'play-sound': {
          // The shell fires the notification (and silences the OS sound when a
          // synthesised tone is selected), so the tone has to be played here.
          if (typeof command.payload === 'string') playSound(command.payload as SoundMode);
          break;
        }
        case 'close-to-tray':
          void appStore.loadDesktopInfo();
          break;
        case 'login-item':
          void appStore.loadDesktopInfo();
          break;
        default:
          break;
      }
    });

    // Android: the hardware back button closes what is on top before it leaves
    // the app, and tapping a reminder opens the task it belongs to.
    let disposeBack: (() => void) | undefined;
    void onAndroidBackButton(() => {
      const state = appStore.getState();
      if (state.quickAddOpen) {
        appStore.setQuickAdd(false);
        return true;
      }
      if (state.editingTaskId) {
        appStore.setEditingTask(null);
        return true;
      }
      if (state.view !== 'today') {
        appStore.setView('today');
        return true;
      }
      return false;
    }).then((dispose) => {
      disposeBack = dispose;
    });
    let disposeTap: (() => void) | undefined;
    void onNativeNotificationTap((taskId) => appStore.setEditingTask(taskId)).then((dispose) => {
      disposeTap = dispose;
    });

    return () => {
      disposeDesktop();
      disposeBack?.();
      disposeTap?.();
    };
  }, []);

  // Global shortcuts: Cmd/Ctrl+K quick add, Cmd+1..5 views.
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      const meta = event.metaKey || event.ctrlKey;
      if (!meta) return;
      if (event.key.toLowerCase() === 'k') {
        event.preventDefault();
        appStore.setQuickAdd(true);
      }
      const map: Record<string, ViewName> = { '1': 'today', '2': 'lists', '3': 'calendar', '4': 'search', '5': 'dashboard' };
      if (map[event.key]) {
        event.preventDefault();
        appStore.setView(map[event.key]);
      }
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, []);

  if (!ready) {
    return (
      <div className="onboard">
        <div className="onboard__card">
          <div className="skeleton" style={{ width: 120, height: 20, marginBottom: 12 }} />
          <div className="skeleton" style={{ width: '80%', marginBottom: 8 }} />
          <div className="skeleton" style={{ width: '60%' }} />
        </div>
      </div>
    );
  }

  // First run: the shared two-choice card (use now / restore existing data).
  // It replaces the old four-step wizard; the key itself is still generated
  // locally so end-to-end sync keeps working.
  if (!hasVault) return <OnboardingView />;
  // 本机钥匙丢了（例如清过数据、网盘上还有）才需要解锁；正常情况自动解锁。
  if (locked) return <UnlockView />;
  if (!onboarded) return <OnboardingView />;

  const cycleTheme = () => {
    void appStore.cycleTheme().then((next) => {
      // Announce for screen readers, per the accessibility notes.
      const message = next === 'light' ? t('a11y.theme_switched_light') : next === 'dark' ? t('a11y.theme_switched_dark') : t('settings.theme.system');
      announce(message);
    });
  };

  const nav: Array<{ id: ViewName; label: string; icon: JSX.Element }> = [
    { id: 'today', label: t('nav.today'), icon: <CalendarCheck size={20} /> },
    { id: 'folders', label: t('nav.folders'), icon: <FolderOpen size={20} /> },
    { id: 'lists', label: t('nav.lists'), icon: <List size={20} /> },
    { id: 'calendar', label: t('nav.calendar'), icon: <CalendarDays size={20} /> },
    { id: 'search', label: t('nav.search'), icon: <Search size={20} /> },
    { id: 'dashboard', label: t('nav.dashboard'), icon: <BarChart3 size={20} /> },
  ];

  return (
    <>
      <a className="sr-only" href="#main">
        {t('nav.today')}
      </a>
      <div className="app" data-collapsed={collapsed ? 'true' : 'false'}>
        <aside className="sidebar">
          <div className="sidebar__brand">
            <button type="button" className="iconbtn" aria-label={t('common.more')} onClick={() => setCollapsed(!collapsed)}>
              <Menu size={18} />
            </button>
            {collapsed ? null : <span>{t('app.name')}</span>}
          </div>

          {collapsed ? null : (
            <button
              type="button"
              className="btn btn--secondary btn--block"
              style={{ height: 40 }}
              data-tour="quick-add"
              onClick={() => appStore.setQuickAdd(true)}
            >
              <Plus size={16} />
              {t('task.quick_add')}
            </button>
          )}

          <nav className="sidebar__section" aria-label={t('nav.today')}>
            {nav.map((item) => (
              <button
                key={item.id}
                type="button"
                className="navitem"
                aria-current={view === item.id}
                data-tour={`nav-${item.id}`}
                onClick={() => appStore.setView(item.id)}
                title={item.label}
              >
                {item.icon}
                {collapsed ? null : <span>{item.label}</span>}
              </button>
            ))}
          </nav>

  
          <div style={{ marginTop: 'auto' }} className="stack">
            <button
              type="button"
              className="navitem"
              aria-current={view === 'settings'}
              data-tour="nav-settings"
              onClick={() => appStore.setView('settings')}
              title={t('nav.settings')}
            >
              <SettingsIcon size={20} />
              {collapsed ? null : <span>{t('nav.settings')}</span>}
            </button>
            <SyncIndicator compact={collapsed} />
          </div>
        </aside>

        <main className="main" id="main">
          <header className="topbar">
            <div>
              <h1 className="topbar__title">{t(`nav.${view}`)}</h1>
              <div className="topbar__sub">{formatDate(Date.now(), locale, 'full')}</div>
            </div>
            <div className="topbar__spacer" />
            <div className="row" style={{ gap: 'var(--space-1)' }}>
              {/* Theme and language live in Settings on a phone — two more icons in
                  the bar only add noise there. */}
              <span className="desktop-only">
                {appearanceAllowed ? (
                  <IconButton label={t('a11y.toggle_theme')} onClick={cycleTheme}>
                    {theme === 'light' ? <Sun size={18} /> : theme === 'dark' ? <Moon size={18} /> : <Monitor size={18} />}
                  </IconButton>
                ) : null}
              </span>
              {/* 已完成是所有屏幕都该有的入口，不跟主题那一组一起收起来。 */}
              <IconButton label={t('nav.completed')} onClick={() => appStore.setView('completed')}>
                <CheckCheck size={18} />
              </IconButton>
              {/**
               * Settings on a phone.
               *
               * It lives in the sidebar for wide screens, but the sidebar is hidden
               * on a phone — which left the settings screen with no way in at all.
               */}
              <span className="mobile-only">
                <IconButton
                  label={t('nav.settings')}
                  data-tour="nav-settings"
                  onClick={() => appStore.setView('settings')}
                >
                  <SettingsIcon size={18} />
                </IconButton>
              </span>
              <IconButton
                label={t('a11y.add_task')}
                data-tour="quick-add"
                onClick={() => appStore.setQuickAdd(true)}
              >
                <Plus size={18} />
              </IconButton>
            </div>
          </header>

          {/* `key={view}` remounts the content on every view change, which is what
              makes the enter animation replay — CSS animations only run on mount. */}
          <div
            key={view}
            className={`content ${view === 'calendar' || view === 'dashboard' ? 'content--wide' : ''}`}
          >
            {updateReady ? (
              <button
                type="button"
                className="updatebar"
                onClick={() => void appStore.reloadLatest()}
                style={{ marginBottom: 'var(--space-3)' }}
              >
                <RefreshCw size={14} />
                {t('update.available')}
              </button>
            ) : null}
            <div
              className="workspace"
              data-view={view}
              data-split={view !== 'calendar' && editingTaskId ? 'true' : 'false'}
            >
            <div className="workspace__main">
            {view === 'today' ? <TodayView /> : null}
            {view === 'folders' ? <FoldersView /> : null}
            {view === 'lists' ? <ListsView /> : null}
            {view === 'calendar' ? <CalendarView /> : null}
            {view === 'search' ? <SearchView /> : null}
            {view === 'completed' ? <CompletedView /> : null}
            {view === 'dashboard' ? (
              <Suspense fallback={<Skeleton height={220} />}>
                <DashboardView />
              </Suspense>
            ) : null}
            {view === 'trash' ? <TrashView /> : null}
            {view === 'settings' ? <SettingsView /> : null}
            </div>

              {/* 右栏：点开任务就在这里编辑，不再弹窗。日历页自己已经两栏，不叠加。 */}
              {view !== 'calendar' && editingTaskId ? (
                <aside className="workspace__side">
                  <TaskEditor inline />
                </aside>
              ) : null}
            </div>
          </div>
        </main>
      </div>

      {/**
       * Phone tab bar: a rounded pill with three icon-only destinations, and the add
       * action as a separate circular button beside it.
       *
       * Icons carry no labels — the design calls for that, and the destinations are
       * recognisable enough that words only add noise at this size.
       */}
      <nav className="tabbar" aria-label={t('nav.today')}>
        <div className="tabbar__pill">
          <button
            type="button"
            className="tabbar__item"
            aria-current={view === 'lists'}
            aria-label={t('nav.lists')}
            data-tour="nav-lists"
            onClick={() => appStore.setView('lists')}
          >
            <List size={22} />
          </button>
          <button
            type="button"
            className="tabbar__item"
            aria-current={view === 'today'}
            aria-label={t('nav.today')}
            data-tour="nav-today"
            onClick={() => appStore.setView('today')}
          >
            <Layers size={22} />
          </button>
          <button
            type="button"
            className="tabbar__item"
            aria-current={view === 'calendar'}
            aria-label={t('nav.calendar')}
            data-tour="nav-calendar"
            onClick={() => appStore.setView('calendar')}
          >
            <CalendarDays size={22} />
          </button>
        </div>
        <button
          type="button"
          className="tabbar__add"
          aria-label={t('task.quick_add')}
          data-tour="quick-add"
          onClick={() => appStore.setQuickAdd(true)}
        >
          <Plus size={26} />
        </button>
      </nav>

      {/* 编辑表单长在内容区右栏里（见 workspace），全局弹窗已经去掉。 */}
      {quickAddOpen ? (
        <Modal title={t('task.quick_add')} onClose={() => appStore.setQuickAdd(false)}>
          <QuickAdd autoFocus showFolderPicker />
        </Modal>
      ) : null}
      <Toasts />
      {/* 首次进入主界面的聚光灯引导；看过之后自己隐藏，可从设置重新打开。 */}
      <SpotlightTour />
    </>
  );
}

function announce(message: string): void {
  const region = document.getElementById('a11y-live') ?? (() => {
    const element = document.createElement('div');
    element.id = 'a11y-live';
    element.className = 'sr-only';
    element.setAttribute('aria-live', 'polite');
    document.body.appendChild(element);
    return element;
  })();
  region.textContent = message;
}

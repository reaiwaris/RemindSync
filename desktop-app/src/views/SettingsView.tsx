/**
 * Settings: appearance, notifications, sync (with diagnostics and a step-by-step
 * self check), the optional AI assistant, backup/restore, security and about.
 *
 * The self check exists because "sync failed" is not actionable on its own: it
 * runs the same steps a real sync runs and prints the failing one with the raw
 * error text.
 */

import { useEffect, useMemo, useRef, useState } from 'react';
import {
  AlertTriangle,
  BarChart3,
  Bell,
  Bot,
  CalendarDays,
  Check,
  ChevronDown,
  Cloud,
  Copy,
  Download,
  Globe,
  HardDriveDownload,
  Key,
  Languages,
  Lock,
  Monitor,
  Moon,
  RefreshCw,
  Search,
  Shield,
  Smartphone,
  Stethoscope,
  Sun,
  Upload,
  Trash2,
  Wifi,
} from 'lucide-react';
import { useT } from '../i18n/useT';
import { askConfirm } from '../state/confirm';
import { appStore, useApp } from '../state/store';
import { Button, Field, Modal, Picker, Segmented, Switch } from '../components/primitives';
import { restartSpotlightTour } from '../components/SpotlightTour';
import { localeLabels } from '../i18n';
import { formatTime } from '../core/time';
import { REQUIRE_LICENSE_FOR_SYNC } from '../core/license';
import { ACCENT_OPTIONS, readAccent, setAccent, type AccentId } from '../core/accent';
import { desktopAvailable, notificationHealth, openSystemSettings } from '../desktop';
import { isNativeApp } from '../native';
import { defaultDavMode, isStaticSite } from '../site';
import { isRecoveryWellFormed, normalizeRecovery } from '../core/crypto';
import { fetchRemoteVault } from '../core/sync';
import type { AiConfig, Locale, ThemeMode, WebdavConfig } from '../core/types';
import { APP_VERSION } from '../version';

/**
 * 交付期隐藏开关。
 *
 * 用常量隐藏而不是删代码：用户界面上看不到，代码与测试都不受影响；
 * 将来要恢复，把这里改回 true 即可。
 */
const SHOW_AI = false;
const SHOW_SECURITY = false;

/** 「上次同步 X 分钟前」里的 X。没有定时器了，这里只算和上次成功时间的差值。 */
function agoShort(t: ReturnType<typeof useT>, at: number): string {
  const seconds = Math.max(0, Math.round((Date.now() - at) / 1000));
  if (seconds < 60) return t('sync.now');
  if (seconds < 3600) return `${Math.round(seconds / 60)}${t('unit.minutes_short')}`;
  if (seconds < 86400) return `${Math.round(seconds / 3600)}${t('unit.hours_short')}`;
  return `${Math.round(seconds / 86400)}${t('unit.days_short')}`;
}

function isRateLimited(detail: string | null | undefined): boolean {
  if (!detail) return false;
  return /\b(429|503)\b/.test(detail) || /blockedtemporarily|too many requests/i.test(detail);
}

/** 跳到下面「许可证」那一块：所有「需要激活」的提示都指向同一个入口。 */
function scrollToLicense(): void {
  document.getElementById('license')?.scrollIntoView({ behavior: 'smooth', block: 'start' });
}

/**
 * 统一的一条「需要激活」提示。
 *
 * 三处（同步 / 外观 / 未来更多）共用同一个样子和同一句解释：标题说缺什么，
 * 小字说免费版还能做什么，右边一个按钮直接滚到激活框。
 */
function LockedNotice({ title, hint, onActivate }: { title: string; hint: string; onActivate: () => void }) {
  const t = useT();
  return (
    <div className="notice notice--locked">
      <Lock size={14} aria-hidden />
      <span className="notice__body">
        <span className="notice__title">{title}</span>
        <span className="dim notice__hint">{hint}</span>
      </span>
      <Button small onClick={onActivate}>
        {t('license.go_activate')}
      </Button>
    </div>
  );
}

export function SettingsView() {
  const t = useT();
  const theme = useApp((s) => s.theme);
  const locale = useApp((s) => s.locale);
  const density = useApp((s) => s.density);
  const weekStartMonday = useApp((s) => s.weekStartMonday);
  const notifications = useApp((s) => s.notifications);
  const watched = useApp((s) => s.watched);
  const sound = useApp((s) => s.notificationSound);
  const desktop = useApp((s) => s.desktop);
  const nativeNotifications = useApp((s) => s.nativeNotifications);
  /** Whether UI animations run; mirrors `<html data-motion>` and localStorage. */
  const [motionOn, setMotionOn] = useState(() => {
    try {
      return localStorage.getItem('remindsync.motion') !== 'off';
    } catch {
      return true;
    }
  });
  /**
   * 「已排好的提醒」默认收起。
   *
   * 十几条时间铺开会把整页撑得很长，而它只是个「核对一下」的清单。展开/收起
   * 记在 localStorage 里，下次打开还是上次那样。
   */
  const [watchedOpen, setWatchedOpen] = useState(() => {
    try {
      return localStorage.getItem('remindsync.watchedOpen') === 'on';
    } catch {
      return false;
    }
  });
  const toggleWatched = () => {
    setWatchedOpen((previous) => {
      const next = !previous;
      try {
        localStorage.setItem('remindsync.watchedOpen', next ? 'on' : 'off');
      } catch {
        // 隐私模式会拒绝写入；这次切换仍然立即生效。
      }
      return next;
    });
  };
  /**
   * 强调色：初值直接读 localStorage，改动立刻写到 `<html data-accent>`。
   * 真正的颜色在 tokens.css 里，这里只记「选了哪一个」。
   */
  const [accent, setAccentChoice] = useState<AccentId>(() => readAccent());
  const chooseAccent = (next: AccentId) => {
    setAccentChoice(next);
    setAccent(next);
  };
  const storedAppearance = useApp((s) => s.storedAppearance);
  const backgroundInput = useRef<HTMLInputElement>(null);
  const updateAppearance = (patch: Partial<typeof storedAppearance>) =>
    void appStore.setAppearance({ ...storedAppearance, ...patch });

  const chooseBackground = async (file: File | null) => {
    if (!file) return;
    try {
      const dataUrl = await shrinkImage(file);
      updateAppearance({ background: dataUrl });
    } catch {
      appStore.toast({ messageKey: 'settings.background_failed' });
    }
  };
  /**
   * Windows has a system-wide notification switch. When it is off every toast is
   * dropped silently, which looks exactly like a broken reminder — so the state
   * is read and surfaced instead of leaving the user to guess.
   */
  const [notificationIssues, setNotificationIssues] = useState<{ toastsEnabled: boolean; settingsHint: string } | null>(null);
  useEffect(() => {
    if (!desktop.available) return;
    let cancelled = false;
    void notificationHealth().then((health) => {
      if (!cancelled && health && !health.toastsEnabled) setNotificationIssues(health);
    });
    return () => {
      cancelled = true;
    };
  }, [desktop.available]);
  const storageKind = useApp((s) => s.storageKind);
  const updating = useApp((s) => s.updating);
  const [recoveryWords, setRecoveryWords] = useState<string[] | null>(null);
  /**
   * 权益要跟着「激活 / 试用到期」变，所以这里订阅那两项再算一次。
   * 主题与语言属于可无障碍性，免费档保留；密度这类纯观感选项才需要激活。
   */
  const license = useApp((s) => s.license);
  const trialStartedAt = useApp((s) => s.trialStartedAt);
  const now = useApp((s) => s.now);
  const entitlement = useMemo(() => appStore.entitlementStatus, [license, trialStartedAt, now]);
  // Online experience is not a licensed install: appearance stays usable and
  // only the four experience sections below are rendered.
  const appearanceLocked = !isStaticSite && !entitlement.canCustomizeAppearance;

  // 「查看恢复码」的逻辑整块移除：12 词只在手机上生成，电脑端只负责输入。
  // 留一个空壳会让人以为这里还能拿到原码。

  return (
    <div className="content__inner">
      {/* On a phone the tab bar carries only Today / Lists / Settings, so the
          remaining screens are reached from here. */}
      {!isStaticSite ? (
      <section className="section mobile-only">
        <div className="section__head">{t('settings.more_views')}</div>
        <div className="viewgrid">
          <button type="button" className="viewgrid__item" onClick={() => appStore.setView('calendar')}>
            <CalendarDays size={20} />
            <span>{t('nav.calendar')}</span>
          </button>
          <button type="button" className="viewgrid__item" onClick={() => appStore.setView('search')}>
            <Search size={20} />
            <span>{t('nav.search')}</span>
          </button>
          <button type="button" className="viewgrid__item" onClick={() => appStore.setView('dashboard')}>
            <BarChart3 size={20} />
            <span>{t('nav.dashboard')}</span>
          </button>
          <button type="button" className="viewgrid__item" onClick={() => appStore.setView('trash')}>
            <Trash2 size={20} />
            <span>{t('trash.title')}</span>
          </button>
        </div>
      </section>
      ) : null}

      <section className="section" data-appearance-locked={appearanceLocked ? 'true' : 'false'}>
        <div className="section__head">{t('settings.appearance')}</div>
        {appearanceLocked ? (
          <>
            <LockedNotice
              title={t('license.appearance_locked')}
              hint={t('license.appearance_hint')}
              onActivate={scrollToLicense}
            />
            <div className="dim" id="appearance-reset-note" style={{ fontSize: 'var(--fs-caption)' }}>
              {t('license.appearance_reset')}
            </div>
          </>
        ) : null}
        <div className="panel stack" style={{ gap: 'var(--space-3)' }} aria-disabled={appearanceLocked}>
          {/* 降级时主题与密度控件直接不渲染：不能出现「能点但没效果」。 */}
          {!appearanceLocked ? (
            <div className="settingrow">
              <span className="settingrow__label">
                {theme === 'dark' ? <Moon size={16} /> : theme === 'light' ? <Sun size={16} /> : <Monitor size={16} />}
                {t('settings.theme')}
              </span>
              <span className="settingrow__control">
                <Segmented
                  label={t('settings.theme')}
                  value={theme}
                  onChange={(next: ThemeMode) => void appStore.setTheme(next)}
                  options={[
                    { value: 'light', label: t('settings.theme.light') },
                    { value: 'dark', label: t('settings.theme.dark') },
                    { value: 'system', label: t('settings.theme.system') },
                  ]}
                />
              </span>
            </div>
          ) : null}
          {!appearanceLocked ? (
            <div className="settingrow">
              <span className="settingrow__label">{t('settings.accent')}</span>
              <span className="settingrow__control">
                <div className="accentpick" role="group" aria-label={t('settings.accent')}>
                  {ACCENT_OPTIONS.map((option) => (
                    <button
                      key={option.id}
                      type="button"
                      className="accentpick__item"
                      data-accent={option.id}
                      aria-pressed={accent === option.id}
                      aria-label={t(option.labelKey)}
                      title={t(option.labelKey)}
                      onClick={() => chooseAccent(option.id)}
                    >
                      <span className="accentpick__dot" aria-hidden />
                    </button>
                  ))}
                </div>
              </span>
            </div>
          ) : null}
          <div className="settingrow">
            <span className="settingrow__label">
              <Languages size={16} />
              {t('settings.language')}
            </span>
            <span className="settingrow__control settingrow__control--picker">
              <Picker
                label={t('settings.language')}
                value={locale}
                onChange={(next: Locale) => void appStore.setLocale(next)}
                options={[
                  { value: 'zh-Hans', label: localeLabels['zh-Hans'] },
                  { value: 'zh-Hant', label: localeLabels['zh-Hant'] },
                  { value: 'ja', label: localeLabels.ja },
                  { value: 'es', label: localeLabels.es },
                  { value: 'fr', label: localeLabels.fr },
                  { value: 'de', label: localeLabels.de },
                  { value: 'en', label: localeLabels.en },
                  { value: 'system', label: localeLabels.system },
                ]}
              />
            </span>
          </div>
          {!appearanceLocked ? (
            <div className="settingrow">
              <span className="settingrow__label">{t('settings.density')}</span>
              <span className="settingrow__control">
                <Segmented
                  label={t('settings.density')}
                  value={density}
                  disabled={appearanceLocked}
                  onChange={(next) => void appStore.setDensity(next)}
                  options={[
                    { value: 'compact', label: t('settings.density.compact') },
                    { value: 'standard', label: t('settings.density.standard') },
                    { value: 'relaxed', label: t('settings.density.relaxed') },
                  ]}
                />
              </span>
            </div>
          ) : null}
          <div className="settingrow">
            <span className="settingrow__label">{t('settings.week_start')}</span>
            <span className="settingrow__control">
              <Segmented
                label={t('settings.week_start')}
                value={weekStartMonday ? 'monday' : 'sunday'}
                onChange={(next) => void appStore.setWeekStart(next === 'monday')}
                options={[
                  { value: 'monday', label: t('settings.monday') },
                  { value: 'sunday', label: t('settings.sunday') },
                ]}
              />
            </span>
          </div>

          {/**
           * Motion switch.
           *
           * Lives beside the theme because it is the same kind of choice: how the app
           * feels rather than what it does. The value goes to `<html data-motion>`,
           * where one CSS rule stops every animation in the app at once.
           */}
          {!appearanceLocked ? (
            <>
              <div className="settingrow">
                <span className="settingrow__label">{t('settings.background')}</span>
                <span className="settingrow__control">
                  <input
                    ref={backgroundInput}
                    type="file"
                    accept="image/*"
                    className="sr-only"
                    onChange={(event) => {
                      void chooseBackground(event.target.files?.[0] ?? null);
                      event.target.value = '';
                    }}
                  />
                  <Button small variant="secondary" onClick={() => backgroundInput.current?.click()}>
                    <Upload size={14} aria-hidden />
                    {t('settings.background_choose')}
                  </Button>
                  {storedAppearance.background ? (
                    <Button
                      small
                      variant="text"
                      onClick={() => updateAppearance({ background: '' })}
                    >
                      {t('settings.background_remove')}
                    </Button>
                  ) : null}
                </span>
              </div>
              {storedAppearance.background ? (
                <div className="appearance-preview">
                  <img src={storedAppearance.background} alt="" />
                </div>
              ) : null}
              <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
                {t('settings.background_hint')}
              </div>
              <div className="settingrow">
                <span className="settingrow__label">{t('settings.blur')}</span>
                <span className="settingrow__control appearance-range">
                  <input
                    type="range"
                    min={0}
                    max={24}
                    step={1}
                    value={storedAppearance.blur}
                    aria-label={t('settings.blur')}
                    onChange={(event) => updateAppearance({ blur: Number(event.target.value) })}
                  />
                  <span className="dim">{storedAppearance.blur}px</span>
                </span>
              </div>
              <div className="settingrow">
                <span className="settingrow__label">{t('settings.card_alpha')}</span>
                <span className="settingrow__control appearance-range">
                  <input
                    type="range"
                    min={0.2}
                    max={0.9}
                    step={0.01}
                    value={storedAppearance.cardAlpha}
                    aria-label={t('settings.card_alpha')}
                    onChange={(event) => updateAppearance({ cardAlpha: Number(event.target.value) })}
                  />
                  <span className="dim">{Math.round(storedAppearance.cardAlpha * 100)}%</span>
                </span>
              </div>
              <div className="settingrow">
                <span className="settingrow__label">{t('settings.large_alpha')}</span>
                <span className="settingrow__control appearance-range">
                  <input
                    type="range"
                    min={0.5}
                    max={0.9}
                    step={0.01}
                    value={storedAppearance.largeAlpha}
                    aria-label={t('settings.large_alpha')}
                    onChange={(event) => updateAppearance({ largeAlpha: Number(event.target.value) })}
                  />
                  <span className="dim">{Math.round(storedAppearance.largeAlpha * 100)}%</span>
                </span>
              </div>
              <div className="settingrow">
                <span className="settingrow__label">{t('settings.radius')}</span>
                <span className="settingrow__control appearance-range">
                  <input
                    type="range"
                    min={6}
                    max={24}
                    step={1}
                    value={storedAppearance.radius}
                    aria-label={t('settings.radius')}
                    onChange={(event) => updateAppearance({ radius: Number(event.target.value) })}
                  />
                  <span className="dim">{storedAppearance.radius}px</span>
                </span>
              </div>
              <div className="settingrow">
                <span className="settingrow__label">{t('settings.glass')}</span>
                <span className="settingrow__control">
                  <Switch
                    checked={storedAppearance.glass}
                    label={t('settings.glass')}
                    onChange={(next) => updateAppearance({ glass: next })}
                  />
                </span>
              </div>
              <div className="settingrow">
                <span className="settingrow__label">{t('settings.priority_colors')}</span>
                <span className="settingrow__control priority-colors">
                  {(
                    [
                      ['priorityHigh', 'task.priority.high'],
                      ['priorityMedium', 'task.priority.medium'],
                      ['priorityLow', 'task.priority.low'],
                      ['priorityNone', 'task.priority.none'],
                    ] as const
                  ).map(([key, labelKey]) => (
                    <label key={key} className="priority-color" title={t(labelKey)}>
                      <input
                        type="color"
                        value={`#${storedAppearance[key]}`}
                        aria-label={t(labelKey)}
                        onChange={(event) =>
                          updateAppearance({
                            [key]: event.target.value.slice(1).toUpperCase(),
                          } as Partial<typeof storedAppearance>)
                        }
                      />
                      <span>{t(labelKey)}</span>
                    </label>
                  ))}
                </span>
              </div>
            </>
          ) : null}

          <div className="settingrow">
            <span className="settingrow__label">{t('settings.motion')}</span>
            <span className="settingrow__control">
              <Switch
                checked={motionOn}
                label={t('settings.motion')}
                onChange={(next) => {
                  setMotionOn(next);
                  document.documentElement.dataset.motion = next ? 'on' : 'off';
                  try {
                    localStorage.setItem('remindsync.motion', next ? 'on' : 'off');
                  } catch {
                    // Private browsing can refuse the write; the choice still applies now.
                  }
                }}
              />
            </span>
          </div>
          <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
            {t('settings.motion_hint')}
          </div>
        </div>
      </section>

      <section className="section">
        <div className="section__head">{t('settings.notifications')}</div>
        <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
          {/**
           * 顶部：左边是标题与状态，右边是「开启通知 / 发送测试通知」。
           *
           * 这两个按钮必须和标题在同一条水平线上（space-between），左右才平衡；
           * 提醒声音放不进那一行（五个选项 + 两个按钮在 735px 里会换行），
           * 于是紧跟在这条说明下面、带着自己的标签，仍然属于顶部这块，
           * 而不是之前那种「自己占一行、和桌面端那块重复」的孤立控件。
           */}
          <div className="notifyhead">
            <div className="notifyhead__text">
              <span className="notifyhead__title">
                <Bell size={16} aria-hidden />
                {t('settings.notifications')}
              </span>
              <span className="dim notifyhead__status">
                {notifications.permission === 'granted'
                  ? desktopAvailable()
                    ? t('settings.notifications.desktop')
                    : t('settings.notifications.granted')
                  : notifications.permission === 'denied'
                    ? t('settings.notifications.denied')
                    : notifications.permission === 'unsupported'
                      ? t('settings.notifications.unsupported')
                      : t('settings.notifications.default')}
              </span>
            </div>
            <div className="notifyhead__actions">
              <Button
                small
                onClick={() => {
                  // 直接跳到系统的通知设置页：Windows 上是 ms-settings:notifications。
                  // 打不开时（浏览器里跑）先要一次权限，至少把浏览器的提示弹出来。
                  void openSystemSettings('ms-settings:notifications').then((ok) => {
                    if (!ok) void appStore.requestNotificationPermission();
                  });
                }}
              >
                {t('settings.notifications.enable')}
              </Button>
              <Button
                small
                onClick={() => {
                  void appStore.sendTestNotification().then((ok) => {
                    if (ok) appStore.toast({ messageKey: 'settings.notifications.sent' });
                  });
                }}
              >
                {t('settings.notifications.test')}
              </Button>
            </div>
          </div>
          <div className="notifysound">
            <span className="dim notifysound__label">{t('settings.sound')}</span>
            {isNativeApp() ? (
              <span className="dim notifysound__hint">{t('settings.sound.device_hint')}</span>
            ) : (
              <Segmented
                label={t('settings.sound')}
                value={sound}
                onChange={(next) => void appStore.setNotificationSound(next)}
                options={[
                  { value: 'system', label: t('settings.sound.system') },
                  { value: 'chime', label: t('settings.sound.chime') },
                  { value: 'bell', label: t('settings.sound.bell') },
                  { value: 'pulse', label: t('settings.sound.pulse') },
                  { value: 'none', label: t('settings.sound.none') },
                ]}
              />
            )}
          </div>
          {isNativeApp() && (!nativeNotifications.granted || !nativeNotifications.exactAlarms) ? (
            <div className="notice">
              <AlertTriangle size={14} aria-hidden />
              <span style={{ flex: 1 }}>
                {!nativeNotifications.granted ? t('native.notify.permission_missing') : t('native.notify.exact_missing')}
              </span>
              <Button small onClick={() => void appStore.openNativeNotificationSettings()}>
                {t('native.notify.open_settings')}
              </Button>
            </div>
          ) : null}
          {desktop.available && notificationIssues ? (
            <div className="notice">
              <AlertTriangle size={14} aria-hidden />
              <span style={{ flex: 1 }}>{t('desktop.notify.system_off')}</span>
              <Button small onClick={() => void openSystemSettings(notificationIssues.settingsHint)}>
                {t('native.notify.open_settings')}
              </Button>
            </div>
          ) : null}

          {/**
           * The setup guide, collapsed by default.
           *
           * A reminder app that does not tell the user about "Alarms & reminders",
           * battery optimisation and ROM autostart will be blamed for not ringing —
           * and the blame is fair, because on Android those switches decide whether
           * an alarm is allowed to fire at all.
           */}
          <details className="guide">
            <summary>
              <Bell size={14} aria-hidden />
              <span className="guide__title">{t('settings.notify.guide_title')}</span>
              <span className="dim guide__summary">{t('settings.notify.guide_summary')}</span>
            </summary>
            <pre className="guide__steps">{t('settings.notify.guide_steps')}</pre>
          </details>
          {/**
           * 已排好的提醒：默认收起。
           *
           * 十几条时间铺开会把整页撑得很长，而它是个「核对一下」的清单，不是
           * 每天都要看的。展开/收起记在 localStorage 里，下次打开还是上次那样。
           */}
          {watched.length > 0 ? (
            <div className="scheduled">
              <button
                type="button"
                className="scheduled__toggle"
                aria-expanded={watchedOpen}
                onClick={toggleWatched}
              >
                <ChevronDown size={14} className={watchedOpen ? 'chevron chevron--open' : 'chevron'} aria-hidden />
                <span>{t('settings.notifications.scheduled', { count: watched.length })}</span>
              </button>
              {watchedOpen ? (
                <ul className="scheduled__list">
                  {watched.map((item, index) => (
                    <li className="scheduled__item" key={`${item.taskId}-${index}`}>
                      <span className="scheduled__name">{item.taskTitle}</span>
                      <span className="mono dim">{formatTime(item.fireAt, locale)}</span>
                    </li>
                  ))}
                </ul>
              ) : null}
            </div>
          ) : null}
        </div>
      </section>

      {!isStaticSite && (
        <>
          <SyncSection />
          {SHOW_SECURITY && <VaultSection />}
          <SelfTestSection />
          <DesktopSection />
        </>
      )}
      {SHOW_AI && <AiSection />}
      <BackupSection />

      {/**
       * 安全模块整体由 SHOW_SECURITY 控制；恢复码入口因此单独放进「关于」，
       * 否则隐藏安全模块就会连「唯一的离线救命绳」一起藏掉。
       */}
      {SHOW_SECURITY ? (
        <section className="section">
          <div className="section__head">{t('settings.security')}</div>
          <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
            <div className="row" style={{ gap: 'var(--space-2)', flexWrap: 'wrap' }}>
              <Button small onClick={() => appStore.lock()}>
                <Lock size={14} />
                {t('settings.lock_now')}
              </Button>
            </div>
            <div className="notice">
              <Shield size={14} aria-hidden />
              <span>{t('sync.encryption_on')}</span>
            </div>

            <div className="settingrow">
              <span className="settingrow__label" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 2 }}>
                <span>{t('auth.keep_unlocked')}</span>
                <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
                  {desktop.secureStorage ? t('auth.keep_unlocked_hint') : t('auth.keep_unlocked_unavailable')}
                </span>
              </span>
              <span className="settingrow__control">
                <Switch
                  checked={desktop.stayUnlocked}
                  label={t('auth.keep_unlocked')}
                  disabled={!desktop.secureStorage}
                  onChange={(next) => void appStore.setStayUnlocked(next)}
                />
              </span>
            </div>

            <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('auth.auto_lock_hint')}</div>
          </div>
        </section>
      ) : null}

      {!isStaticSite ? (
        <>
        <DeviceNameSection />
  
        <section className="section">
          <div className="section__head">{t('settings.danger_zone')}</div>
          <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
            <div className="dim" style={{ fontSize: 'var(--fs-caption)' }}>{t('settings.wipe_desc')}</div>
            <div>
              <Button
                variant="danger"
                small
                onClick={() => {
                  void askConfirm({
                    title: t('settings.wipe'),
                    message: t('settings.wipe_confirm'),
                    confirmLabel: t('settings.wipe'),
                    danger: true,
                  }).then((ok) => {
                    if (ok) void appStore.wipeLocal();
                  });
                }}
              >
                {t('settings.wipe')}
              </Button>
            </div>
  
          </div>
        </section>
  
        {/* 支持作者：和「危险操作」同级，默认收起。 */}
        <section className="section">
          <div className="panel stack" style={{ gap: 'var(--space-2)' }}>
            <details>
              <summary style={{ cursor: 'pointer', fontSize: 'var(--fs-caption)' }}>
                {t('support.title')}
              </summary>
              <div className="stack" style={{ gap: 'var(--space-2)', marginTop: 'var(--space-2)' }}>
                <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
                  {t('support.hint')}
                </div>
                <img
                  src="./images/support.png"
                  alt={t('support.title')}
                  style={{
                    width: '100%',
                    maxWidth: 420,
                    borderRadius: 'var(--radius-control)',
                    border: '1px solid var(--border-default)',
                  }}
                />
              </div>
            </details>
          </div>
        </section>
  
        <LicenseSection />
        </>
      ) : null}

      <section className="section">
        <div className="section__head">{t('settings.about')}</div>
        <div className="panel stack" style={{ fontSize: 'var(--fs-caption)' }}>
          <div className="settingrow">
            <span className="muted">{t('settings.version')}</span>
            <span className="mono">v{APP_VERSION}</span>
          </div>
          <div className="settingrow">
            <span className="muted">{t('settings.storage')}</span>
            <span className="mono">{storageKind}</span>
          </div>
          <div className="settingrow">
            <span className="settingrow__label" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 2 }}>
              <span>{t('settings.tour_reset')}</span>
              <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('settings.tour_reset_hint')}</span>
            </span>
            <span className="settingrow__control">
              <Button small data-tour-reset="true" onClick={() => restartSpotlightTour()}>
                {t('settings.tour_reset')}
              </Button>
            </span>
          </div>
          {/**
           * 「查看恢复码」入口已移除。
           *
           * 12 词只从手机端生成：电脑只负责把那串东西**输入**进来（见同步设置里
           * 的「同步密钥」一栏）。桌面端再摆一个「查看 / 重新生成」的入口，等于
           * 给了第二条钥匙来源，用户会以为电脑也能建钥匙。
           */}
          <div className="settingrow">
            <span className="muted">{t('app.tagline')}</span>
            <span>{t('sync.encryption_on')}</span>
          </div>
          <div className="settingrow">
            <span className="settingrow__label" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 2 }}>
              <span>{t('update.force')}</span>
              <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('update.force_hint')}</span>
            </span>
            <span className="settingrow__control">
              <Button small loading={updating} onClick={() => void appStore.reloadLatest()}>
                <RefreshCw size={14} />
                {updating ? t('update.reloading') : t('update.reload')}
              </Button>
            </span>
          </div>
          <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('update.stale_hint')}</div>
        </div>
      </section>

      {recoveryWords ? (
        <SyncKeyModal
          words={recoveryWords}
          onClose={() => setRecoveryWords(null)}
        />
      ) : null}
    </div>
  );
}

function DeviceNameSection() {
  const t = useT();
  const deviceName = useApp((s) => s.deviceName);
  const [draft, setDraft] = useState(deviceName);
  useEffect(() => setDraft(deviceName), [deviceName]);
  return (
    <section className="section">
      <div className="section__head">{t('settings.device_name')}</div>
      <div className="panel">
        <div className="settingrow">
          <span className="settingrow__control" style={{ flex: '1 1 240px' }}>
            <input className="input" value={draft} onChange={(event) => setDraft(event.target.value)} aria-label={t('settings.device_name')} />
          </span>
          <Button small onClick={() => void appStore.setDeviceName(draft.trim() || 'Web')}>
            {t('common.save')}
          </Button>
        </div>
      </div>
    </section>
  );
}

/* ------------------------------------------------------------------ */
/* Sync                                                                */
/* ------------------------------------------------------------------ */

function SyncSection() {
  const t = useT();
  const webdav = useApp((s) => s.webdav);
  const sync = useApp((s) => s.sync);
  const devices = useApp((s) => s.devices);
  const locale = useApp((s) => s.locale);
  const license = useApp((s) => s.license);
  const trialStartedAt = useApp((s) => s.trialStartedAt);
  const now = useApp((s) => s.now);
  const canSync = useMemo(() => appStore.entitlementStatus.canSync, [license, trialStartedAt, now]);
  const lan = useApp((s) => s.lan);
  const quickSync = useApp((s) => s.quickSync);
  const [form, setForm] = useState<WebdavConfig>(() => {
    const base =
      webdav ?? {
        // 空地址：不替用户选服务商。
        url: '',
        username: '',
        password: '',
        root: 'remindsync',
        mode: defaultDavMode(),
      };
    // Static hosting has no local relay; never start the form in relay mode.
    return isStaticSite ? { ...base, mode: 'direct' } : base;
  });
  const [testing, setTesting] = useState(false);
  const [testResult, setTestResult] = useState<{ ok: boolean; messageKey: string; detail?: string } | null>(null);
  const [syncKey, setSyncKey] = useState('');
  const [joinBusy, setJoinBusy] = useState(false);
  const [joinMsg, setJoinMsg] = useState<string | null>(null);
  const looksLikeWords = isRecoveryWellFormed(normalizeRecovery(syncKey));

  /**
   * 把上次用过的那 12 个词填回来。
   *
   * 以前填完之后就把输入框清空、词也不留，重启后这一栏空空如也。用户看到的
   * 是「我填的密钥被删了」，于是反复重填、重新生成，反而把网盘上的密钥搅乱。
   * 词现在存在本机密钥库里（和主密钥同等保护），这里只是把它显示出来。
   */
  useEffect(() => {
    let alive = true;
    void appStore.syncKeyWords().then((value) => {
      if (!alive || !value) return;
      setSyncKey((current) => (current.trim().length === 0 ? value : current));
    });
    return () => {
      alive = false;
    };
  }, []);

  /**
   * 网盘上有没有同步密钥（`vault.bin`）：null = 还没探测过。
   *
   * 空网盘和已有网盘是两套完全不同的下一步：空的时候这台的正确动作是
   * 「创建同步密钥」，已有的时候才是「用同步密钥连上」。以前界面只有后者，
   * 空网盘上填什么都会失败，用户不知道第一步该干什么。
   */
  const [driveVault, setDriveVault] = useState<boolean | null>(null);

  /**
   * 用手机端生成的 12 个词连上网盘上那份 vault。
   *
   * **电脑端不需要自己的密码**：那 12 个词就是全部。填进来 → 解开 → 保存 →
   * 主密钥留在本机，之后照常同步。网盘上的 vault 原样保留，手机那份照旧有效。
   */
  async function joinWithKey(): Promise<void> {
    setJoinBusy(true);
    setJoinMsg(null);
    try {
      const vault = await fetchRemoteVault(form);
      if (!vault) throw new Error(t('vault.join.nothing'));
      // 电脑端**只认手机给的那 12 个词**。
      //
      // 以前这里还有一个「填的是当初设的密码就直接用它解」的分支：那是手机端的
      // 主口令概念，拿到桌面端就变成了第二条钥匙——用户会以为自己在这台电脑上
      // 设过什么密码，其实是远端那份口令。现在一律按 12 词处理，填错就说填错了。
      const words = normalizeRecovery(syncKey);
      if (!isRecoveryWellFormed(words)) {
        throw new Error(t('vault.words_only'));
      }
      await appStore.unlockWithRecoveryWords(vault, words);
      await appStore.saveWebdav(form);
      // 不清空：这 12 个词已经存进本机密钥库，留在框里用户才相信「它记住了」。
      setJoinMsg(t('vault.join_done'));
    } catch (caught) {
      setJoinMsg(caught instanceof Error ? caught.message : t('error.unknown'));
    } finally {
      setJoinBusy(false);
    }
  }

  /**
   * 「保存」：需要的时候顺手把这串钥匙用起来，再写本地配置。
   *
   * 这一步取代了原来单独的「用这个密钥连上」按钮——两个按钮问的是同一件事
   * （把这串钥匙用起来），用户还得先猜该点哪一个。
   *
   *  * 同步密钥那一栏空着 → 只保存地址 / 账号 / 密码；
   *  * 填了 12 个词 → 解出网盘上的主密钥，这台电脑就用同一把钥匙了。
   *
   * 电脑端**不要**再让用户设一个本地口令：那 12 个词已经够了。
   */
  async function saveAndJoin(): Promise<void> {
    if (syncKey.trim().length > 0 && driveVault === true) {
      await joinWithKey();
      return;
    }
    await appStore.saveWebdav(form);
    appStore.toast({ messageKey: 'common.save' });
  }

  // 同步诊断的日志面板已经去掉（它只是排障用，日常没有价值）。
  // 状态还留着，方便以后要恢复时直接接回来。
  const [showLog] = useState(false);
  // Configured connection first, details on demand: the device list is what most
  // visits are about, so it stays visible while the form folds away.
  const [showConnection, setShowConnection] = useState(false);

  /**
   * Mirror the *saved* configuration into the form — but only when the saved values
   * actually change.
   *
   * Depending on `webdav` directly compared object identity: every time the store
   * re-emitted its state, the effect ran and replaced whatever the user had typed
   * with the last saved values. Clicking "test connection" was enough to wipe the
   * username field, which is exactly what the user reported.
   */
  const savedConfigKey = webdav ? JSON.stringify(webdav) : '';
  useEffect(() => {
    if (webdav) setForm(webdav);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [savedConfigKey]);

  /**
   * 展开连接设置（或保存过的配置变了）时探测一次网盘，决定显示「创建」还是「连接」。
   *
   * 只在用户动作之后探测：不在后台定时轮询，也不跟着每个按键重跑。`form.url`
   * 刻意不进依赖数组——输入过程中不该发请求。
   */
  useEffect(() => {
    if (!showConnection) return undefined;
    if (!form.url.trim()) {
      setDriveVault(null);
      return undefined;
    }
    let alive = true;
    void appStore
      .remoteVaultExists()
      .then((exists) => {
        if (alive) setDriveVault(exists);
      })
      .finally(() => {
      });
    return () => {
      alive = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [showConnection, savedConfigKey]);

  /**
   * 未授权：整个同步卡片（含「立即同步」按钮）不渲染。
   *
   * 唯一保留的是「你以前配置过同步」的一句说明——不是入口，只是告诉用户
   * 本机数据还在、激活后会自动恢复。从未配置过的人则什么都看不到。
   */
  if (!canSync) {
    const hadSync = Boolean(webdav) || lan.enabled || lan.peers.length > 0;
    if (!hadSync) return null;
    return (
      <section className="section" data-sync-locked="true">
        <div className="notice notice--locked">
          <Lock size={14} aria-hidden />
          <span className="notice__body">
            <span className="notice__title">{t('license.sync_locked')}</span>
            <span className="dim notice__hint">{t('license.sync_saved_note')}</span>
          </span>
        </div>
      </section>
    );
  }

  return (
    <section className="section" data-tour="settings-sync">
      <div className="section__head">{t('settings.sync')}</div>
      <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
        <button
          type="button"
          className="settingrow settingrow--button"
          aria-expanded={showConnection}
          onClick={() => setShowConnection(!showConnection)}
        >
          <span className="settingrow__label">
            <Cloud size={16} />
            {t('sync.title')}
          </span>
          <span className="settingrow__control muted" style={{ fontSize: 'var(--fs-caption)' }}>
            {sync.lastSyncedAt ? t('sync.last_synced', { time: agoShort(t, sync.lastSyncedAt) }) : t('sync.never')}
            {` · ${quickSync ? t('sync.quick_check') : t('sync.quick_check_off')}`}
            {devices.length > 0 ? ` · ${t('sync.devices', { count: devices.length })}` : ''}
            <ChevronDown size={14} className={showConnection ? 'chevron chevron--open' : 'chevron'} aria-hidden />
          </span>
        </button>

        <DeviceList />

        {/* 及时同步：可见时每 5 分钟只 GET 一次 manifest；开关默认开。 */}
        <div className="settingrow">
          <span className="settingrow__label">{t('sync.quick_check_label')}</span>
          <span className="settingrow__control">
            <Switch
              checked={quickSync}
              onChange={(next) => void appStore.setQuickSync(next)}
              label={t('sync.quick_check_label')}
            />
          </span>
        </div>
        <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
          {t('sync.quick_check_hint')}
        </div>

      {/* 局域网同步已移除 */}
      {false && <LanSection />}

        {showConnection ? (
          <>
        <Field label={t('onboarding.dav.url')} htmlFor="dav-url">
          <input
            id="dav-url"
            className="input"
            value={form.url}
            onChange={(event) => setForm({ ...form, url: event.target.value })}
            placeholder="https://dav.example.com/dav"
          />
        </Field>

        <div className="fieldrow">
          <Field label={t('onboarding.dav.username')} htmlFor="dav-user">
            <input id="dav-user" className="input" value={form.username} onChange={(event) => setForm({ ...form, username: event.target.value })} autoComplete="username" />
          </Field>
          <Field label={t('onboarding.dav.password')} htmlFor="dav-pass">
            <input
              id="dav-pass"
              className="input"
              type="password"
              value={form.password}
              onChange={(event) => setForm({ ...form, password: event.target.value })}
              autoComplete="current-password"
            />
          </Field>
          <Field label={t('onboarding.dav.root')} htmlFor="dav-root">
            <input id="dav-root" className="input" value={form.root} onChange={(event) => setForm({ ...form, root: event.target.value })} />
          </Field>
        </div>

        {/*
         * 电脑端**不再创建**同步密钥。
         *
         * 手机是主力设备：12 词和主口令都只在手机上生成，电脑只负责把那串东西
         * 填进下面的「同步密钥」一栏。桌面端再留一个「创建」入口，等于给了第二
         * 条钥匙来源，用户会以为两边各有一把，最后谁都记不清哪把是真的。
         */}
        {driveVault === false ? (
          <div className="notice" style={{ alignItems: 'flex-start' }}>
            <Cloud size={14} aria-hidden />
            <span className="notice__body">
              <span className="notice__title">{t('vault.create.desktop_only_title')}</span>
              <span className="dim notice__hint">{t('vault.create.desktop_only_desc')}</span>
            </span>
          </div>
        ) : null}

        {/* 手机端生成的 12 个词填在这里：填完这台电脑就和手机用同一把钥匙了。
            电脑端**不再**要「这台电脑的密码」——那 12 个词就是全部，填完保存即可。 */}
        <Field label={t('vault.credential')} htmlFor="dav-synckey">
          <input
            id="dav-synckey"
            className="input"
            type="password"
            value={syncKey}
            onChange={(event) => setSyncKey(event.target.value)}
            placeholder={t('vault.credential_hint')}
            autoComplete="off"
          />
        </Field>
        {looksLikeWords ? (
          <div className="notice" style={{ alignItems: 'flex-start' }}>
            <Check size={14} aria-hidden />
            <span className="notice__body">
              <span className="notice__title">{t('vault.words_ready')}</span>
              <span className="dim notice__hint">{t('vault.words_ready_hint')}</span>
            </span>
          </div>
        ) : null}
        {/* 「用这个密钥连上」按钮已移除：连上这件事并进这一行最右边的「保存」。
            两个按钮问的是同一件事（把这串钥匙用起来），用户还得先猜点哪个。 */}
        <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('vault.join_hint')}</div>
        {joinMsg ? (
          <div className="notice">
            <Check size={14} aria-hidden />
            <span>{joinMsg}</span>
          </div>
        ) : null}

        <div className="settingrow">
          <span className="settingrow__label">{t('onboarding.dav.relay')}</span>
          <span className="settingrow__control">
            <Switch
              checked={isStaticSite ? false : form.mode === 'relay'}
              disabled={isStaticSite}
              onChange={(next) => setForm({ ...form, mode: next ? 'relay' : 'direct' })}
              label={t('onboarding.dav.relay')}
            />
          </span>
        </div>
        <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
          {isStaticSite
            ? t('sync.relay_offline_hint')
            : form.mode === 'relay'
              ? t('sync.relay_hint')
              : t('sync.cors_hint')}
        </div>
          </>
        ) : null}

        <div className="row" style={{ gap: 'var(--space-2)', flexWrap: 'wrap', alignItems: 'center' }}>
          <Button small onClick={() => void appStore.syncNow()}>
            <RefreshCw size={14} />
            {t('sync.sync_now')}
          </Button>
          <Button
            small
            loading={testing}
            onClick={() => {
              setTesting(true);
              void appStore
                .testConnection(form)
                .then(setTestResult)
                .finally(() => setTesting(false));
            }}
          >
            {testing ? t('sync.testing') : t('sync.test_connection')}
          </Button>
          {/* 「保存」贴在行的最右：它是这一行唯一的「完成」动作。 */}
          <span style={{ flex: 1 }} />
          <Button small variant="primary" loading={joinBusy} onClick={() => void saveAndJoin()}>
            {t('common.save')}
          </Button>
        </div>

        {testResult ? (
          <div className="notice">
            {testResult.ok ? <Shield size={14} aria-hidden /> : <AlertTriangle size={14} aria-hidden />}
            <span>
              {testResult.ok ? t('sync.connection_success') : t('sync.connection_failed', { reason: t(testResult.messageKey) })}
              {!testResult.ok && testResult.detail ? <span className="dim"> · {testResult.detail.slice(0, 160)}</span> : null}
            </span>
          </div>
        ) : null}

        {sync.status === 'error' ? (
          <div className="notice">
            <AlertTriangle size={14} aria-hidden />
            <span>
              {isRateLimited(sync.lastErrorDetail)
                ? t('error.rate_limited')
                : t(sync.lastError ?? 'error.unknown')}
              {/* 503 的原文是一段 XML，摆出来只会让人以为配置坏了。 */}
              {sync.lastErrorDetail && !isRateLimited(sync.lastErrorDetail) ? (
                <span className="logline__reason">{sync.lastErrorDetail.slice(0, 300)}</span>
              ) : null}
            </span>
          </div>
        ) : null}

        {(sync.problems?.length ?? 0) > 0 ? (
          <div className="stack" style={{ gap: 4, fontSize: 'var(--fs-caption)' }}>
            <span className="dim">{t('sync.problems')}</span>
            {(sync.problems ?? []).slice(0, 3).map((problem, index) => (
              <div key={`${problem.at}-${index}`}>
                <span>{t(problem.messageKey, problem.args)}</span>
                {problem.detail ? <span className="logline__reason">{problem.detail.slice(0, 200)}</span> : null}
              </div>
            ))}
          </div>
        ) : null}

        <div className="row" style={{ gap: 'var(--space-4)', flexWrap: 'wrap', fontSize: 'var(--fs-caption)' }}>
          <span className="muted">
            {t('sync.phase')}: <span className="mono">{sync.phase}</span>
          </span>
          <span className="muted">
            {t('sync.ops')}: <span className="mono">{sync.opsLastRun}</span>
          </span>
          <span className="muted">
            {t('sync.bytes')}: <span className="mono">{Math.round(sync.bytesLastRun / 1024)} KB</span>
          </span>
          {sync.nextRetryAt ? <span className="muted">{t('sync.retry_in', { time: new Date(sync.nextRetryAt).toLocaleTimeString() })}</span> : null}
        </div>

        {showLog ? (
          <div className="stack" style={{ fontSize: 'var(--fs-caption)' }}>
            <span className="dim">{t('sync.diagnostics_desc')}</span>
            {sync.log.length === 0 ? (
              <span className="dim">{t('sync.log.empty')}</span>
            ) : (
              sync.log.map((entry, index) => (
                <div key={index}>
                  <div className="settingrow" style={{ minHeight: 20 }}>
                    <span className={entry.level === 'error' ? '' : 'muted'}>{t(entry.messageKey, entry.args)}</span>
                    <span className="mono dim">{formatTime(entry.at, locale)}</span>
                  </div>
                  {entry.args?.reason ? <span className="logline__reason">{String(entry.args.reason).slice(0, 300)}</span> : null}
                </div>
              ))
            )}
            <div>
              <Button
                small
                variant="text"
                onClick={() => {
                  void askConfirm({
                    title: t('sync.reset'),
                    message: t('sync.reset_confirm'),
                    confirmLabel: t('common.reset'),
                  }).then((ok) => {
                    if (ok) void appStore.resetSync();
                  });
                }}
              >
                {t('sync.reset')}
              </Button>
            </div>
          </div>
        ) : null}
      </div>
    </section>
  );
}

/* ------------------------------------------------------------------ */
/* LAN-first sync                                                      */
/* ------------------------------------------------------------------ */

/**
 * 「优先局域网」卡片：一个开关、已配对设备、本机配对码/地址。
 *
 * 默认关。打开后每次同步先试局域网，失败自动回退网盘；开关状态和配对
 * 信息都存在本地 meta 里，重启后还在。
 */
function LanSection() {
  const t = useT();
  const lan = useApp((s) => s.lan);
  const sync = useApp((s) => s.sync);
  const desktop = useApp((s) => s.desktop);
  const [pairOpen, setPairOpen] = useState(false);
  const [address, setAddress] = useState('192.168.1.23:48620');
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [pairError, setPairError] = useState<string | null>(null);
  const [checks, setChecks] = useState<Record<string, { ok: boolean; text: string }>>({});
  const [checking, setChecking] = useState<string | null>(null);

  const server = lan.server;
  // 127.0.0.1 只给本机 self-peer 用；给手机看的是局域网地址。
  const lanAddresses = server.addresses.filter(
    (address) => !address.startsWith('127.') && !address.startsWith('[::1]'),
  );
  const displayAddresses = lanAddresses.length > 0 ? lanAddresses : server.addresses;
  const transport =
    sync.transport === 'lan'
      ? t('sync.transport.lan', { name: sync.transportName ?? '' })
      : sync.transport === 'remote'
        ? t('sync.transport.remote')
        : t('sync.transport.none');

  async function pair(): Promise<void> {
    setBusy(true);
    setPairError(null);
    try {
      const result = await appStore.pairLanDevice(address, code);
      if (!result.peer) {
        const reason = result.messageKey ? t(result.messageKey, result.args) : t('error.unknown');
        setPairError(result.detail ? `${reason} · ${result.detail}` : reason);
        return;
      }
      setPairOpen(false);
      setCode('');
      setPairError(null);
      appStore.toast({
        messageKey: 'settings.sync.lan_paired',
        args: { name: result.peer.name },
      });
    } finally {
      setBusy(false);
    }
  }

  async function check(deviceId: string, name: string): Promise<void> {
    setChecking(deviceId);
    try {
      const result = await appStore.checkLanPeer(deviceId);
      if (result.ok) {
        setChecks((current) => ({ ...current, [deviceId]: { ok: true, text: t('settings.sync.lan_check_ok', { name }) } }));
        return;
      }
      const reason = t(result.messageKey, result.args);
      setChecks((current) => ({
        ...current,
        [deviceId]: {
          ok: false,
          text: t('settings.sync.lan_check_failed', {
            name,
            reason: result.detail ? `${reason} · ${result.detail}` : reason,
          }),
        },
      }));
    } finally {
      setChecking(null);
    }
  }

  return (
    <div className="stack" style={{ gap: 'var(--space-2)' }}>
      <div className="settingrow">
        <span className="settingrow__label">
          <Wifi size={16} />
          {t('settings.sync.lan_title')}
        </span>
        <span className="settingrow__control">
          <Switch
            checked={lan.enabled}
            onChange={(next) => void appStore.setLanEnabled(next)}
            label={t('settings.sync.lan_title')}
          />
        </span>
      </div>
      <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('settings.sync.lan_hint')}</div>

      {lan.enabled ? (
        <>
          <div className="row" style={{ gap: 'var(--space-2)', flexWrap: 'wrap', alignItems: 'center' }}>
            <Button
              small
              onClick={() => {
                setPairError(null);
                setPairOpen(true);
              }}
            >
              <Wifi size={14} />
              {t('settings.sync.lan_pair')}
            </Button>
            <span className="dim" style={{ fontSize: 'var(--fs-caption)' }}>{transport}</span>
          </div>

          <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
            {lan.peers.length === 0
              ? t('settings.sync.lan_no_peers')
              : t('settings.sync.lan_peers', { names: lan.peers.map((peer) => peer.name).join('、') })}
          </div>

          {server.running ? (
            <>
              <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
                {server.pairingCode ? `${t('settings.sync.lan_pairing_code', { code: server.pairingCode })}` : ''}
                {displayAddresses.length > 0
                  ? `${server.pairingCode ? ' · ' : ''}${t('settings.sync.lan_addresses', { addresses: displayAddresses.join('、') })}`
                  : ''}
              </div>
              <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('settings.sync.lan_firewall_hint')}</div>
            </>
          ) : desktop.available ? (
            <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('settings.sync.lan_starting')}</div>
          ) : (
            <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('settings.sync.lan_server_unavailable')}</div>
          )}
          {server.error ? (
            <div className="notice">
              <AlertTriangle size={14} aria-hidden />
              <span>{server.error}</span>
            </div>
          ) : null}

          {lan.peers.map((peer) => {
            const checkResult = checks[peer.deviceId];
            return (
              <div className="stack" key={peer.deviceId} style={{ gap: 2 }}>
                <div className="settingrow">
                  <span className="settingrow__label">
                    {peer.name}
                    <span className="dim" style={{ fontSize: 'var(--fs-micro)', marginLeft: 'var(--space-2)' }}>
                      {t('settings.sync.lan_peer_meta', { host: peer.host, port: peer.port })}
                    </span>
                  </span>
                  <span className="settingrow__control">
                    <Button
                      small
                      variant="text"
                      loading={checking === peer.deviceId}
                      onClick={() => void check(peer.deviceId, peer.name)}
                    >
                      {checking === peer.deviceId ? t('settings.sync.lan_checking') : t('settings.sync.lan_check')}
                    </Button>
                    <Button small variant="text" onClick={() => void appStore.removeLanPeer(peer.deviceId)}>
                      {t('settings.sync.lan_remove')}
                    </Button>
                  </span>
                </div>
                {checkResult ? (
                  <div className="dim" style={{ fontSize: 'var(--fs-micro)', color: checkResult.ok ? undefined : 'var(--ink-secondary)' }}>
                    {checkResult.text}
                  </div>
                ) : null}
              </div>
            );
          })}
        </>
      ) : null}

      {pairOpen ? (
        <Modal
          title={t('lan.pair.title')}
          onClose={() => {
            if (!busy) setPairOpen(false);
          }}
          footer={
            <>
              <Button small variant="text" disabled={busy} onClick={() => setPairOpen(false)}>
                {t('lan.pair.cancel')}
              </Button>
              <Button
                small
                variant="primary"
                loading={busy}
                disabled={!address.trim() || code.trim().length !== 6}
                onClick={() => void pair()}
              >
                {busy ? t('lan.pair.busy') : t('lan.pair.confirm')}
              </Button>
            </>
          }
        >
          <div className="stack" style={{ gap: 'var(--space-3)' }}>
            <div className="dim" style={{ fontSize: 'var(--fs-caption)' }}>{t('lan.pair.hint')}</div>
            <Field label={t('lan.pair.address')} htmlFor="lan-pair-address">
              <input
                id="lan-pair-address"
                className="input"
                value={address}
                onChange={(event) => setAddress(event.target.value)}
                placeholder="192.168.1.23:48620"
                autoComplete="off"
              />
            </Field>
            <Field label={t('lan.pair.code')} htmlFor="lan-pair-code">
              <input
                id="lan-pair-code"
                className="input"
                value={code}
                inputMode="numeric"
                maxLength={6}
                onChange={(event) => setCode(event.target.value.replace(/\D/g, '').slice(0, 6))}
                placeholder="123456"
                autoComplete="off"
              />
            </Field>
            {pairError ? (
              <div className="notice">
                <AlertTriangle size={14} aria-hidden />
                <span>{pairError}</span>
              </div>
            ) : null}
          </div>
        </Modal>
      ) : null}
    </div>
  );
}

/* ------------------------------------------------------------------ */
/* Self check                                                          */
/* ------------------------------------------------------------------ */

function SelfTestSection() {
  const t = useT();
  const selfTest = useApp((s) => s.selfTest);
  const running = useApp((s) => s.selfTesting);
  const updateReady = useApp((s) => s.updateReady);
  const updating = useApp((s) => s.updating);
  const failed = useMemo(() => (selfTest ?? []).filter((step) => !step.ok).length, [selfTest]);

  return (
    <section className="section">
      <div className="section__head">
        {t('selftest.title')} · v{APP_VERSION}
      </div>
      <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
        <div className="settingrow">
          <span className="settingrow__label">
            <Stethoscope size={16} />
            {t('selftest.desc')}
          </span>
          <span className="settingrow__control">
            {updateReady ? (
              <Button small variant="primary" loading={updating} onClick={() => void appStore.reloadLatest()}>
                <RefreshCw size={14} />
                {updating ? t('update.reloading') : t('update.reload')}
              </Button>
            ) : null}
            <Button small loading={running} onClick={() => void appStore.runSelfTest()}>
              {running ? t('selftest.running') : t('selftest.run')}
            </Button>
          </span>
        </div>

        {updateReady ? (
          <div className="notice">
            <RefreshCw size={14} aria-hidden />
            <span>{t('update.available')}</span>
          </div>
        ) : null}

        {selfTest ? (
          <div className="selftest">
            <div className="row" style={{ gap: 'var(--space-2)' }}>
              {failed === 0 ? <Check size={14} aria-hidden /> : <AlertTriangle size={14} aria-hidden />}
              <span>{failed === 0 ? t('selftest.ok') : t('selftest.failed', { count: failed })}</span>
            </div>
            {selfTest.map((step, index) => (
              <div className="selftest__row" data-ok={step.ok} key={`${step.labelKey}-${index}`}>
                <span className="selftest__dot" aria-hidden />
                <span style={{ minWidth: 0 }}>
                  <span>
                    {t(step.labelKey)} <span className="dim">{step.ms} ms</span>
                  </span>
                  {step.detail ? <span className="selftest__detail">{step.detail}</span> : null}
                </span>
              </div>
            ))}
          </div>
        ) : null}
      </div>
    </section>
  );
}



/** 普通 / 激活 对比表：差别写在眼前，比一句「去激活」有用。 */
function LicenseCompare() {
  const t = useT();
  const rows: Array<{ label: string; free: string; paid: string }> = [
    { label: t('license.row.local'), free: t('license.has'), paid: t('license.has') },
    { label: t('license.row.export'), free: t('license.has'), paid: t('license.has') },
    { label: t('license.row.sync'), free: '—', paid: t('license.has') },
    { label: t('license.row.strong'), free: '—', paid: t('license.has') },
    { label: t('license.row.look'), free: '—', paid: t('license.has') },
  ];

  return (
    <div className="panel" style={{ padding: 'var(--space-3)' }}>
      <div className="settingrow" style={{ borderBottom: '1px solid var(--border-subtle)' }}>
        <span className="muted" style={{ flex: 1 }} />
        <span className="dim" style={{ width: 64, textAlign: 'center', fontSize: 'var(--fs-micro)' }}>
          {t('license.free')}
        </span>
        <span style={{ width: 64, textAlign: 'center', fontSize: 'var(--fs-micro)', fontWeight: 600 }}>
          {t('license.paid')}
        </span>
      </div>
      {rows.map((row) => (
        <div className="settingrow" key={row.label}>
          <span className="muted" style={{ flex: 1 }}>{row.label}</span>
          <span className="dim" style={{ width: 64, textAlign: 'center' }}>{row.free}</span>
          <span style={{ width: 64, textAlign: 'center' }}>{row.paid}</span>
        </div>
      ))}
    </div>
  );
}

/**
 * 许可证：爱发电买断码，离线验签。
 *
 * 位置放在「关于」之前：它不是日常功能，但也不是危险操作。
 * 未激活只影响同步——本地待办和提醒始终可用，这样试用的人不会被卡住。
 */
function LicenseSection() {
  const t = useT();
  const license = useApp((s) => s.license);
  const trialStartedAt = useApp((s) => s.trialStartedAt);
  const now = useApp((s) => s.now);
  const status = useMemo(() => appStore.entitlementStatus, [license, trialStartedAt, now]);
  const [code, setCode] = useState('');
  /** 购买二维码弹窗：输入行里的购物车和下面那条小入口共用这一个状态。 */
  const [buyOpen, setBuyOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  /**
   * 购买二维码的显示条件。
   *
   * 核心是「未激活才有」：已激活（kind === 'licensed'）完全不渲染。试用期
   * `canSync` 与 `fullAccess` 都是 true，但用户还没买，所以单独放进来；试用
   * 结束或真实免费档则按 `canSync` / `fullAccess` 判断，和同步入口保持同一
   * 个权益结论。
   */
  const showBuyCode =
    status.kind !== 'licensed' &&
    (status.kind === 'trial' || status.canSync === false || status.fullAccess === false);

  /** 一句话状态：试用剩 N 天 / 已激活 · xxxxxxxx / 未激活。 */
  const statusText =
    status.kind === 'licensed' && license
      ? t('license.status_licensed', { id: license.info.licenseId.slice(0, 8) })
      : status.kind === 'trial'
        ? t('license.status_trial', { n: String(status.trialDaysLeft) })
        : t('license.status_free');

  async function activate(): Promise<void> {
    setBusy(true);
    setError(null);
    try {
      await appStore.activateLicense(code);
      setCode('');
      appStore.toast({ messageKey: 'license.activated' });
    } catch (caught) {
      // 只把「人话」给用户：格式不对 / 不是本软件的码 / 签名无效 / 订单号不符。
      // 未知异常归到通用错误，不把堆栈或原始异常抛到界面上。
      const errCode = (caught as { code?: string } | null)?.code;
      const known = typeof errCode === 'string' && errCode.startsWith('E_');
      setError(t(known ? `license.err.${errCode.slice(2).toLowerCase()}` : 'error.unknown'));    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="section" id="license">
      <div className="section__head">{t('license.title')}</div>
      <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
        <div className="settingrow" data-license-status={status.kind}>
          <span className="muted">{t('license.status')}</span>
          <span className="mono" data-status={status.kind}>
            {statusText}
          </span>
        </div>
        <div className="settingrow">
          <span className="muted">{t('license.sync_state')}</span>
          <span className="mono" data-status={status.canSync ? 'on' : 'off'}>
            {status.canSync && REQUIRE_LICENSE_FOR_SYNC ? t('license.sync_on') : t('license.sync_off')}
          </span>
        </div>

        {license ? (
          <>
            <div className="settingrow">
              <span className="muted">{t('license.id')}</span>
              <span className="mono">{license.info.licenseId.slice(0, 8)}…</span>
            </div>
            <div className="settingrow">
              <span className="muted">{t('license.issued')}</span>
              <span className="mono">{license.info.issuedAt.slice(0, 10)}</span>
            </div>
            <div className="settingrow">
              <span className="muted">{t('license.activated_at')}</span>
              <span className="mono">{license.activatedAt.slice(0, 16).replace('T', ' ')}</span>
            </div>
            <div className="settingrow">
              <span className="muted">{t('license.devices')}</span>
              <span className="mono">{license.info.maxDevices}</span>
            </div>
            <div>
              <Button
                small
                variant="danger"
                onClick={() => {
                  void askConfirm({
                    title: t('license.deactivate'),
                    message: t('license.deactivate_confirm'),
                    confirmLabel: t('license.deactivate'),
                    danger: true,
                  }).then((ok) => {
                    if (ok) void appStore.deactivateLicense();
                  });
                }}
              >
                {t('license.deactivate')}
              </Button>
            </div>
          </>
        ) : (
          <>
            <div className="dim" style={{ fontSize: 'var(--fs-caption)' }}>
              {t('license.none')}
            </div>
            <LicenseCompare />
            {status.kind === 'free' ? (
              /**
               * 试用结束不是「软件坏了」：把停用了什么、还能用什么、怎么恢复、
               * 数据有没有丢，四件事一次说清，用户才不会被吓到。
               */
              <div className="stack" data-license-free="true" style={{ gap: 'var(--space-2)', fontSize: 'var(--fs-caption)' }}>
                <div className="notice notice--locked">
                  <Lock size={14} aria-hidden />
                  <span className="notice__body">
                    <span className="notice__title">{t('license.free_disabled')}</span>
                  </span>
                </div>
                <span>{t('license.free_available')}</span>
                <span>{t('license.free_restore')}</span>
                <span className="dim">{t('license.free_data_safe')}</span>
              </div>
            ) : null}
            <div className="dim" style={{ fontSize: 'var(--fs-caption)' }}>
              {status.kind === 'trial'
                ? t('license.trial_left', { n: String(status.trialDaysLeft) })
                : t('license.trial_over')}
            </div>
            {/**
             * 激活码这一行：输入框、激活、购物车必须是一条线。
             *
             * 三者共用 `--control-height`（按钮不再用 `btn--small`），间距
             * `--space-2` = 8px；购物车是正方形，只在未激活时出现。
             * 结构上输入框的父节点就是这一行，二维码入口紧跟在它后面。
             */}
            <label className="field__label" htmlFor="license-code">
              {t('license.code')}
            </label>
            <div className="license-code">
              <input
                id="license-code"
                className="input"
                value={code}
                placeholder={t('license.code_hint')}
                autoComplete="off"
                spellCheck={false}
                onChange={(event) => setCode(event.target.value)}
              />
              <Button
                variant="primary"
                loading={busy}
                disabled={!code.trim()}
                onClick={() => void activate()}
              >
                {t('license.activate')}
              </Button>
            </div>
            {/* 还没有激活码的人就在这一步停留：入口是一条小链接，点开才看大图。 */}
            {showBuyCode ? <BuyLicenseCode open={buyOpen} onOpenChange={setBuyOpen} /> : null}
            {/**
             * 订单号后 6 位是可选的：发码时没带 order_tail 的码不看这一栏，
             * 带了就必须对上。默认收起，免得每人都以为要填。
             */}
            {error ? (
              <div className="notice notice--error">
                <AlertTriangle size={14} aria-hidden />
                <span>{error}</span>
              </div>
            ) : null}
            <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
              {t('license.hint')}
            </div>
          </>
        )}
      </div>
    </section>
  );
}

/**
 * 购买激活码的入口：一条很窄的「小二维码 + 扫码购买激活码」。
 *
 * 以前这块是输入框下方的一张 180px 大图，未激活的人每次进设置都会看到它，
 * 既占地方又把「填码」这件事挤到下面。现在它只是一条线索：点一下（或者点
 * 右边那颗购物车）才在弹窗里看大图、用手机扫。图片由
 * `public/images/buy-license.jpg` 提供，打包时整份 `public/` 会复制进
 * `resources/app`，所以路径就是站点根下的 `/images/buy-license.jpg`。
 *
 * 打开/关闭的状态由 `LicenseSection` 持有：购物车在输入行里，入口在行下面，
 * 两个按钮点开的是同一个弹窗。
 */
function BuyLicenseCode({
  open,
  onOpenChange,
}: {
  open: boolean;
  onOpenChange: (next: boolean) => void;
}) {
  const t = useT();

  return (
    <div className="license-buy" data-license-buy="true">
      <button type="button" className="linkbtn license-buy__entry" onClick={() => onOpenChange(true)}>
        {t('license.buy_scan')}
      </button>
      {open ? (
        <Modal title={t('license.buy_title')} onClose={() => onOpenChange(false)}>
          <img className="license-buy__zoom" src="/images/buy-license.jpg" alt={t('license.buy_alt')} />
          <div className="license-buy__hint">{t('license.buy_scan')}</div>
        </Modal>
      ) : null}
    </div>
  );
}

/* ------------------------------------------------------------------ */
/* Vault                                                               */
/* ------------------------------------------------------------------ */

/**
 * The sync key: the one key every device shares.
 *
 * The phone asks for it by name ("同步密钥" — the passphrase or the twelve
 * words), and the desktop had no place to answer that. This section is the
 * desktop's answer: it says whether there is a key at all, and it can join the
 * one that already lives on the drive — which is what "the phone made the key,
 * now let the computer in" needs.
 */
/**
 * 同步密钥弹窗：12 个单词，一行可复制、也能全选。
 *
 * 手机端要填的就是这一串字。只画成 12 个格子的话，用户得在手机上一个个词抄，
 * 错一个整串就作废——所以这里给出一整行，按钮能复制，点进文本框也能全选。
 */
function SyncKeyModal({
  words,
  onClose,
  title,
  warningKey = 'vault.regen_warning',
}: {
  words: string[];
  onClose: () => void;
  title?: string;
  /** 警告文案跟着场景走：新建和「重新生成」说的不是同一件事。 */
  warningKey?: string;
}) {
  const t = useT();
  const [copied, setCopied] = useState(false);
  const text = words.join(' ');

  async function copy(): Promise<void> {
    let ok = false;
    try {
      await navigator.clipboard.writeText(text);
      ok = true;
    } catch {
      /* 复制被拦下也没关系：下面的文本框可以自己全选复制 */
    }
    setCopied(true);
    if (!ok) return;
    // 复制成功就自己收起来：密钥已经进了剪贴板，留在屏幕上只会多一个要关的弹窗。
    window.setTimeout(() => onClose(), 1200);
  }

  return (
    <Modal
      title={title ?? t('settings.view_recovery')}
      onClose={onClose}
      footer={
        <>
          <Button onClick={() => void copy()}>
            <Copy size={14} />
            {copied ? t('common.copied') : t('common.copy')}
          </Button>
          <Button variant="primary" onClick={onClose}>
            {t('common.done')}
          </Button>
        </>
      }
    >
      <p>{t('vault.regen_use')}</p>
      {/* 词本身不摊在屏幕上：屏幕上能看见，旁边的摄像头就能看见。要用的地方
          都是粘贴，所以给一个复制按钮就够了。 */}
      <div
        className="mono"
        style={{
          fontSize: 18,
          letterSpacing: '0.35em',
          padding: 'var(--space-3) var(--space-4)',
          border: '1px solid var(--border-default)',
          borderRadius: 'var(--radius-control)',
          background: 'var(--bg-base)',
          userSelect: 'none',
        }}
        aria-label={t('vault.regen_hidden')}
      >
        ••••••••••••••••••••••••
      </div>
      <div className="dim" style={{ fontSize: 'var(--fs-micro)', marginTop: 6 }}>
        {t('vault.regen_hidden')}
      </div>
      <div className="notice" style={{ marginTop: 'var(--space-4)' }}>
        <AlertTriangle size={14} aria-hidden />
        <span>{t(warningKey)}</span>
      </div>
    </Modal>
  );
}

function VaultSection() {
  const t = useT();
  const hasVault = useApp((s) => s.hasVault);
  const locked = useApp((s) => s.locked);
  const webdav = useApp((s) => s.webdav);
  const [open, setOpen] = useState(false);
  const [credential, setCredential] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState(false);
  /** 刚重新生成过：下面显示一句「已生成」，不用弹窗。 */
  const [regenerated, setRegenerated] = useState(false);
  const [keyWords, setKeyWords] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);

  // 打开设置就把上次生成的那串词读出来：这一栏一直显示，随时能复制。
  useEffect(() => {
    let alive = true;
    void appStore.syncKeyWords().then((value) => {
      if (alive) setKeyWords(value);
    });
    return () => {
      alive = false;
    };
  }, []);

  async function copyKey(): Promise<void> {
    if (!keyWords) return;
    try {
      await navigator.clipboard.writeText(keyWords);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1600);
      appStore.toast({ messageKey: 'common.copied' });
    } catch {
      /* 复制被拦下就安静失败：用户可以重新生成一次 */
    }
  }

  const state = !hasVault ? t('vault.state.none') : locked ? t('vault.state.locked') : t('vault.state.unlocked');


  async function regen(): Promise<void> {
    setBusy(true);
    setError(null);
    setDone(false);
    // 生成期间先把这一栏收起来：等新的出来再显示，用户一眼就知道换过了。
    setKeyWords(null);
    try {
      const next = await appStore.regenerateRecoveryCode();
      // 不弹窗：这一栏本身就把新密钥显示成星号，用户要的只有「复制」。
      setKeyWords(next.join(' '));
      setRegenerated(true);
      window.setTimeout(() => setRegenerated(false), 4000);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : t('error.unknown'));
      setKeyWords(await appStore.syncKeyWords());
    } finally {
      setBusy(false);
    }
  }

  async function join(): Promise<void> {
    setBusy(true);
    setError(null);
    setDone(false);
    try {
      if (!webdav) throw new Error(t('vault.join.needs_dav'));
      const vault = await fetchRemoteVault(webdav);
      if (!vault) throw new Error(t('vault.join.nothing'));
      // 电脑端只认手机上的 12 个词：填别的（主口令、旧恢复码）一律拒绝。
      const words = normalizeRecovery(credential);
      if (!isRecoveryWellFormed(words)) throw new Error(t('vault.words_only'));
      await appStore.unlockWithRecoveryWords(vault, words);
      setDone(true);
      setCredential('');
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : t('error.unknown'));
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="section">
      <div className="section__head">{t('vault.title')}</div>
      <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
        <div className="settingrow">
          <span className="settingrow__label" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 2 }}>
            <span>{t('vault.state')}</span>
            <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('vault.state_hint')}</span>
          </span>
          <span className="settingrow__control">
            <span className="mono">{state}</span>
          </span>
        </div>

        <div className="row" style={{ gap: 'var(--space-2)', flexWrap: 'wrap' }}>
          <Button small onClick={() => setOpen((value) => !value)}>
            <Key size={14} />
            {t('vault.join')}
          </Button>
          {/* 恢复码只在创建时显示过一次，之后取不回来。手机端填的那串打不开这台
              电脑的 vault 时，唯一的出路是重新生成一份，再把新词填过去。 */}
          <Button
            small
            onClick={() => void regen()}
            disabled={busy || !hasVault || locked}
          >
            <Key size={14} />
            {t('vault.regen')}
          </Button>
        </div>

        {/* 当前这把同步密钥：一直在这儿，星号隐藏，右边一个复制。
            生成的过程中整行收起来，生成完再出现——用户就知道确实换了新的。 */}
        <div className="settingrow">
          <span
            className="settingrow__label"
            style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 2 }}
          >
            <span>{t('vault.current')}</span>
            <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
              {t('vault.current_hint')}
            </span>
          </span>
          <span
            className="settingrow__control"
            style={{ gap: 'var(--space-2)', display: 'flex', alignItems: 'center' }}
          >
            {busy ? (
              <span className="dim" style={{ fontSize: 'var(--fs-caption)' }}>
                {t('common.loading')}
              </span>
            ) : (
              <>
                <span className="mono" style={{ letterSpacing: '0.25em' }} aria-label={t('vault.regen_hidden')}>
                  {keyWords ? '••••••••••••' : t('vault.current_none')}
                </span>
                <Button small onClick={() => void copyKey()} disabled={!keyWords}>
                  <Copy size={14} />
                  {copied ? t('common.copied') : t('common.copy')}
                </Button>
              </>
            )}
          </span>
        </div>
        {regenerated ? (
          <div
            className="row"
            style={{ gap: 'var(--space-2)', fontSize: 'var(--fs-caption)' }}
          >
            <Check size={14} aria-hidden />
            <span>{t('vault.regen_done')}</span>
          </div>
        ) : null}
        <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('vault.regen_hint')}</div>

        {open ? (
          <div className="stack" style={{ gap: 'var(--space-2)' }}>
            <Field label={t('vault.credential')} htmlFor="vault-credential">
              <input
                id="vault-credential"
                className="input"
                type="password"
                value={credential}
                placeholder={t('vault.credential_hint')}
                onChange={(event) => setCredential(event.target.value)}
              />
            </Field>
            <div className="row" style={{ gap: 'var(--space-2)' }}>
              <Button small onClick={() => void join()} disabled={busy}>
                {busy ? t('common.loading') : t('vault.join_confirm')}
              </Button>
            </div>
            <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('vault.join_hint')}</div>
            {error ? (
              <div className="notice">
                <AlertTriangle size={14} aria-hidden />
                <span>{error}</span>
              </div>
            ) : null}
            {done ? (
              <div className="notice">
                <Check size={14} aria-hidden />
                <span>{t('vault.join_done')}</span>
              </div>
            ) : null}
          </div>
        ) : null}
      </div>


    </section>
  );
}

/* ------------------------------------------------------------------ */
/* Devices                                                             */
/* ------------------------------------------------------------------ */

/** "just now" / "5 minutes ago" / "3 days ago", from a timestamp. */
function relativeTime(at: number, locale: Locale, t: ReturnType<typeof useT>): string {
  const seconds = Math.max(0, Math.round((Date.now() - at) / 1000));
  if (seconds < 90) return t('time.just_now');
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return t('time.minutes_ago', { count: minutes });
  const hours = Math.round(minutes / 60);
  if (hours < 24) return t('time.hours_ago', { count: hours });
  const days = Math.round(hours / 24);
  if (days < 30) return t('time.days_ago', { count: days });
  return new Date(at).toLocaleDateString(locale === 'zh-Hans' ? 'zh-Hans-CN' : 'en-US');
}

/** A device counts as "active" if it synced recently. */
const DEVICE_ACTIVE_MS = 15 * 60 * 1000;

function platformIcon(platform: string | undefined): JSX.Element {
  switch (platform) {
    case 'android':
    case 'ios':
      return <Smartphone size={14} aria-hidden />;
    case 'windows':
    case 'macos':
    case 'linux':
    case 'chromeos':
      return <Monitor size={14} aria-hidden />;
    default:
      return <Globe size={14} aria-hidden />;
  }
}

function platformLabel(platform: string | undefined, t: ReturnType<typeof useT>): string {
  const known = ['windows', 'macos', 'linux', 'chromeos', 'android', 'ios'];
  if (platform && known.includes(platform)) return t(`platform.${platform}`);
  return t('platform.web');
}

/**
 * Which devices are syncing.
 *
 * Every device writes a small encrypted presence record (name, platform, last
 * seen) next to the sync data; this list is built from those records, so it needs
 * no server of its own. Only the account's own key can read them.
 */
function DeviceList() {
  const t = useT();
  const devices = useApp((s) => s.devices);
  const locale = useApp((s) => s.locale);
  const syncing = useApp((s) => s.sync.status === 'syncing');
  const webdav = useApp((s) => s.webdav);

  if (!webdav) {
    return <div className="dim" style={{ fontSize: 'var(--fs-caption)' }}>{t('sync.devices_needs_config')}</div>;
  }

  return (
    <div className="devices">
      <div className="devices__head">
        <span>{t('sync.devices_title')}</span>
        {syncing ? (
          <span className="devices__syncing">
            <span className="pulse-dot" aria-hidden />
            {t('sync.syncing_now')}
          </span>
        ) : null}
      </div>

      {devices.length === 0 ? (
        <div className="dim" style={{ fontSize: 'var(--fs-caption)' }}>{t('sync.devices_empty')}</div>
      ) : (
        <ul className="devices__list">
          {devices.map((device) => {
            const active = Date.now() - device.lastSeenAt < DEVICE_ACTIVE_MS;
            return (
              <li className="devices__item" key={device.deviceId}>
                <span className={active || syncing ? 'devices__dot devices__dot--on' : 'devices__dot'} aria-hidden />
                <span className="devices__icon">{platformIcon(device.platform)}</span>
                <span className="devices__name">
                  {device.name}
                  {device.thisDevice ? <span className="devices__badge">{t('sync.device_this')}</span> : null}
                </span>
                <span className="devices__meta">
                  <span className="dim">{platformLabel(device.platform, t)}</span>
                  <span className="dim">·</span>
                  <span className="dim">{relativeTime(device.lastSeenAt, locale, t)}</span>
                </span>
              </li>
            );
          })}
        </ul>
      )}

      <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('sync.devices_hint')}</div>
    </div>
  );
}

/* ------------------------------------------------------------------ */
/* Desktop shell                                                       */
/* ------------------------------------------------------------------ */

/** Only rendered inside the desktop app; a browser has none of these abilities. */
function DesktopSection() {
  const t = useT();
  const desktop = useApp((s) => s.desktop);
  if (!desktop.available) return null;

  return (
    <section className="section">
      <div className="section__head">
        {t('desktop.title')} · {desktop.version ? `v${desktop.version}` : ''}
      </div>
      <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
        <div className="settingrow">
          <span className="settingrow__label" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 2 }}>
            <span>{t('desktop.open_at_login')}</span>
            <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
              {t('desktop.open_at_login_hint')}
            </span>
          </span>
          <span className="settingrow__control">
            <Switch checked={desktop.openAtLogin} label={t('desktop.open_at_login')} onChange={(next) => void appStore.setOpenAtLogin(next)} />
          </span>
        </div>

        <div className="settingrow">
          <span className="settingrow__label" style={{ flexDirection: 'column', alignItems: 'flex-start', gap: 2 }}>
            <span>{t('desktop.close_to_tray')}</span>
            <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('desktop.close_to_tray_hint')}</span>
          </span>
          <span className="settingrow__control">
            <Switch checked={desktop.closeToTray} label={t('desktop.close_to_tray')} onChange={(next) => void appStore.setCloseToTray(next)} />
          </span>
        </div>

        {/**
         * 提醒声音不在这里：它已经并入上面「通知」卡片的顶部一行。
         * 以前这块和通知卡片里各有一份，同一个设置出现两遍、选项还不一样。
         */}

        {/* 这一段原来有：发送测试通知 / 立即同步 / 退出应用、快捷键提示、
            自启程序路径、外壳版本。都是排查用的信息，日常设置里纯属噪音。 */}
      </div>
    </section>
  );
}

/* ------------------------------------------------------------------ */
/* AI assistant                                                        */
/* ------------------------------------------------------------------ */

function AiSection() {
  const t = useT();
  const ai = useApp((s) => s.ai);
  const [draft, setDraft] = useState<AiConfig>(ai);
  const [testing, setTesting] = useState(false);
  const [result, setResult] = useState<{ ok: boolean; detail: string } | null>(null);

  useEffect(() => setDraft(ai), [ai]);

  return (
    <section className="section">
      <div className="section__head">{t('ai.assistant')}</div>
      <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
        <div className="settingrow">
          <span className="settingrow__label">
            <Bot size={16} />
            {t('ai.enable')}
          </span>
          <span className="settingrow__control">
            <Switch
              checked={draft.enabled}
              label={t('ai.enable')}
              onChange={(next) => {
                setDraft({ ...draft, enabled: next });
                void appStore.setAiConfig({ enabled: next });
              }}
            />
          </span>
        </div>
        <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{t('ai.enable_desc')}</div>

        <div className="fieldrow">
          <Field label={t('ai.base_url')} htmlFor="ai-base">
            <input
              id="ai-base"
              className="input"
              value={draft.baseUrl}
              placeholder="https://api.openai.com/v1"
              onChange={(event) => setDraft({ ...draft, baseUrl: event.target.value })}
            />
          </Field>
          <Field label={t('ai.model')} htmlFor="ai-model">
            <input id="ai-model" className="input" value={draft.model} placeholder="gpt-4o-mini" onChange={(event) => setDraft({ ...draft, model: event.target.value })} />
          </Field>
        </div>
        <div className="fieldrow">
          <Field label={t('ai.api_key')} htmlFor="ai-key">
            <input
              id="ai-key"
              className="input"
              type="password"
              value={draft.apiKey}
              onChange={(event) => setDraft({ ...draft, apiKey: event.target.value })}
              autoComplete="off"
            />
          </Field>
          <Field label={t('ai.asr_model')} htmlFor="ai-asr" hint={t('ai.asr_model_hint')}>
            <input
              id="ai-asr"
              className="input"
              value={draft.asrModel}
              placeholder="whisper-1"
              onChange={(event) => setDraft({ ...draft, asrModel: event.target.value })}
            />
          </Field>
        </div>

        <div className="row" style={{ gap: 'var(--space-2)', flexWrap: 'wrap' }}>
          <Button small variant="primary" onClick={() => void appStore.setAiConfig(draft).then(() => appStore.toast({ messageKey: 'common.save' }))}>
            {t('common.save')}
          </Button>
          <Button
            small
            loading={testing}
            onClick={() => {
              setTesting(true);
              void appStore
                .setAiConfig(draft)
                .then(() => appStore.testAiConnection())
                .then(setResult)
                .finally(() => setTesting(false));
            }}
          >
            {testing ? t('ai.testing') : t('ai.test')}
          </Button>
        </div>

        {result ? (
          <div className="notice">
            {result.ok ? <Check size={14} aria-hidden /> : <AlertTriangle size={14} aria-hidden />}
            <span>{result.ok ? t('ai.test_ok') : t('ai.test_failed', { reason: result.detail.slice(0, 200) })}</span>
          </div>
        ) : null}

        <div className="notice">
          <Shield size={14} aria-hidden />
          <span>{t('ai.privacy_desc')}</span>
        </div>
      </div>
    </section>
  );
}

/* ------------------------------------------------------------------ */
/* Backup                                                             */
/* ------------------------------------------------------------------ */

function BackupSection() {
  const t = useT();
  const tasks = useApp((s) => s.tasks);
  const [passphrase, setPassphrase] = useState('');
  const [busy, setBusy] = useState(false);
  const fileRef = useRef<HTMLInputElement>(null);

  const taskCount = useMemo(() => tasks.filter((task) => !task.deleted).length, [tasks]);

  return (
    <section className="section">
      <div className="section__head">{t('backup.title')}</div>
      <div className="panel stack" style={{ gap: 'var(--space-3)' }}>
        <Field label={t('backup.pass')} hint={t('backup.export_desc')} htmlFor="backup-pass">
          <input
            id="backup-pass"
            className="input"
            type="password"
            value={passphrase}
            onChange={(event) => setPassphrase(event.target.value)}
            placeholder={t('backup.pass')}
          />
        </Field>
        <div className="row" style={{ gap: 'var(--space-2)', flexWrap: 'wrap' }}>
          <Button
            small
            loading={busy}
            onClick={() => {
              if (passphrase.length < 6) return;
              setBusy(true);
              void appStore
                .exportBackup(passphrase)
                .then((result) => appStore.toast({ messageKey: 'backup.export_done', args: { count: result.tasks } }))
                .catch(() => appStore.toast({ messageKey: 'backup.import_failed', args: { reason: t('error.unknown') } }))
                .finally(() => setBusy(false));
            }}
          >
            <HardDriveDownload size={14} />
            {t('backup.export')}
          </Button>
          <Button small onClick={() => fileRef.current?.click()}>
            <Upload size={14} />
            {t('backup.import')}
          </Button>
          <Button
            small
            onClick={() => {
              const { events } = appStore.exportIcs();
              appStore.toast({ messageKey: 'settings.export_ics', args: { count: events } });
            }}
          >
            <Download size={14} />
            {t('settings.export_ics')}
          </Button>
          <input
            ref={fileRef}
            type="file"
            accept=".rsbackup,application/json"
            className="sr-only"
            onChange={(event) => {
              const file = event.target.files?.[0];
              if (!file || passphrase.length < 6) return;
              void file.text().then(async (text) => {
                const ok = await askConfirm({
                  title: t('backup.import'),
                  message: t('backup.import_confirm'),
                  confirmLabel: t('common.continue'),
                });
                if (!ok) return;
                setBusy(true);
                void appStore
                  .importBackup(text, passphrase)
                  .then((result) => appStore.toast({ messageKey: 'backup.import_done', args: { count: result.tasks } }))
                  .catch((error: unknown) =>
                    appStore.toast({
                      messageKey: 'backup.import_failed',
                      args: { reason: error instanceof Error ? error.message.slice(0, 80) : t('error.unknown') },
                    }),
                  )
                  .finally(() => setBusy(false));
              });
              event.target.value = '';
            }}
          />
        </div>
        <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
          {t('backup.import_desc')} · {taskCount}
        </div>
      </div>
    </section>
  );
}

/** Read an image file, shrink it to a reasonable background size, and return a data URL. */
function shrinkImage(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const image = new Image();
    const url = URL.createObjectURL(file);
    image.onload = () => {
      URL.revokeObjectURL(url);
      const max = 1920;
      const scale = Math.min(1, max / Math.max(image.naturalWidth, image.naturalHeight));
      const width = Math.max(1, Math.round(image.naturalWidth * scale));
      const height = Math.max(1, Math.round(image.naturalHeight * scale));
      const canvas = document.createElement('canvas');
      canvas.width = width;
      canvas.height = height;
      const context = canvas.getContext('2d');
      if (!context) {
        reject(new Error('canvas unavailable'));
        return;
      }
      context.drawImage(image, 0, 0, width, height);
      resolve(canvas.toDataURL('image/jpeg', 0.84));
    };
    image.onerror = () => {
      URL.revokeObjectURL(url);
      reject(new Error('image decode failed'));
    };
    image.src = url;
  });
}

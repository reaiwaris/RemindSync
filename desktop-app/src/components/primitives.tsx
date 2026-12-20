/**
 * UI primitives. Monochrome, token-driven, and animated only on transform /
 * opacity / colour so nothing here can trigger a layout recalculation mid-frame.
 */

import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Check, ChevronDown, Loader2, MoreHorizontal, X } from 'lucide-react';
import type { SyncState } from '../core/types';
import { useApp, appStore } from '../state/store';
import { useT } from '../i18n/useT';

export function Button({
  children,
  variant = 'secondary',
  small,
  block,
  loading,
  ...rest
}: {
  children: ReactNode;
  variant?: 'primary' | 'secondary' | 'text' | 'danger';
  small?: boolean;
  block?: boolean;
  loading?: boolean;
} & React.ButtonHTMLAttributes<HTMLButtonElement>) {
  const className = [
    'btn',
    variant === 'primary' ? 'btn--primary' : variant === 'danger' ? 'btn--danger' : variant === 'text' ? '' : 'btn--secondary',
    small ? 'btn--small' : '',
    block ? 'btn--block' : '',
  ]
    .filter(Boolean)
    .join(' ');
  return (
    <button type="button" className={className} disabled={rest.disabled ?? loading} {...rest}>
      {loading ? <span className="spinner" aria-hidden /> : null}
      {children}
    </button>
  );
}

export function IconButton({
  label,
  children,
  ...rest
}: { label: string; children: ReactNode } & React.ButtonHTMLAttributes<HTMLButtonElement>) {
  return (
    <button type="button" className="iconbtn" aria-label={label} title={label} {...rest}>
      {children}
    </button>
  );
}

export function Field({
  label,
  hint,
  children,
  htmlFor,
}: {
  label?: string;
  hint?: ReactNode;
  children: ReactNode;
  htmlFor?: string;
}) {
  return (
    <div className="field">
      {label ? (
        <label className="field__label" htmlFor={htmlFor}>
          {label}
        </label>
      ) : null}
      {children}
      {hint ? <div className="dim" style={{ fontSize: 'var(--fs-micro)' }}>{hint}</div> : null}
    </div>
  );
}

/**
 * A picker that looks like the rest of the app.
 *
 * The native `<select>` was the one place the design broke: Android and Windows
 * both draw the option list themselves, so it arrives as a grey system dialog in
 * the middle of a themed screen. This opens the app's own sheet instead, which
 * also gets the sheet animation and a proper 48px row per option.
 */
export function Picker<T extends string>({
  value,
  options,
  onChange,
  label,
  ariaLabel,
}: {
  value: T;
  options: Array<{ value: T; label: string }>;
  onChange: (next: T) => void;
  /** Used for the accessible name; also the placeholder when nothing is chosen. */
  label: string;
  ariaLabel?: string;
}) {
  const [open, setOpen] = useState(false);
  const wrap = useRef<HTMLDivElement>(null);
  const current = options.find((option) => option.value === value);

  // 点外面或按 Esc 关掉——它是下拉，不是弹窗：没有遮罩、不抢焦点。
  useEffect(() => {
    if (!open) return;
    const onPointer = (event: PointerEvent) => {
      if (!wrap.current?.contains(event.target as Node)) setOpen(false);
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
    };
    document.addEventListener('pointerdown', onPointer);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('pointerdown', onPointer);
      document.removeEventListener('keydown', onKey);
    };
  }, [open]);

  return (
    <div className="pickerwrap" ref={wrap}>
      <button
        type="button"
        className="picker"
        aria-label={ariaLabel ?? label}
        aria-haspopup="listbox"
        aria-expanded={open}
        onClick={() => setOpen(!open)}
      >
        <span className="picker__value">{current?.label ?? ''}</span>
        <ChevronDown size={14} aria-hidden data-open={open} />
      </button>
      {open ? (
        <div className="pickermenu" role="listbox">
          {options.map((option) => (
            <button
              key={option.value}
              type="button"
              role="option"
              aria-selected={option.value === value}
              className="pickermenu__item"
              data-current={option.value === value}
              onClick={() => {
                onChange(option.value);
                setOpen(false);
              }}
            >
              <span>{option.label}</span>
              {option.value === value ? <Check size={16} aria-hidden /> : null}
            </button>
          ))}
        </div>
      ) : null}
    </div>
  );
}

export function Switch({
  checked,
  onChange,
  label,
  disabled = false,
}: {
  checked: boolean;
  onChange: (next: boolean) => void;
  label: string;
  /** Rendered greyed out and non-interactive, e.g. when the OS has no keyring. */
  disabled?: boolean;
}) {
  return (
    <button
      type="button"
      className="switch"
      data-on={checked}
      data-disabled={disabled}
      role="switch"
      aria-checked={checked}
      aria-label={label}
      aria-disabled={disabled}
      disabled={disabled}
      onClick={() => {
        if (disabled) return;
        onChange(!checked);
      }}
    >
      <span className="switch__track">
        <span className="switch__thumb" />
      </span>
    </button>
  );
}

export function Segmented<T extends string>({
  value,
  options,
  onChange,
  label,
  disabled = false,
}: {
  value: T;
  options: Array<{ value: T; label: string }>;
  onChange: (next: T) => void;
  label: string;
  /** Rendered greyed out and non-interactive — e.g. appearance on a free licence. */
  disabled?: boolean;
}) {
  return (
    <div className="segmented" role="group" aria-label={label} data-disabled={disabled}>
      {options.map((option) => (
        <button
          key={option.value}
          type="button"
          disabled={disabled}
          aria-pressed={value === option.value}
          onClick={() => onChange(option.value)}
        >
          {option.label}
        </button>
      ))}
    </div>
  );
}

export function EmptyState({
  icon,
  title,
  subtitle,
  action,
}: {
  icon: ReactNode;
  title: string;
  subtitle?: string;
  action?: ReactNode;
}) {
  return (
    <div className="empty">
      <div className="empty__icon">{icon}</div>
      <div className="empty__title">{title}</div>
      {subtitle ? <div>{subtitle}</div> : null}
      {action ? <div style={{ marginTop: 'var(--space-3)' }}>{action}</div> : null}
    </div>
  );
}

export function Skeleton({ width = '100%', height = 16 }: { width?: string | number; height?: number }) {
  return <div className="skeleton" style={{ width, height }} />;
}

/* ------------------------------------------------------------------ */
/* Modal                                                               */
/* ------------------------------------------------------------------ */

/**
 * 和 Modal 同一套排版，但不带遮罩、不悬浮：直接长在页面里的一块面板。
 *
 * 日历页用它把编辑表单放进右侧那一栏——同一份表单，两种容器，避免为了「不要
 * 弹窗」再抄一遍表单。
 */
export function Panel({
  title,
  children,
  footer,
  onClose,
  className,
}: {
  title: string;
  children: ReactNode;
  footer?: ReactNode;
  onClose: () => void;
  className?: string;
}) {
  const t = useT();
  return (
    <div className={`sheet sheet--inline${className ? ` ${className}` : ''}`} role="region" aria-label={title}>
      <div className="sheet__head">
        <h2 className="sheet__title">{title}</h2>
        <div className="topbar__spacer" />
        <IconButton label={t('a11y.close_dialog')} onClick={onClose}>
          <X size={20} />
        </IconButton>
      </div>
      <div className="sheet__body">{children}</div>
      {footer ? <div className="sheet__foot">{footer}</div> : null}
    </div>
  );
}

export function Modal({
  title,
  children,
  footer,
  onClose,
  labelledBy,
  className,
}: {
  title: string;
  children: ReactNode;
  footer?: ReactNode;
  onClose: () => void;
  labelledBy?: string;
  className?: string;
}) {
  const t = useT();
  const ref = useRef<HTMLDivElement>(null);

  // 关闭回调放在 ref 里，effect 只在挂载时跑一次。
  //
  // 以前依赖数组是 [onClose]，而调用方几乎总是传一个内联箭头函数——每次重渲染
  // 都是新的函数身份，effect 就跟着重跑，`ref.current?.focus()` 于是在**每敲
  // 一个字之后**把焦点从输入框抢走：表现就是「弹窗里的输入框打不进字、卡住」。
  const closeRef = useRef(onClose);
  closeRef.current = onClose;

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') closeRef.current();
    };
    document.addEventListener('keydown', onKey);
    // 只在打开时把焦点交给对话框一次，之后不再干预。
    ref.current?.focus();
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.removeEventListener('keydown', onKey);
      document.body.style.overflow = previous;
    };
  }, []);

  return (
    <div className="overlay" onMouseDown={(event) => event.target === event.currentTarget && onClose()}>
      <div className={`sheet${className ? ` ${className}` : ''}`} role="dialog" aria-modal="true" aria-label={title} aria-labelledby={labelledBy} tabIndex={-1} ref={ref}>
        <div className="sheet__head">
          <h2 className="sheet__title" id={labelledBy}>
            {title}
          </h2>
          <div className="topbar__spacer" />
          <IconButton label={t('a11y.close_dialog')} onClick={onClose}>
            <X size={20} />
          </IconButton>
        </div>
        <div className="sheet__body">{children}</div>
        {footer ? <div className="sheet__foot">{footer}</div> : null}
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ */
/* Sync indicator (F-08: five states)                                  */
/* ------------------------------------------------------------------ */

export function SyncIndicator({ compact }: { compact?: boolean }) {
  const t = useT();
  const status = useApp((s) => s.sync.status);
  const pending = useApp((s) => s.sync.pendingCount);
  const lastSyncedAt = useApp((s) => s.sync.lastSyncedAt);
  const license = useApp((s) => s.license);
  const trialStartedAt = useApp((s) => s.trialStartedAt);
  const now = useApp((s) => s.now);
  const [flash, setFlash] = useState(false);

  /**
   * 未授权时整个同步入口不渲染（不是灰掉）：侧栏/顶栏本来就不该出现一个
   * 点不动的状态点。后台引擎由 store 负责停掉。
   */
  const canSync = useMemo(
    () => appStore.entitlementStatus.canSync,
    [license, trialStartedAt, now],
  );

  useEffect(() => {
    if (status !== 'synced') return undefined;
    setFlash(true);
    const timer = setTimeout(() => setFlash(false), 450);
    return () => clearTimeout(timer);
  }, [status]);

  if (!canSync) return null;

  const label =
    status === 'pending'
      ? t('sync.status.pending', { count: pending })
      : status === 'syncing'
        ? t('sync.status.syncing')
        : status === 'offline'
          ? t('sync.status.offline')
          : status === 'error'
            ? t('sync.status.error')
            : t('sync.status.synced');

  return (
    <span
      className="sync"
      data-status={status}
      data-flash={flash ? 'true' : 'false'}
      role="status"
      aria-label={t('a11y.sync_state', { state: label })}
      title={lastSyncedAt ? t('sync.last_synced', { time: relative(t, lastSyncedAt) }) : t('sync.never')}
    >
      <span className="sync__dot" aria-hidden />
      {compact ? null : <span>{label}</span>}
    </span>
  );
}

function relative(t: ReturnType<typeof useT>, at: number): string {
  const seconds = Math.max(0, Math.round((Date.now() - at) / 1000));
  if (seconds < 60) return t('sync.now');
  if (seconds < 3600) return `${Math.round(seconds / 60)}${t('unit.minutes_short')}`;
  if (seconds < 86400) return `${Math.round(seconds / 3600)}${t('unit.hours_short')}`;
  return `${Math.round(seconds / 86400)}${t('unit.days_short')}`;
}

/* ------------------------------------------------------------------ */
/* Toasts with undo                                                    */
/* ------------------------------------------------------------------ */

export function Toasts() {
  const t = useT();
  const toasts = useApp((s) => s.toasts);
  return (
    <div className="toasts" role="region" aria-live="polite">
      {toasts.map((toast) => (
        <div className="toast" key={toast.id}>
          <span>{t(toast.messageKey, toast.args)}</span>
          {toast.actionKey ? (
            <button type="button" className="toast__action" onClick={() => void appStore.runToastAction(toast)}>
              {t(toast.actionKey)}
            </button>
          ) : null}
        </div>
      ))}
    </div>
  );
}

/* ------------------------------------------------------------------ */
/* Dropdown menu                                                       */
/* ------------------------------------------------------------------ */

/** Small popover menu: closes on outside click, Escape, or after choosing. */
export function Menu({
  label,
  children,
  trigger,
}: {
  label: string;
  children: ReactNode;
  trigger?: ReactNode;
}) {
  const [open, setOpen] = useState(false);
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return undefined;
    const onPointerDown = (event: MouseEvent) => {
      if (!ref.current?.contains(event.target as Node)) setOpen(false);
    };
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
    };
    document.addEventListener('mousedown', onPointerDown);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('mousedown', onPointerDown);
      document.removeEventListener('keydown', onKey);
    };
  }, [open]);

  return (
    <div className="menu-wrap" ref={ref}>
      <IconButton label={label} aria-expanded={open} onClick={() => setOpen(!open)}>
        {trigger ?? <MoreHorizontal size={18} />}
      </IconButton>
      {open ? (
        <div className="menu" role="menu" onClick={() => setOpen(false)}>
          {children}
        </div>
      ) : null}
    </div>
  );
}

/* ------------------------------------------------------------------ */
/* Checkbox with the drawn tick                                        */
/* ------------------------------------------------------------------ */

export function CheckCircle({
  checked,
  onChange,
  label,
}: {
  checked: boolean;
  onChange: (next: boolean) => void;
  label: string;
}) {
  return (
    <button
      type="button"
      className="check"
      data-checked={checked}
      aria-pressed={checked}
      aria-label={label}
      onClick={(event) => {
        event.stopPropagation();
        onChange(!checked);
      }}
    >
      <Check size={14} strokeWidth={3} />
    </button>
  );
}

export function SyncPhasePill({ sync }: { sync: SyncState }) {
  const t = useT();
  return (
    <span className="badge">
      {sync.phase === 'checking' || sync.phase === 'downloading' || sync.phase === 'uploading' || sync.phase === 'merging' ? (
        <Loader2 size={12} className="spin" />
      ) : null}
      {t(`sync.status.${sync.status}`, { count: sync.pendingCount })}
    </span>
  );
}

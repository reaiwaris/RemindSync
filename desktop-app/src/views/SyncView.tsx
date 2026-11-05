/**
 * 「云同步」页：手机端是一个底部面板，桌面端直接长在公共区域里。
 *
 * 用的是 store 里现成的同步状态（phase / lastSyncedAt / lastError / devices），
 * 不弹独立窗口，也不跳走。
 */
import { useEffect, useMemo } from 'react';
import { Cloud, RefreshCw } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { formatDate, formatTime } from '../core/time';
import { Button } from '../components/primitives';

export function SyncView() {
  const t = useT();
  const locale = useApp((s) => s.locale);
  const sync = useApp((s) => s.sync);
  const webdav = useApp((s) => s.webdav);
  const devices = useApp((s) => s.devices);
  const deviceId = useApp((s) => s.deviceId);
  const license = useApp((s) => s.license);
  const trialStartedAt = useApp((s) => s.trialStartedAt);
  const now = useApp((s) => s.now);
  // 未授权时这一页整个不渲染，后台也不会这次进入就同步。
  const canSync = useMemo(() => appStore.entitlementStatus.canSync, [license, trialStartedAt, now]);

  useEffect(() => {
    if (!canSync) return;
    void appStore.syncNow?.().catch?.(() => undefined);
  }, [canSync]);

  if (!canSync) return null;

  const when = (at: number | null | undefined) =>
    at ? `${formatDate(at, locale, 'medium')} ${formatTime(at, locale)}` : '—';

  return (
    <div className="content__inner syncpage">
      <section className="section">
        <div className="syncpage__card">
          <div className="row" style={{ gap: 10, alignItems: 'center' }}>
            <Cloud size={20} />
            <strong style={{ fontSize: 17 }}>{t(`sync.status.${sync.status}`, { count: sync.pendingCount })}</strong>
            <div className="topbar__spacer" />
            <span className="muted" style={{ fontSize: 13 }}>
              {when(sync.lastSyncedAt)}
            </span>
          </div>
          <div className="row" style={{ gap: 10, marginTop: 12, alignItems: 'center' }}>
            <Button variant="primary" small onClick={() => void appStore.syncNow()}>
              <RefreshCw size={14} />
              {t('sync.now')}
            </Button>
            <span className="muted" style={{ fontSize: 13 }}>
              {sync.opsLastRun} ops · {(sync.bytesLastRun / 1024).toFixed(0)} KB
            </span>
          </div>
          <div className="muted" style={{ fontSize: 13, marginTop: 8 }}>
            {sync.transport === 'lan'
              ? t('sync.transport.lan', { name: sync.transportName ?? '' })
              : sync.transport === 'remote'
                ? t('sync.transport.remote')
                : t('sync.transport.none')}
          </div>
        </div>
      </section>

      <section className="section">
        <div className="section__head">
          <span>{t('sync.basic')}</span>
        </div>
        <div className="syncpage__card syncpage__kv">
          <span className="muted">{t('sync.server')}</span>
          <span>{webdav?.url || t('sync.not_configured')}</span>
          <span className="muted">{t('sync.key')}</span>
          <span>{appStore.getState().hasVault ? t('sync.key_ready') : t('sync.key_missing')}</span>
          <span className="muted">{t('sync.pending')}</span>
          <span>{sync.pendingCount}</span>
        </div>
      </section>

      {sync.lastError || (sync.problems?.length ?? 0) > 0 ? (
        <section className="section">
          <div className="section__head">
            <span>{t('sync.problems')}</span>
          </div>
          <div className="syncpage__card syncpage__list">
            {sync.lastError ? (
              <div className="syncpage__row">
                <span className="muted">{sync.lastErrorDetail || sync.lastError}</span>
              </div>
            ) : null}
            {(sync.problems ?? []).map((problem, index) => (
              <div className="syncpage__row" key={`${problem.at}-${index}`}>
                <div className="stack" style={{ gap: 2, minWidth: 0 }}>
                  <span>{t(problem.messageKey, problem.args)}</span>
                  {problem.detail ? (
                    <span className="muted" style={{ fontSize: 12 }}>
                      {problem.detail.slice(0, 300)}
                    </span>
                  ) : null}
                </div>
                <div className="topbar__spacer" />
                <span className="muted" style={{ fontSize: 12 }}>
                  {formatTime(problem.at, locale)}
                </span>
              </div>
            ))}
          </div>
        </section>
      ) : null}

      <section className="section">
        <div className="section__head">
          <span>{t('sync.devices')}</span>
        </div>
        {devices.length === 0 ? (
          <div className="syncpage__card">
            <span className="muted">{t('sync.no_devices')}</span>
          </div>
        ) : (
          <div className="syncpage__list">
            {devices.map((device) => (
              <div className="syncpage__row" key={device.deviceId}>
                <div className="stack" style={{ gap: 2, minWidth: 0 }}>
                  <span style={{ fontWeight: 600 }}>{device.name}</span>
                  <span className="muted" style={{ fontSize: 13 }}>
                    {device.platform ?? ''} · {when(device.lastSeenAt)}
                  </span>
                </div>
                <div className="topbar__spacer" />
                {device.deviceId === deviceId ? (
                  <span className="muted" style={{ fontSize: 13 }}>
                    {t('sync.this_device')}
                  </span>
                ) : null}
              </div>
            ))}
          </div>
        )}
      </section>
    </div>
  );
}

/**
 * 「云同步」页：手机端是一个底部面板，桌面端直接长在公共区域里。
 *
 * 用的是 store 里现成的同步状态（phase / lastSyncedAt / lastError / devices），
 * 不弹独立窗口，也不跳走。
 */
import { useMemo } from 'react';
import { Cloud, RefreshCw, Upload } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { formatDate, formatTime } from '../core/time';
import { Button } from '../components/primitives';

/** 「上次同步 X 分钟前」里的 X；没有计时器，这里只回答「离上次多久」。 */
function ago(t: ReturnType<typeof useT>, at: number): string {
  const seconds = Math.max(0, Math.round((Date.now() - at) / 1000));
  if (seconds < 60) return t('sync.now');
  if (seconds < 3600) return `${Math.round(seconds / 60)}${t('unit.minutes_short')}`;
  if (seconds < 86400) return `${Math.round(seconds / 3600)}${t('unit.hours_short')}`;
  return `${Math.round(seconds / 86400)}${t('unit.days_short')}`;
}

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
  // 未授权时这一页整个不渲染。
  const canSync = useMemo(() => appStore.entitlementStatus.canSync, [license, trialStartedAt, now]);

  /**
   * 打开这一页**不再**自动同步。
   *
   * 以前挂载就 `syncNow()`，于是「点进同步面板看一眼」也会在网盘上打一串
   * 请求。现在只有三种触发：本机数据改动、点「立即同步」、窗口重新获得焦点
   * 且数据旧了/有积压——都写在 `core/sync.ts` 里。
   */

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
              {sync.lastSyncedAt
                ? t('sync.last_synced', { time: ago(t, sync.lastSyncedAt) })
                : t('sync.never')}
            </span>
          </div>
          <div className="row" style={{ gap: 10, marginTop: 12, alignItems: 'center' }}>
            <Button variant="primary" small onClick={() => void appStore.syncNow()}>
              <RefreshCw size={14} />
              {t('sync.now')}
            </Button>
            {/*
              重新上传全部：把本机所有文档按「全字段 update」再发一遍。
              旧版本会把被快照覆盖的 oplog 从网盘删掉，而手机端只读 oplog，
              于是那批数据在手机那边永久缺失（详见 state/store.ts 的 reuploadAll）。
              平时用不到；只有「电脑端的东西手机上一直看不到」时才需要点一次。
            */}
            <Button
              small
              onClick={() => void appStore.reuploadAll().then(() => appStore.syncNow())}
            >
              <Upload size={14} />
              {t('sync.reupload_all')}
            </Button>
            <span className="muted" style={{ fontSize: 13 }}>
              {sync.opsLastRun} ops · {(sync.bytesLastRun / 1024).toFixed(0)} KB
            </span>
          </div>
          {/* 没有定时器了，这里明说「什么时候会联网」，免得用户以为后台在偷偷轮询。 */}
          <div className="muted" style={{ fontSize: 13, marginTop: 8 }}>
            {t('sync.on_change_hint')}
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

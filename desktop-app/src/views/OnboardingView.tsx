/**
 * First-run setup, and the "get my data back" path.
 *
 * Steps: welcome -> master passphrase -> recovery code -> WebDAV -> done.
 * The restore branch fetches the vault that already exists on the server and
 * unlocks it either with the passphrase or with the 12-word recovery code (in
 * which case a fresh passphrase is wrapped around the same master key, so the
 * ciphertext on the server never has to be re-encrypted).
 */

import { useCallback, useState } from 'react';
import { AlertTriangle, ArrowLeft, Cloud, Power } from 'lucide-react';
import { useT } from '../i18n/useT';
import { askConfirm } from '../state/confirm';
import { appStore, useApp } from '../state/store';
import { Button, Field, Segmented, Switch } from '../components/primitives';
import { isRecoveryWellFormed, normalizeRecovery } from '../core/crypto';
import { fetchRemoteVault } from '../core/sync';
import { isNativeApp } from '../native';
import { defaultDavMode, isStaticSite } from '../site';
import type { Vault, WebdavConfig } from '../core/types';

const DEFAULT_DAV: WebdavConfig = {
  // 不预填任何服务商的地址：用户从自己的网盘复制过来即可。
  url: '',
  username: '',
  password: '',
  root: 'remindsync',
  // A phone (and the public static build) talks to the drive directly; a locally
  // served browser build uses the local relay to get past CORS.
  mode: defaultDavMode(),
};

/**
 * Configuration typed here is kept in `sessionStorage`, not only in component state.
 *
 * Clicking "test connection" creates a sync engine, which touches the store; the
 * store re-emits, the three conditions in `App` (`hasVault`, `locked`, `onboarded`)
 * can briefly flip, and `OnboardingView` is unmounted and rebuilt. Component state
 * does not survive that — which is why the username and password vanished the moment
 * the user tested their credentials.
 *
 * A draft outside the component survives the remount, and it is cleared once the
 * configuration is saved for real.
 */
const DAV_DRAFT_KEY = 'remindsync.dav-draft';

function loadDraft(): WebdavConfig {
  try {
    const raw = sessionStorage.getItem(DAV_DRAFT_KEY);
    if (raw) return { ...DEFAULT_DAV, ...(JSON.parse(raw) as Partial<WebdavConfig>) };
  } catch {
    // A corrupt or unavailable store just means no draft.
  }
  return DEFAULT_DAV;
}

function saveDraft(next: WebdavConfig): void {
  try {
    sessionStorage.setItem(DAV_DRAFT_KEY, JSON.stringify(next));
  } catch {
    // Private browsing can refuse writes; the form still works for this session.
  }
}

function clearDraft(): void {
  try {
    sessionStorage.removeItem(DAV_DRAFT_KEY);
  } catch {
    // Ignore.
  }
}

type Mode = 'choice' | 'restore';
export function OnboardingView() {
  const t = useT();
  const hasVault = useApp((s) => s.hasVault);
  const [mode, setMode] = useState<Mode>('choice');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  /**
   * The draft survives this component being unmounted and rebuilt — which happens
   * whenever the store re-emits while the user is testing their credentials.
   */
  const [dav, setDavState] = useState<WebdavConfig>(loadDraft);
  const setDav = useCallback((next: WebdavConfig) => {
    setDavState(next);
    saveDraft(next);
  }, []);
  const [testResult, setTestResult] = useState<{ ok: boolean; messageKey: string; detail?: string } | null>(null);
  const [testing, setTesting] = useState(false);
  const [restorePass, setRestorePass] = useState('');
  const [restoreWords, setRestoreWords] = useState('');
  const [newPass, setNewPass] = useState('');

  /**
   * 「立即使用」：不展示任何引导/密钥/恢复码页面，直接进应用。
   *
   * 本机仍然需要一把加密密钥（端到端同步要靠它），只是悄悄生成并存在本机，
   * 用户之后可以在设置里查看恢复码。恢复了旧数据的人走「恢复已有的数据」那条路。
   */
  async function useNow(): Promise<void> {
    setError(null);
    setBusy(true);
    try {
      if (!hasVault) await appStore.createVaultAutomatically();
      await appStore.completeOnboarding({ backgroundSync: true });
      if (isStaticSite) void appStore.requestNotificationPermission();
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : t('common.error'));
    } finally {
      setBusy(false);
    }
  }

  async function testConnection(): Promise<void> {
    setTesting(true);
    try {
      setTestResult(await appStore.testConnection(dav));
    } finally {
      setTesting(false);
    }
  }

  /* ---------------- restore branch ---------------- */

  async function restore(): Promise<void> {
    setError(null);
    setBusy(true);
    try {
      const vault: Vault | null = await fetchRemoteVault(dav);
      if (!vault) {
        setError(t('onboarding.restore.nothing'));
        return;
      }
      const words = normalizeRecovery(restoreWords);
      if (words.length > 0) {
        if (!isRecoveryWellFormed(words)) {
          setError(t('auth.wrong_pass'));
          return;
        }
        await appStore.unlockWithRecoveryWordsAndRepass(vault, words, newPass);
      } else {
        if (restorePass.length === 0) {
          setError(t('auth.wrong_pass'));
          return;
        }
        await appStore.adoptVault(vault, restorePass);
      }
      // 只把配置存下来（不在这里等同步）：链路已经验证通过，就先把用户送进
      // 应用，数据在后台慢慢拉——以前这里要等整轮同步跑完，界面一直卡在
      // 「开始恢复」那一步，看起来像卡死。
      await appStore.saveWebdav(dav, { sync: false });
      clearDraft();
      await appStore.completeOnboarding({ backgroundSync: true });
      appStore.toast({ messageKey: 'onboarding.restore.done', args: { count: 0 } });
    } catch (caught) {
      setError(t('onboarding.restore.failed', { reason: caught instanceof Error ? caught.message.slice(0, 80) : t('error.unknown') }));
    } finally {
      setBusy(false);
    }
  }

  if (mode === 'restore') {
    return (
      <div className="onboard">
        <div className="onboard__card">
          <button type="button" className="row" style={{ border: 0, background: 'transparent', cursor: 'pointer', marginBottom: 'var(--space-4)' }} onClick={() => setMode('choice')}>
            <ArrowLeft size={16} /> {t('common.back')}
          </button>
          <h1 className="onboard__title">{t('onboarding.restore.title')}</h1>
          <p className="onboard__desc">{t('onboarding.restore.desc')}</p>

          <DavFields dav={dav} setDav={setDav} onTest={testConnection} testing={testing} result={testResult} />

          <div className="divider" />

          <Field label={t('onboarding.restore.pass')} htmlFor="restore-pass">
            <input id="restore-pass" className="input" type="password" value={restorePass} onChange={(event) => setRestorePass(event.target.value)} />
          </Field>
          <Field label={t('onboarding.restore.code')} htmlFor="restore-words" hint={t('onboarding.recovery.desc')}>
            <input id="restore-words" className="input" value={restoreWords} onChange={(event) => setRestoreWords(event.target.value)} placeholder="word word word …" />
          </Field>
          {restoreWords.trim().length > 0 ? (
            <Field label={t('onboarding.pass.title')} htmlFor="restore-newpass" hint={t('onboarding.pass.warning')}>
              <input id="restore-newpass" className="input" type="password" value={newPass} onChange={(event) => setNewPass(event.target.value)} />
            </Field>
          ) : null}

          {error ? <div className="notice" style={{ marginBottom: 'var(--space-3)' }}><AlertTriangle size={14} aria-hidden /> {error}</div> : null}

          <Button variant="primary" block loading={busy} onClick={() => void restore()}>
            {t('onboarding.restore.run')}
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div className="onboard">
      <div className="onboard__card onboard__card--choice">
        <div className="onboard__choice-head">
          <h1 className="onboard__title">{t('app.name')}</h1>
          <p className="onboard__desc">{t('app.tagline')}</p>
        </div>
        {error ? <div className="notice" style={{ marginBottom: 'var(--space-3)' }}><AlertTriangle size={14} aria-hidden /> {error}</div> : null}
        <div className="onboard__choices">
          <Button variant="primary" block loading={busy} onClick={() => void useNow()}>
            {t('onboarding.instant')}
          </Button>
          {!isStaticSite ? (
            <Button variant="secondary" block disabled={busy} onClick={() => setMode('restore')}>
              {t('onboarding.restore_choice')}
            </Button>
          ) : null}
        </div>
      </div>
    </div>
  );
}

function DavFields({
  dav,
  setDav,
  onTest,
  testing,
  result,
}: {
  dav: WebdavConfig;
  setDav: (next: WebdavConfig) => void;
  onTest: () => void;
  testing: boolean;
  result: { ok: boolean; messageKey: string; detail?: string } | null;
}) {
  const t = useT();
  return (
    <>
      <Field label={t('onboarding.dav.url')} htmlFor="dav-url">
        <input id="dav-url" className="input" value={dav.url} onChange={(event) => setDav({ ...dav, url: event.target.value })} placeholder="https://dav.example.com/dav" />
      </Field>
      <div className="row" style={{ gap: 'var(--space-3)' }}>
        <div style={{ flex: 1 }}>
          <Field label={t('onboarding.dav.username')} htmlFor="dav-user">
            <input id="dav-user" className="input" value={dav.username} onChange={(event) => setDav({ ...dav, username: event.target.value })} />
          </Field>
        </div>
        <div style={{ flex: 1 }}>
          <Field label={t('onboarding.dav.password')} htmlFor="dav-pass">
            <input id="dav-pass" className="input" type="password" value={dav.password} onChange={(event) => setDav({ ...dav, password: event.target.value })} />
          </Field>
        </div>
      </div>
      {/* Grid, not hand-rolled flex: `.fieldrow` collapses to one column on a
          phone, where a side-by-side control squeezes the input into a stub. */}
      <div className="fieldrow">
        <Field label={t('onboarding.dav.root')} htmlFor="dav-root">
          <input id="dav-root" className="input" value={dav.root} onChange={(event) => setDav({ ...dav, root: event.target.value })} />
        </Field>
        {/* The phone talks to the drive through the native HTTP stack; there is no
            relay for it to use, so the switch would be a misleading choice. */}
        {isNativeApp() || isStaticSite ? null : (
          <div className="settingrow" style={{ paddingBottom: 'var(--space-2)' }}>
            <span className="settingrow__label">{t('onboarding.dav.relay')}</span>
            <span className="settingrow__control">
              <Switch checked={dav.mode === 'relay'} onChange={(next) => setDav({ ...dav, mode: next ? 'relay' : 'direct' })} label={t('onboarding.dav.relay')} />
            </span>
          </div>
        )}
      </div>
      <div className="row" style={{ gap: 'var(--space-2)', marginBottom: 'var(--space-3)', flexWrap: 'wrap' }}>
        <Button small loading={testing} onClick={onTest}>
          {testing ? t('sync.testing') : t('sync.test_connection')}
        </Button>
        <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
          {t('onboarding.dav.recommend')}
        </span>
      </div>
      {result ? (
        <div className="notice" style={{ marginBottom: 'var(--space-3)' }}>
          {result.ok ? <Cloud size={14} aria-hidden /> : <AlertTriangle size={14} aria-hidden />}
          <span>{result.ok ? t('sync.connection_success') : t('sync.connection_failed', { reason: t(result.messageKey) })}</span>
        </div>
      ) : null}
    </>
  );
}

export function UnlockView() {
  const t = useT();
  const desktop = useApp((s) => s.desktop);
  const autoUnlocking = useApp((s) => s.autoUnlocking);
  const [mode, setMode] = useState<'pass' | 'recovery'>('pass');
  const [passphrase, setPassphrase] = useState('');
  const [words, setWords] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [keepUnlocked, setKeepUnlocked] = useState(false);
  const [resetting, setResetting] = useState(false);

  const canKeepUnlocked = desktop.available && desktop.secureStorage;

  async function submit(): Promise<void> {
    setError(null);
    setBusy(true);
    try {
      if (mode === 'recovery') {
        const list = normalizeRecovery(words);
        if (!isRecoveryWellFormed(list)) {
          // Checksum failure means a typo, which is a different problem from a
          // wrong passphrase — say so instead of "wrong passphrase".
          setError(t('auth.recovery_format'));
          return;
        }
        await appStore.unlockWithRecovery(list);
      } else {
        if (passphrase.length === 0) return;
        await appStore.unlock(passphrase, { keepUnlocked });
      }
    } catch {
      setError(mode === 'recovery' ? t('auth.recovery_format') : t('auth.wrong_pass'));
    } finally {
      setBusy(false);
    }
  }

  if (autoUnlocking) {
    return (
      <div className="onboard">
        <div className="onboard__card" style={{ textAlign: 'center' }}>
          <div className="spinner" style={{ margin: '0 auto var(--space-3)' }} />
          <div className="onboard__desc">{t('auth.auto_unlocking')}</div>
        </div>
      </div>
    );
  }

  return (
    <div className="onboard">
      <div className="onboard__card">
        <h1 className="onboard__title">{t('auth.unlock.title')}</h1>
        <p className="onboard__desc">{t('auth.unlock.desc')}</p>

        <div className="settingrow" style={{ marginBottom: 'var(--space-4)' }}>
          <span className="settingrow__label">{t('auth.method')}</span>
          <span className="settingrow__control">
            <Segmented
              label={t('auth.method')}
              value={mode}
              onChange={(next) => {
                setMode(next);
                setError(null);
              }}
              options={[
                { value: 'pass', label: t('auth.method.pass') },
                { value: 'recovery', label: t('auth.method.recovery') },
              ]}
            />
          </span>
        </div>

        {mode === 'recovery' ? (
          <Field label={t('auth.method.recovery')} htmlFor="unlock-words" hint={t('onboarding.recovery.desc')}>
            <input
              id="unlock-words"
              className="input"
              autoFocus
              value={words}
              onChange={(event) => setWords(event.target.value)}
              placeholder={t('auth.recovery_placeholder')}
              onKeyDown={(event) => {
                if (event.key === 'Enter') void submit();
              }}
            />
          </Field>
        ) : (
          <Field label={t('auth.method.pass')} htmlFor="unlock-pass">
            <input
              id="unlock-pass"
              className="input"
              type="password"
              autoFocus
              value={passphrase}
              onChange={(event) => setPassphrase(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === 'Enter') void submit();
              }}
            />
          </Field>
        )}

        {error ? (
          <div className="notice" style={{ marginBottom: 'var(--space-3)' }}>
            <AlertTriangle size={14} aria-hidden /> {error}
          </div>
        ) : null}

        {mode === 'pass' && canKeepUnlocked ? (
          <label className="check-row" style={{ marginBottom: 'var(--space-3)' }}>
            <input type="checkbox" checked={keepUnlocked} onChange={(event) => setKeepUnlocked(event.target.checked)} />
            <span>
              {t('auth.keep_unlocked')}
              <span className="dim" style={{ display: 'block', fontSize: 'var(--fs-micro)' }}>{t('auth.keep_unlocked_hint')}</span>
            </span>
          </label>
        ) : null}

        <Button variant="primary" block loading={busy} onClick={() => void submit()}>
          {busy ? t('auth.unlocking') : mode === 'recovery' ? t('auth.cta.recovery') : t('auth.unlock.cta')}
        </Button>

        <div style={{ marginTop: 'var(--space-3)', display: 'flex', flexDirection: 'column', gap: 'var(--space-2)', alignItems: 'center' }}>
          <span className="dim" style={{ fontSize: 'var(--fs-micro)' }}>
            {t('auth.forgot')}
          </span>
          <Button
            variant="text"
            small
            onClick={() => {
              setMode(mode === 'recovery' ? 'pass' : 'recovery');
              setError(null);
            }}
          >
            {mode === 'recovery' ? t('auth.use_pass_hint') : t('auth.use_recovery_hint')}
          </Button>
        </div>

        {desktop.available || resetting ? (
          <>
            <div className="divider" />
            <div className="row" style={{ gap: 'var(--space-2)', flexWrap: 'wrap', justifyContent: 'center' }}>
              {desktop.available ? (
                <Button small onClick={() => void appStore.quitDesktop()}>
                  <Power size={14} />
                  {t('auth.exit_app')}
                </Button>
              ) : null}
              <Button
                small
                variant="danger"
                onClick={() => {
                  void askConfirm({
                    title: t('auth.reset_local'),
                    message: t('auth.reset_confirm'),
                    confirmLabel: t('common.continue'),
                    danger: true,
                  }).then((ok) => {
                    if (!ok) return;
                    setResetting(true);
                    void appStore.wipeLocal().finally(() => setResetting(false));
                  });
                }}
              >
                {t('auth.reset_local')}
              </Button>
            </div>
          </>
        ) : null}

        <div className="dim" style={{ marginTop: 'var(--space-4)', fontSize: 'var(--fs-micro)', textAlign: 'center' }}>
          {t('auth.auto_lock_hint')}
        </div>
      </div>
    </div>
  );
}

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
import { AlertTriangle, ArrowLeft, Check, Cloud, Copy, Download, Key, Power, Shield, ShieldCheck } from 'lucide-react';
import { useT } from '../i18n/useT';
import { appStore, useApp } from '../state/store';
import { Button, Field, Segmented, Switch } from '../components/primitives';
import { downloadText } from '../core/backup';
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

type Mode = 'setup' | 'restore';
export function OnboardingView() {
  const t = useT();
  const [mode, setMode] = useState<Mode>('setup');
  const [step, setStep] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [recoveryWords, setRecoveryWords] = useState<string[]>([]);
  const [ack, setAck] = useState(false);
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
   * Create the vault without a passphrase.
   *
   * The user asked for it plainly: no unlock screen, no passphrase to remember
   * (and forget). A random secret is generated behind the scenes, the recovery
   * code is shown once — that code is the only thing a *new* device needs — and
   * this device is remembered immediately.
   */
  async function createVault(): Promise<void> {
    setError(null);
    setBusy(true);
    try {
      const words = await appStore.createVaultAutomatically();
      setRecoveryWords(words);
      setStep(2);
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

  async function finishSetup(): Promise<void> {
    setBusy(true);
    try {
      await appStore.saveWebdav(dav);
      // Saved for real, so the draft is no longer needed.
      clearDraft();
      await appStore.ensureDefaultLists();
      setStep(4);
    } finally {
      setBusy(false);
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
          <button type="button" className="row" style={{ border: 0, background: 'transparent', cursor: 'pointer', marginBottom: 'var(--space-4)' }} onClick={() => setMode('setup')}>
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
      <div className="onboard__card">
        <div className="onboard__steps" aria-hidden>
          {[0, 1, 2, 3].map((index) => (
            <span className="onboard__pip" key={index} data-active={index <= step} />
          ))}
        </div>

        {step === 0 ? (
          <>
            <h1 className="onboard__title">{t('onboarding.welcome.title')}</h1>
            <ul className="checklist">
              <li>
                <Check size={18} /> {t('onboarding.welcome.p1')}
              </li>
              <li>
                <Check size={18} /> {t('onboarding.welcome.p2')}
              </li>
              <li>
                <Check size={18} /> {t('onboarding.welcome.p3')}
              </li>
            </ul>
            <Button variant="primary" block onClick={() => setStep(1)}>
              {t('onboarding.welcome.cta')}
            </Button>
            <div style={{ marginTop: 'var(--space-3)', textAlign: 'center' }}>
              <Button variant="text" small onClick={() => setMode('restore')}>
                {t('onboarding.restore_link')}
              </Button>
            </div>
          </>
        ) : null}

        {step === 1 ? (
          <>
            <h1 className="onboard__title">{t('onboarding.auto.title')}</h1>
            <p className="onboard__desc">{t('onboarding.auto.desc')}</p>
            <div className="notice" style={{ marginBottom: 'var(--space-3)' }}>
              <Shield size={14} aria-hidden />
              <span>{t('onboarding.auto.explain')}</span>
            </div>
            <div className="notice" style={{ marginBottom: 'var(--space-4)' }}>
              <AlertTriangle size={14} aria-hidden />
              <span>{t('onboarding.auto.recovery_note')}</span>
            </div>
            {error ? <div className="notice" style={{ marginBottom: 'var(--space-3)' }}><AlertTriangle size={14} aria-hidden /> {error}</div> : null}
            <div className="row" style={{ justifyContent: 'space-between' }}>
              <Button variant="text" onClick={() => setStep(0)}>
                {t('onboarding.back')}
              </Button>
              <Button variant="primary" loading={busy} onClick={() => void createVault()}>
                {busy ? t('onboarding.auto.working') : t('onboarding.auto.cta')}
              </Button>
            </div>
          </>
        ) : null}

        {step === 2 ? (
          <>
            <h1 className="onboard__title">{t('onboarding.recovery.title')}</h1>
            <p className="onboard__desc">{t('onboarding.recovery.desc')}</p>
            <div className="recovery-grid">
              {recoveryWords.map((word, index) => (
                <span key={`${word}-${index}`}>
                  <span className="dim">{index + 1}. </span>
                  {word}
                </span>
              ))}
            </div>
            <div className="row" style={{ margin: 'var(--space-3) 0 var(--space-4)', gap: 'var(--space-2)' }}>
              <Button
                small
                onClick={() => {
                  void navigator.clipboard.writeText(recoveryWords.join(' ')).then(() => appStore.toast({ messageKey: 'onboarding.recovery.copied' }));
                }}
              >
                <Copy size={14} /> {t('onboarding.recovery.copy')}
              </Button>
              <Button
                small
                onClick={() => {
                  downloadText(recoveryWords.map((word, index) => `${index + 1}. ${word}`).join('\n'), 'remindsync-recovery.txt', 'text/plain');
                }}
              >
                <Download size={14} /> {t('onboarding.recovery.download')}
              </Button>
            </div>
            <div className="notice" style={{ marginBottom: 'var(--space-4)' }}>
              <Key size={14} aria-hidden />
              <span>{t('onboarding.recovery.warning')}</span>
            </div>
            <label className="check-row">
              <input type="checkbox" checked={ack} onChange={(event) => setAck(event.target.checked)} />
              <span>{t('onboarding.recovery.ack')}</span>
            </label>
            <Button variant="primary" block disabled={!ack} onClick={() => setStep(3)}>
              {t('onboarding.next')}
            </Button>
          </>
        ) : null}

        {step === 3 ? (
          <>
            <h1 className="onboard__title">{t('onboarding.dav.title')}</h1>
            <p className="onboard__desc">{t('onboarding.dav.desc')}</p>
            <DavFields dav={dav} setDav={setDav} onTest={testConnection} testing={testing} result={testResult} />
            {error ? <div className="notice" style={{ marginBottom: 'var(--space-3)' }}><AlertTriangle size={14} aria-hidden /> {error}</div> : null}
            <div className="row" style={{ justifyContent: 'space-between' }}>
              <Button variant="text" onClick={() => void appStore.saveWebdav({ ...dav, url: '', username: '', password: '' }, { sync: false }).then(() => setStep(4))}>
                {t('onboarding.skip')}
              </Button>
              <Button variant="primary" block={false} loading={busy} onClick={() => void finishSetup()}>
                {t('onboarding.finish')}
              </Button>
            </div>
          </>
        ) : null}

        {step === 4 ? (
          <>
            <h1 className="onboard__title">
              <ShieldCheck size={22} aria-hidden /> {t('app.name')}
            </h1>
            <p className="onboard__desc">{t('app.tagline')}</p>
            <ul className="checklist">
              <li>
                <Check size={18} /> {t('sync.encryption_on')}
              </li>
              <li>
                <Check size={18} /> {dav.url ? t('sync.relay_hint') : t('sync.webdav_hint')}
              </li>
            </ul>
            <Button variant="primary" block onClick={() => void appStore.completeOnboarding()}>
              {t('onboarding.finish')}
            </Button>
          </>
        ) : null}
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
                  if (!window.confirm(t('auth.reset_confirm'))) return;
                  setResetting(true);
                  void appStore.wipeLocal().finally(() => setResetting(false));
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

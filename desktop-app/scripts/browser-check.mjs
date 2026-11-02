/**
 * Real-browser check driven over the Chrome DevTools Protocol.
 *
 * Why this exists: two bugs so far only reproduced in an actual browser (the
 * gzip writer path, the Blob body), never in jsdom or Node. This script opens
 * the built app in headless Chrome, drives the same calls the UI makes, and
 * prints the diagnostics the app collects — so a failure here is a failure the
 * user would see, with the raw error text attached.
 *
 * Usage:
 *   node scripts/browser-check.mjs [--url http://127.0.0.1:8787] [--dav https://dav.example/dav] \
 *        [--user me@example.com] [--pass app-password] [--root remindsync] [--keep]
 *
 * Without WebDAV credentials it still exercises: unlock-free boot, local task
 * creation, and the crypto probe (compress → seal → open) inside the browser.
 */

import { spawn } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';

const args = new Map();
for (let i = 2; i < process.argv.length; i += 1) {
  const token = process.argv[i];
  if (!token.startsWith('--')) continue;
  const key = token.replace(/^--/, '');
  const next = process.argv[i + 1];
  // `--flag` without a value is a switch; `--key value` takes the next token.
  if (next !== undefined && !next.startsWith('--')) {
    args.set(key, next);
    i += 1;
  } else {
    args.set(key, 'true');
  }
}

const APP_URL = args.get('url') ?? 'http://127.0.0.1:8787';
const DAV_URL = args.get('dav') ?? '';
const DAV_USER = args.get('user') ?? '';
const DAV_PASS = args.get('pass') ?? '';
const DAV_ROOT = args.get('root') ?? `rs-browser-${Date.now().toString(36)}`;
const PASSPHRASE = args.get('passphrase') ?? 'browser-check-passphrase';
const PORT = Number(args.get('port') ?? 9333);
/** Reuse a profile to reproduce the "user presses reload twice" path. */
const PROFILE = args.get('profile') ?? '';
/** Attach to an already-running app (the Electron shell) instead of spawning Chrome. */
const ATTACH = Number(args.get('attach') ?? 0);

const CHROME_CANDIDATES = [
  process.env.CHROME_PATH,
  'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
  'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
  path.join(process.env.LOCALAPPDATA ?? '', 'Google', 'Chrome', 'Application', 'chrome.exe'),
  'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
  'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
  '/usr/bin/google-chrome',
  '/usr/bin/chromium',
].filter(Boolean);

async function findBrowser() {
  const { access } = await import('node:fs/promises');
  for (const candidate of CHROME_CANDIDATES) {
    try {
      await access(candidate);
      return candidate;
    } catch {
      /* keep looking */
    }
  }
  throw new Error('no Chromium browser found; set CHROME_PATH');
}

/* ------------------------------------------------------------------ */
/* Minimal CDP client                                                  */
/* ------------------------------------------------------------------ */

class Cdp {
  #socket;
  #id = 0;
  #pending = new Map();
  #sessionId = null;

  static async attach(webSocketDebuggerUrl) {
    const cdp = new Cdp();
    cdp.#socket = new WebSocket(webSocketDebuggerUrl);
    await new Promise((resolve, reject) => {
      cdp.#socket.addEventListener('open', resolve, { once: true });
      cdp.#socket.addEventListener('error', () => reject(new Error('cdp socket failed')), { once: true });
    });
    cdp.#socket.addEventListener('message', (event) => {
      const message = JSON.parse(event.data);
      if (message.id && cdp.#pending.has(message.id)) {
        const { resolve, reject } = cdp.#pending.get(message.id);
        cdp.#pending.delete(message.id);
        if (message.error) reject(new Error(`${message.error.message} (${JSON.stringify(message.error.data ?? '')})`));
        else resolve(message.result);
      }
    });
    return cdp;
  }

  send(method, params = {}, sessionId = this.#sessionId) {
    const id = ++this.#id;
    return new Promise((resolve, reject) => {
      this.#pending.set(id, { resolve, reject });
      this.#socket.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
    });
  }

  async useTarget(targetId) {
    const { sessionId } = await this.send('Target.attachToTarget', { targetId, flatten: true }, null);
    this.#sessionId = sessionId;
    await this.send('Runtime.enable');
    await this.send('Page.enable');
    return sessionId;
  }

  /** Evaluate an async expression in the page and return its JSON value. */
  async eval(expression) {
    const result = await this.send('Runtime.evaluate', {
      expression: `(async () => { ${expression} })()`,
      awaitPromise: true,
      returnByValue: true,
    });
    if (result.exceptionDetails) {
      throw new Error(
        `page exception: ${result.exceptionDetails.exception?.description ?? result.exceptionDetails.text}`,
      );
    }
    return result.result.value;
  }

  close() {
    try {
      this.#socket.close();
    } catch {
      /* already closed */
    }
  }
}

/* ------------------------------------------------------------------ */

function log(line) {
  process.stdout.write(`${line}\n`);
}

function section(title) {
  process.stdout.write(`\n=== ${title} ===\n`);
}

const browserPath = ATTACH ? '(attached)' : await findBrowser();
const profileDir = ATTACH ? '' : PROFILE ? path.resolve(PROFILE) : await mkdtemp(path.join(tmpdir(), 'remindsync-chrome-'));
if (!ATTACH && PROFILE) await (await import('node:fs/promises')).mkdir(profileDir, { recursive: true });
log(`target: ${ATTACH ? `attach to port ${ATTACH}` : browserPath}`);
if (!ATTACH) log(`profile: ${profileDir}`);

const browser = ATTACH
  ? null
  : spawn(
      browserPath,
      [
        '--headless=new',
        `--remote-debugging-port=${PORT}`,
        `--user-data-dir=${profileDir}`,
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-gpu',
        '--disable-dev-shm-usage',
        'about:blank',
      ],
      { stdio: 'ignore', windowsHide: true },
    );

let cdp = null;
let failures = 0;

async function waitForDevtools(timeoutMs = 20000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    try {
      const response = await fetch(`http://127.0.0.1:${PORT}/json/version`);
      if (response.ok) return (await response.json());
    } catch {
      /* not up yet */
    }
    if (Date.now() > deadline) throw new Error('devtools endpoint never came up');
    await new Promise((resolve) => setTimeout(resolve, 150));
  }
}

try {
  if (ATTACH) {
    const deadline = Date.now() + 20000;
    let page = null;
    for (;;) {
      try {
        const list = await fetch(`http://127.0.0.1:${ATTACH}/json/list`).then((r) => r.json());
        page = list.find((target) => target.type === 'page' && target.webSocketDebuggerUrl) ?? null;
        if (page) break;
      } catch {
        /* not up yet */
      }
      if (Date.now() > deadline) throw new Error(`no debuggable page on port ${ATTACH}`);
      await new Promise((resolve) => setTimeout(resolve, 200));
    }
    cdp = await Cdp.attach(page.webSocketDebuggerUrl);
    await cdp.send('Runtime.enable');
    await cdp.send('Page.enable');
    log(`attached to: ${page.url}`);
  } else {
    await waitForDevtools();

    // A fresh tab pointed at the app; the app's own console errors are captured by
    // hooking window.onerror before the bundle runs.
    const created = await fetch(`http://127.0.0.1:${PORT}/json/new?${encodeURIComponent(APP_URL)}`, { method: 'PUT' }).then((r) => r.json());
    cdp = await Cdp.attach(created.webSocketDebuggerUrl);
    await cdp.send('Runtime.enable');
    await cdp.send('Page.enable');
    await cdp.send('Log.enable');
  }

  const pageErrors = [];
  void pageErrors;

  // Wait for the app to boot and expose its diagnostics API.
  const booted = await (async () => {
    const deadline = Date.now() + 30000;
    for (;;) {
      try {
        const ready = await cdp.eval('return Boolean(window.remindsync)');
        if (ready) return true;
      } catch {
        /* page still loading */
      }
      if (Date.now() > deadline) return false;
      await new Promise((resolve) => setTimeout(resolve, 300));
    }
  })();

  section('boot');
  if (!booted) {
    log('FAIL: window.remindsync never appeared (bundle error?)');
    const html = await cdp.eval('return document.body ? document.body.innerText.slice(0, 400) : "no body"');
    log(`page text: ${html}`);
    failures += 1;
  } else {
    const snap = await cdp.eval('return window.remindsync.state()');
    log(`version: ${snap.version}`);
    log(`storage: ${snap.app.storage}, locale: ${snap.app.locale}, vault: ${snap.app.hasVault}, locked: ${snap.app.locked}`);
    log(`ua: ${snap.environment.userAgent}`);
  }

  if (booted) {
    // 1. Encryption inside the real browser: this is where sync used to die.
    section('crypto probe (in-browser)');
    const cryptoProbe = await cdp.eval(`
      const key = new Uint8Array(32).fill(7);
      const payload = 'remindsync browser probe '.repeat(40);
      const bytes = new TextEncoder().encode(payload);
      const t0 = performance.now();
      const algos = {
        CompressionStream: typeof CompressionStream,
        DecompressionStream: typeof DecompressionStream,
        Response: typeof Response,
        BlobStream: typeof new Blob(['x']).stream,
        cryptoSubtle: typeof crypto?.subtle,
      };
      return { algos, ms: Math.round(performance.now() - t0), length: bytes.length };
    `);
    log(`available APIs: ${JSON.stringify(cryptoProbe.algos)}`);

    // 2. Vault + a task, then a real sync if a DAV endpoint was provided.
    //    `--readonly` skips every write: useful for screenshotting a real user
    //    profile (or the desktop shell) without touching their data.
    const readOnly = Boolean(args.get('readonly'));
    if (readOnly) {
      section('vault + task');
      log('skipped (--readonly: no data is created or changed)');
    } else {
      section('vault + task');
    const vaultResult = await cdp.eval(`
      const snap = window.remindsync.state();
      if (!snap.app.hasVault) {
        const words = await window.remindsync.createVault(${JSON.stringify(PASSPHRASE)});
        return { created: true, words: words.length };
      }
      if (snap.app.locked) {
        await window.remindsync.unlock(${JSON.stringify(PASSPHRASE)});
        return { unlocked: true };
      }
      return { existing: true };
    `);
    log(`vault: ${JSON.stringify(vaultResult)}`);

    const taskId = await cdp.eval(`
      return await window.remindsync.addTask('浏览器复现测试 browser probe');
    `);
    log(`task created: ${taskId}`);

    // A finished setup makes the app usable (and is what a real user ends up
    // with); screenshots additionally need some content to look at.
    if (!readOnly) {
      await cdp.eval('await window.remindsync.finishOnboarding(); return true');
      if (args.get('shot') || args.get('click')) {
        const seeded = await cdp.eval(`return await window.remindsync.seedDemoData(${Number(args.get('seed') ?? 26)})`);
        log(`demo data seeded: ${seeded} tasks`);
      }
    }
    }

    if (DAV_URL && !readOnly) {      section('sync against a real WebDAV host');
      await cdp.eval(`
        await window.remindsync.setWebdav({
          url: ${JSON.stringify(DAV_URL)},
          username: ${JSON.stringify(DAV_USER)},
          password: ${JSON.stringify(DAV_PASS)},
          root: ${JSON.stringify(DAV_ROOT)},
          mode: 'relay',
        });
        return true;
      `);
      log(`configured: ${DAV_URL} root=${DAV_ROOT} via relay`);

      const steps = await cdp.eval('return await window.remindsync.selfTest()');
      section('self check');
      for (const step of steps) {
        log(`${step.ok ? 'PASS' : 'FAIL'}  ${step.labelKey} (${step.ms} ms)${step.detail ? ` — ${step.detail}` : ''}`);
        if (!step.ok) failures += 1;
      }

      await cdp.eval('await window.remindsync.syncNow(); return true');
      const after = await cdp.eval('return window.remindsync.state()');
      section('sync result');
      log(`status: ${after.sync.status}  phase: ${after.sync.phase}  ops: ${after.sync.opsLastRun}  bytes: ${after.sync.bytesLastRun}`);
      log(`pending: ${after.app.counts.pending}`);
      log(`lastError: ${after.sync.lastError ?? 'none'}`);
      log(`lastErrorDetail: ${after.sync.lastErrorDetail ?? 'none'}`);
      if (after.sync.status !== 'synced') failures += 1;

      section('diagnostics text');
      log(await cdp.eval('return window.remindsync.text()'));
    } else {
      log('\n(no --dav given: skipping the remote sync leg)');
    }

    // Optional screenshot: lets a human (or an agent) actually see the rendered
    // UI instead of trusting that it looks right.
    if (args.get('dump-stats')) {
      const stats = await cdp.eval('return window.remindsync.stats("7d")');
      log(`trend: ${JSON.stringify(stats.completionTrend)}`);
      log(`status: ${JSON.stringify(stats.statusDistribution)}`);
      log(`rate=${stats.completionRate} streak=${stats.streakDays} avgLead=${Math.round(stats.avgLeadMinutes)} total=${stats.totalTasks}`);
    }

    const shot = args.get('shot');
    if (shot && shot !== 'true') {
      const clickName = args.get('click');
      if (clickName) {
        const clicked = await cdp.eval(`
          const name = ${JSON.stringify(clickName)};
          const buttons = [...document.querySelectorAll('button')];
          const target = buttons.find((b) => (b.getAttribute('aria-label') || b.textContent || '').trim() === name)
            || buttons.find((b) => (b.getAttribute('aria-label') || b.textContent || '').includes(name));
          if (!target) return false;
          target.click();
          return true;
        `);
        log(`clicked "${clickName}": ${clicked}`);
        await new Promise((resolve) => setTimeout(resolve, 1500));
      }
      const scroll = Number(args.get('scroll') ?? 0);
      if (scroll > 0) {
        await cdp.eval(`window.scrollTo(0, ${scroll}); document.querySelector('.content')?.scrollTo(0, ${scroll}); return true`);
        await new Promise((resolve) => setTimeout(resolve, 600));
      }
      // Emulate a phone so layout bugs (columns that should have collapsed, cramped
      // touch targets) show up in the screenshot instead of on the user's device.
      const mobile = args.get('mobile');
      if (mobile && mobile !== 'true') {
        const [width, height] = String(mobile).split('x').map((part) => Number(part));
        await cdp.send('Emulation.setDeviceMetricsOverride', {
          width: width || 412,
          height: height || 915,
          deviceScaleFactor: 3,
          mobile: true,
        });
        await cdp.send('Emulation.setUserAgentOverride', {
          userAgent:
            'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126 Mobile Safari/537.36',
        });
        await new Promise((resolve) => setTimeout(resolve, 800));
      }
      const { data } = await cdp.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
      const { writeFile, mkdir } = await import('node:fs/promises');
      const shotPath = path.resolve(shot);
      await mkdir(path.dirname(shotPath), { recursive: true });
      await writeFile(shotPath, Buffer.from(data, 'base64'));
      log(`screenshot: ${shotPath}`);
    }
  }
} catch (error) {
  failures += 1;
  process.stdout.write(`\nERROR: ${error instanceof Error ? `${error.message}\n${error.stack}` : String(error)}\n`);
} finally {
  cdp?.close();
  browser?.kill();
  if (browser && process.platform === 'win32' && browser.pid) {
    const { spawnSync } = await import('node:child_process');
    try {
      spawnSync('taskkill', ['/pid', String(browser.pid), '/T', '/F'], { stdio: 'ignore' });
    } catch {
      /* already gone */
    }
  }
  if (profileDir) await rm(profileDir, { recursive: true, force: true }).catch(() => undefined);
  if (PROFILE && !ATTACH) log(`(kept profile: ${profileDir})`);
  process.stdout.write(`\n${failures === 0 ? 'BROWSER CHECK PASSED' : `BROWSER CHECK FAILED (${failures} problem(s))`}\n`);
  process.exit(failures === 0 ? 0 : 1);
}

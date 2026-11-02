/**
 * Desktop-shell probe: verifies the native bridges the web client relies on.
 *
 * Attaches to the running Electron app over CDP and asks it to:
 *   - report the desktop info (platform, tray/login settings, Electron version),
 *   - deliver a real OS notification,
 *   - toggle launch-at-login and close-to-tray and read the values back.
 *
 * Usage: node scripts/desktop-probe.mjs [--port 9333]
 */

const args = new Map();
for (let i = 2; i < process.argv.length; i += 1) {
  const token = process.argv[i];
  if (!token.startsWith('--')) continue;
  const next = process.argv[i + 1];
  if (next !== undefined && !next.startsWith('--')) {
    args.set(token.replace(/^--/, ''), next);
    i += 1;
  } else {
    args.set(token.replace(/^--/, ''), 'true');
  }
}

const PORT = Number(args.get('port') ?? 9333);

const list = await fetch(`http://127.0.0.1:${PORT}/json/list`).then((r) => r.json());
const page = list.find((target) => target.type === 'page' && target.webSocketDebuggerUrl);
if (!page) {
  process.stderr.write('no debuggable page found — is the desktop app running?\n');
  process.exit(1);
}

const socket = new WebSocket(page.webSocketDebuggerUrl);
let id = 0;
const pending = new Map();
await new Promise((resolve, reject) => {
  socket.addEventListener('open', resolve, { once: true });
  socket.addEventListener('error', () => reject(new Error('cdp socket failed')), { once: true });
});
socket.addEventListener('message', (event) => {
  const message = JSON.parse(event.data);
  const entry = pending.get(message.id);
  if (!entry) return;
  pending.delete(message.id);
  if (message.error) entry.reject(new Error(message.error.message));
  else entry.resolve(message.result);
});

function send(method, params = {}) {
  const messageId = ++id;
  return new Promise((resolve, reject) => {
    pending.set(messageId, { resolve, reject });
    socket.send(JSON.stringify({ id: messageId, method, params }));
  });
}

async function evaluate(expression) {
  const result = await send('Runtime.evaluate', {
    expression: `(async () => { ${expression} })()`,
    awaitPromise: true,
    returnByValue: true,
  });
  if (result.exceptionDetails) {
    throw new Error(result.exceptionDetails.exception?.description ?? result.exceptionDetails.text);
  }
  return result.result.value;
}

let failures = 0;
const check = (label, ok, detail) => {
  process.stdout.write(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? ` — ${detail}` : ''}\n`);
  if (!ok) failures += 1;
};

const present = await evaluate('return typeof window.remindsyncDesktop === "object"');
check('desktop bridge exposed', present);

if (present) {
  const info = await evaluate('return await window.remindsyncDesktop.info()');
  process.stdout.write(`      info: ${JSON.stringify(info)}\n`);
  check('native notifications available', info.notificationsSupported === true);

  const notified = await evaluate(
    `return await window.remindsyncDesktop.notify({ title: 'RemindSync', body: '桌面系统通知测试 desktop notification test' })`,
  );
  check('OS notification delivered', notified === true);

  if (args.get('sound')) {
    const mode = String(args.get('sound'));
    const withSound = await evaluate(
      `return await window.remindsyncDesktop.notify({ title: 'RemindSync', body: '声音测试 sound: ${mode}', sound: ${JSON.stringify(mode)} })`,
    );
    check(`notification with sound="${mode}" accepted`, withSound === true, 'listen for it on the desktop');
  }

  /**
   * Autostart: read it by default. Toggling writes to the real registry, so it
   * only happens when asked for explicitly — a diagnostic run should not change
   * system settings.
   */
  const autostart = args.get('autostart');
  if (autostart === 'on' || autostart === 'off') {
    const wanted = autostart === 'on';
    const applied = await evaluate(`return await window.remindsyncDesktop.setOpenAtLogin(${wanted})`);
    check(`launch at login set ${autostart}`, applied === wanted);
  } else if (args.get('autostart-toggle')) {
    const loginOn = await evaluate('return await window.remindsyncDesktop.setOpenAtLogin(true)');
    check('launch at login toggles on', loginOn === true);
    const loginOff = await evaluate('return await window.remindsyncDesktop.setOpenAtLogin(false)');
    check('launch at login toggles off', loginOff === false);
  } else {
    const info2 = await evaluate('return await window.remindsyncDesktop.info()');
    process.stdout.write(`      autostart: ${info2.openAtLogin ? 'on' : 'off'} → ${info2.loginItemPath}\n`);
  }

  const trayOn = await evaluate('return await window.remindsyncDesktop.setCloseToTray(true)');
  check('close-to-tray toggles', trayOn === true);

  const echoed = await evaluate('return window.remindsyncDesktop.isDesktop === true');
  check('bridge flag readable from the page', echoed === true);

  const state = await evaluate('return window.remindsync.state()');
  process.stdout.write(
    `      app: v${state.version} storage=${state.app.storage} vault=${state.app.hasVault} locked=${state.app.locked} tasks=${state.app.counts.tasks}\n`,
  );
  check('diagnostics API reachable from the desktop shell', typeof state.version === 'string');

  const passphrase = args.get('unlock');
  if (passphrase) {
    const unlocked = await evaluate(`
      const before = window.remindsync.state();
      if (!before.app.hasVault) return 'no vault';
      if (!before.app.locked) return 'already unlocked';
      await window.remindsync.unlock(${JSON.stringify(passphrase)});
      const after = window.remindsync.state();
      return after.app.locked ? 'failed' : 'unlocked';
    `);
    const afterUnlock = await evaluate('return window.remindsync.state()');
    process.stdout.write(`      unlock: ${unlocked} → tasks=${afterUnlock.app.counts.tasks} lists=${afterUnlock.app.counts.lists}\n`);
    check('vault unlocks and local data is intact', unlocked !== 'failed' && afterUnlock.app.counts.lists > 0);
  }

  if (args.get('quit')) {
    process.stdout.write('      asking the app to quit gracefully (flushes IndexedDB)\n');
    await evaluate('return await window.remindsyncDesktop.quit()').catch(() => undefined);
  }
}

socket.close();
process.stdout.write(`\n${failures === 0 ? 'DESKTOP PROBE PASSED' : `DESKTOP PROBE FAILED (${failures})`}\n`);
process.exit(failures === 0 ? 0 : 1);

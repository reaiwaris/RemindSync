/**
 * Build a portable desktop bundle (no installer, no npm needed to run it).
 *
 * Output: 安装包/Windows/RemindSync-<version>-win-x64/ containing the Electron
 * runtime with the app in `resources/app`, plus a launcher. Double-clicking
 * RemindSync.exe starts the app exactly like `npm run desktop` does — the relay
 * is hosted in-process, so nothing else has to be running.
 *
 * Every platform's artifacts live under 安装包/ so there is one place to look for
 * "the thing I install" (see scripts/packages.mjs for the index).
 *
 * The runtime is copied from node_modules (already downloaded) rather than
 * fetched from the internet, which also makes this work on machines that cannot
 * reach GitHub. Only app files are copied — no node_modules: at runtime the app
 * depends on Electron's own modules and Node builtins, nothing else.
 *
 * Usage: node scripts/package-desktop.mjs [--out <dir>]
 */

import { existsSync } from 'node:fs';
import { cp, mkdir, readFile, rm, rename, stat, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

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

const projectRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const packageJson = JSON.parse(await readFile(path.join(projectRoot, 'package.json'), 'utf8'));
const version = packageJson.version;
const outRoot = path.resolve(projectRoot, args.get('out') ?? path.join('安装包', 'Windows'));
/**
 * Platform-tagged output directory.
 *
 * Two reasons: bundles for different systems can sit side by side, and Windows
 * holds locks on a bundle that was just written (the search indexer scans it for
 * a while), so a plain `<name>-<version>` path can become impossible to replace
 * even after the app is closed.
 */
const platformTag = process.platform === 'win32' ? 'win-x64' : process.platform === 'darwin' ? 'mac' : 'linux';
let bundleDir = path.join(outRoot, `RemindSync-${version}-${platformTag}`);

const electronDist = path.join(projectRoot, 'node_modules', 'electron', 'dist');
try {
  await stat(path.join(electronDist, 'electron.exe'));
} catch {
  process.stderr.write('Electron runtime missing — run: npm install (or node node_modules/electron/install.js)\n');
  process.exit(1);
}

// The web build must exist: the desktop app serves it from disk.
try {
  await stat(path.join(projectRoot, 'dist', 'index.html'));
} catch {
  process.stderr.write('dist/index.html missing — run: npm run build\n');
  process.exit(1);
}

process.stdout.write(`packaging RemindSync ${version}\n`);

/**
 * Replace the output directory.
 *
 * Windows keeps transient locks on files inside a freshly written bundle —
 * `resources/default_app.asar` is the usual culprit, held by a lingering handle
 * from a previously launched instance or by the search indexer. Retry briefly,
 * then try a rename, and as a last resort write to a suffixed directory: shipping
 * a usable bundle matters more than reusing one exact path. The locked directory
 * can be deleted after a reboot (or with `npm run packages --clean`).
 */
async function prepareOutput() {
  for (let attempt = 1; attempt <= 3; attempt += 1) {
    try {
      await rm(bundleDir, { recursive: true, force: true });
      return;
    } catch (error) {
      const code = error?.code;
      const retryable = code === 'EBUSY' || code === 'EPERM' || code === 'ENOTEMPTY' || code === 'EACCES';
      if (!retryable) throw error;
      process.stdout.write(`  ${code} removing the previous bundle, retrying (${attempt}/3) …\n`);
      await new Promise((resolve) => setTimeout(resolve, 700 * attempt));
    }
  }

  const aside = `${bundleDir}.old-${Date.now()}`;
  try {
    await rename(bundleDir, aside);
    process.stdout.write(`  moved the locked bundle aside: ${path.basename(aside)}\n`);
    return;
  } catch {
    let suffix = 2;
    while (existsSync(`${bundleDir}-${suffix}`)) suffix += 1;
    const replacement = `${bundleDir}-${suffix}`;
    process.stdout.write(
      `  the previous bundle is locked by another process; writing to ${path.basename(replacement)} instead.\n` +
        `  (delete ${path.basename(bundleDir)} after a reboot, or run: npm run packages -- --clean)\n`,
    );
    bundleDir = replacement;
  }
}

await prepareOutput();
await mkdir(bundleDir, { recursive: true });

// 1. Electron runtime, with the launcher renamed so it reads as the app.
await cp(electronDist, bundleDir, { recursive: true });
// Electron only falls back to default_app.asar when no app is present, so leaving
// it behind is harmless — and removing it is what trips over a locked handle.
await rm(path.join(bundleDir, 'resources', 'default_app.asar'), { force: true }).catch(() => undefined);
const exeName = process.platform === 'win32' ? 'RemindSync.exe' : 'RemindSync';
await rename(path.join(bundleDir, process.platform === 'win32' ? 'electron.exe' : 'electron'), path.join(bundleDir, exeName));

/**
 * Stamp the executable itself.
 *
 * On Windows the icon Explorer, the taskbar and Alt-Tab display lives in the PE
 * resources, so a renamed `electron.exe` keeps showing Electron's atom. The ICO
 * is generated from the same SVG as every other platform's icon (make-ico.py)
 * and written here, together with the version block.
 */
if (process.platform === 'win32') {
  const ico = path.join(projectRoot, 'assets', 'icons', 'app.ico');
  if (!existsSync(ico)) {
    process.stdout.write('  (no assets/icons/app.ico — run: python scripts/make-ico.py; skipping exe stamping)\n');
  } else {
    try {
      const { execFileSync } = await import('node:child_process');
      const output = execFileSync(process.execPath, [path.join(projectRoot, 'scripts', 'stamp-exe.mjs'), path.join(bundleDir, exeName)], {
        encoding: 'utf8',
      });
      for (const line of output.trim().split(/\r?\n/)) process.stdout.write(`  ${line}\n`);
    } catch (error) {
      process.stdout.write(`  could not stamp the executable: ${String(error)}\n`);
      process.stdout.write('  the app still runs; only the taskbar icon would stay Electron\'s.\n');
    }
  }
}

// 2. Application files inside resources/app (Electron's app directory).
const appDir = path.join(bundleDir, 'resources', 'app');
await mkdir(appDir, { recursive: true });
const appFiles = ['package.json', 'desktop', 'server', 'scripts/desktop.mjs', 'dist', 'public', 'README.md', '使用说明.md', 'design-tokens.json'];
for (const entry of appFiles) {
  const from = path.join(projectRoot, entry);
  try {
    await stat(from);
  } catch {
    continue;
  }
  const to = path.join(appDir, entry);
  await mkdir(path.dirname(to), { recursive: true });
  await cp(from, to, { recursive: true });
}

// The bundled app must not try to resolve dev dependencies that are absent.
const bundledPackage = {
  name: packageJson.name,
  version,
  private: true,
  type: 'module',
  main: 'desktop/main.mjs',
  description: packageJson.description,
};
await writeFile(path.join(appDir, 'package.json'), `${JSON.stringify(bundledPackage, null, 2)}\n`, 'utf8');

// 3. Launchers, so the user never has to know about Electron.
await writeFile(
  path.join(bundleDir, '启动 RemindSync.cmd'),
  [
    '@echo off',
    'rem Portable RemindSync: starts the desktop app and keeps reminders running in the tray.',
    'cd /d "%~dp0"',
    'rem Clear the Node-mode switch: some toolchains set it globally, which would make',
    'rem Electron behave as plain Node and exit immediately.',
    'set ELECTRON_RUN_AS_NODE=',
    // 显式给出应用目录：某些情况下 Electron 找不到 resources/app，
    // 会改用自带的默认欢迎页（标题写着 “Electron”、内容是
    // “To run a local app, execute the following…”）——那扇窗口不是我们的应用。
    'start "" "RemindSync.exe" "%~dp0resources/app"',
    '',
  ].join('\r\n'),
  'utf8',
);
await writeFile(
  path.join(bundleDir, 'README.txt'),
  [
    `RemindSync ${version} — portable desktop build`,
    '',
    '1. Double-click "启动 RemindSync.cmd" (or RemindSync.exe directly).',
    '2. The window opens; closing it keeps the app in the tray so reminders still fire.',
    '3. Quit from the tray menu when you are done.',
    '',
    'Data lives on this machine (browser profile under %APPDATA%\\remindsync) and,',
    'encrypted, in the WebDAV folder you configure. Nothing is sent anywhere else.',
    '',
    'While the app is running, the same UI is also reachable in a browser at',
    'http://127.0.0.1:8791',
    '',
  ].join('\r\n'),
  'utf8',
);

// 4. Report size so the result is a known quantity.
async function directorySize(dir) {
  const { readdir } = await import('node:fs/promises');
  let total = 0;
  for (const entry of await readdir(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) total += await directorySize(full);
    else total += (await stat(full)).size;
  }
  return total;
}
const size = await directorySize(bundleDir);
process.stdout.write(`bundle: ${bundleDir}\n`);
process.stdout.write(`size: ${(size / 1024 / 1024).toFixed(1)} MB\n`);
process.stdout.write(`launcher: ${path.join(bundleDir, '启动 RemindSync.cmd')}\n`);

/**
 * Desktop launcher.
 *
 * Starts the Electron shell with the project root as its app directory.
 *
 * Two environment details are handled here rather than being left to the caller:
 *  - `ELECTRON_RUN_AS_NODE` is removed. When it is set (some toolchains and
 *    container runtimes set it globally), `electron.exe` behaves as plain Node
 *    and the app fails with "does not provide an export named 'BrowserWindow'"
 *    while reporting the *system* Node version — a confusing way to lose ten
 *    minutes.
 *  - the binary is resolved through the `electron` package, so this works no
 *    matter which shell or working directory invoked it.
 */

import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const projectRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

const electronPath = require('electron');
if (typeof electronPath !== 'string') {
  process.stderr.write('electron binary not found — run: npm install\n');
  process.exit(1);
}

const env = { ...process.env };
delete env.ELECTRON_RUN_AS_NODE;
delete env.ELECTRON_NO_ATTACH_CONSOLE;

const child = spawn(electronPath, [projectRoot, ...process.argv.slice(2)], {
  cwd: projectRoot,
  env,
  stdio: 'inherit',
  windowsHide: false,
});

child.on('exit', (code, signal) => {
  if (signal) process.stderr.write(`desktop: terminated by ${signal}\n`);
  process.exit(code ?? 0);
});

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => child.kill());
}

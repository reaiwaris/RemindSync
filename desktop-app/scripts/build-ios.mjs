/**
 * Prepare the iOS / iPadOS / macOS (Catalyst) project.
 *
 * What this does on **any** machine:
 *   1. builds the web client with the mobile Content-Security-Policy (the phone
 *      talks to WebDAV directly through Capacitor's native HTTP, so there is no
 *      local relay to allow-list),
 *   2. syncs assets and native plugins into `ios/`,
 *   3. re-wires the Xcode project (sources, Mac Catalyst support) via
 *      scripts/ios-wire-sources.py,
 *   4. regenerates the app icon and launch images.
 *
 * What it deliberately cannot do: compile. Xcode only runs on macOS, so the
 * build/run steps live in 使用说明.md and are the user's to perform on a Mac.
 *
 * Usage:
 *   node scripts/build-ios.mjs            # build web assets + sync + wire project
 *   node scripts/build-ios.mjs --icons    # also regenerate icon/splash artwork
 *   node scripts/build-ios.mjs --open     # also print the exact Xcode command
 */

import { spawn } from 'node:child_process';
import { existsSync } from 'node:fs';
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
const isWindows = process.platform === 'win32';

function run(command, commandArgs, options = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, commandArgs, {
      cwd: options.cwd ?? projectRoot,
      env: { ...process.env, ...(options.env ?? {}) },
      stdio: 'inherit',
      shell: isWindows,
    });
    child.on('error', reject);
    child.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`${command} exited with ${code}`))));
  });
}

const pythonCandidates = [
  process.env.RS_PYTHON,
  isWindows ? 'python' : 'python3',
  isWindows ? path.join(process.env.LOCALAPPDATA ?? '', 'Programs', 'Python', 'Python312', 'python.exe') : 'python3',
].filter(Boolean);
const python = pythonCandidates.find((candidate) => candidate === 'python' || candidate === 'python3' || existsSync(candidate));

/** Python tooling is a convenience here: never let it fail the whole preparation. */
async function tryPython(script, label) {
  if (!python) {
    process.stdout.write(`     python not found — ${label} skipped (see 使用说明.md)\n`);
    return false;
  }
  try {
    await run(python, [script]);
    return true;
  } catch {
    process.stdout.write(`     ${label} failed — continuing anyway (run it manually if needed)\n`);
    return false;
  }
}

process.stdout.write('1/4  building the web client for mobile (CSP allows direct drive access)\n');
await run('npm', ['run', 'build'], { env: { RS_TARGET: 'mobile' } });

process.stdout.write('\n2/4  syncing assets and plugins into ios/\n');
await run('npx', ['cap', 'sync', 'ios']);

process.stdout.write('\n3/4  wiring the SwiftUI sources into the Xcode project\n');
await tryPython('scripts/ios-wire-sources.py', 'project wiring');

if (args.get('icons')) {
  process.stdout.write('\n4/4  regenerating the app icon and launch images\n');
  await tryPython('scripts/make-ios-icons.py', 'icon generation');
} else {
  process.stdout.write('\n4/4  icons unchanged (pass --icons to regenerate)\n');
}

process.stdout.write('\niOS project prepared: ios/App/App.xcodeproj\n');
process.stdout.write('On a Mac:\n');
process.stdout.write('  open ios/App/App.xcodeproj        # then pick a simulator or a device and hit Run\n');
process.stdout.write('  # Mac app: choose "My Mac (Designed for iPad)" as the destination, or enable\n');
process.stdout.write('  #          Mac Catalyst in the target settings (already switched on in the project).\n');

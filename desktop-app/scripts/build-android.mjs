/**
 * One-command Android build.
 *
 *   1. builds the web client with the mobile Content-Security-Policy (the phone
 *      has no local relay, so it must be allowed to reach the WebDAV host and the
 *      user's AI endpoint directly),
 *   2. syncs assets + native plugins into the Android project,
 *   3. optionally runs Gradle to produce a debug APK.
 *
 * Usage:
 *   node scripts/build-android.mjs            # assets + plugin sync only
 *   node scripts/build-android.mjs --apk      # ... and build the debug APK
 *   node scripts/build-android.mjs --apk --release
 *
 * Gradle needs a JDK and the Android SDK. Both are discovered from the usual
 * environment variables; this machine's layout is used as a fallback so the
 * command works out of the box here.
 */

import { spawn } from 'node:child_process';
import { existsSync, readdirSync, statSync } from 'node:fs';
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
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
const androidDir = path.join(projectRoot, 'android');
/** All installable artifacts live here, one folder per platform. */
const packagesDir = path.join(projectRoot, '安装包', 'Android');
const isWindows = process.platform === 'win32';
const packageJson = JSON.parse(await readFile(path.join(projectRoot, 'package.json'), 'utf8'));

/** Keep the Android manifest version in step with the app version. */
async function syncAndroidVersion() {
  const gradlePath = path.join(androidDir, 'app', 'build.gradle');
  let text = await readFile(gradlePath, 'utf8');
  const [major = 1, minor = 0, patch = 0] = String(packageJson.version).split('.').map((part) => Number.parseInt(part, 10) || 0);
  const versionCode = major * 10000 + minor * 100 + patch;
  const next = text
    .replace(/versionCode\s+\d+/, `versionCode ${versionCode}`)
    .replace(/versionName\s+"[^"]*"/, `versionName "${packageJson.version}"`);
  if (next !== text) {
    await writeFile(gradlePath, next, 'utf8');
    process.stdout.write(`android version → ${packageJson.version} (code ${versionCode})\n`);
  }
}

function environment() {
  const env = { ...process.env };
  // See scripts/desktop.mjs — a globally exported ELECTRON_RUN_AS_NODE is
  // harmless here, but strip it so nested tooling behaves.
  delete env.ELECTRON_RUN_AS_NODE;

  /**
   * Capacitor 8's Android plugins request a Java 21 toolchain, so a JDK 17 (the
   * common default) fails deep inside Gradle with "Cannot find a Java
   * installation matching languageVersion=21". Pick the newest JDK we can find.
   */
  const javaCandidates = [
    env.RS_JAVA_HOME,
    'D:\\java\\jdk-21.0.2',
    'C:\\java\\jdk\\jdk-21',
    'C:\\java\\jdk\\jdk-21.0.2',
    'C:\\java\\jdk\\jdk-17.0.12',
    env.JAVA_HOME,
  ].filter(Boolean);
  const javaHome = javaCandidates.find(
    (candidate) => existsSync(path.join(candidate, 'bin', isWindows ? 'java.exe' : 'java')),
  );
  if (javaHome) env.JAVA_HOME = javaHome;
  if (javaHome && /jdk-17/.test(javaHome)) {
    process.stdout.write(
      'warning: only JDK 17 was found; Capacitor 8 plugins ask for Java 21 and the build may fail.\n' +
        '         install a JDK 21 and set RS_JAVA_HOME (see 使用说明.md).\n',
    );
  }
  const sdkCandidates = [
    env.ANDROID_HOME,
    env.ANDROID_SDK_ROOT,
    isWindows ? path.join(process.env.LOCALAPPDATA ?? '', 'Android', 'Sdk') : path.join(process.env.HOME ?? '', 'Android', 'Sdk'),
  ].filter(Boolean);
  const sdk = sdkCandidates.find((candidate) => candidate && existsSync(candidate));
  if (sdk) {
    env.ANDROID_HOME = sdk;
    env.ANDROID_SDK_ROOT = sdk;
  }

  /**
   * Gradle's caches run into gigabytes. The default location is on the system
   * drive, which on a small Windows install fills up and aborts the build with
   * an opaque "not enough space" while downloading an unrelated jar. Prefer the
   * project's own drive when it has room.
   */
  if (!env.GRADLE_USER_HOME) {
    const projectDrive = path.parse(projectRoot).root;
    const fallback = path.join(projectDrive, 'vibe_coding', '.gradle');
    env.GRADLE_USER_HOME = existsSync(path.dirname(fallback)) ? fallback : path.join(env.USERPROFILE ?? env.HOME ?? '.', '.gradle');
  }
  return env;
}

function run(command, commandArgs, options = {}) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, commandArgs, {
      cwd: options.cwd ?? projectRoot,
      env: options.env ?? environment(),
      stdio: 'inherit',
      shell: isWindows,
    });
    child.on('error', reject);
    child.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`${command} exited with ${code}`))));
  });
}

function findApk(dir) {
  const results = [];
  const walk = (current) => {
    for (const entry of readdirSync(current, { withFileTypes: true })) {
      const full = path.join(current, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith('.apk')) results.push({ path: full, size: statSync(full).size, mtime: statSync(full).mtimeMs });
    }
  };
  if (existsSync(dir)) walk(dir);
  return results.sort((a, b) => b.mtime - a.mtime)[0] ?? null;
}

const env = environment();
process.stdout.write(`JAVA_HOME=${env.JAVA_HOME ?? '(unset)'}\nANDROID_HOME=${env.ANDROID_HOME ?? '(unset)'}\n\n`);

process.stdout.write('1/3  building the web client for mobile (CSP allows direct drive access)\n');
await run('npm', ['run', 'build'], { env: { ...env, RS_TARGET: 'mobile' } });

process.stdout.write('\n2/3  syncing assets and plugins into android/\n');
await syncAndroidVersion();
await run('npx', ['cap', 'sync', 'android'], { env });
if (!args.get('apk')) {
  process.stdout.write('\nDone (assets synced). Re-run with --apk to produce an APK.\n');
  process.exit(0);
}

process.stdout.write(`\n3/3  building the ${args.get('release') ? 'release' : 'debug'} APK (first run downloads Gradle)\n`);
const gradleTask = args.get('release') ? 'assembleRelease' : 'assembleDebug';
await run(isWindows ? 'gradlew.bat' : './gradlew', [gradleTask, '--no-daemon', '--console=plain'], { cwd: androidDir, env });

const apk = findApk(path.join(androidDir, 'app', 'build', 'outputs', 'apk'));
if (apk) {
  // Copy into the shared packages folder so every platform's installer sits in
  // one place; Gradle's own output stays where Gradle put it.
  const target = path.join(packagesDir, `RemindSync-${packageJson.version}.apk`);
  await mkdir(packagesDir, { recursive: true });
  await copyFile(apk.path, target);
  process.stdout.write(`\nAPK: ${target}\n     ${(apk.size / 1024 / 1024).toFixed(1)} MB\n`);
  process.stdout.write('Install with: adb install -r "<path>"  (or copy it to the phone and tap it)\n');
} else {
  process.stdout.write('\nBuild finished but no APK was found — check the Gradle output above.\n');
}

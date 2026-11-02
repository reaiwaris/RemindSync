/**
 * Package index for every platform.
 *
 * Everything installable lives under `安装包/`, one folder per platform:
 *
 *   安装包/
 *     README.md            ← generated index (this script)
 *     Windows/             ← portable desktop bundles (scripts/package-desktop.mjs)
 *     Android/             ← APKs (scripts/build-android.mjs --apk)
 *     Web/                 ← optional static-host archive (this script --zip)
 *
 * Running this script:
 *   - creates the folders that are missing,
 *   - removes stale artifacts of *older* versions (same-version ones are kept so
 *     a rebuild cannot fail on a locked file),
 *   - optionally zips the web build and the desktop bundle for transfer,
 *   - rewrites README.md with what is actually present, its size, and how to
 *     install and rebuild it.
 *
 * Usage:
 *   node scripts/packages.mjs            # index + report
 *   node scripts/packages.mjs --zip      # ... and create transfer archives
 *   node scripts/packages.mjs --clean    # also drop artifacts of older versions
 */

import { spawn } from 'node:child_process';
import { existsSync, readdirSync, statSync } from 'node:fs';
import { copyFile, mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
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
const packagesDir = path.join(projectRoot, '安装包');
const packageJson = JSON.parse(await readFile(path.join(projectRoot, 'package.json'), 'utf8'));
const version = packageJson.version;
const isWindows = process.platform === 'win32';

/**
 * The Android app is a separate Flutter project with its own version number
 * (`app_flutter/pubspec.yaml`), so it can legitimately differ from the web /
 * desktop version above. Reading it keeps the index from claiming the APK is
 * the same build as the desktop bundle.
 */
const flutterPubspec = path.join(projectRoot, 'app_flutter', 'pubspec.yaml');
let flutterVersion = null;
try {
  const pubspec = await readFile(flutterPubspec, 'utf8');
  flutterVersion = pubspec.match(/^version:\s*(\S+)/m)?.[1] ?? null;
} catch {
  flutterVersion = null;
}
const androidVersion = flutterVersion ? flutterVersion.split('+')[0] : null;

const PLATFORMS = [
  {
    folder: 'Windows',
    label: 'Windows 桌面版',
    install: '解压后双击 `启动 RemindSync.cmd`（或直接运行 `RemindSync.exe`）。关闭窗口会留在托盘，提醒照常弹出。',
    build: 'npm run package',
    // Also matches the `-2`, `-3` … copies the packager falls back to when a
    // previous bundle is still locked by Windows.
    match: (name) => /^RemindSync-.*-win-x64(-\d+)?$/.test(name) || /^RemindSync-.*-win-x64(-\d+)?\.zip$/.test(name),
  },
  {
    folder: 'Android',
    label: androidVersion ? `Android 手机版（Flutter ${androidVersion}）` : 'Android 手机版',
    install: '把 APK 传到手机点开安装（需允许「安装未知应用」），或 `adb install -r <文件>`。首次打开请授予通知权限。',
    build: 'npm run android:apk',
    match: (name) => name.endsWith('.apk'),
  },
  {
    folder: 'macOS',
    label: 'macOS 桌面版',
    install: '需要 macOS 才能构建（本机为 Windows）。',
    build: '在 macOS 上运行 npm run desktop',
    match: (name) => name.endsWith('-mac') || name.endsWith('.dmg'),
  },
  {
    folder: 'iOS',
    label: 'iPhone / iPad 版',
    install: '需要 macOS + Xcode 才能构建（本机为 Windows）。',
    build: '在 macOS 上运行 npx cap add ios && npx cap sync ios',
    match: (name) => name.endsWith('.ipa'),
  },
];

function humanSize(bytes) {
  if (bytes > 1024 * 1024 * 1024) return `${(bytes / 1024 / 1024 / 1024).toFixed(1)} GB`;
  if (bytes > 1024 * 1024) return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  if (bytes > 1024) return `${(bytes / 1024).toFixed(0)} KB`;
  return `${bytes} B`;
}

function directorySize(dir) {
  let total = 0;
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    total += entry.isDirectory() ? directorySize(full) : statSync(full).size;
  }
  return total;
}

function formatTime(ms) {
  const date = new Date(ms);
  const pad = (n) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

/* ------------------------------------------------------------------ */
/* Collect                                                             */
/* ------------------------------------------------------------------ */

await mkdir(packagesDir, { recursive: true });

const report = [];
const removed = [];

for (const platform of PLATFORMS) {
  const dir = path.join(packagesDir, platform.folder);
  await mkdir(dir, { recursive: true });

  const entries = readdirSync(dir, { withFileTypes: true })
    .filter((entry) => platform.match(entry.name))
    .map((entry) => {
      const full = path.join(dir, entry.name);
      const stat = statSync(full);
      return {
        name: entry.name,
        path: full,
        isDirectory: entry.isDirectory(),
        size: entry.isDirectory() ? directorySize(full) : stat.size,
        mtime: stat.mtimeMs,
      };
    })
    // A directory left half-deleted by a Windows lock is not an artifact; hiding
    // it keeps the index honest about what can actually be installed.
    .filter((entry) => !entry.isDirectory || entry.size > 1024 * 1024)
    .sort((a, b) => b.mtime - a.mtime);

  // Older versions are noise once a newer build exists.
  if (args.get('clean') && entries.length > 1) {
    for (const entry of entries.slice(1)) {
      try {
        await rm(entry.path, { recursive: true, force: true });
        removed.push(`${platform.folder}/${entry.name}`);
      } catch (error) {
        // A running app locks its own executable; leave it and say so.
        removed.push(`${platform.folder}/${entry.name} (跳过：${error.code ?? 'locked'})`);
      }
    }
  }

  report.push({ platform, dir, entries, latest: entries[0] ?? null });
}

/* ------------------------------------------------------------------ */
/* Web archive (optional)                                              */
/* ------------------------------------------------------------------ */

const webDir = path.join(packagesDir, 'Web');
await mkdir(webDir, { recursive: true });
const distIndex = path.join(projectRoot, 'dist', 'index.html');
if (existsSync(distIndex)) {
  const stamp = formatTime(statSync(distIndex).mtimeMs);
  await writeFile(
    path.join(webDir, 'README.txt'),
    [
      `RemindSync ${version} — Web 版`,
      '',
      'Web 版不是"安装包"：它是静态文件（dist/），需要一个能同时转发 WebDAV 的本地中继来运行：',
      '',
      '    npm run build && npm run start      → 打开 http://127.0.0.1:8787',
      '',
      `当前 dist/ 构建时间：${stamp}`,
      '用 --zip 参数可以把 dist/ 打成压缩包，方便托管到任意静态服务器（注意：浏览器直连网盘会被 CORS 拦住，',
      '所以远程托管时需要自己解决跨域，或者改用桌面版 / 手机版）。',
      '',
    ].join('\r\n'),
    'utf8',
  );
}

if (args.get('zip')) {
  /**
   * Build the archive next to the target and only replace the old one on
   * success. Compressing a running app's bundle fails on Windows (the executable
   * is locked), and deleting the previous archive first would leave the user with
   * none at all.
   */
  const archive = async (source, target) => {
    // The staging file must still end in .zip: Compress-Archive picks the format
    // from the extension and refuses anything else.
    const staging = target.replace(/\.zip$/, '.partial.zip');
    if (existsSync(staging)) await rm(staging, { force: true });
    try {
      await new Promise((resolve, reject) => {
        const command = isWindows ? 'powershell' : 'zip';
        const commandArgs = isWindows
          ? ['-NoProfile', '-Command', `Compress-Archive -LiteralPath '${source}' -DestinationPath '${staging}' -Force`]
          : ['-r', '-q', staging, path.basename(source)];
        const child = spawn(command, commandArgs, { cwd: isWindows ? undefined : path.dirname(source), stdio: 'inherit' });
        child.on('error', reject);
        child.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`${command} exited with ${code}`))));
      });
      if (existsSync(target)) await rm(target, { force: true });
      await rename(staging, target);
      return true;
    } catch (error) {
      await rm(staging, { force: true }).catch(() => undefined);
      process.stdout.write(
        `  could not archive ${path.basename(source)} (${error.code ?? error.message}).\n` +
          '  A running app locks its own files — quit it first (tray → 退出), then re-run.\n',
      );
      return false;
    }
  };

  const distDir = path.join(projectRoot, 'dist');
  if (existsSync(distDir)) {
    const target = path.join(webDir, `RemindSync-${version}-web.zip`);
    process.stdout.write(`zipping the web build → ${target}\n`);
    await archive(distDir, target);
  }

  for (const entry of report) {
    if (entry.platform.folder !== 'Windows' || !entry.latest?.isDirectory) continue;
    const target = path.join(entry.dir, `${entry.latest.name}.zip`);
    process.stdout.write(`zipping ${entry.latest.name} (~370 MB, this takes a moment)\n`);
    await archive(entry.latest.path, target);
  }
}

/**
 * Legacy `release/` folder.
 *
 * Artifacts used to be written there; Windows sometimes keeps the search indexer
 * holding a lock on a freshly written bundle, so the attempt is repeated on every
 * run instead of failing the script.
 */
const legacyDir = path.join(projectRoot, 'release');
let legacyNote = null;
if (existsSync(legacyDir)) {
  const leftovers = readdirSync(legacyDir);
  try {
    await rm(legacyDir, { recursive: true, force: true });
    legacyNote = `已删除旧的 release/ 目录（${leftovers.join(', ')}）`;
  } catch (error) {
    legacyNote = `旧的 release/ 目录暂时删不掉（${error.code ?? 'locked'}：Windows 仍在索引其中的文件）。重启电脑后重新运行 npm run packages 即可清理。`;
  }
}

/* ------------------------------------------------------------------ */
/* Report                                                              */
/* ------------------------------------------------------------------ */

// Re-read so the archive we just wrote shows up.
const rows = [];
for (const entry of report) {
  const files = readdirSync(entry.dir, { withFileTypes: true })
    .filter((item) => entry.platform.match(item.name) || item.name.endsWith('.zip'))
    .map((item) => {
      const full = path.join(entry.dir, item.name);
      const stat = statSync(full);
      return {
        name: item.name,
        size: item.isDirectory() ? directorySize(full) : stat.size,
        mtime: stat.mtimeMs,
        isDirectory: item.isDirectory(),
      };
    })
    .filter((file) => !file.isDirectory || file.size > 1024 * 1024)
    .sort((a, b) => b.mtime - a.mtime);

  /**
   * Windows can keep a bundle locked, so the packager writes `-2`, `-3` … copies
   * next to the original. Only the newest build is an artifact; the rest are
   * leftovers and listing them would just invite the user to install last week's
   * build.
   */
  const newestDirectory = files.find((file) => file.isDirectory);
  const listed = files.filter((file) => !file.isDirectory || file === newestDirectory);
  rows.push({ platform: entry.platform, files: listed });
}

const webFiles = readdirSync(webDir, { withFileTypes: true }).map((item) => {
  const full = path.join(webDir, item.name);
  return { name: item.name, size: item.isDirectory() ? directorySize(full) : statSync(full).size };
});

const lines = [
  `# RemindSync ${version} — 安装包`,
  '',
  '所有端的安装包都放在这个目录下，一端的产物一个子目录。这个文件由 `node scripts/packages.mjs` 自动生成。',
  '',
  '| 端 | 文件 | 大小 | 生成时间 |',
  '| --- | --- | --- | --- |',
];

for (const row of rows) {
  if (row.files.length === 0) {
    lines.push(`| ${row.platform.label} | _（尚未构建）_ | — | — |`);
    continue;
  }
  for (const file of row.files) {
    const isArchiveZip = file.name.endsWith('.zip');
    const name = isArchiveZip ? `${file.name}（压缩包，便于传输）` : file.name;
    lines.push(`| ${row.platform.label} | \`${name}\` | ${humanSize(file.size)} | ${formatTime(file.mtime)} |`);
  }
}

if (webFiles.length > 0) {
  for (const file of webFiles) {
    lines.push(`| Web 版 | \`Web/${file.name}\` | ${humanSize(file.size)} | — |`);
  }
}

lines.push('', '## 怎么安装', '');
for (const row of rows) {
  lines.push(`### ${row.platform.label}`, '', row.platform.install, '', `重新构建：\`${row.platform.build}\``, '');
}

if (removed.length > 0) {
  lines.push('## 本次清理', '', ...removed.map((item) => `- ${item}`), '');
}

if (legacyNote) {
  lines.push('## 遗留目录', '', `- ${legacyNote}`, '');
}

const notes = [
  '## 说明',
  '',
  `- 桌面版 / Web 版版本号来自 package.json：**${version}**。改了版本号再构建，旧文件不会被自动删除（除非用 \`--clean\`），方便回退。`,
  androidVersion
    ? `- Android 版是独立的 Flutter 工程（\`app_flutter/\`），版本号来自它的 pubspec.yaml：**${androidVersion}**，与桌面版各自演进。`
    : null,
  '- 手机版与电脑版填**同一个同步密钥 + 相同的 WebDAV 地址/账号/同步目录**，数据会自动同步到一起。',
  '',
  '### Windows 便携版的几个注意点',
  '',
  '- 免安装：整个目录一起复制即可运行，删除目录即卸载。',
  '- 替换正在运行的桌面版之前先在托盘里退出它，否则 Windows 会锁住 `RemindSync.exe`（占用时安装包脚本会改写到 `-2`、`-3` 副本）。',
  '- 上表里如果只有目录、没有 `RemindSync-*.zip`：多半是桌面版正在运行，Electron 锁着 `*.pak` / `icudtl.dat`，压缩会失败；有时也是 Windows 的搜索索引器还捏着刚写完的文件。退出托盘里的应用，等一两分钟再运行 `npm run packages -- --zip` 即可补上。',
  '',
].filter((line) => line !== null);
lines.push(...notes);

const readme = path.join(packagesDir, 'README.md');
await writeFile(readme, lines.join('\n'), 'utf8');

process.stdout.write(`\n${packagesDir}\n`);
for (const row of rows) {
  const summary = row.files.length === 0 ? '（尚未构建）' : row.files.map((file) => `${file.name} · ${humanSize(file.size)}`).join('\n    ');
  process.stdout.write(`  ${row.platform.folder}/\n    ${summary}\n`);
}
if (webFiles.length > 0) process.stdout.write(`  Web/\n    ${webFiles.map((file) => file.name).join(', ')}\n`);
process.stdout.write(`\nindex written: ${readme}\n`);
if (removed.length > 0) process.stdout.write(`cleaned: ${removed.join(', ')}\n`);
if (legacyNote) process.stdout.write(`${legacyNote}\n`);

/**
 * Stamp the app icon and version information into the desktop executable.
 *
 * The portable build is `electron.exe` under a new name, and on Windows the icon
 * shown by Explorer, the taskbar and Alt-Tab is **compiled into the PE
 * resources** — renaming the file changes nothing. This script rewrites those
 * resources with `resedit`, a pure-JavaScript PE editor, so no native build
 * tooling (or GitHub download) is involved.
 *
 * Usage: node scripts/stamp-exe.mjs <path-to-exe> [--ico <path>]
 */

import { existsSync } from 'node:fs';
import { readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Data, NtExecutable, NtExecutableResource, Resource, version } from 'resedit';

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
// First positional argument is the executable; everything else is a flag.
const positional = process.argv.slice(2).filter((token) => !token.startsWith('--'));
const exePath = path.resolve(positional[0] ?? '');
const icoPath = path.resolve(args.get('ico') ?? path.join(projectRoot, 'assets', 'icons', 'app.ico'));
const packageJson = JSON.parse(await readFile(path.join(projectRoot, 'package.json'), 'utf8'));

if (!exePath || !existsSync(exePath)) {
  process.stderr.write(`executable not found: ${exePath || '(none given)'}\n`);
  process.exit(1);
}
if (!existsSync(icoPath)) {
  process.stderr.write(`icon not found: ${icoPath} — run: python scripts/make-ico.py\n`);
  process.exit(1);
}
if (process.platform !== 'win32') {
  process.stdout.write('not Windows: PE resources are left alone\n');
  process.exit(0);
}

const executable = NtExecutable.from(await readFile(exePath), { ignoreCert: true });
const resources = NtExecutableResource.from(executable);

/* ------------------------------------------------------------------ */
/* Icon                                                                */
/* ------------------------------------------------------------------ */

const iconFile = Data.IconFile.from(await readFile(icoPath));
// Icon group 1, language 1033 (en-US): Electron's own group lives there, so this
// replaces it rather than adding a second group Windows would ignore.
Resource.IconGroupEntry.replaceIconsForResource(
  resources.entries,
  1,
  1033,
  iconFile.icons.map((icon) => icon.data),
);
const iconCount = iconFile.icons.length;

/* ------------------------------------------------------------------ */
/* Version information                                                 */
/* ------------------------------------------------------------------ */

const [major = 1, minor = 0, patch = 0] = String(packageJson.version).split('.').map((part) => Number.parseInt(part, 10) || 0);
const strings = {
  CompanyName: 'RemindSync',
  FileDescription: 'RemindSync — encrypted reminders synced through your own drive',
  FileVersion: `${major}.${minor}.${patch}.0`,
  InternalName: 'RemindSync',
  LegalCopyright: 'RemindSync',
  OriginalFilename: path.basename(exePath),
  ProductName: 'RemindSync',
  ProductVersion: `${major}.${minor}.${patch}.0`,
};

/**
 * Update the version block in place when Electron already shipped one (it does),
 * otherwise create it. The block is not removed first: `removeAll` is not part of
 * the library's API, and rewriting the strings keeps every existing language and
 * the fixed version fields intact.
 */
const existing = Resource.VersionInfo.fromEntries(resources.entries);
if (existing.length > 0) {
  const info = existing[0];
  const languages = info.getAllLanguagesForStringValues();
  info.setStringValues(languages[0] ?? { lang: 1033, codepage: 1200 }, strings);
  info.setFileVersion(major, minor, patch, 0);
  info.setProductVersion(major, minor, patch, 0);
  info.outputToResourceEntries(resources.entries);
} else {
  const info = Resource.VersionInfo.createEmpty();
  info.setStringValues({ lang: 1033, codepage: 1200 }, strings);
  info.setFileVersion(major, minor, patch, 0);
  info.setProductVersion(major, minor, patch, 0);
  info.outputToResourceEntries(resources.entries);
}

resources.outputResource(executable);
await writeFile(exePath, Buffer.from(executable.generate()));

process.stdout.write(`stamped ${path.basename(exePath)}\n`);
process.stdout.write(`  icon: ${iconCount} size(s) from ${path.basename(icoPath)}\n`);
process.stdout.write(`  version: ${strings.FileVersion} (resedit ${version})\n`);

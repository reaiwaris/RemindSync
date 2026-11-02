/**
 * Render every platform's app icon from one SVG source.
 *
 * Different platforms want genuinely different artwork, so the same source is
 * rendered into four variants rather than resized blindly:
 *
 *   rounded — the source as drawn (rounded square). Web/PWA/Windows, Android's
 *             legacy launcher icon.
 *   square  — full bleed, no rounded corners: **iOS rejects icons with alpha**
 *             and applies its own mask, and Android's adaptive background must
 *             fill the whole canvas.
 *   circle  — fully round, for Android's round launcher icon.
 *   mark    — the glyph alone on transparency: Android adaptive foreground,
 *             notification badges (monochrome by requirement).
 *
 * Rendering goes through headless Chrome rather than a rasteriser library: it is
 * already on the machine (Electron and the browser checks use it), it handles
 * the SVG exactly as the app will, and it can produce a transparent background
 * with `--default-background-color=00000000`.
 *
 * Usage:
 *   node scripts/make-icons.mjs                       # uses assets/app-icon.svg
 *   node scripts/make-icons.mjs --svg "D:\下载\app-icon.svg"
 *   node scripts/make-icons.mjs --preview             # also write preview PNGs
 */

import { spawn, spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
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
const svgPath = path.resolve(args.get('svg') ?? path.join(projectRoot, 'assets', 'app-icon.svg'));
const outRoot = path.join(projectRoot, 'assets', 'icons');
const androidRes = path.join(projectRoot, 'android', 'app', 'src', 'main', 'res');
const iosAssets = path.join(projectRoot, 'ios', 'App', 'App', 'Assets.xcassets');
const publicIcons = path.join(projectRoot, 'public', 'icons');

if (!existsSync(svgPath)) {
  process.stderr.write(`icon source not found: ${svgPath}\n`);
  process.exit(1);
}

/* ------------------------------------------------------------------ */
/* Browser                                                             */
/* ------------------------------------------------------------------ */

function findBrowser() {
  const candidates = [
    process.env.RS_BROWSER,
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe',
    'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
  ].filter(Boolean);
  const found = candidates.find((candidate) => existsSync(candidate));
  if (found) return found;
  // Fall back to whatever the shell knows about.
  const probe = spawnSync(process.platform === 'win32' ? 'where' : 'which', ['chrome'], { encoding: 'utf8' });
  const line = probe.stdout?.split(/\r?\n/).find(Boolean);
  if (line && existsSync(line)) return line;
  throw new Error('no Chrome/Edge found — set RS_BROWSER to its executable');
}

const browser = findBrowser();

/* ------------------------------------------------------------------ */
/* Variants                                                            */
/* ------------------------------------------------------------------ */

const source = await readFile(svgPath, 'utf8');
const background = /fill="(#[0-9A-Fa-f]{3,8})"/.exec(source)?.[1] ?? '#2B2B2B';
const cornerRadius = Number(/rx="(\d+(?:\.\d+)?)"/.exec(source)?.[1] ?? 0);
const viewBox = /viewBox="([^"]+)"/.exec(source)?.[1] ?? '0 0 144 144';
const size = Number(viewBox.split(/\s+/)[2] ?? 144);

/**
 * A square viewBox centred on the glyph rather than on the artwork.
 *
 * Derived from the path's own bounding box: the source reserves a margin for the
 * rounded square, so centring the full canvas in a splash screen pushes the check
 * visibly up and to the right. Read from the numbers in the SVG and fall back to
 * the whole canvas if the path cannot be measured.
 */
function glyphFrameFor(svg) {
  const numbers = [...svg.matchAll(/-?\d+(?:\.\d+)?/g)].map((match) => Number(match[0]));
  if (numbers.length < 4) return viewBox;
  // Path data starts after the rect; take the coordinates from the <path> only.
  const pathMatch = /<path[^>]*d="([^"]+)"/.exec(svg);
  if (!pathMatch) return viewBox;
  const coords = [...pathMatch[1].matchAll(/-?\d+(?:\.\d+)?/g)].map((match) => Number(match[0]));
  if (coords.length < 4) return viewBox;
  const xs = coords.filter((_, index) => index % 2 === 0);
  const ys = coords.filter((_, index) => index % 2 === 1);
  const minX = Math.min(...xs);
  const maxX = Math.max(...xs);
  const minY = Math.min(...ys);
  const maxY = Math.max(...ys);
  // Square frame with 12% breathing room around the glyph.
  const span = Math.max(maxX - minX, maxY - minY) * 1.24;
  const centreX = (minX + maxX) / 2;
  const centreY = (minY + maxY) / 2;
  return `${(centreX - span / 2).toFixed(1)} ${(centreY - span / 2).toFixed(1)} ${span.toFixed(1)} ${span.toFixed(1)}`;
}

const glyphFrame = glyphFrameFor(source);

/** Variant name -> SVG markup. */
const variants = {
  // The source as drawn.
  rounded: source,
  // No corner radius: the platform masks it (iOS) or fills the canvas (adaptive).
  square: cornerRadius > 0 ? source.replace(/rx="\d+(?:\.\d+)?"/, 'rx="0"') : source,
  // Fully round.
  circle: cornerRadius > 0 ? source.replace(/rx="\d+(?:\.\d+)?"/, `rx="${size / 2}"`) : source,
  // Glyph only, transparent background. Opacity is forced to 1: a notification
  // badge is tinted by the system and must be solid white.
  mark: source.replace(/<rect\b[^>]*\/>/, '').replace(/fill-opacity="0\.\d+"/g, 'fill-opacity="1"'),
};

function htmlFor(variant, dimension, insetRatio = 0) {  const body = variants[variant];
  const inset = insetRatio > 0 ? dimension * insetRatio : 0;
  const inner = dimension - inset * 2;
  return `<!doctype html>
<html><head><meta charset="utf-8"><style>
  html, body { margin: 0; padding: 0; background: transparent; }
  body { width: ${dimension}px; height: ${dimension}px; overflow: hidden; }
  .frame { width: ${dimension}px; height: ${dimension}px; display: flex; align-items: center; justify-content: center; }
  svg { width: ${inner}px; height: ${inner}px; display: block; }
</style></head>
<body><div class="frame">${body}</div></body></html>`;
}

/* ------------------------------------------------------------------ */
/* Rendering                                                           */
/* ------------------------------------------------------------------ */

const tmp = path.join(os.tmpdir(), `remindsync-icons-${Date.now()}`);
await mkdir(tmp, { recursive: true });

let rendered = 0;

/**
 * Render one PNG.
 *
 * `transparent` defaults to true: a rounded-square icon must have transparent
 * corners, and Chrome would otherwise paint them white. The Apple icon and the
 * splash screens pass false, because both must be **opaque** — the App Store
 * rejects a marketing icon that carries an alpha channel at all, even if every
 * pixel in it is opaque.
 */
async function render(variant, dimension, target, { transparent = true, insetRatio = 0 } = {}) {
  const page = path.join(tmp, `${variant}-${dimension}-${rendered}.html`);
  await writeFile(page, htmlFor(variant, dimension, insetRatio), 'utf8');
  await mkdir(path.dirname(target), { recursive: true });

  const flags = [
    '--headless=new',
    `--screenshot=${target}`,
    `--window-size=${dimension},${dimension}`,
    '--hide-scrollbars',
    '--force-device-scale-factor=1',
    '--no-first-run',
    '--no-default-browser-check',
    '--disable-gpu',
    '--disable-lcd-text',
  ];
  if (transparent) flags.push('--default-background-color=00000000');
  flags.push(`file:///${page.replace(/\\/g, '/')}`);

  await new Promise((resolve, reject) => {
    const child = spawn(browser, flags, { stdio: 'ignore', windowsHide: true });
    child.on('error', reject);
    child.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`browser exited with ${code}`))));
  });
  rendered += 1;
}

/* ------------------------------------------------------------------ */
/* Outputs                                                             */
/* ------------------------------------------------------------------ */

// 1. Web / PWA / Electron
await render('rounded', 192, path.join(publicIcons, 'icon-192.png'));
await render('rounded', 512, path.join(publicIcons, 'icon-512.png'));
// Maskable icons are cropped by the launcher, so the artwork is inset and the
// background must reach the edges.
await render('square', 512, path.join(publicIcons, 'icon-maskable-512.png'));
// Monochrome badge for notifications (Android tints it, so keep it transparent).
await render('mark', 96, path.join(publicIcons, 'badge.png'));
await writeFile(path.join(publicIcons, 'icon.svg'), source, 'utf8');
// Windows/Electron taskbar and tray want a small square icon too.
await render('rounded', 256, path.join(outRoot, 'icon-256.png'));

// 2. Android
const densities = { mdpi: 48, hdpi: 72, xhdpi: 96, xxhdpi: 144, xxxhdpi: 192 };
if (existsSync(androidRes)) {
  for (const [density, dimension] of Object.entries(densities)) {
    const dir = path.join(androidRes, `mipmap-${density}`);
    await render('rounded', dimension, path.join(dir, 'ic_launcher.png'));
    await render('circle', dimension, path.join(dir, 'ic_launcher_round.png'));
    // Adaptive foreground: the glyph within the 66% safe zone, transparent around.
    await render('mark', dimension, path.join(dir, 'ic_launcher_foreground.png'), {
      insetRatio: 0.17,
    });
  }
  await writeFile(
    path.join(androidRes, 'values', 'ic_launcher_background.xml'),
    `<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="ic_launcher_background">${background}</color>\n</resources>\n`,
    'utf8',
  );

  // Splash screens: flat background with the mark centred.
  const { readdir } = await import('node:fs/promises');
  for (const folder of await readdir(androidRes)) {
    if (!folder.startsWith('drawable')) continue;
    const target = path.join(androidRes, folder, 'splash.png');
    if (!existsSync(target)) continue;
    const png = await readPngSize(target);
    if (!png) continue;
    await writeFile(target, await splashPng(png.width, png.height, background));
  }
}

// 3. iOS — full bleed and opaque, because the platform masks the corners and the
//    App Store rejects an alpha channel on the marketing icon.
if (existsSync(iosAssets)) {
  const iconSet = path.join(iosAssets, 'AppIcon.appiconset');
  await render('square', 1024, path.join(iconSet, 'AppIcon-512@2x.png'), { transparent: false });
  await writeFile(
    path.join(iconSet, 'Contents.json'),
    `${JSON.stringify(
      {
        images: [{ filename: 'AppIcon-512@2x.png', idiom: 'universal', platform: 'ios', size: '1024x1024' }],
        info: { author: 'xcode', version: 1 },
      },
      null,
      2,
    )}\n`,
    'utf8',
  );

  const splashSet = path.join(iosAssets, 'Splash.imageset');
  if (existsSync(splashSet)) {
    const { readdir } = await import('node:fs/promises');
    for (const file of await readdir(splashSet)) {
      if (!file.endsWith('.png')) continue;
      const target = path.join(splashSet, file);
      const png = await readPngSize(target);
      if (!png) continue;
      await writeFile(target, await splashPng(png.width, png.height, background));
    }
  }
}

/* ------------------------------------------------------------------ */
/* Helpers for splash screens                                          */
/* ------------------------------------------------------------------ */

/** Minimal PNG header reader — avoids pulling in an image library. */
async function readPngSize(file) {
  try {
    const buffer = await readFile(file);
    if (buffer.length < 24 || buffer.readUInt32BE(0) !== 0x89504e47) return null;
    return { width: buffer.readUInt32BE(16), height: buffer.readUInt32BE(20) };
  } catch {
    return null;
  }
}

/**
 * Splash = platform background colour + centred mark, rendered through the same
 * browser so the proportions match the icons.
 *
 * The glyph is off-centre inside the source viewBox (the artwork reserves room
 * for the rounded square), so the mark is re-framed with a viewBox centred on
 * the check itself — otherwise a "centred" splash looks visibly high and left.
 */
async function splashPng(width, height, colour) {
  const mark = Math.max(120, Math.round(Math.min(width, height) * 0.34));
  const framed = variants.mark.replace(/viewBox="[^"]*"/, `viewBox="${glyphFrame}"`);
  const page = path.join(tmp, `splash-${width}x${height}.html`);
  await writeFile(
    page,
    `<!doctype html><html><head><meta charset="utf-8"><style>
      html, body { margin: 0; background: ${colour}; }
      .frame { width: ${width}px; height: ${height}px; display: flex; align-items: center; justify-content: center; }
      svg { width: ${mark}px; height: ${mark}px; display: block; }
    </style></head><body><div class="frame">${framed}</div></body></html>`,
    'utf8',
  );
  const target = path.join(tmp, `splash-out-${width}x${height}.png`);
  await new Promise((resolve, reject) => {
    const child = spawn(
      browser,
      [
        '--headless=new',
        `--screenshot=${target}`,
        `--window-size=${width},${height}`,
        '--hide-scrollbars',
        '--force-device-scale-factor=1',
        '--no-first-run',
        '--disable-gpu',
        `file:///${page.replace(/\\/g, '/')}`,
      ],
      { stdio: 'ignore', windowsHide: true },
    );
    child.on('error', reject);
    child.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`browser exited with ${code}`))));
  });
  rendered += 1;
  return readFile(target);
}

if (args.get('preview')) {
  await render('rounded', 576, path.join(outRoot, 'preview-rounded-576.png'));
  await render('square', 576, path.join(outRoot, 'preview-square-576.png'));
  await render('circle', 576, path.join(outRoot, 'preview-circle-576.png'));
  await render('mark', 576, path.join(outRoot, 'preview-mark-576.png'));
}

await rm(tmp, { recursive: true, force: true });

process.stdout.write(`source: ${svgPath}\n`);
process.stdout.write(`background: ${background}, corner radius: ${cornerRadius}/${size}\n`);
process.stdout.write(`rendered ${rendered} image(s)\n`);
process.stdout.write(`  web/PWA     public/icons/  (192, 512, maskable, badge, svg)\n`);
process.stdout.write(`  android     android/.../mipmap-*  (launcher, round, adaptive foreground)\n`);
process.stdout.write(`  ios         ios/App/App/Assets.xcassets/AppIcon.appiconset  (1024, opaque)\n`);

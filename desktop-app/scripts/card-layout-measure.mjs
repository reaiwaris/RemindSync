/**
 * 日历右栏卡片的**真实布局**测量（headless Chrome + 构建出来的 app.css）。
 *
 * 为什么要有这个脚本：jsdom 没有布局引擎，`scrollWidth <= clientWidth` 永远是
 * 0 <= 0，渲染测试只能守住「结构 / CSS 契约」。用户报的那个问题是**视觉**的
 * ——长标题把卡片撑高、勾选框被裁掉——只有真的排版一次才能确认。
 *
 * 做法：读 dist 里构建好的 CSS，按 CalendarView 的真实结构（app / content /
 * workspace[data-view=calendar] / cal--split / cal__side / tasklist / task）
 * 拼一页，用 Chrome 的 DevTools 协议在 1024 / 1280 / 1440 三个窗口宽度下测量
 * 每张卡片：有没有横向溢出、卡片高度是否被裁、标题是不是单行省略、勾选框是否
 * 完整落在卡片里、元信息主信息是否完整显示、次级信息是否被裁而不是溢出。
 *
 * 用法：
 *   node scripts/card-layout-measure.mjs                 # 先 npm run build
 *   node scripts/card-layout-measure.mjs --viewport 1024,1280,1440
 */

import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { mkdtemp, readdir, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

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
const VIEWPORTS = String(args.get('viewport') ?? '1024,1280,1440')
  .split(',')
  .map((part) => Number(part.trim()))
  .filter((value) => Number.isFinite(value) && value > 0);
const PORT = Number(args.get('port') ?? 9334);
const HTTP_PORT = Number(args.get('http-port') ?? 4198);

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
/* 一页「日历右栏」，结构与 CalendarSearchViews.tsx / TaskCard.tsx 一致  */
/* ------------------------------------------------------------------ */

const LONG_TITLE = '把季度复盘、预算核对、以及下个月的排期全部整理成一份可以发给所有人的总结报告';

function card() {
  return `
    <div class="task" data-priority="high" data-done="false" data-selected="false" data-leaving="false" role="button" tabindex="0">
      <span class="task__priority" aria-hidden></span>
      <div class="task__body">
        <div class="task__title"><span>${LONG_TITLE}</span></div>
        <div class="task__meta">
          <span class="task__meta__primary">
            <svg width="14" height="14" aria-hidden></svg>逾期 · 12:30 · 每天
          </span>
          <span class="task__meta__more">
            <span>工作清单</span>
            <span class="tag"><svg width="11" height="11" aria-hidden></svg>工作</span>
            <span class="tag"><svg width="11" height="11" aria-hidden></svg>季度</span>
            <span><svg width="14" height="14" aria-hidden></svg>2</span>
            <span><svg width="14" height="14" aria-hidden></svg>1/2 个子任务</span>
          </span>
        </div>
      </div>
      <div class="task__actions">
        <button type="button" class="task__action" aria-label="edit"><svg width="16" height="16" aria-hidden></svg></button>
        <button type="button" class="task__action task__action--danger" aria-label="delete"><svg width="16" height="16" aria-hidden></svg></button>
      </div>
      <button type="button" class="task__check" data-checked="false" aria-label="complete"><svg width="16" height="16" aria-hidden></svg></button>
    </div>
  `;
}

function harnessHtml(cssHref) {
  return `<!doctype html>
<html lang="zh-Hans"><head><meta charset="utf-8">
<link rel="stylesheet" href="${cssHref}">
<style>body{margin:0}</style>
</head><body>
<div class="app">
  <aside class="sidebar"></aside>
  <main class="main">
    <div class="content content--wide">
      <div class="workspace" data-view="calendar" data-split="false">
        <div class="content__inner">
          <div class="cal cal--split">
            <div class="cal__main"></div>
            <aside class="cal__side">
              <div class="cal__sidehead">
                <div class="stack"><span class="cal__sidedate">11月6日</span></div>
              </div>
              <div class="tasklist">${card(0)}${card(1)}${card(2)}</div>
            </aside>
          </div>
        </div>
      </div>
    </div>
  </main>
</div>
</body></html>`;
}

/* ------------------------------------------------------------------ */
/* 极简 CDP 客户端（和 scripts/browser-check.mjs 同一套协议）            */
/* ------------------------------------------------------------------ */

class Cdp {
  #socket;
  #id = 0;
  #pending = new Map();
  #sessionId = null;

  static async attach(url) {
    const cdp = new Cdp();
    cdp.#socket = new WebSocket(url);
    await new Promise((resolve, reject) => {
      cdp.#socket.addEventListener('open', resolve, { once: true });
      cdp.#socket.addEventListener('error', () => reject(new Error('cdp socket failed')), { once: true });
    });
    cdp.#socket.addEventListener('message', (event) => {
      const message = JSON.parse(event.data);
      if (!message.id || !cdp.#pending.has(message.id)) return;
      const { resolve, reject } = cdp.#pending.get(message.id);
      cdp.#pending.delete(message.id);
      if (message.error) reject(new Error(`${message.error.message} ${JSON.stringify(message.error.data ?? '')}`));
      else resolve(message.result);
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

  async eval(expression) {
    const result = await this.send('Runtime.evaluate', {
      expression: `(async () => { ${expression} })()`,
      awaitPromise: true,
      returnByValue: true,
    });
    if (result.exceptionDetails) {
      throw new Error(`page exception: ${result.exceptionDetails.exception?.description ?? result.exceptionDetails.text}`);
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

const cssFile = (await readdir(path.join(ROOT, 'dist', 'assets'))).find((file) => file.endsWith('.css'));
if (!cssFile) throw new Error('dist/assets/*.css not found — run npm run build first');
const css = await readFile(path.join(ROOT, 'dist', 'assets', cssFile), 'utf8');

const server = createServer((request, response) => {
  const url = (request.url ?? '/').split('?')[0];
  if (url === '/harness.html') {
    response.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
    response.end(harnessHtml(`/css/${cssFile}`));
    return;
  }
  if (url === `/css/${cssFile}`) {
    response.writeHead(200, { 'content-type': 'text/css; charset=utf-8' });
    response.end(css);
    return;
  }
  response.writeHead(404);
  response.end('not found');
});
await new Promise((resolve) => server.listen(HTTP_PORT, '127.0.0.1', resolve));
const PAGE_URL = `http://127.0.0.1:${HTTP_PORT}/harness.html`;

const browserPath = await findBrowser();
const profileDir = await mkdtemp(path.join(tmpdir(), 'remindsync-layout-'));
const browser = spawn(
  browserPath,
  [
    '--headless=new',
    `--remote-debugging-port=${PORT}`,
    `--user-data-dir=${profileDir}`,
    '--no-first-run',
    '--no-default-browser-check',
    '--disable-gpu',
    `--window-size=${VIEWPORTS[0]},900`,
    'about:blank',
  ],
  { stdio: 'ignore', windowsHide: true },
);

const MEASURE = `
  const rows = [];
  const side = document.querySelector('.cal__side');
  for (const card of document.querySelectorAll('.cal__side .task')) {
    const rect = card.getBoundingClientRect();
    const title = card.querySelector('.task__title > span');
    const meta = card.querySelector('.task__meta');
    const primary = card.querySelector('.task__meta__primary');
    const more = card.querySelector('.task__meta__more');
    const check = card.querySelector('.task__check');
    const checkRect = check.getBoundingClientRect();
    const titleStyle = getComputedStyle(title);
    const lineHeight = parseFloat(titleStyle.lineHeight) || 0;
    const sideStyle = getComputedStyle(side);
    rows.push({
      viewport: window.innerWidth,
      sideWidth: Math.round(side.getBoundingClientRect().width),
      sidePadding: sideStyle.paddingLeft,
      cardWidth: Math.round(rect.width),
      cardHeight: Math.round(rect.height),
      horizontalOverflow: card.scrollWidth > card.clientWidth + 1,
      verticalClip: card.scrollHeight > card.clientHeight + 1,
      titleLines: lineHeight > 0 ? Math.round(title.getBoundingClientRect().height / lineHeight) : 0,
      titleEllipsized: titleStyle.textOverflow === 'ellipsis' && titleStyle.whiteSpace === 'nowrap' && title.scrollWidth > title.clientWidth,
      metaRowSingleLine: meta.getBoundingClientRect().height <= (parseFloat(getComputedStyle(meta).fontSize) * 2),
      metaOverflow: meta.scrollWidth > meta.clientWidth + 1,
      primaryVisible: primary.getBoundingClientRect().width <= meta.getBoundingClientRect().width + 0.5,
      primaryClipped: primary.scrollWidth > primary.clientWidth + 1,
      moreClipped: more.scrollWidth > more.clientWidth + 1,
      checkWidth: Math.round(checkRect.width),
      checkInside: checkRect.width >= 24 && checkRect.right <= rect.right + 0.5 && checkRect.left >= rect.left,
      cardDocumentOverflow: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1,
    });
  }
  return rows;
`;

let cdp = null;
let failures = 0;
try {
  const deadline = Date.now() + 20000;
  for (;;) {
    try {
      const version = await fetch(`http://127.0.0.1:${PORT}/json/version`).then((response) => response.json());
      if (version) break;
    } catch {
      /* not up yet */
    }
    if (Date.now() > deadline) throw new Error('devtools endpoint never came up');
    await new Promise((resolve) => setTimeout(resolve, 150));
  }

  const created = await fetch(
    `http://127.0.0.1:${PORT}/json/new?${encodeURIComponent(PAGE_URL)}`,
    { method: 'PUT' },
  ).then((response) => response.json());
  cdp = await Cdp.attach(created.webSocketDebuggerUrl);
  await cdp.useTarget(created.id);
  await cdp.send('Emulation.setDeviceMetricsOverride', {
    width: VIEWPORTS[0],
    height: 900,
    deviceScaleFactor: 1,
    mobile: false,
  });
  await new Promise((resolve) => setTimeout(resolve, 600));

  process.stdout.write(`css: dist/assets/${cssFile}\n`);
  process.stdout.write(`page: ${PAGE_URL}\n\n`);

  for (const viewport of VIEWPORTS) {
    await cdp.send('Emulation.setDeviceMetricsOverride', {
      width: viewport,
      height: 900,
      deviceScaleFactor: 1,
      mobile: false,
    });
    await new Promise((resolve) => setTimeout(resolve, 250));
    const rows = await cdp.eval(MEASURE);
    process.stdout.write(`=== ${viewport}×900 ===\n`);    for (const row of rows.slice(0, 1)) {
      process.stdout.write(
        `  右栏 ${row.sideWidth}px（内边距 ${row.sidePadding}）→ 卡片 ${row.cardWidth}×${row.cardHeight}px\n` +
          `  横向溢出: ${row.horizontalOverflow ? 'YES' : 'no'}   竖向裁切: ${row.verticalClip ? 'YES' : 'no'}   页面横向滚动: ${row.cardDocumentOverflow ? 'YES' : 'no'}\n` +
          `  标题行数: ${row.titleLines}   标题省略号: ${row.titleEllipsized ? 'yes' : 'NO'}\n` +
          `  元信息单行: ${row.metaRowSingleLine ? 'yes' : 'NO'}   元信息溢出: ${row.metaOverflow ? 'YES' : 'no'}   主信息完整: ${row.primaryVisible && !row.primaryClipped ? 'yes' : 'NO'}   次级信息被裁: ${row.moreClipped ? 'yes（按顺序裁掉）' : 'no'}\n` +
          `  勾选框: ${row.checkWidth}px   完整在卡片内: ${row.checkInside ? 'yes' : 'NO'}\n`,
      );
    }
    if (args.get('shot') && args.get('shot') !== 'true') {
      // 存一张截图，人眼确认「标题省略号 + 勾选框完整」这两件视觉上的事。
      const { mkdir, writeFile } = await import('node:fs/promises');
      const pattern = String(args.get('shot'));
      const target = path.resolve(pattern.includes('%s') ? pattern.replace('%s', String(viewport)) : pattern);
      await mkdir(path.dirname(target), { recursive: true });
      const { data } = await cdp.send('Page.captureScreenshot', { format: 'png' });
      await writeFile(target, Buffer.from(data, 'base64'));
      process.stdout.write(`  截图: ${target}\n`);
    }
    for (const row of rows) {
      const problems = [];
      if (row.horizontalOverflow) problems.push('卡片横向溢出');
      if (row.verticalClip) problems.push('卡片竖向裁切');
      if (row.cardDocumentOverflow) problems.push('页面横向滚动');
      if (row.titleLines !== 1) problems.push(`标题 ${row.titleLines} 行`);
      if (!row.titleEllipsized) problems.push('标题没有省略号');
      if (!row.metaRowSingleLine) problems.push('元信息折行');
      if (row.metaOverflow) problems.push('元信息溢出');
      if (!row.primaryVisible || row.primaryClipped) problems.push('逾期/时间被挤掉');
      if (!row.checkInside) problems.push('勾选框被裁/被挤出');
      if (problems.length > 0) {
        failures += 1;
        process.stdout.write(`  FAIL ${problems.join('、')}\n`);
      }
    }
    if (rows.length === 0) {
      failures += 1;
      process.stdout.write('  FAIL: 右栏里没有渲染出卡片\n');
    }
  }
} catch (error) {
  failures += 1;
  process.stdout.write(`ERROR: ${error instanceof Error ? `${error.message}\n${error.stack}` : String(error)}\n`);
} finally {
  cdp?.close();
  browser.kill();
  server.close();
  if (process.platform === 'win32' && browser.pid) {
    const { spawnSync } = await import('node:child_process');
    try {
      spawnSync('taskkill', ['/pid', String(browser.pid), '/T', '/F'], { stdio: 'ignore' });
    } catch {
      /* already gone */
    }
  }
  await rm(profileDir, { recursive: true, force: true }).catch(() => undefined);
}

process.stdout.write(`\n${failures === 0 ? 'CARD LAYOUT OK' : `CARD LAYOUT FAILED (${failures} problem(s))`}\n`);
process.exit(failures === 0 ? 0 : 1);

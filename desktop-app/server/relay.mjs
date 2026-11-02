/**
 * RemindSync local relay — static host for the built app plus a WebDAV pass-through.
 *
 * WHY THIS EXISTS
 * Browsers cannot talk to a third-party WebDAV server directly: PROPFIND is not a
 * CORS-simple method, and consumer hosts (Jianguoyun, Nextcloud, Synology, …)
 * generally send no CORS headers at all. So the app sends its DAV requests to
 * this process on the loopback interface, and the relay forwards them verbatim
 * to the host the user configured.
 *
 * WHAT IT SEES
 * Only what the untrusted WebDAV host already sees: HTTP methods, paths, and
 * ciphertext bodies. Task titles, notes, tags and the master key never leave the
 * browser in readable form. The relay holds no key material, writes no files,
 * and keeps no request log beyond method/path/status/duration.
 *
 * Run:  node server/relay.mjs        (env: PORT, HOST, RS_RELAY_TOKEN)
 */

import http from 'node:http';
import { createReadStream, promises as fs } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const PROJECT_ROOT = path.resolve(HERE, '..');
const DIST = path.join(PROJECT_ROOT, 'dist');

const PORT = Number(process.env.PORT || 8787);
const HOST = process.env.HOST || '127.0.0.1';
const TOKEN = process.env.RS_RELAY_TOKEN || '';
const MAX_BODY = 64 * 1024 * 1024;
const UPSTREAM_TIMEOUT_MS = 60_000;

/** The listening server, set when this file is run directly (CLI mode). */
let server = null;

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.webmanifest': 'application/manifest+json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.ico': 'image/x-icon',
  '.map': 'application/json; charset=utf-8',
  '.woff2': 'font/woff2',
  '.txt': 'text/plain; charset=utf-8',
  '.md': 'text/markdown; charset=utf-8',
  '.ics': 'text/calendar; charset=utf-8',
};

/** Headers a browser may send us but that must not be forwarded. */
const STRIP_REQUEST = new Set([
  'host',
  'connection',
  'content-length',
  'origin',
  'referer',
  'accept-encoding',
  'x-rs-upstream',
  'x-rs-relay-token',
  'x-rs-device',
  'x-ai-upstream',
  'x-ai-key',
]);

/** Headers from the upstream we deliberately do not pass on. */
const STRIP_RESPONSE = new Set(['set-cookie', 'set-cookie2', 'content-encoding', 'transfer-encoding', 'connection']);

const DAV_METHODS = 'OPTIONS, HEAD, GET, PUT, POST, DELETE, PROPFIND, PROPPATCH, MKCOL, COPY, MOVE, LOCK, UNLOCK';
const ALLOW_HEADERS =
  'authorization, content-type, depth, destination, overwrite, if-none-match, if-match, range, x-rs-upstream, x-rs-relay-token, x-rs-device, x-ai-upstream, x-ai-key';
const EXPOSE_HEADERS = 'etag, dav, content-length, last-modified, content-range, accept-ranges';
const AI_METHODS = 'OPTIONS, POST';

function corsHeaders(origin) {
  const allow = origin || '*';
  return {
    'access-control-allow-origin': allow,
    'access-control-allow-methods': `${DAV_METHODS}, ${AI_METHODS}`,
    'access-control-allow-headers': ALLOW_HEADERS,
    'access-control-expose-headers': EXPOSE_HEADERS,
    'access-control-max-age': '600',
    ...(origin ? { 'access-control-allow-credentials': 'true', vary: 'origin' } : {}),
  };
}

function send(res, status, body, headers = {}) {
  const payload = typeof body === 'string' ? Buffer.from(body, 'utf8') : body;
  res.writeHead(status, { 'content-length': payload ? payload.length : 0, ...headers });
  res.end(payload ?? undefined);
}

function log(method, target, status, startedAt, extra = '') {
  const ms = Date.now() - startedAt;
  // Never log header values or bodies: a DAV URL can contain credentials.
  process.stdout.write(`${method} ${redact(target)} -> ${status} (${ms}ms)${extra ? ` ${extra}` : ''}\n`);
}

function redact(target) {
  try {
    const url = new URL(target, 'http://localhost');
    if (url.username || url.password) url.password = '***';
    return `${url.pathname}${url.search ? '?…' : ''}`;
  } catch {
    return target;
  }
}

/* ------------------------------------------------------------------ */
/* Static app shell                                                    */
/* ------------------------------------------------------------------ */

async function serveStatic(req, res, startedAt, distRoot = DIST) {
  const url = new URL(req.url, 'http://localhost');
  let pathname = decodeURIComponent(url.pathname);
  if (pathname.endsWith('/')) pathname += 'index.html';
  const candidate = path.join(distRoot, path.normalize(pathname).replace(/^(\.\.[/\\])+/, ''));
  if (!candidate.startsWith(distRoot)) {
    send(res, 403, 'forbidden');
    return;
  }

  let filePath = candidate;
  try {
    const stat = await fs.stat(filePath);
    if (stat.isDirectory()) filePath = path.join(filePath, 'index.html');
  } catch {
    filePath = '';
  }

  if (!filePath || !(await exists(filePath))) {
    // SPA fallback for extension-less routes, 404 for missing assets.
    if (!path.extname(pathname)) {
      const index = path.join(distRoot, 'index.html');
      if (await exists(index)) {
        await streamFile(res, index, req, startedAt);
        return;
      }
    }
    const hint = (await exists(path.join(distRoot, 'index.html')))
      ? 'not found'
      : 'dist/ is missing — run "npm run build" first, then reload.';
    send(res, 404, hint, { 'content-type': 'text/plain; charset=utf-8' });
    log(req.method, req.url, 404, startedAt);
    return;
  }

  await streamFile(res, filePath, req, startedAt);
}

async function exists(file) {
  try {
    await fs.access(file);
    return true;
  } catch {
    return false;
  }
}

async function streamFile(res, filePath, req, startedAt) {
  const ext = path.extname(filePath).toLowerCase();
  const isHashedAsset = filePath.includes(`${path.sep}assets${path.sep}`);
  const isEntry = filePath.endsWith('index.html') || filePath.endsWith('sw.js');
  const headers = {
    'content-type': MIME[ext] || 'application/octet-stream',
    'cache-control': isHashedAsset ? 'public, max-age=31536000, immutable' : 'no-cache',
  };
  if (isEntry) {
    // Local-only hosting, so this is cheap and decisive: a stale index.html or
    // service worker is exactly how someone keeps running an already-fixed
    // build. Clearing the cache on the entry points guarantees the next load is
    // the current one, without touching IndexedDB or the user's data.
    headers['clear-site-data'] = '"cache"';
  }
  res.writeHead(200, headers);
  createReadStream(filePath).pipe(res);
  log(req.method, req.url, 200, startedAt);
}

/* ------------------------------------------------------------------ */
/* DAV relay                                                           */
/* ------------------------------------------------------------------ */

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY) {
        reject(Object.assign(new Error('payload too large'), { status: 413 }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

function upstreamFrom(req) {
  const raw = req.headers['x-rs-upstream'];
  if (!raw || typeof raw !== 'string') return { error: 'missing x-rs-upstream' };
  let url;
  try {
    url = new URL(raw);
  } catch {
    return { error: 'invalid upstream' };
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') return { error: 'invalid upstream' };
  if (!url.host) return { error: 'invalid upstream' };
  return { url };
}

async function relay(req, res, startedAt) {
  const origin = req.headers.origin;
  const cors = corsHeaders(typeof origin === 'string' ? origin : '');

  // Preflight first: a browser never attaches custom headers (including the relay
  // token) to a preflight, so this must be answered before any auth check.
  const isPreflight =
    req.method === 'OPTIONS' && typeof req.headers['access-control-request-method'] === 'string';
  if (isPreflight) {
    send(res, 204, '', { ...cors, allow: DAV_METHODS });
    log(req.method, req.url, 204, startedAt, '(preflight, not forwarded)');
    return;
  }

  if (TOKEN && req.headers['x-rs-relay-token'] !== TOKEN) {
    send(res, 401, JSON.stringify({ error: 'relay token required' }), { 'content-type': 'application/json', ...cors });
    log(req.method, req.url, 401, startedAt);
    return;
  }

  if (req.method === 'OPTIONS' && !req.headers['x-rs-upstream']) {
    send(res, 204, '', { ...cors, allow: DAV_METHODS, dav: '1,2' });
    log(req.method, req.url, 204, startedAt, '(local OPTIONS)');
    return;
  }

  const upstream = upstreamFrom(req);
  if (upstream.error) {
    send(res, 400, JSON.stringify({ error: upstream.error }), { 'content-type': 'application/json', ...cors });
    log(req.method, req.url, 400, startedAt);
    return;
  }

  const suffix = req.url.startsWith('/dav') ? req.url.slice(4) : req.url;
  const target = new URL(upstream.url.href.replace(/\/$/, '') + (suffix.startsWith('/') ? suffix : `/${suffix}`));

  const headers = {};
  for (const [key, value] of Object.entries(req.headers)) {
    if (STRIP_REQUEST.has(key.toLowerCase())) continue;
    if (value === undefined) continue;
    headers[key] = Array.isArray(value) ? value.join(', ') : value;
  }
  headers['accept-encoding'] = 'identity';
  // 转发一个像样的 User-Agent：坚果云会把「没有 UA / 浏览器 UA」的 PROPFIND
  // 当作滥用，直接回 503，看起来就像服务器坏了。
  if (!headers['user-agent'] || /mozilla|chrome|safari/i.test(String(headers['user-agent']))) {
    headers['user-agent'] = 'RemindSync/1.3 (WebDAV sync)';
  }

  let body;
  if (req.method !== 'GET' && req.method !== 'HEAD' && req.method !== 'OPTIONS') {
    try {
      body = await readBody(req);
    } catch (error) {
      const status = error && error.status === 413 ? 413 : 400;
      send(res, status, JSON.stringify({ error: status === 413 ? 'payload too large' : 'bad request body' }), {
        'content-type': 'application/json',
        ...cors,
      });
      log(req.method, req.url, status, startedAt);
      return;
    }
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), UPSTREAM_TIMEOUT_MS);
  try {
    const response = await fetch(target, {
      method: req.method,
      headers,
      body: body && body.length > 0 ? body : undefined,
      redirect: 'manual',
      signal: controller.signal,
    });
    const buffer = Buffer.from(await response.arrayBuffer());
    const responseHeaders = { ...cors };
    for (const [key, value] of response.headers.entries()) {
      const lower = key.toLowerCase();
      if (STRIP_RESPONSE.has(lower)) continue;
      responseHeaders[lower] = value;
    }
    if (!responseHeaders['content-length'] && req.method !== 'HEAD') {
      responseHeaders['content-length'] = String(buffer.length);
    }
    res.writeHead(response.status, responseHeaders);
    res.end(req.method === 'HEAD' ? undefined : buffer);
    log(req.method, req.url, response.status, startedAt, `${buffer.length}B`);
  } catch (error) {
    clearTimeout(timer);
    const aborted = error && (error.name === 'AbortError' || error.code === 'ABORT_ERR');
    const status = aborted ? 504 : 502;
    send(
      res,
      status,
      JSON.stringify({ error: aborted ? 'upstream timeout' : 'upstream unreachable', detail: String((error && error.message) || error) }),
      { 'content-type': 'application/json', ...cors },
    );
    log(req.method, req.url, status, startedAt, aborted ? '(timeout)' : '(unreachable)');
    return;
  } finally {
    clearTimeout(timer);
  }
}

/* ------------------------------------------------------------------ */
/* AI passthrough                                                      */
/* ------------------------------------------------------------------ */

/**
 * Forwards /ai/<path> to the OpenAI-compatible endpoint the user configured.
 *
 * Why through here: the page can then keep `connect-src 'self'`, and the API key
 * travels as a header we translate into `Authorization: Bearer …` — it never
 * appears in a URL, and it is never logged. Bodies are streamed through
 * untouched (multipart audio uploads included), and only the configured host is
 * ever contacted.
 */
async function aiRelay(req, res, startedAt) {
  const origin = req.headers.origin;
  const cors = corsHeaders(typeof origin === 'string' ? origin : '');

  if (req.method === 'OPTIONS') {
    send(res, 204, '', { ...cors, allow: AI_METHODS });
    return;
  }
  if (TOKEN && req.headers['x-rs-relay-token'] !== TOKEN) {
    send(res, 401, JSON.stringify({ error: 'relay token required' }), { 'content-type': 'application/json', ...cors });
    log(req.method, req.url, 401, startedAt);
    return;
  }
  if (req.method !== 'POST') {
    send(res, 405, JSON.stringify({ error: 'method not allowed' }), { 'content-type': 'application/json', ...cors });
    return;
  }

  const raw = req.headers['x-ai-upstream'];
  let upstream;
  try {
    upstream = new URL(typeof raw === 'string' ? raw : '');
  } catch {
    send(res, 400, JSON.stringify({ error: 'invalid ai upstream' }), { 'content-type': 'application/json', ...cors });
    log(req.method, req.url, 400, startedAt);
    return;
  }
  if (upstream.protocol !== 'https:' && upstream.protocol !== 'http:') {
    send(res, 400, JSON.stringify({ error: 'invalid ai upstream' }), { 'content-type': 'application/json', ...cors });
    return;
  }

  const suffix = req.url.startsWith('/ai') ? req.url.slice(3) : req.url;
  const target = new URL(upstream.href.replace(/\/$/, '') + (suffix.startsWith('/') ? suffix : `/${suffix}`));

  const headers = { 'content-type': req.headers['content-type'] ?? 'application/json' };
  const key = req.headers['x-ai-key'];
  if (typeof key === 'string' && key.length > 0) headers.authorization = `Bearer ${key}`;
  const organization = req.headers['x-ai-org'];
  if (typeof organization === 'string' && organization) headers['openai-organization'] = organization;

  let body;
  try {
    body = await readBody(req);
  } catch (error) {
    const status = error && error.status === 413 ? 413 : 400;
    send(res, status, JSON.stringify({ error: 'bad request body' }), { 'content-type': 'application/json', ...cors });
    return;
  }

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), UPSTREAM_TIMEOUT_MS);
  try {
    const response = await fetch(target, { method: 'POST', headers, body, signal: controller.signal });
    const buffer = Buffer.from(await response.arrayBuffer());
    res.writeHead(response.status, {
      ...cors,
      'content-type': response.headers.get('content-type') ?? 'application/json',
      'content-length': String(buffer.length),
    });
    res.end(buffer);
    log('POST', `/ai${suffix}`, response.status, startedAt, `${buffer.length}B`);
  } catch (error) {
    const aborted = error && (error.name === 'AbortError' || error.code === 'ABORT_ERR');
    const status = aborted ? 504 : 502;
    send(
      res,
      status,
      JSON.stringify({ error: aborted ? 'ai upstream timeout' : 'ai upstream unreachable', detail: String((error && error.message) || error) }),
      { 'content-type': 'application/json', ...cors },
    );
    log('POST', `/ai${suffix}`, status, startedAt, aborted ? '(timeout)' : '(unreachable)');
  } finally {
    clearTimeout(timer);
  }
}

/* ------------------------------------------------------------------ */

/**
 * Start the relay. Exported so the desktop app can host it in-process instead of
 * spawning a second Node process; running this file directly still works exactly
 * as before.
 */
export function startRelay(options = {}) {
  const port = options.port ?? PORT;
  const host = options.host ?? HOST;
  const token = options.token ?? TOKEN;
  const dist = options.dist ?? DIST;
  const quiet = options.quiet === true;

  const server = http.createServer((req, res) => {
    const startedAt = Date.now();
    const url = req.url || '/';
    if (url === '/dav' || url.startsWith('/dav/') || url.startsWith('/dav?')) {
      void relay(req, res, startedAt);
      return;
    }
    if (url === '/ai' || url.startsWith('/ai/')) {
      void aiRelay(req, res, startedAt);
      return;
    }
    if (url === '/health') {
      send(res, 200, JSON.stringify({ ok: true, dav: true }), { 'content-type': 'application/json' });
      return;
    }
    void serveStatic(req, res, startedAt, dist);
  });

  server.listen(port, host, () => {
    if (quiet) return;
    process.stdout.write(
      `RemindSync relay listening on http://${host}:${port}  (WebDAV relay: /dav)\n` +
        (token ? 'relay token: required (RS_RELAY_TOKEN)\n' : '') +
        `serving: ${dist}\n`,
    );
  });

  return {
    server,
    port,
    close: () =>
      new Promise((resolve) => {
        server.close(() => resolve());
        server.closeAllConnections?.();
      }),
  };
}

const invokedDirectly = (() => {
  const entry = process.argv[1];
  if (!entry) return false;
  const normalize = (value) => path.resolve(value).replace(/\\/g, '/').toLowerCase();
  return normalize(entry) === normalize(fileURLToPath(import.meta.url));
})();

if (invokedDirectly) {
  const instance = startRelay();
  server = instance.server;
  for (const signal of ['SIGINT', 'SIGTERM']) {
    process.on(signal, () => {
      process.stdout.write(`\n${signal} received, shutting down.\n`);
      void instance.close().then(() => process.exit(0));
      setTimeout(() => process.exit(0), 2000).unref();
    });
  }
}

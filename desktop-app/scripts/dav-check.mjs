#!/usr/bin/env node
/**
 * WebDAV connectivity check.
 *
 * Performs the same handshake the app performs, but from the command line, so a
 * user can tell "my provider is blocking something" apart from "the app has a
 * bug". It creates the sync folder if needed, then writes, reads and deletes a
 * single small probe file. It never touches the encrypted data.
 *
 * Usage:
 *   node scripts/dav-check.mjs --url https://dav.jianguoyun.com/dav \
 *        --user you@example.com --pass APP_PASSWORD [--root remindsync] [--relay http://127.0.0.1:8787]
 *
 * With --relay, requests go through the local relay exactly like the browser does.
 */

const args = new Map();
for (let i = 2; i < process.argv.length; i += 2) {
  const key = process.argv[i].replace(/^--/, '');
  args.set(key, process.argv[i + 1]);
}

const url = (args.get('url') || process.env.RS_DAV_URL || '').replace(/\/+$/, '');
const user = args.get('user') || process.env.RS_DAV_USER || '';
const pass = args.get('pass') || process.env.RS_DAV_PASS || '';
const root = (args.get('root') || process.env.RS_DAV_ROOT || 'remindsync').replace(/^\/+|\/+$/g, '');
const relay = args.get('relay') || process.env.RS_RELAY || '';

if (!url || !user || !pass) {
  process.stderr.write('missing --url/--user/--pass (or RS_DAV_URL/RS_DAV_USER/RS_DAV_PASS)\n');
  process.exit(2);
}

const auth = `Basic ${Buffer.from(`${user}:${pass}`).toString('base64')}`;

function target(path) {
  const logical = [root, path].filter(Boolean).join('/');
  if (relay) return { href: `${relay.replace(/\/+$/, '')}/dav/${logical}`, extra: { 'x-rs-upstream': url } };
  return { href: `${url}/${logical}`, extra: {} };
}

async function call(method, path, { body, headers = {} } = {}) {
  const { href, extra } = target(path);
  const response = await fetch(href, {
    method,
    headers: { authorization: auth, 'accept-encoding': 'identity', ...extra, ...headers },
    body,
  });
  return response;
}

const results = [];
function record(label, ok, detail) {
  results.push({ label, ok, detail });
  process.stdout.write(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? ` — ${detail}` : ''}\n`);
}

try {
  const mkcol = await call('MKCOL', '');
  record('create sync folder', [201, 204, 405].includes(mkcol.status), `HTTP ${mkcol.status}`);

  const propfind = await call('PROPFIND', '', { headers: { depth: '0' } });
  record('list folder (PROPFIND)', propfind.status === 207, `HTTP ${propfind.status}`);

  const probe = `dav-check-${Date.now().toString(36)}.txt`;
  const payload = `remindsync probe ${new Date().toISOString()}`;
  const put = await call('PUT', probe, { body: payload, headers: { 'content-type': 'text/plain', 'if-none-match': '*' } });
  record('upload', [200, 201, 204].includes(put.status), `HTTP ${put.status}`);

  const get = await call('GET', probe);
  const body = await get.text();
  record('download + verify', get.status === 200 && body === payload, `HTTP ${get.status}, ${body.length} bytes`);

  // Some providers (Jianguoyun) only expose an ETag on GET, others only on HEAD.
  // The sync engine does not depend on either, so this is informational.
  const head = await call('HEAD', probe);
  const etag = head.headers.get('etag') ?? get.headers.get('etag');
  record('ETag (optional)', head.status === 200, `etag=${etag ?? 'not provided'}`);

  const move = await call('MOVE', probe, { headers: { destination: `${url}/${root}/${probe}.moved`, overwrite: 'T' } });
  const moved = [201, 204].includes(move.status);
  record('MOVE support (optional)', moved || [405, 501].includes(move.status), `HTTP ${move.status}${moved ? '' : ' — PUT+DELETE fallback will be used'}`);
  const stale = moved ? `${probe}.moved` : probe;

  const del = await call('DELETE', stale);
  record('delete', [200, 204, 404].includes(del.status), `HTTP ${del.status}`);
} catch (error) {
  record('request', false, error instanceof Error ? error.message : String(error));
}

const failed = results.filter((r) => !r.ok);
process.stdout.write(`\n${results.length - failed.length}/${results.length} checks passed.\n`);
process.exit(failed.length === 0 ? 0 : 1);

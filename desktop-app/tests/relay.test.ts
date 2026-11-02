// @vitest-environment node
/**
 * The relay: static host + WebDAV pass-through, plus its CORS and auth guards.
 *
 * The relay is what makes a browser able to talk to an arbitrary WebDAV host at
 * all, so these tests cover the exact behaviours the app depends on: preflight
 * answered locally, headers and bodies forwarded intact, upstream status codes
 * (including 401) passed through, and error cases answered with JSON.
 */

import { spawn, spawnSync } from 'node:child_process';
import http from 'node:http';
import net from 'node:net';
import path from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { startMockWebdav } from './mock-webdav';
import type { MockWebdav } from './mock-webdav';

const PROJECT_ROOT = path.resolve(__dirname, '..');
const TOKEN = 'test-token';

let relay: ReturnType<typeof spawn> | null = null;
let relayUrl = '';
let mock: MockWebdav;

async function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.listen(0, '127.0.0.1', () => {
      const address = server.address();
      const port = typeof address === 'object' && address ? address.port : 0;
      server.close(() => resolve(port));
    });
    server.on('error', reject);
  });
}

async function waitFor(url: string, timeoutMs = 15_000): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    try {
      const response = await fetch(`${url}/health`);
      if (response.ok) return;
    } catch {
      /* not up yet */
    }
    if (Date.now() > deadline) throw new Error(`relay did not start: ${url}`);
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
}

function davFetch(pathname: string, init: RequestInit & { upstream?: string; token?: string } = {}): Promise<Response> {
  const headers = new Headers(init.headers);
  if (init.upstream) headers.set('x-rs-upstream', init.upstream);
  headers.set('x-rs-relay-token', init.token ?? TOKEN);
  return fetch(`${relayUrl}${pathname}`, { ...init, headers });
}

beforeAll(async () => {
  mock = await startMockWebdav();
  const port = await freePort();
  relayUrl = `http://127.0.0.1:${port}`;
  relay = spawn(process.execPath, [path.join(PROJECT_ROOT, 'server', 'relay.mjs')], {
    env: { ...process.env, PORT: String(port), HOST: '127.0.0.1', RS_RELAY_TOKEN: TOKEN },
    // Piped stdio is not available in every sandbox; the relay is verified over HTTP instead.
    stdio: 'ignore',
    windowsHide: true,
  });
  await waitFor(relayUrl);
});

afterAll(async () => {
  await mock.close();
  if (relay?.pid) {
    relay.kill();
    if (process.platform === 'win32') {
      try {
        spawnSync('taskkill', ['/pid', String(relay.pid), '/T', '/F'], { stdio: 'ignore' });
      } catch {
        /* already gone */
      }
    }
  }
});

describe('relay validation', () => {
  it('requires the upstream header', async () => {
    const response = await davFetch('/dav/manifest.bin', { token: TOKEN });
    expect(response.status).toBe(400);
    expect(((await response.json()) as { error: string }).error).toContain('upstream');
  });

  it('rejects non-http upstreams', async () => {
    for (const upstream of ['ftp://example.com/dav', 'not a url', 'file:///etc/passwd']) {
      const response = await davFetch('/dav/x', { method: 'GET', upstream, token: TOKEN });
      expect(response.status).toBe(400);
    }
  });

  it('enforces the relay token when configured', async () => {
    const response = await fetch(`${relayUrl}/dav/x`, { headers: { 'x-rs-upstream': mock.url } });
    expect(response.status).toBe(401);
    expect(((await response.json()) as { error: string }).error).toContain('token');
  });
});

describe('relay proxying', () => {
  it('round-trips a full WebDAV workflow', async () => {
    const upstream = `${mock.url}/dav`;
    const put = await davFetch('/dav/rs/oplog/abc.bin', {
      method: 'PUT',
      upstream,
      body: new Uint8Array([1, 2, 3, 4, 5]),
      headers: { 'if-none-match': '*' },
    });
    expect([201, 204]).toContain(put.status);
    const etag = put.headers.get('etag');
    expect(etag).toBeTruthy();

    const conflict = await davFetch('/dav/rs/oplog/abc.bin', {
      method: 'PUT',
      upstream,
      body: new Uint8Array([9]),
      headers: { 'if-none-match': '*' },
    });
    expect(conflict.status).toBe(412);

    const head = await davFetch('/dav/rs/oplog/abc.bin', { method: 'HEAD', upstream });
    expect(head.status).toBe(200);
    expect(head.headers.get('etag')).toBe(etag);

    const get = await davFetch('/dav/rs/oplog/abc.bin', { method: 'GET', upstream });
    expect(Array.from(new Uint8Array(await get.arrayBuffer()))).toEqual([1, 2, 3, 4, 5]);

    const propfind = await davFetch('/dav/rs/oplog', { method: 'PROPFIND', upstream, headers: { depth: '1' } });
    expect(propfind.status).toBe(207);
    const xml = await propfind.text();
    expect(xml).toContain('<d:multistatus');
    expect(xml).toContain('abc.bin');

    const remove = await davFetch('/dav/rs/oplog/abc.bin', { method: 'DELETE', upstream });
    expect(remove.status).toBe(204);
    const gone = await davFetch('/dav/rs/oplog/abc.bin', { method: 'GET', upstream });
    expect(gone.status).toBe(404);
  });

  it('answers preflight locally without touching the upstream', async () => {
    const before = mock.requestCount.total;
    const response = await fetch(`${relayUrl}/dav/rs`, {
      method: 'OPTIONS',
      headers: {
        origin: 'http://127.0.0.1:5273',
        'access-control-request-method': 'PROPFIND',
        'access-control-request-headers': 'authorization,x-rs-upstream',
        'x-rs-upstream': mock.url,
      },
    });
    expect(response.status).toBe(204);
    expect(response.headers.get('access-control-allow-methods')).toContain('PROPFIND');
    expect(response.headers.get('access-control-allow-headers')).toContain('x-rs-upstream');
    expect(mock.requestCount.total).toBe(before);
  });

  it('passes a 401 and its challenge through', async () => {
    const authMock = await startMockWebdav({ auth: { user: 'u', pass: 'p' } });
    try {
      const response = await davFetch('/dav/anything', { method: 'GET', upstream: authMock.url });
      expect(response.status).toBe(401);
      expect(response.headers.get('www-authenticate')).toContain('Basic');
    } finally {
      await authMock.close();
    }
  });

  it('reports an unreachable upstream as 502 JSON', async () => {
    const response = await davFetch('/dav/anything', { method: 'GET', upstream: 'http://127.0.0.1:1/dav' });
    expect(response.status).toBe(502);
    expect(((await response.json()) as { error: string }).error).toContain('unreachable');
  });
});

describe('AI passthrough', () => {
  interface FakeAi {
    url: string;
    last: { headers: http.IncomingHttpHeaders; body: string } | null;
    close: () => Promise<void>;
  }

  async function startFakeAi(status = 200, payload: unknown = { choices: [{ message: { content: '{"tasks":[{"title":"t"}]}' } }] }): Promise<FakeAi> {
    const state: FakeAi = { url: '', last: null, close: async () => undefined };
    const server = http.createServer((req, res) => {
      const chunks: Buffer[] = [];
      req.on('data', (chunk: Buffer) => chunks.push(chunk));
      req.on('end', () => {
        state.last = { headers: req.headers, body: Buffer.concat(chunks).toString('utf8') };
        const body = Buffer.from(JSON.stringify(payload));
        res.writeHead(status, { 'content-type': 'application/json', 'content-length': String(body.length) });
        res.end(body);
      });
    });
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const address = server.address();
    const port = typeof address === 'object' && address ? address.port : 0;
    state.url = `http://127.0.0.1:${port}/v1`;
    state.close = () => new Promise<void>((resolve) => server.close(() => resolve()));
    return state;
  }

  it('forwards the request, turns the key into a bearer token and returns the answer', async () => {
    const fake = await startFakeAi();
    try {
      const response = await fetch(`${relayUrl}/ai/chat/completions`, {
        method: 'POST',
        headers: {
          'content-type': 'application/json',
          'x-ai-upstream': fake.url,
          'x-ai-key': 'secret-key',
          'x-rs-relay-token': TOKEN,
        },
        body: JSON.stringify({ model: 'm', messages: [{ role: 'user', content: 'hi' }] }),
      });
      expect(response.status).toBe(200);
      const payload = (await response.json()) as { choices: unknown[] };
      expect(Array.isArray(payload.choices)).toBe(true);

      expect(fake.last?.headers.authorization).toBe('Bearer secret-key');
      expect(fake.last?.headers['x-ai-key']).toBeUndefined();
      expect(JSON.parse(fake.last?.body ?? '{}')).toMatchObject({ model: 'm' });
    } finally {
      await fake.close();
    }
  });

  it('mirrors upstream failures instead of masking them', async () => {
    const fake = await startFakeAi(429, { error: { message: 'rate limited' } });
    try {
      const response = await fetch(`${relayUrl}/ai/chat/completions`, {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'x-ai-upstream': fake.url, 'x-rs-relay-token': TOKEN },
        body: '{}',
      });
      expect(response.status).toBe(429);
      expect(await response.text()).toContain('rate limited');
    } finally {
      await fake.close();
    }
  });

  it('rejects a missing or invalid endpoint', async () => {
    const missing = await fetch(`${relayUrl}/ai/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-rs-relay-token': TOKEN },
      body: '{}',
    });
    expect(missing.status).toBe(400);

    const invalid = await fetch(`${relayUrl}/ai/chat/completions`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-ai-upstream': 'file:///etc/passwd', 'x-rs-relay-token': TOKEN },
      body: '{}',
    });
    expect(invalid.status).toBe(400);
  });

  it('only accepts POST, and answers preflight locally', async () => {
    const get = await fetch(`${relayUrl}/ai/models`, { headers: { 'x-rs-relay-token': TOKEN } });
    expect(get.status).toBe(405);

    const preflight = await fetch(`${relayUrl}/ai/chat/completions`, {
      method: 'OPTIONS',
      headers: { origin: 'http://127.0.0.1:5273', 'access-control-request-method': 'POST' },
    });
    expect(preflight.status).toBe(204);
    expect(preflight.headers.get('access-control-allow-methods')).toContain('POST');
  });
});

describe('static hosting', () => {
  it('answers / with a real response (built app, or a build hint)', async () => {
    const response = await fetch(`${relayUrl}/`);
    expect([200, 404, 503]).toContain(response.status);
    const text = await response.text();
    if (response.status === 200) expect(text.toLowerCase()).toContain('<div id="root"');
    else expect(text.toLowerCase()).toContain('build');
  });

  it('does not turn SPA routes into relay errors', async () => {
    const response = await fetch(`${relayUrl}/some/deep/route`);
    const text = await response.text();
    expect(text).not.toContain('x-rs-upstream');
  });

  it('exposes a health endpoint', async () => {
    const response = await fetch(`${relayUrl}/health`);
    expect(response.status).toBe(200);
    expect(((await response.json()) as { ok: boolean }).ok).toBe(true);
  });
});

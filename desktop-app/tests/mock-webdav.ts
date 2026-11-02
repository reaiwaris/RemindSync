/**
 * In-process WebDAV server for tests.
 *
 * Deliberately small but strict where it matters: `If-None-Match: *` must yield
 * 412 (that is what makes immutable oplog uploads safe), and PROPFIND returns
 * real multistatus XML so the relay test exercises actual parsing paths.
 *
 * Two documented deviations from RFC 4918, both only to keep tests short:
 *  - MKCOL creates missing parents (no 409 dance),
 *  - PROPFIND returns a flat list rather than full DAV:response properties.
 */

import http from 'node:http';
import crypto from 'node:crypto';
import type { AddressInfo } from 'node:net';

export interface MockWebdavOptions {
  auth?: { user: string; pass: string } | null;
  /** First N mutating requests answer 503 + retry-after (rate-limit testing). */
  flaky503?: number;
  latencyMs?: number;
}

export interface MockFile {
  body: Buffer;
  etag: string;
  modified: number;
  collection: boolean;
}

export interface MockWebdav {
  url: string;
  files: Map<string, MockFile>;
  requestCount: { total: number; byMethod: Record<string, number> };
  disabledMethods: string[];
  forceStatus: number | null;
  close(): Promise<void>;
}

const etagOf = (body: Buffer): string => `"${crypto.createHash('sha1').update(body).digest('hex').slice(0, 16)}"`;

export async function startMockWebdav(opts: MockWebdavOptions = {}): Promise<MockWebdav> {
  const files = new Map<string, MockFile>();
  files.set('/', { body: Buffer.alloc(0), etag: '"root"', modified: Date.now(), collection: true });

  const requestCount = { total: 0, byMethod: {} as Record<string, number> };
  const state = {
    disabledMethods: [] as string[],
    forceStatus: null as number | null,
    flaky: opts.flaky503 ?? 0,
  };

  const server = http.createServer((req, res) => {
    requestCount.total += 1;
    const method = req.method ?? 'GET';
    requestCount.byMethod[method] = (requestCount.byMethod[method] ?? 0) + 1;

    const finish = (status: number, body: string | Buffer = '', headers: Record<string, string> = {}) => {
      const payload = Buffer.isBuffer(body) ? body : Buffer.from(body, 'utf8');
      res.writeHead(status, { 'content-length': payload.length, ...headers });
      res.end(payload);
      if (opts.latencyMs) return;
    };

    const chunks: Buffer[] = [];
    req.on('data', (chunk: Buffer) => chunks.push(chunk));
    req.on('end', () => {
      const body = Buffer.concat(chunks);
      const url = new URL(req.url ?? '/', 'http://localhost');
      const key = normalize(decodeURIComponent(url.pathname));

      const respond = () => {
        if (state.forceStatus) return finish(state.forceStatus);
        if (state.disabledMethods.includes(method)) return finish(405, 'method not allowed');
        if (state.flaky > 0 && ['PUT', 'DELETE', 'MKCOL', 'MOVE'].includes(method)) {
          state.flaky -= 1;
          return finish(503, 'slow down', { 'retry-after': '1' });
        }
        if (opts.auth) {
          const header = req.headers.authorization ?? '';
          const expected = `Basic ${Buffer.from(`${opts.auth.user}:${opts.auth.pass}`).toString('base64')}`;
          if (header !== expected) {
            return finish(401, 'unauthorized', { 'www-authenticate': 'Basic realm="mock"' });
          }
        }

        switch (method) {
          case 'OPTIONS':
            return finish(200, '', { dav: '1,2', allow: 'OPTIONS, GET, HEAD, PUT, DELETE, PROPFIND, MKCOL, MOVE' });

          case 'PROPFIND': {
            const target = files.get(key);
            if (!target) return finish(404, 'not found');
            const depth = req.headers.depth === '1' ? '1' : '0';
            const entries = depth === '1'
              ? [...files.entries()].filter(([path]) => path !== key && parentOf(path) === key)
              : [[key, target] as [string, MockFile]];
            return finish(207, multistatus(key, entries as Array<[string, MockFile]>), { 'content-type': 'application/xml; charset=utf-8' });
          }

          case 'MKCOL': {
            if (files.has(key)) return finish(405, 'already exists');
            // Test convenience: create missing parents instead of returning 409.
            for (const ancestor of ancestors(key)) {
              if (!files.has(ancestor)) {
                files.set(ancestor, { body: Buffer.alloc(0), etag: '"dir"', modified: Date.now(), collection: true });
              }
            }
            files.set(key, { body: Buffer.alloc(0), etag: '"dir"', modified: Date.now(), collection: true });
            return finish(201);
          }

          case 'PUT': {
            const exists = files.has(key) && !files.get(key)?.collection;
            if (req.headers['if-none-match'] === '*' && exists) return finish(412, 'precondition failed');
            const ifMatch = req.headers['if-match'];
            if (typeof ifMatch === 'string' && exists && files.get(key)?.etag !== ifMatch) return finish(412, 'precondition failed');
            for (const ancestor of ancestors(key)) {
              if (!files.has(ancestor)) {
                files.set(ancestor, { body: Buffer.alloc(0), etag: '"dir"', modified: Date.now(), collection: true });
              }
            }
            const etag = etagOf(body);
            files.set(key, { body, etag, modified: Date.now(), collection: false });
            return finish(exists ? 204 : 201, '', { etag });
          }

          case 'GET':
          case 'HEAD': {
            const file = files.get(key);
            if (!file) return finish(404, 'not found');
            return finish(200, method === 'HEAD' ? '' : file.body, {
              etag: file.etag,
              'last-modified': new Date(file.modified).toUTCString(),
              'content-type': file.collection ? 'httpd/unix-directory' : 'application/octet-stream',
            });
          }

          case 'DELETE': {
            if (!files.has(key)) return finish(404, 'not found');
            for (const path of [...files.keys()]) {
              if (path === key || path.startsWith(`${key}/`)) files.delete(path);
            }
            return finish(204);
          }

          case 'MOVE': {
            const destination = req.headers.destination;
            if (typeof destination !== 'string') return finish(400, 'no destination');
            const target = normalize(decodeURIComponent(new URL(destination, 'http://localhost').pathname));
            const source = files.get(key);
            if (!source) return finish(404, 'not found');
            const overwrite = req.headers.overwrite !== 'F';
            if (files.has(target) && !overwrite) return finish(412, 'exists');
            files.delete(key);
            files.set(target, { ...source, modified: Date.now() });
            return finish(201);
          }

          case 'PROPPATCH':
            return finish(207, '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"/>', { 'content-type': 'application/xml' });

          default:
            return finish(405, 'unsupported');
        }
      };

      if (opts.latencyMs) setTimeout(respond, opts.latencyMs);
      else respond();
    });
  });

  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  const address = server.address() as AddressInfo;

  return {
    url: `http://127.0.0.1:${address.port}`,
    files,
    requestCount,
    get disabledMethods() {
      return state.disabledMethods;
    },
    set disabledMethods(value: string[]) {
      state.disabledMethods = value;
    },
    get forceStatus() {
      return state.forceStatus;
    },
    set forceStatus(value: number | null) {
      state.forceStatus = value;
    },
    close: () =>
      new Promise<void>((resolve) => {
        server.close(() => resolve());
        server.closeAllConnections?.();
      }),
  };
}

function normalize(pathname: string): string {
  const trimmed = pathname.replace(/\/+$/, '');
  return trimmed === '' ? '/' : trimmed;
}

function parentOf(path: string): string {
  const index = path.lastIndexOf('/');
  return index <= 0 ? '/' : path.slice(0, index);
}

function ancestors(path: string): string[] {
  const parts = path.split('/').filter(Boolean);
  const out: string[] = [];
  let current = '';
  for (const part of parts.slice(0, -1)) {
    current += `/${part}`;
    out.push(current);
  }
  return out;
}

function escapeXml(value: string): string {
  return value.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

function multistatus(base: string, entries: Array<[string, MockFile]>): string {
  const responses = entries
    .map(([path, file]) => {
      const isBase = path === base;
      const href = isBase ? base : path;
      return `<d:response><d:href>${escapeXml(href)}</d:href><d:propstat><d:prop>` +
        `<d:resourcetype>${file.collection ? '<d:collection/>' : ''}</d:resourcetype>` +
        `<d:getetag>${escapeXml(file.etag)}</d:getetag>` +
        `<d:getcontentlength>${file.body.length}</d:getcontentlength>` +
        `<d:getlastmodified>${new Date(file.modified).toUTCString()}</d:getlastmodified>` +
        `</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>`;
    })
    .join('');
  return `<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">${responses}</d:multistatus>`;
}

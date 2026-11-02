/**
 * WebDAV client.
 *
 * Two transports:
 *  - `relay`  : the request goes to the local relay (server/relay.mjs) on our
 *               own origin, which forwards it verbatim to the user's DAV host.
 *               This is what makes any provider work from a browser, since
 *               PROPFIND and friends are not CORS-simple and most hosts send no
 *               CORS headers at all. The relay only ever sees ciphertext.
 *  - `direct` : talk to the DAV host itself (works when it does send CORS
 *               headers, or from a non-browser shell).
 *
 * Rate limits are a real thing on consumer DAV hosts (Jianguoyun allows roughly
 * 600 requests / 30 min), so every caller gets `retryable` + `retryAfterMs` and
 * the sync engine is expected to back off.
 */

import type { WebdavConfig } from './types';

export interface WebdavResponse {
  status: number;
  ok: boolean;
  etag: string | null;
  lastModified: string | null;
  body: Uint8Array | null;
  text: string | null;
}

export class WebdavError extends Error {
  constructor(
    public readonly messageKey: string,
    public readonly status: number,
    public readonly retryable: boolean,
    public readonly retryAfterMs: number | null,
    detail: string,
  ) {
    super(`${messageKey} (${status}): ${detail}`);
    this.name = 'WebdavError';
  }
}

export interface WebdavDeps {
  fetchImpl?: typeof fetch;
}

/** One entry of a PROPFIND response. */
export interface DavEntry {
  /** File or collection name (last path segment, percent-decoded). */
  name: string;
  isCollection: boolean;
  /** Byte length as reported by the server; 0 when unknown. */
  size: number;
  etag: string | null;
}

/**
 * Parse a WebDAV `207 Multistatus` body.
 *
 * Written with regular expressions rather than DOMParser on purpose: the sync
 * engine runs in Node (tests, scripts) as well as browsers, and Node has no
 * DOMParser. Namespace prefixes vary between servers (`d:`, `D:`, or none), and
 * the element order inside a response is not guaranteed.
 */
export function parseMultistatus(xml: string): DavEntry[] {
  const entries: DavEntry[] = [];
  const responsePattern = /<(?:[A-Za-z0-9_-]+:)?response\b[^>]*>([\s\S]*?)<\/(?:[A-Za-z0-9_-]+:)?response>/gi;
  for (const match of xml.matchAll(responsePattern)) {
    const block = match[1];
    const hrefMatch = /<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>([\s\S]*?)<\/(?:[A-Za-z0-9_-]+:)?href>/i.exec(block);
    if (!hrefMatch) continue;
    const rawHref = hrefMatch[1].trim();
    let decoded = rawHref;
    try {
      decoded = decodeURIComponent(rawHref);
    } catch {
      /* keep the raw href if it is not valid percent-encoding */
    }
    // The href may be an absolute URL or an absolute path; only the last segment
    // matters here, and a trailing slash marks a collection.
    const trimmed = decoded.replace(/\/+$/, '');
    const name = trimmed.split('/').pop() ?? '';
    if (!name) continue;
    const isCollection = /<(?:[A-Za-z0-9_-]+:)?collection\b[^>]*\/?>/i.test(block);
    const sizeMatch = /<(?:[A-Za-z0-9_-]+:)?getcontentlength\b[^>]*>(\d+)</i.exec(block);
    const etagMatch = /<(?:[A-Za-z0-9_-]+:)?getetag\b[^>]*>([\s\S]*?)<\/(?:[A-Za-z0-9_-]+:)?getetag>/i.exec(block);
    entries.push({
      name,
      isCollection,
      size: Number(sizeMatch?.[1] ?? 0),
      etag: etagMatch ? etagMatch[1].trim().replace(/^W\//, '').replace(/"/g, '') : null,
    });
  }
  return entries;
}

const encPath = (path: string): string =>
  path
    .split('/')
    .map((seg) => encodeURIComponent(seg))
    .join('/');

/**
 * Byte arrays are handed to `fetch` directly rather than wrapped in a `Blob`:
 * every runtime accepts an ArrayBufferView as a body, whereas a Blob built by
 * one implementation may not be understood by another (a real mismatch between
 * test-DOM and Node, and one less copy in the browser).
 */
const bytes = (view: Uint8Array): Uint8Array<ArrayBuffer> =>
  view.buffer instanceof ArrayBuffer ? (view as Uint8Array<ArrayBuffer>) : new Uint8Array(view);


/**
 * 服务器返回的错误正文常常是一整段 XML（`<?xml …><d:error>…`）。
 * 把它原样显示出来，用户只看到一堆尖括号——这里剥掉标签、压缩空白、截断。
 */
export function sanitizeDetail(raw: string): string {
  const text = raw
    .replace(/<\?xml[^>]*>/gi, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (!text) return '';
  return text.length > 160 ? `${text.slice(0, 157)}…` : text;
}

export function messageKeyForStatus(status: number): string {
  if (status === 401 || status === 403) return 'error.unauthorized';
  if (status === 404) return 'error.notfound';
  if (status === 409) return 'error.conflict';
  if (status === 412) return 'error.conflict';
  if (status === 413) return 'error.quota';
  if (status === 423) return 'error.conflict';
  if (status === 429) return 'error.ratelimit';
  if (status === 507) return 'error.quota';
  if (status >= 500) return 'error.server';
  return 'error.unknown';
}

export class WebdavClient {
  private readonly fetchImpl: typeof fetch;

  constructor(
    private readonly cfg: WebdavConfig,
    deps: WebdavDeps = {},
  ) {
    this.fetchImpl = deps.fetchImpl ?? ((...args) => fetch(...args));
  }

  static joinUrl(base: string, path: string): string {
    const trimmed = base.replace(/\/+$/, '');
    return path ? `${trimmed}/${encPath(path.replace(/^\/+/, ''))}` : trimmed;
  }

  /** Absolute URL of a logical path inside the sync root. */
  url(path: string): string {
    const logical = [this.cfg.root.replace(/^\/+|\/+$/g, ''), path.replace(/^\/+/, '')].filter(Boolean).join('/');
    if (this.cfg.mode === 'relay') {
      const base = (this.cfg.relayBase ?? '').replace(/\/+$/, '');
      return `${base}/dav/${encPath(logical)}`;
    }
    return WebdavClient.joinUrl(this.cfg.url, logical);
  }

  private headers(extra: Record<string, string> = {}): Record<string, string> {
    const out: Record<string, string> = { ...(this.cfg.headers ?? {}), ...extra };
    if (this.cfg.username || this.cfg.password) {
      out.authorization = `Basic ${btoa(`${this.cfg.username}:${this.cfg.password}`)}`;
    }
    if (this.cfg.mode === 'relay') {
      out['x-rs-upstream'] = this.cfg.url.replace(/\/+$/, '');
      if (this.cfg.relayToken) out['x-rs-relay-token'] = this.cfg.relayToken;
    }
    return out;
  }

  /**
   * How long a single request may take before it is abandoned.
   *
   * Without this, a wrong hostname or an unreachable drive leaves the request
   * pending until the browser's own (very long) timeout — the UI just says
   * "testing…" and looks frozen. 20 seconds is long enough for a slow drive and
   * short enough that the user learns something.
   */
  private static readonly REQUEST_TIMEOUT_MS = 20_000;

  async request(
    method: string,
    path: string,
    opts: {
      body?: BodyInit | null;
      headers?: Record<string, string>;
      depth?: string;
      /** Override the per-request timeout (LAN checks use a shorter one). */
      timeoutMs?: number;
    } = {},
  ): Promise<WebdavResponse> {
    const headers = this.headers(opts.headers);
    if (opts.depth) headers.depth = opts.depth;
    const timeoutMs = opts.timeoutMs ?? WebdavClient.REQUEST_TIMEOUT_MS;
    let response: Response;
    /**
     * A timeout race rather than `AbortSignal`.
     *
     * `AbortController` is the tidier tool, but a signal created in one realm is
     * rejected by a fetch implementation from another — which is exactly what
     * happens under jsdom, where the tests run. Racing the request against a timer
     * works everywhere and still gives the user an answer; the abandoned request is
     * left to the platform to clean up.
     */
    let timer: ReturnType<typeof setTimeout> | undefined;
    const timedOut = Symbol('timeout');
    const timeout = new Promise<typeof timedOut>((resolve) => {
      timer = setTimeout(() => resolve(timedOut), timeoutMs);
    });
    try {
      const result = await Promise.race([
        this.fetchImpl(this.url(path), {
          method,
          headers,
          body: opts.body ?? null,
          redirect: 'follow',
          credentials: 'omit',
        }),
        timeout,
      ]);
      if (result === timedOut) {
        throw new WebdavError(
          'error.webdav_timeout',
          0,
          true,
          null,
          `no response within ${timeoutMs / 1000}s`,
        );
      }
      response = result;
    } catch (error) {
      if (error instanceof WebdavError) throw error;
      const detail = error instanceof Error ? error.message : String(error);
      throw new WebdavError('error.webdav_unreachable', 0, true, null, detail);
    } finally {
      if (timer !== undefined) clearTimeout(timer);
    }

    const buf = method === 'HEAD' ? new Uint8Array() : new Uint8Array(await response.arrayBuffer());
    const res: WebdavResponse = {
      status: response.status,
      ok: response.ok,
      etag: response.headers.get('etag'),
      lastModified: response.headers.get('last-modified'),
      body: buf,
      text: null,
    };
    if (res.ok || response.status === 207) return res;

    const retryAfter = response.headers.get('retry-after');
    const retryAfterMs = retryAfter ? Math.min(600_000, (Number(retryAfter) || 5) * 1000) : null;
    const retryable = response.status === 429 || response.status === 408 || response.status >= 500;
    let text = '';
    try {
      text = new TextDecoder().decode(buf.slice(0, 400));
    } catch {
      text = '';
    }
    res.text = text;
    // 正文先剥掉 XML：界面上只留一句人话。
    const detail = sanitizeDetail(text) || `${method} ${response.status}`;
    throw new WebdavError(
      messageKeyForStatus(response.status),
      response.status,
      retryable,
      retryAfterMs,
      detail,
    );
  }

  /** PROPFIND; depth '0' or '1'. Returns the raw 207 body as text. */
  async propfind(path: string, depth: '0' | '1' = '0'): Promise<string> {
    const res = await this.request('PROPFIND', path, {
      depth,
      headers: { 'content-type': 'application/xml; charset=utf-8' },
      body: `<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getetag/><d:getcontentlength/></d:prop></d:propfind>`,
    });
    return res.body ? new TextDecoder().decode(res.body) : '';
  }

  async exists(path: string): Promise<boolean> {
    try {
      await this.propfind(path, '0');
      return true;
    } catch (error) {
      if (error instanceof WebdavError && error.status === 404) return false;
      throw error;
    }
  }

  /**
   * List a collection (PROPFIND depth 1).
   *
   * Used to discover the presence files other devices published. The collection
   * itself is included in the response, hence the `isCollection` flag.
   */
  async list(path: string): Promise<DavEntry[]> {
    const xml = await this.propfind(path, '1');
    return parseMultistatus(xml);
  }

  async mkcol(path: string): Promise<void> {
    try {
      await this.request('MKCOL', path);
    } catch (error) {
      // 405 = already a collection on some hosts; treat as success.
      if (error instanceof WebdavError && (error.status === 405 || error.status === 301)) return;
      throw error;
    }
  }

  /** Create every missing parent, since deep MKCOL is not universally supported. */
  async ensureCollection(path: string): Promise<void> {
    const segments = path.split('/').filter(Boolean);
    if (segments.length === 0) {
      // The sync root itself: a brand-new account has no folder yet, and a later
      // 404 on PROPFIND would be reported as a configuration error.
      try {
        await this.mkcol('');
      } catch (error) {
        if (!(error instanceof WebdavError) || (error.status !== 405 && error.status !== 409)) throw error;
      }
      return;
    }
    let current = '';
    for (const segment of segments) {
      current = current ? `${current}/${segment}` : segment;
      try {
        await this.mkcol(current);
      } catch (error) {
        // 409: a parent is still missing -> retry once after creating parents,
        // which the loop already did; anything else that means "exists" is fine.
        if (error instanceof WebdavError && (error.status === 405 || error.status === 409)) continue;
        throw error;
      }
    }
  }

  async put(
    path: string,
    body: BodyInit,
    opts: { ifNoneMatch?: boolean; ifMatch?: string | null; contentType?: string } = {},
  ): Promise<{ etag: string | null }> {
    const headers: Record<string, string> = { 'content-type': opts.contentType ?? 'application/octet-stream' };
    if (opts.ifNoneMatch) headers['if-none-match'] = '*';
    else if (opts.ifMatch) headers['if-match'] = opts.ifMatch;
    const res = await this.request('PUT', path, { body, headers });
    return { etag: res.etag };
  }

  /** GET; returns null for a missing file rather than throwing. */
  async get(path: string): Promise<Uint8Array | null> {
    try {
      const res = await this.request('GET', path);
      return res.body ?? new Uint8Array();
    } catch (error) {
      if (error instanceof WebdavError && error.status === 404) return null;
      throw error;
    }
  }

  async head(path: string): Promise<{ etag: string | null; size: number | null } | null> {
    try {
      const res = await this.request('HEAD', path);
      return { etag: res.etag, size: null };
    } catch (error) {
      if (error instanceof WebdavError && error.status === 404) return null;
      throw error;
    }
  }

  async delete(path: string): Promise<void> {
    try {
      await this.request('DELETE', path);
    } catch (error) {
      if (error instanceof WebdavError && error.status === 404) return;
      throw error;
    }
  }

  /** MOVE, with the documented PUT+DELETE fallback for hosts without MOVE. */
  async move(from: string, to: string, overwrite = true): Promise<boolean> {
    try {
      await this.request('MOVE', from, {
        headers: {
          destination: this.url(to),
          overwrite: overwrite ? 'T' : 'F',
        },
      });
      return true;
    } catch (error) {
      if (error instanceof WebdavError && (error.status === 405 || error.status === 501 || error.status === 400)) {
        const body = await this.get(from);
        if (body === null) return false;
        // `buf` is ArrayBuffer-backed in practice; DOM types cannot know that.
        await this.put(to, bytes(body), { ifNoneMatch: !overwrite });
        await this.delete(from);
        return true;
      }
      if (error instanceof WebdavError && error.status === 409) return false;
      throw error;
    }
  }

  async options(): Promise<string | null> {
    const res = await this.request('OPTIONS', '');
    return res.body ? new TextDecoder().decode(res.body) : null;
  }

  /**
   * Verify the credentials *and* that we may write — a read-only share would
   * otherwise fail much later, during the first sync.
   */
  async testConnection(): Promise<{ ok: boolean; messageKey: string; detail?: string; canWrite: boolean }> {
    try {
      await this.options();
    } catch (error) {
      if (error instanceof WebdavError && (error.status === 401 || error.status === 403)) {
        return { ok: false, messageKey: 'error.unauthorized', detail: String(error.message), canWrite: false };
      }
      if (error instanceof WebdavError && error.status === 0) {
        return { ok: false, messageKey: 'error.webdav_unreachable', detail: String(error.message), canWrite: false };
      }
      // OPTIONS is not always implemented; fall through to PROPFIND.
    }

    try {
      // Create the sync root first: a fresh account has no folder yet, and a 404
      // on PROPFIND would look like a bad configuration.
      await this.ensureCollection('');
      await this.propfind('', '0');
    } catch (error) {
      const key = error instanceof WebdavError ? error.messageKey : 'error.unknown';
      return { ok: false, messageKey: key, detail: error instanceof Error ? error.message : String(error), canWrite: false };
    }

    try {
      const probe = `.remindsync-probe-${Date.now().toString(36)}`;
      await this.put(probe, 'ok');
      await this.delete(probe);
      return { ok: true, messageKey: 'sync.connection_success', canWrite: true };
    } catch (error) {
      if (error instanceof WebdavError && (error.status === 401 || error.status === 403)) {
        return { ok: false, messageKey: 'error.forbidden', detail: String(error.message), canWrite: false };
      }
      return {
        ok: false,
        messageKey: error instanceof WebdavError ? error.messageKey : 'error.unknown',
        detail: error instanceof Error ? error.message : String(error),
        canWrite: false,
      };
    }
  }
}

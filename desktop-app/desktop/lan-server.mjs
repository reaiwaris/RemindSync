/**
 * 局域网共享端（Electron 主进程）。
 *
 * 这不是第二套同步协议：手机端把本机当成一个 WebDAV 网盘，只发了同步引擎
 * 真正会用的那几种方法。协议逐条对齐 app_flutter/lib/sync/lan_sync.dart：
 *
 *   PROPFIND（depth 0/1） · GET · PUT · MKCOL · DELETE · OPTIONS
 *   共享目录 = <userData>/lan-share
 *   每个请求带 `x-remindsync-key`，必须等于本机同步密钥指纹
 *   配对：POST /.remindsync/pair（6 位码）→ 长期 secret
 *   状态：GET  /.remindsync/info（认证后返回指纹，供对端核对）
 *
 * 安全：
 *   - 只监听回环地址和本机的私有网段地址，不监听 0.0.0.0；
 *   - 每个请求再校验来源地址是私有网段/回环；
 *   - URL 路径逐段检查 `..` `.` `/` `\`，拼好后再确认落在共享目录内；
 *   - 写入先写临时文件再 rename；同一路径的写操作在进程内串行。
 *
 * 这个文件是纯 JavaScript 而不是 TypeScript：Electron 直接加载它，主进程不
 * 经过 Vite/tsc 编译。类型声明在 lan-server.d.mts 里，供 vitest 使用。
 */

import crypto from 'node:crypto';
import { promises as fs } from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';

export const LAN_PORT = 48620;
export const LAN_PAIR_PATH = '/.remindsync/pair';
export const LAN_INFO_PATH = '/.remindsync/info';
export const LAN_SHARE_DIR = 'lan-share';

const MAX_BODY = 64 * 1024 * 1024;
const PAIR_ATTEMPT_LIMIT = 30;
const DAV_ALLOW = 'OPTIONS, PROPFIND, GET, HEAD, PUT, MKCOL, DELETE';

export class LanSyncError extends Error {
  constructor(message) {
    super(message);
    this.name = 'LanSyncError';
  }
}

/* ------------------------------------------------------------------ */
/* Address helpers                                                     */
/* ------------------------------------------------------------------ */

/**
 * 私有网段/回环地址判断。
 *
 * 192.168/16、10/8、172.16/12、127/8、169.254/16 和 IPv6 回环/ULA/链路本地
 * 都算「局域网」。其余地址（公网、组播、广播）一律拒绝。
 */
export function isPrivateAddress(raw) {
  if (!raw) return false;
  let address = String(raw).trim();
  if (address.startsWith('[') && address.endsWith(']')) address = address.slice(1, -1);
  const lower = address.toLowerCase();
  if (lower === '::1' || lower === 'localhost' || lower === '::') return true;
  if (lower.startsWith('::ffff:')) address = address.slice(7);

  if (address.includes(':')) {
    // IPv6：fc00::/7（ULA）与 fe80::/10（链路本地）。
    return /^f[cd]/.test(address) || /^fe[89ab]/.test(address);
  }

  const parts = address.split('.');
  if (parts.length !== 4) return false;
  const octets = parts.map((part) => Number(part));
  if (octets.some((value) => !Number.isInteger(value) || value < 0 || value > 255)) return false;
  const [a, b] = octets;
  if (a === 10 || a === 127) return true;
  if (a === 172 && b >= 16 && b <= 31) return true;
  if (a === 192 && b === 168) return true;
  if (a === 169 && b === 254) return true;
  return false;
}

/** 本机所有可被手机访问的私有 IPv4 地址（不含回环）。 */
export function privateIPv4Addresses() {
  const found = [];
  for (const list of Object.values(os.networkInterfaces())) {
    for (const entry of list ?? []) {
      if (entry.family !== 'IPv4' || entry.internal) continue;
      if (!isPrivateAddress(entry.address)) continue;
      if (!found.includes(entry.address)) found.push(entry.address);
    }
  }
  return found;
}

/* ------------------------------------------------------------------ */
/* Path safety                                                         */
/* ------------------------------------------------------------------ */

/**
 * 把 URL 路径段安全地映射到共享目录里。
 *
 * 解码后的每一段都单独检查；拼好之后还要 `path.relative` 再确认一次，
 * 防止大小写、盘符或 `..` 在 Windows 上绕过字符串判断。
 */
export function resolveWithin(rootPath, pathSegments) {
  const root = path.resolve(rootPath);
  const safe = [];
  for (const raw of pathSegments) {
    if (!raw) continue;
    if (raw === '.' || raw === '..') return null;
    if (raw.includes('/') || raw.includes('\\') || raw.includes('\0') || raw.includes(':')) return null;
    // Windows 会悄悄去掉路径段末尾的空格和点：`.. ` 有可能被当成 `..`。
    // 文件名以空格/点结尾在 Windows 上本来也不合法，直接拒绝最省事。
    const trimmed = raw.replace(/[ .]+$/g, '');
    if (trimmed === '.' || trimmed === '..') return null;
    safe.push(raw);
  }
  const target = path.resolve(root, ...safe);
  const relative = path.relative(root, target);
  if (relative === '') return root;
  if (relative.startsWith('..') || path.isAbsolute(relative)) return null;
  return target;
}

/**
 * 自己切 URL 而不是交给 `new URL()`：WHATWG URL 会把 `/../x` 规范化成 `/x`，
 * 那样「路径穿越」会悄悄变成一次正常的根目录请求。这里保留原始段，交给
 * [resolveWithin] 明确拒绝。
 */
export function decodePathSegments(rawUrl) {
  const pathname = String(rawUrl ?? '/').split('?')[0].split('#')[0];
  const out = [];
  for (const raw of pathname.split('/')) {
    if (!raw) continue;
    try {
      out.push(decodeURIComponent(raw));
    } catch {
      return null;
    }
  }
  return out;
}

const etagOf = (buffer) => `"${crypto.createHash('sha256').update(buffer).digest('base64url')}"`;

const stripEtag = (value) => value.trim().replace(/^W\//i, '').replace(/^"|"$/g, '');

function etagMatches(header, etag) {
  const raw = String(header ?? '').trim();
  if (!raw) return false;
  if (raw === '*') return true;
  const current = stripEtag(etag);
  return raw.split(',').some((token) => stripEtag(token) === current);
}

function randomSecret() {
  return crypto.randomBytes(32).toString('base64url');
}

/* ------------------------------------------------------------------ */
/* Server                                                              */
/* ------------------------------------------------------------------ */

export class LanServer {
  /**
   * @param {object} options
   * @param {string} options.directory 共享目录（lan-share）
   * @param {string} [options.stateFile] 已发 secret 的持久化文件
   * @param {string} [options.deviceId]
   * @param {string} [options.deviceName]
   * @param {string} [options.fingerprint] 本机同步密钥指纹
   * @param {number} [options.port]
   * @param {string[]} [options.hosts] 绑定地址；默认回环 + 本机私有网段
   */
  constructor(options) {
    if (!options?.directory) throw new LanSyncError('directory is required');
    this.directory = path.resolve(options.directory);
    this.stateFile = options.stateFile ? path.resolve(options.stateFile) : '';
    this.deviceId = options.deviceId ?? '';
    this.deviceName = options.deviceName ?? '';
    this.fingerprint = options.fingerprint ?? '';
    this.port = Number.isFinite(options.port) ? Number(options.port) : LAN_PORT;
    this.hosts = Array.isArray(options.hosts) ? [...options.hosts] : null;

    /** @type {import('node:http').Server[]} */
    this.servers = [];
    /** @type {Set<string>} */
    this.secrets = new Set();
    this.pairingCode = '';
    this.selfSecret = '';
    this.pairAttempts = 0;
    this.writeCount = 0;
    this.error = null;
    this._writeChain = Promise.resolve();
    this._secretsLoaded = false;
  }

  get running() {
    return this.servers.length > 0;
  }

  get boundPort() {
    const address = this.servers[0]?.address();
    return address && typeof address === 'object' ? address.port : this.port;
  }

  get addresses() {
    return this.servers
      .map((server) => server.address())
      .filter((address) => address && typeof address === 'object')
      .map((address) => `${address.address}:${address.port}`);
  }

  /** 本机作为客户端的对端信息：把 lan-share 当网盘读回本地库。 */
  get selfPeer() {
    if (!this.selfSecret) return null;
    return {
      deviceId: this.deviceId,
      name: this.deviceName,
      host: '127.0.0.1',
      port: this.boundPort,
      secret: this.selfSecret,
      keyFingerprint: this.fingerprint,
    };
  }

  setFingerprint(fingerprint) {
    this.fingerprint = typeof fingerprint === 'string' ? fingerprint : '';
  }

  /** 测试/配对用：直接登记一个客户端的共享密钥。 */
  allowClient(secret) {
    if (typeof secret === 'string' && secret.length > 0) this.secrets.add(secret);
  }

  status() {
    return {
      running: this.running,
      port: this.boundPort,
      addresses: this.addresses,
      pairingCode: this.pairingCode,
      fingerprint: this.fingerprint,
      error: this.error,
    };
  }

  async start() {
    if (this.running) return;
    await fs.mkdir(this.directory, { recursive: true });
    await this._loadSecrets();

    this.pairingCode = String(100000 + crypto.randomInt(900000));
    this.selfSecret = randomSecret();
    this.secrets.add(this.selfSecret);

    const hosts = this.hosts ?? ['127.0.0.1', ...privateIPv4Addresses()];
    const unique = [...new Set(hosts.filter((host) => typeof host === 'string' && host.length > 0))];
    if (unique.length === 0) unique.push('127.0.0.1');

    const failures = [];
    for (const host of unique) {
      const server = http.createServer((request, response) => {
        void this._handle(request, response);
      });
      server.on('clientError', (_error, socket) => {
        try {
          socket.end('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n');
        } catch {
          /* the peer is already gone */
        }
      });
      try {
        await new Promise((resolve, reject) => {
          const onError = (error) => {
            server.removeListener('listening', onListening);
            reject(error);
          };
          const onListening = () => {
            server.removeListener('error', onError);
            resolve();
          };
          server.once('error', onError);
          server.once('listening', onListening);
          server.listen(this.port, host);
        });
        this.servers.push(server);
      } catch (error) {
        failures.push(`${host}: ${error?.code || error?.message || String(error)}`);
      }
    }

    if (this.servers.length === 0) {
      throw new LanSyncError(
        `局域网端口 ${this.port} 被占用，或系统不允许监听：${failures.join('; ') || 'unknown error'}`,
      );
    }
    this.error = failures.length > 0 ? `部分地址没有监听成功：${failures.join('; ')}` : null;
  }

  async stop() {
    const servers = this.servers.splice(0, this.servers.length);
    await Promise.all(
      servers.map(
        (server) =>
          new Promise((resolve) => {
            server.close(() => resolve());
            server.closeAllConnections?.();
          }),
      ),
    );
    this.selfSecret = '';
    this.pairingCode = '';
    this.secrets.clear();
    // 重新启动时再从磁盘读回已发出去的 secret：配对是长期有效的。
    this._secretsLoaded = false;
  }

  /** 把本机的 vault.bin 放进共享目录（对端用它算出同一把同步密钥）。 */
  async writeVault(bytes) {
    await fs.mkdir(this.directory, { recursive: true });
    const buffer = typeof bytes === 'string' ? Buffer.from(bytes, 'utf8') : Buffer.from(bytes);
    const target = path.join(this.directory, 'vault.bin');
    await this._withWriteLock(async () => {
      const temp = `${target}.tmp-${crypto.randomBytes(4).toString('hex')}`;
      await fs.writeFile(temp, buffer);
      try {
        await fs.rename(temp, target);
      } catch (error) {
        if (!['EEXIST', 'EPERM', 'EACCES', 'ENOTEMPTY'].includes(error?.code)) throw error;
        await fs.rm(target, { force: true });
        await fs.rename(temp, target);
      }
    });
  }

  /* ---------------------------------------------------------------- */
  /* Secrets persistence                                               */
  /* ---------------------------------------------------------------- */

  async _loadSecrets() {
    if (this._secretsLoaded || !this.stateFile) return;
    this._secretsLoaded = true;
    try {
      const raw = JSON.parse(await fs.readFile(this.stateFile, 'utf8'));
      const list = Array.isArray(raw?.secrets) ? raw.secrets : [];
      for (const secret of list) {
        if (typeof secret === 'string' && secret.length >= 20) this.secrets.add(secret);
      }
    } catch {
      // 没有这个文件（第一次启动）或内容坏了：从空列表开始，不影响配对。
    }
  }

  async _saveSecrets() {
    if (!this.stateFile) return;
    const payload = JSON.stringify({ secrets: [...this.secrets] }, null, 2);
    const temp = `${this.stateFile}.tmp`;
    try {
      await fs.writeFile(temp, payload, { mode: 0o600 });
      await fs.rename(temp, this.stateFile);
    } catch {
      // 持久化失败只意味着重启后要重新配对，不能让本轮配对失败。
      await fs.rm(temp, { force: true }).catch(() => undefined);
    }
  }

  /* ---------------------------------------------------------------- */
  /* Request handling                                                  */
  /* ---------------------------------------------------------------- */

  async _handle(request, response) {
    try {
      // 第二道防线：即使某台机器只能用 0.0.0.0 监听，也拒绝公网来源。
      if (!isPrivateAddress(request.socket.remoteAddress)) {
        return this._plain(response, 403, 'forbidden');
      }
      const segments = decodePathSegments(request.url);
      if (segments === null) return this._plain(response, 403, 'bad path');
      const route = `/${segments.join('/')}`;

      if (route === LAN_PAIR_PATH) return await this._handlePair(request, response);
      if (route === LAN_INFO_PATH) return await this._handleInfo(request, response);

      const auth = this._authorized(request);
      if (!auth.ok) return this._plain(response, auth.status, auth.message);

      switch (request.method) {
        case 'OPTIONS':
          response.setHeader('allow', DAV_ALLOW);
          return this._plain(response, 200, '');
        case 'PROPFIND':
          return await this._handlePropfind(request, response, segments);
        case 'GET':
        case 'HEAD':
          return await this._handleGet(request, response, segments);
        case 'PUT':
          return await this._handlePut(request, response, segments);
        case 'MKCOL':
          return await this._handleMkcol(response, segments);
        case 'DELETE':
          return await this._handleDelete(response, segments);
        default:
          response.setHeader('allow', DAV_ALLOW);
          return this._plain(response, 405, 'method');
      }
    } catch (error) {
      try {
        this._plain(response, 500, String(error?.message || error));
      } catch {
        // 客户端提前断开时响应写不回去，忽略。
      }
    }
  }

  _authorized(request) {
    if (!this.fingerprint) return { ok: false, status: 403, message: 'host not ready' };
    const auth = request.headers.authorization ?? '';
    if (!auth.startsWith('Basic ')) return { ok: false, status: 401, message: 'unauthorized' };
    let decoded;
    try {
      decoded = Buffer.from(auth.slice(6), 'base64').toString('utf8');
    } catch {
      return { ok: false, status: 401, message: 'unauthorized' };
    }
    const split = decoded.indexOf(':');
    if (split < 0) return { ok: false, status: 401, message: 'unauthorized' };
    const password = decoded.slice(split + 1);
    if (!this.secrets.has(password)) return { ok: false, status: 401, message: 'unauthorized' };
    const key = request.headers['x-remindsync-key'];
    if (typeof key !== 'string' || key !== this.fingerprint) {
      return { ok: false, status: 403, message: 'wrong key fingerprint' };
    }
    return { ok: true, status: 200, message: '' };
  }

  async _handleInfo(request, response) {
    const auth = this._authorized(request);
    if (!auth.ok) return this._plain(response, auth.status, auth.message);
    return this._json(response, 200, {
      deviceId: this.deviceId,
      name: this.deviceName,
      fingerprint: this.fingerprint,
      protocol: 1,
    });
  }

  async _handlePair(request, response) {
    if (request.method !== 'POST') {
      response.setHeader('allow', 'POST');
      return this._plain(response, 405, 'method');
    }
    if (!this.pairingCode) return this._plain(response, 403, 'pairing is closed');
    if (!this.fingerprint) return this._json(response, 409, { error: 'host-not-ready' });
    if (this.pairAttempts >= PAIR_ATTEMPT_LIMIT) {
      return this._plain(response, 403, 'too many attempts');
    }
    this.pairAttempts += 1;

    let body;
    try {
      body = await this._readBody(request);
    } catch {
      return this._plain(response, 400, 'bad body');
    }
    let json;
    try {
      json = JSON.parse(body.toString('utf8'));
    } catch {
      return this._plain(response, 400, 'bad body');
    }
    if (!json || typeof json !== 'object') return this._plain(response, 400, 'bad body');
    const code = typeof json.code === 'string' ? json.code.trim() : '';
    if (code !== this.pairingCode) return this._plain(response, 403, 'wrong code');

    const secret = randomSecret();
    this.secrets.add(secret);
    await this._saveSecrets();
    return this._json(response, 200, {
      secret,
      deviceId: this.deviceId,
      name: this.deviceName,
      fingerprint: this.fingerprint,
      protocol: 1,
    });
  }

  _resolve(segments) {
    return resolveWithin(this.directory, segments);
  }

  /** 再确认一次：解析符号链接后，目标（或它最近的已存在父目录）仍在共享目录内。 */
  async _insideRealRoot(target) {
    let rootReal;
    try {
      rootReal = await fs.realpath(this.directory);
    } catch {
      return false;
    }
    let probe = target;
    for (;;) {
      try {
        const real = await fs.realpath(probe);
        const relative = path.relative(rootReal, real);
        return relative === '' || (!relative.startsWith('..') && !path.isAbsolute(relative));
      } catch (error) {
        if (error?.code !== 'ENOENT') return false;
        const parent = path.dirname(probe);
        if (parent === probe) return false;
        probe = parent;
      }
    }
  }

  async _handlePropfind(request, response, segments) {
    // PROPFIND 带一个 XML 请求体，但服务端不需要它；读掉再响应，避免连接
    // 里留下半个请求。
    request.resume();
    const target = this._resolve(segments);
    if (!target || !(await this._insideRealRoot(target))) {
      return this._plain(response, 403, 'bad path');
    }
    let stat;
    try {
      stat = await fs.stat(target);
    } catch {
      return this._plain(response, 404, 'missing');
    }
    const depth = String(request.headers.depth ?? '1');
    const hrefPath = hrefForSegments(segments, stat.isDirectory());
    const xml = ['<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">'];

    if (stat.isDirectory()) {
      xml.push(collectionXml(hrefPath));
      if (depth !== '0') {
        let entries = [];
        try {
          entries = await fs.readdir(target, { withFileTypes: true });
        } catch {
          entries = [];
        }
        for (const entry of entries) {
          const entryPath = path.join(target, entry.name);
          let entryStat;
          try {
            entryStat = await fs.stat(entryPath);
          } catch {
            continue;
          }
          if (entryStat.isDirectory()) xml.push(collectionXml(`${hrefPath}${encodeURIComponent(entry.name)}/`));
          else xml.push(fileXml(`${hrefPath}${encodeURIComponent(entry.name)}`, entryStat));
        }
      }
    } else {
      xml.push(fileXml(hrefPath, stat));
    }
    xml.push('</d:multistatus>');

    response.statusCode = 207;
    response.setHeader('content-type', 'application/xml; charset=utf-8');
    response.end(xml.join(''));
  }

  async _handleGet(request, response, segments) {
    const target = this._resolve(segments);
    if (!target || !(await this._insideRealRoot(target))) {
      return this._plain(response, 403, 'bad path');
    }
    let stat;
    try {
      stat = await fs.stat(target);
    } catch {
      return this._plain(response, 404, 'missing');
    }
    if (!stat.isFile()) return this._plain(response, 404, 'missing');

    let bytes;
    try {
      bytes = await fs.readFile(target);
    } catch {
      return this._plain(response, 404, 'missing');
    }
    response.statusCode = 200;
    response.setHeader('content-type', 'application/octet-stream');
    response.setHeader('etag', etagOf(bytes));
    response.setHeader('content-length', String(bytes.length));
    if (request.method === 'HEAD') return response.end();
    response.end(bytes);
  }

  async _handlePut(request, response, segments) {
    const target = this._resolve(segments);
    if (!target || !(await this._insideRealRoot(target))) {
      request.resume();
      return this._plain(response, 403, 'bad path');
    }

    let exists = false;
    let current = null;
    try {
      const stat = await fs.stat(target);
      if (stat.isDirectory()) {
        request.resume();
        return this._plain(response, 409, 'is a folder');
      }
      exists = true;
      current = await fs.readFile(target);
    } catch {
      exists = false;
    }
    const currentEtag = current ? etagOf(current) : null;

    const ifNone = request.headers['if-none-match'];
    if (ifNone && exists && etagMatches(ifNone, currentEtag)) {
      request.resume();
      return this._plain(response, 412, 'exists');
    }
    const ifMatch = request.headers['if-match'];
    if (ifMatch && String(ifMatch).trim() !== '*') {
      if (!exists || !etagMatches(ifMatch, currentEtag)) {
        request.resume();
        return this._plain(response, 412, 'etag');
      }
    }
    if (ifMatch && String(ifMatch).trim() === '*' && !exists) {
      request.resume();
      return this._plain(response, 412, 'etag');
    }

    let bytes;
    try {
      bytes = await this._readBody(request);
    } catch {
      return this._plain(response, 413, 'too large');
    }

    // 幂等：同名同内容不重复写。oplog 是内容寻址的，重复 PUT 很常见。
    if (exists && current && current.equals(bytes)) {
      response.statusCode = 204;
      response.setHeader('etag', currentEtag);
      return response.end();
    }

    await fs.mkdir(path.dirname(target), { recursive: true });
    if (!(await this._insideRealRoot(path.dirname(target)))) {
      return this._plain(response, 403, 'bad path');
    }
    const etag = etagOf(bytes);
    await this._withWriteLock(async () => {
      const temp = `${target}.tmp-${crypto.randomBytes(4).toString('hex')}`;
      await fs.writeFile(temp, bytes);
      try {
        // POSIX 上 rename 原子替换；Windows 不允许覆盖已存在的文件，退化成
        // 「先删后改名」（只在这一个文件上，且有进程内串行写）。
        await fs.rename(temp, target);
      } catch (error) {
        if (!['EEXIST', 'EPERM', 'EACCES', 'ENOTEMPTY'].includes(error?.code)) throw error;
        await fs.rm(target, { force: true });
        await fs.rename(temp, target);
      }
    });
    this.writeCount += 1;
    response.statusCode = exists ? 204 : 201;
    response.setHeader('etag', etag);
    response.end();
  }

  async _handleMkcol(response, segments) {
    const target = this._resolve(segments);
    if (!target || !(await this._insideRealRoot(target))) {
      return this._plain(response, 403, 'bad path');
    }
    if (target === path.resolve(this.directory)) {
      return this._plain(response, 405, 'exists');
    }
    let stat = null;
    try {
      stat = await fs.stat(target);
    } catch {
      stat = null;
    }
    if (stat?.isDirectory()) return this._plain(response, 405, 'exists');
    if (stat) return this._plain(response, 409, 'not a folder');
    await fs.mkdir(target, { recursive: true });
    return this._plain(response, 201, '');
  }

  async _handleDelete(response, segments) {
    const target = this._resolve(segments);
    if (!target || !(await this._insideRealRoot(target))) {
      return this._plain(response, 403, 'bad path');
    }
    if (target === path.resolve(this.directory)) {
      // 绝不能允许删掉整个共享根。
      return this._plain(response, 403, 'bad path');
    }
    let stat;
    try {
      stat = await fs.stat(target);
    } catch {
      return this._plain(response, 404, 'missing');
    }
    await fs.rm(target, { recursive: stat.isDirectory(), force: true });
    this.writeCount += 1;
    return this._plain(response, 204, '');
  }

  _readBody(request) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      let size = 0;
      request.on('data', (chunk) => {
        size += chunk.length;
        if (size > MAX_BODY) {
          reject(new Error('too large'));
          request.destroy();
          return;
        }
        chunks.push(chunk);
      });
      request.on('end', () => resolve(Buffer.concat(chunks)));
      request.on('error', reject);
    });
  }

  _withWriteLock(task) {
    const run = this._writeChain.then(task, task);
    this._writeChain = run.catch(() => undefined);
    return run;
  }

  _plain(response, status, message) {
    if (response.headersSent) return;
    response.statusCode = status;
    response.setHeader('content-type', 'text/plain; charset=utf-8');
    response.end(message ?? '');
  }

  _json(response, status, body) {
    if (response.headersSent) return;
    response.statusCode = status;
    response.setHeader('content-type', 'application/json; charset=utf-8');
    response.end(JSON.stringify(body));
  }
}

/* ------------------------------------------------------------------ */
/* XML helpers                                                         */
/* ------------------------------------------------------------------ */

function hrefForSegments(segments, isDirectory) {
  const pathPart = segments.map((segment) => encodeURIComponent(segment)).join('/');
  if (!pathPart) return '/';
  return `/${pathPart}${isDirectory ? '/' : ''}`;
}

function collectionXml(href) {
  return (
    `<d:response><d:href>${href}</d:href>` +
    '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype>' +
    '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
  );
}

function fileXml(href, stat) {
  const stamp = new Date(stat.mtimeMs).toUTCString();
  return (
    `<d:response><d:href>${href}</d:href>` +
    '<d:propstat><d:prop><d:resourcetype/>' +
    `<d:getcontentlength>${stat.size}</d:getcontentlength>` +
    `<d:getlastmodified>${stamp}</d:getlastmodified>` +
    `<d:getetag>"${stat.size}-${stat.mtimeMs}"</d:getetag>` +
    '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
  );
}

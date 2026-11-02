// @vitest-environment node
/**
 * 局域网 WebDAV 服务端（desktop/lan-server.mjs）。
 *
 * 这里只测协议里真正会让数据出问题的地方：
 *  - 路径穿越必须被拒，不能读到共享目录外面的文件；
 *  - 没带 `x-remindsync-key` 必须 403；
 *  - 同名同内容的 PUT 不重复写（oplog 是内容寻址的，重复上传很常见）；
 *  - 6 位配对码错误必须被拒，正确才发 secret。
 */

import { mkdtemp, readFile, rm } from 'node:fs/promises';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { LanServer, isPrivateAddress, resolveWithin } from '../desktop/lan-server.mjs';

const FINGERPRINT = 'ABCDE-12345';
const SECRET = 'test-lan-secret-0123456789';
const AUTH = `Basic ${Buffer.from(`remindsync:${SECRET}`).toString('base64')}`;
const KEY = FINGERPRINT;

let directory = '';
let server: InstanceType<typeof LanServer>;
let basePort = 0;

interface Reply {
  status: number;
  body: Buffer;
  headers: http.IncomingHttpHeaders;
}

function request(
  pathname: string,
  options: { method?: string; headers?: Record<string, string>; body?: string | Buffer } = {},
): Promise<Reply> {
  return new Promise((resolve, reject) => {
    const payload = options.body === undefined ? undefined : Buffer.isBuffer(options.body) ? options.body : Buffer.from(options.body);
    const req = http.request(
      {
        hostname: '127.0.0.1',
        port: basePort,
        path: pathname,
        method: options.method ?? 'GET',
        headers: {
          connection: 'close',
          ...(payload ? { 'content-length': String(payload.length) } : {}),
          ...(options.headers ?? {}),
        },
      },
      (res) => {
        const chunks: Buffer[] = [];
        res.on('data', (chunk: Buffer) => chunks.push(chunk));
        res.on('end', () => resolve({ status: res.statusCode ?? 0, body: Buffer.concat(chunks), headers: res.headers }));
      },
    );
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

beforeAll(async () => {
  directory = await mkdtemp(path.join(os.tmpdir(), 'remindsync-lan-'));
  server = new LanServer({
    directory,
    deviceId: 'phone-device-1',
    deviceName: '测试手机',
    fingerprint: FINGERPRINT,
    port: 0,
    hosts: ['127.0.0.1'],
  });
  server.allowClient(SECRET);
  await server.start();
  basePort = server.boundPort;
  await server.writeVault(JSON.stringify({ version: 1, label: 'lane-test' }));
});

afterAll(async () => {
  await server.stop();
  await rm(directory, { recursive: true, force: true });
});

describe('LAN server safety', () => {
  it('拒绝 ../vault.bin 这类路径穿越', async () => {
    // 根目录里确实有 vault.bin；如果 `..` 被放过，就会读到它。
    const traversal = await request('/%2e%2e/vault.bin', {
      headers: { authorization: AUTH, 'x-remindsync-key': KEY },
    });
    expect(traversal.status).toBe(403);

    const encoded = await request('/oplog/%2e%2e/%2e%2e/vault.bin', {
      headers: { authorization: AUTH, 'x-remindsync-key': KEY },
    });
    expect(encoded.status).toBe(403);

    // 纯函数也单独验一次，和 HTTP 层互不掩盖。
    expect(resolveWithin(directory, ['..', 'vault.bin'])).toBeNull();
    expect(resolveWithin(directory, ['.'])).toBeNull();
    expect(resolveWithin(directory, ['a/b'])).toBeNull();
    expect(resolveWithin(directory, ['a\\b'])).toBeNull();
  });

  it('没带 x-remindsync-key 的请求被拒（403）', async () => {
    const noKey = await request('/vault.bin', { headers: { authorization: AUTH } });
    expect(noKey.status).toBe(403);

    const wrongKey = await request('/vault.bin', {
      headers: { authorization: AUTH, 'x-remindsync-key': 'WRONG-KEY' },
    });
    expect(wrongKey.status).toBe(403);

    // 反向确认：带对了就能读到种进去的 vault。
    const ok = await request('/vault.bin', {
      headers: { authorization: AUTH, 'x-remindsync-key': KEY },
    });
    expect(ok.status).toBe(200);
    expect(JSON.parse(ok.body.toString('utf8')).label).toBe('lane-test');
  });

  it('PUT 同名同内容不重复写，不同内容才再写一次', async () => {
    const headers = { authorization: AUTH, 'x-remindsync-key': KEY };
    const target = '/oplog/same-content.bin';

    const first = await request(target, { method: 'PUT', headers, body: 'immutable-op' });
    expect(first.status).toBe(201);
    const afterFirst = server.writeCount;

    const second = await request(target, { method: 'PUT', headers, body: 'immutable-op' });
    expect(second.status).toBe(204);
    expect(server.writeCount).toBe(afterFirst);

    const changed = await request(target, { method: 'PUT', headers, body: 'different-op' });
    expect(changed.status).toBe(204);
    expect(server.writeCount).toBe(afterFirst + 1);
    expect((await readFile(path.join(directory, 'oplog', 'same-content.bin'), 'utf8'))).toBe('different-op');
  });

  it('If-None-Match: * 对已存在的文件回 412', async () => {
    const headers = { authorization: AUTH, 'x-remindsync-key': KEY, 'if-none-match': '*' };
    const reply = await request('/oplog/same-content.bin', { method: 'PUT', headers, body: 'anything' });
    expect(reply.status).toBe(412);
  });

  it('错误 6 位码被拒，正确码才换到 secret', async () => {
    const wrong = await request('/.remindsync/pair', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ code: '000000', deviceId: 'desktop', name: '电脑' }),
    });
    expect(wrong.status).toBe(403);

    const ok = await request('/.remindsync/pair', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ code: server.pairingCode, deviceId: 'desktop', name: '电脑' }),
    });
    expect(ok.status).toBe(200);
    const json = JSON.parse(ok.body.toString('utf8')) as { secret: string; fingerprint: string; deviceId: string };
    expect(json.secret.length).toBeGreaterThan(20);
    expect(json.fingerprint).toBe(FINGERPRINT);
    expect(json.deviceId).toBe('phone-device-1');
  });

  it('只接受私有网段/回环来源', () => {
    expect(isPrivateAddress('192.168.1.5')).toBe(true);
    expect(isPrivateAddress('10.0.0.4')).toBe(true);
    expect(isPrivateAddress('172.16.3.9')).toBe(true);
    expect(isPrivateAddress('172.31.3.9')).toBe(true);
    expect(isPrivateAddress('127.0.0.1')).toBe(true);
    expect(isPrivateAddress('::ffff:192.168.1.5')).toBe(true);
    expect(isPrivateAddress('8.8.8.8')).toBe(false);
    expect(isPrivateAddress('172.32.0.1')).toBe(false);
  });
});

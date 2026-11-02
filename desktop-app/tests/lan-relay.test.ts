// @vitest-environment node
/**
 * 桌面端真正走的路径：渲染进程 → 同源中继（server/relay.mjs）→ LAN 服务端。
 *
 * `connect-src 'self'` 不允许页面直接连 192.168.x.x，所以桌面端的 LAN 客户端
 * 必须经过本机中继。这条测试专门证明中继会把 `x-remindsync-key` 原样转发：
 * 服务端缺了这个头就是 403，能同步成功就说明头没丢。
 */

import { mkdtemp, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { WebdavClient } from '../src/core/webdav';
import { KDF_TEST, createVault, keyFingerprint } from '../src/core/crypto';
import { lanCheck, lanConfigFor, lanPair } from '../src/core/lan';
import type { LanPeer } from '../src/core/lan';
import { LanServer } from '../desktop/lan-server.mjs';
import { startRelay } from '../server/relay.mjs';

const SECRET = 'relay-lan-secret-0123456789';

let relay: ReturnType<typeof startRelay>;
let relayBase = '';
let lanServer: InstanceType<typeof LanServer>;
let directory = '';
let peer: LanPeer;

beforeAll(async () => {
  const created = await createVault('relay-lan-test', 'test', KDF_TEST);
  const fingerprint = await keyFingerprint(created.masterKey);

  directory = await mkdtemp(path.join(os.tmpdir(), 'remindsync-lan-relay-'));
  lanServer = new LanServer({
    directory,
    deviceId: 'phone-through-relay',
    deviceName: '手机',
    fingerprint,
    port: 0,
    hosts: ['127.0.0.1'],
  });
  lanServer.allowClient(SECRET);
  await lanServer.start();

  relay = startRelay({ port: 0, host: '127.0.0.1', quiet: true });
  if (!relay.server.listening) {
    await new Promise<void>((resolve, reject) => {
      relay.server.once('listening', () => resolve());
      relay.server.once('error', reject);
    });
  }
  const address = relay.server.address();
  const port = address && typeof address === 'object' ? address.port : 0;
  relayBase = `http://127.0.0.1:${port}`;

  peer = {
    deviceId: 'phone-through-relay',
    name: '手机',
    host: '127.0.0.1',
    port: lanServer.boundPort,
    secret: SECRET,
    keyFingerprint: fingerprint,
  };
});

afterAll(async () => {
  await new Promise<void>((resolve) => {
    relay.server.close(() => resolve());
    relay.server.closeAllConnections?.();
  });
  await lanServer.stop();
  await rm(directory, { recursive: true, force: true });
});

describe('LAN through the local relay', () => {
  it('中继转发 x-remindsync-key，WebDAV 子集可用', async () => {
    const config = lanConfigFor(peer, { mode: 'relay', relayBase });
    const client = new WebdavClient(config, { fetchImpl: fetch });

    await client.ensureCollection('');
    await client.put('probe.bin', new TextEncoder().encode('hello through relay'));
    const body = await client.get('probe.bin');
    expect(body && new TextDecoder().decode(body)).toBe('hello through relay');
    const entries = await client.list('');
    expect(entries.some((entry) => entry.name === 'probe.bin')).toBe(true);
    await client.delete('probe.bin');
    expect(await client.get('probe.bin')).toBeNull();
  });

  it('检查/配对也走中继，缺 key 的检查会被服务端拒绝', async () => {
    const checked = await lanCheck(peer, { mode: 'relay', relayBase });
    expect(checked.ok).toBe(true);

    const rejected = await lanCheck({ ...peer, keyFingerprint: 'WRONG-KEY' }, { mode: 'relay', relayBase });
    expect(rejected.ok).toBe(false);
    if (!rejected.ok) expect(rejected.messageKey).toBe('lan.error.rejected');

    const right = await lanPair({
      address: `127.0.0.1:${lanServer.boundPort}`,
      code: lanServer.pairingCode,
      localDeviceId: 'desktop-through-relay',
      localName: '电脑',
      localFingerprint: peer.keyFingerprint,
      options: { mode: 'relay', relayBase },
    });
    expect(right.peer?.name).toBe('手机');
    expect(right.peer?.keyFingerprint).toBe(peer.keyFingerprint);
  });
});

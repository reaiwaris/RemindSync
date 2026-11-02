// @vitest-environment node
/**
 * 局域网优先同步的端到端测试。
 *
 * 三个场景：
 *  1. 两台设备通过真实的 LAN WebDAV 服务端同步（协议和手机端一致）；
 *  2. 端口不通 → 自动回退 WebDAV，并把原因写进「最近问题」；
 *  3. 配对：错误 6 位码被拒、正确码换到 secret、之后 check 通过。
 */

import { mkdtemp, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { MemoryStore, MetaKey, mergeOps } from '../src/core/db';
import { SyncEngine } from '../src/core/sync';
import { KDF_TEST, createVault, deriveSubkeys, keyFingerprint } from '../src/core/crypto';
import { buildOp, createTaskEntries, firstKey, materializeTask, taskDocId } from '../src/core/crdt';
import { HlcClock } from '../src/core/hlc';
import { lanCheck, lanConfigFor, lanPair, selectLanPeer } from '../src/core/lan';
import type { LanPeer, LanSettings } from '../src/core/lan';
import type { Subkeys } from '../src/core/crypto';
import type { Vault, WebdavConfig } from '../src/core/types';
import { startMockWebdav } from './mock-webdav';
import type { MockWebdav } from './mock-webdav';
import { LanServer } from '../desktop/lan-server.mjs';

const SECRET = 'paired-device-secret-0123456789';

let mock: MockWebdav;
let vault: Vault;
let keys: Subkeys;
let fingerprint = '';
let directory = '';
let lanServer: InstanceType<typeof LanServer>;
let rootCounter = 0;

beforeAll(async () => {
  mock = await startMockWebdav();
  const created = await createVault('lan-sync-test-passphrase', 'test', KDF_TEST);
  vault = created.vault;
  keys = await deriveSubkeys(created.masterKey);
  fingerprint = await keyFingerprint(created.masterKey);

  directory = await mkdtemp(path.join(os.tmpdir(), 'remindsync-lan-sync-'));
  lanServer = new LanServer({
    directory,
    deviceId: 'phone-device',
    deviceName: '手机',
    fingerprint,
    port: 0,
    hosts: ['127.0.0.1'],
  });
  lanServer.allowClient(SECRET);
  await lanServer.start();
  await lanServer.writeVault(JSON.stringify(vault));
});

afterAll(async () => {
  await lanServer.stop();
  await rm(directory, { recursive: true, force: true });
  await mock.close();
});

function nextRoot(): string {
  rootCounter += 1;
  return `lan-test-${rootCounter}`;
}

function config(url: string, root: string): WebdavConfig {
  return { url, username: '', password: '', root, mode: 'direct' };
}

function lanPeer(): LanPeer {
  return {
    deviceId: 'phone-device',
    name: '手机',
    host: '127.0.0.1',
    port: lanServer.boundPort,
    secret: SECRET,
    keyFingerprint: fingerprint,
  };
}

function lanSettings(): LanSettings {
  return { enabled: true, peers: [lanPeer()] };
}

interface Device {
  store: MemoryStore;
  engine: SyncEngine;
  clock: HlcClock;
  deviceId: string;
}

function makeDevice(deviceId: string, deviceName: string, cfg: WebdavConfig, lan: LanSettings | null, selfPeer: LanPeer | null = null): Device {
  const store = new MemoryStore();
  let now = 1_700_000_000_000;
  const clock = new HlcClock({ deviceId, physicalNow: () => (now += 1000) });
  const engine = new SyncEngine({
    store,
    getConfig: () => cfg,
    getKeys: () => keys,
    getVault: () => vault,
    deviceId,
    deviceName,
    fetchImpl: fetch,
    getLan: () => lan,
    getFingerprint: async () => fingerprint,
    getSelfPeer: () => selfPeer,
    lanMode: 'direct',
    callbacks: { onState: () => undefined },
  });
  return { store, engine, clock, deviceId };
}

async function createTask(device: Device, title: string): Promise<string> {
  const id = `task-${title.replace(/\s+/g, '-')}-${device.engine ? 'lan' : 'x'}`;
  const op = buildOp(
    { deviceId: device.deviceId, clock: device.clock },
    taskDocId(id),
    'create',
    createTaskEntries({ id, listId: 'list-1', title, order: firstKey(), createdAt: Date.now() }),
  );
  await mergeOps(device.store, [op]);
  await device.store.outboxPut([op]);
  return id;
}

describe('LAN client configuration', () => {
  it('base URL 指向对端、root 为空、每个请求带 x-remindsync-key', () => {
    const peer = lanPeer();
    const cfg = lanConfigFor(peer, { mode: 'relay' });
    expect(cfg.url).toBe(`http://127.0.0.1:${lanServer.boundPort}`);
    expect(cfg.root).toBe('');
    expect(cfg.username).toBe('remindsync');
    expect(cfg.password).toBe(SECRET);
    expect(cfg.headers?.['x-remindsync-key']).toBe(fingerprint);
    expect(cfg.mode).toBe('relay');

    expect(selectLanPeer({ enabled: false, peers: [peer] }, fingerprint)).toBeNull();
    expect(selectLanPeer({ enabled: true, peers: [peer] }, 'WRONG-FINGERPRINT')).toBeNull();
    expect(selectLanPeer({ enabled: true, peers: [peer] }, fingerprint)?.deviceId).toBe('phone-device');
  });
});

describe('LAN-first sync', () => {
  it('两台设备通过 LAN WebDAV 服务端同步（同一份加密协议）', async () => {
    const cfg = config(mock.url, nextRoot());
    const desktop = makeDevice('dddddddddddddddd', '电脑', cfg, lanSettings());
    const phone = makeDevice('pppppppppppppppp', '手机', cfg, lanSettings());

    const id = await createTask(desktop, '局域网测试任务');
    await desktop.engine.syncNow('test');
    expect(desktop.engine.getState().status).toBe('synced');
    expect(desktop.engine.getState().transport).toBe('lan');
    expect(desktop.engine.getState().transportName).toBe('手机');

    // 手机从同一个 LAN 共享目录拉回来 —— 数据、文件名、加密信封都和 WebDAV 一致。
    await phone.engine.syncNow('test');
    expect(phone.engine.getState().status).toBe('synced');
    const doc = await phone.store.getDoc(taskDocId(id));
    expect(doc).toBeTruthy();
    expect(materializeTask(doc!).title).toBe('局域网测试任务');

    // 网盘全程没参与。
    expect([...mock.files.keys()].filter((file) => file.endsWith('/manifest.bin'))).toHaveLength(0);
  });

  it('LAN 端口不通 → 回退 WebDAV，并记录回退原因', async () => {
    const cfg = config(mock.url, nextRoot());
    const unreachable: LanPeer = {
      deviceId: 'missing-phone',
      name: '不在线的手机',
      host: '127.0.0.1',
      port: 1,
      secret: 'never-used-secret-0123456789',
      keyFingerprint: fingerprint,
    };
    const desktop = makeDevice('eeeeeeeeeeeeeeee', '电脑', cfg, { enabled: true, peers: [unreachable] });
    await createTask(desktop, '回退也要传上去');

    await desktop.engine.syncNow('test');
    const state = desktop.engine.getState();
    expect(state.status).toBe('synced');
    expect(state.transport).toBe('remote');
    expect(state.problems?.some((problem) => problem.messageKey === 'sync.log.lan_fallback')).toBe(true);
    expect(state.problems?.some((problem) => problem.messageKey === 'lan.error.unreachable')).toBe(true);
    // 数据确实到了 WebDAV，而不是只写在本地。
    expect(mock.files.has(`/${cfg.root}/manifest.bin`)).toBe(true);
    expect((await desktop.store.outboxAll()).length).toBe(0);
    // 回退原因也留在诊断日志里。
    expect(state.log.some((entry) => entry.messageKey === 'sync.log.lan_fallback')).toBe(true);
    expect(await desktop.store.getMeta(MetaKey.manifest)).toBeTruthy();
  });

  it('错误 6 位码被拒；正确码换到 secret，之后 check 通过', async () => {
    const wrong = await lanPair({
      address: `127.0.0.1:${lanServer.boundPort}`,
      code: '000000',
      localDeviceId: 'dddddddddddddddd',
      localName: '电脑',
      localFingerprint: fingerprint,
      options: { mode: 'direct', fetchImpl: fetch },
    });
    expect(wrong.peer).toBeNull();
    expect(wrong.messageKey).toBe('lan.error.wrong_code');

    const right = await lanPair({
      address: `127.0.0.1:${lanServer.boundPort}`,
      code: lanServer.pairingCode,
      localDeviceId: 'dddddddddddddddd',
      localName: '电脑',
      localFingerprint: fingerprint,
      options: { mode: 'direct', fetchImpl: fetch },
    });
    expect(right.peer).not.toBeNull();
    expect(right.peer?.name).toBe('手机');
    expect(right.peer?.secret.length).toBeGreaterThan(20);
    expect(right.peer?.keyFingerprint).toBe(fingerprint);

    const checked = await lanCheck(right.peer!, { mode: 'direct', fetchImpl: fetch });
    expect(checked.ok).toBe(true);
  });
});

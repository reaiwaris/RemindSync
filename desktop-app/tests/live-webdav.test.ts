// @vitest-environment node
/**
 * Live integration test against a real WebDAV account.
 *
 * Skipped unless credentials are supplied, so the normal suite stays hermetic:
 *
 *   $env:RS_DAV_URL='https://dav.jianguoyun.com/dav'
 *   $env:RS_DAV_USER='you@example.com'
 *   $env:RS_DAV_PASS='app-password'
 *   $env:RS_RELAY='http://127.0.0.1:8787'     # optional: go through the relay
 *   npx vitest run tests/live-webdav.test.ts
 *
 * It creates an isolated folder, pushes encrypted data from "device A", reads it
 * back on "device B", verifies the server only ever saw ciphertext, then cleans
 * up after itself.
 */

import { afterAll, describe, expect, it } from 'vitest';
import { MemoryStore, MetaKey, mergeOps } from '../src/core/db';
import { SyncEngine, PATHS } from '../src/core/sync';
import { KDF_TEST, createVault, deriveSubkeys, fileNameFor, openJson } from '../src/core/crypto';
import { buildOp, createTaskEntries, firstKey, materializeTask, taskDocId } from '../src/core/crdt';
import { HlcClock } from '../src/core/hlc';
import { WebdavClient } from '../src/core/webdav';
import type { Manifest, Op, WebdavConfig } from '../src/core/types';
import type { Subkeys } from '../src/core/crypto';

const url = process.env.RS_DAV_URL ?? '';
const username = process.env.RS_DAV_USER ?? '';
const password = process.env.RS_DAV_PASS ?? '';
const relayBase = process.env.RS_RELAY ?? '';
const root = `rs-live-${Date.now().toString(36)}`;
const TITLE = 'LIVE-CHECK 和张总 review 方案';

const live = Boolean(url && username && password);

describe.skipIf(!live)('live WebDAV sync', () => {
  let config: WebdavConfig;
  let vault: Awaited<ReturnType<typeof createVault>>['vault'];
  let keys: Subkeys;
  const created: string[] = [];

  afterAll(async () => {
    if (!live) return;
    // Best-effort cleanup: remove the files this test created, then the folder.
    const client = new WebdavClient(config, { fetchImpl: fetch });
    for (const name of created) await client.delete(name).catch(() => undefined);
    await client.delete(PATHS.manifest).catch(() => undefined);
    await client.delete(PATHS.vault).catch(() => undefined);
    await client.delete('').catch(() => undefined);
  });

  it('pushes encrypted data and reads it back on a second device', async () => {
    config = { url, username, password, root, mode: relayBase ? 'relay' : 'direct', relayBase };
    const created_ = await createVault('live-check-passphrase', 'live', KDF_TEST);
    vault = created_.vault;
    keys = await deriveSubkeys(created_.masterKey);
    const deviceA = 'aaaaaaaaaaaaaaaa';
    const deviceB = 'bbbbbbbbbbbbbbbb';

    const makeDevice = (deviceId: string) => {
      const store = new MemoryStore();
      let now = Date.now();
      const clock = new HlcClock({ deviceId, physicalNow: () => (now += 1000) });
      const engine = new SyncEngine({
        store,
        getConfig: () => config,
        getKeys: () => keys,
        getVault: () => vault,
        deviceId,
        deviceName: `live-${deviceId.slice(0, 2)}`,
        fetchImpl: fetch,
        callbacks: { onState: () => undefined, onObserveHlc: (hlc) => clock.observe(hlc) },
      });
      return { store, engine, clock };
    };

    const a = makeDevice(deviceA);
    const id = 'live-task-1';
    const op = buildOp(
      { deviceId: deviceA, clock: a.clock },
      taskDocId(id),
      'create',
      createTaskEntries({ id, listId: 'live-list', title: TITLE, order: firstKey(), createdAt: Date.now() }),
    );
    await mergeOps(a.store, [op]);
    await a.store.outboxPut([op]);

    await a.engine.syncNow('live');
    expect(a.engine.getState().status).toBe('synced');
    expect(a.engine.getState().pendingCount).toBe(0);

    // The server must hold only ciphertext under hashed file names.
    const client = new WebdavClient(config, { fetchImpl: fetch });
    const manifestBytes = await client.get(PATHS.manifest);
    expect(manifestBytes).toBeTruthy();
    expect(new TextDecoder().decode(manifestBytes as Uint8Array)).not.toContain('LIVE-CHECK');

    const manifest = (await a.store.getMeta<Manifest>(MetaKey.manifest)) as Manifest;
    const opIds = Object.keys(manifest.oplogIndex);
    expect(opIds.length).toBeGreaterThan(0);
    for (const opId of opIds) {
      const name = await fileNameFor(keys.name, `oplog/${opId}`);
      expect(name).toMatch(/^[a-z2-7]{26}\.bin$/);
      created.push(`${PATHS.oplogDir}/${name}`);
      const body = await client.get(`${PATHS.oplogDir}/${name}`);
      expect(body).toBeTruthy();
      const text = new TextDecoder().decode(body as Uint8Array);
      expect(text).not.toContain('LIVE-CHECK');
      expect(text).not.toContain('review');
      const restored = await openJson<Op>(keys.content, body as Uint8Array);
      expect(restored.opId).toBe(opId);
    }

    // Device B only has the vault + the passphrase, and still recovers everything.
    const b = makeDevice(deviceB);
    await b.engine.syncNow('live');
    expect(b.engine.getState().status).toBe('synced');
    const doc = await b.store.getDoc(taskDocId(id));
    expect(doc).toBeTruthy();
    expect(materializeTask(doc as NonNullable<typeof doc>).title).toBe(TITLE);
  }, 120_000);
});

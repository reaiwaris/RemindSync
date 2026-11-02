/**
 * A headless desktop client, used by the two-client sync test.
 *
 * This is not a mock: it drives the very same code the desktop app runs —
 * `src/core/sync.ts` for the sync, `src/core/crypto.ts` for the vault, the real
 * `WebdavClient` for the network. The phone (the Flutter app) talks to the same
 * WebDAV host in the same test, so the two of them prove the protocol against
 * each other rather than against a stub.
 *
 * Usage:
 *   vite-node scripts/e2e/desktop-client.ts --url <dav> --root <folder> \
 *       --state <file> --step bootstrap|sync|add [--title "…"]
 *
 * Every step prints one JSON object on stdout.
 */

import fs from 'node:fs';
import path from 'node:path';
import { MemoryStore, mergeOps } from '../../src/core/db';
import { SyncEngine, PATHS, pushVault } from '../../src/core/sync';
import { KDF_TEST, createVault, deriveSubkeys, fileNameFor, unlockVault } from '../../src/core/crypto';
import { buildOp, createTaskEntries, diffTask, firstKey, materializeList, materializeTask, taskDocId } from '../../src/core/crdt';
import { HlcClock } from '../../src/core/hlc';
import type { Op, Vault, WebdavConfig } from '../../src/core/types';

interface Args {
  url: string;
  root: string;
  state: string;
  step: string;
  title?: string;
  id?: string;
  addTag?: string;
  removeTag?: string;
  skew?: string;
  passphrase: string;
}

function parseArgs(argv: string[]): Args {
  const out: Record<string, string> = {};
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (!token.startsWith('--')) continue;
    const key = token.slice(2);
    const next = argv[i + 1];
    if (next === undefined || next.startsWith('--')) {
      out[key] = 'true';
    } else {
      out[key] = next;
      i += 1;
    }
  }
  return {
    url: out.url ?? '',
    root: out.root ?? 'remindsync',
    state: out.state ?? '',
    step: out.step ?? 'sync',
    title: out.title,
    id: out.id,
    addTag: out.addTag,
    removeTag: out.removeTag,
    skew: out.skew,
    passphrase: out.passphrase ?? 'remindsync-e2e-passphrase',
  };
}

interface State {
  vault: Vault;
  passphrase: string;
  deviceId: string;
  deviceName: string;
}

function readState(file: string): State | null {
  if (!file || !fs.existsSync(file)) return null;
  return JSON.parse(fs.readFileSync(file, 'utf8')) as State;
}

function writeState(file: string, state: State): void {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(state, null, 2));
}

function configOf(args: Args): WebdavConfig {
  return { url: args.url, username: '', password: '', root: args.root, mode: 'direct' };
}

async function main(): Promise<void> {
  const args = parseArgs(process.argv.slice(2));
  if (!args.url) {
    process.stdout.write(JSON.stringify({ ok: false, error: 'missing --url' }) + '\n');
    process.exit(2);
  }

  const config = configOf(args);
  let state = readState(args.state);
  let recoveryWords: string[] = [];

  if (args.step === 'bootstrap' || !state) {
    const created = await createVault(args.passphrase, 'e2e-desktop', KDF_TEST);
    state = {
      vault: created.vault,
      passphrase: args.passphrase,
      deviceId: 'desktop0000000001',
      deviceName: 'e2e-desktop',
    };
    recoveryWords = created.recoveryWords;
    if (args.state) writeState(args.state, state);
    // Publish the vault so the other device can unlock it.
    await pushVault(config, state.vault);
  }

  const masterKey = await unlockVault(state.vault, state.passphrase);
  const keys = await deriveSubkeys(masterKey);
  const store = new MemoryStore();
  const clock = new HlcClock({ deviceId: state.deviceId, physicalNow: () => Date.now() + Number(args.skew ?? 0) });
  const engine = new SyncEngine({
    store,
    getConfig: () => config,
    getKeys: () => keys,
    getVault: () => state!.vault,
    deviceId: state.deviceId,
    deviceName: state.deviceName,
    fetchImpl: fetch,
    callbacks: {
      onState: () => undefined,
      onObserveHlc: (hlc) => clock.observe(hlc),
    },
  });

  if (args.step === 'add') {
    const title = args.title ?? '桌面新建的任务';
    const id = `desktop-${Date.now().toString(36)}`;
    const op = buildOp(
      { deviceId: state.deviceId, clock },
      taskDocId(id),
      'create',
      createTaskEntries({
        id,
        listId: '工作',
        title,
        order: firstKey(),
        createdAt: Date.now(),
        due: { at: Date.now() + 3600_000, isAllDay: false, tz: null },
        priority: 'high',
        tags: ['桌面'],
      }),
    );
    await mergeOps(store, [op]);
    await store.outboxPut([op]);
  }

  await engine.syncNow('e2e');

  if (args.step === 'tag' && args.id) {
    // 先同步一次（把远端文档拉下来），改完再推一次。
    const doc = await store.getDoc(taskDocId(args.id));
    if (doc) {
      const before = materializeTask(doc).tags;
      const after = before
        .filter((tag) => tag !== args.removeTag)
        .concat(args.addTag ? [args.addTag] : []);
      const entries = diffTask(doc, { tags: after });
      if (entries.length > 0) {
        const op = buildOp(
          { deviceId: state.deviceId, clock },
          taskDocId(args.id),
          'update',
          entries,
        );
        await mergeOps(store, [op]);
        await store.outboxPut([op]);
        await engine.syncNow('e2e');
      }
    }
  }


  const tasks = (await store.allDocs())
    .map((doc) => materializeTask(doc))
    .filter((task) => task.title.length > 0 && task.deleted !== true)
    .map((task) => ({
      id: task.id,
      title: task.title,
      listId: task.listId,
      priority: task.priority,
      dueAt: task.due?.at ?? null,
      tags: task.tags,
    }));

  // 清单也报出来：手机建的清单能不能到电脑端，是这一轮要验证的事。
  const lists = (await store.allDocs())
    .filter((doc) => doc.id.startsWith('l:'))
    .map((doc) => materializeList(doc))
    .filter((list) => list.deleted !== true)
    .map((list) => ({ id: list.id, name: list.name }));

  const payload = JSON.stringify({
    ok: true,
    step: args.step,
    recoveryWords,
    fingerprint: Buffer.from(keys.content.slice(0, 5)).toString('hex').toUpperCase(),
    tasks,
    lists,
  });
  // The engine keeps a polling timer alive, so the process would never end on
  // its own; write the result out and leave.
  process.stdout.write(payload + '\n', () => process.exit(0));
}

main().catch((error) => {
  process.stdout.write(
    JSON.stringify({ ok: false, error: String(error && error.stack ? error.stack : error) }) + '\n',
    () => process.exit(1),
  );
});

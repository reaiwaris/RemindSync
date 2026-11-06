/**
 * Local storage. IndexedDB is the browser's real database: we keep one record
 * per *document* (not per row), the immutable op outbox, and the set of applied
 * op ids that makes remote replay idempotent.
 *
 * Everything here is plaintext-at-rest by design: the data on the user's device
 * is protected by the OS user account, exactly like a local-only app. The
 * ciphertext exists only on the WebDAV server. A memory implementation backs
 * private-mode browsers and the unit tests.
 */

import { applyOp, emptyDoc } from './crdt';
import type { DeviceRecord, DocRecord, KeyWrap, Manifest, Op, Vault, WebdavConfig } from './types';

export interface FiredRecord {
  id: string;
  taskId: string;
  reminderId: string;
  fireAt: number;
  firedAt: number;
}

export interface DataStore {
  readonly kind: 'indexeddb' | 'memory';
  getMeta<T>(key: string): Promise<T | undefined>;
  setMeta<T>(key: string, value: T): Promise<void>;
  delMeta(key: string): Promise<void>;
  allDocs(): Promise<DocRecord[]>;
  getDoc(id: string): Promise<DocRecord | undefined>;
  putDocs(docs: DocRecord[]): Promise<void>;
  deleteDoc(id: string): Promise<void>;
  outboxAll(): Promise<Op[]>;
  outboxPut(ops: Op[]): Promise<void>;
  outboxRemove(opIds: string[]): Promise<void>;
  appliedAll(): Promise<Set<string>>;
  appliedAdd(opIds: string[]): Promise<void>;
  appliedClear(): Promise<void>;
  firedAll(): Promise<FiredRecord[]>;
  firedPut(records: FiredRecord[]): Promise<void>;
  firedClear(): Promise<void>;
  wipe(): Promise<void>;
  close(): void;
}

/* ------------------------------------------------------------------ */
/* Meta keys (single source of truth for their names)                  */
/* ------------------------------------------------------------------ */

export const MetaKey = {
  vault: 'vault',
  deviceId: 'deviceId',
  deviceName: 'deviceName',
  theme: 'theme',
  locale: 'locale',
  density: 'density',
  weekStart: 'weekStart',
  notificationSound: 'notificationSound',
  /**
   * The automatic-unlock secret, used on platforms without an OS keyring
   * (browser, Android). Stored alongside the (already encrypted) data, which
   * means it protects against being asked for a passphrase — not against someone
   * who can read the app's storage on a compromised device.
   */
  deviceSecret: 'deviceSecret',
  webdav: 'webdav',
  /** 局域网优先开关 + 已配对设备（LanSettings）。 */
  lan: 'lan',
  /** 「及时同步」：可见时每 5 分钟只查一次 manifest（默认开）。 */
  quickSync: 'quickSync',
  manifest: 'manifest',
  lastSyncedAt: 'lastSyncedAt',
  presence: 'presence',
  clock: 'clock',
  onboarded: 'onboarded',
  notifications: 'notifications',
  license: 'license',
  licenseTrial: 'licenseTrial',
  plan: 'plan',
  ai: 'ai',
} as const;

export interface StoredNotificationPrefs {
  enabled: boolean;
  askPermission: boolean;
}

export async function loadVault(store: DataStore): Promise<Vault | null> {
  return (await store.getMeta<Vault>(MetaKey.vault)) ?? null;
}

export function wrapOf(vault: Vault, type: KeyWrap['type']): KeyWrap | undefined {
  return vault.wraps.find((w) => w.type === type);
}

export async function loadWebdav(store: DataStore): Promise<WebdavConfig | null> {
  return (await store.getMeta<WebdavConfig>(MetaKey.webdav)) ?? null;
}

export async function loadManifest(store: DataStore): Promise<Manifest | null> {
  return (await store.getMeta<Manifest>(MetaKey.manifest)) ?? null;
}

export async function loadDevices(store: DataStore): Promise<DeviceRecord[]> {
  return (await store.getMeta<DeviceRecord[]>(MetaKey.presence)) ?? [];
}

/* ------------------------------------------------------------------ */
/* Shared merge helper                                                 */
/* ------------------------------------------------------------------ */

export interface MergeOutcome {
  merged: number;
  changedDocs: string[];
  changedKeys: Map<string, string[]>;
}

/** Apply ops to the store's documents, skipping ids already applied. */
export async function mergeOps(store: DataStore, ops: Op[], alreadyApplied?: Set<string>): Promise<MergeOutcome> {
  const outcome: MergeOutcome = { merged: 0, changedDocs: [], changedKeys: new Map() };
  if (ops.length === 0) return outcome;
  const applied = alreadyApplied ?? (await store.appliedAll());
  const docs = new Map<string, DocRecord>();
  for (const doc of await store.allDocs()) docs.set(doc.id, doc);
  const fresh: string[] = [];

  for (const op of ops) {
    if (applied.has(op.opId)) continue;
    let doc = docs.get(op.docId);
    if (!doc) {
      doc = emptyDoc(op.docId);
      docs.set(op.docId, doc);
    }
    const result = applyOp(doc, op);
    fresh.push(op.opId);
    outcome.merged += 1;
    if (result.changed) {
      if (!outcome.changedDocs.includes(op.docId)) outcome.changedDocs.push(op.docId);
      const keys = outcome.changedKeys.get(op.docId) ?? [];
      for (const key of result.changedKeys) if (!keys.includes(key)) keys.push(key);
      outcome.changedKeys.set(op.docId, keys);
    }
  }

  if (fresh.length > 0) {
    await store.putDocs([...docs.values()].filter((d) => outcome.changedDocs.includes(d.id) || docs.has(d.id)));
    await store.appliedAdd(fresh);
  }
  return outcome;
}

/* ------------------------------------------------------------------ */
/* IndexedDB implementation                                            */
/* ------------------------------------------------------------------ */

const DB_NAME = 'remindsync';
const DB_VERSION = 1;
const S = { meta: 'meta', docs: 'docs', outbox: 'outbox', applied: 'applied', fired: 'fired' } as const;

function req<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error ?? new Error('indexeddb error'));
  });
}

function txDone(tx: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onerror = () => reject(tx.error ?? new Error('transaction failed'));
    tx.onabort = () => reject(tx.error ?? new Error('transaction aborted'));
  });
}

class IdbStore implements DataStore {
  readonly kind = 'indexeddb' as const;

  constructor(private readonly db: IDBDatabase) {}

  static async open(): Promise<IdbStore> {
    const open = indexedDB.open(DB_NAME, DB_VERSION);
    open.onupgradeneeded = () => {
      const db = open.result;
      if (!db.objectStoreNames.contains(S.meta)) db.createObjectStore(S.meta, { keyPath: 'key' });
      if (!db.objectStoreNames.contains(S.docs)) db.createObjectStore(S.docs, { keyPath: 'id' });
      if (!db.objectStoreNames.contains(S.outbox)) db.createObjectStore(S.outbox, { keyPath: 'opId' });
      if (!db.objectStoreNames.contains(S.applied)) db.createObjectStore(S.applied, { keyPath: 'opId' });
      if (!db.objectStoreNames.contains(S.fired)) db.createObjectStore(S.fired, { keyPath: 'id' });
    };
    return new IdbStore(await req(open));
  }

  private store(name: string, mode: IDBTransactionMode): IDBObjectStore {
    return this.db.transaction(name, mode).objectStore(name);
  }

  async getMeta<T>(key: string): Promise<T | undefined> {
    const row = await req<{ key: string; value: T } | undefined>(this.store(S.meta, 'readonly').get(key));
    return row?.value;
  }

  async setMeta<T>(key: string, value: T): Promise<void> {
    const tx = this.db.transaction(S.meta, 'readwrite');
    tx.objectStore(S.meta).put({ key, value });
    await txDone(tx);
  }

  async delMeta(key: string): Promise<void> {
    const tx = this.db.transaction(S.meta, 'readwrite');
    tx.objectStore(S.meta).delete(key);
    await txDone(tx);
  }

  async allDocs(): Promise<DocRecord[]> {
    return req<DocRecord[]>(this.store(S.docs, 'readonly').getAll());
  }

  async getDoc(id: string): Promise<DocRecord | undefined> {
    return req<DocRecord | undefined>(this.store(S.docs, 'readonly').get(id));
  }

  async putDocs(docs: DocRecord[]): Promise<void> {
    if (docs.length === 0) return;
    const tx = this.db.transaction(S.docs, 'readwrite');
    for (const doc of docs) tx.objectStore(S.docs).put(doc);
    await txDone(tx);
  }

  async deleteDoc(id: string): Promise<void> {
    const tx = this.db.transaction(S.docs, 'readwrite');
    tx.objectStore(S.docs).delete(id);
    await txDone(tx);
  }

  async outboxAll(): Promise<Op[]> {
    const ops = await req<Op[]>(this.store(S.outbox, 'readonly').getAll());
    return ops.sort((a, b) => a.ts - b.ts);
  }

  async outboxPut(ops: Op[]): Promise<void> {
    if (ops.length === 0) return;
    const tx = this.db.transaction(S.outbox, 'readwrite');
    for (const op of ops) tx.objectStore(S.outbox).put(op);
    await txDone(tx);
  }

  async outboxRemove(opIds: string[]): Promise<void> {
    if (opIds.length === 0) return;
    const tx = this.db.transaction(S.outbox, 'readwrite');
    for (const id of opIds) tx.objectStore(S.outbox).delete(id);
    await txDone(tx);
  }

  async appliedAll(): Promise<Set<string>> {
    const rows = await req<Array<{ opId: string }>>(this.store(S.applied, 'readonly').getAll());
    return new Set(rows.map((r) => r.opId));
  }

  async appliedAdd(opIds: string[]): Promise<void> {
    if (opIds.length === 0) return;
    const tx = this.db.transaction(S.applied, 'readwrite');
    for (const opId of opIds) tx.objectStore(S.applied).put({ opId, at: Date.now() });
    await txDone(tx);
  }

  async appliedClear(): Promise<void> {
    const tx = this.db.transaction(S.applied, 'readwrite');
    tx.objectStore(S.applied).clear();
    await txDone(tx);
  }

  async firedAll(): Promise<FiredRecord[]> {
    return req<FiredRecord[]>(this.store(S.fired, 'readonly').getAll());
  }

  async firedPut(records: FiredRecord[]): Promise<void> {
    if (records.length === 0) return;
    const tx = this.db.transaction(S.fired, 'readwrite');
    for (const record of records) tx.objectStore(S.fired).put(record);
    await txDone(tx);
  }

  async firedClear(): Promise<void> {
    const tx = this.db.transaction(S.fired, 'readwrite');
    tx.objectStore(S.fired).clear();
    await txDone(tx);
  }

  async wipe(): Promise<void> {
    const tx = this.db.transaction([S.meta, S.docs, S.outbox, S.applied, S.fired], 'readwrite');
    for (const name of Object.values(S)) tx.objectStore(name).clear();
    await txDone(tx);
  }

  close(): void {
    this.db.close();
  }
}

/* ------------------------------------------------------------------ */
/* Memory implementation                                               */
/* ------------------------------------------------------------------ */

export class MemoryStore implements DataStore {
  readonly kind = 'memory' as const;
  private meta = new Map<string, unknown>();
  private docs = new Map<string, DocRecord>();
  private outbox = new Map<string, Op>();
  private applied = new Set<string>();
  private fired = new Map<string, FiredRecord>();

  async getMeta<T>(key: string): Promise<T | undefined> {
    return this.meta.get(key) as T | undefined;
  }

  async setMeta<T>(key: string, value: T): Promise<void> {
    this.meta.set(key, value);
  }

  async delMeta(key: string): Promise<void> {
    this.meta.delete(key);
  }

  async allDocs(): Promise<DocRecord[]> {
    return [...this.docs.values()].map((d) => structuredClone(d));
  }

  async getDoc(id: string): Promise<DocRecord | undefined> {
    const doc = this.docs.get(id);
    return doc ? structuredClone(doc) : undefined;
  }

  async putDocs(docs: DocRecord[]): Promise<void> {
    for (const doc of docs) this.docs.set(doc.id, structuredClone(doc));
  }

  async deleteDoc(id: string): Promise<void> {
    this.docs.delete(id);
  }

  async outboxAll(): Promise<Op[]> {
    return [...this.outbox.values()].sort((a, b) => a.ts - b.ts);
  }

  async outboxPut(ops: Op[]): Promise<void> {
    for (const op of ops) this.outbox.set(op.opId, structuredClone(op));
  }

  async outboxRemove(opIds: string[]): Promise<void> {
    for (const id of opIds) this.outbox.delete(id);
  }

  async appliedAll(): Promise<Set<string>> {
    return new Set(this.applied);
  }

  async appliedAdd(opIds: string[]): Promise<void> {
    for (const id of opIds) this.applied.add(id);
  }

  async appliedClear(): Promise<void> {
    this.applied.clear();
  }

  async firedAll(): Promise<FiredRecord[]> {
    return [...this.fired.values()];
  }

  async firedPut(records: FiredRecord[]): Promise<void> {
    for (const record of records) this.fired.set(record.id, { ...record });
  }

  async firedClear(): Promise<void> {
    this.fired.clear();
  }

  async wipe(): Promise<void> {
    this.meta.clear();
    this.docs.clear();
    this.outbox.clear();
    this.applied.clear();
    this.fired.clear();
  }

  close(): void {
    /* nothing to release */
  }
}

/* ------------------------------------------------------------------ */

export async function openStore(): Promise<DataStore> {
  if (typeof indexedDB !== 'undefined') {
    try {
      return await IdbStore.open();
    } catch {
      /* private mode / blocked storage — fall through */
    }
  }
  return new MemoryStore();
}

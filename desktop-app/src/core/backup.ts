/**
 * Encrypted backup file.
 *
 * A backup has to survive the loss of the WebDAV account *and* of the browser
 * profile, so it is a single self-contained file: Argon2id over a user-supplied
 * passphrase (independent of the vault passphrase, so a leaked backup does not
 * expose the live vault), then XChaCha20-Poly1305 over the whole document set.
 *
 * Restore is a CRDT merge, never a replace: importing an old backup can only
 * add or update fields that are genuinely newer, so it cannot clobber work done
 * after the backup was taken.
 */

import { KDF_DEFAULT, deriveKek, newKdfParams, openJson, ready, sealJson, wipe } from './crypto';
import type { KdfParams } from './types';
import { mergeDoc, emptyDoc } from './crdt';
import { MetaKey } from './db';
import type { DataStore } from './db';
import type { BackupPayload, DeviceId, DocRecord, Manifest } from './types';

export const BACKUP_MAGIC = 'remindsync-backup';
export const BACKUP_VERSION = 1;

interface BackupFile {
  magic: string;
  version: number;
  createdAt: number;
  deviceId: DeviceId;
  kdf: KdfParams;
  /** base64 of the sealed payload. */
  data: string;
}

export interface BackupStats {
  docs: number;
  tasks: number;
  lists: number;
  bytes: number;
}

export interface BackupSettings {
  theme?: string;
  locale?: string;
  density?: string;
  weekStart?: string;
}

export async function createBackup(
  store: DataStore,
  passphrase: string,
  deviceId: DeviceId,
  settings: BackupSettings = {},
  kdfBase: Omit<KdfParams, 'salt'> = KDF_DEFAULT,
): Promise<{ text: string; stats: BackupStats }> {
  // libsodium must be initialised before its base64 helpers and salt length are
  // usable — importing this module does not guarantee that on the web.
  await ready();
  const docs = await store.allDocs();
  const manifest = await store.getMeta<Manifest>(MetaKey.manifest);
  const payload: BackupPayload & { settings?: BackupSettings } = {
    kind: 'remindsync-backup',
    version: 1,
    exportedAt: Date.now(),
    deviceId,
    docs: docs.filter((d) => d.id.startsWith('t:')),
    lists: docs.filter((d) => d.id.startsWith('l:')),
    manifest: manifest ?? null,
    settings,
  };

  const kdf = newKdfParams(kdfBase);
  const key = await deriveKek(passphrase, kdf);
  try {
    const sealed = await sealJson(key, payload, { pad: false });
    const file: BackupFile = {
      magic: BACKUP_MAGIC,
      version: BACKUP_VERSION,
      createdAt: Date.now(),
      deviceId,
      kdf,
      data: bytesToBase64(sealed),
    };
    const text = JSON.stringify(file, null, 2);
    return {
      text,
      stats: {
        docs: docs.length,
        tasks: payload.docs.length,
        lists: payload.lists.length,
        bytes: new TextEncoder().encode(text).length,
      },
    };
  } finally {
    wipe(key);
  }
}

export interface RestoreResult {
  tasks: number;
  lists: number;
  changed: number;
  merged: number;
  exportedAt: number;
}

export async function restoreBackup(store: DataStore, text: string, passphrase: string): Promise<RestoreResult> {
  await ready();
  let file: BackupFile;
  try {
    file = JSON.parse(text) as BackupFile;
  } catch {
    throw new BackupError('backup.import_failed', 'not a JSON file');
  }
  if (file.magic !== BACKUP_MAGIC) throw new BackupError('backup.import_failed', 'wrong magic');
  if (file.version > BACKUP_VERSION) throw new BackupError('error.unsupported', `version ${file.version}`);
  if (!file.kdf || !file.data) throw new BackupError('error.corrupt', 'missing fields');

  const key = await deriveKek(passphrase, file.kdf);
  let payload: BackupPayload & { settings?: BackupSettings };
  try {
    payload = await openJson<BackupPayload & { settings?: BackupSettings }>(key, base64ToBytes(file.data));
  } catch {
    throw new BackupError('error.wrong_pass', 'cannot decrypt backup');
  } finally {
    wipe(key);
  }
  if (payload.kind !== 'remindsync-backup') throw new BackupError('backup.import_failed', 'wrong payload kind');

  const incoming = [...(payload.lists ?? []), ...(payload.docs ?? [])];
  const existing = new Map<string, DocRecord>();
  for (const doc of await store.allDocs()) existing.set(doc.id, doc);

  const touched: DocRecord[] = [];
  let changed = 0;
  for (const doc of incoming) {
    let target = existing.get(doc.id);
    if (!target) {
      target = emptyDoc(doc.id);
      existing.set(doc.id, target);
    }
    const result = mergeDoc(target, doc);
    if (result.changed) changed += 1;
    touched.push(target);
  }
  await store.putDocs(touched);

  if (payload.settings) {
    const { theme, locale, density, weekStart } = payload.settings;
    if (theme) await store.setMeta(MetaKey.theme, theme);
    if (locale) await store.setMeta(MetaKey.locale, locale);
    if (density) await store.setMeta(MetaKey.density, density);
    if (weekStart) await store.setMeta(MetaKey.weekStart, weekStart);
  }
  if (payload.manifest) {
    const local = await store.getMeta<Manifest>(MetaKey.manifest);
    if (!local || payload.manifest.version > local.version) {
      await store.setMeta(MetaKey.manifest, payload.manifest);
    }
  }

  return {
    tasks: payload.docs?.length ?? 0,
    lists: payload.lists?.length ?? 0,
    changed,
    merged: incoming.length,
    exportedAt: payload.exportedAt,
  };
}

export function backupFileName(now = new Date()): string {
  const pad = (n: number) => `${n}`.padStart(2, '0');
  return `remindsync-${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}.rsbackup`;
}

export function downloadText(text: string, fileName: string, type = 'application/json'): void {
  const blob = new Blob([text], { type });
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = fileName;
  document.body.appendChild(anchor);
  anchor.click();
  anchor.remove();
  setTimeout(() => URL.revokeObjectURL(url), 4000);
}

export class BackupError extends Error {
  constructor(
    public readonly messageKey: string,
    detail: string,
  ) {
    super(`${messageKey}: ${detail}`);
    this.name = 'BackupError';
  }
}

function bytesToBase64(bytes: Uint8Array): string {
  let binary = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}

function base64ToBytes(text: string): Uint8Array {
  const binary = atob(text);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) out[i] = binary.charCodeAt(i);
  return out;
}

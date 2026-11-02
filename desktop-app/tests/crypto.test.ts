// @vitest-environment node
/**
 * Crypto: vault lifecycle, recovery code, envelope sealing, tamper detection.
 *
 * Runs in the node environment on purpose: the core modules touch no DOM, and a
 * single realm keeps libsodium's `instanceof Uint8Array` checks meaningful.
 */

import { describe, expect, it } from 'vitest';
import {
  KDF_TEST,
  changePassphrase,
  createVault,
  deriveSubkeys,
  fileNameFor,
  fromUtf8,
  generateRecoveryWords,
  isRecoveryWellFormed,
  keyFingerprint,
  open,
  openJson,
  seal,
  sealJson,
  toHex,
  unlockVault,
  unlockVaultWithRecovery,
  utf8,
  wipe,
} from '../src/core/crypto';
import { RECOVERY_WORDS } from '../src/core/wordlist';

describe('vault', () => {
  it('creates a vault that unlocks with the passphrase and yields 32-byte keys', async () => {
    const created = await createVault('correct horse battery staple', 'test', KDF_TEST);
    expect(created.masterKey).toHaveLength(32);
    expect(created.vault.wraps.map((w) => w.type).sort()).toEqual(['passphrase', 'recovery']);

    const unlocked = await unlockVault(created.vault, 'correct horse battery staple');
    expect(toHex(unlocked)).toBe(toHex(created.masterKey));
  });

  it('rejects a wrong passphrase', async () => {
    const created = await createVault('right-passphrase', 'test', KDF_TEST);
    await expect(unlockVault(created.vault, 'wrong-passphrase')).rejects.toThrow(/wrong_pass|口令|passphrase/i);
  });

  it('restores the same master key from the recovery code', async () => {
    const created = await createVault('forgotten-passphrase', 'test', KDF_TEST);
    const recovered = await unlockVaultWithRecovery(created.vault, created.recoveryWords);
    expect(toHex(recovered)).toBe(toHex(created.masterKey));
  });

  it('rejects a mistyped recovery code via the checksum word', async () => {
    const created = await createVault('another-passphrase', 'test', KDF_TEST);
    const words = [...created.recoveryWords];
    expect(isRecoveryWellFormed(words)).toBe(true);
    const swapped = [...words];
    swapped[11] = swapped[11] === 'river' ? 'stone' : 'river';
    expect(isRecoveryWellFormed(swapped)).toBe(false);
    await expect(unlockVaultWithRecovery(created.vault, swapped)).rejects.toThrow();
  });

  it('does not accept a recovery code from a different vault', async () => {
    const a = await createVault('pass-a', 'A', KDF_TEST);
    const b = await createVault('pass-b', 'B', KDF_TEST);
    await expect(unlockVaultWithRecovery(a.vault, b.recoveryWords)).rejects.toThrow();
  });

  it('re-wraps the *same* master key when the passphrase changes', async () => {
    const created = await createVault('old-passphrase', 'test', KDF_TEST);
    const next = await changePassphrase(created.vault, created.masterKey, 'new-passphrase', KDF_TEST);
    const unlocked = await unlockVault(next, 'new-passphrase');
    expect(toHex(unlocked)).toBe(toHex(created.masterKey));
    await expect(unlockVault(next, 'old-passphrase')).rejects.toThrow();
    // The recovery wrap survives, so the old recovery code still works.
    expect(toHex(await unlockVaultWithRecovery(next, created.recoveryWords))).toBe(toHex(created.masterKey));
  });

  it('derives independent subkeys and a stable fingerprint', async () => {
    const created = await createVault('passphrase-for-subkeys', 'test', KDF_TEST);
    const keys = await deriveSubkeys(created.masterKey);
    expect(toHex(keys.content)).not.toBe(toHex(keys.name));
    expect(toHex(keys.name)).not.toBe(toHex(keys.device));
    expect(await keyFingerprint(created.masterKey)).toBe(await keyFingerprint(created.masterKey));
  });

  it('produces 12-word recovery codes drawn from the shipped list', () => {
    const words = generateRecoveryWords();
    expect(RECOVERY_WORDS).toHaveLength(256);
    expect(new Set(RECOVERY_WORDS).size).toBe(256);
    expect(words).toHaveLength(12);
    expect(words.every((word) => RECOVERY_WORDS.includes(word))).toBe(true);
    expect(isRecoveryWellFormed(words)).toBe(true);
  });
});

describe('envelope', () => {
  it('round-trips payloads and pads to 4 KiB blocks', async () => {
    const key = new Uint8Array(32).fill(7);
    for (const size of [0, 1, 100, 4096, 100_000]) {
      const plaintext = new Uint8Array(size).map((_, index) => index % 251);
      const sealed = await seal(key, plaintext);
      expect(sealed.length % 4096).toBe(0);
      const opened = await open(key, sealed);
      expect(opened.length).toBe(size);
      expect(toHex(opened)).toBe(toHex(plaintext));
    }
  });

  it('hides the payload length to 4 KiB granularity', async () => {
    const key = new Uint8Array(32).fill(9);
    const small = await seal(key, utf8('x'));
    const larger = await seal(key, utf8('x'.repeat(3000)));
    expect(small.length).toBe(4096);
    expect(larger.length).toBe(4096);
  });

  it('refuses ciphertext that was tampered with', async () => {
    const key = new Uint8Array(32).fill(3);
    const sealed = await seal(key, utf8('important reminder'));
    const tampered = new Uint8Array(sealed);
    tampered[tampered.length - 1] ^= 0x01;
    await expect(open(key, tampered)).rejects.toThrow(/crypto|tamper|auth/i);
  });

  it('refuses the wrong key', async () => {
    const sealed = await seal(new Uint8Array(32).fill(1), utf8('secret'));
    await expect(open(new Uint8Array(32).fill(2), sealed)).rejects.toThrow();
  });

  it('round-trips JSON documents', async () => {
    const key = new Uint8Array(32).fill(5);
    const doc = { title: '和张总 review 方案', tags: ['工作', 'q1'], reminders: [{ offsetSecs: 1800 }] };
    const restored = await openJson<typeof doc>(key, await sealJson(key, doc));
    expect(restored).toEqual(doc);
  });
});

describe('file naming', () => {
  it('is deterministic, irreversible-looking and filesystem safe', async () => {
    const nameKey = new Uint8Array(32).fill(11);
    const a = await fileNameFor(nameKey, 'oplog/2f1c8e10-aaaa');
    const b = await fileNameFor(nameKey, 'oplog/2f1c8e10-aaaa');
    const c = await fileNameFor(nameKey, 'oplog/2f1c8e10-aaab');
    expect(a).toBe(b);
    expect(a).not.toBe(c);
    expect(a).toMatch(/^[a-z2-7]{26}\.bin$/);
    expect(a).not.toContain('2f1c8e10');
  });

  it('changes completely with the key', async () => {
    const one = await fileNameFor(new Uint8Array(32).fill(1), 'manifest');
    const two = await fileNameFor(new Uint8Array(32).fill(2), 'manifest');
    expect(one).not.toBe(two);
  });
});

describe('hygiene', () => {
  it('wipes buffers in place', () => {
    const buffer = new Uint8Array([1, 2, 3, 4]);
    wipe(buffer);
    expect(Array.from(buffer)).toEqual([0, 0, 0, 0]);
  });

  it('keeps the recovery words out of the vault file', async () => {
    const created = await createVault('passphrase-not-in-file', 'test', KDF_TEST);
    const serialized = JSON.stringify(created.vault);
    for (const word of created.recoveryWords) expect(serialized).not.toContain(word);
    expect(serialized).not.toContain('passphrase-not-in-file');
    expect(fromUtf8(utf8('round-trip'))).toBe('round-trip');
  });
});

/**
 * End-to-end encryption.
 *
 * Threat model: the WebDAV host is untrusted. It sees file names, sizes and
 * timestamps and nothing else. Everything else is sealed with a key derived
 * from the user's passphrase, which never leaves the device.
 *
 *   passphrase --Argon2id(salt, m=64MiB, t=3)--> KEK   (wraps the master key)
 *   12 words   --Argon2id(salt, m=64MiB, t=3)--> KEK'  (second wrap, recovery)
 *   master key --HKDF/BLAKE2b--> content | name | device subkeys
 *
 * Content: XChaCha20-Poly1305 with a random 24-byte nonce per file, gzip when
 * the platform provides CompressionStream, and zero padding so every stored
 * object is a multiple of 4 KiB (hides the real length of the payload).
 * Wrapping: AES-256-KW when WebCrypto offers it, otherwise an AEAD wrap with
 * XChaCha20-Poly1305. Both are authenticated, so a tampered vault is rejected.
 *
 * Deviations from the design document, deliberately:
 *  - libsodium's Argon2id is single-lane, so p=4 from the spec is approximated
 *    by m=64 MiB / t=3 (the memory-hardness is what matters here).
 *  - zstd is not available in browsers; gzip via CompressionStream is used.
 *  - the recovery phrase is 11 data words + 1 checksum word (128-bit BIP39
 *    lists need 24 words for a 256-bit secret; this keeps the documented
 *    12-word shape while staying far out of brute-force range).
 */

import sodium from 'libsodium-wrappers-sumo';
import type { KdfParams, KeyWrap, Vault } from './types';
import { RECOVERY_WORDS, estimateStrength } from './wordlist';

export { estimateStrength };
export { RECOVERY_WORDS };

export const KDF_DEFAULT: Omit<KdfParams, 'salt'> = { alg: 'argon2id13', opslimit: 3, memlimit: 64 * 1024 * 1024 };
/** Cheap parameters for unit tests only — never used to create a real vault. */
export const KDF_TEST: Omit<KdfParams, 'salt'> = { alg: 'argon2id13', opslimit: 1, memlimit: 8 * 1024 * 1024 };

export const ENVELOPE_VERSION = 1;
export const FLAG_GZIP = 0b1;
export const PAD_BLOCK = 4096;

/**
 * XChaCha20-Poly1305 IETF parameters are fixed by the cipher, not by the library.
 *
 * These MUST NOT be read from `sodium.*` at module scope. The browser build of
 * libsodium initialises asynchronously, so those constants are still `undefined`
 * while this module is being evaluated — which silently made `HEADER_LEN` NaN,
 * produced zero-length envelopes, and aborted every upload with
 * `RangeError: Offset is outside the bounds of the DataView` *before* any HTTP
 * request was sent. Node initialises synchronously, which is why the unit tests
 * never saw it. `ready()` now asserts the library agrees with these numbers.
 */
const NONCE_BYTES = 24;
const TAG_BYTES = 16;
const HEADER_LEN = 1 + 1 + NONCE_BYTES;
/** Argon2id salt length, likewise fixed by the algorithm. */
const SALT_BYTES = 16;

let readyPromise: Promise<void> | null = null;

export function ready(): Promise<void> {
  if (!readyPromise) {
    readyPromise = Promise.resolve(sodium.ready).then(() => {
      const nonce = sodium.crypto_aead_xchacha20poly1305_ietf_NPUBBYTES;
      const tag = sodium.crypto_aead_xchacha20poly1305_ietf_ABYTES;
      const salt = sodium.crypto_pwhash_SALTBYTES;
      if (nonce !== NONCE_BYTES || tag !== TAG_BYTES || salt !== SALT_BYTES) {
        throw new CryptoError(
          'error.crypto',
          `unexpected cipher parameters: nonce=${nonce} tag=${tag} salt=${salt}`,
        );
      }
    });
  }
  return readyPromise;
}

/**
 * libsodium types its buffers as `Uint8Array<ArrayBufferLike>`, while DOM APIs
 * (Blob, fetch, CompressionStream) want an `ArrayBuffer`-backed view. Every
 * buffer we create does have a plain ArrayBuffer, so this re-tag is safe and
 * avoids a copy in the common case.
 */
export type Bytes = Uint8Array<ArrayBuffer>;

export function buf(view: Uint8Array): Bytes {
  if (view.buffer instanceof ArrayBuffer) return view as unknown as Bytes;
  return new Uint8Array(view) as Bytes;
}

/**
 * libsodium validates its inputs with `instanceof Uint8Array` against the realm
 * it was evaluated in. A buffer that came from another realm — `TextEncoder` in
 * a test runner, a Node `Buffer`, a worker — is rejected with "unsupported input
 * type". Normalising into this realm's `Uint8Array` costs a copy only in that
 * case and makes the module behave identically everywhere.
 */
export function toSodium(view: Uint8Array): Uint8Array {
  const candidate: unknown = view;
  if (candidate instanceof Uint8Array) return candidate;
  // Foreign realm (or a Node Buffer subclass): copy into this realm's view.
  return Uint8Array.from(candidate as ArrayLike<number>);
}

/* ------------------------------------------------------------------ */
/* Small helpers                                                       */
/* ------------------------------------------------------------------ */

export function randomBytes(len: number): Uint8Array {
  const out = new Uint8Array(len);
  if (typeof globalThis.crypto?.getRandomValues === 'function') globalThis.crypto.getRandomValues(out);
  else out.set(sodium.randombytes_buf(len));
  return out;
}

export const toB64 = (bytes: Uint8Array): string => sodium.to_base64(bytes, sodium.base64_variants.ORIGINAL);
export const fromB64 = (text: string): Uint8Array => sodium.from_base64(text, sodium.base64_variants.ORIGINAL);
export const toHex = (bytes: Uint8Array): string =>
  Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');

export function wipe(...buffers: Uint8Array[]): void {
  for (const buf of buffers) buf.fill(0);
}

export function utf8(text: string): Uint8Array {
  return new TextEncoder().encode(text);
}

export function fromUtf8(bytes: Uint8Array): string {
  return new TextDecoder().decode(bytes);
}

function gzipAvailable(): boolean {
  return (
    typeof (globalThis as { CompressionStream?: unknown }).CompressionStream === 'function' &&
    typeof (globalThis as { DecompressionStream?: unknown }).DecompressionStream === 'function' &&
    typeof (globalThis as { Response?: unknown }).Response === 'function'
  );
}

/**
 * gzip round-trip through the platform streams.
 *
 * Uses `Blob.stream().pipeThrough(...)`, which avoids hand-managing a writer:
 * dropping the writer's promise is what previously turned a stream hiccup into
 * an unrelated "unknown error" before anything was uploaded. Callers still guard
 * against a throw, because compression is only an optimisation.
 */
async function gzipTransform(bytes: Uint8Array, mode: 'compress' | 'decompress'): Promise<Uint8Array> {
  const stream =
    mode === 'compress' ? new CompressionStream('gzip') : new DecompressionStream('gzip');
  const piped = new Blob([buf(bytes)]).stream().pipeThrough(stream);
  return new Uint8Array(await new Response(piped).arrayBuffer());
}

async function compress(bytes: Uint8Array): Promise<Uint8Array> {
  if (!gzipAvailable()) return bytes;
  return gzipTransform(bytes, 'compress');
}

async function decompress(bytes: Uint8Array): Promise<Uint8Array> {
  return gzipTransform(bytes, 'decompress');
}

/* ------------------------------------------------------------------ */
/* Key derivation                                                      */
/* ------------------------------------------------------------------ */

export function newKdfParams(base: Omit<KdfParams, 'salt'> = KDF_DEFAULT): KdfParams {
  return { ...base, salt: toB64(randomBytes(SALT_BYTES)) };
}

export async function deriveKek(passphrase: string, kdf: KdfParams): Promise<Uint8Array> {
  await ready();
  return sodium.crypto_pwhash(
    32,
    passphrase.normalize('NFKC'),
    toSodium(fromB64(kdf.salt)),
    kdf.opslimit,
    kdf.memlimit,
    sodium.crypto_pwhash_ALG_ARGON2ID13,
  );
}

export interface Subkeys {
  content: Uint8Array;
  name: Uint8Array;
  device: Uint8Array;
}

/** Sub-key separation: one master key, three independent uses. */
export async function deriveSubkeys(masterKey: Uint8Array): Promise<Subkeys> {
  await ready();
  const key = toSodium(masterKey);
  // libsodium wants a fixed 8-character context per sub-key.
  return {
    content: sodium.crypto_kdf_derive_from_key(32, 1, 'rs-conte', key),
    name: sodium.crypto_kdf_derive_from_key(32, 2, 'rs-fname', key),
    device: sodium.crypto_kdf_derive_from_key(32, 3, 'rs-devic', key),
  };
}

/** Short human-checkable fingerprint of the vault key (device pairing UI). */
export async function keyFingerprint(masterKey: Uint8Array): Promise<string> {
  await ready();
  const digest = sodium.crypto_generichash(5, toSodium(masterKey));
  return Array.from(digest)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
    .toUpperCase()
    .replace(/(.{5})(?=.)/g, '$1-');
}

/* ------------------------------------------------------------------ */
/* Master-key wrapping                                                 */
/* ------------------------------------------------------------------ */

let aesKwSupport: boolean | null = null;

export async function supportsAesKw(): Promise<boolean> {
  if (aesKwSupport !== null) return aesKwSupport;
  try {
    const subtle = globalThis.crypto?.subtle;
    if (!subtle) {
      aesKwSupport = false;
      return false;
    }
    const kek = await subtle.importKey('raw', new Uint8Array(32), 'AES-KW', false, ['wrapKey', 'unwrapKey']);
    const target = await subtle.importKey('raw', new Uint8Array(32), 'AES-KW', true, ['wrapKey', 'unwrapKey']);
    const wrapped = await subtle.wrapKey('raw', target, kek, 'AES-KW');
    const back = await subtle.unwrapKey('raw', wrapped, kek, 'AES-KW', { name: 'AES-KW' }, true, ['wrapKey', 'unwrapKey']);
    const raw = new Uint8Array(await subtle.exportKey('raw', back));
    aesKwSupport = raw.length === 32;
  } catch {
    aesKwSupport = false;
  }
  return aesKwSupport;
}

export interface WrappedKey {
  alg: 'AES-KW' | 'XCHACHA20-POLY1305';
  nonce: string;
  ciphertext: string;
}

export async function wrapMasterKey(kek: Uint8Array, masterKey: Uint8Array): Promise<WrappedKey> {
  await ready();
  if (await supportsAesKw()) {
    const subtle = globalThis.crypto.subtle;
    const kekKey = await subtle.importKey('raw', buf(kek), 'AES-KW', false, ['wrapKey', 'unwrapKey']);
    const target = await subtle.importKey('raw', buf(masterKey), 'AES-KW', true, ['wrapKey', 'unwrapKey']);
    const wrapped = await subtle.wrapKey('raw', target, kekKey, 'AES-KW');
    return { alg: 'AES-KW', nonce: '', ciphertext: toB64(new Uint8Array(wrapped)) };
  }
  const nonce = randomBytes(NONCE_BYTES);
  const ct = sodium.crypto_aead_xchacha20poly1305_ietf_encrypt(
    toSodium(masterKey),
    null,
    null,
    toSodium(nonce),
    toSodium(kek),
  );
  return { alg: 'XCHACHA20-POLY1305', nonce: toB64(nonce), ciphertext: toB64(ct) };
}

export async function unwrapMasterKey(kek: Uint8Array, wrapped: WrappedKey): Promise<Uint8Array> {
  await ready();
  if (wrapped.alg === 'AES-KW') {
    const subtle = globalThis.crypto.subtle;
    const kekKey = await subtle.importKey('raw', buf(kek), 'AES-KW', false, ['wrapKey', 'unwrapKey']);
    const key = await subtle.unwrapKey('raw', buf(fromB64(wrapped.ciphertext)), kekKey, 'AES-KW', { name: 'AES-KW' }, true, [
      'wrapKey',
      'unwrapKey',
    ]);
    return new Uint8Array(await subtle.exportKey('raw', key));
  }
  return sodium.crypto_aead_xchacha20poly1305_ietf_decrypt(
    null,
    toSodium(fromB64(wrapped.ciphertext)),
    null,
    toSodium(fromB64(wrapped.nonce)),
    toSodium(kek),
  );
}

/* ------------------------------------------------------------------ */
/* Recovery code                                                       */
/* ------------------------------------------------------------------ */

export function generateRecoveryWords(): string[] {
  const bytes = randomBytes(12);
  const words: string[] = [];
  for (let i = 0; i < 11; i += 1) words.push(RECOVERY_WORDS[bytes[i]]);
  words.push(RECOVERY_WORDS[checksumIndex(bytes.slice(0, 11))]);
  return words;
}

function checksumIndex(data: Uint8Array): number {
  let acc = 0x9e;
  for (const byte of data) acc = (acc * 31 + byte) & 0xff;
  return acc;
}

export function normalizeRecovery(input: string | string[]): string[] {
  const words = (Array.isArray(input) ? input : input.split(/[\s,;]+/))
    .map((w) => w.trim().toLowerCase())
    .filter(Boolean);
  return words;
}

export function isRecoveryWellFormed(input: string | string[]): boolean {
  const words = normalizeRecovery(input);
  if (words.length !== 12) return false;
  const idx = words.map((w) => RECOVERY_WORDS.indexOf(w));
  if (idx.some((i) => i < 0)) return false;
  return idx[11] === checksumIndex(Uint8Array.from(idx.slice(0, 11)));
}

export const recoveryPhrase = (words: string[]): string => words.join(' ');

function recoveryKekInput(words: string[]): string {
  return `remindsync:recovery:v1:${normalizeRecovery(words).join('-')}`;
}

export function recoveryHint(words: string[]): string {
  const w = normalizeRecovery(words);
  return `${w[0] ?? ''} … ${w[w.length - 1] ?? ''}`;
}

/* ------------------------------------------------------------------ */
/* Vault lifecycle                                                     */
/* ------------------------------------------------------------------ */

export interface CreatedVault {
  vault: Vault;
  masterKey: Uint8Array;
  recoveryWords: string[];
}

export async function createVault(
  passphrase: string,
  label: string,
  kdfBase: Omit<KdfParams, 'salt'> = KDF_DEFAULT,
): Promise<CreatedVault> {
  await ready();
  const masterKey = randomBytes(32);
  const vault = await addPassphraseWrap({ version: 1, createdAt: Date.now(), wrapAlg: 'XCHACHA20-POLY1305', wraps: [], label }, passphrase, masterKey, kdfBase);
  const recoveryWords = generateRecoveryWords();
  const recoveryWrap = await makeRecoveryWrap(recoveryWords, masterKey, kdfBase);
  vault.wraps.push(recoveryWrap);
  vault.wrapAlg = (await supportsAesKw()) ? 'AES-KW' : 'XCHACHA20-POLY1305';
  return { vault, masterKey, recoveryWords };
}

async function addPassphraseWrap(
  vault: Vault,
  passphrase: string,
  masterKey: Uint8Array,
  kdfBase: Omit<KdfParams, 'salt'>,
): Promise<Vault> {
  const kdf = newKdfParams(kdfBase);
  const kek = await deriveKek(passphrase, kdf);
  const wrapped = await wrapMasterKey(kek, masterKey);
  wipe(kek);
  vault.wraps = vault.wraps.filter((w) => w.type !== 'passphrase');
  vault.wraps.push({ type: 'passphrase', kdf, nonce: wrapped.nonce, ciphertext: wrapped.ciphertext });
  return vault;
}

async function makeRecoveryWrap(
  words: string[],
  masterKey: Uint8Array,
  kdfBase: Omit<KdfParams, 'salt'>,
): Promise<KeyWrap> {
  const kdf = newKdfParams(kdfBase);
  const kek = await deriveKek(recoveryKekInput(words), kdf);
  const wrapped = await wrapMasterKey(kek, masterKey);
  wipe(kek);
  return { type: 'recovery', kdf, nonce: wrapped.nonce, ciphertext: wrapped.ciphertext };
}

export async function unlockVault(vault: Vault, passphrase: string): Promise<Uint8Array> {
  const wrap = vault.wraps.find((w) => w.type === 'passphrase');
  if (!wrap?.kdf) throw new CryptoError('error.no_vault', 'vault has no passphrase wrap');
  const kek = await deriveKek(passphrase, wrap.kdf);
  try {
    const mk = await unwrapMasterKey(kek, { alg: vault.wrapAlg, nonce: wrap.nonce, ciphertext: wrap.ciphertext });
    if (mk.length !== 32) throw new Error('bad key length');
    return mk;
  } catch {
    throw new CryptoError('error.wrong_pass', 'wrong passphrase');
  } finally {
    wipe(kek);
  }
}

export async function unlockVaultWithRecovery(vault: Vault, words: string[]): Promise<Uint8Array> {
  if (!isRecoveryWellFormed(words)) throw new CryptoError('error.wrong_pass', 'malformed recovery code');
  const wrap = vault.wraps.find((w) => w.type === 'recovery');
  if (!wrap?.kdf) throw new CryptoError('error.no_vault', 'vault has no recovery wrap');
  const kek = await deriveKek(recoveryKekInput(words), wrap.kdf);
  try {
    const mk = await unwrapMasterKey(kek, { alg: vault.wrapAlg, nonce: wrap.nonce, ciphertext: wrap.ciphertext });
    if (mk.length !== 32) throw new Error('bad key length');
    return mk;
  } catch {
    throw new CryptoError('error.wrong_pass', 'wrong recovery code');
  } finally {
    wipe(kek);
  }
}

/** Re-wrap the same master key under a new passphrase (recovery wrap kept). */
export async function changePassphrase(
  vault: Vault,
  masterKey: Uint8Array,
  newPassphrase: string,
  kdfBase: Omit<KdfParams, 'salt'> = KDF_DEFAULT,
): Promise<Vault> {
  const next: Vault = { ...vault, wraps: [...vault.wraps] };
  await addPassphraseWrap(next, newPassphrase, masterKey, kdfBase);
  return next;
}

export function regenerateRecovery(
  vault: Vault,
  masterKey: Uint8Array,
  kdfBase: Omit<KdfParams, 'salt'> = KDF_DEFAULT,
): Promise<{ vault: Vault; recoveryWords: string[] }> {
  const words = generateRecoveryWords();
  return makeRecoveryWrap(words, masterKey, kdfBase).then((wrap) => {
    const next: Vault = { ...vault, wraps: [...vault.wraps.filter((w) => w.type !== 'recovery'), wrap] };
    return { vault: next, recoveryWords: words };
  });
}

/* ------------------------------------------------------------------ */
/* Envelope sealing                                                    */
/* ------------------------------------------------------------------ */

export interface SealOptions {
  /** Pad the envelope to a multiple of 4 KiB (default true). */
  pad?: boolean;
}

/**
 * Envelope layout:
 *   [0]      version
 *   [1]      flags (bit0 = gzip)
 *   [2..26]  XChaCha20 nonce
 *   [26..]   ciphertext || Poly1305 tag
 * The plaintext is framed as uint32 length + payload + zero padding, so the
 * length is authenticated and the stored size reveals nothing to 4 KiB.
 */
export async function seal(key: Uint8Array, plaintext: Uint8Array, opts: SealOptions = {}): Promise<Uint8Array> {
  await ready();
  const pad = opts.pad !== false;
  let payload = plaintext;
  let flags = 0;
  if (plaintext.length > 256 && gzipAvailable()) {
    // Compression is a bandwidth optimisation, never a correctness requirement:
    // if the platform's stream misbehaves we store the payload uncompressed.
    try {
      const packed = await compress(plaintext);
      if (packed.length < plaintext.length) {
        payload = packed;
        flags |= FLAG_GZIP;
      }
    } catch {
      payload = plaintext;
      flags = 0;
    }
  }

  let innerLen = 4 + payload.length;
  if (pad) {
    const total = HEADER_LEN + innerLen + TAG_BYTES;
    const target = Math.max(PAD_BLOCK, Math.ceil(total / PAD_BLOCK) * PAD_BLOCK);
    innerLen = target - HEADER_LEN - TAG_BYTES;
  }
  // A NaN here would create a zero-length buffer and fail later with an opaque
  // DataView range error; refuse up front instead.
  if (!Number.isFinite(innerLen) || innerLen < 4 + payload.length) {
    throw new CryptoError('error.crypto', `invalid envelope size: ${innerLen}`);
  }

  const inner = new Uint8Array(innerLen);
  new DataView(inner.buffer).setUint32(0, payload.length, false);
  inner.set(payload, 4);

  const nonce = randomBytes(NONCE_BYTES);
  const header = new Uint8Array([ENVELOPE_VERSION, flags]);
  const ad = new Uint8Array([...header, ...nonce]);
  let ciphertext: Uint8Array;
  try {
    ciphertext = sodium.crypto_aead_xchacha20poly1305_ietf_encrypt(
      toSodium(inner),
      toSodium(ad),
      null,
      toSodium(nonce),
      toSodium(key),
    );
  } catch (error) {
    // Surface *why* encryption failed instead of a bare "unknown error".
    throw new CryptoError('error.crypto', `seal failed: ${error instanceof Error ? error.message : String(error)}`);
  }

  const out = new Uint8Array(HEADER_LEN + ciphertext.length);
  out[0] = ENVELOPE_VERSION;
  out[1] = flags;
  out.set(nonce, 2);
  out.set(ciphertext, HEADER_LEN);
  wipe(inner);
  return out;
}

export async function open(key: Uint8Array, envelope: Uint8Array): Promise<Uint8Array> {
  await ready();
  if (envelope.length < HEADER_LEN + TAG_BYTES) {
    throw new CryptoError('error.corrupt', 'envelope too short');
  }
  if (envelope[0] !== ENVELOPE_VERSION) throw new CryptoError('error.unsupported', 'unknown envelope version');
  const flags = envelope[1];
  const nonce = envelope.slice(2, HEADER_LEN);
  const ciphertext = envelope.slice(HEADER_LEN);
  const ad = envelope.slice(0, HEADER_LEN);
  let inner: Uint8Array;
  try {
    inner = sodium.crypto_aead_xchacha20poly1305_ietf_decrypt(
      null,
      toSodium(ciphertext),
      toSodium(ad),
      toSodium(nonce),
      toSodium(key),
    );
  } catch {
    throw new CryptoError('error.crypto', 'authentication failed');
  }
  const payloadLen = new DataView(inner.buffer, inner.byteOffset).getUint32(0, false);
  if (payloadLen > inner.length - 4) throw new CryptoError('error.corrupt', 'length mismatch');
  const payload = inner.slice(4, 4 + payloadLen);
  if ((flags & FLAG_GZIP) === 0) return payload;
  try {
    return await decompress(payload);
  } catch (error) {
    throw new CryptoError('error.corrupt', `gunzip failed: ${error instanceof Error ? error.message : String(error)}`);
  }
}

export async function sealJson(key: Uint8Array, value: unknown, opts?: SealOptions): Promise<Uint8Array> {
  return seal(key, utf8(JSON.stringify(value)), opts);
}

export async function openJson<T>(key: Uint8Array, envelope: Uint8Array): Promise<T> {
  return JSON.parse(fromUtf8(await open(key, envelope))) as T;
}

/* ------------------------------------------------------------------ */
/* File naming                                                         */
/* ------------------------------------------------------------------ */

const B32 = 'abcdefghijklmnopqrstuvwxyz234567';

/** Deterministic, irreversible file name: HMAC(nameKey, logicalPath). */
export async function fileNameFor(nameKey: Uint8Array, logicalPath: string): Promise<string> {
  await ready();
  const mac = sodium.crypto_auth(utf8(logicalPath), toSodium(nameKey));
  let bits = 0;
  let value = 0;
  let out = '';
  for (const byte of mac) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      out += B32[(value >>> (bits - 5)) & 31];
      bits -= 5;
      if (out.length === 26) return `${out}.bin`;
    }
  }
  while (out.length < 26) out += B32[0];
  return `${out}.bin`;
}

export class CryptoError extends Error {
  constructor(
    public readonly messageKey: string,
    detail: string,
  ) {
    super(`${messageKey}: ${detail}`);
    this.name = 'CryptoError';
  }
}

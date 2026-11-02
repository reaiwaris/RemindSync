/**
 * "Stay unlocked on this device" — one interface, two native backends.
 *
 * Storing the master key so the passphrase is not needed on every launch is
 * always an explicit opt-in, and it always goes through an OS-provided secret
 * store rather than app storage:
 *
 *   - desktop (Electron): safeStorage → DPAPI on Windows, Keychain on macOS,
 *     libsecret on Linux;
 *   - iOS: the Keychain, via RemindSyncKeychainPlugin (see ios/App/App).
 *
 * A plain browser has no such store, so the feature is simply unavailable there —
 * which is the honest answer, not a fallback to localStorage.
 */

import { clearDeviceKey, desktopAvailable, loadDeviceKey, saveDeviceKey } from './desktop';
import { isNativeApp, keychainAvailable, keychainClear, keychainLoad, keychainSave } from './native';

/**
 * Where the automatic-unlock secret lives.
 *
 *   os-keyring   desktop: DPAPI / Keychain / libsecret — encrypted by the OS
 *   keychain     iOS: the Keychain, device-only and never synced
 *   app-storage  everywhere else (browser, Android): the app's own storage
 *
 * `app-storage` is the honest fallback, not a claim: it keeps the passphrase from
 * being asked on every launch, but anyone who can read the app's data on a
 * compromised device can read it too. The settings screen says so.
 */
export type SecretStoreKind = 'os-keyring' | 'keychain' | 'app-storage' | null;

/** Native stores only; `app-storage` is handled by the store itself. */
export async function nativeSecretStore(): Promise<'os-keyring' | 'keychain' | null> {
  if (desktopAvailable()) return 'os-keyring';
  if (isNativeApp() && (await keychainAvailable())) return 'keychain';
  return null;
}

export async function saveNativeSecret(value: string): Promise<boolean> {
  const kind = await nativeSecretStore();
  if (kind === 'os-keyring') return saveDeviceKey(value);
  if (kind === 'keychain') return keychainSave(value);
  return false;
}

export async function loadNativeSecret(): Promise<string | null> {
  const kind = await nativeSecretStore();
  if (kind === 'os-keyring') return loadDeviceKey();
  if (kind === 'keychain') return keychainLoad();
  return null;
}

export async function clearNativeSecret(): Promise<boolean> {
  const kind = await nativeSecretStore();
  if (kind === 'os-keyring') return clearDeviceKey();
  if (kind === 'keychain') return keychainClear();
  return false;
}

/**
 * Types for the plain-JavaScript LAN server, so vitest (TypeScript) can import it.
 * The Electron main process loads lan-server.mjs directly and does not use this.
 */

export const LAN_PORT: number;
export const LAN_PAIR_PATH: string;
export const LAN_INFO_PATH: string;
export const LAN_SHARE_DIR: string;

export class LanSyncError extends Error {}

export interface LanServerOptions {
  directory: string;
  stateFile?: string;
  deviceId?: string;
  deviceName?: string;
  fingerprint?: string;
  port?: number;
  hosts?: string[];
}

export interface LanSelfPeer {
  deviceId: string;
  name: string;
  host: string;
  port: number;
  secret: string;
  keyFingerprint: string;
}

export interface LanServerStatus {
  running: boolean;
  port: number;
  addresses: string[];
  pairingCode: string;
  fingerprint: string;
  error: string | null;
}

export class LanServer {
  constructor(options: LanServerOptions);
  readonly directory: string;
  readonly stateFile: string;
  deviceId: string;
  deviceName: string;
  fingerprint: string;
  port: number;
  hosts: string[] | null;
  readonly servers: import('node:http').Server[];
  readonly secrets: Set<string>;
  pairingCode: string;
  selfSecret: string;
  pairAttempts: number;
  writeCount: number;
  error: string | null;
  readonly running: boolean;
  readonly boundPort: number;
  readonly addresses: string[];
  readonly selfPeer: LanSelfPeer | null;
  setFingerprint(fingerprint: string): void;
  allowClient(secret: string): void;
  status(): LanServerStatus;
  start(): Promise<void>;
  stop(): Promise<void>;
  writeVault(bytes: Uint8Array | string): Promise<void>;
}

export function isPrivateAddress(raw: string | null | undefined): boolean;
export function privateIPv4Addresses(): string[];
export function resolveWithin(rootPath: string, pathSegments: string[]): string | null;
export function decodePathSegments(rawUrl: string): string[] | null;

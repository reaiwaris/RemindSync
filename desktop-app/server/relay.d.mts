/** Types for the plain-JavaScript local relay (tests import startRelay). */
import type { Server } from 'node:http';

export interface RelayOptions {
  port?: number;
  host?: string;
  token?: string;
  dist?: string;
  quiet?: boolean;
}

export interface RelayInstance {
  server: Server;
  port: number;
  close(): Promise<void>;
}

export function startRelay(options?: RelayOptions): RelayInstance;

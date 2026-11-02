/**
 * The WebDAV host the two-client test shares.
 *
 * It prints the URL on stdout and then stays up until it is killed. The phone
 * and the desktop both talk to it over HTTP, so the test exercises the real
 * request sequence (MKCOL, PUT, GET, PROPFIND) rather than an in-memory stub.
 *
 * Usage: vite-node scripts/e2e/mock-server.ts
 */

import { startMockWebdav } from '../../tests/mock-webdav';

const mock = await startMockWebdav();
process.stdout.write(JSON.stringify({ ok: true, url: mock.url }) + '\n');

const stop = async (): Promise<void> => {
  await mock.close();
  process.exit(0);
};

process.on('SIGINT', stop);
process.on('SIGTERM', stop);

/**
 * Run a snippet of JavaScript inside a running app and print the result.
 *
 * Attaches to whatever is listening on the DevTools port — headless Chrome
 * started by scripts/browser-check.mjs, or the desktop shell started with
 * RS_DEBUG_PORT — so layout questions ("why is this scrolled?", "how tall is that
 * panel?") can be answered with measurements instead of guesswork.
 *
 * Usage:
 *   node scripts/page-eval.mjs --port 9333 --file scripts/probes/layout.js
 *   node scripts/page-eval.mjs --port 9333 --expr "return document.title"
 *
 * The file (or expression) is wrapped in an async function, so `return` works and
 * `await` is available. Results are printed as JSON.
 */

import { readFile } from 'node:fs/promises';
import path from 'node:path';

const args = new Map();
for (let i = 2; i < process.argv.length; i += 1) {
  const token = process.argv[i];
  if (!token.startsWith('--')) continue;
  const next = process.argv[i + 1];
  if (next !== undefined && !next.startsWith('--')) {
    args.set(token.replace(/^--/, ''), next);
    i += 1;
  } else {
    args.set(token.replace(/^--/, ''), 'true');
  }
}

const PORT = Number(args.get('port') ?? 9333);
const file = args.get('file');
const expr = args.get('expr');
if (!file && !expr) {
  process.stderr.write('usage: node scripts/page-eval.mjs --port <devtools-port> (--file <js> | --expr "<js>")\n');
  process.exit(1);
}

const body = file ? await readFile(path.resolve(file), 'utf8') : String(expr);

const list = await fetch(`http://127.0.0.1:${PORT}/json/list`).then((response) => response.json());
const page = list.find((target) => target.type === 'page' && target.webSocketDebuggerUrl);
if (!page) {
  process.stderr.write(`no debuggable page on port ${PORT} — is the app running with a debug port?\n`);
  process.exit(1);
}

const socket = new WebSocket(page.webSocketDebuggerUrl);
let id = 0;
const pending = new Map();
await new Promise((resolve, reject) => {
  socket.addEventListener('open', resolve, { once: true });
  socket.addEventListener('error', () => reject(new Error('cdp socket failed')), { once: true });
});
socket.addEventListener('message', (event) => {
  const message = JSON.parse(event.data);
  const entry = pending.get(message.id);
  if (!entry) return;
  pending.delete(message.id);
  if (message.error) entry.reject(new Error(message.error.message));
  else entry.resolve(message.result);
});

function send(method, params = {}) {
  const messageId = ++id;
  return new Promise((resolve, reject) => {
    pending.set(messageId, { resolve, reject });
    socket.send(JSON.stringify({ id: messageId, method, params }));
  });
}

const result = await send('Runtime.evaluate', {
  expression: `(async () => { ${body} })()`,
  awaitPromise: true,
  returnByValue: true,
});

if (result.exceptionDetails) {
  process.stderr.write(`${result.exceptionDetails.exception?.description ?? result.exceptionDetails.text}\n`);
  socket.close();
  process.exit(1);
}

process.stdout.write(`${JSON.stringify(result.result.value, null, 2)}\n`);
socket.close();

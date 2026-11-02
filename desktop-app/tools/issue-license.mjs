#!/usr/bin/env node
/**
 * 批量签发 RemindSync 离线激活码。
 *
 *   node tools/issue-license.mjs --count 50 --out out/codes.txt --csv out/ledger.csv \
 *        [--max-devices 10] [--email xxx] [--note "某个备注"]
 *
 * 激活码格式（与客户端约定，不要改）：
 *
 *   RSYNC1.<base64url(payload_json)>.<base64url(ed25519_signature)>
 *
 * payload_json 是 UTF-8、键按字典序、无空格的紧凑 JSON；签名对象是这段原始字节。
 * base64url 去掉了尾部 '='，客户端解码时会补回来。
 *
 * 产物：
 *   --out 一行一个激活码，直接整段粘贴进爱发电「自动随机回复」
 *   --csv 台账（license_id,code,issued_at,max_devices,email,status）
 */

import { createPrivateKey, sign } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID } from 'node:crypto';

const here = dirname(fileURLToPath(import.meta.url));
const privatePath = join(here, 'keys', 'private_key.pem');

function parseArgs(argv) {
  const out = { maxDevices: 10, email: '', note: '', orderTail: '' };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    const next = () => argv[++i];
    switch (arg) {
      case '--count':
        out.count = Number.parseInt(next(), 10);
        break;
      case '--out':
        out.out = next();
        break;
      case '--csv':
        out.csv = next();
        break;
      case '--max-devices':
        out.maxDevices = Number.parseInt(next(), 10);
        break;
      case '--email':
        out.email = next();
        break;
      case '--note':
        out.note = next();
        break;
      case '--order-tail':
        out.orderTail = next();
        break;
      case '--help':
      case '-h':
        out.help = true;
        break;
      default:
        if (arg.startsWith('--')) {
          console.error(`未知参数：${arg}`);
          process.exit(2);
        }
    }
  }
  return out;
}

const args = parseArgs(process.argv.slice(2));
if (args.help || !args.count || !args.out || !args.csv) {
  console.log('用法：node tools/issue-license.mjs --count 50 --out out/codes.txt --csv out/ledger.csv');
  console.log('可选：--max-devices 10 --email a@b.com --note "渠道A" --order-tail ABC123');
  process.exit(args.help ? 0 : 2);
}
if (!Number.isFinite(args.count) || args.count <= 0) {
  console.error('--count 必须是正整数');
  process.exit(2);
}
if (!Number.isFinite(args.maxDevices) || args.maxDevices <= 0) {
  console.error('--max-devices 必须是正整数');
  process.exit(2);
}

let privateKey;
try {
  privateKey = createPrivateKey(readFileSync(privatePath));
} catch {
  console.error('找不到私钥：tools/keys/private_key.pem');
  console.error('先跑一次：node tools/gen-license-keys.mjs');
  process.exit(1);
}

const b64url = (buf) => buf.toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

/** 键按字典序排列、无空白的紧凑 JSON，保证签名可复现。 */
function canonicalJson(value) {
  const keys = Object.keys(value).sort();
  const body = keys.map((key) => `${JSON.stringify(key)}:${JSON.stringify(value[key])}`).join(',');
  return `{${body}}`;
}

function issueOne() {
  const payload = {
    v: 1,
    product: 'RemindSync',
    license_id: randomUUID(),
    max_devices: args.maxDevices,
    issued_at: new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'),
  };
  if (args.email) payload.email = args.email;
  if (args.note) payload.note = args.note;
  // 订单号后 6 位是**可选项**。软件不联网，买家手边也未必有订单号，
  // 所以默认不写：想要「线下/熟客单」的额外门槛时才加。
  if (args.orderTail) payload.order_tail = args.orderTail.toUpperCase();

  const json = canonicalJson(payload);
  const bytes = Buffer.from(json, 'utf8');
  const signature = sign(null, bytes, privateKey);
  return {
    code: `RSYNC1.${b64url(bytes)}.${b64url(signature)}`,
    licenseId: payload.license_id,
    issuedAt: payload.issued_at,
  };
}

const rows = [];
const codes = [];
for (let i = 0; i < args.count; i += 1) {
  const issued = issueOne();
  codes.push(issued.code);
  rows.push(
    [
      issued.licenseId,
      issued.code,
      issued.issuedAt,
      String(args.maxDevices),
      args.email,
      args.orderTail,
      'unused',
    ].join(','),
  );
}

for (const [path, content] of [
  [resolve(args.out), codes.join('\n') + '\n'],
  [
    resolve(args.csv),
    'license_id,code,issued_at,max_devices,email,order_tail,status\n' + rows.join('\n') + '\n',
  ],
]) {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content, 'utf8');
}

console.log(`✅ 生成 ${args.count} 个激活码`);
console.log(`   激活码：${resolve(args.out)}（整段粘贴进爱发电「自动随机回复」）`);
console.log(`   台账：  ${resolve(args.csv)}（唯一的对账依据，妥善保存）`);

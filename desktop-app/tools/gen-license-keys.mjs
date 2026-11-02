#!/usr/bin/env node
/**
 * 生成激活码用的 Ed25519 密钥对。
 *
 *   node tools/gen-license-keys.mjs
 *
 * 产物（都在 tools/keys/，已被 .gitignore 排除）：
 *   private_key.pem   PKCS8 PEM —— 签激活码用，**永远不要提交、不要打包、不要上传**
 *   public_key.b64    raw 32 字节公钥的单行 Base64 —— 粘贴进客户端
 *
 * 已有密钥时拒绝覆盖：换密钥意味着所有旧码作废，必须是人的决定。
 */

import { generateKeyPairSync } from 'node:crypto';
import { existsSync, mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const keyDir = join(here, 'keys');
const privatePath = join(keyDir, 'private_key.pem');
const publicPath = join(keyDir, 'public_key.b64');

if (existsSync(privatePath) || existsSync(publicPath)) {
  console.error('✋ tools/keys/ 里已经有密钥了，拒绝覆盖。');
  console.error('   真要换密钥：先把旧的两个文件挪走（换掉会让所有老激活码失效）。');
  process.exit(1);
}

mkdirSync(keyDir, { recursive: true });

const { privateKey, publicKey } = generateKeyPairSync('ed25519');
const privatePem = privateKey.export({ type: 'pkcs8', format: 'pem' });
// raw 公钥：SPKI 头（12 字节）之后就是 32 字节的 key。
const spki = publicKey.export({ type: 'spki', format: 'der' });
const raw = spki.subarray(spki.length - 32);
const publicB64 = raw.toString('base64');

writeFileSync(privatePath, privatePem, { mode: 0o600 });
writeFileSync(publicPath, publicB64 + '\n', { mode: 0o644 });

console.log('✅ private_key.pem 已生成（权限 600）——请立刻离线备份，且永不入 Git');
console.log('✅ public_key.b64 已生成，把这行粘贴进客户端的公钥常量：');
console.log('');
console.log(publicB64);
console.log('');
console.log('   桌面端：src/core/license.ts 的 LICENSE_PUBLIC_KEY_B64');
console.log('   手机端：lib/data/license.dart 的 licensePublicKeyB64');

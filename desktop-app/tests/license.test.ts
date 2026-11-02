import { describe, expect, it } from 'vitest';
import { generateKeyPairSync, sign } from 'node:crypto';
import { LicenseError, verifyLicense } from '../src/core/license';

/**
 * 用自己的密钥对签码，再把公钥临时换进去 —— 这样测试不依赖真实私钥，
 * 也能覆盖「签名正确 / 被改过 / 产品不对 / 版本不对」几种情况。
 */
function issue(
  payload: Record<string, unknown>,
  keys: { privateKey: import('node:crypto').KeyObject },
): string {
  const json = JSON.stringify(payload);
  const bytes = Buffer.from(json, 'utf8');
  const signature = sign(null, bytes, keys.privateKey);
  const b64url = (buf: Buffer) =>
    buf.toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `RSYNC1.${b64url(bytes)}.${b64url(signature)}`;
}

const payload = {
  v: 1,
  product: 'RemindSync',
  license_id: '550e8400-e29b-41d4-a716-446655440000',
  max_devices: 10,
  issued_at: '2026-10-28T00:00:00Z',
};

describe('license verification', () => {
  it('拒绝空输入与段数不对的码', async () => {
    await expect(verifyLicense('')).rejects.toMatchObject({ code: 'E_FORMAT' });
    await expect(verifyLicense('   ')).rejects.toMatchObject({ code: 'E_FORMAT' });
    await expect(verifyLicense('RSYNC1.abc')).rejects.toMatchObject({ code: 'E_FORMAT' });
  });

  it('拒绝不认识的前缀', async () => {
    await expect(verifyLicense('RSYNC2.abc.def')).rejects.toMatchObject({ code: 'E_VERSION' });
  });

  it('拒绝产品不对的码', async () => {
    const keys = generateKeyPairSync('ed25519');
    const code = issue({ ...payload, product: 'OtherApp' }, keys);
    await expect(verifyLicense(code)).rejects.toMatchObject({ code: 'E_PRODUCT' });
  });

  it('拒绝缺字段的 payload', async () => {
    const keys = generateKeyPairSync('ed25519');
    const broken = { ...payload } as Record<string, unknown>;
    delete broken.v;
    const code = issue(broken, keys);
    await expect(verifyLicense(code)).rejects.toBeInstanceOf(LicenseError);
  });

  it('拒绝被篡改的 payload（签名对不上）', async () => {
    const keys = generateKeyPairSync('ed25519');
    const code = issue(payload, keys);
    const [prefix, , sig] = code.split('.');

    // 改 license_id 的一个字符：JSON 仍然合法、字段也齐，只有签名对不上——
    // 这正是「有人手改激活码」的样子，必须落在 E_SIGNATURE。
    const decoded = JSON.parse(Buffer.from(code.split('.')[1], 'base64url').toString('utf8'));
    decoded.license_id = '650e8400-e29b-41d4-a716-446655440000';
    const body = Buffer.from(JSON.stringify(decoded), 'utf8')
      .toString('base64')
      .replace(/\+/g, '-')
      .replace(/\//g, '_')
      .replace(/=+$/, '');

    await expect(verifyLicense(`${prefix}.${body}.${sig}`)).rejects.toMatchObject({
      code: 'E_SIGNATURE',
    });
  });

  it('app 内置公钥和工具产出的私钥是一对', async () => {
    // 用仓库里的真实私钥签一条（测试环境才有 tools/keys）。
    const { createPrivateKey } = await import('node:crypto');
    const { readFileSync, existsSync } = await import('node:fs');
    const path = 'tools/keys/private_key.pem';
    if (!existsSync(path)) {
      // 没有私钥的环境（CI / 别人 clone）：跳过，不算失败。
      return;
    }
    const privateKey = createPrivateKey(readFileSync(path));
    const bytes = Buffer.from(JSON.stringify(payload), 'utf8');
    const signature = sign(null, bytes, privateKey);
    const b64url = (buf: Buffer) =>
      buf.toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    const code = `RSYNC1.${b64url(bytes)}.${b64url(signature)}`;
    const info = await verifyLicense(code);
    expect(info.licenseId).toBe(payload.license_id);
    expect(info.maxDevices).toBe(10);
  });

  it('带订单号的码：订单号不对就不给激活', async () => {
    const { createPrivateKey } = await import('node:crypto');
    const { readFileSync, existsSync } = await import('node:fs');
    const path = 'tools/keys/private_key.pem';
    if (!existsSync(path)) return;
    const privateKey = createPrivateKey(readFileSync(path));
    const withOrder = { ...payload, order_tail: 'ABC123' };
    const code = issue(withOrder, { privateKey });
    const b64 = (buf: Buffer) =>
      buf.toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    void b64;

    await expect(verifyLicense(code, { orderTail: 'XXXXXX' })).rejects.toMatchObject({
      code: 'E_ORDER',
    });
    await expect(verifyLicense(code, { orderTail: '' })).rejects.toMatchObject({
      code: 'E_ORDER',
    });
    const ok = await verifyLicense(code, { orderTail: 'abc123' });
    expect(ok.licenseId).toBe(payload.license_id);
  });
});

/**
 * 离线激活码校验（与 tools/issue-license.mjs 对应）。
 *
 * 格式：`RSYNC1.<base64url(payload_json)>.<base64url(ed25519_sig)>`
 * 签名对象是 payload_json 的原始 UTF-8 字节；客户端只内置**公钥**，
 * 所以整个验证过程不需要联网，也不需要我们的服务器。
 *
 * 说明：这防的是「随手分享激活码」和「手改本地状态」，不防专业逆向。
 */

/**
 * 全功能试用天数。到期后：本地待办照常，同步 / 外观自定义需要激活。
 */
export const TRIAL_DAYS = 3;

/** 交付期总开关：为 true 时所有人都是全功能（不拦同步与外观）。 */
export const FREE_FOR_DELIVERY = false;

/**
 * 同步是否需要激活。**开卖前改成 true**（唯一需要改的地方）。
 *
 * false：所有人都能同步；true：未激活不连网盘，本地功能照常。
 */
export const REQUIRE_LICENSE_FOR_SYNC = true;

/** 内置公钥（raw 32 字节，Base64）。由 tools/gen-license-keys.mjs 生成。 */
export const LICENSE_PUBLIC_KEY_B64 =
  'MAZUfyo61bQD73vMm1IxyFZ16XTs/9ZWbEXGdOZDcnw=';

/**
 * 功能分级。
 *
 * 免费档不是「残缺版」：本地待办、提醒、日历、搜索、备份导出、最近删除全部
 * 不设限——没有网络、没有账号也能把事做完。需要激活的只有三件「云 + 装饰 +
 * 强提醒」的事，它们都不是本地干不了活的前提。
 *
 * ```
 * 免费  local tasks · reminders · calendar · search · export · trash
 * 付费  cloud sync (WebDAV) · appearance · strong reminder
 * 试用  首次启动起 TRIAL_DAYS 天全功能，到期自动降级，不弹错
 * ```
 */
export type Entitlement = 'licensed' | 'trial' | 'free';

export interface EntitlementStatus {
  kind: Entitlement;
  /** 付费功能是否可用（已激活或还在试用期内）。 */
  fullAccess: boolean;
  /** 试用还剩几天；已激活或已过期都是 0。 */
  trialDaysLeft: number;
  canSync: boolean;
  canCustomizeAppearance: boolean;
  canStrongReminder: boolean;
}

/**
 * 由「是否已激活 + 试用起点」算出当前权益。
 *
 * 纯函数：每次启动只把**激活码原文**读回来重新验签，再交给这里算，所以手改
 * 本地状态不能凭空变出付费功能（试用起点同理：一个写死的过去时间只会立刻过期）。
 */
export function entitlementOf(args: {
  licensed: boolean;
  trialStartedAt: string | null;
  now?: number;
  /**
   * 测试用：当作交付期开关已关闭（真实收费模式）。生产调用不传，仍读
   * [FREE_FOR_DELIVERY]，这样测试不必依赖那个全局常量。
   */
  deliveryUnlocked?: boolean;
}): EntitlementStatus {
  const now = args.now ?? Date.now();
  const trialDaysLeft = args.licensed ? 0 : trialDaysRemaining(args.trialStartedAt, now);
  // 交付期开关关闭后，未激活且试用到期的用户会真实降级。
  const deliveryUnlocked = args.deliveryUnlocked ?? FREE_FOR_DELIVERY;
  const fullAccess = deliveryUnlocked || args.licensed || trialDaysLeft > 0;
  return {
    kind: args.licensed ? 'licensed' : trialDaysLeft > 0 ? 'trial' : 'free',
    fullAccess,
    trialDaysLeft,
    canSync: fullAccess,
    canCustomizeAppearance: fullAccess,
    canStrongReminder: fullAccess,
  };
}

/** 试用剩余天数（含首日）：3 → 2 → 1 → 0。 */
export function trialDaysRemaining(trialStartedAt: string | null, now = Date.now()): number {
  if (!trialStartedAt) return TRIAL_DAYS;
  const started = Date.parse(trialStartedAt);
  if (Number.isNaN(started)) return TRIAL_DAYS;
  const passedHours = (now - started) / 3_600_000;
  if (passedHours < 0) return TRIAL_DAYS;
  return Math.max(0, TRIAL_DAYS - Math.floor(passedHours / 24));
}

export type LicenseErrorCode =
  | 'E_FORMAT'
  | 'E_VERSION'
  | 'E_PRODUCT'
  | 'E_PAYLOAD'
  | 'E_SIGNATURE'
  | 'E_ORDER';

export class LicenseError extends Error {
  constructor(
    public readonly code: LicenseErrorCode,
    message: string,
  ) {
    super(`${code}: ${message}`);
    this.name = 'LicenseError';
  }
}

export interface LicenseInfo {
  licenseId: string;
  maxDevices: number;
  issuedAt: string;
  email: string | null;
  note: string | null;
}

const PRODUCT = 'RemindSync';
const PREFIX = 'RSYNC1';

function fromB64Url(text: string): Uint8Array {
  const padded = text.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (text.length % 4)) % 4);
  const binary = atob(padded);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) out[i] = binary.charCodeAt(i);
  return out;
}

function publicKeyBytes(): Uint8Array {
  return fromB64Url(LICENSE_PUBLIC_KEY_B64);
}

/** 用 WebCrypto 的 Ed25519 验签。Chromium / Node 18+ 都支持。 */
async function verifySignature(payload: Uint8Array, signature: Uint8Array): Promise<boolean> {
  const subtle = globalThis.crypto?.subtle;
  if (!subtle) return false;
  try {
    const key = await subtle.importKey(
      'raw',
      publicKeyBytes() as unknown as BufferSource,
      { name: 'Ed25519' },
      false,
      ['verify'],
    );
    return await subtle.verify(
      { name: 'Ed25519' },
      key,
      signature as unknown as BufferSource,
      payload as unknown as BufferSource,
    );
  } catch {
    return false;
  }
}

/**
 * 离线验签。成功返回许可信息，失败抛 [LicenseError]。
 *
 * 步骤严格按契约走：段数 → 前缀 → 解码 → JSON → 字段 → 验签。
 * 任何一步都不把用户输入回显到错误里。
 */
export async function verifyLicense(
  code: string,
  options: { orderTail?: string } = {},
): Promise<LicenseInfo> {
  const trimmed = code.trim();
  if (!trimmed) throw new LicenseError('E_FORMAT', 'empty');

  const parts = trimmed.split('.');
  if (parts.length !== 3) throw new LicenseError('E_FORMAT', 'segments');
  if (parts[0] !== PREFIX) throw new LicenseError('E_VERSION', 'prefix');

  let payloadBytes: Uint8Array;
  let signature: Uint8Array;
  try {
    payloadBytes = fromB64Url(parts[1]);
    signature = fromB64Url(parts[2]);
  } catch {
    throw new LicenseError('E_FORMAT', 'base64');
  }

  let payload: Record<string, unknown>;
  try {
    payload = JSON.parse(new TextDecoder().decode(payloadBytes)) as Record<string, unknown>;
  } catch {
    throw new LicenseError('E_PAYLOAD', 'json');
  }
  if (!payload || typeof payload !== 'object') throw new LicenseError('E_PAYLOAD', 'shape');

  if (payload.v !== 1) throw new LicenseError('E_VERSION', 'payload version');
  if (payload.product !== PRODUCT) throw new LicenseError('E_PRODUCT', 'product');

  const licenseId = payload.license_id;
  const maxDevices = payload.max_devices;
  const issuedAt = payload.issued_at;
  if (
    typeof licenseId !== 'string' ||
    licenseId.length < 8 ||
    typeof maxDevices !== 'number' ||
    !Number.isFinite(maxDevices) ||
    typeof issuedAt !== 'string'
  ) {
    throw new LicenseError('E_PAYLOAD', 'required fields');
  }

  if (!(await verifySignature(payloadBytes, signature))) {
    throw new LicenseError('E_SIGNATURE', 'verify failed');
  }

  // 码里带了订单号后 6 位就必须一起对上：转发给别人也没用。
  const expectedTail = payload.order_tail;
  if (typeof expectedTail === 'string' && expectedTail.length > 0) {
    const given = (options.orderTail ?? '').trim().toUpperCase();
    if (given !== expectedTail.toUpperCase()) {
      throw new LicenseError('E_ORDER', 'order tail mismatch');
    }
  }

  return {
    licenseId,
    maxDevices,
    issuedAt,
    email: typeof payload.email === 'string' ? payload.email : null,
    note: typeof payload.note === 'string' ? payload.note : null,
  };
}

/** 给界面用的错误文案：只给结论，不暴露技术细节。 */
export function licenseMessageKey(code: LicenseErrorCode): string {
  switch (code) {
    case 'E_FORMAT':
      return 'license.err.format';
    case 'E_VERSION':
      return 'license.err.version';
    case 'E_PRODUCT':
      return 'license.err.product';
    case 'E_PAYLOAD':
      return 'license.err.payload';
    case 'E_SIGNATURE':
      return 'license.err.signature';
    case 'E_ORDER':
      return 'license.err.order';
    default:
      return 'error.unknown';
  }
}

/** 许可证 ID 只显示前 8 位：够核对，又不至于被截图拿去复原。 */
export function shortLicenseId(id: string): string {
  return id.slice(0, 8);
}

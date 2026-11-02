/**
 * 局域网优先同步：桌面端这一侧。
 *
 * 协议和手机端 `app_flutter/lib/sync/lan_sync.dart` 逐条对齐，不是第二套同步：
 * 同步引擎仍然说 WebDAV，只是 base URL 从网盘换成
 * `http://<对方 IP>:48620`。加密信封、文件名 HMAC、manifest/oplog 的结构
 * 一个字节都没变。
 *
 * 每个请求带 `x-remindsync-key: <同步密钥指纹>`；Basic 认证的用户名固定为
 * `remindsync`，密码是配对时对方发的一次性长期 secret。
 *
 * 浏览器/桌面渲染进程有 `connect-src 'self'` 的 CSP，所以实际请求走本机
 * 已有的 WebDAV 中继（server/relay.mjs）。中继只转发密文，并在转发时把
 * `x-remindsync-key` 原样带上。测试/原生环境可以把 mode 设为 `direct`。
 */

import type { WebdavConfig } from './types';
import { WebdavClient, WebdavError } from './webdav';

export const LAN_PORT = 48620;
export const LAN_PAIR_PATH = '.remindsync/pair';
export const LAN_INFO_PATH = '.remindsync/info';

/** 一台在同一局域网里、可以被当作 WebDAV 网盘使用的设备。 */
export interface LanPeer {
  deviceId: string;
  name: string;
  host: string;
  port: number;
  /** 配对时对方发的一次性共享密钥，用作 WebDAV 的 Basic 密码。 */
  secret: string;
  /** 配对时双方核对过的同步密钥指纹。每个请求都带上它。 */
  keyFingerprint: string;
}

export interface LanSettings {
  enabled: boolean;
  peers: LanPeer[];
}

export interface LanServerStatus {
  running: boolean;
  port: number;
  addresses: string[];
  pairingCode: string | null;
  fingerprint: string;
  error: string | null;
  /** 本机把 lan-share 当网盘读回本地库时用的对端。 */
  selfPeer: LanPeer | null;
}

/** 界面上看到的局域网状态 = 用户设置 + 本机共享端运行状态。 */
export interface LanState extends LanSettings {
  server: LanServerStatus;
}

export const emptyLanServerStatus: LanServerStatus = {
  running: false,
  port: LAN_PORT,
  addresses: [],
  pairingCode: null,
  fingerprint: '',
  error: null,
  selfPeer: null,
};

export const emptyLanState: LanState = {
  enabled: false,
  peers: [],
  server: emptyLanServerStatus,
};

/** 失败信息用 i18n key 表示，界面负责翻成人话。 */
export interface LanFailure {
  ok: false;
  messageKey: string;
  args?: Record<string, string | number>;
  detail?: string;
}

export type LanCheck = { ok: true } | LanFailure;

export interface LanPairResult {
  peer: LanPeer | null;
  messageKey?: string;
  args?: Record<string, string | number>;
  detail?: string;
}

/** 把用户输入的地址（`192.168.1.5`、`192.168.1.5:48620`、带 http:// 的）规整。 */
export function parseLanAddress(raw: string): { host: string; port: number } | null {
  let text = String(raw ?? '').trim();
  if (!text) return null;
  if (!text.includes('://')) text = `http://${text}`;
  let url: URL;
  try {
    url = new URL(text);
  } catch {
    return null;
  }
  if (url.protocol !== 'http:' || !url.hostname) return null;
  const host = url.hostname.replace(/^\[|\]$/g, '');
  if (!host) return null;
  const port = url.port ? Number(url.port) : LAN_PORT;
  if (!Number.isInteger(port) || port <= 0 || port > 65535) return null;
  return { host, port };
}

export function lanBaseUrl(host: string, port: number): string {
  const formatted = host.includes(':') && !host.startsWith('[') ? `[${host}]` : host;
  return `http://${formatted}:${port}`;
}

export interface LanConfigOptions {
  /**
   * `relay` 走同源的本机中继（桌面/浏览器，CSP 允许）；
   * `direct` 直接连对方（Node 测试、原生壳）。
   */
  mode?: 'relay' | 'direct';
  relayBase?: string;
  relayToken?: string;
}

/**
 * 把一台局域网设备变成一个普通的 WebDAV 配置。
 *
 * `root` 为空：对方的共享目录就是同步根，不再拼目录名——和手机端
 * `_configFor` 里 `root: ''` 完全一致。
 */
export function lanConfigFor(peer: LanPeer, options: LanConfigOptions = {}): WebdavConfig {
  return {
    url: lanBaseUrl(peer.host, peer.port),
    username: 'remindsync',
    password: peer.secret,
    root: '',
    mode: options.mode ?? 'relay',
    relayBase: options.relayBase,
    relayToken: options.relayToken,
    // 所有请求（包括 PROPFIND / PUT / 配对 / 检查）都带上它。
    headers: { 'x-remindsync-key': peer.keyFingerprint },
  };
}

/** 这一轮该走哪台设备：开关开着、指纹一致、secret 齐全才算。 */
export function selectLanPeer(settings: LanSettings | null | undefined, fingerprint: string | null | undefined): LanPeer | null {
  if (!settings?.enabled || !fingerprint) return null;
  for (const peer of settings.peers ?? []) {
    if (!peer || typeof peer.host !== 'string' || !peer.host) continue;
    if (peer.keyFingerprint !== fingerprint) continue;
    if (!peer.secret) continue;
    return peer;
  }
  return null;
}

/** 从损坏的持久化数据里恢复出安全的默认值。 */
export function normalizeLanSettings(raw: unknown): LanSettings {
  const value = raw as { enabled?: unknown; peers?: unknown } | null;
  const peers: LanPeer[] = [];
  if (Array.isArray(value?.peers)) {
    for (const item of value.peers) {
      const peer = item as Partial<LanPeer> | null;
      if (!peer || typeof peer.host !== 'string' || !peer.host) continue;
      if (typeof peer.secret !== 'string' || !peer.secret) continue;
      peers.push({
        deviceId: typeof peer.deviceId === 'string' ? peer.deviceId : '',
        name: typeof peer.name === 'string' && peer.name ? peer.name : peer.host,
        host: peer.host,
        port: Number.isInteger(peer.port) ? Number(peer.port) : LAN_PORT,
        secret: peer.secret,
        keyFingerprint: typeof peer.keyFingerprint === 'string' ? peer.keyFingerprint : '',
      });
    }
  }
  return { enabled: value?.enabled === true, peers };
}

function failureFromError(error: unknown): LanFailure {
  if (error instanceof WebdavError) {
    if (error.status === 401 || error.status === 403) {
      return { ok: false, messageKey: 'lan.error.rejected', detail: error.message };
    }
    if (error.status === 0) {
      return { ok: false, messageKey: 'lan.error.unreachable', detail: error.message };
    }
    return {
      ok: false,
      messageKey: 'lan.error.no_response',
      args: { status: error.status },
      detail: error.message,
    };
  }
  return {
    ok: false,
    messageKey: 'lan.error.unreachable',
    detail: error instanceof Error ? error.message : String(error),
  };
}

/**
 * 同步前先敲一下门：能连上、认证通过、指纹一致才走局域网。
 *
 * 返回 `{ok:true}` 表示可以用；否则 messageKey + detail 是回退到网盘时要写进
 * 「最近问题」的原因。
 */
export async function lanCheck(
  peer: LanPeer,
  options: LanConfigOptions & { fetchImpl?: typeof fetch; timeoutMs?: number } = {},
): Promise<LanCheck> {
  const client = new WebdavClient(lanConfigFor(peer, options), { fetchImpl: options.fetchImpl });
  try {
    const response = await client.request('GET', LAN_INFO_PATH, { timeoutMs: options.timeoutMs ?? 4000 });
    const text = response.body ? new TextDecoder().decode(response.body) : '';
    let info: { fingerprint?: unknown } | null = null;
    try {
      info = JSON.parse(text) as { fingerprint?: unknown } | null;
    } catch {
      return { ok: false, messageKey: 'lan.error.bad_response' };
    }
    if (!info || info.fingerprint !== peer.keyFingerprint) {
      return { ok: false, messageKey: 'lan.error.key_mismatch' };
    }
    return { ok: true };
  } catch (error) {
    return failureFromError(error);
  }
}

/**
 * 用 6 位配对码换回一个长期共享密钥。
 *
 * 手机端 `LanPairing.pair` 的桌面版：地址规整、POST 配对、核对双方指纹、
 * 拿回 secret。错误一律变成 i18n key，界面不需要知道 HTTP 细节。
 */
export async function lanPair(args: {
  address: string;
  code: string;
  localDeviceId: string;
  localName: string;
  localFingerprint: string;
  options?: LanConfigOptions & { fetchImpl?: typeof fetch; timeoutMs?: number };
}): Promise<LanPairResult> {
  const options = args.options ?? {};
  const parsed = parseLanAddress(args.address);
  if (!parsed) return { peer: null, messageKey: 'lan.error.address' };
  if (!args.localFingerprint) return { peer: null, messageKey: 'lan.error.no_fingerprint' };

  const config: WebdavConfig = {
    url: lanBaseUrl(parsed.host, parsed.port),
    username: 'remindsync',
    password: '',
    root: '',
    mode: options.mode ?? 'relay',
    relayBase: options.relayBase,
    relayToken: options.relayToken,
    headers: { 'x-remindsync-key': args.localFingerprint },
  };
  const client = new WebdavClient(config, { fetchImpl: options.fetchImpl });
  try {
    const response = await client.request('POST', LAN_PAIR_PATH, {
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        code: args.code.trim(),
        deviceId: args.localDeviceId,
        name: args.localName,
      }),
      timeoutMs: options.timeoutMs ?? 8000,
    });
    const text = response.body ? new TextDecoder().decode(response.body) : '';
    let json: Record<string, unknown>;
    try {
      json = JSON.parse(text) as Record<string, unknown>;
    } catch {
      return { peer: null, messageKey: 'lan.error.bad_response' };
    }
    const remoteFingerprint = typeof json.fingerprint === 'string' ? json.fingerprint : '';
    if (!remoteFingerprint || remoteFingerprint !== args.localFingerprint) {
      return { peer: null, messageKey: 'lan.error.key_mismatch' };
    }
    const secret = typeof json.secret === 'string' ? json.secret : '';
    if (!secret) return { peer: null, messageKey: 'lan.error.bad_response' };
    return {
      peer: {
        deviceId: typeof json.deviceId === 'string' ? json.deviceId : '',
        name: typeof json.name === 'string' && json.name ? json.name : 'LAN',
        host: parsed.host,
        port: parsed.port,
        secret,
        keyFingerprint: remoteFingerprint,
      },
    };
  } catch (error) {
    if (error instanceof WebdavError) {
      if (error.status === 403) return { peer: null, messageKey: 'lan.error.wrong_code' };
      if (error.status === 409) return { peer: null, messageKey: 'lan.error.not_ready' };
      if (error.status === 400) return { peer: null, messageKey: 'lan.error.bad_response' };
      if (error.status === 0) {
        return { peer: null, messageKey: 'lan.error.unreachable', detail: error.message };
      }
      return {
        peer: null,
        messageKey: 'lan.error.http',
        args: { status: error.status },
        detail: error.message,
      };
    }
    return {
      peer: null,
      messageKey: 'lan.error.unreachable',
      detail: error instanceof Error ? error.message : String(error),
    };
  }
}

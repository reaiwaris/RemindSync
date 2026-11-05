/**
 * 桌面端外观：背景照片 + 毛玻璃 + 卡片透明度。
 *
 * 和手机端一个思路：
 *   · **照片只在本地**（data URL 存 IndexedDB），不进同步 —— 一张几 MB 的图
 *     会把 WebDAV 额度吃光；
 *   · **数字和颜色**（模糊、透明度、圆角、优先级颜色）才是跨设备同步的那部分，
 *     手机推过来的 `s:prefs` 就应用在这里。
 *
 * 应用方式是往 `<html>` 上写 CSS 变量，样式表里所有卡片读这些变量，
 * 于是「一套变量改完，整站同时变」。
 */
import type { DataStore } from './db';
import type { Density, ThemeMode } from './types';

export interface Appearance {
  /** 背景图（data URL）。空串表示没有背景。 */
  background: string;
  /** 背景模糊，0–24。 */
  blur: number;
  /** 小卡片（任务卡/按钮）不透明度，0.20–0.90。 */
  cardAlpha: number;
  /** 大卡片（弹窗/面板/底栏）不透明度，0.50–0.90。 */
  largeAlpha: number;
  /** 圆角基准。 */
  radius: number;
  /** 是否走玻璃（有背景时才真正生效）。 */
  glass: boolean;
  /** 优先级颜色（十六进制，不带 #）。 */
  priorityHigh: string;
  priorityMedium: string;
  priorityLow: string;
  priorityNone: string;
}

export const defaultAppearance: Appearance = {
  background: '',
  blur: 8,
  cardAlpha: 0.30,
  largeAlpha: 0.5,
  radius: 12,
  glass: true,
  priorityHigh: 'E5484D',
  priorityMedium: '6B6B6B',
  priorityLow: '5FB865',
  priorityNone: 'C9C9C9',
};

export const APPEARANCE_META_KEY = 'appearance';

/**
 * 外观的两层模型：**存储值**与**生效值**。
 *
 * - 存储值：用户亲手选的，写进本地库，永远保留——试用到期或换码都不动它。
 * - 生效值：界面真正使用的。未授权时强制等于应用默认外观；授权后原样恢复。
 *
 * 只在渲染层读生效值，就不会出现「控件能点、界面却没变」或「到期后设置
 * 被清空、激活还得重选一遍」这两种都让人恼火的结果。
 */
export interface AppearanceSettings {
  theme: ThemeMode;
  density: Density;
  /** 背景、毛玻璃、圆角、主题色等（见 Appearance）。 */
  visual: Appearance;
}

export const defaultAppearanceSettings: AppearanceSettings = {
  theme: 'system',
  density: 'standard',
  visual: defaultAppearance,
};

/** 读出来的局部数据补全成完整外观；坏字段回落到默认值。 */
export function normalizeAppearance(saved: Partial<Appearance> | null | undefined): Appearance {
  return { ...defaultAppearance, ...(saved ?? {}) };
}

/**
 * 由存储值算出当前生效值。
 *
 * `fullAccess === false` 时返回应用默认外观；否则原样返回存储值。纯函数，
 * 方便直接测「到期降级 / 激活恢复」，不依赖 FREE_FOR_DELIVERY。
 */
export function resolveAppearanceSettings(
  stored: Partial<AppearanceSettings> | null | undefined,
  fullAccess: boolean,
): AppearanceSettings {
  if (!fullAccess) {
    return {
      theme: defaultAppearanceSettings.theme,
      density: defaultAppearanceSettings.density,
      visual: { ...defaultAppearance },
    };
  }
  return {
    theme: stored?.theme ?? defaultAppearanceSettings.theme,
    density: stored?.density ?? defaultAppearanceSettings.density,
    visual: normalizeAppearance(stored?.visual),
  };
}

/** 从库里读一次存储值（不应用）。 */
export async function readAppearance(store: DataStore): Promise<Appearance> {
  return normalizeAppearance(await store.getMeta<Partial<Appearance>>(APPEARANCE_META_KEY));
}

/** 从库里读一次，并把结果写进 CSS 变量。 */
export async function loadAppearance(store: DataStore): Promise<Appearance> {
  const merged = await readAppearance(store);
  applyAppearance(merged);
  return merged;
}

export async function saveAppearance(
  store: DataStore,
  next: Appearance,
): Promise<void> {
  await store.setMeta(APPEARANCE_META_KEY, next);
  applyAppearance(next);
}

/** 把外观写进 `<html>` 的 CSS 变量。 */
export function applyAppearance(a: Appearance): void {
  // 测试与 SSR 里没有 document：外观是纯展示层的事，缺了它不该报错。
  if (typeof document === 'undefined') return;
  const root = document.documentElement;
  root.style.setProperty('--glass-blur', `${a.blur}px`);
  root.style.setProperty('--card-alpha', String(a.cardAlpha));
  root.style.setProperty('--large-alpha', String(a.largeAlpha));
  // 圆角：一个基准推出四档，和手机端的 AppRadius 一致。
  root.style.setProperty('--app-radius', `${a.radius}px`);
  root.style.setProperty('--app-radius-card', `${a.radius + 4}px`);
  root.style.setProperty('--app-radius-control', `${a.radius}px`);
  root.style.setProperty('--app-radius-sheet', `${a.radius + 12}px`);
  root.style.setProperty('--priority-high', `#${a.priorityHigh}`);
  root.style.setProperty('--priority-medium', `#${a.priorityMedium}`);
  root.style.setProperty('--priority-low', `#${a.priorityLow}`);
  root.style.setProperty('--priority-none', `#${a.priorityNone}`);
  root.dataset.glass = a.glass && a.background ? 'on' : 'off';
  root.style.setProperty(
    '--app-background',
    a.background ? `url("${a.background}")` : 'none',
  );
}

/**
 * 手机推来的 `s:prefs` 快照。
 *
 * 只认里面那几个键：照片永远不在这里，所以别指望换设备能拿到同一张壁纸。
 */
export async function applySyncedPrefs(
  store: DataStore,
  raw: string,
): Promise<Appearance | null> {
  let incoming: Record<string, unknown>;
  try {
    const decoded = JSON.parse(raw);
    if (!decoded || typeof decoded !== 'object') return null;
    incoming = decoded as Record<string, unknown>;
  } catch {
    return null;
  }
  const current = (await store.getMeta<Partial<Appearance>>(APPEARANCE_META_KEY)) ?? {};
  const next: Appearance = { ...defaultAppearance, ...current };

  const asString = (value: unknown): string | null =>
    typeof value === 'string' && /^[0-9a-fA-F]{6}$/.test(value) ? value.toUpperCase() : null;
  const asNumber = (value: unknown): number | null =>
    typeof value === 'number' && Number.isFinite(value) ? value : null;

  for (const key of ['priorityHigh', 'priorityMedium', 'priorityLow', 'priorityNone'] as const) {
    const value = asString(incoming[key]);
    if (value) next[key] = value;
  }
  const glass = incoming.glassEnabled;
  if (typeof glass === 'boolean') next.glass = glass;
  for (const [key, min, max] of [
    ['blur', 0, 24],
    ['cardAlpha', 0.2, 0.9],
    ['largeAlpha', 0.5, 0.9],
    ['radius', 6, 24],
  ] as const) {
    const value = asNumber(incoming[key]);
    if (value !== null && value >= min && value <= max) next[key] = value;
  }

  await saveAppearance(store, next);
  return next;
}

/** 外观偏好在网盘上的文档 id（和手机端的 `s:prefs` 一致）。 */
export const PREFS_DOC_ID = 's:prefs';

/** 推给别的设备的那份快照：只有数字和颜色。 */
export function appearanceJson(a: Appearance): string {
  return JSON.stringify({
    priorityHigh: a.priorityHigh,
    priorityMedium: a.priorityMedium,
    priorityLow: a.priorityLow,
    priorityNone: a.priorityNone,
    glassEnabled: a.glass,
    cardAlpha: a.cardAlpha,
    largeAlpha: a.largeAlpha,
    blur: a.blur,
    radius: a.radius,
  });
}

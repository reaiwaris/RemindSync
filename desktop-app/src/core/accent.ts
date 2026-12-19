/**
 * 强调色：外观设置里的那几个预设。
 *
 * 这里只做一件事——把 `<html data-accent>` 拨到某个预设上。真正的颜色写在
 * `styles/tokens.css` 的 `[data-accent='…']` 块里，组件一个都不认颜色名字：
 * 按钮读 `--accent-bg` / `--accent-fg`，分段控件的选中态读 `--bg-selected`，
 * 于是「加一个预设」等于「加一段 CSS」，不用碰任何组件。
 *
 * 为什么存 localStorage 而不是加密库：它纯粹是本机的观感偏好，一键就能重选，
 * 没有跟着同步数据走一趟 WebDAV 的必要。
 */

export type AccentId = 'azure' | 'mono' | 'graphite' | 'silver' | 'sage' | 'clay';

/** localStorage 里的键；换名字等于把老用户的设置丢掉，别动。 */
export const ACCENT_STORAGE_KEY = 'remindsync.accent';

/**
 * 预设清单：黑、白、灰三个中性档 + 两个低饱和主色。
 *
 * 顺序就是设置页里圆点的顺序，默认第一个（墨黑，和旧版完全一致）。
 */
export const ACCENT_OPTIONS: ReadonlyArray<{ id: AccentId; labelKey: string }> = [
  { id: 'azure', labelKey: 'settings.accent.azure' },
  { id: 'mono', labelKey: 'settings.accent.mono' },
  { id: 'graphite', labelKey: 'settings.accent.graphite' },
  { id: 'silver', labelKey: 'settings.accent.silver' },
  { id: 'sage', labelKey: 'settings.accent.sage' },
  { id: 'clay', labelKey: 'settings.accent.clay' },
];

export const DEFAULT_ACCENT: AccentId = 'azure';

export function isAccentId(value: unknown): value is AccentId {
  return typeof value === 'string' && ACCENT_OPTIONS.some((option) => option.id === value);
}

/** 读回上次的选择；没存过、存坏了、隐私模式禁写，都回落到默认。 */
export function readAccent(): AccentId {
  try {
    const raw = localStorage.getItem(ACCENT_STORAGE_KEY);
    return isAccentId(raw) ? raw : DEFAULT_ACCENT;
  } catch {
    return DEFAULT_ACCENT;
  }
}

/** 只应用，不落盘——启动时和无权限降级时用它。 */
export function applyAccent(id: AccentId): void {
  // 测试与 SSR 里没有 document：外观是纯展示层的事，缺了它不该报错。
  if (typeof document === 'undefined') return;
  document.documentElement.dataset.accent = id;
}

/** 用户亲手选了一个：立刻生效，并且记住。 */
export function setAccent(id: AccentId): void {
  applyAccent(id);
  try {
    localStorage.setItem(ACCENT_STORAGE_KEY, id);
  } catch {
    // 隐私模式会拒绝写入；这次选择仍然立即生效。
  }
}

/* ------------------------------------------------------------------ */
/* 主题与密度的「落地值」缓存                                          */
/* ------------------------------------------------------------------ */

/**
 * 主题和密度的**存储值**在本地库里（`MetaKey.theme` / `MetaKey.density`），
 * 这两把钥匙存的是**刚刚写进 `<html>` 的那两个值**，只为了下一次启动的第一帧：
 *
 * 数据库要解密、React 要挂载，都赶不上浏览器画第一帧。没有这份缓存时，深色
 * 用户每次启动都会先看到一瞬白底。`store.applyDocumentTheme()` 每次落地都会
 * 刷新它，所以缓存永远等于界面上一次的样子，不会和真相跑偏——真相仍然在库里。
 */
export const THEME_CACHE_KEY = 'remindsync.theme';
export const DENSITY_CACHE_KEY = 'remindsync.density';

const DENSITIES = new Set(['compact', 'standard', 'relaxed']);

export function rememberLook(theme: 'light' | 'dark', density: string): void {
  try {
    localStorage.setItem(THEME_CACHE_KEY, theme);
    localStorage.setItem(DENSITY_CACHE_KEY, density);
  } catch {
    // 写不进去只是下次启动闪一帧，不影响本次。
  }
}

/** 启动时先按缓存贴一次；store 就绪后会用它算出来的真相覆盖。 */
export function applyCachedLook(): void {
  if (typeof document === 'undefined') return;
  try {
    const theme = localStorage.getItem(THEME_CACHE_KEY);
    const density = localStorage.getItem(DENSITY_CACHE_KEY);
    if (theme === 'light' || theme === 'dark') document.documentElement.dataset.theme = theme;
    if (density && DENSITIES.has(density)) document.documentElement.dataset.density = density;
  } catch {
    // 读不到就用 tokens.css 里的默认值。
  }
}

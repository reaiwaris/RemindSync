/**
 * i18n runtime.
 *
 * Deliberately tiny: the two tables are statically typed, so a missing key is a
 * compile error and runtime fallback is only a safety net for data-driven keys.
 * Language changes take effect immediately because components subscribe to the
 * store's locale value.
 */

import type { Locale } from '../core/types';
import { zhHans } from './zh-Hans';
import { en } from './en';
import { extra, toHant } from './languages';

export type LocaleKey = keyof typeof zhHans;
export type MessageTable = Record<LocaleKey, string>;

export const tables = { 'zh-Hans': zhHans as MessageTable, en } as const;

export const LOCALES: Locale[] = [
  'zh-Hans',
  'zh-Hant',
  'ja',
  'es',
  'fr',
  'de',
  'en',
  'system',
];

export function missingKeys(): string[] {
  const zh = new Set(Object.keys(zhHans));
  const keys = new Set(Object.keys(en));
  return [...zh].filter((k) => !keys.has(k)).concat([...keys].filter((k) => !zh.has(k)));
}

export type TranslateArgs = Record<string, string | number>;

/// 已经解析过的语言（不会是 system）。
export type ResolvedLocale = Exclude<Locale, 'system'>;

/// 「跟随系统」时用浏览器/系统的语言。
export function resolveLocale(locale: Locale): ResolvedLocale {
  return locale === 'system' ? (systemLocale() as ResolvedLocale) : locale;
}

export function systemLocale(): Locale {
  if (typeof navigator === 'undefined') return 'en';
  const raw = navigator.language || 'en';
  const code = raw.toLowerCase();
  if (code.startsWith('zh')) {
    return /hant|tw|hk|mo/.test(code) ? 'zh-Hant' : 'zh-Hans';
  }
  if (code.startsWith('ja')) return 'ja';
  if (code.startsWith('es')) return 'es';
  if (code.startsWith('fr')) return 'fr';
  if (code.startsWith('de')) return 'de';
  return 'en';
}

export function translate(rawLocale: Locale, key: string, args?: TranslateArgs): string {
  // 「跟随系统」在翻译这一步解析，调用方不用到处判断。
  const locale = resolveLocale(rawLocale);
  const zh = zhHans as Record<string, string>;
  const enTable = en as Record<string, string>;

  let template: string;
  if (locale === 'zh-Hans') {
    template = zh[key] ?? enTable[key] ?? key;
  } else if (locale === 'zh-Hant') {
    // 繁體：把简体文本整体转换，覆盖率 100%。
    template = toHant(zh[key] ?? enTable[key] ?? key);
  } else {
    const overrides = extra[locale] as Record<string, string> | undefined;
    template = overrides?.[key] ?? enTable[key] ?? zh[key] ?? key;
  }
  if (!args) return template;
  return template.replace(/\{(\w+)\}/g, (whole, name: string) => {
    const value = args[name];
    return value === undefined ? whole : String(value);
  });
}

export interface Translator {
  (key: string, args?: TranslateArgs): string;
  locale: Locale;
}

export function createTranslator(locale: Locale): Translator {
  const fn = ((key: string, args?: TranslateArgs) => translate(locale, key, args)) as Translator;
  fn.locale = locale;
  return fn;
}

/** Detect the closest supported locale from the browser. */
export function detectLocale(): Locale {
  if (typeof navigator === 'undefined') return 'zh-Hans';
  const languages = navigator.languages?.length ? navigator.languages : [navigator.language];
  for (const language of languages) {
    if (!language) continue;
    if (language.toLowerCase().startsWith('zh')) return 'zh-Hans';
    if (language.toLowerCase().startsWith('en')) return 'en';
  }
  return 'en';
}

export const localeLabels: Record<Locale, string> = {
  'zh-Hans': '简体中文',
  'zh-Hant': '繁體中文',
  ja: '日本語',
  es: 'Español',
  fr: 'Français',
  de: 'Deutsch',
  en: 'English',
  system: '跟随系统',
};

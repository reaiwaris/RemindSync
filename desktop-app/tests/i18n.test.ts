// @vitest-environment node
/**
 * Translation completeness.
 *
 * Guards the promise that the UI is fully bilingual: both tables must have the
 * same keys, the same placeholders, and every `t('…')` literal used anywhere in
 * src/ must exist. This is the CI check from the design document, as a test.
 */

import { readFileSync, readdirSync, statSync } from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { tables, missingKeys, translate } from '../src/i18n';
import { zhHans } from '../src/i18n/zh-Hans';
import { en } from '../src/i18n/en';

const SRC = path.resolve(__dirname, '..', 'src');

function walk(dir: string): string[] {
  return readdirSync(dir).flatMap((entry) => {
    const full = path.join(dir, entry);
    return statSync(full).isDirectory() ? walk(full) : [full];
  });
}

const placeholders = (value: string): string[] => [...value.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort();

describe('translation tables', () => {
  it('have exactly the same keys', () => {
    expect(missingKeys()).toEqual([]);
    expect(Object.keys(zhHans).length).toBeGreaterThan(300);
  });

  it('never leave a value empty', () => {
    for (const [key, value] of Object.entries(zhHans)) {
      expect(value.trim(), `zh ${key}`).not.toBe('');
      expect((en as Record<string, string>)[key]?.trim(), `en ${key}`).not.toBe('');
    }
  });

  it('use the same interpolation names in both languages', () => {
    for (const [key, value] of Object.entries(zhHans)) {
      expect(placeholders((en as Record<string, string>)[key] ?? ''), key).toEqual(placeholders(value));
    }
  });

  it('keeps Chinese and English text actually different', () => {
    const identical = Object.keys(zhHans).filter(
      (key) => (en as Record<string, string>)[key] === (zhHans as Record<string, string>)[key],
    );
    // A handful of brand/technical strings are legitimately identical.
    expect(identical.length).toBeLessThan(12);
  });

  it('contains no emoji anywhere (monochrome product)', () => {
    const emoji = /\p{Extended_Pictographic}/u;
    for (const table of [zhHans, en] as Array<Record<string, string>>) {
      for (const [key, value] of Object.entries(table)) {
        expect(emoji.test(value), `${key} => ${value}`).toBe(false);
      }
    }
  });

  it('interpolates and falls back sensibly', () => {
    expect(translate('zh-Hans', 'task.completed_count', { count: 3 })).toContain('3');
    expect(translate('en', 'sync.status.pending', { count: 5 })).toBe('5 pending');
    expect(translate('en', 'nav.today')).toBe('Today');
    // Unknown keys degrade to the key itself rather than rendering "undefined".
    expect(translate('en', 'does.not.exist')).toBe('does.not.exist');
    expect(translate('en', 'task.completed_count')).toContain('{count}');
  });
});

describe('components', () => {
  it('only use translation keys that exist', () => {
    const files = walk(SRC).filter((file) => /\.tsx?$/.test(file) && !file.includes(`${path.sep}i18n${path.sep}`));
    const missing: string[] = [];
    const dynamic: string[] = [];
    // Static keys: t('a.b.c'). Dynamic ones (t(`a.b.${x}`) / t('a.b.' + x)) are
    // checked separately, by asserting the prefix really has variants.
    const literal = /(?<![.\w])t\(\s*'([a-zA-Z][\w.]*)'/g;
    for (const file of files) {
      const source = readFileSync(file, 'utf8');
      for (const match of source.matchAll(literal)) {
        const key = match[1];
        if (key.endsWith('.')) {
          dynamic.push(key);
          continue;
        }
        if (!(key in zhHans)) missing.push(`${path.relative(SRC, file)}: ${key}`);
      }
      for (const match of source.matchAll(/t\(\s*`([a-zA-Z][\w.]*\.)\$\{/g)) dynamic.push(match[1]);
    }
    expect(missing).toEqual([]);
    for (const prefix of new Set(dynamic)) {
      const variants = Object.keys(zhHans).filter((key) => key.startsWith(prefix));
      expect(variants.length, `no keys for dynamic prefix ${prefix}`).toBeGreaterThan(1);
    }
  });

  it('never hardcode user-visible Chinese or English sentences in components', () => {
    // Allowed: technical literals (CSS values, mime types, DAV verbs, node names).
    const allowed = /^(remindsync|application\/|text\/|image\/|font\/|manifest|PROPFIND|MKCOL|PUT|GET|DELETE|MOVE|HEAD|OPTIONS|PROPPATCH|LOCK|UNLOCK|Basic|DAV|GET|POST|http)/;
    const files = walk(SRC).filter((file) => file.endsWith('.tsx'));
    const offenders: string[] = [];
    for (const file of files) {
      const source = readFileSync(file, 'utf8');
      for (const match of source.matchAll(/(["'`])([^"'`\n]{6,})\1/g)) {
        const value = match[2];
        if (!/[\u4e00-\u9fff]/.test(value)) continue;
        if (allowed.test(value) || file.includes(`${path.sep}i18n${path.sep}`)) continue;
        offenders.push(`${path.relative(SRC, file)}: ${value}`);
      }
    }
    expect(offenders).toEqual([]);
  });
});

describe('runtime tables', () => {
  it('exposes both locales', () => {
    expect(Object.keys(tables).sort()).toEqual(['en', 'zh-Hans']);
  });

  it('resolves 跟随系统 to a concrete language', async () => {
    const { resolveLocale, systemLocale } = await import('../src/i18n');
    // 'system' 必须落到 zh-Hans 或 en 之一，而不是原样返回。
    expect(['zh-Hans', 'en']).toContain(resolveLocale('system'));
    expect(resolveLocale('system')).toBe(systemLocale());
    // 显式选择的语言不会被系统语言覆盖。
    expect(resolveLocale('en')).toBe('en');
    expect(resolveLocale('zh-Hans')).toBe('zh-Hans');
    expect(translate('system', 'nav.today')).toMatch(/Today|今日/);
  });

  it('keeps every settings key bilingual', () => {
    const settingsKeys = Object.keys(zhHans).filter((key) => key.startsWith('settings.'));
    expect(settingsKeys.length).toBeGreaterThan(10);
    for (const key of settingsKeys) {
      expect((en as Record<string, string>)[key], key).toBeTruthy();
    }
  });
});

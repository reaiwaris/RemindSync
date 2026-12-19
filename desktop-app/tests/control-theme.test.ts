// @vitest-environment node
/**
 * 深色主题下表单控件底色一致性。
 *
 * 这里直接读样式源码做断言：所有输入类控件必须共用 `--control-bg`，
 * 而不是有的 `--bg-base`、有的 `--bg-surface`。token 只在 tokens.css 定义
 * 一次；浅色值保持原来的纯白。
 */

import { readFileSync } from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';

const ROOT = path.resolve(__dirname, '..');
const tokens = readFileSync(path.join(ROOT, 'src/styles/tokens.css'), 'utf8');
const app = readFileSync(path.join(ROOT, 'src/styles/app.css'), 'utf8');

function ruleBody(selector: string): string {
  const start = app.indexOf(selector);
  expect(start, `selector ${selector}`).toBeGreaterThanOrEqual(0);
  const open = app.indexOf('{', start);
  const close = app.indexOf('}', open);
  expect(open).toBeGreaterThanOrEqual(0);
  expect(close).toBeGreaterThan(open);
  return app.slice(open + 1, close);
}

describe('深色弹窗控件底色', () => {
  it('--control-bg 只在 tokens 里定义：浅色保持纯白，深色统一到 #151513', () => {
    const root = tokens.slice(tokens.indexOf(':root'), tokens.indexOf("[data-theme='dark']"));
    expect(root).toContain('--control-bg: #ffffff;');

    const dark = tokens.slice(tokens.indexOf("[data-theme='dark']"));
    expect(dark).toContain('--control-bg: #151513;');
    // 原生 date / datetime-local / 下拉的弹出层也跟着深色。
    expect(dark).toContain('color-scheme: dark;');
  });

  it('默认深色仍是暖中性黑，不是蓝黑', () => {
    const dark = tokens.slice(tokens.indexOf("[data-theme='dark']"));
    for (const line of [
      '--bg-base: #0b0b0a;',
      '--bg-surface: #151513;',
      '--bg-elevated: #1b1b19;',
      '--text-primary: #f4f4f1;',
      '--border-subtle: #262624;',
    ]) {
      expect(dark).toContain(line);
    }
  });

  it('input / textarea / select / picker / quickadd / listsearch 都用同一个 token', () => {
    for (const selector of ['.input,', '.picker {', '.quickadd {', '.listsearch {']) {
      const body = ruleBody(selector);
      expect(body, selector).toContain('background: var(--control-bg);');
      expect(body, selector).not.toContain('background: var(--bg-base);');
    }
  });

  it('手机上的深色 sheet 里，picker 和快捷输入跟 input 一样变白', () => {
    const start = app.indexOf('.overlay .sheet .input,');
    expect(start).toBeGreaterThanOrEqual(0);
    const open = app.indexOf('{', start);
    const header = app.slice(start, open);
    const body = app.slice(open + 1, app.indexOf('}', open));
    expect(header).toContain('.overlay .sheet .picker');
    expect(header).toContain('.overlay .sheet .quickadd');
    expect(body).toContain('background: #ffffff;');
  });
});

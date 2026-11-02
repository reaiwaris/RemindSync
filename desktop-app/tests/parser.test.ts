/**
 * Natural-language parsing. Fixed reference time so failures are reproducible:
 * Thursday 2026-03-05 10:00 local.
 */

import { describe, expect, it } from 'vitest';
import { parseInput } from '../src/core/parser';
import type { Locale } from '../src/core/types';

const NOW = new Date(2026, 2, 5, 10, 0, 0).getTime();
const zh = { now: NOW, locale: 'zh-Hans' as Locale, tz: 'Asia/Shanghai' };
const en = { now: NOW, locale: 'en' as Locale, tz: 'Asia/Shanghai' };

const at = (y: number, m: number, d: number, h: number, min = 0) => new Date(y, m, d, h, min, 0, 0).getTime();
const day = (y: number, m: number, d: number) => new Date(y, m, d, 0, 0, 0, 0).getTime();

describe('Chinese', () => {
  it('resolves 明天下午三点 and strips the time from the title', () => {
    const result = parseInput('明天下午三点提醒我交方案', zh);
    expect(result.due?.value.at).toBe(at(2026, 2, 6, 15));
    expect(result.due?.value.isAllDay).toBe(false);
    expect(result.title.value).toBe('交方案');
    expect(result.due?.value.tz).toBe('Asia/Shanghai');
  });

  it('resolves 后天 14:00 with a one-hour reminder', () => {
    const result = parseInput('后天14点和张总review方案，提前1小时提醒', zh);
    expect(result.due?.value.at).toBe(at(2026, 2, 7, 14));
    expect(result.reminders.map((r) => r.value)).toEqual([3600]);
    expect(result.title.value).toContain('和张总review方案');
    expect(result.title.value).not.toContain('14');
  });

  it('handles 下周三 + 半小时 reminder + a subtask', () => {
    const result = parseInput('下周三下午三点和小王开会，提前半小时提醒我，顺便提醒我带合同', zh);
    expect(result.due?.value.at).toBe(at(2026, 2, 11, 15));
    expect(result.reminders.map((r) => r.value)).toEqual([1800]);
    expect(result.subtasks.map((s) => s.value)).toContain('带合同');
    expect(result.title.value).toContain('和小王开会');
    expect(result.title.value).not.toContain('合同');
  });

  it('treats 今晚八点 as today at 20:00', () => {
    const result = parseInput('今晚八点给妈妈打电话', zh);
    expect(result.due?.value.at).toBe(at(2026, 2, 5, 20));
    expect(result.title.value).toBe('给妈妈打电话');
  });

  it('treats a bare date as an all-day task', () => {
    const result = parseInput('3月5日', zh);
    expect(result.due?.value.at).toBe(day(2026, 2, 5));
    expect(result.due?.value.isAllDay).toBe(true);
  });

  it('falls back to the raw text when nothing parses', () => {
    const result = parseInput('随便写点什么', zh);
    expect(result.due).toBeNull();
    expect(result.degraded).toBe(true);
    expect(result.title.value).toBe('随便写点什么');
  });

  it('keeps a past explicit date but flags it', () => {
    const result = parseInput('1月1日交年度总结', zh);
    expect(result.due?.value.at).toBe(day(2026, 0, 1));
    expect(result.due?.confidence).toBeLessThan(0.9);
  });
});

describe('English', () => {
  it('parses "tomorrow at 3pm, 30 minutes before" with a tag', () => {
    const result = parseInput('Remind me to submit the report tomorrow at 3pm, 30 minutes before #work', en);
    expect(result.due?.value.at).toBe(at(2026, 2, 6, 15));
    expect(result.reminders.map((r) => r.value)).toEqual([1800]);
    expect(result.tags.map((t) => t.value)).toEqual(['work']);
    expect(result.title.value.toLowerCase()).toContain('submit the report');
    expect(result.title.value.toLowerCase()).not.toContain('3pm');
  });

  it('parses "next monday 9am" with a one-day reminder', () => {
    const result = parseInput('next monday 9am team sync, 1 day before', en);
    expect(result.due?.value.at).toBe(at(2026, 2, 9, 9));
    expect(result.reminders.map((r) => r.value)).toEqual([86400]);
  });

  it('parses "in 2 hours"', () => {
    const result = parseInput('in 2 hours call the dentist', en);
    expect(result.due?.value.at).toBe(NOW + 2 * 3600 * 1000);
    expect(result.title.value.toLowerCase()).toContain('call the dentist');
  });

  it('handles an ISO date', () => {
    const result = parseInput('2026-04-01 renew the domain', en);
    expect(result.due?.value.at).toBe(day(2026, 3, 1));
    expect(result.due?.value.isAllDay).toBe(true);
  });
});

describe('shared behaviour', () => {
  it('collects several reminders and deduplicates them', () => {
    const result = parseInput('明天下午三点开会，提前一天和提前一小时提醒', zh);
    expect([...result.reminders.map((r) => r.value)].sort((a, b) => a - b)).toEqual([3600, 86400]);
  });

  it('drops reminders when there is no due date (they could never fire)', () => {
    const result = parseInput('提前半小时提醒我', zh);
    expect(result.due).toBeNull();
    expect(result.reminders).toHaveLength(0);
  });

  it('extracts quoted notes', () => {
    const result = parseInput('明天开会「记得带合同原件」', zh);
    expect(result.notes?.value).toBe('记得带合同原件');
    expect(result.title.value).not.toContain('合同原件');
  });

  it('marks uncertain fields with confidence below the UI threshold', () => {
    const result = parseInput('下周三下午三点和小王开会，顺便提醒我带合同', zh);
    expect(result.subtasks[0].confidence).toBeLessThan(0.7);
    expect(result.due?.confidence).toBeGreaterThan(0.7);
  });

  it('never leaves the removed time expression in the title', () => {
    for (const input of ['明天下午三点交方案', '后天14点和张总review方案', '今晚八点打电话', '3月5日体检']) {
      const result = parseInput(input, zh);
      expect(result.title.value).not.toMatch(/明天|后天|今晚|\d{1,2}点|3月5日/);
    }
  });

  it('is pure: the same input always yields the same result', () => {
    const a = parseInput('明天下午三点提醒我交方案', zh);
    const b = parseInput('明天下午三点提醒我交方案', zh);
    expect(JSON.stringify(a)).toBe(JSON.stringify(b));
  });
});

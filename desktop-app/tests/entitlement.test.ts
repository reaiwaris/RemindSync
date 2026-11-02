import { describe, expect, it } from 'vitest';
import { FREE_FOR_DELIVERY, TRIAL_DAYS, entitlementOf, trialDaysRemaining } from '../src/core/license';

/**
 * 功能分级是纯函数，所以这里只测「已激活 / 试用中 / 已过期」三种结论和边界。
 * 界面上的同步、外观、强提醒都读同一个结果，不各自算日期。
 */
describe('entitlement', () => {
  const day = 24 * 3600 * 1000;
  const now = Date.parse('2026-11-01T12:00:00Z');

  it('已激活：全功能，且不再显示试用天数', () => {
    const status = entitlementOf({ licensed: true, trialStartedAt: '2020-01-01T00:00:00Z', now });
    expect(status.kind).toBe('licensed');
    expect(status.fullAccess).toBe(true);
    expect(status.trialDaysLeft).toBe(0);
    expect(status.canSync).toBe(true);
    expect(status.canCustomizeAppearance).toBe(true);
    expect(status.canStrongReminder).toBe(true);
  });

  it('刚装好：试用中，全功能', () => {
    const status = entitlementOf({ licensed: false, trialStartedAt: new Date(now).toISOString(), now });
    expect(status.kind).toBe('trial');
    expect(status.fullAccess).toBe(true);
    expect(status.trialDaysLeft).toBe(TRIAL_DAYS);
  });

  it('试用最后一天仍然全功能', () => {
    const started = new Date(now - (TRIAL_DAYS - 1) * day).toISOString();
    const status = entitlementOf({ licensed: false, trialStartedAt: started, now });
    expect(status.trialDaysLeft).toBe(1);
    expect(status.fullAccess).toBe(true);
  });

  it.skipIf(FREE_FOR_DELIVERY)('试用到期：降级为免费，本地功能不受影响（只锁同步/外观/强提醒）', () => {
    const started = new Date(now - TRIAL_DAYS * day).toISOString();
    const status = entitlementOf({ licensed: false, trialStartedAt: started, now });
    expect(status.kind).toBe('free');
    expect(status.fullAccess).toBe(false);
    expect(status.trialDaysLeft).toBe(0);
    expect(status.canSync).toBe(false);
    expect(status.canCustomizeAppearance).toBe(false);
    expect(status.canStrongReminder).toBe(false);
  });

  it('没有试用起点的老数据按刚装好算，不会一启动就是免费版', () => {
    expect(trialDaysRemaining(null, now)).toBe(TRIAL_DAYS);
    expect(entitlementOf({ licensed: false, trialStartedAt: null, now }).kind).toBe('trial');
  });

  it('试用起点在未来（系统时间被改过）按满试用算，不会永久解锁', () => {
    const started = new Date(now + day).toISOString();
    expect(trialDaysRemaining(started, now)).toBe(TRIAL_DAYS);
    // 时间走到起点之后，试用照常开始计时并到期。
    expect(trialDaysRemaining(started, now + (TRIAL_DAYS + 1) * day)).toBe(0);
  });

  it('损坏的试用起点按刚装好算', () => {
    expect(trialDaysRemaining('not-a-date', now)).toBe(TRIAL_DAYS);
  });
});

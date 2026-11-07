import 'package:flutter/foundation.dart';

import 'preferences.dart';

/// 新手引导看没看过。
///
/// 只有一件事要存：本地有没有「已经看过」。看过 = 走完或者点了跳过——两种都算，
/// 否则用户跳过之后每次冷启动都会被同一套引导挡一次，那比不引导还烦。
///
/// 存储键沿用旧版聚光灯引导的 `spotlight_guide_seen`：升级上来的用户已经看过
/// 引导，不该因为换了引导样式又被挡一次。
///
/// 存储走 [PrefsBackend]，和其余偏好同一条路：有些 ROM 上 shared_preferences 的
/// 原生插件会抛异常，数据库一直是好的。
class OnboardingGuide {
  OnboardingGuide._();

  /// 存储键。
  static const String storageKey = 'spotlight_guide_seen';

  /// 本地存的值：true = 已经看过（走完或跳过都算）。
  static bool seen = false;

  /// 到底有没有从本地读过一次。
  ///
  /// **没读过就不自动弹**：启动图还在屏幕上时偏好还没打开，这时候弹出来的引导
  /// 会在真正读出「已经看过」之后再弹一次。启动流程（`main.dart` 的 `_loadPrefs`）
  /// 在构建首页之前调用 [load]，所以线上永远读得到；直接 new 一个 HomeShell 的
  /// 测试也不会被这个引导插一脚。
  static bool loaded = false;

  /// 启动时读一次。读不出来就当没看过：多引导一次，比少引导一次好。
  static Future<void> load() async {
    try {
      seen = await PrefsBackend.read(storageKey) == '1';
    } catch (error) {
      debugPrint('onboarding pref read failed: $error');
      seen = false;
    }
    loaded = true;
  }

  /// 记下「看过了」：走完最后一步、点跳过、以及重看之后离开，都走这里。
  static Future<void> markSeen() async {
    seen = true;
    loaded = true;
    await PrefsBackend.write(storageKey, '1');
  }

  /// 清掉「看过了」，下一次（或设置里点「重新观看引导」）会重新出现。
  static Future<void> reset() async {
    seen = false;
    loaded = true;
    await PrefsBackend.write(storageKey, '0');
  }
}

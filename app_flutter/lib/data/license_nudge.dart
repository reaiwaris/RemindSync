import 'package:flutter/foundation.dart';

import 'license.dart';
import 'preferences.dart';

/// 今日页那颗「买许可证」悬浮按钮的可见性，和「关掉就不再出现」。
///
/// 三条规则，缺一不可：
///
///  * **授权状态读出来了**：还没读出来时先不画。用户刚打开应用就看到一个不知道
///    该不该出现的按钮，比晚半秒出现更糟。
///  * **还在试用期**：试用期就是首次安装之后的那几天。试用结束按钮就没了——
///    它是「新用户试用期的引导」，不是长期挂在屏幕上的广告。
///  * **用户没关掉它**：右上角那个叉一按就写进本地，之后永远不再出现。
///
/// 已激活的用户看不到它（[Entitlement.licensed]）：已经买过的人，不需要被提醒
/// 去购买。
///
/// 判定写成纯函数（[shouldShow]），测试可以直接构造各种状态去验，不用真的把
/// 日期拨到三天之后。
class LicenseNudge {
  LicenseNudge._();

  /// 本地存储的键。
  static const String dismissedKey = 'license_nudge_dismissed';

  static bool _dismissed = false;
  static bool _loaded = false;

  /// 用户按过右上角那个叉没有。
  static bool get dismissed => _dismissed;

  /// 本地状态读出来没有。
  static bool get loaded => _loaded;

  /// 启动时读一次。
  static Future<void> load() async {
    try {
      final raw = await PrefsBackend.read(dismissedKey);
      _dismissed = raw == '1';
    } on Object catch (error) {
      // 读不出来就按「没关掉」处理：多显示一次，比再也不出现强。
      debugPrint('license nudge state unavailable: $error');
      _dismissed = false;
    }
    _loaded = true;
  }

  /// 用户按了右上角的叉：写进本地，之后不再出现。
  static Future<void> dismiss() async {
    _dismissed = true;
    try {
      await PrefsBackend.write(dismissedKey, '1');
    } on Object catch (error) {
      // 写失败也不能让按钮留在屏幕上：内存里的状态已经改了，关掉就是关掉了。
      debugPrint('license nudge dismiss failed: $error');
    }
  }

  /// 测试用：清掉「关过」的记录，回到「刚装好、还没读状态」的样子。
  ///
  /// 静态方法：这个类的构造器是私有的（它只是个带静态状态的工具类），
  /// 实例方法的话外部根本调不到。
  @visibleForTesting
  static void resetForTest() {
    _dismissed = false;
    _loaded = false;
  }

  /// 现在该不该画那颗按钮。
  ///
  /// [entitlement] 是当前授权状态；[dismissed] / [loaded] 默认取本类的状态，
  /// 测试要构造别的组合时可以直接传进来。
  static bool shouldShow(
    Entitlement entitlement, {
    bool? dismissed,
    bool? loaded,
  }) {
    final isDismissed = dismissed ?? _dismissed;
    final isLoaded = loaded ?? _loaded;
    if (!isLoaded) return false;
    if (isDismissed) return false;
    return entitlement == Entitlement.trial;
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 九项系统权限在原生侧的读写（MethodChannel `app.remindsync/permissions`）。
///
/// **状态判断全部交给 Kotlin**，Dart 侧「只负责展示」：
///
///  * 通知 —— `NotificationManager.areNotificationsEnabled()`；
///  * 精确闹钟 —— `AlarmManager.canScheduleExactAlarms()`（Android 12+）；
///  * 全屏通知 —— `NotificationManager.canUseFullScreenIntent()`（Android 14+）；
///  * 悬浮窗 —— `Settings.canDrawOverlays()`；
///  * 忽略电池优化 —— `PowerManager.isIgnoringBatteryOptimizations()`；
///  * 完全后台行为 —— 部分 ROM 才有这一档（应用 → 电池 → 无限制）。系统里
///    只有「是否在电池优化白名单」这一个可读状态：在白名单 = true（没有任何
///    ROM 会再限制它），不在白名单 = 查不到，返回 null 写「需手动确认」；
///  * 后台锁定 —— 任务列表里下拉锁定，纯桌面手势，没有任何接口可读，null；
///  * 无障碍服务 —— `AccessibilityManager.getEnabledAccessibilityServiceList`
///    里有没有本应用的服务；
///  * 自启动 —— 各 ROM 没有统一接口，查不到，原生返回 null，界面写「需手动确认」。
///
/// 以前这些状态是「写死的 true」：用户明明关掉了通知，设置页还显示「已允许」。
/// 现在每一项都实时问系统，从系统页回来再问一次。
class PermissionBridge {
  PermissionBridge._();

  /// 与 Kotlin 侧 `AppPermissions.CHANNEL` 逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/permissions');

  /// 九个 id，和 Kotlin 侧 `when (key)` 的字符串逐字一致。
  static const String notifications = 'notifications';
  static const String exactAlarm = 'exactAlarm';
  static const String fullScreen = 'fullScreenIntent';
  static const String overlay = 'overlay';
  static const String battery = 'battery';
  static const String backgroundUnrestricted = 'backgroundUnrestricted';
  static const String backgroundLock = 'backgroundLock';
  static const String accessibility = 'accessibility';
  static const String autostart = 'autostart';

  /// 权限页的显示顺序：影响「提醒能不能真的响」的排前面，
  /// 「复制后能不能识别」那一项（无障碍）排在后面。
  static const List<String> all = <String>[
    notifications,
    exactAlarm,
    fullScreen,
    overlay,
    battery,
    backgroundUnrestricted,
    backgroundLock,
    accessibility,
    autostart,
  ];

  /// 问一遍九项权限的当前状态。
  ///
  /// 返回值的语义：`true` = 已开启，`false` = 没开，`null` = 这一项查不到
  /// （完全后台行为、后台锁定、自启动）。
  static Future<Map<String, bool?>> statuses() async {
    try {
      final raw = await channel.invokeMethod<Map<Object?, Object?>>('statuses');
      if (raw == null) return <String, bool?>{};
      return <String, bool?>{
        for (final entry in raw.entries)
          if (entry.key is String)
            entry.key as String: entry.value is bool ? entry.value as bool : null,
      };
    } on MissingPluginException {
      // 没有原生侧（测试 / 桌面）：全部当作「查不到」，界面不至于崩。
      return <String, bool?>{};
    } on PlatformException catch (error) {
      debugPrint('permission statuses unavailable: $error');
      return <String, bool?>{};
    }
  }

  /// 打开某一项对应的系统设置页。
  ///
  /// 返回 false 表示这一页没打开（或者这一项根本没有统一的页面，例如自启动、
  /// 后台锁定），调用方要给一句 toast 兜底——点了没反应比跳不过去更让人困惑。
  static Future<bool> open(String key) async {
    try {
      return await channel.invokeMethod<bool>('open', key) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('open permission settings failed: $error');
      return false;
    }
  }
}

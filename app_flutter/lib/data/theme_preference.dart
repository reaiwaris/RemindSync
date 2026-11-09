import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/theme.dart';
import 'preferences.dart';

/// 主题模式在本地的那**一份**存储。
///
/// 主应用和锁屏强提醒是两个引擎：主应用能读数据库，锁屏那个只有
/// shared_preferences。这里统一成「两边都写同一个 key」，锁屏入口用 [load]
/// 读到的就是用户最后一次选的主题，不需要另存一份状态，也不用把主题塞进 Intent。
///
/// 为什么不用 Intent extra：全屏 Intent 是**排闹钟的时候**就建好的（见
/// `StrongAlarm.kt`），用户之后改了主题也不会重建它；等闹钟响的时候，那个
/// extra 已经是旧值。偏好是响的那一刻读的，永远是最新的一档。
class ThemePreference {
  ThemePreference._();

  /// 偏好里的 key，和以前一样，值是 `light` / `dark` / `system`。
  static const String key = 'theme_mode';

  /// 读当前主题模式。
  ///
  /// 顺序是故意的：先读 shared_preferences —— 锁屏引擎只有这一条路，主应用
  /// 也先读同一个文件，两边看到的就是同一个值；数据库只在某些 ROM 上
  /// shared_preferences 写不进去时兜底（[PrefsBackend] 在锁屏引擎里本来也会
  /// 回落到 shared_preferences）。
  static Future<ThemeMode> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw != null) return themeModeFromPrefs(raw);
    } catch (_) {
      // 某些 ROM 上 shared_preferences 的原生插件会抛，继续走数据库。
    }
    try {
      return themeModeFromPrefs(await PrefsBackend.read(key));
    } catch (_) {
      return ThemeMode.system;
    }
  }

  /// 写主题模式：shared_preferences 与数据库各写一份。
  ///
  /// 这不是「另存一份主题状态」——还是同一个 key、同一个值；两边都写只是
  /// 为了让没有数据库的锁屏引擎也能读到。
  static Future<void> save(ThemeMode mode) async {
    final value = prefsValueForMode(mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {
      // 写不进 shared_preferences 时数据库还兜着。
    }
    await PrefsBackend.write(key, value);
  }
}

/// 外观偏好的同步格式。
///
/// 只搬「看起来一样」需要的那几个数字和颜色，**不搬照片**：
/// 背景图是一张几 MB 的 JPEG，塞进 WebDAV 既慢又占空间（常用网盘免费额度很小）。
/// 所以别的设备同步到的是同一套优先级颜色 / 毛玻璃 / 圆角，背景图各自在本机选。
///
/// 走一条独立的文档 `s:prefs`，和任务文档并列：任务一条一条，
/// 这一条是所有设备的「外观共识」，谁最后改谁赢（LWW）。
library;

import 'dart:convert';

import '../ui/theme.dart';
import 'app_theme_style.dart';
import 'appearance_access.dart';
import 'preferences.dart';

class AppearanceSync {
  const AppearanceSync._();

  /// 这条文档在网盘上的 id。
  static const docId = 's:prefs';

  /// 收进同步快照的那些字段。
  static Map<String, Object?> snapshot() => <String, Object?>{
        'priorityHigh': PriorityColors.values['high'],
        'priorityMedium': PriorityColors.values['medium'],
        'priorityLow': PriorityColors.values['low'],
        'priorityNone': PriorityColors.values['none'],
        'glassEnabled': AppColors.glassEnabled,
        'cardAlpha': AppBackgroundSync.cardAlpha,
        'largeAlpha': AppBackgroundSync.largeAlpha,
        'blur': AppBackgroundSync.blur,
        'radius': AppPrefs.radius,
        'themeStyle': AppThemeStylePreference.selected.name,
        'tapToComplete': AppPrefs.tapToComplete,
      };

  /// 快照的指纹：和上一次同步过去的比，一样就不推。
  static String fingerprint() => jsonEncode(snapshot());

  /// 把远端那份应用到本机。返回是否真的变了（变了才需要重建界面）。
  static Future<bool> applyJson(String raw) async {
    final Map<String, Object?> incoming;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      incoming = decoded.cast<String, Object?>();
    } on FormatException {
      return false;
    }

    var changed = false;

    const colourKeys = {
      'high': 'priorityHigh',
      'medium': 'priorityMedium',
      'low': 'priorityLow',
      'none': 'priorityNone',
    };
    for (final entry in colourKeys.entries) {
      final hex = (incoming[entry.value] as String?)?.toUpperCase();
      if (hex == null || hex.length < 6) continue;
      if (PriorityColors.values[entry.key] != hex) {
        PriorityColors.values[entry.key] = hex;
        await PrefsBackend.write('priority_${entry.key}', hex);
        changed = true;
      }
    }
    if (changed) PriorityColors.apply();

    final glass = incoming['glassEnabled'];
    if (glass is bool && glass != AppColors.glassEnabled) {
      AppColors.glassEnabled = glass;
      changed = true;
    }

    final blur = (incoming['blur'] as num?)?.toDouble();
    if (blur != null && blur != AppBackgroundSync.blur) {
      AppBackgroundSync.blur = blur;
      changed = true;
    }
    final cardAlpha = (incoming['cardAlpha'] as num?)?.toDouble();
    if (cardAlpha != null && cardAlpha != AppBackgroundSync.cardAlpha) {
      AppBackgroundSync.cardAlpha = cardAlpha;
      changed = true;
    }
    final largeAlpha = (incoming['largeAlpha'] as num?)?.toDouble();
    if (largeAlpha != null && largeAlpha != AppBackgroundSync.largeAlpha) {
      AppBackgroundSync.largeAlpha = largeAlpha;
      changed = true;
    }
    final radius = (incoming['radius'] as num?)?.toDouble();
    if (radius != null && radius != AppPrefs.radius) {
      AppPrefs.radius = radius;
      changed = true;
    }
    // 整体风格：只认四个英文 id；不认识的忽略（不要让一个坏值把界面换成别的）。
    final styleId = incoming['themeStyle'];
    if (styleId is String) {
      final style = AppThemeStylePreference.fromId(styleId);
      if (style != AppThemeStylePreference.selected) {
        AppThemeStylePreference.selected = style;
        await PrefsBackend.write(AppThemeStylePreference.key, style.name);
        changed = true;
      }
    }
    // 「点击卡片完成」：默认关。
    final tapToComplete = incoming['tapToComplete'];
    if (tapToComplete is bool && tapToComplete != AppPrefs.tapToComplete) {
      AppPrefs.tapToComplete = tapToComplete;
      await PrefsBackend.write('tap_to_complete', tapToComplete ? '1' : '0');
      changed = true;
    }
    // 存进来的永远是「存储值」。要不要按它渲染，由授权状态决定：试用到期时
    // 这一步只会更新存储值，界面仍旧是默认外观。
    if (changed) AppearanceAccess.apply();
    return changed;
  }
}

/// 背景层的几个可同步参数（照片本身不同步）。
///
/// 真正的存储与界面在 `ui/background.dart` 里；这里留一层薄的读写口，
/// 免得数据层去 import 一个 Widget 文件。
class AppBackgroundSync {
  const AppBackgroundSync._();

  static double cardAlpha = 0.30;
  static double largeAlpha = 0.50;
  static double blur = 8;
}

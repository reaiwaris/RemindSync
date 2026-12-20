/// 应用整体的视觉风格（外观 → 顶部四张主题卡）。
///
/// 这不是「深色 / 浅色」那一档主题模式：[AppThemeStyle] 换的是**整套样式元素**
/// ——页面底色、卡片底色 / 描边 / 圆角 / 阴影、文字颜色与字体、分割线、底栏、
/// 输入框、弹窗和强调色。深浅两种模式在每一套风格里都要能正常工作。
///
/// 只存一个英文 id（`classic` / `retro` / `paper` / `pixel`），跨语言稳定；
/// 读不到或值损坏时回落到「默认」，用户的界面不会因为一个坏值而变得认不出来。
library;

import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';

import '../l10n/app_locale.dart';
import 'preferences.dart';

enum AppThemeStyle {
  /// 现在的黑白扁平（出厂默认）。
  classic,

  /// 暖米色 / 牛皮纸、深棕墨、粗描边、硬阴影、衬线标题。
  retro,

  /// 近白纸色、墨黑、极细线、无阴影、常规字重标题。
  paper,

  /// 像素 / 方块：直角、粗描边、硬阴影、点阵底纹和等宽标题。
  pixel,
}

/// 出厂默认风格。
const AppThemeStyle defaultAppThemeStyle = AppThemeStyle.classic;

/// 当前**生效**的风格。由 [AppearanceAccess] 在授权状态变化时推进来。
///
/// 用 [ValueNotifier] 而不是层层传回调：外观页改完，`MaterialApp` 立刻重建，
/// 各个页面不需要重启就会换上新的一套颜色和字体。
final ValueNotifier<AppThemeStyle> appThemeStyle =
    ValueNotifier<AppThemeStyle>(defaultAppThemeStyle);

/// 中文界面里显示的名字。
String themeStyleLabel(AppThemeStyle style) => switch (style) {
      AppThemeStyle.classic => tr('默认'),
      AppThemeStyle.retro => tr('复古'),
      AppThemeStyle.paper => tr('纸张'),
      AppThemeStyle.pixel => tr('像素'),
    };

/// 主题卡上那张小预览用到的几个颜色。
///
/// 它**不能**读 [AppColors]：外观页上四张卡要同时展示四套风格，而 [AppColors]
/// 只有当前生效的那一套。所以这里把四套的预览色单独列一份，并说明它们各自
/// 代表什么（深色下同样有对应值）。
class AppThemePreview {
  const AppThemePreview({
    required this.page,
    required this.card,
    required this.ink,
    required this.border,
    required this.accent,
  });

  final Color page;
  final Color card;
  final Color ink;
  final Color border;

  /// 预览里那根优先级条：四套风格都保留红色，方便看出「这是任务卡」。
  final Color accent;
}

/// 取某个风格的预览色。[dark] 为 true 时是深色模式的版本。
AppThemePreview themeStylePreview(
  AppThemeStyle style, {
  required bool dark,
}) {
  switch (style) {
    case AppThemeStyle.classic:
      return dark
          ? const AppThemePreview(
              page: Color(0xFF0A0A0A),
              card: Color(0xFF17171A),
              ink: Color(0xFFF2F2F2),
              border: Color(0xFF2A2A2E),
              accent: Color(0xFFE5484D),
            )
          : const AppThemePreview(
              page: Color(0xFFFFFFFF),
              card: Color(0xFFF7F7F5),
              ink: Color(0xFF0A0A0A),
              border: Color(0xFFEDEDEA),
              accent: Color(0xFFE5484D),
            );
    case AppThemeStyle.retro:
      return dark
          ? const AppThemePreview(
              page: Color(0xFF1E1711),
              card: Color(0xFF2B2016),
              ink: Color(0xFFF0E2CC),
              border: Color(0xFF6A543C),
              accent: Color(0xFFE5484D),
            )
          : const AppThemePreview(
              page: Color(0xFFF2E7D4),
              card: Color(0xFFFCF4E4),
              ink: Color(0xFF33261A),
              border: Color(0xFFAC9472),
              accent: Color(0xFFE5484D),
            );
    case AppThemeStyle.paper:
      return dark
          ? const AppThemePreview(
              page: Color(0xFF171410),
              card: Color(0xFF201C16),
              ink: Color(0xFFF2EEE6),
              border: Color(0xFF352F26),
              accent: Color(0xFFE5484D),
            )
          : const AppThemePreview(
              page: Color(0xFFF8F4EA),
              card: Color(0xFFFFFDF8),
              ink: Color(0xFF24211C),
              border: Color(0xFFE3DDD0),
              accent: Color(0xFFE5484D),
            );
    case AppThemeStyle.pixel:
      return dark
          ? const AppThemePreview(
              page: Color(0xFF0C0C0B),
              card: Color(0xFF151514),
              ink: Color(0xFFF5F5ED),
              border: Color(0xFF4A4A44),
              accent: Color(0xFFE5484D),
            )
          : const AppThemePreview(
              page: Color(0xFFF2F2E9),
              card: Color(0xFFF4F4EB),
              ink: Color(0xFF121212),
              border: Color(0xFFC9C9BB),
              accent: Color(0xFFE5484D),
            );
  }
}

/// 主题风格在本地的那一份存储。
///
/// 和圆角、背景这些外观项一样走 [PrefsBackend]：数据库优先，没数据库时回退
/// shared_preferences。`app_theme_style` 同时会进 `appearance_sync`，所以多设备
/// 之间「看起来一样」的那部分也包括整体风格。
class AppThemeStylePreference {
  AppThemeStylePreference._();

  /// 偏好里的 key，值是 [AppThemeStyle.name]。
  static const String key = 'app_theme_style';

  /// 用户选的（存储值）。试用到期后的生效值见 [AppearanceAccess.themeStyle]。
  static AppThemeStyle selected = defaultAppThemeStyle;

  /// 英文 id → 枚举。读不到 / 损坏 → 默认。
  static AppThemeStyle fromId(String? id) {
    for (final style in AppThemeStyle.values) {
      if (style.name == id) return style;
      if (style == AppThemeStyle.pixel && id == 'minimal') return style;
    }
    return defaultAppThemeStyle;
  }

  /// 启动时读一次。读不到就用默认，绝不在这里抛异常。
  static Future<AppThemeStyle> load() async {
    try {
      selected = fromId(await PrefsBackend.read(key));
    } catch (_) {
      selected = defaultAppThemeStyle;
    }
    return selected;
  }

  /// 存下来。只写存储值；界面的生效值由 [AppearanceAccess.apply] 统一推。
  static Future<void> save(AppThemeStyle style) async {
    selected = style;
    await PrefsBackend.write(key, style.name);
  }
}

// ============================================================
// RemindSync 配色令牌 · Dart 移植版
// ------------------------------------------------------------
// 复制到你的 Flutter 项目即可用，零依赖（只用 flutter/material）。
//
// 用法：
//   MaterialApp(
//     theme: buildRsTheme(Brightness.light),
//     darkTheme: buildRsTheme(Brightness.dark),
//     builder: (context, child) {
//       RsColors.applyBrightness(
//         Theme.of(context).brightness);
//       return child!;
//     },
//   )
//
// 关键点（照抄 RemindSync 的做法，别改）：
//   1. 颜色是 getter 不是 const——否则主题切换只翻背景色，卡片还是硬编码浅色。
//   2. buildRsTheme() 本身不做任何副作用：MaterialApp 的 theme 与 darkTheme
//      每次构建各调一次，在这里改全局值会导致后一次永远赢。
//   3. 亮度由外部推入（applyBrightness），改主题时整棵树重建，不留旧色。
// ============================================================

import 'package:flutter/material.dart';

class RsColors {
  RsColors._();

  static bool _dark = false;

  /// 应用根部调用：每次有效亮度变化时推一次。
  static void applyBrightness(Brightness brightness) {
    _dark = brightness == Brightness.dark;
  }

  static bool get isDark => _dark;

  static Color _pick(Color light, Color dark) => _dark ? dark : light;

  /// 明暗由调用方给：独立引擎（另起一个 FlutterEngine）里读不到全局 _dark。
  static Color pickFor(Brightness brightness, Color light, Color dark) =>
      brightness == Brightness.dark ? dark : light;

  /// 半透明填充：所有会透出背景的面都走这一个函数。
  static Color glassFill(
    Color base,
    double alpha, {
    double minAlpha = 0.20,
  }) {
    final value = alpha.clamp(minAlpha, 1.0).toDouble();
    return base.withValues(alpha: value);
  }

  // ---------------- 文字 ----------------

  static Color get ink => _pick(const Color(0xFF0A0A0A), const Color(0xFFF2F2F2));

  static Color get inkSecondary => glassEnabled
      ? _pick(const Color(0xFF5E5E5E), const Color(0xFFC9C9C9))
      : _pick(const Color(0xFF8A8A8A), const Color(0xFFA6A6A6));

  static Color get inkTertiary => glassEnabled
      ? _pick(const Color(0xFF7A7A7A), const Color(0xFFAFAFAF))
      : _pick(const Color(0xFFB0B0B0), const Color(0xFF6E6E6E));

  static Color get inkMeta => glassEnabled
      ? _pick(const Color(0xFF6A6A66), const Color(0xFFB4B4B8))
      : _pick(const Color(0xFF9A9A94), const Color(0xFF8E8E93));

  static Color get onInk =>
      _pick(const Color(0xFFF7F7F5), const Color(0xFF0A0A0A));

  // ---------------- 面 ----------------

  static Color get page => _pick(const Color(0xFFFFFFFF), const Color(0xFF0A0A0A));

  /// 主界面画布：开了自定义背景就透明，让背景图透上来。
  static Color get canvas => glassEnabled ? Colors.transparent : page;

  static Color get surface => glassEnabled
      ? glassFill(
          _pick(const Color(0xFFF7F7F5), const Color(0xFF17171A)),
          glassCardAlpha,
          minAlpha: glassMinAlpha,
        )
      : _pick(const Color(0xFFF7F7F5), const Color(0xFF17171A));

  static Color get surfaceRaised => glassEnabled
      ? glassFill(
          _pick(const Color(0xFFFFFFFF), const Color(0xFF1E1E22)),
          glassLargeAlpha,
          minAlpha: glassMinAlpha,
        )
      : _pick(const Color(0xFFFFFFFF), const Color(0xFF1E1E22));

  /// 弹窗与大卡片的统一底色。
  static Color get sheetCard => surfaceRaised;

  static Color get sheet => _pick(const Color(0xFFEDEDED), const Color(0xFF141417));

  static Color get fieldFill => glassEnabled
      ? glassFill(
          _pick(const Color(0xFFDEDEDE), const Color(0xFF141417)),
          glassLargeAlpha,
          minAlpha: glassMinAlpha,
        )
      : _pick(const Color(0xFFDEDEDE), const Color(0xFF141417));

  /// 弹窗内的板块底。
  static Color get insetCard => glassEnabled
      ? glassFill(
          _pick(const Color(0xFFE4E4E4), const Color(0xFF2A2A30)),
          glassLargeAlpha,
          minAlpha: glassMinAlpha,
        )
      : _pick(const Color(0xFFE4E4E4), const Color(0xFF2A2A30));

  /// 所有能输入 / 能点开选择的控件底。
  /// 输入框与选择器必须同色，否则同一个弹窗里会出现两种控件。
  static Color get controlFill => insetCard;

  /// 标题里「识别出的时间段」的灰底（画在文字背后）。
  static Color get chipFill => _pick(const Color(0xFFEDEDED), const Color(0xFF32323A));

  // ---------------- 线 ----------------

  static Color get surfaceBorder =>
      _pick(const Color(0xFFEDEDEA), const Color(0xFF2A2A2E));

  static Color get divider => _pick(const Color(0xFFE8E8E8), const Color(0xFF2C2C30));

  // ---------------- 优先级（全应用唯一彩色） ----------------

  static Color get priorityHigh =>
      pickFor(_brightness, const Color(0xFFE5484D), const Color(0xFFE5484D));

  static Color get priorityMedium =>
      pickFor(_brightness, const Color(0xFF6B6B6B), const Color(0xFF9A9A9A));

  static Color get priorityLow =>
      pickFor(_brightness, const Color(0xFF5FB865), const Color(0xFF5FB865));

  static Color get priorityNone =>
      pickFor(_brightness, const Color(0xFFC9C9C9), const Color(0xFF4A4A4E));

  /// 逾期标记。浅色下对比度只有 2.15:1，只做标记不做文字。
  static Color get overdueMark =>
      _pick(const Color(0xFFF0A020), const Color(0xFFF0A020));

  static Brightness get _brightness => _dark ? Brightness.dark : Brightness.light;

  // ---------------- 毛玻璃旋钮 ----------------

  /// 自定义背景开启时为 true：卡片和页面底色变成半透明。
  static bool glassEnabled = false;

  /// 卡片/弹窗的不透明度（0.10–0.80）。越小越透。
  static double glassCardAlpha = 0.80;

  /// 大卡片的不透明度（0.50–0.90）。
  static double glassLargeAlpha = 0.80;

  /// 玻璃模式下的最小不透明度：两种主题统一 0.30。
  static double get glassMinAlpha => 0.20;

  /// 设置页卡片下限（以文字为主，不能低到压照片上）。
  static const double settingsMinAlpha = 0.82;

  /// 设置页「抬高一层」的面的下限。
  static const double settingsRaisedMinAlpha = 0.92;
}

/// 排版刻度。
class RsText {
  RsText._();

  static TextStyle get pageTitle => TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        height: 1.2,
        letterSpacing: -0.2,
        color: RsColors.ink,
      );

  static TextStyle get pageSubtitle => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w800,
        height: 1.35,
        color: RsColors.ink,
      );

  static TextStyle get groupHeader => TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w400,
        color: RsColors.inkMeta,
      );

  static TextStyle get cardTitle => TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        height: 1.2,
        color: RsColors.ink,
      );

  static TextStyle get cardMeta => TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.3,
        color: RsColors.inkMeta,
      );

  static TextStyle get body => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: RsColors.ink,
      );

  static TextStyle get bodyStrong => TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: RsColors.ink,
      );

  static TextStyle get field => TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w400,
        color: RsColors.ink,
      );
}

/// 间距刻度：所有空隙从这里取，别再写 3/5/6/7/9/14 这种一次性数字。
class RsGap {
  RsGap._();
  static const double xs = 4;   // 紧贴的一小缝
  static const double sm = 8;   // 一组控件之间
  static const double md = 12;  // 同一块内容里的段间距
  static const double lg = 16;  // 块与块之间、页面左右留白
}

/// 圆角：全应用只有一个基准数，用户可调，所有盒子共用。
class RsRadius {
  RsRadius._();
  static double base = 8;

  static BorderRadius get card => BorderRadius.circular(base);
  static BorderRadius get control => BorderRadius.circular(base);
  static BorderRadius get pill => BorderRadius.circular(999);
  static BorderRadius get sheet => BorderRadius.circular(base);
  static double get sheetRadius => base;
}

/// 主题工厂：两个主题各构建一次，函数本身不写任何全局状态。
ThemeData buildRsTheme([Brightness brightness = Brightness.light]) {
  final dark = brightness == Brightness.dark;
  final base =
      dark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: RsColors.canvas,
    colorScheme: base.colorScheme.copyWith(
      primary: RsColors.ink,
      surface: RsColors.canvas,
      brightness: brightness,
    ),
    // 页面转场层必须透明：默认会在两页之间铺一层 surface（= 页面底色），
    // 有壁纸时整屏会被刷成白/黑，转场结束壁纸才「又出现」。
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(
          fallbackColor: Colors.transparent,
        ),
      },
    ),
    // 自己画控件：Material 的水波纹和分隔线会和扁平细线风格打架。
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    dividerColor: RsColors.divider,
    dialogTheme: DialogThemeData(
      backgroundColor: RsColors.surfaceRaised,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      shape: RoundedRectangleBorder(borderRadius: RsRadius.sheet),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(RsRadius.sheetRadius)),
      ),
    ),
    textTheme: base.textTheme.apply(
      bodyColor: RsColors.ink,
      displayColor: RsColors.ink,
    ),
  );
}

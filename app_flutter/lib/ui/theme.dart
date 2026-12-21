import 'package:flutter/material.dart';

import '../data/app_theme_style.dart';
import '../data/appearance_access.dart';

/// The palette and type scale.
///
/// Everything is black on white with grey dividers — no accent colour except the
/// priority bars, because a reminder app should not ask to be looked at. Dark mode
/// is the same design with the ink and the paper swapped.
///
/// ## Why these are getters rather than `const`
///
/// They used to be `const` colours. The theme switch then only flipped Material's
/// `scaffoldBackgroundColor` while every card, bar and label kept its hard-coded
/// light value — the switch appeared to do nothing. Making the *values* depend on
/// the current brightness fixes that without renaming a single call site
/// (`AppColors.ink` still reads the same), at the cost of losing `const` at the
/// places that used them.
///
/// The brightness is pushed in from [buildTheme]'s caller before the tree is built,
/// and a theme change rebuilds the whole app, so no widget is left holding a stale
/// colour.
class AppColors {
  static bool _dark = false;

  /// Set by the app root whenever the effective brightness changes.
  static void applyBrightness(Brightness brightness) {
    _dark = brightness == Brightness.dark;
  }

  /// 当前生效的整体风格。由 [AppearanceAccess.apply] 推进来——和明暗一样，
  /// 换风格时 `MaterialApp` 会整棵重建，所以没有组件会握着上一套颜色。
  static AppThemeStyle _style = AppThemeStyle.classic;

  /// 设置当前风格。只改取色口径，不触发重建；重建由 [appThemeStyle] 驱动。
  static void applyThemeStyle(AppThemeStyle style) {
    _style = style;
  }

  static AppThemeStyle get themeStyle => _style;

  static bool get isDark => _dark;

  /// 当前明暗。锁屏提醒页在自己的引擎里，只能用 [pickFor] 自己取。
  static Brightness get brightness =>
      _dark ? Brightness.dark : Brightness.light;

  static Color _pick(Color light, Color dark) => _dark ? dark : light;

  /// 许可证卡片上的点缀色：两种模式一样，只用它标「这里是重点」。
  static const Color licenseAccent = Color(0xFF9373D5);

  /// 许可证卡片的底色：浅色 #E3E3E3，深色 #191919。
  ///
  /// 这张卡以前是一张照片（一张深色的图），切到浅色模式时它还是深色的，
  /// 整页看着像贴了一张别人家的图。现在卡面是用代码画出来的，底色跟着
  /// 明暗走，浅色下是浅灰、深色下是近黑。
  static Color get licenseCard => licenseCardFor(brightness);

  /// [licenseCard] 的显式明暗版。
  ///
  /// 卡面住在**被推出来的**独立页上：那一页不跟着 [AppColors] 的全局值一起
  /// 重画（全局值自己不会通知），得按 Theme 给的明暗取色，否则切换深浅色
  /// 时卡面会留着旧颜色。
  static Color licenseCardFor(Brightness brightness) =>
      pickFor(brightness, const Color(0xFFE3E3E3), const Color(0xFF191919));

  /// 卡面上的正文色：浅色模式下是近黑，深色模式下是接近白。
  static Color get licenseCardInk => licenseCardInkFor(brightness);

  static Color licenseCardInkFor(Brightness brightness) =>
      pickFor(brightness, const Color(0xFF151515), const Color(0xFFF2F2F2));

  /// 卡面上的次要文字色。
  static Color get licenseCardInkSecondary =>
      licenseCardInkSecondaryFor(brightness);

  static Color licenseCardInkSecondaryFor(Brightness brightness) =>
      pickFor(brightness, const Color(0xFF5A5A5A), const Color(0xFFA6A6A6));

  /// 卡面里那条细分割线的颜色。
  static Color get licenseCardDivider => licenseCardDividerFor(brightness);

  static Color licenseCardDividerFor(Brightness brightness) =>
      pickFor(brightness, const Color(0xFFCFCFCF), const Color(0xFF2E2E2E));

  /// 和 [_pick] 一样，但明暗由调用方给。
  ///
  /// 锁屏强提醒页跑在**另一个引擎**里，那里没有 `applyBrightness` 这一步；
  /// 它按自己解析出来的 [Brightness] 取色，不能去读全局的 [_dark]。
  static Color pickFor(Brightness brightness, Color light, Color dark) =>
      brightness == Brightness.dark ? dark : light;

  /// 把一块底色按「玻璃强度」算成半透明。
  ///
  /// **所有**会透出背景的面（卡片、底部栏、弹窗、输入框、设置页）都走这一个
  /// 函数，别处不要再自己写 `withValues(alpha: …)`：否则同一个「毛玻璃强度」
  /// 在不同页面上会算出不同的下限，用户调透明度时有的面动了、有的没动。
  static Color glassFill(
    Color base,
    double alpha, {
    double minAlpha = 0.20,
  }) {
    final value = alpha.clamp(minAlpha, 1.0).toDouble();
    return base.withValues(alpha: value);
  }

  /// 各风格的四档底色。名字都带 `Base`：玻璃（自定义背景）叠加由调用方决定。
  static Color get _surfaceBase => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFFCF4E4), const Color(0xFF2B2016)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFFFFDF8), const Color(0xFF201C16)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFF4F4EB), const Color(0xFF151514)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFF7F7F5), const Color(0xFF17171A)),
      };

  static Color get _raisedBase => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFFCF4E4), const Color(0xFF2B2016)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFFFFDF8), const Color(0xFF201C16)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFFFFFFF), const Color(0xFF1D1D1B)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFFFFFFF), const Color(0xFF1E1E22)),
      };

  static Color get _sheetBase => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFEFE1CB), const Color(0xFF261C13)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFF1ECE1), const Color(0xFF1B1712)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFECECE2), const Color(0xFF10100F)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFEDEDED), const Color(0xFF141417)),
      };

  static Color get _fieldBase => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFEADBC2), const Color(0xFF3A2C1F)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFF0EBE1), const Color(0xFF28231C)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFECECE2), const Color(0xFF232321)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFDEDEDE), const Color(0xFF141417)),
      };

  static Color get _controlBase => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFEADBC2), const Color(0xFF3A2C1F)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFF0EBE1), const Color(0xFF28231C)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFE6E6DA), const Color(0xFF262622)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFE4E4E4), const Color(0xFF2A2A30)),
      };

  /// Near-black rather than pure black: pure black on white is harsh, and it makes
  /// the grey secondary text look broken.
  static Color get ink => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFF33261A), const Color(0xFFF0E2CC)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFF24211C), const Color(0xFFF2EEE6)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFF121212), const Color(0xFFF5F5ED)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFF0A0A0A), const Color(0xFFF2F2F2)),
      };

  // 有壁纸时灰阶要压深一档：淡灰叠在照片上会被洗掉，用户看不清。
  static Color get inkSecondary => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFF6A5641), const Color(0xFFCFBC9F)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFF5E574B), const Color(0xFFBCB4A5)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFF4C4C45), const Color(0xFFC7C7B9)),
        AppThemeStyle.classic => glassEnabled
            ? _pick(const Color(0xFF5E5E5E), const Color(0xFFC9C9C9))
            : _pick(const Color(0xFF8A8A8A), const Color(0xFFA6A6A6)),
      };

  static Color get inkTertiary => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFF94816A), const Color(0xFFB29C7E)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFF9C9589), const Color(0xFF7E7668)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFF88887B), const Color(0xFF8E8E80)),
        AppThemeStyle.classic => glassEnabled
            ? _pick(const Color(0xFF7A7A7A), const Color(0xFFAFAFAF))
            : _pick(const Color(0xFFB0B0B0), const Color(0xFF6E6E6E)),
      };

  /// The card fill is a very slightly warm grey, not a neutral one; at this size a
  /// pure grey reads as a disabled area.
  /// 自定义背景开启时为 true：卡片和页面底色变成半透明，露出背景。
  ///
  /// 由 `AppBackground` 驱动；关掉背景立刻回到不透明，不影响可读性。
  static bool glassEnabled = false;

  /// 卡片/弹窗的不透明度（0.10–0.80），由 `AppBackground` 写入。
  /// 越小越透 —— 这就是「毛玻璃强弱」的那个旋钮。
  static double glassCardAlpha = 0.80;

  /// 大卡片（弹窗、底部栏、快速添加）的不透明度 0.50–0.90。
  static double glassLargeAlpha = 0.80;

  /// 玻璃模式下卡片的最小不透明度：两种主题统一 0.30，
  /// 可读性交给压层和卡片底色去保证，而不是偷偷抬高透明度。
  static double get glassMinAlpha => 0.20;

  /// 设置页卡片的不透明度下限。
  ///
  /// 设置页以文字为主：用户把「背景透明度」调到很高（数值很小）时，如果卡片
  /// 也跟任务卡一样透，字就直接压照片上了。这里给一个 0.82 的底板——透明度
  /// 设置仍然生效（0.82–1.0 之间变化），但绝不会低到读不清。
  static const double settingsMinAlpha = 0.82;

  /// 设置页里「抬高一层」的面（返回钮、输入框、分段控件）的下限。
  ///
  /// 它们叠在卡片之上，还要靠描边和阴影立起来，所以比卡片更实一档。
  static const double settingsRaisedMinAlpha = 0.92;

  static Color get surface => glassEnabled
      ? glassFill(_surfaceBase, glassCardAlpha, minAlpha: glassMinAlpha)
      : _surfaceBase;

  /// 设置页卡片的底色：跟随「背景透明度」设置，但有 [settingsMinAlpha] 的地板。
  ///
  /// 以前这里写死成不透明，用户调完背景透明度进设置页发现「设置页不遵循
  /// 设置」；现在和 [surface] 走同一个 [glassFill]，只是下限不同。
  static Color get settingsSurface => glassEnabled
      ? glassFill(_surfaceBase, glassCardAlpha, minAlpha: settingsMinAlpha)
      : _surfaceBase;

  /// 设置页顶部返回键那种圆形按钮的底色（比卡片亮一档，浅色下能看出圆）。
  ///
  /// 同样跟随背景透明度，但下限更高，保证按钮压在照片上也还是一个实心圆。
  static Color get settingsSurfaceRaised => glassEnabled
      ? glassFill(_raisedBase, glassLargeAlpha,
          minAlpha: settingsRaisedMinAlpha)
      : _raisedBase;

  /// 设置页卡片上的文字颜色。
  ///
  /// 有背景图时用更硬的黑/白（对比度高于平时的灰阶），照片再花也读得清；
  /// 没有背景图时保持原来的 [ink]。
  static Color get settingsInk => glassEnabled
      ? _pick(const Color(0xFF000000), const Color(0xFFFFFFFF))
      : ink;

  /// 设置页卡片上的次级文字颜色（有背景图时同样压深/提亮一档）。
  static Color get settingsInkSecondary => glassEnabled
      ? _pick(const Color(0xFF3D3D3D), const Color(0xFFE6E6E6))
      : inkSecondary;

  /// 卡片描边颜色。宽度由 [cardBorderWidth] 给（复古用较粗的一圈）。
  static Color get surfaceBorder => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFAC9472), const Color(0xFF6A543C)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFE3DDD0), const Color(0xFF352F26)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFC9C9BB), const Color(0xFF4A4A44)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFEDEDEA), const Color(0xFF2A2A2E)),
      };

  /// 是否仍是出厂默认风格（默认风格不加额外的卡片外框，保持原来的扁平样）。
  static bool get isClassicStyle => _style == AppThemeStyle.classic;

  /// 卡片描边宽度：复古/像素 2，纸张/默认 1。
  static double get cardBorderWidth => switch (_style) {
        AppThemeStyle.retro => 2.0,
        AppThemeStyle.paper => 1.0,
        AppThemeStyle.classic => 1.0,
        AppThemeStyle.pixel => 2.0,
      };

  /// 任务卡的上下内边距：复古/纸张舒展，像素/默认更紧凑。
  static double get taskCardVerticalPadding => switch (_style) {
        AppThemeStyle.retro => 12,
        AppThemeStyle.paper => 12,
        AppThemeStyle.pixel => 10,
        AppThemeStyle.classic => 10,
      };

  /// 卡片画不画那圈描边。
  static bool get showCardBorder => true;

  /// 卡片外框的阴影：复古/像素是硬阴影，纸张是软阴影。
  ///
  /// 默认保持原来的无阴影扁平。
  static List<BoxShadow> get cardShadow {
    switch (_style) {
      case AppThemeStyle.retro:
        return _dark
            ? const [
                BoxShadow(
                  color: Color(0xAA000000),
                  offset: Offset(4, 4),
                  blurRadius: 0,
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x663A2E25),
                  offset: Offset(4, 4),
                  blurRadius: 0,
                ),
              ];
      case AppThemeStyle.paper:
        return _dark
            ? const [
                BoxShadow(
                  color: Color(0x33000000),
                  offset: Offset(0, 2),
                  blurRadius: 6,
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x142E261C),
                  offset: Offset(0, 2),
                  blurRadius: 6,
                ),
              ];
      case AppThemeStyle.pixel:
        return _dark
            ? const [
                BoxShadow(
                  color: Color(0xAA000000),
                  offset: Offset(3, 3),
                  blurRadius: 0,
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x33121212),
                  offset: Offset(3, 3),
                  blurRadius: 0,
                ),
              ];
      case AppThemeStyle.classic:
        return const <BoxShadow>[];
    }
  }

  /// 悬浮胶囊的描边：比 [surfaceBorder] 再明显一档。
  ///
  /// 悬浮胶囊是**纯白**的（[barGlass] 不开壁纸时就是白的），页面底色也是
  /// 纯白——两者只靠一条 `0xEDEDEA` 的细线分家，那道线浅到几乎看不见，
  /// 用户就说「分不清哪个是悬浮栏的边界」。这里把它压深一档，胶囊的轮廓
  /// 才真的立得住。
  static Color get floatingBarBorder => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFF8E7450), const Color(0xFF6B543B)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFDAD4C7), const Color(0xFF36312A)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFB9B9AA), const Color(0xFF56564E)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFDDDCD7), const Color(0xFF3A3A40)),
      };

  /// 悬浮胶囊的投影：让它真的「浮」在内容上面，而不是一块贴上去的白板。
  ///
  /// 深色下要更重一点才看得出（深色页面上淡影等于没有），浅色下保持轻，
  /// 免得胶囊看着脏。
  static List<BoxShadow> get floatingBarShadow {
    switch (_style) {
      case AppThemeStyle.retro:
        return _dark
            ? const [
                BoxShadow(
                  color: Color(0x99000000),
                  offset: Offset(2, 2),
                  blurRadius: 0,
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x553A2E25),
                  offset: Offset(2, 2),
                  blurRadius: 0,
                ),
              ];
      case AppThemeStyle.paper:
        return const <BoxShadow>[];
      case AppThemeStyle.pixel:
        return _dark
            ? const [
                BoxShadow(
                  color: Color(0xAA000000),
                  offset: Offset(2, 2),
                  blurRadius: 0,
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x26121212),
                  offset: Offset(2, 2),
                  blurRadius: 0,
                ),
              ];
      case AppThemeStyle.classic:
        return _dark
            ? const [
                BoxShadow(
                  color: Color(0x59000000),
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x1F000000),
                  blurRadius: 22,
                  offset: Offset(0, 8),
                ),
              ];
    }
  }

  static Color get inkMeta => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFF8C7860), const Color(0xFFAA9479)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFF8E877B), const Color(0xFF948B7C)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFF6E6E63), const Color(0xFFA0A093)),
        AppThemeStyle.classic => glassEnabled
            ? _pick(const Color(0xFF6A6A66), const Color(0xFFB4B4B8))
            : _pick(const Color(0xFF9A9A94), const Color(0xFF8E8E93)),
      };

  /// 底部栏/侧栏的底色：比卡片再透一档，磨砂才看得出来。
  static Color get barGlass => glassEnabled
      ? glassFill(_raisedBase, glassLargeAlpha, minAlpha: glassMinAlpha)
      : _raisedBase;

  static Color get surfaceRaised => glassEnabled
      ? glassFill(_raisedBase, glassLargeAlpha, minAlpha: glassMinAlpha)
      : _raisedBase;

  /// 分割线颜色：纸张最细最淡，复古偏暖棕，简洁是高对比的浅灰。
  static Color get divider => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFDCCBB1), const Color(0xFF463723)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFE9E3D7), const Color(0xFF2B261F)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFD2D2C4), const Color(0xFF2F2F2B)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFE8E8E8), const Color(0xFF2C2C30)),
      };

  /// 标题里「认出来的那几段」的灰底。
  ///
  /// 它画在文字**背后**（见 `smart_composer.dart` 里的下衬画笔），明说
  /// 「这段是时间/标签，不算进标题」。深色下要比弹窗底略亮一档才看得出是块底。
  static Color get chipFill => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFEADBC0), const Color(0xFF3A2C1E)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFEFE9DD), const Color(0xFF27231C)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFE8E8DA), const Color(0xFF2E2E29)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFEDEDED), const Color(0xFF32323A)),
      };

  /// 页面底色。**始终不透明**：对话框、全屏页这些压在内容上的面必须能挡住
  /// 底下的东西，用透明色会出现「字叠在一起」。
  static Color get page => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFF2E7D4), const Color(0xFF1E1711)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFF8F4EA), const Color(0xFF171410)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFF2F2E9), const Color(0xFF0C0C0B)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFFFFFFF), const Color(0xFF0A0A0A)),
      };

  /// 主界面的画布：开了自定义背景就透明，让背景图透上来。
  static Color get canvas =>
      glassEnabled || _style == AppThemeStyle.pixel ? Colors.transparent : page;

  /// 压在 [ink] 色块上的文字颜色（选中态胶囊）。
  static Color get onInk => switch (_style) {
        AppThemeStyle.retro =>
          _pick(const Color(0xFFFCF4E4), const Color(0xFF1E1711)),
        AppThemeStyle.paper =>
          _pick(const Color(0xFFFFFDF8), const Color(0xFF14110D)),
        AppThemeStyle.pixel =>
          _pick(const Color(0xFFF5F5ED), const Color(0xFF121212)),
        AppThemeStyle.classic =>
          _pick(const Color(0xFFF7F7F5), const Color(0xFF0A0A0A)),
      };

  /// The grey a bottom sheet sits on, slightly darker than the page in light mode.
  static Color get sheet => _sheetBase;

  /// 弹窗内部的小块（输入框、下拉）底色：比弹窗本身深（深色）/浅（浅色）一档，
  /// 这样标题、备注、时间看起来是同一套控件。
  static Color get fieldFill => glassEnabled
      ? glassFill(_fieldBase, glassLargeAlpha, minAlpha: glassMinAlpha)
      : _fieldBase;

  /// 弹窗内部「板块」的底色：比弹窗本身明显一档，
  /// 用来区分「基本信息 / 最近的问题 / 设备列表」这些区块。
  static Color get insetCard => glassEnabled
      ? glassFill(_controlBase, glassLargeAlpha, minAlpha: glassMinAlpha)
      : _controlBase;

  /// 弹窗里**所有能输入 / 能点开选择**的控件底：标题、备注、自定义分钟数这些
  /// 输入框，和「时间 / 重复 / 优先级 / 提醒」这些选择器，都用这一块颜色。
  ///
  /// 以前输入框读 [insetCard]、选择器读 [fieldFill]：浅色下两者只差 6/255，
  /// 看不出问题；深色下一个是 2A2A30、一个是 141417，同一个弹窗里就成了一深
  /// 一浅两种控件（用户报的「深色模式输入框背景跟时间选择不一样」）。
  ///
  /// 现在只在这里定义一次，深色统一到 2A2A30（比弹窗底色亮一档，看起来是
  /// 「能操作的区域」）；浅色沿用输入框原来那块 E4E4E4，不改变已经统一过的观感。
  static Color get controlFill => glassEnabled
      ? glassFill(_controlBase, glassLargeAlpha, minAlpha: glassMinAlpha)
      : _controlBase;

  /// 弹窗/大卡片的统一底色。
  ///
  /// 之前弹窗里同时出现近黑和深灰两种底（页面色 + 面板色），看起来像拼起来的。
  /// 现在所有弹窗都用这一种：浅色 = 白，深色 = 深灰。
  static Color get sheetCard => glassEnabled
      ? glassFill(_raisedBase, glassLargeAlpha, minAlpha: glassMinAlpha)
      : _raisedBase;

  /// Priority bars. The one place colour appears.
  /// 用户自定义的优先级颜色。为空时用默认色。
  ///
  /// 存在本地偏好里，改完立刻作用到所有卡片；「恢复默认」把它们清空。
  static Color? priorityHighOverride;
  static Color? priorityMediumOverride;
  static Color? priorityLowOverride;
  static Color? priorityNoneOverride;

  static Color get priorityHigh => priorityHighFor(_brightness);
  static Color get priorityMedium => priorityMediumFor(_brightness);
  static Color get priorityLow => priorityLowFor(_brightness);
  static Color get priorityNone => priorityNoneFor(_brightness);

  /// 同上，但明暗由调用方给：锁屏提醒页在自己的引擎里，读不到全局 [_dark]。
  static Color priorityHighFor(Brightness brightness) =>
      priorityHighOverride ??
      pickFor(brightness, const Color(0xFFE5484D), const Color(0xFFE5484D));
  static Color priorityMediumFor(Brightness brightness) =>
      priorityMediumOverride ??
      pickFor(brightness, const Color(0xFFF0A020), const Color(0xFFF0A020));
  static Color priorityLowFor(Brightness brightness) =>
      priorityLowOverride ??
      pickFor(brightness, const Color(0xFF6B9BE5), const Color(0xFF6B9BE5));
  static Color priorityNoneFor(Brightness brightness) =>
      priorityNoneOverride ??
      pickFor(brightness, const Color(0xFFC9C9C9), const Color(0xFF4A4A4E));

  static Brightness get _brightness =>
      _dark ? Brightness.dark : Brightness.light;

  static Color get overdueMark =>
      _pick(const Color(0xFFF0A020), const Color(0xFFF0A020));
}

/// Named text styles so screens do not sprinkle magic numbers.
///
/// Getters for the same reason as the colours: each style ends up holding a
/// palette-dependent colour, so it cannot be a `const` value.
class AppText {
  /// 复古主题的「衬线标题」：只给标题 / 分组标题用，正文仍是系统无衬线。
  static String? get _titleFamily => switch (AppColors.themeStyle) {
        AppThemeStyle.retro || AppThemeStyle.paper => 'serif',
        AppThemeStyle.pixel => 'monospace',
        AppThemeStyle.classic => null,
      };

  static String? get _bodyFamily =>
      AppColors.themeStyle == AppThemeStyle.pixel ? 'monospace' : null;

  /// 20dp, heavy. The header is two short lines ("清单" over the date), not a
  /// billboard: 30dp overflowed the design and the date line had to be shrunk to match.
  static TextStyle get pageTitle => TextStyle(
        fontSize: 20,
        fontWeight: switch (AppColors.themeStyle) {
          AppThemeStyle.retro => FontWeight.w700,
          AppThemeStyle.paper => FontWeight.w500,
          AppThemeStyle.pixel => FontWeight.w700,
          AppThemeStyle.classic => FontWeight.w800,
        },
        height: 1.2,
        letterSpacing: AppColors.themeStyle == AppThemeStyle.pixel ? 0.3 : -0.2,
        fontFamily: _titleFamily,
        color: AppColors.ink,
      );

  /// The date line under the title: 14dp and as heavy as the title, per the design.
  static TextStyle get pageSubtitle => TextStyle(
        fontSize: 14,
        fontWeight: switch (AppColors.themeStyle) {
          AppThemeStyle.retro => FontWeight.w600,
          AppThemeStyle.paper => FontWeight.w400,
          AppThemeStyle.pixel => FontWeight.w400,
          AppThemeStyle.classic => FontWeight.w800,
        },
        height: 1.35,
        fontFamily: _titleFamily,
        color: AppColors.ink,
      );

  static TextStyle get groupHeader => TextStyle(
        fontSize: 16,
        fontWeight: switch (AppColors.themeStyle) {
          AppThemeStyle.retro => FontWeight.w600,
          AppThemeStyle.paper => FontWeight.w400,
          AppThemeStyle.pixel => FontWeight.w500,
          AppThemeStyle.classic => FontWeight.w400,
        },
        fontFamily: _titleFamily,
        color: AppColors.inkMeta,
      );

  /// A card is 345×66, so the title has to fit in a ~20dp line: 17/w600, with a
  /// 13dp meta line underneath.
  static TextStyle get cardTitle => TextStyle(
        fontSize: AppColors.themeStyle == AppThemeStyle.classic ? 17 : 16,
        fontWeight: switch (AppColors.themeStyle) {
          AppThemeStyle.retro => FontWeight.w600,
          AppThemeStyle.paper => FontWeight.w500,
          AppThemeStyle.pixel => FontWeight.w600,
          AppThemeStyle.classic => FontWeight.w600,
        },
        height: 1.2,
        fontFamily: _titleFamily,
        color: AppColors.ink,
      );

  static TextStyle get cardMeta => TextStyle(
        fontSize: AppColors.themeStyle == AppThemeStyle.pixel ? 12 : 13,
        fontWeight: FontWeight.w400,
        height: 1.3,
        fontFamily: _bodyFamily,
        color: AppColors.inkMeta,
      );

  /// Body copy in sheets and settings: 14, with 16 for section leads.
  static TextStyle get body => TextStyle(
        fontSize: AppColors.themeStyle == AppThemeStyle.pixel ? 13 : 14,
        fontWeight: FontWeight.w400,
        height: 1.45,
        fontFamily: _bodyFamily,
        color: AppColors.ink,
      );

  static TextStyle get bodyStrong => TextStyle(
        fontSize: 16,
        fontWeight: switch (AppColors.themeStyle) {
          AppThemeStyle.paper => FontWeight.w500,
          _ => FontWeight.w600,
        },
        fontFamily: _titleFamily,
        color: AppColors.ink,
      );

  /// Field text inside white (raised) inputs.
  static TextStyle get field => TextStyle(
        fontSize: AppColors.themeStyle == AppThemeStyle.pixel ? 14 : 15,
        fontWeight: FontWeight.w400,
        fontFamily: _bodyFamily,
        color: AppColors.ink,
      );
}

ThemeData buildTheme([Brightness brightness = Brightness.light]) {
  // Pure: no side effects. Both themes are constructed on every build (MaterialApp
  // takes `theme` and `darkTheme`), so setting the global flag in here would mean the
  // second call always wins and the app would be stuck in one mode.
  final dark = brightness == Brightness.dark;
  final base = dark
      ? ThemeData.dark(useMaterial3: true)
      : ThemeData.light(useMaterial3: true);
  return base.copyWith(
    // 底交给背景层：主题自己不再画实底，切页面时不会先闪一下黑/白。
    scaffoldBackgroundColor: AppColors.canvas,
    colorScheme: base.colorScheme.copyWith(
      primary: AppColors.ink,
      surface: AppColors.canvas,
      brightness: brightness,
    ),
    // 页面切换的过渡层必须是**透明**的。
    //
    // Flutter 3.47 的安卓默认转场（`PredictiveBackPageTransitionsBuilder` 回退到
    // `FadeForwardsPageTransitionsBuilder`）会在两张页面之间铺一层
    // `colorScheme.surface`：默认值是「新页面淡入时，底下别露出黑色」。
    // 我们的 surface 就是页面底色（浅色白、深色近黑），于是每次推进 / 退出一个
    // 页面（设置、近期完成、最近删除…），屏幕上会先铺满一整屏纯白/纯黑，
    // 把垫在最外层的壁纸整个盖住——转场结束时那层才消失，壁纸「又出现了」。
    // 这就是「切换页面闪一下再出现背景」。
    //
    // 壁纸画在 `MaterialApp.builder` 的 `BackgroundLayer` 里（Navigator 之下、
    // 整个应用之上），它不参与任何页面的重建。所以过渡层用透明色最正确：
    // 转场全程露出的是同一张壁纸，不会有一帧是未着色的白/黑底。
    // 没有壁纸时 BackgroundLayer 自己就是一块不透明的页面色，观感不变。
    pageTransitionsTheme: PageTransitionsTheme(
      // 在平台默认转场表上只改「底色」这一项：iOS 的 Cupertino 转场保持原样，
      // 安卓保留预测式返回手势（只把它的回退底色换成透明）。
      builders: <TargetPlatform, PageTransitionsBuilder>{
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: const PredictiveBackPageTransitionsBuilder(
          fallbackColor: Colors.transparent,
        ),
        TargetPlatform.fuchsia: const ZoomPageTransitionsBuilder(
            backgroundColor: Colors.transparent),
        TargetPlatform.linux: const ZoomPageTransitionsBuilder(
            backgroundColor: Colors.transparent),
        TargetPlatform.windows: const ZoomPageTransitionsBuilder(
            backgroundColor: Colors.transparent),
      },
    ),
    // The app draws its own controls; Material's ripples and dividers would fight
    // the flat, hairline look of the design.
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    dividerColor: AppColors.divider,
    // 弹窗统一内外边距：左右 24 让卡片不贴屏幕边；动作区单独留 12，主按钮
    // 高度由各按钮自己固定 48（见设置页的 _PrimaryButton/_SecondaryButton）。
    dialogTheme: DialogThemeData(
      // 弹窗是压在最上面的一层：透明度可以跟随设置，但地板要比卡片高，
      // 否则背景图会从字底下透上来。
      backgroundColor: AppColors.settingsSurfaceRaised,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      // 对话框的圆角跟底部面板是同一档：系统里这两者也是同一个弧度，
      // 混用两个半径会让人觉得「这几个弹窗不是一个应用画的」。
      shape: RoundedRectangleBorder(borderRadius: AppRadius.sheet),
    ),
    // 底部面板（`showModalBottomSheet`）的外框也走同一个 token。
    //
    // 以前这一层用的是 Material 默认的 28 弧度，而面板自己的内容又是另一个
    // 写死的 24/26：外面一层圆角和里面一层圆角对不齐，四个角会「切」出一道
    // 台阶。现在两边都读 [AppRadius.sheetRadius]，永远严丝合缝。
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppRadius.sheetRadius)),
      ),
    ),
    // 复古：整套文字默认走衬线（和 AppText 的标题衬线保持一致）。另外三套
    // 保持系统无衬线，避免「换个主题字都变了」的轻浮感。
    textTheme: (AppColors.themeStyle == AppThemeStyle.retro
            ? base.textTheme.apply(fontFamily: 'serif')
            : AppColors.themeStyle == AppThemeStyle.pixel
                ? base.textTheme.apply(fontFamily: 'monospace')
                : base.textTheme)
        .apply(
      bodyColor: AppColors.ink,
      displayColor: AppColors.ink,
    ),
    // 输入框的底色 / 提示色也跟随整体风格；自定义的 `_WhiteField` 等仍然自己
    // 画底，系统日期选择器里的输入框则吃这一份。
    inputDecorationTheme: InputDecorationTheme(
      fillColor: AppColors.controlFill,
      hintStyle: TextStyle(color: AppColors.inkTertiary),
    ),
  );
}

/// Bar heights that respect the notch without the layout jumping when the keyboard
/// is open.
double topInset(BuildContext context) => MediaQuery.of(context).padding.top;

double bottomInset(BuildContext context) =>
    MediaQuery.of(context).padding.bottom;

/// Height of the docked bottom bar: 72dp of content plus whatever the system reserves
/// for its gesture pill or navigation buttons. Screens pad their lists by this so the
/// last card is never hidden behind the bar.
///
/// 悬浮样式下栏比通栏矮：胶囊 [AppMetrics.floatingBarHeight] + 上下留白，
/// 不是 72。不区分的话，悬浮时列表底部会多留出一截空白（「已经到底了还能再
/// 拖一下」），而日历页那颗「今」按钮也会浮在离栏老远的地方。
double bottomBarHeight(BuildContext context) {
  final base = AppearanceAccess.floatingTabBar
      ? AppMetrics.floatingBarHeight +
          AppMetrics.floatingBarTopGap +
          AppMetrics.floatingBarBottomGap
      : 72.0;
  return base + bottomInset(context);
}

/// 悬浮栏里那颗加号钮的边长。
///
/// 日历页的「今」按钮要跟它**一样大**，所以两处读同一个数。
double get floatingAddButtonSize => AppMetrics.floatingBarHeight;

/// 它离屏幕右边的距离。
///
/// 「今」按钮也用这个数：两颗按钮在右手边排成一列，一上一下。
const double floatingAddButtonRightGap = 16;

/// 列表底部要留多少空白。
///
/// 手机上是「底部栏高度 + 20」——最后一张卡要能滚出栏外；平板上导航在右侧，
/// 底部没有东西遮挡，再留 72dp 就是白扔一截屏幕。
double contentBottomPadding(BuildContext context) {
  final size = MediaQuery.of(context).size;
  final rail = size.shortestSide >= 600 &&
      MediaQuery.of(context).orientation == Orientation.landscape;
  // 正好让最后一行停在导航栏上沿：多留 20dp 会让「已经全部显示」的列表
  // 还能再往下拖一截，看起来像没加载完。这一小缝走统一的 [AppGap.gapSm]。
  return rail ? AppGap.gapLg : bottomBarHeight(context) + AppGap.gapSm;
}

/// 全应用的间距刻度。
///
/// 所有 `SizedBox(height: …)`、`padding` 里的空隙都从这四档里取，不要再写
/// 3/5/6/7/9/14 这种一次性数字：同一种「一行里的小缝」在不同页面上必须
/// 是同一个值。设置页卡片之间的距离是特例，固定
/// `SettingsMetrics.cardGap`（10）。
class AppGap {
  AppGap._();

  /// 紧贴的一小缝：标题与副标题、图标与文字。
  static const double gapXs = 4;

  /// 一组控件之间：两行文字、两个并排的标签。
  static const double gapSm = 8;

  /// 同一块内容里的段间距：输入框之间、按钮与说明之间。
  static const double gapMd = 12;

  /// 块与块之间：卡片与列表、标题区与正文、页面左右留白。
  static const double gapLg = 16;
}

/// 圆角。
///
/// 全应用的盒子（清单卡片、搜索框、快捷添加、选中日程、按钮、弹窗）都从这里取，
/// 保证同一个屏幕上不会出现 8、12、18 三种弧度。用户可以在设置里调 [base]，
/// 默认 16——比 18 更"卡片"，也更贴近系统控件的观感。
///
/// 四套整体主题各有自己的弧度：默认跟随用户设置；复古约 10、纸张约 12、
/// 简洁约 6。用户设置的值原样保留在 [base] 里，换回默认主题就恢复。
class AppRadius {
  AppRadius._();

  /// 基准弧度（默认主题下用户可调，设置 → 圆角）。默认 16。
  static double base = 16;

  /// 当前风格实际生效的圆角。
  static double get radius => switch (AppColors.themeStyle) {
        // 复古像票根：硬边、方角；纸张更圆润；简洁接近直角。
        AppThemeStyle.retro => 4,
        AppThemeStyle.paper => 14,
        AppThemeStyle.pixel => 0,
        AppThemeStyle.classic => base,
      };

  /// 大块：卡片、面板、弹窗。
  static BorderRadius get card => BorderRadius.circular(radius);

  /// 控件：输入框、按钮、标签页。
  static BorderRadius get control => BorderRadius.circular(radius);

  /// 小到不需要跟着变的东西：圆形头像、徽标。
  static BorderRadius get pill => BorderRadius.circular(999);

  /// 弹窗（底部面板、对话框）的圆角：**就是「设置 → 圆角」里那个数**。
  ///
  /// 以前这里是另发明的 24/26/28：用户在设置里把圆角调大，卡片跟着变了，
  /// 弹窗还是老样子——同一个应用里两种弧度，看着像两个 app 拼的。
  /// 现在只有一个数：弹窗上边左右那个角，和卡片的角是同一个；用户拖滑块
  /// 时整屏一起变，弹窗不再另说一套。
  static BorderRadius get sheet => BorderRadius.circular(sheetRadius);

  /// [sheet] 的数值形式：给只吃数字的地方用（`GlassSurface`、Material 边框）。
  static double get sheetRadius => radius;
}

/// 卡片上那几个「必须一致」的尺寸。
///
/// 识别卡（复制后弹出的那张）和清单卡片必须长得像同一套东西：标题、时间、
/// 铃铛的字号与颜色都从 [AppText] 取，铃铛图标大小和行内间距从这里取。
/// 以前识别卡自己写了一套 20/16/16，比清单卡片大一号，看着像另一个应用的控件。
class AppMetrics {
  AppMetrics._();

  /// 卡片第二行图标（铃铛、标签、勾）的尺寸。
  static const double cardMetaIcon = 14;

  /// 卡片第二行各段之间的间距。
  static const double cardMetaGap = 5;

  /// 识别卡的圆角：设计稿定的 5px，**不**跟随全局圆角设置。
  static const double clipOfferRadius = 5;

  /// 识别卡里「添加」按钮的圆角：4px。
  static const double clipOfferButtonRadius = 4;

  /// 识别卡离屏幕顶部安全区的距离：5px。
  static const double clipOfferTopGap = 5;

  /* ------------------------------------------------------------------ */
  /* 列表的纵向节奏                                                       */
  /* ------------------------------------------------------------------ */
  //
  // 整套列表只有**一个**纵向间距：[rowGap]。所有位置都用它——
  //
  //   * 列表顶部 → 第一组标题：列表自己的顶部内边距（8）；
  //   * 上一组最后一张卡 → 下一组标题：卡片 bottom（8）；
  //   * 标题 → 它下面第一张卡：标题的 bottom（8）；
  //   * 卡片 → 卡片：卡片 bottom（8）。
  //
  // **每一条缝都是 8**：组标题上方 8、下方 8，第一组也不例外。
  //
  // 标题自己**不带 top 内边距**（见 [TaskGroupHeader]）——上方那 8 由它前面
  // 那个元素给出，这样「上方」和「下方」真的等高，而不是 16 和 8。以前这里
  // 是 10 / 12 / 6 / 14 四个各不相同的数，「今日」上面和「逾期」上面都不一样
  // 高——用户说的「所有元素间距需要同样平衡」就是这个意思。

  /// 唯一的一格：8dp。
  static const double rowGap = 8;

  /// 任务卡之间的实际缝隙。复古主题不用卡片，只用 100% 宽的分隔线，
  /// 所以把卡片间的缝收到 0；默认 / 纸张 / 像素仍保持 8。
  static double get listGap =>
      AppColors.themeStyle == AppThemeStyle.retro ? 0 : rowGap;

  /* ------------------------------------------------------------------ */
  /* 悬浮栏底下的滚动边缘                                                  */
  /* ------------------------------------------------------------------ */

  /// 悬浮栏上方那截渐变带的高度。
  ///
  /// 内容滚到栏底下时，在这一截带里被颜色渐变吃掉——越往下越浓，进到栏的
  /// 范围就完全溶进页面底色了。
  ///
  /// **48 是照着 iOS 那个滚动边缘效果取的**：它也不是「突然一糊到底」，而是
  /// 用一小段距离（实测约 35dp）把内容逐步吃掉——这一截就是那一小段。
  ///
  /// 之前是 32，用户报「悬浮底部栏跟后面元素有重叠，看不清哪个是栏的边界」
  /// ——那截带太短，卡片的下缘还透得出来，跟胶囊糊在一起。往上多带一截，
  /// 渐变才有足够的行程把内容彻底化掉。
  static const double bottomEdgeFade = 48;

  /* ------------------------------------------------------------------ */
  /* 悬浮底部栏                                                          */
  /* ------------------------------------------------------------------ */

  /// 悬浮胶囊的高度：**56**。
  ///
  /// 依据是各家规范里那套「可点区域」的数字：
  ///
  ///  * Material 3 的 bottom app bar 是 **80**（含文字标签），去掉标签的
  ///    纯图标栏是 **56**；
  ///  * iOS 的 tab bar 是 49，加上一点边距就是 52–56 这一段；
  ///  * 两个平台都把 **48** 当作最小可点尺寸。
  ///
  /// 52（上一版之前）在大屏手机上偏薄，60（上一版）又高过 Material 的标准
  /// 一档——**56** 正好落在两条规范的交集里，也是拇指横扫时最不吃力的高度。
  static const double floatingBarHeight = 56;

  /// 悬浮胶囊里的图标尺寸。跟着 [floatingBarHeight] 走，别单独改。
  ///
  /// 56 高配 26 的图标：上下各留 15，比 60/28 更收敛一点，网格感更稳。
  static const double floatingBarIcon = 26;

  /// 悬浮栏外层的内边距：上 8、下 12（下面留给系统手势条）。
  ///
  /// 通栏的 72 和它加系统的 inset 是两回事：悬浮栏是「浮」在内容上的，
  /// 上边留白比下边小一点，视觉重心才落在中间。
  static const double floatingBarTopGap = 8;
  static const double floatingBarBottomGap = 12;
}

/// 主题与圆角的"当前值"。
///
/// 用 ValueNotifier 而不是层层传回调：设置页改了之后，不管它在树里的哪一层，
/// 应用都能立刻重建。之前用回调链（设置页 → HomeShell → App）时，只要中间
/// 有一环没接上，界面就毫无反应——这正是"切了浅色没变"的来源。
final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier(ThemeMode.system);

/// 圆角变了要重建整棵树，颜色/边框才会跟着换。
final ValueNotifier<double> appRadius = ValueNotifier(16);

/// 本地存的字符串 → 主题模式。读不到就当跟随系统。
ThemeMode themeModeFromPrefs(String? value) => switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

/// 主题模式 → 本地存的字符串。
String prefsValueForMode(ThemeMode mode) => switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };

/// 设置页上的中文标签 → 主题模式。
ThemeMode themeModeFromLabel(String label) => switch (label) {
      '深色' => ThemeMode.dark,
      '跟随系统' => ThemeMode.system,
      _ => ThemeMode.light,
    };

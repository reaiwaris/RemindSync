import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../data/app_theme_style.dart';
import '../data/appearance_access.dart';
import '../data/lock_card.dart';
import '../data/platform_caps.dart';
import '../data/preferences.dart';
import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'background.dart';
import 'haptics.dart';
import 'settings_metrics.dart';
import 'theme.dart';
import 'toast_overlay.dart';

/// 「外观」独立页。
///
/// 以前这些设置挤在设置页一张可展开的卡片里：一张卡片塞了底栏样式、背景、
/// 圆角、密度、动画、震动、每周起始日、四个优先级颜色——展开以后是几十行
/// 文字加滑杆，用户要上下翻很久才找得到自己那一条，而且没有一句说明告诉她
/// 「这一条改的是什么」。
///
/// 现在它是**一页**：顶部四张整体主题卡（默认 / 复古 / 纸张 / 简洁），下面按
/// 盒子分组：
///
///  1. **外观**：底栏、背景、界面（圆角 / 密度 / 动画 / 震动反馈）、
///     优先级颜色；
///  2. **提醒**：锁屏上那张常驻的待办卡片；
///  3. **系统**：和日期有关的全局习惯（每周从哪天开始）。
///
/// 「强提醒震动频率」已经挪到「设置 → 通知」里，和允许通知 / 测试通知放在
/// 一起——同一个偏好只保留一处入口，避免两处都能改。
class AppearanceScreen extends StatefulWidget {
  const AppearanceScreen({super.key});

  @override
  State<AppearanceScreen> createState() => _AppearanceScreenState();
}

class _AppearanceScreenState extends State<AppearanceScreen> {
  /// 这一页的垂直节奏：**只有一个间距**，跟「许可证」页、「权限」页同一套。
  static const double _gap = 12;

  /// 强提醒的原生能力（强震动、试听）：和提醒页用同一条通道。
  static const MethodChannel _reminderChannel =
      MethodChannel('app.remindsync/reminder');

  // —— 当前生效值 ——
  //
  // 读的是 [AppearanceAccess] 的**生效值**（试用到期会回到出厂默认），写的是
  // 存储值（激活后自动回来）。
  late bool _floatingTabBar = AppearanceAccess.floatingTabBar;
  late double _floatingBarRadius = AppearanceAccess.floatingBarRadius;
  late double _radius = AppearanceAccess.radius;
  late bool _compact = AppearanceAccess.compact;
  late bool _motionEnabled = AppearanceAccess.motionEnabled;
  late bool _hapticsEnabled = AppPrefs.hapticsEnabled;
  late bool _weekStartsOnMonday = AppPrefs.weekStartsOnMonday;
  late bool _tapToComplete = AppearanceAccess.tapToComplete;

  /// 当前整体风格（默认 / 复古 / 纸张 / 简洁）。
  late AppThemeStyle _themeStyle = AppearanceAccess.themeStyle;

  /// 「显示在其他应用上层」有没有给。
  ///
  /// null = 还没问到（首帧）；false 时页面上那颗「去授权」才出现。锁屏卡片是
  /// 从后台拉起的页面，没有这个权限 Android 10+ 根本不让它出现。
  bool? _overlayAllowed;

  @override
  void initState() {
    super.initState();
    _refreshOverlay();
  }

  Future<void> _refreshOverlay() async {
    // 锁屏待办只在 Android 上有；Web / iOS 不问这条原生通道。
    if (!PlatformCaps.supportsLockCard) return;
    try {
      final allowed =
          await _reminderChannel.invokeMethod<bool>('canOverlay') ?? false;
      if (!mounted) return;
      setState(() => _overlayAllowed = allowed);
    } on Object {
      // 非 Android，或者原生还没接上：当作没有，页面上给「去授权」。
      if (!mounted) return;
      setState(() => _overlayAllowed = false);
    }
  }

  /// 跳系统设置让用户开「显示在其他应用上层」，回来之后再问一次。
  Future<void> _requestOverlay() async {
    Haptics.select();
    if (!PlatformCaps.supportsLockCard) return;
    try {
      await _reminderChannel.invokeMethod<void>('requestOverlay');
    } on Object {
      // 打不开设置页就算了：文案里已经写了去哪儿开。
    }
    // 用户可能开了也可能没开，回来重新问一次。
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await _refreshOverlay();
  }

  @override
  Widget build(BuildContext context) {
    final allowed = AppearanceAccess.allowed;
    // 明暗变了整棵子树重建一次。
    //
    // 这一页是**被推出来的**：不像首页那样跟着 HomeShell 的 key 一起重建，
    // 那些读 AppColors 静态值的组件（页面底色、卡片底色、文字色）不会自
    // 己知道主题变了，得靠这个 key 换掉整棵子树。
    final brightness = Theme.of(context).brightness;
    return KeyedSubtree(
      // key 里带上明暗与整体风格：改风格时整页子树重建，静态取色的组件
      // （卡片、文字、预览）都换成新的一套。
      key: ValueKey<String>(
          'appearance-${brightness.name}-${AppearanceAccess.themeStyle.name}'),
      child: Scaffold(
        backgroundColor: AppColors.canvas,
        body: SafeArea(
          top: false,
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                    20, topInset(context) + 6, 20, bottomInset(context) + 28),
                children: [
                  _header(),
                  const SizedBox(height: _gap),
                  if (!allowed)
                    _licenseNotice()
                  else ...[
                    // 整页最上面：四套整体主题，点一下整个应用换个样子。
                    _themeGroup(),
                    const SizedBox(height: _gap),
                    // 一层盒子，不再用文字分组。
                    //
                    // 以前这里是「外观 / 提醒 / 系统」三大区，每个大区带一句
                    // 说明、下面再挂组名——页面上有三分之一的字是在**分类**，
                    // 不是在说设置本身。现在只有盒子：盒子里面自带标题，盒子
                    // 之间只留一条间距，中间一个字都不放。
                    //
                    // 顺序按「每天都动的 → 偶尔动的 → 跟日期有关的」排：
                    // 底栏、背景、界面、颜色，然后是提醒相关的两块，最后日历。
                    _barGroup(),
                    const SizedBox(height: _gap),
                    // 背景图要写应用私有目录：网页版没有，整块隐藏。
                    if (PlatformCaps.supportsCustomBackground) ...[
                      const BackgroundSection(),
                      const SizedBox(height: _gap),
                    ],
                    _interfaceGroup(),
                    const SizedBox(height: _gap),
                    _colorGroup(),
                    const SizedBox(height: _gap),
                    // 震动节奏已经挪到「设置 → 通知」里（和允许通知 / 测试通知
                    // 放在一起，一处就能改完），这一页不再重复一份。
                    // 锁屏待办是 Android 原生能力：网页版 / iOS 不画。
                    if (PlatformCaps.supportsLockCard) ...[
                      _lockCardGroup(),
                      const SizedBox(height: _gap),
                    ],
                    _calendarGroup(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 卡片：和「许可证」页那些面板是同一套（同一个圆角、同一道描边）。
  Widget _card(List<Widget> children) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
        border: AppColors.showCardBorder
            ? Border.all(
                color: AppColors.surfaceBorder,
                width: AppColors.cardBorderWidth,
              )
            : null,
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  /// 一条设置：上面是标题（可带一句说明），下面是控件。
  Widget _row({
    required String title,
    String? description,
    required Widget control,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
        if (description != null) ...[
          const SizedBox(height: 2),
          Text(
            description,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: AppColors.inkTertiary,
            ),
          ),
        ],
        const SizedBox(height: 8),
        control,
      ],
    );
  }

  /// 带数字的那一行（滑杆）：标题 + 当前值 + 「恢复默认」。
  Widget _sliderRow({
    required String title,
    String? description,
    required String value,
    required double current,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onChangeEnd,
    VoidCallback? onReset,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  if (description != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (onReset != null)
              IconButton(
                tooltip: tr('恢复默认'),
                visualDensity: VisualDensity.compact,
                onPressed: onReset,
                icon: SvgPicture.string(
                  appearanceResetIcon,
                  width: 20,
                  height: 20,
                  colorFilter: ColorFilter.mode(AppColors.ink, BlendMode.srcIn),
                ),
              ),
            Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.inkSecondary,
              ),
            ),
          ],
        ),
        Slider(
          value: current.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          activeColor: AppColors.ink,
          onChanged: onChanged,
          onChangeEnd: onChangeEnd,
        ),
      ],
    );
  }

  /// 「底栏」组：样式 + 悬浮时的圆角。
  Widget _barGroup() {
    return _card([
      _row(
        title: tr('样式'),
        description: tr('悬浮时底栏是一颗浮起来的胶囊，能透出下面的内容'),
        control: AppearanceSegmented(
          options: [tr('通栏'), tr('悬浮')],
          value: _floatingTabBar ? tr('悬浮') : tr('通栏'),
          onChanged: (value) async {
            final floating = value == tr('悬浮');
            await AppPrefs.setFloatingTabBar(floating);
            if (!mounted) return;
            setState(() => _floatingTabBar = floating);
          },
        ),
      ),
      if (_floatingTabBar) ...[
        const SizedBox(height: _gap),
        _sliderRow(
          title: tr('悬浮栏圆角'),
          value: _floatingBarRadius.toStringAsFixed(0),
          current: _floatingBarRadius,
          min: AppPrefs.minFloatingBarRadius,
          max: AppPrefs.maxFloatingBarRadius,
          divisions:
              (AppPrefs.maxFloatingBarRadius - AppPrefs.minFloatingBarRadius)
                  .round(),
          onChanged: (value) => setState(() => _floatingBarRadius = value),
          onChangeEnd: (value) async {
            await AppPrefs.setFloatingBarRadius(value);
            if (!mounted) return;
            setState(() => _floatingBarRadius = AppPrefs.floatingBarRadius);
          },
        ),
      ],
    ]);
  }

  /// 「界面」组：圆角、信息密度、动画、震动。
  Widget _interfaceGroup() {
    return _card([
      _sliderRow(
        title: tr('圆角'),
        description: tr('卡片、弹窗、列表的圆角大小'),
        value: _radius.toStringAsFixed(0),
        current: _radius,
        min: AppPrefs.minRadius,
        max: AppPrefs.maxRadius,
        divisions: (AppPrefs.maxRadius - AppPrefs.minRadius).round(),
        onChanged: (value) async {
          setState(() => _radius = value);
          await AppPrefs.setRadius(value);
          appRadius.value = value;
        },
        onChangeEnd: (value) async {
          await AppPrefs.setRadius(value);
          if (!mounted) return;
          setState(() => _radius = AppearanceAccess.radius);
          appRadius.value = AppearanceAccess.radius;
        },
        onReset: () async {
          await AppPrefs.setRadius(AppPrefs.defaultRadius);
          if (!mounted) return;
          setState(() => _radius = AppPrefs.defaultRadius);
          appRadius.value = AppPrefs.defaultRadius;
        },
      ),
      const SizedBox(height: _gap),
      _row(
        title: tr('信息密度'),
        description: tr('紧凑模式一行能塞下更多内容'),
        control: AppearanceSegmented(
          options: [tr('标准'), tr('紧凑')],
          value: _compact ? tr('紧凑') : tr('标准'),
          onChanged: (value) async {
            final compact = value == tr('紧凑');
            await AppPrefs.setCompact(compact);
            if (!mounted) return;
            setState(() => _compact = compact);
          },
        ),
      ),
      const SizedBox(height: _gap),
      _switchRow(
        title: tr('动画效果'),
        description: tr('页面切换、卡片浮起时的那点动效'),
        value: _motionEnabled,
        onChanged: (value) async {
          await AppPrefs.setMotionEnabled(value);
          if (!mounted) return;
          setState(() => _motionEnabled = value);
        },
      ),
      const SizedBox(height: _gap),
      // 网页版没有系统触感反馈：这一项不画，免得点了没反应。
      if (PlatformCaps.supportsHaptics) ...[
        _switchRow(
          title: tr('震动反馈'),
          description: tr('按钮、下拉、滑动这些操作要不要震一下'),
          value: _hapticsEnabled,
          onChanged: (value) async {
            await AppPrefs.setHapticsEnabled(value);
            if (!mounted) return;
            setState(() => _hapticsEnabled = value);
          },
        ),
        const SizedBox(height: _gap),
        _switchRow(
          title: tr('点击卡片完成'),
          description: tr('打开后点任务卡任意位置也能完成；左边完成框仍然保留'),
          value: _tapToComplete,
          onChanged: (value) async {
            await AppPrefs.setTapToComplete(value);
            if (!mounted) return;
            setState(() => _tapToComplete = AppearanceAccess.tapToComplete);
          },
        ),
      ],
    ]);
  }

  /// 顶部四张主题卡：默认 / 复古 / 纸张 / 简洁。
  ///
  /// 手机上排成 2×2，每张卡和预览都大一倍，能看清各自的底色、描边、圆角和
  /// 字体；平板 / 桌面上才回到一行四张。每张预览都按该主题真实的页面底、
  /// 卡片、描边、圆角和衬线标题画出来，不是四张一模一样只换颜色的占位图。
  Widget _themeGroup() {
    final dark = AppColors.isDark;
    return _card([
      Text(
        tr('主题样式'),
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppColors.ink,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        tr('换一套整体样式：底色、卡片、字体、描边和圆角一起变'),
        style: TextStyle(
          fontSize: 12,
          height: 1.4,
          color: AppColors.inkTertiary,
        ),
      ),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth < 420 ? 2 : 4;
          const gap = 8.0;
          final width =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final style in AppThemeStyle.values)
                SizedBox(
                  width: width,
                  child: _themeCard(style, dark: dark),
                ),
            ],
          );
        },
      ),
    ]);
  }

  /// 一张主题选择卡。
  Widget _themeCard(AppThemeStyle style, {required bool dark}) {
    final selected = style == _themeStyle;
    final palette = themeStylePreview(style, dark: dark);
    final outerRadius = switch (style) {
      AppThemeStyle.retro => 5.0,
      AppThemeStyle.paper => 7.0,
      AppThemeStyle.minimal => 3.0,
      AppThemeStyle.classic => 8.0,
    };
    final cardRadius = switch (style) {
      AppThemeStyle.retro => 4.0,
      AppThemeStyle.paper => 6.0,
      AppThemeStyle.minimal => 2.0,
      AppThemeStyle.classic => 7.0,
    };
    final borderWidth = switch (style) {
      AppThemeStyle.retro => 1.4,
      AppThemeStyle.paper => 1.0,
      AppThemeStyle.classic => 1.0,
      AppThemeStyle.minimal => 0.0,
    };
    final glyphWeight = switch (style) {
      AppThemeStyle.retro => FontWeight.w700,
      AppThemeStyle.paper => FontWeight.w500,
      AppThemeStyle.minimal => FontWeight.w600,
      AppThemeStyle.classic => FontWeight.w800,
    };
    return Semantics(
      button: true,
      selected: selected,
      label: themeStyleLabel(style),
      child: GestureDetector(
        key: ValueKey('theme_style_${style.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _selectThemeStyle(style),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.settingsSurfaceRaised
                : Colors.transparent,
            borderRadius: AppRadius.control,
            border: Border.all(
              color: selected ? AppColors.ink : AppColors.surfaceBorder,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 小预览：页面底 + 一张卡 + 左侧优先级条 + 标题字形 + 两行字。
              ClipRRect(
                borderRadius: BorderRadius.circular(outerRadius),
                child: Container(
                  height: 58,
                  color: palette.page,
                  padding: const EdgeInsets.all(7),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: palette.card,
                      borderRadius: BorderRadius.circular(cardRadius),
                      border: borderWidth > 0
                          ? Border.all(color: palette.border, width: borderWidth)
                          : null,
                      boxShadow: style == AppThemeStyle.retro
                          ? [
                              BoxShadow(
                                color: palette.ink.withValues(alpha: 0.35),
                                offset: const Offset(1.5, 1.5),
                                blurRadius: 0,
                              ),
                            ]
                          : null,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 3.5,
                          height: 30,
                          decoration: BoxDecoration(
                            color: palette.accent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                'Aa',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.05,
                                  fontWeight: glyphWeight,
                                  fontFamily:
                                      style == AppThemeStyle.retro
                                          ? 'serif'
                                          : null,
                                  color: palette.ink,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                height: 2.5,
                                width: 30,
                                color: palette.ink.withValues(alpha: 0.45),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (selected) ...[
                    Icon(Icons.check_rounded,
                        size: 13, color: AppColors.ink),
                    const SizedBox(width: 2),
                  ],
                  Flexible(
                    child: Text(
                      themeStyleLabel(style),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 选一套整体风格：存下来 + 立刻全局生效（外观页自己也立刻换）。
  ///
  /// 再点一次当前这一套也照样写一次盘：用户点了就应该记住，哪怕上次写盘
  /// 因为崩溃/杀进程没落下来。
  Future<void> _selectThemeStyle(AppThemeStyle style) async {
    Haptics.select();
    await AppThemeStylePreference.save(style);
    AppearanceAccess.apply();
    if (!mounted) return;
    setState(() => _themeStyle = AppearanceAccess.themeStyle);
  }

  /// 「锁屏清单」组：锁屏上那张把待办列出来的卡片。
  ///
  /// 它是**提醒**的一部分，和强提醒是同一类事：「到点了怎么告诉你」。
  ///
  /// ## 为什么要「添加一次」
  ///
  /// 这张卡片是**锁屏小组件**，不是通知。通知的外观由各家系统画——圆角、
  /// 内边距、字号都不一样，同一份内容在不同手机上差得很远；小组件是我们自己的
  /// 布局，样子可控。代价是 Android 不允许应用自己往锁屏上塞小组件，得用户
  /// 在锁屏的编辑界面里添加一次。所以这一组下面写清楚怎么加。
  ///
  ///  * 开关：要不要在锁屏上显示（关掉就整块空着）；
  ///  * 提前多久：到点前这么久，卡片开始显示那条待办。
  Widget _lockCardGroup() {
    final enabled = LockCardPreference.enabled;
    return _card([
      _switchRow(
        title: tr('锁屏清单'),
        description: tr('点亮锁屏时，把接下来最多五条待办一起列出来'),
        value: enabled,
        onChanged: (value) async {
          await LockCardPreference.save(enabled: value);
          if (!mounted) return;
          setState(() {});
          if (value) {
            await LockCardBridge.resume();
          } else {
            await LockCardBridge.cancel();
          }
        },
      ),
      if (enabled) ...[
        const SizedBox(height: _gap),
        _row(
          title: tr('提前多久显示'),
          description: tr('到点前这么久，卡片开始显示这一条'),
          control: _ChoicePills(
            options: [
              for (final hours in LockCardPreference.hoursOptions)
                tr('{h} 小时', args: {'h': '$hours'}),
            ],
            value: tr('{h} 小时',
                args: {'h': '${LockCardPreference.hours}'}),
            onChanged: (value) async {
              final hours = LockCardPreference.hoursOptions.firstWhere(
                (hours) => tr('{h} 小时', args: {'h': '$hours'}) == value,
                orElse: () => LockCardPreference.defaultHours,
              );
              await LockCardPreference.save(hours: hours);
              if (!mounted) return;
              setState(() {});
              await LockCardBridge.setHours(hours);
            },
          ),
        ),
        const SizedBox(height: 10),
        Text(
          tr('窗口里最多五条；同一条只提示一次，上滑收起、点一下进应用'),
          style: TextStyle(
            fontSize: 11.5,
            height: 1.5,
            color: AppColors.inkTertiary,
          ),
        ),
        const SizedBox(height: _gap),
        _row(
          title: tr('卡片底色'),
          description: tr('跟随应用时，锁屏上的卡片和桌面上的卡片是同一档深浅'),
          control: _ChoicePills(
            options: [
              for (final value in LockCardBackground.values) value.label,
            ],
            value: LockCardPreference.background.label,
            onChanged: (value) async {
              final picked = LockCardBackground.values.firstWhere(
                (option) => option.label == value,
                orElse: () => LockCardPreference.defaultBackground,
              );
              await LockCardPreference.save(background: picked);
              if (!mounted) return;
              setState(() {});
              await LockCardBridge.setStyle();
            },
          ),
        ),
        const SizedBox(height: _gap),
        _lockCardNeeds(),
      ],
    ]);
  }

  /// 把卡片挂到锁屏上还差什么。
  ///
  /// 这一块卡片是**自己画的、盖在锁屏上的页面**（不是通知，也不是小组件），
  /// 所以有两个前提：
  ///
  ///  * 「显示在其他应用上层」：Android 10 起，没有这个权限就不允许从后台
  ///    拉起页面——卡片根本不会出现；
  ///  * 系统别把应用后台杀掉：ColorOS 这类 ROM 默认会杀，得让用户自己去
  ///    「允许后台运行 / 自启动」。
  ///
  /// 少哪一个都不写清楚，用户打开开关之后只会看到「什么都没发生」。
  Widget _lockCardNeeds() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
      decoration: BoxDecoration(
        color: AppColors.settingsSurfaceRaised,
        borderRadius: AppRadius.control,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 15,
                color: AppColors.inkSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                tr('要让它出现在锁屏上，还需要'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _needRow(
            done: _overlayAllowed,
            title: tr('显示在其他应用上层'),
            // 还在问权限状态时不给「去授权」：按钮会闪一下又消失。
            action: (_overlayAllowed ?? true) ? null : tr('去授权'),
            onTap: _requestOverlay,
          ),
          const SizedBox(height: 6),
          _needRow(
            done: null,
            title: tr('在系统设置里允许「后台运行 / 自启动」，否则锁屏上不会出现'),
          ),
          const SizedBox(height: 8),
          Text(
            tr('它会在通知栏留一条「正在运行」——那是系统对常驻服务的要求，不是卡片本身。'),
            style: TextStyle(
              fontSize: 11.5,
              height: 1.5,
              color: AppColors.inkTertiary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tr('提示出现时，锁屏时钟会临时让位一次，上滑就回去。'),
            style: TextStyle(
              fontSize: 11.5,
              height: 1.5,
              color: AppColors.inkTertiary,
            ),
          ),
        ],
      ),
    );
  }

  /// 「还需要」清单里的一行。
  ///
  /// [done] 为 null 时不当它是「可勾选的检查项」，只当一条说明（自启动那一条
  /// 我们查不到状态，硬画一个勾或叉都是在骗人）。
  Widget _needRow({
    required bool? done,
    required String title,
    String? action,
    VoidCallback? onTap,
  }) {
    final Widget leading = done == null
        ? Icon(Icons.info_outline_rounded,
            size: 15, color: AppColors.inkTertiary)
        : Icon(
            done ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 15,
            color: done ? AppColors.priorityLow : AppColors.inkSecondary,
          );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: leading,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: AppColors.inkSecondary,
            ),
          ),
        ),
        if (action != null && onTap != null) ...[
          const SizedBox(width: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              child: Text(
                action,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 「颜色」组：优先级颜色（高 / 中 / 低 / 无）。
  Widget _colorGroup() {
    return _card([
      Row(
        children: [
          Expanded(
            child: Text(
              tr('优先级颜色'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
          ),
          IconButton(
            tooltip: tr('恢复默认颜色'),
            visualDensity: VisualDensity.compact,
            onPressed: () async {
              for (final entry in PriorityColors.defaults.entries) {
                await PriorityColors.set(
                  entry.key,
                  Color(int.parse('FF${entry.value}', radix: 16)),
                );
              }
              if (!mounted) return;
              setState(() {});
            },
            icon: SvgPicture.string(
              appearanceResetIcon,
              width: 20,
              height: 20,
              colorFilter: ColorFilter.mode(AppColors.ink, BlendMode.srcIn),
            ),
          ),
        ],
      ),
      const SizedBox(height: 4),
      AppearanceColorRow(
        label: tr('高'),
        value: PriorityColors.colorOf('high'),
        onPick: (color) async {
          await PriorityColors.set('high', color);
          if (!mounted) return;
          setState(() {});
        },
      ),
      AppearanceColorRow(
        label: tr('中'),
        value: PriorityColors.colorOf('medium'),
        onPick: (color) async {
          await PriorityColors.set('medium', color);
          if (!mounted) return;
          setState(() {});
        },
      ),
      AppearanceColorRow(
        label: tr('低'),
        value: PriorityColors.colorOf('low'),
        onPick: (color) async {
          await PriorityColors.set('low', color);
          if (!mounted) return;
          setState(() {});
        },
      ),
      AppearanceColorRow(
        label: tr('无'),
        value: PriorityColors.colorOf('none'),
        onPick: (color) async {
          await PriorityColors.set('none', color);
          if (!mounted) return;
          setState(() {});
        },
      ),
    ]);
  }

  /// 「日历」组：每周从哪天开始。
  Widget _calendarGroup() {
    return _card([
      _row(
        title: tr('每周从哪天开始'),
        description: tr('清单和日历按哪一天算一周的开头'),
        control: AppearanceSegmented(
          options: [tr('周一'), tr('周日')],
          value: _weekStartsOnMonday ? tr('周一') : tr('周日'),
          onChanged: (value) async {
            final monday = value == tr('周一');
            await AppPrefs.setWeekStartsOnMonday(monday);
            if (!mounted) return;
            setState(() => _weekStartsOnMonday = monday);
          },
        ),
      ),
    ]);
  }

  /// 一行开关：标题 + 一句说明 + 开关。
  Widget _switchRow({
    required String title,
    required String description,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: AppColors.inkTertiary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Switch(
          value: value,
          onChanged: (next) {
            Haptics.select();
            onChanged(next);
          },
        ),
      ],
    );
  }

  /// 没激活时：外观自定义是会员功能。
  Widget _licenseNotice() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
        border: AppColors.showCardBorder
            ? Border.all(
                color: AppColors.surfaceBorder,
                width: AppColors.cardBorderWidth,
              )
            : null,
        boxShadow: AppColors.cardShadow,
      ),
      child: Text(
        tr('已停用：外观自定义（颜色 / 圆角 / 底部栏 / 背景）、强提醒、多设备同步。'),
        style: TextStyle(
          fontSize: 12.5,
          height: 1.55,
          color: AppColors.inkSecondary,
        ),
      ),
    );
  }

  Widget _header() {
    final backSide = AppLayout.of(context).isTablet ? 44.0 : 42.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          label: tr('返回'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).maybePop(),
            child: Container(
              width: backSide,
              height: backSide,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: AppRadius.control,
              ),
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 17,
                color: AppColors.ink,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(tr('外观自定义'), style: AppText.pageTitle),
        const SizedBox(height: 3),
        Text(tr('一处调好，整个应用跟着变'), style: AppText.pageSubtitle),
      ],
    );
  }
}

/// 自定义分段控件：白色轨道，选中项是黑底白字胶囊。
class AppearanceSegmented extends StatelessWidget {
  const AppearanceSegmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.settingsSurfaceRaised,
        // 分段控件跟卡片/底栏用同一套系统圆角，不再写死 999。
        borderRadius: AppRadius.control,
      ),
      child: Row(
        children: [
          for (final option in options)
            Expanded(
              child: Semantics(
                button: true,
                selected: option == value,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Haptics.select();
                    if (option == value) return;
                    onChanged(option);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color:
                          option == value ? AppColors.ink : Colors.transparent,
                      borderRadius: AppRadius.control,
                    ),
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      // 动画默认样式是**替换**掉外层那一套的：直接给一个
                      // 只有字号字重的 TextStyle，字体会掉回系统默认，
                      // 和页面上其它文字不是一个字。合并一下才对得上。
                      style: DefaultTextStyle.of(context).style.merge(
                        TextStyle(
                          fontSize: 13.5,
                          fontWeight: option == value
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: option == value
                              ? AppColors.onInk
                              : AppColors.inkSecondary,
                        ),
                      ),
                      child: Text(
                        option,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 几档里挑一个：胶囊按钮，横向排不下就自动换行。
///
/// 为什么不用 [AppearanceSegmented]：分段控件要求所有选项**一行**塞得下，
/// 而「1 / 2 / 3 / 6 / 12 小时」五个挤在一起，窄屏上每一格都得把字省略成
/// 「12 小…」。胶囊会换行，每个选项都读得完整。
class _ChoicePills extends StatelessWidget {
  const _ChoicePills({
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final option in options)
          Semantics(
            button: true,
            selected: option == value,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Haptics.select();
                if (option == value) return;
                onChanged(option);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOut,
                padding:
                    const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                decoration: BoxDecoration(
                  color: option == value
                      ? AppColors.ink
                      : AppColors.settingsSurfaceRaised,
                  borderRadius: AppRadius.control,
                ),
                child: Text(
                  option,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: option == value
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: option == value
                        ? AppColors.onInk
                        : AppColors.inkSecondary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 一行开关：左边标题，右边一个开关。
class AppearanceSwitchRow extends StatelessWidget {
  const AppearanceSwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    // 展开内容里的开关行：和标题行同高 56、同一个左边线（内容区本身已经有
    // 16 的左内边距），不再给每一行套一张小卡片。
    return SizedBox(
      height: SettingsMetrics.rowHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14.5, color: AppColors.ink),
            ),
          ),
          Switch(
            value: value,
            onChanged: (next) {
              Haptics.select();
              onChanged(next);
            },
          ),
        ],
      ),
    );
  }
}

/// 一行颜色选择：左边是档位名，右边是八个可选色块 + 当前值。
class AppearanceColorRow extends StatelessWidget {
  const AppearanceColorRow({
    super.key,
    required this.label,
    required this.value,
    required this.onPick,
  });

  final String label;
  final Color value;
  final ValueChanged<Color> onPick;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
          for (final color in PriorityColors.palette)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onPick(color),
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: color.toARGB32() == value.toARGB32()
                        ? Border.all(color: AppColors.ink, width: 2.5)
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 小按钮：白底圆角，38 高。
class AppearanceMiniButton extends StatelessWidget {
  const AppearanceMiniButton(
      {super.key, required this.label, required this.onTap, this.busy = false});

  final String label;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.settingsSurfaceRaised,
      borderRadius: BorderRadius.circular(AppRadius.radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.radius),
        onTap: busy ? null : onTap,
        child: SizedBox(
          height: 38,
          child: Center(
            child: busy
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.inkTertiary),
                  )
                : Text(label,
                    style: TextStyle(fontSize: 13, color: AppColors.ink)),
          ),
        ),
      ),
    );
  }
}

/// 「设置背景」：折叠一块，展开后可以选图、调位置、调模糊。
///
/// 背景本身存在应用私有目录，位置与模糊存在 meta 表里——重启还在。
class BackgroundSection extends StatefulWidget {
  const BackgroundSection({super.key});

  @override
  State<BackgroundSection> createState() => _BackgroundSectionState();
}

class _BackgroundSectionState extends State<BackgroundSection> {
  bool _open = false;
  bool _busy = false;

  Future<void> _pick() async {
    setState(() => _busy = true);
    try {
      final ok = await AppBackground.instance.pickFromGallery();
      if (!mounted) return;
      if (!ok) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const BackgroundEditorPage(),
      ));
    } on Object catch (error) {
      debugPrint('pick background failed: $error');
      if (!mounted) return;
      showToast(context, tr('没能读取这张照片，换一张试试'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppBackground.instance,
      builder: (context, _) {
        final bg = AppBackground.instance;
        // 这一块也是一张**盒子**，和上下那些设置一个样。
        //
        // 以前它是裸的一行「设置背景 ⌄」文字：夹在一堆盒子中间，看着像没做完，
        // 用户也找不到「背景」在哪儿。
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadius.card,
            border: AppColors.showCardBorder
                ? Border.all(
                    color: AppColors.surfaceBorder,
                    width: AppColors.cardBorderWidth,
                  )
                : null,
            boxShadow: AppColors.cardShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _open = !_open),
                child: Row(
                  children: [
                    Text(
                      tr('背景'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (bg.enabled)
                      Text(
                        tr('已设置'),
                        style: TextStyle(
                            fontSize: 12, color: AppColors.inkTertiary),
                      ),
                    const Spacer(),
                    Icon(
                      _open
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: AppColors.inkTertiary,
                    ),
                  ],
                ),
              ),
              if (_open) ...[
                const SizedBox(height: 8),
                Text(
                  tr('选一张照片当作背景；卡片和页面会变成毛玻璃，透出这张图。'),
                  style: TextStyle(
                      fontSize: 12, height: 1.5, color: AppColors.inkTertiary),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AppearanceMiniButton(
                        label: bg.enabled ? tr('换一张') : tr('从相册选择'),
                        busy: _busy,
                        onTap: _pick,
                      ),
                    ),
                    if (bg.enabled) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppearanceMiniButton(
                          label: tr('调整位置'),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const BackgroundEditorPage(),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                if (bg.enabled) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        tr('背景模糊 {v}',
                            args: {'v': bg.blur.toStringAsFixed(0)}),
                        style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                      ),
                      Expanded(
                        child: Slider(
                          value: bg.blur,
                          min: 0,
                          max: 24,
                          divisions: 24,
                          activeColor: AppColors.ink,
                          onChanged: (value) => bg.setBlur(value),
                      ),
                    ),
                  ],
                ),
                // 第二个旋钮：卡片/弹窗有多「实」。
                // 模糊固定 8 —— 糊得一样，透出多少才是强弱。
                Row(
                  children: [
                    Text(
                      tr('小卡片不透明度 {v}%', args: {
                        'v': '${(bg.cardOpacity * 100).round()}',
                      }),
                      style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                    Expanded(
                      child: Slider(
                        value: bg.cardOpacity,
                        min: 0.20,
                        max: 0.90,
                        divisions: 14,
                        activeColor: AppColors.ink,
                        onChanged: (value) => bg.setCardOpacity(value),
                      ),
                    ),
                  ],
                ),
                Text(
                  tr('越小越透：30% 已经能看清背后的照片，90% 只透一点。'),
                  style:
                      TextStyle(fontSize: 11.5, color: AppColors.inkTertiary),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      tr('大卡片不透明度 {v}%', args: {
                        'v': '${(bg.largeOpacity * 100).round()}',
                      }),
                      style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                    Expanded(
                      child: Slider(
                        value: bg.largeOpacity,
                        min: 0.50,
                        max: 0.90,
                        divisions: 16,
                        activeColor: AppColors.ink,
                        onChanged: (value) => bg.setLargeOpacity(value),
                      ),
                    ),
                  ],
                ),
                Text(
                  tr('大卡片指弹窗、底部栏、快速添加；50% 以下字会看不清，所以不到更低。'),
                  style:
                      TextStyle(fontSize: 11.5, color: AppColors.inkTertiary),
                ),
                const SizedBox(height: 4),
                AppearanceMiniButton(
                  label: tr('移除背景'),
                  onTap: () async {
                    await bg.clear();
                    if (!mounted) return;
                    setState(() {});
                  },
                ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }
}
/// 「恢复默认」图标（Mage Icons：循环箭头）。
const String appearanceResetIcon =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="M19.75 6.75h-12a4 4 0 0 0-4 4v2m16-1v2a4 4 0 0 1-4 4h-12"/><path d="m16.75 9.75l3-3l-3-3m-10 11l-3 3l3 3"/></g></svg>';

/// 外观的「存储值」与「生效值」。
///
/// 用户在外观里选的东西（圆角、密度、底部栏、动画、优先级颜色、背景图）都
/// **照旧存进本地**，一个字节都不删。但试用到期且未激活时，界面要回到出厂默认
/// 外观：所以渲染层不能直接读 [AppPrefs] 里的存储值，而是读这里的生效值。
///
///   · 已激活 / 试用中 → 生效值 == 存储值；
///   · 未激活且试用结束 → 生效值 == 默认值，存储值原样保留；
///   · 激活之后 → 自动回到用户原来那一套，用户不需要重设。
///
/// 判定只走 [LicenseStore.policy]（和同步、强提醒同一个来源），不另起一套。
library;

import '../ui/theme.dart';
import 'app_theme_style.dart';
import 'license.dart';
import 'preferences.dart';

class AppearanceAccess {
  AppearanceAccess._();

  /// 外观自定义现在能不能用。
  static bool get allowed => LicenseStore.instance.policy.appearanceAllowed;

  // —— 出厂默认值：降级时生效的就是这一套 ——
  static const bool defaultMotionEnabled = AppPrefs.defaultMotionEnabled;
  static const bool defaultCompact = AppPrefs.defaultCompact;
  static const double defaultRadius = AppPrefs.defaultRadius;
  static const bool defaultFloatingTabBar = AppPrefs.defaultFloatingTabBar;
  static const double defaultFloatingBarRadius =
      AppPrefs.defaultFloatingBarRadius;
  static const bool defaultTapToComplete = AppPrefs.defaultTapToComplete;
  static const AppThemeStyle defaultThemeStyle = defaultAppThemeStyle;

  /// 生效值：动画。
  static bool get motionEnabled =>
      allowed ? AppPrefs.motionEnabled : defaultMotionEnabled;

  /// 生效值：信息密度（紧凑模式）。
  static bool get compact => allowed ? AppPrefs.compact : defaultCompact;

  /// 生效值：圆角。渲染层真正读的是 [AppRadius.base]；这里是它的来源。
  static double get radius => allowed ? AppPrefs.radius : defaultRadius;

  /// 生效值：底部栏样式。
  static bool get floatingTabBar =>
      allowed ? AppPrefs.floatingTabBar : defaultFloatingTabBar;

  /// 生效值：悬浮底部栏圆角。
  static double get floatingBarRadius =>
      allowed ? AppPrefs.floatingBarRadius : defaultFloatingBarRadius;

  /// 生效值：点击任务卡完成。
  static bool get tapToComplete =>
      allowed ? AppPrefs.tapToComplete : defaultTapToComplete;

  /// 生效值：整体视觉风格（默认 / 复古 / 纸张 / 简洁）。
  ///
  /// 试用到期后回到出厂默认「默认」主题，用户选的那一套原样留在本地，
  /// 激活以后自动恢复。
  static AppThemeStyle get themeStyle =>
      allowed ? AppThemeStylePreference.selected : defaultThemeStyle;

  /// 把生效值写进渲染层读的全局变量。
  ///
  /// 启动读完偏好之后、授权状态变化（激活 / 退出）之后各调用一次。
  /// 它会处理四件事：圆角（[AppRadius.base]）、优先级颜色、整体风格
  /// （[AppColors.applyThemeStyle] + [appThemeStyle]）、以及通知界面重建
  /// （[appRadius] / [appThemeStyle] 变了会重建整棵树）。
  static void apply() {
    final active = allowed;
    AppRadius.base = active ? AppPrefs.radius : defaultRadius;
    if (appRadius.value != AppRadius.base) {
      appRadius.value = AppRadius.base;
    }
    PriorityColors.apply(customEnabled: active);
    final style = active ? AppThemeStylePreference.selected : defaultThemeStyle;
    AppColors.applyThemeStyle(style);
    if (appThemeStyle.value != style) {
      appThemeStyle.value = style;
    }
  }
}

import 'package:android_intent_plus/android_intent.dart';
import '../../l10n/app_locale.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 后台保活与通知权限的中文使用手册。
///
/// 这里只有文案和两个系统设置入口，真正的开关必须由用户在系统设置里打开。
/// 界面按 [steps] 的插入顺序渲染即可（Dart 的 Map 字面量保持插入顺序）。
class BackgroundGuide {
  BackgroundGuide._();

  /// 与 `android/app/build.gradle.kts` 里的 `applicationId` 保持一致。
  static const String androidPackage = 'app.remindsync';

  /// 五步设置手册：key 是序号，value 是中文说明。
  static Map<String, String> get steps => <String, String>{
    '1': tr('允许通知：打开系统设置 → 应用 → RemindSync → 通知，开启「允许通知」。'),
    '2': tr('允许「闹钟和提醒」：系统设置 → 应用 → RemindSync → 特殊应用权限 → 闹钟和提醒，选择「允许」。Android 12 以下没有这一项，可以跳过。'),
    '3': tr('关闭电池优化：系统设置 → 应用 → RemindSync → 电池，选择「不受限制」；或在「电池优化」列表里把 RemindSync 设为「不优化」。'),
    '4': tr('厂商自启动：小米、OPPO、vivo、华为、荣耀还需在「自启动管理」或「应用启动管理」里允许 RemindSync 自启动、关联启动和后台运行；OPPO / 一加请在「后台冻结」里放行。'),
    '5': tr('验证：回到应用点「测试提醒」→ 按 Home 回桌面 → 锁屏 → 等 1 分钟。通知到达即表示配置成功；没到请重复第 1–4 步，并确认「闹钟和提醒」已经允许。'),
  };

  static bool get _isAndroid =>
      defaultTargetPlatform == TargetPlatform.android;

  /// 打开本应用在系统设置里的详情页（通知、权限、电池等入口都在里面）。
  static Future<void> openAppSettings() async {
    if (!_isAndroid) {
      return;
    }
    try {
      await const AndroidIntent(
        action: 'android.settings.APPLICATION_DETAILS_SETTINGS',
        data: 'package:$androidPackage',
      ).launch();
    } on PlatformException catch (error) {
      debugPrint(tr('打开应用设置失败: $error'));
    } on MissingPluginException {
      // 没有 Android 插件（例如测试环境）时静默忽略。
    }
  }

  /// 打开系统的电池优化列表；个别机型没有这个页面时回退到应用详情页。
  static Future<void> openBatteryOptimizationSettings() async {
    if (!_isAndroid) {
      return;
    }
    try {
      await const AndroidIntent(
        action: 'android.settings.IGNORE_BATTERY_OPTIMIZATION_SETTINGS',
      ).launch();
    } on PlatformException catch (error) {
      debugPrint(tr('打开电池优化设置失败，回退到应用详情页: $error'));
      await openAppSettings();
    } on MissingPluginException {
      // 忽略：没有插件时设置页本来也打不开。
    }
  }
}

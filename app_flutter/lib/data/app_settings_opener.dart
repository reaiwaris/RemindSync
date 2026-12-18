import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 打开「本应用在系统设置里的那一页」——原生通道只存在于手机上。

/// 打开「本应用在系统设置里的那一页」。
///
/// Android 侧用 `Intent` 直接跳到通知设置、闹钟设置这些**具体子页**
/// （见 `reminder_service.dart`）。iOS 不允许应用跳到系统的任意子页，
/// 只能跳到自己的设置页（`UIApplication.openSettingsURLString`），
/// 用户在那里能看到本应用的全部权限开关。
///
/// 原生侧在 `ios/Runner/RemindSyncChannels.swift` 里注册这条通道；
/// 没有原生侧时（测试 / 桌面）当作「没打开」，不抛异常。
class AppSettingsOpener {
  AppSettingsOpener._();

  /// 与 Swift 侧 `RemindSyncChannels` 里的 channel 名逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/settings');

  /// 跳到本应用的系统设置页。成功返回 true。
  static Future<bool> openAppSettings() async {
    if (kIsWeb) return false;
    try {
      return await channel.invokeMethod<bool>('openAppSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('open app settings failed: $error');
      return false;
    }
  }
}

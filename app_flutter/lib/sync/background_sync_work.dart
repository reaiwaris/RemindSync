import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 后台同步在原生侧的那条通道（`app.remindsync/syncwork`）。
///
/// 同一个通道名有两个使用者，但**不会同时存在**：
///
///  * 前台引擎：`MainActivity` 监听 [setEnabledMethod] / `isEnabled`，按用户的
///    开关排程或撤销 WorkManager 的周期任务；
///  * 后台 headless 引擎：`SyncCheckWorker` 监听 `finished`，等 Dart 报回这一轮
///    的结果（见 `background_sync_main.dart`）。
class BackgroundSyncWork {
  BackgroundSyncWork._();

  /// 与 Kotlin 侧 `SyncCheckWorker.CHANNEL` 逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/syncwork');

  /// 把开关交给原生：true = 排上 15 分钟的周期任务，false = 撤销。
  static const String setEnabledMethod = 'setEnabled';

  /// Dart 报回这一轮结果时用的方法名（只有后台引擎里才有监听者）。
  static const String finishedMethod = 'finished';

  /// 把「后台及时同步」开关写到原生侧并立刻生效。
  ///
  /// 失败不抛：这个通道在测试 / 桌面环境里不存在，不能因为排不了后台任务就
  /// 让应用启动不起来。真正的开关值仍然以 Dart 这边的偏好为准。
  static Future<void> setEnabled(bool enabled) async {
    try {
      await channel.invokeMethod<bool>(
        setEnabledMethod,
        <String, Object?>{'enabled': enabled},
      );
    } on Object catch (error) {
      debugPrint('background sync scheduling unavailable: $error');
    }
  }
}

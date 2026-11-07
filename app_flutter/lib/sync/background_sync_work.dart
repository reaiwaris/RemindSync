import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 后台同步在原生侧的那条通道（`app.remindsync/syncwork`）。
///
/// **当前没有接线**：Kotlin 侧既没有 `SyncCheckWorker`，也没有监听这个通道的
/// 代码（`MainActivity` 里没有它），所以 `setEnabled` 只会走到「插件不存在 →
/// 忽略」。保留这个类是因为它写清了以后要做的那条路。
///
/// 这意味着「8 分钟检查」目前**只跑在应用进程的 Dart 计时器里**：
///
///  * 应用在前台 / 刚切到后台、设备还醒着时，计时器会正常触发；
///  * 锁屏进入 Doze / CPU 挂起之后，计时器根本不会被调度——进程还在，但没在
///    跑。自启动、后台不限制这些权限只保证「进程不被杀」，不保证「CPU 不被
///    挂起」。这就是「另一台改了数据，这台半小时都没同步」里最难缠的那一半。
///
/// 现在的缓解：上次检查时间落盘，回到前台发现「距上次检查已经超过一个间隔」
/// 就立刻补查一次（见 `SyncScheduler.enterForeground`）——用户一解锁，最多一个
/// `GET manifest.bin` 就知道有没有变化。真正的 8 分钟后台节奏要靠这个通道：
/// AlarmManager / WorkManager 醒来 → 拉起 headless FlutterEngine → 跑同一个
/// `SyncEngine`。
///
/// 同一个通道名有两个使用者，但**不会同时存在**：
///
///  * 前台引擎：`MainActivity` 监听 [setEnabledMethod] / `isEnabled`，按用户的
///    开关排程或撤销 WorkManager 的周期任务（未实现）；
///  * 后台 headless 引擎：`SyncCheckWorker` 监听 `finished`，等 Dart 报回这一轮
///    的结果（未实现，见 `background_sync_main.dart`——这个文件同样不存在）。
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

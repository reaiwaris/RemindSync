import 'package:flutter/widgets.dart';

import 'data/license.dart';
import 'data/preferences.dart';
import 'data/task_store.dart';
import 'sync/background_sync_work.dart';
import 'sync/manifest_mark.dart';
import 'sync/sync_controller.dart';
import 'sync/sync_settings.dart';

/// 后台一轮检查的结果，Dart 与 Kotlin **逐字**共用。
///
/// 反方向也有一份：`SyncCheckWorker.kt` 里的 `STATUS_*` 常量。改任何一边都要
/// 同时改另一边，`test/background_sync_test.dart` 会逐条比对。
abstract final class BackgroundSyncStatus {
  BackgroundSyncStatus._();

  /// 用户把「后台及时同步」关掉了：什么都没做。
  static const String disabled = 'disabled';

  /// 没配置同步、没激活、或者还不知道同步目录：这一轮跳过。
  static const String skipped = 'skipped';

  /// 网盘索引和本地基线一样：只发了一个请求，没有跑完整同步。
  static const String unchanged = 'unchanged';

  /// 索引变了，完整同步跑成功了。
  static const String synced = 'synced';

  /// 网盘限流冷却中（503 / 429）：这一轮结束，不要重试。
  static const String throttled = 'throttled';

  /// 网络 / 网盘暂时不可达：交给 WorkManager 稍后重试。
  static const String network = 'network';

  /// 其它失败（打不开数据库、网盘明确拒绝等）：这一轮结束。
  static const String failed = 'failed';

  /// 全部状态，测试用它和 Kotlin 侧比对覆盖是否一致。
  static const List<String> all = <String>[
    disabled,
    skipped,
    unchanged,
    synced,
    throttled,
    network,
    failed,
  ];
}

/// 后台及时同步的执行体，由 root library 里的 [backgroundSyncMain] 调用。
///
/// ## 它做什么
///
/// 1. 打开任务库，并把偏好后端切到数据库（和正常启动同一套存储）；
/// 2. 读「后台及时同步」开关，关着就直接结束——不碰网络；
/// 3. 读授权；没有同步资格就结束；
/// 4. 读同步配置，**只发一个** `GET manifest.bin`，和上次成功同步记下的指纹
///    比一比（[SyncController.probeManifest]）；
/// 5. 指纹一样 → 结束；不一样 → 复用正常同步那条路径（[SyncController.sync]）
///    跑一轮完整同步，成功后把新的指纹写回本地，供下一轮比较。
///
/// ## 它刻意不做什么
///
/// 不建任何界面、不初始化通知、不启动首页：这是一个 headless 引擎，执行完
/// `SyncCheckWorker` 就会把它销毁。结果通过 [BackgroundSyncWork.channel] 的
/// `finished` 方法报回原生，由原生决定 `Result.success()` / `Result.retry()`。
Future<void> runBackgroundSync() async {
  // 通道、sqflite、shared_preferences 都要求 binding 先初始化。
  WidgetsFlutterBinding.ensureInitialized();
  var status = BackgroundSyncStatus.failed;
  try {
    status = await _checkOnce();
  } on Object catch (error) {
    debugPrint('background sync failed: $error');
    status = BackgroundSyncStatus.failed;
  }
  try {
    await BackgroundSyncWork.channel.invokeMethod<void>(
      BackgroundSyncWork.finishedMethod,
      <String, Object?>{'status': status},
    );
  } on Object catch (error) {
    // 原生那边可能已经超时并把引擎销毁了：报不回去也没关系。
    debugPrint('background sync could not report its result: $error');
  }
}

Future<String> _checkOnce() async {
  final TaskStore store;
  try {
    store = await TaskStore.open().timeout(const Duration(seconds: 20));
  } on Object catch (error) {
    debugPrint('background sync could not open the task store: $error');
    return BackgroundSyncStatus.failed;
  }

  // 正常启动时 `BootScreen` 会做这一步；后台进程没走过启动流程，这里补上。
  // 否则读「及时同步」等偏好会落到 shared_preferences（某些 ROM 上不可用）。
  PrefsBackend.useDatabase(
    read: store.getMetaString,
    write: store.setMetaString,
  );

  // 开关关掉 = 用户不要后台检查。原生那边通常已经撤掉了周期任务，这一轮可能是
  // 撤销之前就排进去的，所以这里再挡一次，一个请求都不发。
  final timelyOff = (await PrefsBackend.read('timely_sync')) == '0';
  if (timelyOff) return BackgroundSyncStatus.disabled;

  // 同步是会员功能：授权还没读出来 / 试用到期，就不碰网盘。
  await LicenseStore.instance.load();
  if (!syncAllowed) return BackgroundSyncStatus.skipped;

  final settingsStore = await SyncSettingsStore.open();
  var settings = await settingsStore.load();
  if (!settings.canSync) return BackgroundSyncStatus.skipped;
  if (settings.deviceId.isEmpty) {
    // 正常启动时 HomeShell 会补一个；后台先跑起来的话也要补，否则每轮同步都会
    // 用一个新的设备 id，合并规则会把它当成一台新设备。
    settings = settings.copyWith(deviceId: SyncSettings.newDeviceId());
    await settingsStore.save(settings);
  }

  final controller = SyncController(store: store, deviceId: settings.deviceId);
  final probe = await controller.probeManifest(
    settings,
    baseline: await _readBaseline(store),
  );

  switch (probe) {
    case ManifestProbeKind.skipped:
      return BackgroundSyncStatus.skipped;
    case ManifestProbeKind.missing:
    case ManifestProbeKind.unchanged:
      return BackgroundSyncStatus.unchanged;
    case ManifestProbeKind.throttled:
      return BackgroundSyncStatus.throttled;
    case ManifestProbeKind.unreachable:
      return BackgroundSyncStatus.network;
    case ManifestProbeKind.rejected:
      return BackgroundSyncStatus.failed;
    case ManifestProbeKind.changed:
      break;
  }

  final outcome = await controller.sync(settings);
  if (!outcome.ok) {
    // 限流时 controller 自己进了冷却：告诉原生「别重试」。
    if (controller.coolingDown) return BackgroundSyncStatus.throttled;
    return BackgroundSyncStatus.failed;
  }

  // 记下这一轮写下去的 manifest 指纹和成功时间：指纹是下一轮「没变就不同步」
  // 的基线，时间让界面（和回前台的补同步门槛）知道后台真的同步过。
  final mark = controller.lastManifestMark;
  if (mark != null) {
    await store.writeState(manifestMarkStateKey, mark.digest);
  }
  await store.writeState('lastSyncAt', DateTime.now().toIso8601String());
  // 同步目录是这一轮自己找出来的（设置里留空 → 先找 remindsync）：写回去，
  // 下一轮后台检查就不用再猜目录，也才能只发那一个 manifest 请求。
  final resolved = controller.resolvedRoot;
  if (resolved.isNotEmpty && resolved != settings.root) {
    try {
      await settingsStore.save(settings.copyWith(root: resolved));
    } on Object catch (error) {
      debugPrint('background sync could not save the sync folder: $error');
    }
  }
  return BackgroundSyncStatus.synced;
}

/// 读上一轮成功同步留下的 manifest 指纹；没有就返回 null（下一轮会当成「变了」）。
Future<ManifestMark?> _readBaseline(TaskStore store) async {
  try {
    final digest = await store.readState(manifestMarkStateKey);
    if (digest == null || digest.isEmpty) return null;
    return ManifestMark(digest);
  } on Object catch (error) {
    debugPrint('background sync could not read the manifest baseline: $error');
    return null;
  }
}

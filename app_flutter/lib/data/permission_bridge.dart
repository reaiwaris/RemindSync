import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 十三项系统权限在原生侧的读写（MethodChannel `app.remindsync/permissions`）。
///
/// **状态判断全部交给 Kotlin**，Dart 侧「只负责展示」：
///
///  * 通知 —— `NotificationManager.areNotificationsEnabled()`；
///  * 精确闹钟 —— `AlarmManager.canScheduleExactAlarms()`（Android 12+）;
///  * 发送全屏通知 —— `NotificationManager.canUseFullScreenIntent()`（Android 14+）；
///  * 锁屏显示 —— 强提醒渠道的 `lockscreenVisibility`（系统里叫「锁屏通知」）；
///  * 任务提醒 / 强提醒 —— 这两条通知分类有没有被用户在系统里整个关掉
///    （关掉之后渠道的重要度变成 `IMPORTANCE_NONE`，通知一条也发不出去）；
///  * 悬浮窗 —— `Settings.canDrawOverlays()`（系统里叫「显示在其他应用上层」）；
///  * 后台弹出界面 —— MIUI / ColorOS 在「应用权限管理」里单独给的一档，和悬浮窗
///    不是一回事：悬浮窗是盖在别的应用上面，后台弹出界面是应用切到后台时还能
///    不能弹窗。各家都没有公开接口，查不到；
///  * 忽略电池优化 —— `PowerManager.isIgnoringBatteryOptimizations()`；
///  * 完全后台行为 —— 部分 ROM 才有这一档（应用 → 电池 → 无限制）。系统里
///    只有「是否在电池优化白名单」这一个可读状态：在白名单 = true（没有任何
///    ROM 会再限制它），不在白名单 = 查不到，返回 null 写「需手动确认」；
///  * 后台锁定 —— 任务列表里下拉锁定，纯桌面手势，没有任何接口可读，null；
///  * 无障碍服务 —— `AccessibilityManager.getEnabledAccessibilityServiceList`
///    里有没有本应用的服务；
///  * 自启动 —— 各 ROM 没有统一接口，查不到，原生返回 null，界面写「需手动确认」。
///
/// 以前这些状态是「写死的 true」：用户明明关掉了通知，设置页还显示「已允许」。
/// 现在每一项都实时问系统，从系统页回来再问一次。
class PermissionBridge {
  PermissionBridge._();

  /// 与 Kotlin 侧 `AppPermissions.CHANNEL` 逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/permissions');

  /// 十个 id，和 Kotlin 侧 `when (key)` 的字符串逐字一致。
  static const String notifications = 'notifications';
  static const String exactAlarm = 'exactAlarm';
  static const String fullScreen = 'fullScreenIntent';

  /// 锁屏显示：系统里叫「锁屏通知」，是通知渠道上的一个开关。
  static const String lockScreen = 'lockScreen';
  static const String overlay = 'overlay';

  /// 后台弹出界面：MIUI / ColorOS 在「应用权限管理」里单独给的一档。
  ///
  /// 和 [overlay]（悬浮窗）不是一回事：悬浮窗是盖在别的应用上面，后台弹出界面
  /// 是应用切到后台时还能不能弹窗。查不到开没开，只能跳过去让用户自己看。
  static const String backgroundPopup = 'backgroundPopup';
  static const String battery = 'battery';
  static const String backgroundUnrestricted = 'backgroundUnrestricted';
  static const String backgroundLock = 'backgroundLock';
  static const String accessibility = 'accessibility';
  static const String autostart = 'autostart';

  /// 任务提醒那条通知分类的系统设置页。
  ///
  /// 这一条跳的是**渠道级**的设置页：铃声、锁屏通知、重要度都在那一页上，
  /// 用户改完就回来了，不用自己在通知总页里一条一条找。
  static const String reminderChannel = 'reminderChannel';

  /// 强提醒那条通知分类的系统设置页。
  static const String strongChannel = 'strongChannel';

  /// 权限的显示顺序：影响「提醒能不能真的响」的排前面，
  /// 「复制后能不能识别」那一项（无障碍）排在后面。
  static const List<String> all = <String>[
    notifications,
    exactAlarm,
    fullScreen,
    lockScreen,
    reminderChannel,
    strongChannel,
    overlay,
    backgroundPopup,
    battery,
    backgroundUnrestricted,
    backgroundLock,
    accessibility,
    autostart,
  ];

  /// 问一遍十一项权限的当前状态。
  ///
  /// 返回值的语义：`true` = 已开启，`false` = 没开，`null` = 这一项查不到
  /// （后台弹出界面、完全后台行为、后台锁定、自启动）。
  static Future<Map<String, bool?>> statuses() async =>
      (await snapshot()).statuses;

  /// 问一遍状态，并且**明确告诉调用方「有没有问成功」**。
  ///
  /// 以前失败和「所有项都查不到」长得一模一样：页面把 `未开启`/`需手动确认`
  /// 照常画出来，用户看到的是错误信息；更糟的是，这里只兜住了
  /// `MissingPluginException` / `PlatformException` 两种，原生通道如果抛
  /// 任何别的东西（解码失败、ROM 上某个系统 API 抛异常），`initState` 里
  /// 那个没人接的 Future 就会变成一个未捕获异常。
  ///
  /// 现在：任何异常都收口成 [PermissionSnapshot.failed] = true，页面据此
  /// 显示「无法读取」，不猜任何一项的状态。
  static Future<PermissionSnapshot> snapshot() async {
    // Web：没有原生的权限清单；页面入口本身不显示。
    if (kIsWeb) {
      return const PermissionSnapshot(statuses: <String, bool?>{}, failed: true);
    }
    try {
      final raw = await channel.invokeMethod<Map<Object?, Object?>>('statuses');
      if (raw == null) {
        return const PermissionSnapshot(statuses: <String, bool?>{}, failed: false);
      }
      return PermissionSnapshot(
        statuses: <String, bool?>{
          for (final entry in raw.entries)
            if (entry.key is String)
              entry.key as String:
                  entry.value is bool ? entry.value as bool : null,
        },
        failed: false,
      );
    } on Object catch (error) {
      // 没有原生侧（测试 / 桌面）、原生返回错误、或者任何解码异常：
      // 都当作「读不到」，界面写「无法读取」，绝不崩。
      debugPrint('permission statuses unavailable: $error');
      return const PermissionSnapshot(statuses: <String, bool?>{}, failed: true);
    }
  }

  /// 打开某一项对应的系统设置页。
  ///
  /// 返回 false 表示这一页没打开（或者这一项根本没有统一的页面，例如自启动、
  /// 后台锁定），调用方要给一句 toast 兜底——点了没反应比跳不过去更让人困惑。
  static Future<bool> open(String key) async {
    if (kIsWeb) return false;
    try {
      return await channel.invokeMethod<bool>('open', key) ?? false;
    } on Object catch (error) {
      // 打不开系统页不是致命错误：返回 false，界面给一句 toast 兜底。
      debugPrint('open permission settings failed: $error');
      return false;
    }
  }
}

/// 一次权限状态查询的结果。
///
/// [statuses] 为空 **且** [failed] 为 true 时，页面要写「无法读取」，而不是
/// 把每一项都画成「未开启」——那是在替系统猜答案。
class PermissionSnapshot {
  const PermissionSnapshot({required this.statuses, required this.failed});

  final Map<String, bool?> statuses;

  /// 通道不可用 / 原生抛异常 / 返回了解码不了的数据。
  final bool failed;

  /// 查到了至少一项，或者确认「一项都查不到但通道是通的」。
  bool get usable => !failed;
}

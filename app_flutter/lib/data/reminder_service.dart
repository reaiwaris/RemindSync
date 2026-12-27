import 'dart:convert';

import 'app_settings_opener.dart';
import 'license.dart';
import 'preferences.dart';
import 'package:android_intent_plus/android_intent.dart';
import '../l10n/app_locale.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    as fln;
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../model/task.dart';
import 'priority_color.dart';

/// 系统通知与精确闹钟。
///
/// ## 精确闹钟（重要）
///
/// 排程使用 [fln.AndroidScheduleMode.exactAllowWhileIdle]。在 Android 12 及以上，
/// 这要求用户在系统设置里允许「闹钟和提醒」：
///
/// 设置 → 应用 → RemindSync → 特殊应用权限 → 闹钟和提醒 → 允许。
///
/// 没有这个授权时，系统会把精确闹钟降级成非精确闹钟，通知可能延后很久，
/// 所以应用被杀掉后能否准时收到，取决于这一项。可以先用 [canScheduleExact]
/// 查询，再用 [openExactAlarmSettings] 跳到授权页；本类在拿不到授权时也会
/// 自动退回 [fln.AndroidScheduleMode.inexactAllowWhileIdle]，尽量保证至少能收到。
///
/// ## Android 工程接线（本项目由宿主统一修改，本文件不碰已有清单）
///
/// 在 `android/app/src/main/AndroidManifest.xml` 的 `<manifest>` 内加入：
///
/// ```xml
/// <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>
/// <uses-permission android:name="android.permission.SCHEDULE_EXACT_ALARM"/>
/// ```
///
/// 在 `<application>` 内加入插件要求的两个 receiver（设备重启后能重新排程）：
///
/// ```xml
/// <receiver android:exported="false"
///     android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver"/>
/// <receiver android:exported="false"
///     android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver">
///     <intent-filter>
///         <action android:name="android.intent.action.BOOT_COMPLETED"/>
///         <action android:name="android.intent.action.MY_PACKAGE_REPLACED"/>
///         <action android:name="android.intent.action.QUICKBOOT_POWERON"/>
///         <action android:name="com.htc.intent.action.QUICKBOOT_POWERON"/>
///     </intent-filter>
/// </receiver>
/// ```
///
/// 插件 18.x 还要求 Android 工程开启 core library desugaring，否则构建会失败：
///
/// ```kotlin
/// compileOptions {
///     isCoreLibraryDesugaringEnabled = true
/// }
/// dependencies {
///     coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
/// }
/// ```
class ReminderService {
  ReminderService._();

  /// 通知渠道 id。
  static const String channelId = 'reminders';

  /// 通知渠道名。
  static String get channelName => tr('任务提醒');

  /// 通知渠道说明。
  static String get channelDescription => tr('任务到期与提醒通知');

  /// 第二个通知渠道 id：与应用本身有关、但不紧急的通知。
  static const String otherChannelId = 'reminders_other';

  /// 第二个通知渠道名。
  static String get otherChannelName => tr('其他通知');

  /// 第二个通知渠道说明。
  static String get otherChannelDescription => tr('同步结果与应用提示');

  /// 强提醒的通知渠道 id。
  ///
  /// 强提醒用全屏方式弹出：锁屏或者应用在后台时，会直接亮屏提醒，而不是只在
  /// 通知栏里躺一条。单独一个渠道，用户可以在系统设置里把强提醒单独关掉，
  /// 普通的提醒照旧。
  static const String strongChannelId = 'reminders_strong';

  /// 强提醒的通知渠道名。
  static String get strongChannelName => tr('强提醒');

  /// 强提醒的通知渠道说明。
  static String get strongChannelDescription => tr('到点全屏亮屏的强提醒');

  /// 应用在系统通知设置里会列出的分类。
  ///
  /// 系统设置页按渠道列出这些分类，所以这里同时也是界面里展示给用户看的清单。
  static List<({String id, String name, String description})> get channels => [
        (
          id: channelId,
          name: channelName,
          description: channelDescription,
        ),
        (
          id: otherChannelId,
          name: otherChannelName,
          description: otherChannelDescription,
        ),
      ];

  /// 与 `android/app/build.gradle.kts` 里的 `applicationId` 保持一致。
  static const String androidPackage = 'app.remindsync';

  /// 「测试提醒」固定使用的通知 id。
  static const int testNotificationId = 900001;

  /// 「立即发一条」使用的通知 id。
  static const int confirmationNotificationId = 900002;

  /// 「测试提醒」延迟多久触发。
  static const Duration testDelay = Duration(seconds: 60);

  /// 默认的提前量（分钟）。
  ///
  /// 任务可以设多个提醒，每一个提前量排一条通知；老任务（只有个数、没有
  /// 具体的提前量）按提前 5 分钟处理。
  static const int defaultReminderLeadMinutes = 5;

  /// 一条任务最多能排多少条提醒（决定取消时要多取消几个 id）。
  static const int maxReminders = 8;

  /// 任务实际要排的提醒提前量。
  ///
  /// [TaskItem.reminderCount] 为 0 表示用户明确不要提醒，这时一条都不排。
  static List<int> reminderOffsetsFor(TaskItem task) {
    if (task.reminderCount == 0) {
      return const <int>[];
    }
    if (task.reminderOffsets.isEmpty) {
      return <int>[AppPrefs.defaultReminderMinutes];
    }
    return task.reminderOffsets;
  }

  static final fln.FlutterLocalNotificationsPlugin _plugin =
      fln.FlutterLocalNotificationsPlugin();

  static Future<void>? _initializing;
  static bool _initialized = false;

  /// 通知插件是否真的可用。不可用时所有通知相关的调用都安静地失败。
  static bool _pluginReady = false;

  /// 用户点了某条提醒（或强提醒自动全屏）时回调，参数是任务 id。
  /// 由应用启动时设置，用来跳转到全屏提醒页。
  static void Function(String taskId)? onReminderOpened;

  /// 冷启动时被通知唤起的情况：启动后立刻取一次。
  static Future<String?> launchPayload() async {
    if (!_isAndroid) return null;
    try {
      await initialize();
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details == null || !details.didNotificationLaunchApp) return null;
      final payload = details.notificationResponse?.payload;
      if (payload == null || payload.isEmpty || payload == 'test') return null;
      return payload;
    } catch (_) {
      return null;
    }
  }

  /// Web 上 `defaultTargetPlatform` 跟着宿主系统走（Android Chrome 会报 Android），
  /// 所以必须显式排除：浏览器里没有任何原生通知通道。
  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// iOS 端：通知权限问 `UNUserNotificationCenter`，强提醒没有等价物。
  static bool get _isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Android 端的具体实现。
  ///
  /// 插件不可用时（单元测试、没有注册插件的平台）返回 null 而不是抛异常：
  /// 通知只是锦上添花，不该把整个应用带崩。
  static fln.AndroidFlutterLocalNotificationsPlugin? get _android {
    try {
      return _plugin.resolvePlatformSpecificImplementation<
          fln.AndroidFlutterLocalNotificationsPlugin>();
    } catch (_) {
      // 插件没有注册时（单元测试、没有插件的平台）拿不到实现。
      return null;
    }
  }

  /// 普通提醒的细节：最高优先级。
  ///
  /// 普通提醒只走通知栏（重要度 max，会亮横幅、响铃、震动），**不弹全屏**：
  /// 全屏是强提醒的专属行为，走了原生那条独立页面。
  static fln.NotificationDetails get _notificationDetails =>
      fln.NotificationDetails(
        android: fln.AndroidNotificationDetails(
          channelId,
          channelName,
          channelDescription: channelDescription,
          importance: fln.Importance.max,
          priority: fln.Priority.max,
          playSound: true,
          enableVibration: true,
          // 锁屏上也把内容显示出来：任务名就是提醒本身，藏起来等于没提醒。
          visibility: fln.NotificationVisibility.public,
          category: fln.AndroidNotificationCategory.alarm,
          // 普通提醒**不**弹全屏：以前这里跟着全屏许可走，于是设了普通提醒
          // 也会亮屏盖住整个屏幕。全屏是强提醒的专属行为。
          fullScreenIntent: false, // 强提醒走原生闹钟，不走这条
          showWhen: true,
          // 单行：不要 InboxStyle / 多行展开，正文就是标题下面那一行时间。
          onlyAlertOnce: false,
        ),
        iOS: fln.DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          presentBanner: true,
          presentList: true,
        ),
      );

  /// 「其他通知」渠道的细节：安静一些，不出声不震动。
  static fln.NotificationDetails get _otherNotificationDetails =>
      fln.NotificationDetails(
        android: fln.AndroidNotificationDetails(
          otherChannelId,
          otherChannelName,
          channelDescription: otherChannelDescription,
          importance: fln.Importance.defaultImportance,
          priority: fln.Priority.defaultPriority,
          playSound: false,
          enableVibration: false,
        ),
        iOS: fln.DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: false,
          presentSound: false,
          presentBanner: true,
          presentList: true,
        ),
      );

  /// 强提醒的细节。
  ///
  /// 强提醒的**全屏**不走这里：`fullScreenIntent: true` 的全屏意图由插件生成、
  /// 指向 MainActivity，会把整个应用盖到锁屏上（任务列表都能看见）。现在全屏
  /// 由原生那条独立的 [StrongReminderFlutterActivity] 负责（见 `StrongAlarm.kt`），
  /// 它跑的是应用原本那个提醒页；这里只保留一条锁屏可见、最高优先级、
  /// category=alarm 的通知本体。
  static fln.NotificationDetails get _strongNotificationDetails =>
      fln.NotificationDetails(
        android: fln.AndroidNotificationDetails(
          strongChannelId,
          strongChannelName,
          channelDescription: strongChannelDescription,
          importance: fln.Importance.max,
          priority: fln.Priority.max,
          playSound: true,
          enableVibration: true,
          category: fln.AndroidNotificationCategory.alarm,
          visibility: fln.NotificationVisibility.public,
          // 全屏交给原生的 StrongReminderFlutterActivity；这里一旦设 true，锁屏上
          // 被拉起的就可能是整个应用，而不是只有提醒页。
          fullScreenIntent: false,
        ),
        iOS: fln.DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          presentBanner: true,
          presentList: true,
          interruptionLevel: fln.InterruptionLevel.timeSensitive,
        ),
      );

  /// 这条强提醒实际要不要按「强提醒」发。
  ///
  /// 试用到期且未激活时返回 false：提醒**照常响**，只是退回普通系统通知
  /// （不亮屏、不弹全屏），不能静默不响。参数是任务上存的值；任务本身不会
  /// 被改，激活之后同一条任务又恢复成强提醒。
  static bool strongEnabledFor(bool strongRequested) =>
      strongRequested && strongReminderAllowed;

  /// 某条提醒实际该用的通知细节。
  ///
  /// 界面和排程都从这里取，别直接拿 `_strongNotificationDetails`——
  /// 否则「界面上写着强提醒、实际按普通通知发」这种不一致会再次出现。
  static fln.NotificationDetails detailsFor({required bool strong}) =>
      strongEnabledFor(strong)
          ? _strongNotificationDetails
          : _notificationDetails;

  /// 初始化插件、时区数据并创建通知渠道。重复调用是安全的。
  static Future<void> initialize() async {
    // Web 上没有 flutter_local_notifications 的实现：初始化、建渠道、排程
    // 全部跳过，一次平台通道都不碰。
    if (kIsWeb) {
      _initialized = true;
      _pluginReady = false;
      return;
    }
    if (_initialized) {
      return;
    }

    final pending = _initializing;
    if (pending != null) {
      await pending;
      return;
    }

    final future = _doInitialize();
    _initializing = future;
    try {
      await future;
      _initialized = true;
    } finally {
      _initializing = null;
    }
  }

  static Future<void> _doInitialize() async {
    // 只加载一次时区数据。tz.local 默认可能是 UTC，但下面所有排程都用
    // TZDateTime.from(DateTime) 保留绝对时刻，因此到点时间仍然正确。
    tz_data.initializeTimeZones();

    const settings = fln.InitializationSettings(
      android: fln.AndroidInitializationSettings('ic_stat_reminder'),
      iOS: fln.DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    );

    bool ready = false;
    try {
      ready = await _plugin.initialize(
            settings,
            // 点通知（包括强提醒的全屏意图）时把任务 id 交给应用，
            // 应用据此打开全屏提醒页。
            onDidReceiveNotificationResponse: (response) {
              final payload = response.payload;
              if (payload == null || payload.isEmpty || payload == 'test') {
                return;
              }
              onReminderOpened?.call(payload);
            },
          ) ??
          false;
    } on PlatformException catch (error) {
      debugPrint(tr('系统通知初始化失败:{msg}', args: {'msg': '$error'}));
    } catch (error) {
      // 插件没有注册、平台不支持等情况：通知这一块整体停用，其余功能照常。
      debugPrint(tr('系统通知插件不可用:{msg}', args: {'msg': '$error'}));
    }

    if (!ready) {
      // 插件不可用就整体停用通知这一块，其余功能照常，不反复重试。
      _pluginReady = false;
      return;
    }
    _pluginReady = true;

    if (_isAndroid) {
      await _createChannels();
    }
  }

  /// 把通知渠道登记到系统里。
  ///
  /// 渠道是系统设置页里「通知分类」的来源：没有登记过的渠道，系统只会显示
  /// 「此应用未发布任何通知」。登记一次之后不能改名字和重要度，所以这里在
  /// 启动、申请权限和发通知之前都会调用一次——系统会忽略重复的登记。
  /// 语言变了之后重建通知通道：系统里显示的通道名就是这一次传进去的名字。
  ///
  /// Android 允许用同一个 id 更新名称与描述（其它属性不生效，但名字会更新），
  /// 所以切换语言后调用一次就能让设置里的分类名跟着变。
  static Future<void> refreshChannels() async {
    if (!_isAndroid) return;
    try {
      await _createChannels();
    } catch (error) {
      debugPrint('refresh channels failed: $error');
    }
  }

  static Future<void> _createChannels() async {
    final android = _android;
    if (android == null) {
      return;
    }
    try {
      await android.createNotificationChannel(
        fln.AndroidNotificationChannel(
          channelId,
          channelName,
          description: channelDescription,
          importance: fln.Importance.max,
          playSound: true,
          enableVibration: true,
        ),
      );
      await android.createNotificationChannel(
        fln.AndroidNotificationChannel(
          strongChannelId,
          strongChannelName,
          description: strongChannelDescription,
          importance: fln.Importance.max,
          playSound: true,
          enableVibration: true,
        ),
      );
      await android.createNotificationChannel(
        fln.AndroidNotificationChannel(
          otherChannelId,
          otherChannelName,
          description: otherChannelDescription,
          importance: fln.Importance.defaultImportance,
          playSound: false,
          enableVibration: false,
        ),
      );
    } on PlatformException catch (error) {
      // 登记失败不应该拖垮整个初始化：通知发不出去时再报错更合适。
      debugPrint(tr('创建通知渠道失败:{msg}', args: {'msg': '$error'}));
    } catch (error) {
      debugPrint(tr('创建通知渠道失败:{msg}', args: {'msg': '$error'}));
    }
  }

  /// 当前是否允许精确闹钟。
  ///
  /// 非 Android 平台返回 true；拿不到权限或插件不可用时返回 false。
  static Future<bool> canScheduleExact() async {
    if (!_isAndroid) {
      return true;
    }
    try {
      await initialize();
      final android = _android;
      if (android == null) {
        return false;
      }
      return await android.canScheduleExactNotifications() ?? false;
    } on PlatformException catch (error) {
      debugPrint(tr('检查精确闹钟权限失败:{msg}', args: {'msg': '$error'}));
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 当前是否允许发通知。
  ///
  /// 之前设置页把这一项写死成 true，导致用户关掉通知后界面仍然显示「已允许」。
  /// 这里直接问系统；拿不到答案时按「未允许」处理，宁可提示过头也不误导。
  ///
  /// iOS 上要问的是 `UNUserNotificationCenter`：没授权的话本地通知根本不会弹，
  /// 所以不能像以前那样在非 Android 分支上直接写「true」——那样 iOS 用户会
  /// 以为提醒排好了，实际一条都收不到。
  static Future<bool> notificationsEnabled() async {
    if (_isIOS) {
      try {
        await initialize();
        final ios = _plugin.resolvePlatformSpecificImplementation<
            fln.IOSFlutterLocalNotificationsPlugin>();
        final options = await ios?.checkPermissions();
        return options?.isEnabled ?? false;
      } on PlatformException catch (error) {
        debugPrint(tr('检查通知权限失败:{msg}', args: {'msg': '$error'}));
        return false;
      } on MissingPluginException {
        return false;
      }
    }
    if (!_isAndroid) {
      return true;
    }
    try {
      await initialize();
      final android = _android;
      if (android == null) {
        return false;
      }
      return await android.areNotificationsEnabled() ?? false;
    } on PlatformException catch (error) {
      debugPrint(tr('检查通知权限失败:{msg}', args: {'msg': '$error'}));
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 主动申请通知权限（Android 13+ 才有弹窗），返回申请后的状态。
  ///
  /// [notificationsEnabled] 只是查询，用户从系统设置里刚打开通知时，应用级开关已开、
  /// 但运行时权限若从未申请过，系统仍会拦下通知。这里把两件事都做掉：先申请，再确认。
  ///
  /// iOS 同理：第一次排提醒时系统才会弹「允许通知吗」，不主动申请就等于没有提醒。
  static Future<bool> requestNotifications() async {
    if (_isIOS) {
      try {
        await initialize();
        final ios = _plugin.resolvePlatformSpecificImplementation<
            fln.IOSFlutterLocalNotificationsPlugin>();
        final granted = await ios?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        if (granted != null) return granted;
        return await notificationsEnabled();
      } on PlatformException catch (error) {
        debugPrint(tr('申请通知权限失败:{msg}', args: {'msg': '$error'}));
        return notificationsEnabled();
      } on MissingPluginException {
        return false;
      }
    }
    if (!_isAndroid) {
      return true;
    }
    try {
      await initialize();
      final android = _android;
      if (android == null) {
        return false;
      }
      // 权限拿到之前就把渠道登记好：系统设置页里的「通知分类」由此而来。
      await _createChannels();
      final granted = await android.requestNotificationsPermission();
      if (granted != null) {
        return granted;
      }
      return await android.areNotificationsEnabled() ?? false;
    } on PlatformException catch (error) {
      debugPrint(tr('申请通知权限失败:{msg}', args: {'msg': '$error'}));
      return notificationsEnabled();
    } on MissingPluginException {
      return false;
    }
  }

  /// 立刻发一条通知，当场验证通知到底通不通。
  ///
  /// 系统通知设置页里的「此应用未发布任何通知」是按「有没有真的发过」来算的，
  /// 所以发过一条之后，分类才会出现在设置里，用户也才能逐个开关它们。
  ///
  /// 发成功返回 null；发不出去时返回一句可以直接给用户看的话——只说「检查
  /// 通知权限」没有用，得说清楚到底卡在哪一步。
  static Future<String?> showNow({
    String? title,
    String? body,
    bool other = false,
  }) async {
    if (kIsWeb) return tr('这个平台不能发通知');
    title ??= tr('通知已开启');
    body ??= tr('这条通知说明提醒通道已经打通，任务到期时你会收到同样的提醒。');
    try {
      await initialize();
      if (!_pluginReady) {
        return tr('通知没有初始化成功，请重启应用后再试一次');
      }
      if (_isAndroid) {
        await _createChannels();
      }
      await _plugin.show(
        confirmationNotificationId,
        title,
        body,
        other ? _otherNotificationDetails : _notificationDetails,
        payload: 'confirmation',
      );
      return null;
    } on PlatformException catch (error) {
      final message = error.message ?? error.code;
      debugPrint(tr('发送通知失败: {msg}', args: {'msg': message}));
      return tr('发送失败：{msg}', args: {'msg': message});
    } catch (error) {
      debugPrint(tr('发送通知失败:{msg}', args: {'msg': '$error'}));
      return tr('发送失败：{msg}', args: {'msg': '$error'});
    }
  }

  /// 确保系统里登记着这些通知分类。
  ///
  /// 渠道是系统通知设置页里「通知分类」的来源。启动、申请权限和发通知之前
  /// 都会登记一次，这里是给界面用的显式入口。
  static Future<void> ensureChannels() async {
    if (!_isAndroid) {
      return;
    }
    try {
      await initialize();
      await _createChannels();
    } on PlatformException catch (error) {
      debugPrint(tr('创建通知渠道失败:{msg}', args: {'msg': '$error'}));
    } on MissingPluginException {
      // 没有插件（例如单元测试）时静默忽略。
    }
  }

  /// 系统里真实登记着的通知渠道。
  ///
  /// 直接问系统，而不是问自己：只有系统认了这几个渠道，通知设置页里才会出现
  /// 「通知分类」可以逐个开关。空列表说明渠道没有登记成功。
  static Future<List<({String id, String name})>> systemChannels() async {
    if (!_isAndroid) {
      return const [];
    }
    try {
      await initialize();
      final android = _android;
      if (android == null) {
        return const [];
      }
      final channels = await android.getNotificationChannels();
      if (channels == null) {
        return const [];
      }
      return [
        for (final channel in channels) (id: channel.id, name: channel.name),
      ];
    } on PlatformException catch (error) {
      debugPrint(tr('读取通知渠道失败:{msg}', args: {'msg': '$error'}));
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// 打开本应用在系统里的通知设置页。
  ///
  /// 那里列着每一个通知分类，可以逐个开关，也写着系统到底认了哪几条通知。
  ///
  /// iOS 不允许跳到系统的任意子页，只能跳到本应用自己的设置页——那里同样列着
  /// 「允许通知」的开关，够用了。
  static Future<void> openNotificationSettings() async {
    if (_isIOS) {
      await AppSettingsOpener.openAppSettings();
      return;
    }
    if (!_isAndroid) {
      return;
    }
    try {
      await const AndroidIntent(
        action: 'android.settings.APP_NOTIFICATION_SETTINGS',
        arguments: {'android.provider.extra.APP_PACKAGE': androidPackage},
      ).launch();
    } on PlatformException catch (error) {
      debugPrint(tr('打开通知设置失败，回退到应用详情页:{msg}', args: {'msg': '$error'}));
      await _openAppDetails();
    } on MissingPluginException {
      // 没有 Android 插件（例如测试环境）时静默忽略。
    }
  }

  /// 打开本应用的系统详情页（权限、锁屏显示、后台运行都在里面）。
  static Future<void> openAppDetails() async {
    if (_isIOS) {
      await AppSettingsOpener.openAppSettings();
      return;
    }
    if (!_isAndroid) return;
    await _openAppDetails();
  }

  /// 打开系统的「闹钟和提醒」授权页；打不开时回退到应用详情页。
  static Future<void> openExactAlarmSettings() async {
    if (!_isAndroid) {
      return;
    }
    try {
      await const AndroidIntent(
        action: 'android.settings.REQUEST_SCHEDULE_EXACT_ALARM',
        data: 'package:$androidPackage',
      ).launch();
    } on PlatformException catch (error) {
      debugPrint(tr('打开精确闹钟设置失败，回退到应用详情页:{msg}', args: {'msg': '$error'}));
      await _openAppDetails();
    } on MissingPluginException {
      // 没有 Android 插件（例如测试环境）时静默忽略。
    }
  }

  /// 这一轮要排的几条提醒：每条提前量算出一个触发时刻。
  ///
  /// 单独拆出来是因为这里有两个容易错、又没法在真机上反复试的边界：
  ///
  ///  * **提前量已经过去了。** 以前把这种提醒悄悄并到截止时间上——用户设了
  ///    「5 分钟前」，到点才响一次，看起来就是「5 分钟前根本没生效」。提前
  ///    提醒的意义在「提前」，所以现在改成立刻补一条（几秒后），用户当场就
  ///    能看见它工作。
  ///  * **同一刻只补一条。** 设了「1 小时前 + 5 分钟前」而两条都已经过去时，
  ///    补一条就够，别在同一秒里连响两遍。
  ///
  /// 任务本身已经到点或已完成时一条都不排。
  static List<({int offset, DateTime at})> fireTimesFor(
    TaskItem task,
    DateTime now,
  ) {
    final dueAt = task.dueAt;
    if (dueAt == null || task.done) return const [];
    if (!dueAt.isAfter(now)) return const [];

    final times = <({int offset, DateTime at})>[];
    for (final offset in reminderOffsetsFor(task)) {
      final at = dueAt.subtract(Duration(minutes: offset));
      // 已经过去的那一条直接跳过。
      //
      // 以前这里会「补一条，现在就响」，本意是别让用户以为设了没用，结果成了
      // 重复提醒的来源：每回到前台、每同步一次都会重新排一遍，补的那条就再响
      // 一次——用户设了「提前 5 分钟」，同一刻被叫了三次。宁可少响一次，也不
      // 能多响两次：准点那条还在，任务不会静悄悄地过去。
      if (!at.isAfter(now.add(const Duration(seconds: 1)))) continue;
      times.add((offset: offset, at: at));
      if (times.length >= maxReminders) break;
    }
    return times;
  }

  /// 给一条任务排提醒：截止时间在未来才排，否则清掉旧通知。
  ///
  /// 正在编辑的任务如果改成已完成/已过期，这里会把先前排好的通知取消，
  /// 避免用户收到一条已经处理过的提醒。
  ///
  /// 一个任务可以同时设几个提醒（准点、提前 10 分钟、提前 1 小时……），
  /// 每个提前量各排一条通知；具体排在哪一刻由 [fireTimesFor] 决定。
  ///
  /// 排不上时返回一句给用户看的话；排上了返回 null。
  static Future<String?> schedule(TaskItem task) async {
    // 网页版没有系统通知：安静跳过，不要把「排不上」当成错误反复提示用户。
    if (kIsWeb) return null;
    await initialize();

    final dueAt = task.dueAt;
    if (dueAt == null || task.done) {
      await cancel(task.id);
      return null;
    }

    // 先把旧的全清掉：提醒改过之后，旧的那几条不该还留着。
    await cancel(task.id);

    final title = task.title.trim().isEmpty ? tr('任务提醒') : task.title;
    // 强提醒走原生的「全屏 Intent 通知」通道，普通提醒走通知插件。
    //
    // 这两条路只能二选一：强提醒如果同时排一条插件的通知，到点会出现两条
    // （一条响、一条静音），锁屏上还会多一次全屏意图。强提醒的全部提醒
    // （每个提前量一条原生闹钟）都由 [scheduleStrongAlarm] 负责。
    // 未激活时这里已经降级：strong = false，走普通通知。
    final strong = strongEnabledFor(task.strongReminder);
    final details = detailsFor(strong: task.strongReminder);
    var index = 0;
    final now = DateTime.now();
    if (strong) {
      var alarmIndex = 0;
      for (final entry in fireTimesFor(task, now)) {
        // 每条提前量一个独立的 key；taskId 保持原样，否则提醒页找不到任务。
        await scheduleStrongAlarm(
          task.id,
          entry.at,
          key: '${task.id}#$alarmIndex',
          title: title,
          body: _bodyFor(task, entry.offset),
          dueAt: dueAt,
          // 优先级和颜色一起交过去：锁屏上弹的那一页，标题上面那条线
          // 就按任务自己的优先级画，不再一律是灰的。
          priority: task.priority.name,
          priorityColor: priorityColorHex(task.priority),
        );
        alarmIndex += 1;
      }
      return null;
    }
    final catchUpKey = _catchUpKeyFor(task);
    final catchUpDone = await _catchUpAlreadyDone(task.id, catchUpKey);
    var didCatchUp = false;
    for (final entry in fireTimesFor(task, now)) {
      // 「提前量已经过去」补的那一条，只补一次：每回到前台都重排一遍的话，
      // 它会一遍遍补，用户看到的就是「同一条任务反复提醒」。
      // 补的那条一定比原定时刻晚（原定时刻已经过去了），据此认出来。
      final planned = dueAt.subtract(Duration(minutes: entry.offset));
      final isCatchUp = entry.at.isAfter(planned);
      if (isCatchUp && catchUpDone) continue;
      try {
        await _scheduleAt(
          id: _notificationId(task.id, index),
          title: title,
          body: _bodyFor(task, entry.offset),
          when: entry.at,
          payload: task.id,
          details: details,
        );
      } on PlatformException catch (error) {
        final message = error.message ?? error.code;
        debugPrint(tr('排程提醒失败:{msg}', args: {'msg': '$message'}));
        return tr('系统拒绝了排程（{msg}）', args: {'msg': '$message'});
      } catch (error) {
        debugPrint(tr('排程提醒失败:{msg}', args: {'msg': '$error'}));
        return '$error';
      }
      if (isCatchUp) didCatchUp = true;
      index += 1;
    }
    if (didCatchUp) await _markCatchUp(task.id, catchUpKey);
    return null;
  }

  /// 「提前量过期后补的那一条」的身份：任务 id + 截止时间 + 提前量。
  ///
  /// 任何一个变了（改了时间、改了提醒），就等于换了一条提醒，允许再补一次。
  static String _catchUpKeyFor(TaskItem task) {
    final due = task.dueAt?.millisecondsSinceEpoch ?? 0;
    final offsets = (reminderOffsetsFor(task).toList()..sort()).join(',');
    return '$due|$offsets';
  }

  static Future<bool> _catchUpAlreadyDone(String taskId, String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('catchup_$taskId') == key;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _markCatchUp(String taskId, String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('catchup_$taskId', key);
    } catch (_) {
      // 记不上就退回到「每次重排都补一次」的老行为：宁可多响一次，也别不响。
    }
  }

  /// 把所有「还没到点」的任务重新排一遍提醒。
  ///
  /// 以前只有「保存任务」这一条路上会排提醒，于是数据库里早就存在的任务——
  /// 包括第一次装好应用时写进去的示例任务——从来没有人替它们排过闹钟。
  /// 用户看到的却是「任务有时间，到点却不响」：提醒不在列表里，是因为它
  /// 从来没有被排进去过。
  ///
  /// 启动时、同步带回新任务后各调用一次。重复调用没有副作用：[schedule] 会先
  /// 撤掉旧的那几条再排新的。
  ///
  /// 返回排上了几条、有几条排不上，以及第一条排不上的原因。
  static Future<({int armed, int failed, String? error})> rescheduleAll(
    List<TaskItem> tasks,
  ) async {
    if (kIsWeb) return (armed: 0, failed: 0, error: null);
    await initialize();
    final now = DateTime.now();
    var armed = 0;
    var failed = 0;
    String? firstError;
    for (final task in tasks) {
      try {
        // 重复任务：原始 dueAt 早就过去了，但「下一次」还在未来。
        // 以前这里一刀切「过期就取消」，于是每次重启应用都会把重复任务的
        // 提醒悄悄撤掉——用户看到的就是「昨天勾完，今天没响」。
        var effective = task;
        if (task.repeat != RepeatRule.none && task.dueAt != null) {
          final next = nextFutureOccurrence(task, after: now);
          if (next == null || !next.isAfter(now)) {
            await cancel(task.id);
            continue;
          }
          effective = task.copyWith(dueAt: next, done: false);
        }

        final dueAt = effective.dueAt;
        if (effective.done || dueAt == null || !dueAt.isAfter(now)) {
          // 已完成、没有时间、或者已经过期：不该留下任何闹钟。
          await cancel(task.id);
          continue;
        }
        if (reminderOffsetsFor(effective).isEmpty) {
          // 用户明确不要提醒。
          await cancel(task.id);
          continue;
        }
        // 未激活时强提醒要降级成普通通知：先把旧的强提醒闹钟撤掉。
        if (!strongEnabledFor(task.strongReminder)) {
          await cancelStrongAlarm(task.id);
        }
        final error = await schedule(effective);
        if (error == null) {
          armed += 1;
        } else {
          failed += 1;
          firstError ??= error;
        }
      } on Object catch (error) {
        // 一条任务排不上，不能连累别的任务。
        //
        // 以前这里没有兜底：第一条任务一抛异常，整个循环就断了，排在它后面的
        // 任务一个闹钟都没有——用户看到的是「大部分提醒都不响」，而不是「有
        // 一条提醒不响」。
        failed += 1;
        firstError ??= '$error';
        debugPrint(tr('排提醒失败（${task.id}）: $error'));
      }
    }
    return (armed: armed, failed: failed, error: firstError);
  }

  /// 系统里已经排好的通知条数。
  ///
  /// 设置页用这个当「提醒到底排上没排上」的证据：排程的调用成功不代表系统
  /// 真的收下了，直接问系统还有多少条待触发最实在。
  static Future<int> pendingCount() async {
    if (!_isAndroid) {
      return 0;
    }
    try {
      await initialize();
      final android = _android;
      if (android == null) {
        return 0;
      }
      final pending = await android.pendingNotificationRequests();
      return pending.length;
    } on PlatformException catch (error) {
      debugPrint(tr('读取待触发通知失败:{msg}', args: {'msg': '$error'}));
      return 0;
    } on MissingPluginException {
      return 0;
    }
  }

  /// 申请「全屏通知」权限（Android 14 及以上需要）。
  ///
  /// 没有这个权限，强提醒不会在锁屏上全屏弹出，只会退化成一条最高优先级的
  /// 悬浮通知。全屏那一页由原生 [StrongReminderFlutterActivity] 负责，它在发
  /// 通知时自己问一次 `canUseFullScreenIntent`，所以这里只申请、不缓存状态。
  static Future<bool> requestFullScreenIntent() async {
    if (!_isAndroid) return true;
    try {
      await initialize();
      final android = _android;
      if (android == null) {
        return false;
      }
      return await android.requestFullScreenIntentPermission() ?? false;
    } on PlatformException catch (error) {
      debugPrint(tr('申请全屏通知权限失败:{msg}', args: {'msg': '$error'}));
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 取消某条任务已排程或已展示的通知。
  ///
  /// 一条任务最多有 [maxReminders] 条提醒，id 是按序号算出来的，所以这里
  /// 把这些 id 都清一遍。
  ///
  /// 撤不掉的不算失败：插件在撤通知时会把它自己存的那份清单读回来重新解析，
  /// 那份清单要是坏了（老版本留下的、或者写了一半的），解析会抛异常。这种时候
  /// 撤不掉的就先留着——比起在这里把整个排程打断，闹钟还在系统里已经是更好的
  /// 结果了。
  static Future<void> cancel(String taskId) async {
    if (kIsWeb) return;
    await initialize();
    // 8 条普通提醒**并行**撤：以前是一条一条 await，8 次平台通道往返串起来。
    // 撤通知这一步在「强提醒页点了完成」那条路上，串行的话用户按下去要等
    // 好几百毫秒才看到页面关掉——那就是「按了没反应」。
    await Future.wait([
      for (var index = 0; index < maxReminders; index++)
        _cancelQuietly(_notificationId(taskId, index), '$taskId/$index'),
    ]);
    // 强提醒还有一条独立的「到点拉起页面」的闹钟，只撤通知是撤不掉的：
    // 用户勾了完成，到点照样全屏弹出来——这就是「已完成还响」的来源。
    await cancelStrongAlarm(taskId);
    // 「稍后 5 分钟」那条用的是固定 id，也要一起撤。
    await _cancelQuietly(snoozeNotificationId, 'snooze');
  }

  /// 撤一条通知；撤不掉的不算失败。
  ///
  /// 撤不掉的原因：插件在撤通知时会把它自己存的那份清单读回来重新解析，
  /// 那份清单要是坏了（老版本留下的、或者写了一半的），解析会抛异常。这种时候
  /// 撤不掉的就先留着——比起在这里把整个排程打断，闹钟还在系统里已经是更好的
  /// 结果了。
  static Future<void> _cancelQuietly(int id, String label) async {
    try {
      await _plugin.cancel(id);
    } on Object catch (error) {
      debugPrint(tr('撤销提醒失败（$label）: $error'));
    }
  }

  /// 强提醒的「锁屏全屏」通道：参数是原生 MethodChannel。
  static const MethodChannel _native = MethodChannel('app.remindsync/reminder');

  /// 排一条强提醒：到点由原生发「全屏 Intent 通知」，锁屏上弹出的是
  /// [StrongReminderFlutterActivity] 里的应用提醒页，不是应用主界面。
  ///
  /// 内容在这里就交过去：闹钟到点时 Dart 可能已经不在了，原生侧没法再取标题。
  /// [dueAt] 是任务本身的时间（提醒页上显示的那个），`at` 是实际响的提前量时刻。
  ///
  /// [priority] 和 [priorityColor] 是这条任务的优先级（'high' / 'medium' / …）
  /// 和它的颜色（`#RRGGBB`）：提醒页标题上方那条色条、通知图标的染色都用它们。
  /// 闹钟响的时候 Dart 不在了，原生侧没法回头再问，只能用这一刻交过去的值。
  static Future<void> scheduleStrongAlarm(
    String taskId,
    DateTime at, {
    String? key,
    String title = '',
    String body = '',
    DateTime? dueAt,
    String priority = 'none',
    String priorityColor = '',
  }) async {
    if (!_isAndroid) return;
    // 最后一道闸：未激活时任何调用方都不该把「到点拉起页面」的原生闹钟排进去。
    if (!strongReminderAllowed) return;
    try {
      await _native.invokeMethod<void>('scheduleStrong', {
        'taskId': taskId,
        'at': at.millisecondsSinceEpoch,
        // 提醒页显示任务时间；没有单独给就退回这一条提醒的时刻（稍后 5 分钟）。
        'dueAt': (dueAt ?? at).millisecondsSinceEpoch,
        // key 只用来区分第几条提醒；打开全屏页用的还是 taskId。
        'key': key ?? taskId,
        'title': title,
        'body': body,
        'priority': priority,
        'priorityColor': priorityColor,
      });
    } catch (_) {
      // 没有权限/通道不可用时忽略：通知那条路还在。
    }
  }

  static Future<void> cancelStrongAlarm(String taskId) async {
    if (!_isAndroid) return;
    // 每个提前量一个 key，取消时全部清掉（含最早那个用 taskId 本身做 key 的，
    // 以及「稍后」用的 snooze: 前缀）。
    //
    // 同样**并行**：这里有 10 个 key，串行就是 10 次平台通道往返。
    await Future.wait([
      for (final key in [
        taskId,
        'snooze:$taskId',
        for (var i = 0; i < maxReminders; i++) '$taskId#$i',
      ])
        _cancelStrongQuietly(taskId, key),
    ]);
  }

  /// 撤一条强提醒闹钟。撤不掉就当它没排上，不打断别的。
  static Future<void> _cancelStrongQuietly(String taskId, String key) async {
    try {
      await _native.invokeMethod<void>('cancelStrong', {
        'taskId': taskId,
        'key': key,
      });
    } catch (_) {}
  }

  /// 是否已允许「显示在其他应用上层」。
  static Future<bool> canDrawOverlays() async {
    if (!_isAndroid) return false;
    try {
      return await _native.invokeMethod<bool>('canOverlay') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 打开系统的悬浮窗授权页。
  static Future<void> requestOverlayPermission() async {
    if (!_isAndroid) return;
    try {
      await _native.invokeMethod<void>('requestOverlay');
    } catch (_) {}
  }

  /// 被强提醒闹钟拉起时带进来的任务 id（取一次就清空）。
  static Future<String?> takeStrongTaskId() async {
    if (!_isAndroid) return null;
    try {
      return await _native.invokeMethod<String>('takeStrongTaskId');
    } catch (_) {
      return null;
    }
  }

  /// 锁屏提醒页上按过的「完成 / 稍后」，取一次就清空。
  ///
  /// 那一页是原生 Activity，应用被杀掉时它也能弹出来；按钮的动作没法直接改
  /// 数据库，所以先记在文件里，等应用启动 / 回到前台时由这里取走执行。
  static Future<List<StrongReminderAction>> popStrongActions() async {
    if (!_isAndroid) return const [];
    try {
      final raw = await _native.invokeMethod<String>('popStrongActions');
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map)
            StrongReminderAction(
              taskId: item['taskId'] as String? ?? '',
              action: item['action'] as String? ?? '',
              minutes: (item['minutes'] as num?)?.toInt() ?? 5,
              rescheduled: item['rescheduled'] == true,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// 稍后提醒：把这条任务在 [minutes] 分钟后再弹一次。
  ///
  /// 普通提醒走通知插件；强提醒走原生全屏通知（和正点那一条同一条路），
  /// 否则「稍后」只会躺在通知栏里，不会亮屏。
  static Future<void> snooze(TaskItem task, int minutes) async {
    if (kIsWeb) return;
    await initialize();
    final when = DateTime.now().add(Duration(minutes: minutes));
    final title = task.title.trim().isEmpty ? tr('未命名任务') : task.title.trim();
    final body = tr('{n} 分钟后再提醒你', args: {'n': '$minutes'});
    final strong = strongEnabledFor(task.strongReminder);
    if (strong) {
      await scheduleStrongAlarm(task.id, when,
          key: 'snooze:${task.id}',
          title: title,
          body: body,
          dueAt: when,
          priority: task.priority.name,
          priorityColor: priorityColorHex(task.priority));
      return;
    }
    await _scheduleAt(
      id: snoozeNotificationId,
      title: title,
      body: body,
      when: when,
      payload: task.id,
      details: detailsFor(strong: task.strongReminder),
    );
  }

  /// 「稍后提醒」用的通知 id。
  static const int snoozeNotificationId = 900003;

  /// 立刻弹一条**普通**通知：验证渠道、声音、权限是否打通。
  ///
  /// 和强提醒分开测是故意的：普通通知只走通知栏，强提醒会亮屏、全屏弹出。
  /// 两个都试一遍，才知道问题出在渠道、权限还是锁屏策略上。
  static Future<String?> showTestNormal() async {
    if (kIsWeb) return tr('这个平台不能发通知');
    await initialize();
    return _showNow(
      id: testNotificationId,
      title: tr('普通提醒测试'),
      body: tr('能在通知栏看到这条，说明通知权限正常。'),
      strong: false,
    );
  }

  /// 立刻弹一条**强**通知：亮屏、全屏弹出、走高优先级渠道。
  ///
  /// 走原生那条全屏通知（和真正到点的强提醒同一条路），全屏页是
  /// [StrongReminderFlutterActivity] 里的应用提醒页；这样「测试强提醒」验证的
  /// 就是锁屏上真正会看到的那一个页面，而不是应用主界面。
  static Future<String?> showTestStrong() async {
    if (kIsWeb) return tr('这个平台不能发通知');
    await initialize();
    final title = tr('强提醒测试');
    final body = tr('这条会亮屏并全屏弹出。没弹出来多半是全屏通知权限或电池优化在拦。');
    if (_isAndroid) {
      try {
        await _native.invokeMethod<void>('showStrongTest', {
          'title': title,
          'body': body,
        });
        return null;
      } on PlatformException catch (error) {
        return tr('发送失败：{msg}', args: {'msg': error.message ?? error.code});
      } on MissingPluginException {
        return _showNow(
          id: testNotificationId + 1,
          title: title,
          body: body,
          strong: true,
        );
      }
    }
    return _showNow(
      id: testNotificationId + 1,
      title: title,
      body: body,
      strong: true,
    );
  }

  /// 立刻显示一条通知（不排程）。
  static Future<String?> _showNow({
    required int id,
    required String title,
    required String body,
    required bool strong,
  }) async {
    if (kIsWeb) return tr('这个平台不能发通知');
    if (_isAndroid) {
      await _createChannels();
    }
    try {
      await _plugin.show(
        id,
        title,
        body,
        detailsFor(strong: strong),
      );
      return null;
    } on Object catch (error) {
      debugPrint(tr('发送测试通知失败:{msg}', args: {'msg': '$error'}));
      return tr('发送失败：{msg}', args: {'msg': '$error'});
    }
  }

  static Future<void> _scheduleAt({
    required int id,
    required String title,
    required String body,
    required DateTime when,
    required String payload,
    fln.NotificationDetails? details,
  }) async {
    // 兜底：Web 上任何路径都不该走到插件排程。
    if (kIsWeb) return;
    // 排程之前再登记一次渠道：应用升级后系统里可能还没有这些分类。
    if (_isAndroid) {
      await _createChannels();
    }
    final scheduled = tz.TZDateTime.from(when, tz.local);
    final exact = !_isAndroid || await canScheduleExact();
    if (_isAndroid && !exact) {
      // 精确闹钟没被允许：只能排非精确的，系统会把它们攒到「合适的时候」再发，
      // 晚两分钟是常态。把这件事记下来，界面能据此提示用户去系统里开启。
      _usedInexactAlarms = true;
    }
    final mode = !_isAndroid || exact
        // alarmClock 是系统里最硬的一档：和闹钟同一个通道，Doze 与省电策略都
        // 绕不过它。提醒类应用要的就是这个。
        ? fln.AndroidScheduleMode.alarmClock
        : fln.AndroidScheduleMode.inexactAllowWhileIdle;

    try {
      await _zonedSchedule(id, title, body, scheduled, mode, payload, details);
    } on PlatformException catch (error) {
      // 权限可能在检查之后被撤销，或某些 ROM 直接拒绝精确闹钟：
      // 退一步用非精确闹钟，至少不会把提醒弄丢。
      if (exact && error.code == 'exact_alarms_not_permitted') {
        _usedInexactAlarms = true;
        await _zonedSchedule(
          id,
          title,
          body,
          scheduled,
          fln.AndroidScheduleMode.inexactAllowWhileIdle,
          payload,
          details,
        );
        return;
      }
      rethrow;
    }
  }

  /// 这一次运行里有没有因为「没有精确闹钟权限」而降级排程。
  ///
  /// 界面拿它提示用户：非精确闹钟会被系统攒着发，晚几分钟是常态。
  static bool _usedInexactAlarms = false;

  static bool get usedInexactAlarms => _usedInexactAlarms;

  static void clearInexactWarning() => _usedInexactAlarms = false;

  static Future<void> _zonedSchedule(
    int id,
    String title,
    String body,
    tz.TZDateTime scheduled,
    fln.AndroidScheduleMode mode,
    String payload,
    fln.NotificationDetails? details,
  ) {
    return _plugin.zonedSchedule(
      id,
      title,
      body,
      scheduled,
      details ?? _notificationDetails,
      androidScheduleMode: mode,
      uiLocalNotificationDateInterpretation:
          fln.UILocalNotificationDateInterpretation.absoluteTime,
      payload: payload,
    );
  }

  /// 通知正文：清单 + 时间（提醒有提前量时把它写出来）。
  static String _bodyFor(TaskItem task, int offsetMinutes) {
    final dueAt = task.dueAt;
    if (dueAt == null) {
      return tr('任务提醒');
    }
    final when = _formatDue(task, dueAt);
    final lead = offsetMinutes <= 0
        ? ''
        : tr('提前 {n} 分钟', args: {'n': '$offsetMinutes'});
    // 通知里只要「标题 + 提醒时间」：清单名、备注、标签都不进正文，
    // 展开成收件箱样式（多行列表）也一并去掉。
    if (lead.isEmpty) return when;
    return '$lead · $when';
  }

  static String _formatDue(TaskItem task, DateTime due) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(due.year, due.month, due.day);
    final diff = day.difference(today).inDays;

    final prefix = switch (diff) {
      0 => tr('今天'),
      1 => tr('明天'),
      -1 => tr('昨天'),
      _ => tr('{month}月{day}日',
          args: {'month': '${due.month}', 'day': '${due.day}'}),
    };

    if (task.isAllDay) {
      return tr('{prefix}（全天）', args: {'prefix': prefix});
    }
    final hour = due.hour.toString().padLeft(2, '0');
    final minute = due.minute.toString().padLeft(2, '0');
    return '$prefix $hour:$minute';
  }

  /// 用 FNV-1a 从任务 id 算出稳定的通知 id。
  ///
  /// 不能用 `String.hashCode`：它不保证跨进程稳定，应用重启后就用同一个 id
  /// 去取消之前排好的通知了。结果压到 31 位，避开测试通知占用的 id。
  ///
  /// [index] 是这条任务里的第几个提醒：一条任务可以同时设几个提醒，每个提醒
  /// 各有一个 id，取消时才能一条不漏。
  static int _notificationId(String taskId, [int index = 0]) {
    final seed = index == 0 ? taskId : '$taskId#$index';
    var hash = 0x811C9DC5;
    for (final unit in seed.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    var id = hash & 0x7FFFFFFF;
    if (id == 0 || id == testNotificationId) {
      id += 1;
    }
    return id;
  }

  static Future<void> _openAppDetails() async {
    try {
      await const AndroidIntent(
        action: 'android.settings.APPLICATION_DETAILS_SETTINGS',
        data: 'package:$androidPackage',
      ).launch();
    } on PlatformException catch (error) {
      debugPrint(tr('打开应用设置失败:{msg}', args: {'msg': '$error'}));
    } on MissingPluginException {
      // 忽略：设置页只是引导，打不开不应影响应用。
    }
  }
}

/// 锁屏提醒页上按下的一个动作。
///
/// 那一页是独立 FlutterActivity（应用被杀掉时也能弹出来），所以它只能把「完成 /
/// 稍后」写进文件；等 Dart 侧启动或回到前台再取走执行。
class StrongReminderAction {
  const StrongReminderAction({
    required this.taskId,
    required this.action,
    this.minutes = 5,
    this.rescheduled = false,
  });

  final String taskId;

  /// `done` = 完成，`snooze` = 稍后 [minutes] 分钟。
  final String action;

  final int minutes;

  /// 「稍后」这一次是不是已经在**原生侧**排上了。
  ///
  /// 锁屏那一页点稍后时，`StrongReminderFlutterActivity` 会立刻重排闹钟并把
  /// 这一位写成 true；Dart 侧取走队列时就不能再排一遍，否则会把它往后推。
  final bool rescheduled;

  bool get isDone => action == 'done';

  bool get isSnooze => action == 'snooze';
}

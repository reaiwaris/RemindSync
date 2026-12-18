/// 设置 → 通知：**只有两项**。
///
/// 用户提了两次「权限要集中到权限页」：这一页现在只剩「允许通知」（跳系统通知
/// 设置）和「测试通知」。任何权限入口（精确闹钟、全屏提醒、悬浮窗、打开系统
/// 通知设置……）都不该再出现在这里。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/reminder_service.dart';
import 'package:remindsync/data/strong_vibration.dart';
import 'package:remindsync/ui/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget wrap(Widget child) {
    return MaterialApp(
      home: Scaffold(body: child),
    );
  }

  SettingsScreen buildScreen({
    bool notificationsAllowed = true,
    bool exactAlarmAllowed = true,
    Future<String?> Function()? onTestNormal,
    Future<String?> Function()? onTestStrong,
    VoidCallback? onOpenNotificationSettings,
    Future<bool> Function()? onRequestNotifications,
  }) {
    return SettingsScreen(
      onOpenData: () {},
      taskCount: 0,
      openCount: 0,
      overdueCount: 0,
      notificationsAllowed: notificationsAllowed,
      exactAlarmAllowed: exactAlarmAllowed,
      onTestNormal: onTestNormal,
      onTestStrong: onTestStrong,
      onOpenNotificationSettings: onOpenNotificationSettings,
      onRequestNotifications: onRequestNotifications,
    );
  }

  Future<void> openNotificationCard(WidgetTester tester) async {
    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
  }

  test('the app declares the notification categories it wants', () {
    // These are the categories the system lists under the app's notifications.
    expect(ReminderService.channels.length, 2);
    final names = [for (final channel in ReminderService.channels) channel.name];
    expect(names, contains('任务提醒'));
    expect(names, contains('其他通知'));
    // 强提醒走原生全屏通知自己的渠道（reminders_strong_lock），不再由 Dart 侧声明，
    // 否则系统通知设置里会出现两个名字相近的「强提醒」。
    expect(names, isNot(contains('强提醒')));
    // The ids have to be stable: the scheduled reminders point at them.
    expect(ReminderService.channels.first.id, ReminderService.channelId);
  });

  testWidgets('通知卡片：允许通知、震动频率、测试通知、强提醒测试', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(buildScreen()));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    expect(find.text('允许通知'), findsOneWidget);
    // 震动节奏从「外观」挪到这里，做成一行下拉列表。
    expect(find.text('强提醒震动频率'), findsOneWidget);
    expect(find.text('测试通知'), findsOneWidget);
    expect(find.text('强提醒测试'), findsOneWidget);

    // 权限入口全部搬走：一个都不许留。
    for (final gone in [
      '允许精确闹钟',
      '悬浮窗：不用打开应用也能加清单',
      '允许全屏提醒',
      '打开系统通知设置',
      '测试普通通知',
      '测试强提醒',
      '从哪些地方识别',
      '不用进应用',
    ]) {
      expect(find.text(gone), findsNothing, reason: '通知页里不该再有「$gone」');
    }
    // 也不该出现任何权限字样：只看这张卡片内部（页面别处还有「权限」入口卡片）。
    final card = find
        .ancestor(
          of: find.text('允许通知'),
          matching: find.byType(Column),
        )
        .first;
    for (final word in ['权限', '精确闹钟', '全屏', '悬浮窗']) {
      expect(find.descendant(of: card, matching: find.textContaining(word)),
          findsNothing,
          reason: '通知卡片里不该出现权限字样「$word」');
    }
    // 这一页现在只有两行「动作」，没有开关。
    expect(find.descendant(of: card, matching: find.byType(Switch)),
        findsNothing);
  });

  testWidgets('「允许通知」点一下去系统通知设置', (tester) async {
    usePhoneViewport(tester);
    var opened = 0;
    await tester.pumpWidget(wrap(buildScreen(
      notificationsAllowed: true,
      onOpenNotificationSettings: () => opened += 1,
    )));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    await tester.tap(find.text('允许通知'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  testWidgets('没开通知时，先补运行时权限再跳设置页', (tester) async {
    usePhoneViewport(tester);
    var requested = 0;
    var opened = 0;
    await tester.pumpWidget(wrap(buildScreen(
      notificationsAllowed: false,
      onRequestNotifications: () async {
        requested += 1;
        return true;
      },
      onOpenNotificationSettings: () => opened += 1,
    )));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    expect(find.text('未允许'), findsOneWidget);
    await tester.tap(find.text('允许通知'));
    await tester.pumpAndSettle();
    expect(requested, 1);
    expect(opened, 1);
  });

  testWidgets('强提醒震动频率：显示当前档，选一档后立刻持久化', (tester) async {
    usePhoneViewport(tester);
    SharedPreferences.setMockInitialValues({});
    StrongVibrationPreference.selected = StrongVibrationPatterns.fallback;
    await tester.pumpWidget(wrap(buildScreen()));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    // 当前选中的那一档显示在这一行上。
    expect(find.text('渐强'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('strong_vibration_frequency')));
    await tester.pumpAndSettle();
    // 四档都能看到，并且有一句说明。
    for (final name in ['渐强', '心跳', '急促', '闹钟']) {
      expect(find.text(name), findsWidgets, reason: '缺少「$name」这一档');
    }

    await tester.tap(find.byKey(const ValueKey('vibration_option_heartbeat')));
    await tester.pumpAndSettle();

    expect(StrongVibrationPreference.selected.id, 'heartbeat');
    // 和强提醒页共用同一份偏好：内存 + 本地存储都已更新。
    expect(find.text('心跳'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(StrongVibrationPreference.key), 'heartbeat');
    expect(
      prefs.getString(StrongVibrationPreference.channelKey),
      '0,140,110,90,660',
      reason: '原生建通知渠道时要读这一串',
    );
  });

  testWidgets('强提醒测试：右侧的测试按钮调用 onTestStrong', (tester) async {
    usePhoneViewport(tester);
    var calls = 0;
    await tester.pumpWidget(wrap(buildScreen(
      onTestStrong: () async {
        calls += 1;
        return null;
      },
    )));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    await tester.tap(find.text('强提醒测试'));
    await tester.pumpAndSettle();

    expect(calls, 1, reason: '点「强提醒测试」要立刻弹出模拟强提醒页');
  });

  testWidgets('a failed test notification says so', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(buildScreen(
      onTestNormal: () async => '发送失败：通知没有初始化成功',
    )));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    await tester.tap(find.text('测试通知'));
    await tester.pumpAndSettle();

    // The reason is shown, not a vague "check the permission" line.
    expect(find.textContaining('发送失败'), findsOneWidget);
    expect(find.textContaining('没有初始化成功'), findsOneWidget);
  });

  testWidgets('a test notification that went through says so', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(buildScreen(
      onTestNormal: () async => null,
    )));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    await tester.tap(find.text('测试通知'));
    await tester.pumpAndSettle();

    expect(find.textContaining('通知已发送'), findsOneWidget);
  });
}

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/reminder_service.dart';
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
  }) {
    return SettingsScreen(
      onOpenData: () {},
      taskCount: 0,
      openCount: 0,
      overdueCount: 0,
      notificationsAllowed: notificationsAllowed,
      exactAlarmAllowed: exactAlarmAllowed,
      onTestNormal: onTestNormal,
    );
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

  testWidgets('the notification card lists the categories and the actions',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(buildScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();

    expect(find.textContaining('任务提醒'), findsOneWidget);
    expect(find.textContaining('其他通知'), findsOneWidget);
    expect(find.text('打开系统通知设置'), findsOneWidget);
    expect(find.text('测试普通通知'), findsOneWidget);
  });

  testWidgets('the missing permission offers the way to fix it',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(buildScreen(
      notificationsAllowed: false,
      exactAlarmAllowed: false,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();

    // 新版把权限整理成一行一项：标题 + 状态 + 箭头，点整行去授权。
    expect(find.text('允许通知'), findsOneWidget);
    expect(find.text('允许精确闹钟'), findsOneWidget);
    expect(find.text('未允许'), findsWidgets);
  });

  testWidgets('a failed test notification says so', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(buildScreen(
      onTestNormal: () async => '发送失败：通知没有初始化成功',
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    // The card lists three categories now, so the button can sit below the
    // fold; scroll it into view before tapping.
    final button = find.text('测试普通通知');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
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

    await tester.tap(find.text('通知'));
    await tester.pumpAndSettle();
    final button = find.text('测试普通通知');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.textContaining('通知已发送'), findsOneWidget);
  });
}

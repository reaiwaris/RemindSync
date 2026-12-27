/// 设置 → 提醒：普通通知 / 强提醒的实时状态与测试按钮、默认提前量、提醒种类。
///
/// 悬浮快捷按钮已挪到「设置 → 更多功能」；本卡片只负责提醒本身。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/preferences.dart';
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
    await tester.tap(find.text('提醒').first);
    await tester.pumpAndSettle();
  }

  test('the app declares the notification categories it wants', () {
    // These are the categories the system lists under the app's notifications.
    expect(ReminderService.channels.length, 2);
    final names = [
      for (final channel in ReminderService.channels) channel.name
    ];
    expect(names, contains('任务提醒'));
    expect(names, contains('其他通知'));
    // 强提醒走原生全屏通知自己的渠道（reminders_strong_lock），不再由 Dart 侧声明，
    // 否则系统通知设置里会出现两个名字相近的「强提醒」。
    expect(names, isNot(contains('强提醒')));
    // The ids have to be stable: the scheduled reminders point at them.
    expect(ReminderService.channels.first.id, ReminderService.channelId);
  });

  testWidgets('提醒卡片：状态、测试按钮、默认提醒与提醒种类', (tester) async {
    usePhoneViewport(tester);
    final opened = <String>[];
    await tester.pumpWidget(wrap(buildScreen(
      onTestNormal: () async {
        opened.add('normal');
        return null;
      },
      onTestStrong: () async {
        opened.add('strong');
        return null;
      },
    )));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    expect(find.text('普通通知'), findsOneWidget);
    expect(find.text('强提醒通知'), findsOneWidget);
    expect(find.byKey(const ValueKey('reminder_test_normal')), findsOneWidget);
    expect(find.byKey(const ValueKey('reminder_test_strong')), findsOneWidget);
    expect(find.text('默认提醒'), findsOneWidget);
    expect(find.text('提醒种类'), findsOneWidget);
    expect(find.text('强提醒震动频率'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reminder_test_normal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reminder_test_strong')));
    await tester.pumpAndSettle();
    expect(opened, ['normal', 'strong']);

    // 权限字样仍不在这里；只看这张卡片内部（页面别处还有“权限”入口卡片）。
    final card = find
        .ancestor(
          of: find.text('普通通知'),
          matching: find.byType(Column),
        )
        .first;
    for (final word in ['权限', '精确闹钟', '全屏', '悬浮窗']) {
      expect(find.descendant(of: card, matching: find.textContaining(word)),
          findsNothing,
          reason: '提醒卡片里不该出现权限字样「$word」');
    }
    expect(find.byType(Switch), findsNothing);
  });

  testWidgets('默认提醒和提醒种类可以修改、添加、删除并持久化', (tester) async {
    usePhoneViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'default_reminder_minutes': '5',
      'reminder_presets': '[0,5,10,30,60,1440,45]',
    });
    AppPrefs.defaultReminderMinutes = 5;
    AppPrefs.reminderPresets = [
      ...AppPrefs.defaultReminderPresetMinutes,
      45,
    ];
    addTearDown(() {
      AppPrefs.defaultReminderMinutes = 5;
      AppPrefs.reminderPresets = [
        ...AppPrefs.defaultReminderPresetMinutes,
      ];
    });

    await tester.pumpWidget(wrap(buildScreen()));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    // 默认提醒打开自绘选择面板，而不是系统 Dropdown。
    await tester
        .ensureVisible(find.byKey(const ValueKey('default_reminder_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('default_reminder_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reminder_choice_10')));
    await tester.pumpAndSettle();
    expect(AppPrefs.defaultReminderMinutes, 10);
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('default_reminder_minutes'), '10');

    // 提醒种类也是弹窗；自定义的 45 分钟可以删除。
    await tester
        .ensureVisible(find.byKey(const ValueKey('reminder_presets_open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reminder_presets_open')));
    await tester.pumpAndSettle();
    // 一周、一个月也在默认列表里。
    expect(AppPrefs.reminderPresets, containsAll(<int>[10080, 43200]));

    // 展开「自定义提醒」，用自绘单位面板添加 2 周。
    await tester
        .ensureVisible(find.byKey(const ValueKey('reminder_custom_expand')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reminder_custom_expand')));
    await tester.pumpAndSettle();
    await tester
        .ensureVisible(find.byKey(const ValueKey('reminder_preset_amount')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('reminder_preset_amount')), '2');
    await tester.tap(find.byKey(const ValueKey('reminder_preset_unit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reminder_preset_unit_10080')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reminder_preset_add')));
    await tester.pumpAndSettle();
    expect(AppPrefs.reminderPresets, contains(2 * 7 * 24 * 60));

    // 自定义的 45 分钟仍然可以删除。
    await tester
        .ensureVisible(find.byKey(const ValueKey('reminder_preset_delete_45')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reminder_preset_delete_45')));
    await tester.pumpAndSettle();
    expect(AppPrefs.reminderPresets, isNot(contains(45)));
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('reminder_presets'), isNot(contains('45')));
  });

  testWidgets('普通通知行点一下去系统通知设置', (tester) async {
    usePhoneViewport(tester);
    var opened = 0;
    await tester.pumpWidget(wrap(buildScreen(
      notificationsAllowed: true,
      onOpenNotificationSettings: () => opened += 1,
    )));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    await tester.tap(find.text('普通通知'));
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

    expect(find.text('未开启'), findsWidgets);
    await tester.tap(find.text('普通通知'));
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

    await tester.ensureVisible(
        find.byKey(const ValueKey('strong_vibration_frequency')));
    await tester.pumpAndSettle();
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

  testWidgets('强提醒通知：右侧测试按钮调用 onTestStrong', (tester) async {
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

    await tester.tap(find.byKey(const ValueKey('reminder_test_strong')));
    await tester.pumpAndSettle();

    expect(calls, 1, reason: '点强提醒行的测试按钮要立刻弹出模拟强提醒页');
  });

  testWidgets('a failed test notification says so', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(buildScreen(
      onTestNormal: () async => '发送失败：通知没有初始化成功',
    )));
    await tester.pumpAndSettle();
    await openNotificationCard(tester);

    await tester.tap(find.byKey(const ValueKey('reminder_test_normal')));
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

    await tester.tap(find.byKey(const ValueKey('reminder_test_normal')));
    await tester.pumpAndSettle();

    expect(find.textContaining('通知已发送'), findsOneWidget);
  });
}

/// 桌面角标已经整个删掉，以及「我的数据」页那行「已排好的提醒」的图标规格。
///
/// 角标做不出来，用户要求把开关去掉。这里守住三条：
///  1. 界面上不再出现「桌面角标」文案，也没有那个开关；
///  2. Dart / Kotlin 两侧都没有残留的角标实现与调用；
///  3. 「已排好的提醒」行补上的图标是 22×22，和设置页其它行同一规格。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/ui/data_screen.dart';
import 'package:remindsync/ui/settings_metrics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(420 * 2, 1600 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
  }

  Widget dataPage() => MaterialApp(
        home: DataScreen(
          tasks: [
            TaskItem(
              id: 'a',
              title: '交方案',
              dueAt: DateTime.now().add(const Duration(days: 1)),
              createdAt: DateTime.now(),
              reminderCount: 1,
              reminderOffsets: const [5],
            ),
          ],
        ),
      );

  testWidgets('「我的数据」页没有「桌面角标」开关', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(dataPage());
    await tester.pumpAndSettle();

    expect(find.textContaining('桌面角标'), findsNothing);
    expect(find.textContaining('角标'), findsNothing);
    expect(find.byType(Switch), findsNothing,
        reason: '角标开关删掉后，这一页不该再有任何 Switch');
  });

  test('Dart 侧不再有角标实现、偏好字段或调用', () {
    // 文件本身不在了。
    expect(File('lib/data/task_badge.dart').existsSync(), isFalse);

    final sources = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .map((file) => file.readAsStringSync())
        .join('\n');

    for (final forbidden in <String>[
      'TaskBadge',
      'task_badge',
      'badgeOverdue',
      'setBadgeOverdue',
      'badge_overdue',
      '桌面角标',
    ]) {
      expect(sources.contains(forbidden), isFalse,
          reason: 'lib/ 里还在引用角标：「$forbidden」');
    }
  });

  test('原生侧角标代码一并删除，MainActivity 不再注册通道', () {
    const packageDir =
        'android/app/src/main/kotlin/app/remindsync/remindsync';
    expect(File('$packageDir/TaskBadge.kt').existsSync(), isFalse);
    expect(File('$packageDir/ShortcutBadgerCompat.kt').existsSync(), isFalse);

    final activity = File('$packageDir/MainActivity.kt').readAsStringSync();
    expect(activity.contains('TaskBadge'), isFalse);
    expect(activity.contains('ShortcutBadgerCompat'), isFalse);
    expect(activity.contains('app.remindsync/badge'), isFalse);
  });

  testWidgets('「已排好的提醒」行：22×22 图标，与设置页其它行同规格',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(dataPage());
    await tester.pumpAndSettle();

    final label = find.text('已排好的提醒');
    expect(label, findsOneWidget);

    // 这一行的容器：标题外面最近的一层 Container。
    final row = find.ancestor(of: label, matching: find.byType(Container)).first;
    final icon = find.descendant(of: row, matching: find.byType(AppIcon)).first;
    expect(tester.getSize(icon), const Size(22, 22));

    final bell = find.byWidgetPredicate(
      (widget) => widget is AppIcon && widget.svg == AppIcons.bell,
    );
    expect(bell, findsOneWidget, reason: '提醒行应该用铃铛图标');

    expect(
      tester.getRect(label).left - tester.getRect(icon).right,
      closeTo(SettingsMetrics.iconGap, 0.01),
      reason: '图标和标题之间应是 12',
    );
  });
}

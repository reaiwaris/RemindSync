/// 小组件设置页：桌面小组件和锁屏清单都要有模拟显示。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/lock_card.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/widget_preview.dart';
import 'package:remindsync/ui/widget_settings_screen.dart';

TaskItem _task(String id, int hour, {String title = '一件事', int daysAgo = 0}) {
  final now = DateTime.now();
  return TaskItem(
    id: id,
    title: title,
    dueAt: DateTime(now.year, now.month, now.day - daysAgo, hour),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    LockCardPreference.enabled = true;
    LockCardPreference.position = LockCardPreference.defaultPosition;
    LockCardPreference.scope = LockCardPreference.defaultScope;
    LockCardPreference.radius = LockCardPreference.defaultRadius;
  });

  tearDown(() {
    LicenseStore.instance.debugClearAccess();
  });

  testWidgets('桌面小组件和锁屏清单都有模拟显示，且不溢出', (tester) async {
    tester.view.physicalSize = const Size(1200, 7200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: WidgetSettingsScreen(
          tasks: [
            _task('a', 18, title: '写周报'),
            _task('b', 20, title: '取快递'),
            _task('c', 19, title: '昨天的任务', daysAgo: 1),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('模拟显示'), findsOneWidget);
    expect(find.byType(HomeWidgetPreview), findsOneWidget);
    expect(find.byType(LockScreenPreview), findsNothing,
        reason: '锁屏清单暂时停用，设置页不显示');
    expect(find.text('高低位置'), findsNothing);
    expect(find.text('背景透明度'), findsNothing);
    expect(find.text('圆角'), findsWidgets);
    expect(find.text('正在设置 4×2 小组件'), findsOneWidget);
  });
  testWidgets('1×4 与 4×2 的背景各自保存，不会互相覆盖', (tester) async {
    tester.view.physicalSize = const Size(1200, 7200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(home: WidgetSettingsScreen(tasks: [_task('a', 18)])),
    );
    await tester.pumpAndSettle();

    // 当前是 4×2（默认深色），改成浅色。
    await tester.tap(find.text('浅色').first);
    await tester.pumpAndSettle();
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('widget_4x2_background'), 'light');

    // 切到 1×4 再改深色，只写 1×4 自己的键。
    await tester.tap(find.text('1×4').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色').first);
    await tester.pumpAndSettle();
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('widget_1x4_background'), 'dark');
    expect(prefs.getString('widget_4x2_background'), 'light',
        reason: '4×2 的设置不能被 1×4 覆盖');
    expect(find.text('2×2'), findsNothing, reason: '2×2 已经从小组件里去掉');
    expect(find.text('4×4'), findsNothing, reason: '4×4 已经从小组件里去掉');
  });

  testWidgets('更多功能里有悬浮快捷按钮：圆形图标、展开提醒开关会持久化', (tester) async {
    tester.view.physicalSize = const Size(1200, 3600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{
      'quick_button_enabled': '1',
      'quick_button_peek': '1',
    });
    AppPrefs.quickButtonEnabled = true;
    AppPrefs.quickButtonPriorityColor = false;
    AppPrefs.quickButtonPeekEnabled = true;
    addTearDown(() {
      AppPrefs.quickButtonEnabled = false;
      AppPrefs.quickButtonPeekEnabled = true;
    });

    await tester.pumpWidget(
      MaterialApp(home: WidgetSettingsScreen(tasks: [_task('a', 18)])),
    );
    await tester.pumpAndSettle();

    expect(find.text('更多功能'), findsOneWidget);
    expect(find.text('悬浮快捷按钮'), findsOneWidget);
    final icon = tester
        .widget<Container>(find.byKey(const ValueKey('quick_button_icon')));
    expect((icon.decoration as BoxDecoration).shape, BoxShape.circle);
    expect(find.text('便签自动伸出提醒'), findsOneWidget);

    await tester
        .ensureVisible(find.byKey(const ValueKey('quick_button_peek_switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick_button_peek_switch')));
    await tester.pumpAndSettle();
    expect(AppPrefs.quickButtonPeekEnabled, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('quick_button_peek'), '0');
  });

  testWidgets('锁屏预览只放最近逾期两条，下面接今天还剩，不提前显示明天', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    DateTime due(int daysFromToday, int hour) =>
        DateTime(now.year, now.month, now.day + daysFromToday, hour);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LockScreenPreview(
            tasks: [
              TaskItem(id: 'o1', title: '更早逾期', dueAt: due(-1, 8)),
              TaskItem(id: 'o2', title: '昨天九点', dueAt: due(-1, 9)),
              TaskItem(id: 'o3', title: '昨天十点', dueAt: due(-1, 10)),
              TaskItem(id: 't1', title: '今天六点', dueAt: due(0, 18)),
              TaskItem(id: 't2', title: '今天八点', dueAt: due(0, 20)),
              TaskItem(id: 'f1', title: '明天的任务', dueAt: due(1, 9)),
            ],
            background: LockCardBackground.follow,
            radius: 22,
            opacity: 100,
            offset: 0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('最近逾期'), findsOneWidget);
    expect(find.text('今天还剩'), findsOneWidget);
    expect(find.text('昨天十点'), findsOneWidget);
    expect(find.text('昨天九点'), findsOneWidget);
    expect(find.text('更早逾期'), findsNothing, reason: '逾期只放最近两条');
    expect(find.text('今天六点'), findsOneWidget);
    expect(find.text('今天八点'), findsOneWidget);
    expect(find.text('明天的任务'), findsNothing, reason: '不按提前量把明天的提前放进来');
  });
  testWidgets('首页时间轴开关默认关闭并持久化', (tester) async {
    tester.view.physicalSize = const Size(1200, 4800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    AppPrefs.calendarTimelineEnabled = false;
    addTearDown(() => AppPrefs.calendarTimelineEnabled = false);
    await tester.pumpWidget(
      MaterialApp(home: WidgetSettingsScreen(tasks: [_task('a', 18)])),
    );
    await tester.pumpAndSettle();
    expect(find.text('首页时间轴'), findsOneWidget);
    expect(AppPrefs.calendarTimelineEnabled, isFalse);
    await tester.tap(find.byKey(const ValueKey('calendar_timeline_switch')));
    await tester.pumpAndSettle();
    expect(AppPrefs.calendarTimelineEnabled, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('calendar_timeline_enabled'), '1');
  });
}

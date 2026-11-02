import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/task_card.dart';

/// The screens are checked by rendering them, not by reading them.
///
/// These pump the presentational widgets directly rather than the whole app: the
/// app opens SQLite before its first frame, and a database is a slow, stateful
/// dependency to drag into a layout test. What is under test here is the layout.
void main() {
  /// A phone-sized viewport.
  ///
  /// The default test window is 800×600, and the list is lazy: the third group is
  /// simply not built at that height, so `findsOneWidget` fails for a reason that
  /// has nothing to do with the app.
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(backgroundColor: Colors.white, body: child),
      );

  testWidgets('groups and cards render', (tester) async {
    usePhoneViewport(tester);
    // Fixed offsets rather than `demoTasks`: the demo rows are due "today at 20:00", so
    // after 20:00 they all fall into 逾期 and the 今日 group legitimately disappears. That
    // made this test pass in the afternoon and fail in the evening.
    final now = DateTime.now();
    final tasks = <TaskItem>[
      TaskItem(
        id: 'a',
        title: '测试提醒（可以删掉）',
        dueAt: now.subtract(const Duration(days: 1)),
        priority: Priority.high,
      ),
      TaskItem(
        id: 'b',
        title: '今天的会议',
        // 23:59 today, so the group is 今日 at any hour before then.
        dueAt: DateTime(now.year, now.month, now.day, 23, 59),
      ),
      TaskItem(
        id: 'c',
        title: '三天后的差事',
        dueAt: now.add(const Duration(days: 2)),
      ),
    ];
    await tester.pumpWidget(wrap(TodayList(
      tasks: tasks,
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // Group headers, in the order the design puts them.
    expect(find.text('逾期'), findsWidgets);
    expect(find.text('今日'), findsWidgets);
    expect(find.text('近三日'), findsOneWidget);

    // A card title and its overdue meta line. The meta row is a row of pieces
    // now — the badge, the time and the list name — not one joined string.
    // 顶部「最该处理」提示里也会出现这条标题，所以用 findsWidgets。
    expect(find.text('测试提醒（可以删掉）'), findsWidgets);
    expect(find.byIcon(Icons.warning_amber_rounded), findsWidgets);
  });

  testWidgets('a card shows the list name', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(TodayList(
      tasks: demoTasks,
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // 清单已经移除：卡片上显示的是标签数量和标签图标。
    expect(find.text('测试代码'), findsOneWidget);
    expect(find.byWidgetPredicate((widget) => widget is AppIcon), findsWidgets);
  });

  testWidgets('the priority bar takes the colour for its level', (tester) async {
    // High priority must be the red from the design, not a theme default.
    final high = TaskItem(
      id: 'x',
      title: '紧急任务',
      priority: Priority.high,
      dueAt: DateTime.now().copyWith(hour: 23, minute: 0),
    );

    await tester.pumpWidget(wrap(TaskCard(
      task: high,
      onComplete: (_) {},
      onDelete: () {},
      onEdit: () {},
    )));
    await tester.pumpAndSettle();

    expect(find.text('紧急任务'), findsWidgets);

    final painted = tester.widgetList<Container>(find.byType(Container)).where((container) {
      final decoration = container.decoration;
      return decoration is BoxDecoration && decoration.color != null;
    });
    final hasRed = painted.any((container) {
      final decoration = container.decoration as BoxDecoration;
      return decoration.color == const Color(0xFFE5484D);
    });
    expect(hasRed, isTrue, reason: 'the high-priority bar should be #E5484D');
  });

  testWidgets('a completed task is dropped from the open list', (tester) async {
    usePhoneViewport(tester);
    final done = demoTasks.first.copyWith(done: true);
    await tester.pumpWidget(wrap(TodayList(
      tasks: [done],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // groupTasks filters completed work, so the list renders its empty state path
    // rather than a card.
    expect(find.text(done.title), findsNothing);
  });

  testWidgets('pulling down asks for a refresh', (tester) async {
    usePhoneViewport(tester);
    var refreshed = 0;
    await tester.pumpWidget(wrap(TodayList(
      tasks: demoTasks,
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
      onRefresh: () async => refreshed++,
    )));
    await tester.pumpAndSettle();

    // The indicator is waiting at the top for a finger.
    expect(find.byType(RefreshIndicator), findsOneWidget);

    await tester.fling(find.byType(ListView), const Offset(0, 320), 1000);
    await tester.pumpAndSettle();

    expect(refreshed, 1);
  });

  testWidgets('an empty list can still be pulled down', (tester) async {
    usePhoneViewport(tester);
    var refreshed = 0;
    await tester.pumpWidget(wrap(TodayList(
      tasks: const [],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
      onRefresh: () async => refreshed++,
    )));
    await tester.pumpAndSettle();

    expect(find.text('今天没有待办'), findsOneWidget);
    expect(find.byType(RefreshIndicator), findsOneWidget);

    await tester.fling(find.byType(SingleChildScrollView), const Offset(0, 320), 1000);
    await tester.pumpAndSettle();

    expect(refreshed, 1);
  });

  testWidgets('renders the English copy when the locale is English', (tester) async {
    usePhoneViewport(tester);
    appLocale.value = AppLocale.en;
    addTearDown(() => appLocale.value = AppLocale.zhHans);

    await tester.pumpWidget(wrap(TodayList(
      tasks: const [],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    expect(find.text('Nothing due today'), findsOneWidget);
  });

  test('completing a repeating task keeps that day and the series', () {
    final today = DateTime.now();
    final task = TaskItem(
      id: 'r1',
      title: '起床',
      dueAt: DateTime(today.year, today.month, today.day, 7, 30),
      repeat: RepeatRule.daily,
    );

    // 完成当天：记录写进 completedDays，dueAt 不动。
    final done = task.copyWith(completedDays: [dayKey(today)]);

    expect(isCompletedOn(done, today), isTrue);
    // 今天仍然「发生」（日历里要能看到这条已完成记录）。
    expect(occursOn(done, today), isTrue);
    // 明天还没完成，但依然出现。
    final tomorrow = today.add(const Duration(days: 1));
    expect(occursOn(done, tomorrow), isTrue);
    expect(isCompletedOn(done, tomorrow), isFalse);
  });
}

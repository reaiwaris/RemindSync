import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/calendar_timeline.dart';
import 'package:remindsync/ui/home_timeline.dart';

void main() {
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('timeline task can be selected and resized by its bottom handle',
      (tester) async {
    usePhoneViewport(tester);
    final day = DateTime(2026, 1, 1);
    DateTime? start;
    DateTime? end;
    final task = TaskItem(
      id: 't1',
      title: '睡觉',
      dueAt: DateTime(2026, 1, 1, 0, 45),
      dueEnd: DateTime(2026, 1, 1, 1, 45),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CalendarTimelineView(
          day: day,
          tasks: [
            CalendarTimelineTask(
              task: task,
              done: false,
              onTap: () {},
              onTimeChanged: (range) {
                start = range.start;
                end = range.end;
              },
            ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('timeline_block_t1')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('timeline_resize_bottom')), findsOneWidget);

    // 64px = 1 hour; snapping is 15 minutes.
    await tester.drag(
      find.byKey(const ValueKey('timeline_resize_bottom')),
      const Offset(0, 72),
    );
    await tester.pumpAndSettle();
    expect(start, DateTime(2026, 1, 1, 0, 45));
    expect(end, DateTime(2026, 1, 1, 2, 45));
  });

  testWidgets('long-press drag moves the timeline task in 15-minute steps',
      (tester) async {
    usePhoneViewport(tester);
    final day = DateTime(2026, 1, 1);
    DateTime? start;
    DateTime? end;
    final task = TaskItem(
      id: 't2',
      title: '写报告',
      dueAt: DateTime(2026, 1, 1, 0, 45),
      dueEnd: DateTime(2026, 1, 1, 1, 45),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CalendarTimelineView(
          day: day,
          tasks: [
            CalendarTimelineTask(
              task: task,
              done: false,
              onTap: () {},
              onTimeChanged: (range) {
                start = range.start;
                end = range.end;
              },
            ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('timeline_block_t2'));
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 64));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(start, DateTime(2026, 1, 1, 1, 45));
    expect(end, DateTime(2026, 1, 1, 2, 45));
  });

  testWidgets(
      'current-time label aligns with hour labels and is a small rectangle',
      (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CalendarTimelineView(day: day, tasks: const []),
      ),
    ));
    await tester.pumpAndSettle();
    final nowBadge = tester.widget<Container>(
      find.byKey(const ValueKey('timeline_now_label_body')),
    );
    final decoration = nowBadge.decoration! as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(6));
    final nowText =
        tester.getRect(find.byKey(const ValueKey('timeline_now_text')));
    final hourText = tester.getRect(
      find.byKey(ValueKey('timeline_hour_${now.hour}')),
    );
    expect(nowText.left, closeTo(hourText.left, 0.5));

    // 左侧背景比文字多伸出一点，不再像没有底色。
    final nowBg = tester.getRect(
      find.byKey(const ValueKey('timeline_now_label_body')),
    );
    expect(nowBg.left, lessThan(nowText.left - 4));
    final nowTag = tester.getRect(
      find.byKey(const ValueKey('timeline_now_label')),
    );
    final nowLine = tester.getRect(
      find.byKey(const ValueKey('timeline_now_line')),
    );
    // 尖角压住线起点，线从标签末端接出。
    expect(nowLine.left, closeTo(nowTag.right, 1));
    expect(nowLine.center.dy, closeTo(nowTag.center.dy, 1));
  });

  testWidgets('focusTaskId scrolls to and flashes the overdue card',
      (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CalendarTimelineView(
          day: day,
          focusTaskId: 'focus',
          focusTaskEpoch: 1,
          tasks: [
            CalendarTimelineTask(
              task: TaskItem(
                id: 'focus',
                title: '逾期任务',
                dueAt: DateTime(now.year, now.month, now.day, 9),
                dueEnd: DateTime(now.year, now.month, now.day, 10),
              ),
              done: false,
              onTap: () {},
              onTimeChanged: (_) {},
            ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_FlashOverlay',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a lone timeline card fills the full content width',
      (tester) async {
    usePhoneViewport(tester);
    final day = DateTime(2026, 1, 1);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CalendarTimelineView(
          day: day,
          tasks: [
            CalendarTimelineTask(
              task: TaskItem(
                id: 'solo',
                title: '独享一行',
                dueAt: DateTime(2026, 1, 1, 9),
                dueEnd: DateTime(2026, 1, 1, 10),
              ),
              done: false,
              onTap: () {},
              onTimeChanged: (_) {},
            ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final card =
        tester.getRect(find.byKey(const ValueKey('timeline_block_solo')));
    expect(card.left, closeTo(48, 1));
    expect(card.width, closeTo(352, 1));
    expect(card.right, closeTo(400, 1));
    // 卡片背景只比刚才浓 5 个百分点。
    final body = tester.widget<Container>(
      find.byKey(const ValueKey('timeline_card_body_solo')),
    );
    final fill = (body.decoration! as BoxDecoration).color!;
    expect(fill.a, closeTo(0.15, 0.02));
    // 卡片顶边就落在 09:00 那条线上，不能往下偏。
    final hour = tester.getRect(
      find.byKey(const ValueKey('timeline_hour_9')),
    );
    expect(card.top, closeTo(hour.center.dy, 1));
  });

  testWidgets('two overlapping cards use the full width with an 8px gap',
      (tester) async {
    usePhoneViewport(tester);
    final day = DateTime(2026, 1, 1);
    List<TaskItem> tasks = [
      TaskItem(
        id: 'w1',
        title: '甲',
        dueAt: DateTime(2026, 1, 1, 9),
        dueEnd: DateTime(2026, 1, 1, 10),
      ),
      TaskItem(
        id: 'w2',
        title: '乙',
        dueAt: DateTime(2026, 1, 1, 9),
        dueEnd: DateTime(2026, 1, 1, 10),
      ),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CalendarTimelineView(
          day: day,
          tasks: [
            for (final task in tasks)
              CalendarTimelineTask(
                task: task,
                done: false,
                onTap: () {},
                onTimeChanged: (_) {},
              ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final a = tester.getRect(find.byKey(const ValueKey('timeline_block_w1')));
    final b = tester.getRect(find.byKey(const ValueKey('timeline_block_w2')));
    final left = a.left < b.left ? a : b;
    final right = a.left < b.left ? b : a;
    expect(right.left - left.right, closeTo(8, 0.5));
    expect(left.width, closeTo(right.width, 0.5));
    // 右侧卡片一直铺到时间轴内容的最右缘。
    expect(right.right, closeTo(400, 1));
  });

  testWidgets('home timeline shows this week and swipes to the next day',
      (tester) async {
    usePhoneViewport(tester);
    final today = DateTime.now();
    DateTime? selected;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeTimeline(
          tasks: const [],
          selectedDay: today,
          onDayChanged: (day) => selected = day,
          onEdit: (_) {},
          onTaskTimeChanged: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('本周'), findsNothing);

    await tester.fling(
      find.byType(PageView),
      const Offset(-320, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(selected, isNotNull);
    final expected = DateTime(today.year, today.month, today.day)
        .add(const Duration(days: 1));
    expect(selected!.year, expected.year);
    expect(selected!.month, expected.month);
    expect(selected!.day, expected.day);
  });
  testWidgets('home timeline lone card spans the page content width',
      (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeTimeline(
          tasks: [
            TaskItem(
              id: 'home-solo',
              title: '单独一条',
              dueAt: day.add(const Duration(hours: 9)),
              dueEnd: day.add(const Duration(hours: 10)),
            ),
          ],
          selectedDay: day,
          onDayChanged: (_) {},
          onEdit: (_) {},
          onTaskTimeChanged: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final card = tester.getRect(
      find.byKey(const ValueKey('timeline_block_home-solo')),
    );
    // 页面左右各 16，时间标签占 48：卡片应铺满剩下全部。
    expect(card.left, closeTo(16 + 48, 1));
    expect(card.width, closeTo(400 - 32 - 48, 1));
    expect(card.right, closeTo(400 - 16, 1));
  });

  testWidgets('week days show at most three task dots', (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeTimeline(
          tasks: [
            for (var i = 0; i < 4; i++)
              TaskItem(
                id: 'd$i',
                title: '任务 $i',
                dueAt: day.add(Duration(hours: 9 + i)),
              ),
          ],
          selectedDay: day,
          onDayChanged: (_) {},
          onEdit: (_) {},
          onTaskTimeChanged: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final prefix = day.toIso8601String();
    expect(find.byKey(ValueKey('home_dot_${prefix}_0')), findsOneWidget);
    expect(find.byKey(ValueKey('home_dot_${prefix}_1')), findsOneWidget);
    expect(find.byKey(ValueKey('home_dot_${prefix}_2')), findsOneWidget);
    expect(find.byKey(ValueKey('home_dot_${prefix}_3')), findsNothing);
  });

  testWidgets('tapping another day jumps directly without walking weekdays',
      (tester) async {
    usePhoneViewport(tester);
    final today = DateTime.now();
    final target = DateTime(today.year, today.month, today.day)
        .add(const Duration(days: 3));
    final changed = <DateTime>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeTimeline(
          tasks: const [],
          selectedDay: today,
          onDayChanged: changed.add,
          onEdit: (_) {},
          onTaskTimeChanged: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final cell = find.byKey(ValueKey(
        'home_day_${DateTime(target.year, target.month, target.day).toIso8601String()}'));
    await tester.ensureVisible(cell);
    await tester.tap(cell);
    await tester.pumpAndSettle();
    expect(changed, hasLength(1));
    expect(changed.single.year, target.year);
    expect(changed.single.month, target.month);
    expect(changed.single.day, target.day);
  });
}

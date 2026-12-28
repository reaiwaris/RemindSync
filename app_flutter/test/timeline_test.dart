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
    expect(find.text('本周'), findsOneWidget);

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

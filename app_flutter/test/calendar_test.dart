import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/calendar_timeline.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';
import 'package:remindsync/ui/task_card.dart';

/// The calendar screen is the one piece of the UI whose correctness is mostly
/// geometric: the grid opens and closes between the two bars, the day list is a
/// scrolling area of its own, and the two of them are told apart by where the
/// finger is. These tests render it and move the finger around.
void main() {
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(backgroundColor: Colors.white, body: child),
      );

  /// How tall the month grid currently is: 400 for the whole month, 92 for a
  /// single week.
  double gridHeight(WidgetTester tester) =>
      tester.getSize(find.byKey(const Key('calendar_grid'))).height;

  /// The day's list, which scrolls only when it has more to show than fits.
  ScrollableState listScrollable(WidgetTester tester) =>
      tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );

  testWidgets('the grid starts open and shows the weekday row', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    // Weekday labels come from the grid.
    for (final label in ['一', '二', '三', '四', '五', '六', '日']) {
      expect(find.text(label), findsWidgets);
    }
    expect(gridHeight(tester), closeTo(400, 1));
    expect(find.text('这天没有安排'), findsOneWidget);
  });

  testWidgets('a vertical drag on the grid switches between month and week',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    expect(gridHeight(tester), closeTo(400, 1));

    // Pushing the grid up rolls the month into a single week.
    await tester.drag(find.text('一'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(92, 1));

    // And pulling it down opens it again.
    await tester.drag(find.text('一'), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(400, 1));
  });

  testWidgets('a horizontal swipe on the grid changes the month',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final now = DateTime.now();
    expect(find.text('${now.year}年${now.month}月'), findsOneWidget);

    // Swipe left on the grid: next month.
    await tester.fling(find.text('一'), const Offset(-320, 0), 900);
    await tester.pumpAndSettle();

    final next = DateTime(now.year, now.month + 1, 1);
    expect(find.text('${next.year}年${next.month}月'), findsOneWidget);
  });

  testWidgets('a swipe in the closed week moves to the next week',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    // Close the grid into a week first.
    await tester.drag(find.text('一'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(92, 1));

    final today = DateTime.now();
    expect(find.text('${today.month}月${today.day}日'), findsOneWidget);

    // Swipe left on the week strip: the same weekday one week later.
    await tester.fling(find.text('一'), const Offset(-320, 0), 900);
    await tester.pumpAndSettle();

    final next = today.add(const Duration(days: 7));
    expect(find.text('${next.month}月${next.day}日'), findsOneWidget);
  });

  testWidgets('a swipe in the closed week moves back a week', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    await tester.drag(find.text('一'), const Offset(0, -120));
    await tester.pumpAndSettle();

    final today = DateTime.now();
    await tester.fling(find.text('一'), const Offset(320, 0), 900);
    await tester.pumpAndSettle();

    final previous = today.subtract(const Duration(days: 7));
    expect(find.text('${previous.month}月${previous.day}日'), findsOneWidget);
  });

  testWidgets('swiping the day list moves to the next day', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final today = DateTime.now();
    expect(find.text('${today.month}月${today.day}日'), findsOneWidget);

    // Swipe left on the day's block: the day after.
    await tester.fling(
        find.text('${today.month}月${today.day}日'), const Offset(-320, 0), 900);
    await tester.pumpAndSettle();

    final next = today.add(const Duration(days: 1));
    expect(find.text('${next.month}月${next.day}日'), findsOneWidget);
  });

  testWidgets('swiping the day list to the right moves to the previous day',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final today = DateTime.now();

    // Swipe right on the day's block: the day before.
    await tester.fling(
        find.text('${today.month}月${today.day}日'), const Offset(320, 0), 900);
    await tester.pumpAndSettle();

    final previous = today.subtract(const Duration(days: 1));
    expect(find.text('${previous.month}月${previous.day}日'), findsOneWidget);
  });

  testWidgets('the day that is coming in is on screen while the finger is down',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final today = DateTime.now();
    final next = today.add(const Duration(days: 1));

    final gesture = await tester.startGesture(
        tester.getCenter(find.text('${today.month}月${today.day}日')));
    await gesture.moveBy(const Offset(-200, 0));
    await gesture.moveBy(const Offset(-200, 0));
    await tester.pump();

    // The incoming day is rendered while the finger is still down: the content is
    // replaced in real time, not after the gesture ends.
    expect(find.text('${next.month}月${next.day}日'), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('${next.month}月${next.day}日'), findsOneWidget);
  });

  testWidgets('the grid follows the day when the swipe crosses a month',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final now = DateTime.now();

    // Walk to the last day of the month: every swipe is one day forward.
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day - now.day;
    for (var i = 0; i < daysInMonth; i++) {
      await tester.fling(find.text('${now.month}月${now.day + i}日'),
          const Offset(-320, 0), 900);
      await tester.pumpAndSettle();
    }

    // The last day of the month is in focus; the grid still shows this month.
    expect(find.text('${now.year}年${now.month}月'), findsOneWidget);

    // One more day forward and the grid has to follow into the next month.
    await tester.fling(find.text('${now.month}月${now.day + daysInMonth}日'),
        const Offset(-320, 0), 900);
    await tester.pumpAndSettle();

    final next = DateTime(now.year, now.month + 1, 1);
    expect(find.text('${next.year}年${next.month}月'), findsOneWidget);
  });

  testWidgets('the date and the add button stay on screen', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final today = DateTime.now();
    expect(find.text('${today.month}月${today.day}日'), findsOneWidget);
    expect(find.text('添加'), findsOneWidget);

    // Closing the grid leaves the headline where it is.
    await tester.drag(find.text('一'), const Offset(0, -120));
    await tester.pumpAndSettle();

    expect(find.text('${today.month}月${today.day}日'), findsOneWidget);
    expect(find.text('添加'), findsOneWidget);
  });

  testWidgets('a short day does not scroll at all', (tester) async {
    usePhoneViewport(tester);

    // Three tasks on one day: the list is shorter than the screen.
    final today = DateTime.now();
    final due = DateTime(today.year, today.month, today.day, 10);
    await tester.pumpWidget(wrap(CalendarScreen(
      tasks: [
        for (var i = 0; i < 3; i++)
          TaskItem(id: '$i', title: '任务 $i', dueAt: due),
      ],
    )));
    await tester.pumpAndSettle();

    // The grid is still the whole month: looking at a short day does not roll
    // the month up as a side effect.
    expect(gridHeight(tester), closeTo(400, 1));

    // And the list has nothing to scroll to.
    final scrollable = listScrollable(tester);
    expect(
      scrollable.position.maxScrollExtent - scrollable.position.pixels,
      lessThan(1.0),
    );
  });

  testWidgets('with the month open the list never scrolls: the drag folds it',
      (tester) async {
    usePhoneViewport(tester);

    final today = DateTime.now();
    final due = DateTime(today.year, today.month, today.day, 10);
    await tester.pumpWidget(wrap(CalendarScreen(
      tasks: [
        for (var i = 0; i < 30; i++)
          TaskItem(id: '$i', title: '任务 $i', dueAt: due),
      ],
    )));
    await tester.pumpAndSettle();

    final scrollable = listScrollable(tester);
    expect(scrollable.position.maxScrollExtent, greaterThan(400),
        reason: '这一天确实有三十条，够长到能滚');

    // 月份开着的时候，手指在清单上往上推只有一个含义：把月份折起来。
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(92, 1));
    expect(scrollable.position.pixels, 0);

    // 折起来之后，同一片清单才自己滚，月份不动。
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(100));
    expect(gridHeight(tester), closeTo(92, 1));
  });

  testWidgets('the today button goes back to today', (tester) async {
    usePhoneViewport(tester);
    final key = GlobalKey<CalendarScreenState>();
    await tester.pumpWidget(wrap(CalendarScreen(key: key, tasks: [])));
    await tester.pumpAndSettle();

    // Move away from today first: a whole month forward.
    await tester.fling(find.text('一'), const Offset(-320, 0), 900);
    await tester.pumpAndSettle();
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1, 1);
    expect(find.text('${next.year}年${next.month}月'), findsOneWidget);

    // The "今" button brings today back and opens the grid up around it again.
    key.currentState!.goToToday();
    await tester.pumpAndSettle();

    expect(find.text('${now.year}年${now.month}月'), findsOneWidget);
    expect(find.text('${now.month}月${now.day}日'), findsOneWidget);
    expect(gridHeight(tester), closeTo(400, 1));
  });

  testWidgets('the fold works anywhere on the page, not only on the grid',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final today = DateTime.now();
    expect(gridHeight(tester), closeTo(400, 1));

    // The finger lands on the day's headline, below the grid: the month still
    // folds away.
    await tester.drag(
        find.text('${today.month}月${today.day}日'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(92, 1));

    // And pulling the month title down opens it again.
    await tester.drag(
        find.text('${today.year}年${today.month}月'), const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(400, 1));
  });

  testWidgets('a swipe below the list still moves to the next day',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final today = DateTime.now();

    // The empty area under the day's list belongs to the day's block, so a swipe
    // there changes the day just like a swipe on the headline does.
    final empty = find.text('这天没有安排');
    await tester.fling(empty, const Offset(-320, 0), 900);
    await tester.pumpAndSettle();

    final next = today.add(const Duration(days: 1));
    expect(find.text('${next.month}月${next.day}日'), findsOneWidget);
  });

  testWidgets('the selected day is a solid disc with the number on top',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(const CalendarScreen(tasks: [])));
    await tester.pumpAndSettle();

    final today = DateTime.now();
    // The number of the day in focus is painted in the colour of the page, so it
    // reads as a white number inside the ink disc.
    // 同一个日号可能同时出现在上月/下月的补格里，所以看「其中有一个是白字」，
    // 而不是第一个匹配——这跟今天几号无关，测试不会因为日期变了就红。
    final colors = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(CalendarScreen),
            matching: find.text('${today.day}'),
          ),
        )
        .map((text) => text.style?.color);
    expect(colors, contains(const Color(0xFFFFFFFF)));
  });

  testWidgets("the day's list is there while the month is open",
      (tester) async {
    usePhoneViewport(tester);

    final today = DateTime.now();
    final due = DateTime(today.year, today.month, today.day, 10);
    await tester.pumpWidget(wrap(CalendarScreen(
      tasks: [
        for (var i = 0; i < 3; i++)
          TaskItem(id: '$i', title: '任务 $i', dueAt: due),
      ],
    )));
    await tester.pumpAndSettle();

    // The month is open, and the list below it is not a sliver: it fills the
    // whole lower block. The bottom bar is reserved by the list itself, not
    // cut out of its view.
    expect(gridHeight(tester), closeTo(400, 1));
    final region = tester.getSize(find.byKey(const Key('calendar_day_region')));
    final list = tester.getSize(find.byType(ListView));
    expect(list.height, closeTo(region.height, 1));

    // And the first card is really on screen, not clipped away.
    final card = tester.getRect(find.byType(TaskCard).first);
    final listRect = tester.getRect(find.byType(ListView));
    expect(card.top, greaterThanOrEqualTo(listRect.top));
    expect(card.bottom, lessThanOrEqualTo(listRect.bottom));
  });

  testWidgets('a short list does not swallow the fold: up folds, down opens',
      (tester) async {
    usePhoneViewport(tester);

    final today = DateTime.now();
    final due = DateTime(today.year, today.month, today.day, 10);
    await tester.pumpWidget(wrap(CalendarScreen(
      tasks: [
        for (var i = 0; i < 3; i++)
          TaskItem(id: '$i', title: '任务 $i', dueAt: due),
      ],
    )));
    await tester.pumpAndSettle();

    expect(gridHeight(tester), closeTo(400, 1));

    // Pushing up on the list folds the month away.
    await tester.drag(find.byType(TaskCard).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(92, 1));

    // Once it is folded, pushing up again does nothing at all: there is no
    // month left to fold, and the list has nothing to scroll.
    await tester.drag(find.byType(TaskCard).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(92, 1));

    // Pulling down brings the month back.
    await tester.drag(find.byType(TaskCard).first, const Offset(0, 120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(400, 1));
  });

  testWidgets('a long list does not take the drag until the month is folded',
      (tester) async {
    usePhoneViewport(tester);

    final today = DateTime.now();
    final due = DateTime(today.year, today.month, today.day, 10);
    await tester.pumpWidget(wrap(CalendarScreen(
      tasks: [
        for (var i = 0; i < 30; i++)
          TaskItem(id: '$i', title: '任务 $i', dueAt: due),
      ],
    )));
    await tester.pumpAndSettle();

    final scrollable = listScrollable(tester);
    expect(scrollable.position.maxScrollExtent, greaterThan(400));

    // 清单够长，可是月份还开着：这一下往上推属于折叠，清单一条都不动。
    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, 0);
    expect(gridHeight(tester), closeTo(92, 1), reason: '那一下竖拉属于折叠，不属于清单');
  });

  testWidgets('pulling the top of a long list brings the month back',
      (tester) async {
    usePhoneViewport(tester);

    final today = DateTime.now();
    final due = DateTime(today.year, today.month, today.day, 10);
    await tester.pumpWidget(wrap(CalendarScreen(
      tasks: [
        for (var i = 0; i < 30; i++)
          TaskItem(id: '$i', title: '任务 $i', dueAt: due),
      ],
    )));
    await tester.pumpAndSettle();

    // Fold the month away first.
    await tester.drag(find.text('一'), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(92, 1));

    // The list is at its top and the finger pulls further down: the month comes
    // back, and it comes back all the way.
    await tester.drag(find.byType(ListView), const Offset(0, 160));
    await tester.pumpAndSettle();
    expect(gridHeight(tester), closeTo(400, 1));
  });
  testWidgets('long-press toggle only works after the timeline switch is on',
      (tester) async {
    usePhoneViewport(tester);
    AppPrefs.calendarTimelineEnabled = false;
    addTearDown(() => AppPrefs.calendarTimelineEnabled = false);
    final key = GlobalKey<CalendarScreenState>();
    await tester.pumpWidget(wrap(CalendarScreen(key: key, tasks: const [])));
    await tester.pumpAndSettle();

    expect(find.byType(CalendarTimelineView), findsNothing);
    key.currentState!.toggleTimeline();
    await tester.pumpAndSettle();
    expect(find.byType(CalendarTimelineView), findsNothing,
        reason: '开关默认关闭时，长按不应切进时间轴');

    AppPrefs.calendarTimelineEnabled = true;
    key.currentState!.toggleTimeline();
    await tester.pumpAndSettle();
    expect(find.byType(CalendarTimelineView), findsOneWidget);

    // 再长按一次切回普通视图。
    key.currentState!.toggleTimeline();
    await tester.pumpAndSettle();
    expect(find.byType(CalendarTimelineView), findsNothing);
  });
}

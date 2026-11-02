import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/swipe_coordinator.dart';
import 'package:remindsync/ui/task_card.dart';

/// Surface width used by every case: 360 − 2×16 padding = 328, so the 60 % commit
/// point is 196.8px and the 40 % open point is 131.2px.
TaskItem _task(String id, {String title = '写周报', RepeatRule repeat = RepeatRule.none}) {
  return TaskItem(
    id: id,
    title: title,
    dueAt: DateTime(2026, 10, 20, 18),
    repeat: repeat,
  );
}

/// A task that is already done: the right swipe on it puts it back.
TaskItem _doneTask(String id, {String title = '写周报'}) {
  return TaskItem(
    id: id,
    title: title,
    dueAt: DateTime(2026, 10, 20, 18),
    done: true,
    completedAt: DateTime(2026, 10, 20, 19),
  );
}

Widget _host({required List<Widget> cards}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 360,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: cards,
        ),
      ),
    ),
  );
}

/// The card's current horizontal offset, read off the translated layer.
double _offsetOf(WidgetTester tester, String id) {
  final transform = tester.widget<Transform>(
    find.byKey(ValueKey('task_card_offset_$id')),
  );
  return transform.transform.getTranslation().x;
}

void main() {
  setUp(() {
    // The coordinator is global state; a leaked owner would make an unrelated test
    // start with a card already "open".
    SwipeCoordinator.active.value = null;
  });

  testWidgets('a right swipe past 60% completes the task and folds the row away',
      (tester) async {
    bool? completed;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _task('a'), onComplete: (v) => completed = v, onDelete: () {}, onEdit: () {})],
    ));

    final card = find.byType(TaskCard);
    // 230 > 60 % of 328 (196.8); slow enough that the fling velocity stays low and
    // the assertion is about the threshold, not about momentum.
    await tester.timedDrag(card, const Offset(230, 0), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(completed, isTrue);
    // The row is still in the tree (the host keeps it) and must come back unfolded
    // rather than stay at zero height.
    final size = tester.getSize(card);
    expect(size.height, greaterThan(20));
    expect(_offsetOf(tester, 'a'), moreOrLessEquals(0, epsilon: 0.5));
  });

  testWidgets('a short right swipe springs back and does not complete', (tester) async {
    bool? completed;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _task('b'), onComplete: (v) => completed = v, onDelete: () {}, onEdit: () {})],
    ));

    await tester.timedDrag(find.byType(TaskCard), const Offset(90, 0), const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(completed, isNull);
    expect(_offsetOf(tester, 'b'), moreOrLessEquals(0, epsilon: 0.5));
    // The swipe never arms a destructive action.
    expect(find.byKey(const ValueKey('task_action_delete')), findsNothing);
  });

  testWidgets('a right swipe on a finished task shows a return arrow, not a tick',
      (tester) async {
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _doneTask('g'), onComplete: (_) {}, onDelete: () {}, onEdit: () {})],
    ));
    await tester.pumpAndSettle();

    // Hold the card half way to the right, so the mark under it is on screen.
    // The first move is what the gesture recogniser spends on deciding that this
    // is a drag at all, so the card needs a second one to travel.
    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(TaskCard)));
    await gesture.moveBy(const Offset(60, 0));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();

    expect(find.byKey(const ValueKey('task_action_undo')), findsOneWidget);
    expect(find.byKey(const ValueKey('task_action_complete')), findsNothing);

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a right swipe on a finished task puts it back into the open list',
      (tester) async {
    bool? completed;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _doneTask('h'), onComplete: (v) => completed = v, onDelete: () {}, onEdit: () {})],
    ));
    await tester.pumpAndSettle();

    await tester.timedDrag(find.byType(TaskCard), const Offset(230, 0), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    // A finished task is not finished any more: the swipe takes it back.
    expect(completed, isFalse);
  });

  testWidgets('a left swipe of about 40% opens the task and the row goes back to rest',
      (tester) async {
    var edits = 0;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _task('c'), onComplete: (_) {}, onDelete: () {}, onEdit: () => edits++)],
    ));

    // 170 on the finger: the card itself travels ~140, which is past 40 % of 328
    // (131.2). The gesture recogniser eats the first few pixels of every drag.
    await tester.timedDrag(find.byType(TaskCard), const Offset(-170, 0), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(edits, 1, reason: 'the left swipe opens the same sheet a tap used to open');
    // The row never hangs open.
    expect(_offsetOf(tester, 'c'), moreOrLessEquals(0, epsilon: 0.5));
    // And the swipe offers no destructive action at all.
    expect(find.byKey(const ValueKey('task_action_delete')), findsNothing);
  });

  testWidgets('a left swipe short of 40% opens nothing', (tester) async {
    var edits = 0;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _task('c40'), onComplete: (_) {}, onDelete: () {}, onEdit: () => edits++)],
    ));

    // 120 on the finger: the card travels ~90, short of the 40 % mark.
    await tester.timedDrag(find.byType(TaskCard), const Offset(-120, 0), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    expect(edits, 0, reason: 'editing opens at 40 %, not before');
  });

  testWidgets('a short left swipe shows the edit block but opens nothing',
      (tester) async {
    var edits = 0;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _task('c2'), onComplete: (_) {}, onDelete: () {}, onEdit: () => edits++)],
    ));

    // 110 < 40 % of 328 (131.2): the row travels, the edit block shows, nothing opens.
    await tester.timedDrag(find.byType(TaskCard), const Offset(-110, 0), const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.byKey(const ValueKey('task_action_edit')), findsOneWidget);
    expect(edits, 0);

    await tester.pumpAndSettle();
    expect(edits, 0);
    expect(_offsetOf(tester, 'c2'), moreOrLessEquals(0, epsilon: 0.5));
  });

  testWidgets('tapping a card opens nothing', (tester) async {
    var edits = 0;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _task('g'), onComplete: (_) {}, onDelete: () {}, onEdit: () => edits++)],
    ));

    await tester.tap(find.byType(TaskCard));
    await tester.pumpAndSettle();

    expect(edits, 0, reason: 'a tap must not throw a sheet over the list');
  });

  testWidgets('only one card is swiped at a time: a second drag puts the first back',
      (tester) async {
    await tester.pumpWidget(_host(cards: [
      TaskCard(task: _task('d1', title: '第一件'), onComplete: (_) {}, onDelete: () {}, onEdit: () {}),
      const SizedBox(height: 10),
      TaskCard(task: _task('d2', title: '第二件'), onComplete: (_) {}, onDelete: () {}, onEdit: () {}),
    ]));

    // Hold the first card mid-drag…
    final first = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('task_card_offset_d1'))),
    );
    // The first move is eaten by the touch slop, the second one is the drag.
    await first.moveBy(const Offset(-40, 0));
    await first.moveBy(const Offset(-120, 0));
    await tester.pump();
    expect(_offsetOf(tester, 'd1'), lessThan(-50));

    // …and drag the second one. The first has to go home.
    final second = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('task_card_offset_d2'))),
    );
    await second.moveBy(const Offset(-40, 0));
    await second.moveBy(const Offset(-120, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(_offsetOf(tester, 'd1'), moreOrLessEquals(0, epsilon: 0.5));
    expect(_offsetOf(tester, 'd2'), lessThan(-50));
    expect(SwipeCoordinator.active.value, 'd2');

    await second.up();
    await first.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a delete confirmed elsewhere dissolves the card and then removes it',
      (tester) async {
    var deleted = 0;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _task('e'), onComplete: (_) {}, onDelete: () => deleted++, onEdit: () {})],
    ));

    // The detail sheet asks the card to dissolve rather than removing the row
    // outright, so the list can close the gap.
    final accepted = TaskCardFx.requestDelete('e');
    expect(accepted, isTrue);

    // Mid-flight the row has not been removed yet.
    await tester.pump(const Duration(milliseconds: 120));
    expect(deleted, 0);

    await tester.pumpAndSettle();
    expect(deleted, 1);
  });

  testWidgets('tapping a revealed card closes it instead of opening the editor',
      (tester) async {
    var edits = 0;
    await tester.pumpWidget(_host(
      cards: [TaskCard(task: _task('f'), onComplete: (_) {}, onDelete: () {}, onEdit: () => edits++)],
    ));

    await tester.timedDrag(find.byType(TaskCard), const Offset(-110, 0), const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('task_card_offset_f')));
    await tester.pumpAndSettle();

    expect(edits, 0, reason: 'a tap must never open the task');
    expect(_offsetOf(tester, 'f'), moreOrLessEquals(0, epsilon: 0.5));
  });
}

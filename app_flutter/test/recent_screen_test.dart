import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/recent_screen.dart';
import 'package:remindsync/ui/task_card.dart';

TaskItem _done(String id, {Duration ago = const Duration(hours: 2)}) {
  return TaskItem(
    id: id,
    title: '任务 $id',
    done: true,
    dueAt: DateTime.now().subtract(ago),
    completedAt: DateTime.now().subtract(ago),
  );
}

Widget _host(Widget child) {
  return MaterialApp(
    home: Scaffold(
      backgroundColor: Colors.white,
      body: SizedBox(width: 360, child: child),
    ),
  );
}

Widget _page(
  List<TaskItem> tasks, {
  void Function(TaskItem)? onReopen,
  void Function(TaskItem)? onOpen,
}) {
  return _host(RecentScreen(
    tasks: tasks,
    onReopen: onReopen ?? (_) {},
    onOpen: onOpen ?? (_) {},
  ));
}

void main() {
  test('the recent list holds the tasks finished in the last seven days', () {
    final now = DateTime.now();
    final tasks = [
      _done('a'),
      _done('b', ago: const Duration(days: 2, hours: 3)),
      // 六天前完成的：还在这一周里。
      _done('c', ago: const Duration(days: 6)),
      // 八天前完成的：太久了，不算「近期」。
      _done('d', ago: const Duration(days: 8)),
      // 还没完成的：不在这个列表里。
      TaskItem(id: 'e', title: '还没做', dueAt: now),
      // 做完了但没有完成时间（老数据）：不知道什么时候完成的，不列。
      const TaskItem(id: 'f', title: '老数据', done: true),
    ];

    final recent = RecentScreen.recentCompleted(tasks);
    expect([for (final task in recent) task.id], ['a', 'b', 'c']);
  });

  testWidgets('the page lists the finished tasks and their completion time',
      (tester) async {
    await tester.pumpWidget(_page([_done('a'), _done('b', ago: const Duration(days: 1))]));
    await tester.pumpAndSettle();

    expect(find.text('近期完成'), findsOneWidget);
    expect(find.text('任务 a'), findsOneWidget);
    expect(find.text('任务 b'), findsOneWidget);
    // 完成的时间写出来，而不是原本的截止时间。
    expect(find.textContaining(RegExp(r'\d{2}:\d{2} 完成')), findsNWidgets(2));
  });

  testWidgets('a left swipe puts a finished task back into the open list',
      (tester) async {
    final reopened = <String>[];
    await tester.pumpWidget(_page([_done('a')], onReopen: (task) => reopened.add(task.id)));
    await tester.pumpAndSettle();

    // 170 on the finger: the card travels ~140, past the 40 % mark of 328.
    await tester.timedDrag(
      find.byType(TaskCard),
      const Offset(-170, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();

    expect(reopened, ['a']);
  });

  testWidgets('a right swipe opens the details instead of changing the state',
      (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(_page([_done('a')], onOpen: (task) => opened.add(task.id)));
    await tester.pumpAndSettle();

    await tester.timedDrag(
      find.byType(TaskCard),
      const Offset(230, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();

    expect(opened, ['a']);
    // The row stays where it is.
    final transform = tester.widget<Transform>(
      find.byKey(const ValueKey('task_card_offset_a')),
    );
    expect(transform.transform.getTranslation().x, moreOrLessEquals(0, epsilon: 0.5));
  });

  testWidgets('the left swipe shows a return arrow, the right one an eye',
      (tester) async {
    await tester.pumpWidget(_page([_done('a')]));
    await tester.pumpAndSettle();

    // Hold the card half way to the right, so the mark under it is on screen.
    // The first move is what the gesture recogniser spends on deciding that this
    // is a drag at all, so the card needs a second one to travel.
    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(TaskCard)));
    await gesture.moveBy(const Offset(60, 0));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();

    expect(find.byKey(const ValueKey('task_action_right')), findsOneWidget);
    expect(find.byKey(const ValueKey('task_action_undo')), findsNothing);
    expect(find.byKey(const ValueKey('task_action_complete')), findsNothing);

    await gesture.up();
    await tester.pumpAndSettle();

    // And the other way round: the left swipe carries the return arrow.
    final left =
        await tester.startGesture(tester.getCenter(find.byType(TaskCard)));
    await left.moveBy(const Offset(-60, 0));
    await left.moveBy(const Offset(-60, 0));
    await tester.pump();

    expect(find.byKey(const ValueKey('task_action_edit')), findsOneWidget);

    await left.up();
    await tester.pumpAndSettle();
  });

  testWidgets('an empty recent list says so', (tester) async {
    await tester.pumpWidget(_page(const []));
    await tester.pumpAndSettle();

    expect(find.text('这七天还没有完成的任务'), findsOneWidget);
  });
}

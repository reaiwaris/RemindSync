import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';

void main() {
  test('只取三天内、未点掉的逾期条目（含重复任务的当前这次）', () {
    final now = DateTime(2026, 12, 28, 16);
    TaskItem task(
      String id,
      DateTime due, {
      bool done = false,
      RepeatRule repeat = RepeatRule.none,
    }) =>
        TaskItem(id: id, title: id, dueAt: due, done: done, repeat: repeat);

    final tasks = [
      task('today', DateTime(2026, 12, 28, 9)),
      task('three-days', DateTime(2026, 12, 25, 9)),
      task('too-old', DateTime(2026, 12, 24, 9)),
      task('done', DateTime(2026, 12, 28, 9), done: true),
      task('future', DateTime(2026, 12, 28, 17)),
      task(
        'repeat',
        DateTime(2026, 12, 20, 9),
        repeat: RepeatRule.daily,
      ),
    ];
    final all = recentOverdueTasks(tasks, now: now);
    expect(
      all.map((entry) => entry.task.id),
      containsAll(<String>['today', 'three-days', 'repeat']),
    );
    expect(all.map((entry) => entry.task.id), isNot(contains('too-old')));
    expect(all.map((entry) => entry.task.id), isNot(contains('done')));
    expect(all.map((entry) => entry.task.id), isNot(contains('future')));

    final acked = all.first;
    final left = recentOverdueTasks(
      tasks,
      now: now,
      acknowledged: {acked.key},
    );
    expect(left.length, all.length - 1);
    expect(left.map((entry) => entry.task.id), isNot(contains(acked.task.id)));
  });
}

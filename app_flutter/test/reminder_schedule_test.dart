/// 提醒什么时候响。
///
/// 用户设了「5 分钟前」却等到准点才响，是这一块最容易出的错——而且真机上
/// 一次要等好几分钟、改一次要再等一遍，所以把「这一轮排哪几条、排在哪一刻」
/// 拆成一个纯函数，在这里把边界全部钉住。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/reminder_service.dart';
import 'package:remindsync/model/task.dart';

void main() {
  final now = DateTime(2026, 10, 21, 9);
  final due = DateTime(2026, 10, 21, 10);

  TaskItem task({DateTime? at, List<int> offsets = const [], int? count}) =>
      TaskItem(
        id: 't1',
        title: '交方案',
        dueAt: at ?? due,
        reminderCount: count ?? offsets.length,
        reminderOffsets: offsets,
      );

  test('提前 5 分钟：排在截止前五分钟', () {
    final times = ReminderService.fireTimesFor(task(offsets: [5]), now);
    expect(times, hasLength(1));
    expect(times.single.offset, 5);
    expect(times.single.at, DateTime(2026, 10, 21, 9, 55));
  });

  test('准点和提前各排一条，各在各的时间', () {
    final times = ReminderService.fireTimesFor(task(offsets: [0, 5]), now);
    expect(times.map((entry) => entry.offset), [0, 5]);
    expect(times.map((entry) => entry.at), [
      DateTime(2026, 10, 21, 10),
      DateTime(2026, 10, 21, 9, 55),
    ]);
  });

  test('提前量已经过去：跳过它，不再「现在就补一条」', () {
    // 九点零三分建的任务，十分钟后到点，却设了「5 分钟前」（那已经是八点五十八）。
    //
    // 以前这里会补一条「现在就响」，用户设了提前五分钟，同一刻被叫了三次——
    // 因为每回到前台都会重排一遍，补的那条就再响一次。现在直接跳过：
    // 准点那条还在，任务不会静悄悄地过去，但绝不会多响。
    final times = ReminderService.fireTimesFor(
      task(at: DateTime(2026, 10, 21, 9, 3), offsets: [5]),
      now,
    );
    expect(times, isEmpty);
  });

  test('提前五分钟 + 准点：各排一次，一共两条', () {
    final times = ReminderService.fireTimesFor(task(offsets: [0, 5]), now);
    expect(times, hasLength(2));
    expect(times.map((entry) => entry.at), [
      DateTime(2026, 10, 21, 10),
      DateTime(2026, 10, 21, 9, 55),
    ]);
  });

  test('几条都过去了就都不排，不在同一秒连响', () {
    final times = ReminderService.fireTimesFor(
      task(at: DateTime(2026, 10, 21, 9, 30), offsets: [30, 60]),
      now,
    );
    expect(times, isEmpty);
  });

  test('任务已经到点：一条都不排', () {
    expect(
      ReminderService.fireTimesFor(
        task(at: DateTime(2026, 10, 21, 8), offsets: [0, 5]),
        now,
      ),
      isEmpty,
    );
  });

  test('已完成的任务不排', () {
    final done = TaskItem(
      id: 't2',
      title: '做完了',
      dueAt: due,
      done: true,
      reminderCount: 1,
      reminderOffsets: const [5],
    );
    expect(ReminderService.fireTimesFor(done, now), isEmpty);
  });

  test('没有设提醒（reminderCount 为 0）就一条都不排', () {
    expect(
      ReminderService.fireTimesFor(task(offsets: [5], count: 0), now),
      isEmpty,
    );
  });

  test('老任务没有具体提前量，按默认五分钟', () {
    final times = ReminderService.fireTimesFor(
      TaskItem(id: 't3', title: '老任务', dueAt: due, reminderCount: 1),
      now,
    );
    expect(times, hasLength(1));
    expect(times.single.offset, ReminderService.defaultReminderLeadMinutes);
    expect(times.single.at, DateTime(2026, 10, 21, 9, 55));
  });

  test('最多排 maxReminders 条', () {
    final many = [
      for (var i = 1; i <= 20; i++) i,
    ];
    final times = ReminderService.fireTimesFor(task(offsets: many), now);
    expect(times.length, lessThanOrEqualTo(ReminderService.maxReminders));
  });
}

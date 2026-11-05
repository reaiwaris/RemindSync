/// 重复任务「逾期」的判定：按**当次实例**，不按"下一次"。
///
/// 用户报的现象：每天 07:00 的「起床」，10:00 打开 App——逾期里没有它，
/// 今日列表却直接显示明天那条。规则应该是：
///
///   1. 今天这一次已经过了、还没勾 → 它就在「逾期」里，日期是**今天**；
///   2. 今日页显示的是今天这一次（逾期状态），不是明天；
///   3. 跨天之后，昨天那次不再出现在逾期里；日历上仍然看得到（历史）；
///   4. 日历按天展开，每一天显示那一天的实例，不管逾期还是已完成。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';

void main() {
  // 固定「现在」，不跟着真实时钟走：这类断言一旦用 DateTime.now()，
  // 23:50 之后跑就会换一天，红灯和规则无关。
  final today = DateTime(2026, 11, 5);
  final nowAt10 = DateTime(2026, 11, 5, 10);
  final nowTomorrow8 = DateTime(2026, 11, 6, 8);

  /// 每天 07:00、起点在五天前。
  TaskItem daily({List<String> completedDays = const []}) => TaskItem(
        id: 'r-daily',
        title: '起床',
        dueAt: DateTime(2026, 10, 31, 7),
        repeat: RepeatRule.daily,
        completedDays: [...completedDays],
      );

  List<TaskGroup> groupsOf(TaskItem task, DateTime now) =>
      groupTasks([task], onlySoon: true, now: now);

  TaskGroup? groupNamed(List<TaskGroup> groups, String label) {
    for (final group in groups) {
      if (group.label == label) return group;
    }
    return null;
  }

  test('每天 07:00、现在 10:00 未完成：逾期里是今天这次（不是明天）', () {
    final groups = groupsOf(daily(), nowAt10);

    final overdue = groupNamed(groups, '逾期');
    expect(overdue, isNotNull, reason: '今天这一次已经过点、还没勾，就该在逾期里');
    expect(overdue!.tasks, hasLength(1), reason: '同一条重复任务只显示当前这一次');

    final shown = overdue.tasks.single;
    expect(shown.dueAt, DateTime(2026, 11, 5, 7),
        reason: '显示今天 07:00 那一次，而不是明天 07:00');

    // 不会同时出现在「今日」或「近三日」里。
    final all = groups.expand((group) => group.tasks).toList();
    expect(all, hasLength(1), reason: '每次只显示当前这一次，不能堆出多条');
    expect(
      all.where((task) => task.dueAt!.difference(today).inDays != 0),
      isEmpty,
      reason: '这条重复任务的卡片不能翻到明天',
    );
  });

  test('还没到点（06:00）：今日分组显示今天 07:00，不是明天', () {
    final groups = groupsOf(daily(), DateTime(2026, 11, 5, 6));

    final dueToday = groupNamed(groups, '今日');
    expect(dueToday, isNotNull);
    expect(dueToday!.tasks.single.dueAt, DateTime(2026, 11, 5, 7));
    expect(groupNamed(groups, '逾期'), isNull);
  });

  test('日历：今天能看到今天那次，昨天那次作为历史也还在', () {
    final task = daily();

    // 日历用 occursOn 展开重复规则，跟逾期 / 完成状态无关。
    expect(occursOn(task, today), isTrue);
    final todayInstance = occurrenceOf(task, today);
    expect(todayInstance.dueAt, DateTime(2026, 11, 5, 7));
    expect(todayInstance.done, isFalse);

    // 昨天那次：逾期列表不再提它，但日历仍然画着（未完成的历史）。
    expect(occursOn(task, DateTime(2026, 11, 4)), isTrue);
    expect(occurrenceOf(task, DateTime(2026, 11, 4)).dueAt,
        DateTime(2026, 11, 4, 7));
  });

  test('跨天到次日 08:00：逾期里没有昨天那条，只有今天这条', () {
    final groups = groupsOf(daily(), nowTomorrow8);

    final overdue = groupNamed(groups, '逾期');
    expect(overdue, isNotNull, reason: '次日 07:00 也过了，今天这一次逾期');
    final shown = overdue!.tasks.single;
    expect(shown.dueAt, DateTime(2026, 11, 6, 7),
        reason: '逾期里是「今天」这一次，不能挂着昨天那条');
    expect(shown.dueAt, isNot(DateTime(2026, 11, 5, 7)));

    // 昨天那条不在任何分组里（否则会天天挂着一条永远清不掉的逾期）。
    final all = groups.expand((group) => group.tasks).toList();
    expect(all, hasLength(1));
    expect(all.single.dueAt, isNot(equals(DateTime(2026, 11, 5, 7))));

    // 但日历上昨天仍然看得到它。
    expect(occursOn(daily(), DateTime(2026, 11, 5)), isTrue);
    expect(occurrenceOf(daily(), DateTime(2026, 11, 5)).dueAt,
        DateTime(2026, 11, 5, 7));
  });

  test('勾掉今天这次：逾期里消失，下一次是明天', () {
    final done = daily(completedDays: [
      stampKey(DateTime(2026, 11, 5, 7, 30)),
    ]);

    final groups = groupsOf(done, nowAt10);
    expect(groupNamed(groups, '逾期'), isNull);

    final all = groups.expand((group) => group.tasks).toList();
    expect(all, hasLength(1));
    expect(all.single.dueAt, DateTime(2026, 11, 6, 7),
        reason: '做完今天这一次，卡片换到下一次（明天）');
  });

  test('每周一次：当天过点未完成 → 逾期是今天这次；次日不再挂昨天那条', () {
    // 2026-11-02 是周一，07:00 的每周任务。
    final task = TaskItem(
      id: 'r-weekly',
      title: '周会',
      dueAt: DateTime(2026, 11, 2, 7),
      repeat: RepeatRule.weekly,
    );

    final monday10 = DateTime(2026, 11, 2, 10);
    final groups = groupTasks([task], onlySoon: true, now: monday10);
    final overdue = groupNamed(groups, '逾期');
    expect(overdue, isNotNull);
    expect(overdue!.tasks.single.dueAt, DateTime(2026, 11, 2, 7));

    // 次日（周二）08:00：昨天那次不再进逾期，下一次是下周一。
    final tuesday8 = DateTime(2026, 11, 3, 8);
    final next = groupTasks([task], onlySoon: true, now: tuesday8);
    expect(groupNamed(next, '逾期'), isNull);
    final all = next.expand((group) => group.tasks).toList();
    expect(all, hasLength(1));
    expect(all.single.dueAt, DateTime(2026, 11, 9, 7));

    // 日历：周一能看到那天那次。
    expect(occursOn(task, DateTime(2026, 11, 2)), isTrue);
  });

  test('每月一次：当天过点未完成 → 逾期是今天这次；次日滚到下个月', () {
    final task = TaskItem(
      id: 'r-monthly',
      title: '交房租',
      dueAt: DateTime(2026, 10, 5, 7),
      repeat: RepeatRule.monthly,
    );

    final groups = groupTasks(
      [task],
      onlySoon: true,
      now: DateTime(2026, 11, 5, 10),
    );
    final overdue = groupNamed(groups, '逾期');
    expect(overdue, isNotNull);
    expect(overdue!.tasks.single.dueAt, DateTime(2026, 11, 5, 7));

    // 次日：11-05 这一次不再进逾期，下一次是 12-05。
    // 下个月离得远，今日页（onlySoon）本来就不列出来；这里验证的是
    // 「这一次」的推进规则，以及逾期里不再挂着昨天。
    final next = groupTasks(
      [task],
      now: DateTime(2026, 11, 6, 8),
    );
    expect(groupNamed(next, '逾期'), isNull);
    expect(
      nextFutureOccurrence(task, after: DateTime(2026, 11, 6, 8)),
      DateTime(2026, 12, 5, 7),
    );

    // 日历：11-05 那天仍然看得到。
    expect(occursOn(task, DateTime(2026, 11, 5)), isTrue);
  });

  test('每周/每月完成当天那次：逾期里消失，下一次按规则推进', () {
    final weekly = TaskItem(
      id: 'r-weekly-done',
      title: '周会',
      dueAt: DateTime(2026, 11, 2, 7),
      repeat: RepeatRule.weekly,
      completedDays: [stampKey(DateTime(2026, 11, 2, 8))],
    );
    final groups =
        groupTasks([weekly], onlySoon: true, now: DateTime(2026, 11, 2, 10));
    expect(groupNamed(groups, '逾期'), isNull);
    expect(
      groups.expand((group) => group.tasks).single.dueAt,
      DateTime(2026, 11, 9, 7),
    );

    final monthly = TaskItem(
      id: 'r-monthly-done',
      title: '交房租',
      dueAt: DateTime(2026, 10, 5, 7),
      repeat: RepeatRule.monthly,
      completedDays: [stampKey(DateTime(2026, 11, 5, 8))],
    );
    final mGroups = groupTasks(
      [monthly],
      now: DateTime(2026, 11, 5, 10),
    );
    expect(groupNamed(mGroups, '逾期'), isNull);
    expect(
      nextFutureOccurrence(monthly, after: DateTime(2026, 11, 5, 10)),
      DateTime(2026, 12, 5, 7),
    );
  });

  test('「最该处理」也投影到当前这一次：逾期是今天 07:00，做完换明天', () {
    // mostUrgent 内部读真实时钟，所以任务按真实「今天」构造。
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final task = TaskItem(
      id: 'u-daily',
      title: '起床',
      dueAt: day.subtract(const Duration(days: 5)).add(const Duration(hours: 7)),
      repeat: RepeatRule.daily,
    );

    // 没做：当前这一次是**今天** 07:00，而不是五天前的启动日。
    final urgent = mostUrgent([task])!;
    expect(urgent.dueAt, DateTime(day.year, day.month, day.day, 7));

    // 今天做完了：下一条是明天 07:00，不再算逾期。
    final done = task.copyWith(completedDays: [stampKey(day)]);
    final next = mostUrgent([done])!;
    expect(next.dueAt, DateTime(day.year, day.month, day.day, 7)
        .add(const Duration(days: 1)));
  });
}

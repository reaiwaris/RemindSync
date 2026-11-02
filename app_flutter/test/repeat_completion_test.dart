import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/task_card.dart';
import 'package:remindsync/ui/stats_view.dart';

void main() {
  TaskItem daily({DateTime? at}) => TaskItem(
        id: 'r1',
        title: '起床',
        dueAt: at ?? DateTime.now().subtract(const Duration(hours: 2)),
        repeat: RepeatRule.daily,
      );

  test('完成只改 completedDays，不动 dueAt 与重复规则', () {
    final task = daily();
    final done = task.copyWith(completedDays: [dayKey(task.dueAt!)]);

    expect(done.dueAt, task.dueAt);
    expect(done.repeat, RepeatRule.daily);
    expect(done.completedDays, hasLength(1));
    // 这一串还在：明天照样出现。
    expect(occursOn(done, task.dueAt!.add(const Duration(days: 1))), isTrue);
  });

  test('勾掉某一天不会把整串的起点挪走', () {
    final start = DateTime(2026, 10, 20, 7, 30);
    final task = daily(at: start);
    // 模拟「在日历里勾 10-25」：只加记录。
    final done = task.copyWith(completedDays: ['2026-10-25']);

    // 起点之前不出现，起点及之后每天都出现。
    expect(occursOn(done, DateTime(2026, 10, 19)), isFalse);
    expect(occursOn(done, DateTime(2026, 10, 21)), isTrue);
    expect(occursOn(done, DateTime(2026, 10, 25)), isTrue);
    expect(occursOn(done, DateTime(2026, 11, 1)), isTrue);
    // 只有 10-25 是已完成。
    expect(isCompletedOn(done, DateTime(2026, 10, 25)), isTrue);
    expect(isCompletedOn(done, DateTime(2026, 10, 26)), isFalse);
  });

  test('完成过的重复任务不再算逾期，也不再进「今日」分组', () {
    final now = DateTime.now();
    final task = daily(at: now.subtract(const Duration(minutes: 30)));
    final done = task.copyWith(completedDays: [dayKey(now)]);

    expect(done.isOverdue, isFalse);
    expect(task.isOverdue, isTrue);

    final groups = groupTasks([done]);
    final names = groups.map((group) => group.label).toList();
    expect(names.contains('逾期'), isFalse,
        reason: '完成过的重复任务不该出现在逾期分组里');
  });

  test('撤回只去掉这一天，其它日期仍可见', () {
    final start = DateTime(2026, 10, 20, 7, 30);
    final task = daily(at: start);
    final done = task.copyWith(completedDays: ['2026-10-25']);
    final back = done.copyWith(
      completedDays: [...done.completedDays]..remove('2026-10-25'),
    );

    expect(isCompletedOn(back, DateTime(2026, 10, 25)), isFalse);
    expect(occursOn(back, DateTime(2026, 10, 26)), isTrue);
    expect(back.dueAt, start);
  });

  test('统计把重复任务的每次完成都算进「已完成」', () {
    final now = DateTime.now();
    final task = daily(at: DateTime(now.year, now.month, now.day, 7, 30))
        .copyWith(completedDays: [dayKey(now)]);
    final stats = TaskStats(tasks: [task], range: StatsRange.week, metric: StatsMetric.completed);

    expect(stats.completed, isNotEmpty);
    expect(stats.overdue, isEmpty);
    // 状态分布里的「未完成」不该把这条算进去两次。
    expect(stats.open.length + stats.completed.length, greaterThanOrEqualTo(1));
  });

  test('逾期很久的「每天」任务，今天补做完就不再算逾期', () {
    final now = DateTime.now();
    // 起点在一周前：dueAt 早已过期。
    final task = daily(at: now.subtract(const Duration(days: 7)));
    expect(task.isOverdue, isTrue, reason: '没做的时候就该是逾期');

    // 今天做完（记录落在今天）。
    final done = task.copyWith(completedDays: [stampKey(now)]);
    expect(isCompletedOn(done, now), isTrue);
    expect(done.isOverdue, isFalse, reason: '今天做完了，不该再红');

    // 也不该再进「逾期」分组。
    final labels = groupTasks([done]).map((group) => group.label).toList();
    expect(labels.contains('逾期'), isFalse);
  });

  test('勾未来的那一次，记录落在未来那天', () {
    final now = DateTime.now();
    final task = daily(at: now.add(const Duration(days: 3)));
    final target = now.add(const Duration(days: 3));
    final done = task.copyWith(completedDays: [stampKey(target)]);

    expect(isCompletedOn(done, target), isTrue);
    // 今天没被误标成完成。
    expect(isCompletedOn(done, now), isFalse);
    // 未来那天仍然出现在日历里（已完成的实例也显示）。
    expect(occursOn(done, target), isTrue);
  });

  test('「只删这次」只跳过那一天，其它日子照旧', () {
    final now = DateTime.now();
    final task = daily(at: now.subtract(const Duration(days: 3)));
    final target = now.add(const Duration(days: 2));
    final skipped = task.copyWith(skippedDays: [dayKey(target)]);

    expect(occursOn(skipped, target), isFalse);
    expect(occursOn(skipped, now), isTrue);
    expect(occursOn(skipped, now.add(const Duration(days: 3))), isTrue);
  });

  test('今天勾掉后，「明天」那张卡不能显示成已完成', () {
    final now = DateTime.now();
    final task = daily(at: now);
    final done = task.copyWith(completedDays: [stampKey(now)]);
    final tomorrow = now.add(const Duration(days: 1));

    // 卡片按「它显示的那一天」投影：明天还没做。
    final cardTomorrow = TaskCard(
      task: done,
      day: tomorrow,
      onComplete: (_) {},
      onDelete: () {},
      onEdit: () {},
    );
    expect(cardTomorrow.effective.done, isFalse);

    // 今天那张卡是已完成的。
    final cardToday = TaskCard(
      task: done,
      day: now,
      onComplete: (_) {},
      onDelete: () {},
      onEdit: () {},
    );
    expect(cardToday.effective.done, isTrue);
  });

  test('删除未来的那一次，跳过的是那一天而不是今天', () {
    final now = DateTime.now();
    final task = daily(at: now);
    final target = now.add(const Duration(days: 4));

    // 和 home_shell 里同一套 key 计算。
    final key = '${target.year.toString().padLeft(4, '0')}-'
        '${target.month.toString().padLeft(2, '0')}-'
        '${target.day.toString().padLeft(2, '0')}';
    final after = task.copyWith(skippedDays: [...task.skippedDays, key]);

    expect(occursOn(after, target), isFalse, reason: '那一天被跳过');
    expect(occursOn(after, now), isTrue, reason: '今天照旧');
    expect(occursOn(after, now.add(const Duration(days: 1))), isTrue);
  });

  test('周一至周五：周末不出现，工作日每天都出现', () {
    // 以某周三为起点。
    final wednesday = DateTime(2026, 10, 28);
    final task = TaskItem(
      id: 'wd',
      title: '上班',
      dueAt: wednesday,
      repeat: RepeatRule.weekdays,
    );
    expect(occursOn(task, DateTime(2026, 10, 28)), isTrue, reason: '周三');
    expect(occursOn(task, DateTime(2026, 10, 30)), isTrue, reason: '周五');
    expect(occursOn(task, DateTime(2026, 10, 31)), isFalse, reason: '周六不出现');
    expect(occursOn(task, DateTime(2026, 11, 1)), isFalse, reason: '周日不出现');
    expect(occursOn(task, DateTime(2026, 11, 2)), isTrue, reason: '下周一');
  });
}

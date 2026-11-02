import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';

/// 撤回之后任务不能从列表上消失：这是 1.76 里「近期完成左滑后条目不翼而飞」
/// 的回归测试。
void main() {
  test('撤回今天那次后，每日任务仍然在列表里', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = today.subtract(const Duration(days: 4));
    final task = TaskItem(
      id: 'r1',
      title: '起床',
      dueAt: DateTime(start.year, start.month, start.day, 7, 30),
      repeat: RepeatRule.daily,
      completedDays: [stampKey(today.add(const Duration(hours: 7, minutes: 30)))],
    );

    final after = task.copyWith(completedDays: const <String>[]);
    final groups = groupTasks([after], onlySoon: true);
    final all = groups.expand((g) => g.tasks).toList();
    expect(all, hasLength(1), reason: '撤回后必须还在');
    expect(occursOn(after, today), isTrue, reason: '日历上今天要有圆点');
  });

  test('撤回指定那一天：只影响那一天', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final task = TaskItem(
      id: 'r2',
      title: '起床',
      dueAt: DateTime(today.year, today.month, today.day, 7, 30),
      repeat: RepeatRule.daily,
      completedDays: [
        stampKey(today.add(const Duration(hours: 7, minutes: 30))),
        stampKey(tomorrow.add(const Duration(hours: 7, minutes: 30))),
      ],
    );
    final kept = task.completedDays
        .where((s) => dayOfStamp(s) != dayKey(today))
        .toList();
    final after = task.copyWith(completedDays: kept);
    expect(isCompletedOn(after, today), isFalse);
    expect(isCompletedOn(after, tomorrow), isTrue, reason: '明天那次不受影响');
  });
}

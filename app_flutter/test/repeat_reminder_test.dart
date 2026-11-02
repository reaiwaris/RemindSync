/// 重复任务「今天勾完，明天还得响」——两个地方最容易漏：
/// 1) 启动时的重排（rescheduleAll）不能因为原始 dueAt 过期就取消；
/// 2) 「已排好的提醒」页要显示下一次，而不是那个已经过去的 dueAt。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';

void main() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  TaskItem daily({List<String> completed = const []}) => TaskItem(
        id: 'd1',
        title: '起床',
        // 起点是五天前的 07:25：原始 dueAt 早就过去了。
        dueAt: today.subtract(const Duration(days: 5))
            .add(const Duration(hours: 7, minutes: 25)),
        repeat: RepeatRule.daily,
        completedDays: [...completed],
      );

  test('没做过：下一次就是今天 07:25（哪怕这个点已经过去也要给今天）', () {
    final next = nextPendingOccurrence(daily(), after: now)!;
    expect(next.day, today.day);
    expect(next.hour, 7);
    expect(next.minute, 25);
  });

  test('今天做过了：下一次必须是明天，而不是过去的时间', () {
    final next = nextPendingOccurrence(
      daily(completed: [stampKey(now)]),
      after: now,
    )!;
    expect(next.isAfter(now), isTrue, reason: '排闹钟只看未来');
    expect(next.difference(today).inDays, 1);
  });

  test('连做三天：下一次往后推三天', () {
    final completed = [
      for (var i = 0; i < 3; i++) stampKey(now.subtract(Duration(days: i))),
    ];
    final next = nextPendingOccurrence(daily(completed: completed), after: now)!;
    expect(next.isAfter(now), isTrue);
    expect(next.difference(today).inDays, 1);
  });

  test('提醒时间落在未来：下一次减 5 分钟仍然 > now', () {
    final next = nextPendingOccurrence(
      daily(completed: [stampKey(now)]),
      after: now,
    )!;
    final fireAt = next.subtract(const Duration(minutes: 5));
    expect(fireAt.isAfter(now), isTrue);
  });
}

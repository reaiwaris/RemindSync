/// 重复任务在列表里的分组行为：这是被用户反复报问题的区域，
/// 所以把「今天 / 明天 / 跳过某天 / 点击删除那一次」都写成可回归的断言。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';

TaskItem task({
  required DateTime dueAt,
  RepeatRule repeat = RepeatRule.daily,
  List<String> completedDays = const [],
  List<String> skippedDays = const [],
}) {
  return TaskItem(
    id: 'r1',
    title: '起床',
    dueAt: dueAt,
    repeat: repeat,
    completedDays: [...completedDays],
    skippedDays: [...skippedDays],
  );
}

void main() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  /// 分组结果取决于「今天这一次过没过点」。跟着真实时钟跑的话，这个文件在
  /// 23:50–01:00 之间必然有一条断言挂（第一条要「今天还没到点」，第二条要
  /// 「今天已经过点」，两者不可能同时成立）。把「现在」钉在今天中午，
  /// 测的才是规则本身，而不是当前几点。
  final noon = DateTime(now.year, now.month, now.day, 12);

  test('每天：起点在五天前、但今天这次还没到点 → 归「今日」', () {
    // 用一个「今天稍晚」的时刻，保证还没过点。
    final started = today.subtract(const Duration(days: 5));
    final t = task(dueAt: started.add(const Duration(hours: 23, minutes: 50)));

    final groups = groupTasks([t], onlySoon: true, now: noon);
    final labels = groups.map((g) => g.label).toList();
    expect(labels.first, '今日', reason: '今天的这一次还没到点，就在今天');
    expect(groups.first.tasks.single.dueAt!.day, today.day);
  });

  test('每天：今天这次已经过点又没做 → 留在今天的「逾期」，不翻到明天', () {
    final started = today.subtract(const Duration(days: 5));
    final t = task(dueAt: started.add(const Duration(hours: 1)));

    final groups = groupTasks([t], onlySoon: true, now: noon);
    // 规则改了（1.86）：今天 01:00 那一次已经过了、还没勾，就是**今天**这一次
    // 逾期，而不是把卡片翻到明天。用户要在「逾期」里看到「起床 · 01:00」。
    expect(groups.first.label, '逾期');
    final shown = groups.first.tasks.single;
    expect(shown.dueAt!.difference(today).inDays, 0,
        reason: '显示的是今天这一次，不是明天');
    expect(shown.dueAt!.hour, 1);
  });

  test('每天：今天勾掉后，卡片换到明天（近三日），不会整条消失', () {
    final started = today.subtract(const Duration(days: 5));
    final t = task(
      dueAt: started.add(const Duration(hours: 7)),
      completedDays: [stampKey(now)],
    );

    final groups = groupTasks([t], onlySoon: true, now: noon);
    final all = groups.expand((g) => g.tasks).toList();
    expect(all, hasLength(1), reason: '仍然要有一张卡');
    final due = all.single.dueAt!;
    expect(due.difference(today).inDays, 1, reason: '下一次是明天');
  });

  test('周一至周五：周五勾掉后下一次是周一', () {
    // 找一个「最近的周五」当起点（可以是过去）：任务的起始日必须在今天
    // 或之前，否则周一至周五这条规则还没开始，下一次自然是空。
    var friday = today;
    while (friday.weekday != DateTime.friday) {
      friday = friday.subtract(const Duration(days: 1));
    }
    final t = task(
      dueAt: friday.add(const Duration(hours: 9)),
      repeat: RepeatRule.weekdays,
      completedDays: [stampKey(friday.add(const Duration(hours: 9)))],
    );

    // 钉住「现在」就在那个周五中午：周五这一天的 9 点已经过去，下一次才是
    // 周一。跟着真实时钟跑的话，这条断言在周一下午会算成「周二」（今天这次
    // 还没做、9 点已过），和规则本身无关。
    final all = groupTasks(
      [t],
      onlySoon: true,
      now: friday.add(const Duration(hours: 12)),
    ).expand((g) => g.tasks).toList();
    expect(all, hasLength(1));
    expect(all.single.dueAt!.weekday, DateTime.monday);
  });

  test('跳过明天：下一次直接跳到后天', () {
    final started = today;
    final tomorrow = today.add(const Duration(days: 1));
    final t = task(
      dueAt: started.add(const Duration(hours: 7)),
      completedDays: [stampKey(now)],
      skippedDays: [dayKey(tomorrow)],
    );

    final all = groupTasks([t], onlySoon: true, now: noon)
        .expand((g) => g.tasks)
        .toList();
    expect(all, hasLength(1));
    expect(all.single.dueAt!.difference(today).inDays, 2);
  });

  test('删掉某一天后，那天不再出现，其它天照旧', () {
    final t = task(dueAt: today.add(const Duration(hours: 7)));
    final target = today.add(const Duration(days: 3));
    final after = t.copyWith(skippedDays: [...t.skippedDays, dayKey(target)]);

    expect(occursOn(after, target), isFalse);
    expect(occursOn(after, today), isTrue);
    expect(occursOn(after, today.add(const Duration(days: 1))), isTrue);
  });
}

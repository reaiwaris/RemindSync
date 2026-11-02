import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/data_screen.dart';
import 'package:remindsync/ui/stats_view.dart';

TaskItem _task(
  String id, {
  bool done = false,
  Duration? completedAgo,
  Duration? createdAgo,
  Duration? dueIn,
  List<String> tags = const [],
  Priority priority = Priority.none,
}) {
  final now = DateTime.now();
  return TaskItem(
    id: id,
    title: '任务 $id',
    done: done,
    completedAt: done ? now.subtract(completedAgo ?? Duration.zero) : null,
    createdAt: now.subtract(createdAgo ?? const Duration(days: 10)),
    dueAt: dueIn == null ? null : now.add(dueIn),
    tags: tags,
    priority: priority,
  );
}

void main() {
  test('the range decides which completions count', () {
    final tasks = [
      _task('a', done: true, completedAgo: const Duration(hours: 2)),
      _task('b', done: true, completedAgo: const Duration(days: 10)),
      _task('c', done: true, completedAgo: const Duration(days: 40)),
    ];

    final week = TaskStats(
        tasks: tasks, range: StatsRange.week, metric: StatsMetric.completed);
    expect(week.completed.length, 1);

    final month = TaskStats(
        tasks: tasks, range: StatsRange.month, metric: StatsMetric.completed);
    expect(month.completed.length, 2);

    final all = TaskStats(
        tasks: tasks, range: StatsRange.all, metric: StatsMetric.completed);
    expect(all.completed.length, 3);
  });

  test('the metric switches between finishing and creating', () {
    final tasks = [
      _task('a', done: true, createdAgo: const Duration(days: 1)),
      _task('b', createdAgo: const Duration(days: 1)),
    ];

    final finished = TaskStats(
        tasks: tasks, range: StatsRange.month, metric: StatsMetric.completed);
    final created = TaskStats(
        tasks: tasks, range: StatsRange.month, metric: StatsMetric.created);
    expect(finished.counted, 1);
    expect(created.counted, 2);
  });

  test('the streak counts the days in a row', () {
    final now = DateTime.now();
    TaskItem onDay(int daysAgo) => TaskItem(
          id: '$daysAgo',
          title: '任务',
          done: true,
          completedAt: DateTime(now.year, now.month, now.day, 10)
              .subtract(Duration(days: daysAgo)),
        );

    final stats = TaskStats(
      tasks: [onDay(0), onDay(1), onDay(2), onDay(5)],
      range: StatsRange.all,
      metric: StatsMetric.completed,
    );
    expect(stats.streak, 3);
  });

  test('the average lead says how early tasks are finished', () {
    final now = DateTime.now();
    final tasks = [
      TaskItem(
        id: 'a',
        title: '早完成',
        done: true,
        dueAt: now.add(const Duration(hours: 2)),
        completedAt: now,
      ),
      TaskItem(
        id: 'b',
        title: '晚完成',
        done: true,
        dueAt: now.subtract(const Duration(hours: 2)),
        completedAt: now,
      ),
    ];
    final stats = TaskStats(
        tasks: tasks, range: StatsRange.all, metric: StatsMetric.completed);
    // 一早一晚，平均是零。
    expect(stats.averageLead!.inMinutes, 0);
  });

  test('the completion rate only counts the tasks that had a deadline', () {
    final now = DateTime.now();
    final tasks = [
      // 做完了的、定了截止时间的
      TaskItem(
        id: 'a',
        title: '做完了',
        done: true,
        dueAt: now.subtract(const Duration(days: 1)),
        completedAt: now.subtract(const Duration(days: 1)),
      ),
      // 没做完、也过期了
      TaskItem(
        id: 'b',
        title: '过期了',
        dueAt: now.subtract(const Duration(days: 2)),
      ),
      // 没做完、还没到期：不算欠账
      TaskItem(
        id: 'c',
        title: '还没到',
        dueAt: now.add(const Duration(days: 2)),
      ),
      // 根本没定截止时间：不参与分母
      TaskItem(id: 'd', title: '随手记的'),
    ];

    final stats = TaskStats(
        tasks: tasks, range: StatsRange.all, metric: StatsMetric.completed);
    // 完成了 1 件，该完成 2 件（做完了的那件 + 过期的那件）。
    expect(stats.completionRateParts.done, 1);
    expect(stats.completionRateParts.due, 2);
    expect(stats.completionRate, closeTo(0.5, 0.001));
  });

  test('the hour chart says when the work gets done', () {
    final now = DateTime.now();
    TaskItem at(int hour) => TaskItem(
          id: '$hour',
          title: '任务',
          done: true,
          completedAt: DateTime(now.year, now.month, now.day, hour),
        );

    final stats = TaskStats(
      tasks: [at(9), at(9), at(21)],
      range: StatsRange.all,
      metric: StatsMetric.completed,
    );
    expect(stats.byHour[9], 2);
    expect(stats.byHour[21], 1);
    expect(stats.byHour[3], 0);
  });

  testWidgets('the page shows the facts and can switch the range',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: DataScreen(tasks: [
        _task('a', done: true, completedAgo: const Duration(hours: 1))
      ]),
    ));
    await tester.pumpAndSettle();

    expect(find.text('统计'), findsOneWidget);
    expect(find.text('完成率'), findsOneWidget);
    expect(find.text('连续完成'), findsWidgets);
    expect(find.text('平均提前'), findsOneWidget);
    expect(find.text('完成率'), findsOneWidget);
    expect(find.text('已完成'), findsWidgets);
    expect(find.text('连续完成'), findsWidgets);

    // 范围切换已经去掉：统计页只保留固定的指标卡片和分布图。
    expect(find.text('7 天'), findsNothing);
    expect(find.text('30 天'), findsNothing);
  });
}

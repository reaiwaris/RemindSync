/// 任务列表的排序规则。
///
/// 用户报的是「两端都要根据提醒时间来排序，现在没有排序」：清单和今日里的
/// 任务原来按建库/同步的顺序摆，同一天里先做哪条看不出规律。规则只有一条：
///
///   * 组内按 **提醒（due）时间升序**，早的在前；
///   * **没有设置时间的排在最后**；
///   * **同一时刻按标题**（再按 id），保证两端顺序一致；
///   * 分组本身的顺序不变：逾期 → 今日 → 近三日 → 近七日 → 近十五日；
///   * 已完成的那条保持原来的位置：在未完成之后，不被排序插到中间。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';
import 'package:remindsync/ui/task_card.dart';

TaskItem task(
  String id,
  String title, {
  DateTime? due,
  bool done = false,
  RepeatRule repeat = RepeatRule.none,
  List<String> completedDays = const [],
}) =>
    TaskItem(
      id: id,
      title: title,
      dueAt: due,
      done: done,
      repeat: repeat,
      completedDays: [...completedDays],
    );

/// 把一条组里的任务按顺序读成标题，断言时看得清楚。
List<String> titlesOf(TaskGroup group) =>
    group.tasks.map((item) => item.title).toList();

void main() {
  // 固定的「现在」：分组结果取决于「今天这一次过没过点」，跟着真实时钟跑
  // 会在整点前后忽红忽绿。测的是规则，不是当前几点。
  final now = DateTime(2026, 11, 9, 10);

  group('① 组内按提醒时间升序', () {
    test('逾期组：早的在前，跟输入顺序无关', () {
      final groups = groupTasks([
        task('a', '中午', due: DateTime(2026, 11, 8, 12)),
        task('b', '早上', due: DateTime(2026, 11, 8, 7)),
        task('c', '傍晚', due: DateTime(2026, 11, 8, 18)),
      ], onlySoon: true, now: now);

      expect(groups.single.label, '逾期');
      expect(titlesOf(groups.single), ['早上', '中午', '傍晚']);
    });

    test('今日组：早的在前', () {
      final groups = groupTasks([
        task('a', '晚上', due: DateTime(2026, 11, 9, 21)),
        task('b', '上午', due: DateTime(2026, 11, 9, 11)),
        task('c', '下午', due: DateTime(2026, 11, 9, 15)),
      ], onlySoon: true, now: now);

      expect(groups.single.label, '今日');
      expect(titlesOf(groups.single), ['上午', '下午', '晚上']);
    });

    test('近三日 / 近七日：各自按时间升序', () {
      final groups = groupTasks([
        task('a', '三天后晚', due: DateTime(2026, 11, 12, 20)),
        task('b', '明天', due: DateTime(2026, 11, 10, 9)),
        task('c', '两天后', due: DateTime(2026, 11, 11, 8)),
        task('d', '六天后', due: DateTime(2026, 11, 15, 9)),
        task('e', '五天后', due: DateTime(2026, 11, 14, 9)),
      ], onlySoon: false, now: now);

      final labels = groups.map((g) => g.label).toList();
      expect(labels, ['近三日', '近七日']);
      expect(titlesOf(groups[0]), ['明天', '两天后', '三天后晚']);
      expect(titlesOf(groups[1]), ['五天后', '六天后']);
    });
  });

  group('② 没有设置时间的排在最后', () {
    test('sortedByDue：有时间的按升序，无时间的垫底', () {
      final sorted = sortedByDue([
        task('a', '没时间 A'),
        task('b', '晚', due: DateTime(2026, 11, 9, 18)),
        task('c', '没时间 B'),
        task('d', '早', due: DateTime(2026, 11, 9, 8)),
      ]);

      expect(sorted.map((item) => item.title).toList(), ['早', '晚', '没时间 A', '没时间 B'],
          reason: '两条没有时间的也要有确定的先后（按标题）');
    });

    test('compareTasksByDue 直接比：无时间永远排在有时间之后', () {
      final undated = task('a', '无');
      final dated = task('b', '有', due: DateTime(2026, 11, 9, 8));

      expect(compareTasksByDue(undated, dated), greaterThan(0));
      expect(compareTasksByDue(dated, undated), lessThan(0));
      expect(compareTasksByDue(undated, undated), 0);
    });
  });

  group('③ 同一时刻按标题稳定排序', () {
    test('同一时刻：按标题升序', () {
      final at = DateTime(2026, 11, 9, 20);
      final groups = groupTasks([
        task('a', '丙', due: at),
        task('b', '甲', due: at),
        task('c', '乙', due: at),
      ], onlySoon: true, now: now);

      expect(titlesOf(groups.single), ['丙', '乙', '甲'],
          reason: '同一时刻按 code unit 逐字比，两端一致');
    });

    test('标题也相同：再按 id，顺序才是确定的', () {
      final at = DateTime(2026, 11, 9, 20);
      final groups = groupTasks([
        task('z', '同名', due: at),
        task('a', '同名', due: at),
        task('m', '同名', due: at),
      ], onlySoon: true, now: now);

      expect(groups.single.tasks.map((item) => item.id).toList(), ['a', 'm', 'z']);
    });
  });

  group('④ 分组本身的顺序不变', () {
    test('逾期 → 今日 → 近三日 → 近七日 → 近十五日', () {
      // 输入按「远 → 近」给，分组顺序不能因此反过来。
      final groups = groupTasks([
        task('a', '十五日', due: DateTime(2026, 11, 19, 9)),
        task('b', '七日', due: DateTime(2026, 11, 14, 9)),
        task('c', '三日', due: DateTime(2026, 11, 11, 9)),
        task('d', '今日', due: DateTime(2026, 11, 9, 20)),
        task('e', '逾期', due: DateTime(2026, 11, 8, 9)),
      ], onlySoon: false, now: now);

      expect(groups.map((group) => group.label).toList(),
          ['逾期', '今日', '近三日', '近七日', '近十五日']);
    });

    test('清单页隐藏今日：其余组的先后照旧', () {
      final groups = groupTasks([
        task('a', '七日', due: DateTime(2026, 11, 14, 9)),
        task('b', '逾期', due: DateTime(2026, 11, 8, 9)),
        task('c', '今日', due: DateTime(2026, 11, 9, 20)),
        task('d', '三日', due: DateTime(2026, 11, 11, 9)),
      ], hideToday: true, now: now);

      expect(groups.map((group) => group.label).toList(), ['逾期', '近三日', '近七日']);
    });
  });

  group('⑤ 已完成项不被插进未完成中间', () {
    test('sortCalendarDayTasks：已完成排在最后，哪怕它的时间更早', () {
      final day = DateTime(2026, 11, 9, 10);
      final sorted = sortCalendarDayTasks([
        task('a', '九点做完', due: DateTime(2026, 11, 9, 9), done: true),
        task('b', '十一点', due: DateTime(2026, 11, 9, 11)),
        task('c', '八点', due: DateTime(2026, 11, 9, 8)),
      ], day);

      expect(sorted.map((item) => item.title).toList(), ['八点', '十一点', '九点做完']);
    });

    test('重复任务这一天做完：同样排在未完成之后', () {
      final day = DateTime(2026, 11, 9, 10);
      final sorted = sortCalendarDayTasks([
        task('a', '每天七点',
            due: DateTime(2026, 11, 1, 7),
            repeat: RepeatRule.daily,
            completedDays: [dayKey(day)]),
        task('b', '十一点', due: DateTime(2026, 11, 9, 11)),
      ], day);

      expect(sorted.map((item) => item.title).toList(), ['十一点', '每天七点']);
    });

    testWidgets('日历当天清单：已完成卡片留在未完成后面', (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final today = DateTime.now();
      final day = DateTime(today.year, today.month, today.day);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.white,
          body: CalendarScreen(tasks: [
            TaskItem(
              id: 'done-early',
              title: '已完成早',
              dueAt: day.add(const Duration(hours: 9)),
              done: true,
            ),
            TaskItem(
              id: 'open-late',
              title: '未完成晚',
              dueAt: day.add(const Duration(hours: 15)),
            ),
          ]),
        ),
      ));
      await tester.pumpAndSettle();

      final ids = tester
          .widgetList<TaskCard>(find.byType(TaskCard))
          .map((card) => card.task.id)
          .toList();
      expect(ids, ['open-late', 'done-early'],
          reason: '排序按时间，但已完成的那条不能因此挤到未完成中间');
    });
  });
}

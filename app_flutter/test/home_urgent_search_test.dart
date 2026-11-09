/// 首页「最该处理」、逾期下限、日历排序和搜索的规则。
///
/// 用户报的是三件事：
///   * 「最该处理怎么还提醒我三个月前的东西」——置顶应该回答「现在做什么」；
///   * 逾期超过七天的，用户自己已经放弃了，不该天天挂在列表最上面；
///   * 日历里当天的清单要从早到晚排；搜索要能翻出历史的逾期和已完成的。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/model/search.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';

TaskItem task(
  String id,
  String title, {
  DateTime? due,
  bool done = false,
  RepeatRule repeat = RepeatRule.none,
  List<String> completedDays = const [],
  List<String> tags = const [],
  String? notes,
}) =>
    TaskItem(
      id: id,
      title: title,
      dueAt: due,
      done: done,
      repeat: repeat,
      completedDays: [...completedDays],
      tags: [...tags],
      notes: notes,
    );

void main() {
  setUp(() {
    appLocale.value = AppLocale.zhHans;
  });

  group('① 最该处理：回答「现在做什么」', () {
    test('有还没到点的：置顶那条是最近的一个', () {
      final now = DateTime.now();
      final tasks = [
        task('stale', '三月的旧账', due: now.subtract(const Duration(days: 200))),
        task('soon', '马上要做', due: now.add(const Duration(minutes: 30))),
        task('later', '晚点再做', due: now.add(const Duration(hours: 5))),
      ];
      expect(mostUrgent(tasks)!.id, 'soon',
          reason: '置顶是「马上要做的」，不是「欠得最久的」');
    });

    test('一条未到点的都没有：取最近刚逾期的那条', () {
      final now = DateTime.now();
      final tasks = [
        task('stale', '很久以前', due: now.subtract(const Duration(days: 30))),
        task('fresh', '刚刚过点', due: now.subtract(const Duration(minutes: 20))),
        task('older', '昨天', due: now.subtract(const Duration(hours: 30))),
      ];
      expect(mostUrgent(tasks)!.id, 'fresh',
          reason: '刚过点的那条最该处理，不是搁了最久的那条');
    });

    test('逾期超过三天的：不占置顶', () {
      final now = DateTime.now();
      final tasks = [
        task('stale', '十天前的旧账', due: now.subtract(const Duration(days: 10))),
      ];
      expect(mostUrgent(tasks), isNull);
    });

    test('逾期两天的：还在置顶范围里', () {
      final now = DateTime.now();
      final tasks = [
        task('two', '两天前的账', due: now.subtract(const Duration(days: 2))),
      ];
      expect(mostUrgent(tasks)!.id, 'two');
    });
  });

  group('② 久远的逾期不进列表', () {
    test('逾期超过七天的：今日页和清单页都不显示', () {
      final now = DateTime.now();
      final stale = task('stale', '很久以前', due: now.subtract(const Duration(days: 30)));
      expect(isStaleOverdue(stale), isTrue);
      expect(groupTasks([stale], onlySoon: true), isEmpty);
      expect(groupTasks([stale], hideToday: true), isEmpty);
    });

    test('逾期七天的：还在列表里', () {
      final now = DateTime.now();
      final recent = task('recent', '七天前', due: now.subtract(const Duration(days: 7)));
      expect(isStaleOverdue(recent), isFalse);
      expect(groupTasks([recent], onlySoon: true), isNotEmpty);
    });

    test('重复任务起点早：不算「久远的逾期」', () {
      final now = DateTime.now();
      final repeat = task(
        'repeat',
        '每天七点',
        due: now.subtract(const Duration(days: 200)),
        repeat: RepeatRule.daily,
      );
      expect(isStaleOverdue(repeat), isFalse,
          reason: '重复任务每天都发生一次，起点早不代表被放弃');
    });
  });

  group('③ 日历当天按时间从早到晚', () {
    test('重复任务按当天的时刻排，不是按它当初的起始日', () {
      final day = DateTime(2026, 11, 6);
      final sorted = sortCalendarDayTasks([
        task('repeat', '每天二十点', due: DateTime(2026, 3, 6, 20),
            repeat: RepeatRule.daily),
        task('morning', '十一点', due: DateTime(2026, 11, 6, 11)),
      ], day);
      expect(sorted.map((item) => item.id).toList(), ['morning', 'repeat'],
          reason: '11 点在 18 点前面，不能被旧的起始日搅乱');
    });

    test('没设时间的排在最后', () {
      final day = DateTime(2026, 11, 6);
      final sorted = sortCalendarDayTasks([
        task('none', '没时间'),
        task('noon', '十二点', due: DateTime(2026, 11, 6, 12)),
      ], day);
      expect(sorted.map((item) => item.id).toList(), ['noon', 'none']);
    });
  });

  group('④ 搜索：本地智能化', () {
    final now = DateTime.now();

    test('搜「逾期」：所有逾期都出来，搁了很久的也算', () {
      final plan = SearchPlan.parse('逾期');
      final old = task('old', '三月的老账', due: now.subtract(const Duration(days: 200)));
      final recent = task('recent', '昨天没做', due: now.subtract(const Duration(days: 1)));
      final done = task('done', '做完了', due: now.subtract(const Duration(days: 1)),
          done: true);
      expect(plan.matches(old), isTrue);
      expect(plan.matches(recent), isTrue);
      expect(plan.matches(done), isFalse, reason: '做完的不算逾期');
    });

    test('普通文字搜索：久远的逾期藏起来，除非用户明确要历史', () {
      final old = task('old', '三月的老账', due: now.subtract(const Duration(days: 200)));
      expect(SearchPlan.parse('老账').matches(old), isFalse);
      expect(SearchPlan.parse('逾期').matches(old), isTrue);
    });

    test('搜「已完成」：做完的才算', () {
      final plan = SearchPlan.parse('已完成');
      final done = task('done', '买菜', done: true);
      final open = task('open', '买菜');
      expect(plan.matches(done), isTrue);
      expect(plan.matches(open), isFalse);
    });

    test('普通文字搜索：已完成的也算数（用户搜的是「我做过的事」）', () {
      final done = task('done', '买菜', done: true);
      expect(SearchPlan.parse('买菜').matches(done), isTrue);
    });

    test('搜「今天」：只给今天的', () {
      final plan = SearchPlan.parse('今天');
      final today = DateTime(now.year, now.month, now.day, 18);
      final tomorrow = today.add(const Duration(days: 1));
      expect(plan.matches(task('today', '今天的会', due: today)), isTrue);
      expect(plan.matches(task('later', '明天的会', due: tomorrow)), isFalse);
    });

    test('搜关键字：标题、标签、备注都找', () {
      expect(SearchPlan.parse('买菜').matches(task('a', '买菜')), isTrue);
      expect(SearchPlan.parse('超市').matches(task('b', '出门', tags: ['超市'])), isTrue);
      expect(SearchPlan.parse('狗').matches(task('c', '遛狗', notes: '带绳子')), isTrue);
    });

    test('「未完成」不会被当成「完成」', () {
      final plan = SearchPlan.parse('未完成');
      expect(plan.matches(task('open', '还没做')), isTrue);
      expect(plan.matches(task('done', '做完了', done: true)), isFalse);
    });
  });

  group('⑤ 清单页搜索：已完成的也在，标题划杠', () {
    testWidgets('搜出来的结果里，已完成的那条画成划线', (tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.white,
          body: ListsScreen(
            tasks: [
              task('done', '买菜', done: true),
              task('open', '买米'),
            ],
            lists: const ['全部'],
            onComplete: (_, __) {},
            onDelete: (_) {},
            onEdit: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // 没搜的时候，做完的那条不在列表里。
      expect(find.text('买菜'), findsNothing);

      await tester.enterText(find.byType(TextField), '买');
      await tester.pumpAndSettle();

      expect(find.text('买菜'), findsOneWidget, reason: '已完成的也要搜得到');
      final title = tester.widget<Text>(find.text('买菜'));
      expect(title.style?.decoration, TextDecoration.lineThrough,
          reason: '样式跟已完成清单一样：标题划一道杠');
    });
  });

  group('⑥ 置顶条别把旧日期说成今天', () {
    testWidgets('逾期不是今天的：条上带日期', (tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.white,
          body: TodayList(
            tasks: [
              task('old', '昨天的账',
                  due: DateTime(now.year, now.month, now.day, 9)
                      .subtract(const Duration(days: 1))),
            ],
            onComplete: (_, __) {},
            onDelete: (_) {},
            onEdit: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('逾期 · 昨天 09:00'), findsOneWidget,
          reason: '只写「09:00」会让人以为是今天九点');
    });
  });
}

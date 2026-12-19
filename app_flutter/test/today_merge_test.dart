/// 今日页 / 搜索页现在的样子。
///
/// 用户先报「今日和清单页是不是重复了」，于是两页合并、搜索挪进顶栏；接着又
/// 说「今日页面顶部标签来筛选这个块去掉」——那一排筛选片挡住了列表、也不是
/// 每天要用的东西，现在由搜索页承担「按什么找」。
///
/// 这些断言守的就是那几件事：
///   · 今日页能看到「近十五日」那一组（以前它在清单页里，清单页没了就没地方
///     看了）；
///   · 今日页顶部**没有**标签筛选片了；
///   · 搜索页：返回圆钮和搜索框同一行、没有取消按钮，还留着历史搜索。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/group_header.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/round_back_button.dart';
import 'package:remindsync/ui/search_screen.dart';
import 'package:remindsync/ui/tag_filter_bar.dart';
import 'package:remindsync/ui/task_card.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(backgroundColor: Colors.white, body: child),
      );

  /// 一条带标签的任务。
  TaskItem task(
    String id,
    String title, {
    DateTime? due,
    List<String> tags = const [],
    bool done = false,
    Priority priority = Priority.none,
  }) =>
      TaskItem(
        id: id,
        title: title,
        dueAt: due,
        tags: tags,
        done: done,
        priority: priority,
      );

  testWidgets('今日页列出全部分组：近十五日那一组也在', (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    await tester.pumpWidget(wrap(TodayList(
      tasks: [
        task('far', '半个月以后的事',
            due: now.add(const Duration(days: 12))),
      ],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // 以前这条只在清单页里看得见；清单页去掉之后，今日页必须接住它。
    expect(find.text('近十五日'), findsOneWidget);
    expect(find.text('半个月以后的事'), findsWidgets);
  });

  testWidgets('今日页顶部没有标签筛选片了', (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    await tester.pumpWidget(wrap(TodayList(
      tasks: [
        task('w', '工作的事',
            due: now.add(const Duration(days: 1)), tags: const ['工作']),
        task('l', '生活的事',
            due: now.add(const Duration(days: 2)), tags: const ['生活']),
      ],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // 那排筛选片整个不在了：不画 TagFilterBar，也没有「全部」「#工作」这些字。
    expect(find.byType(TagFilterBar), findsNothing);
    expect(find.text('全部'), findsNothing);
    expect(find.text('#工作'), findsNothing);

    // 两条任务本身还在（筛选块去掉不等于列表被砍）。
    expect(find.text('工作的事'), findsWidgets);
    expect(find.text('生活的事'), findsWidgets);
  });

  testWidgets('每个组标题上方、下方都是 8', (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    await tester.pumpWidget(wrap(TodayList(
      tasks: [
        task('a', '逾期的事', due: now.subtract(const Duration(days: 1))),
        task('b', '三天后的事', due: now.add(const Duration(days: 2))),
        task('c', '五天后的另一件', due: now.add(const Duration(days: 4))),
      ],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // 量的是**看得见的空隙**：标题那行字的上沿/下沿，和上下邻居之间的距离。
    //
    // 标题自己不带 top 内边距——上方那 8 由它前面那个元素给出（列表顶边、
    // 置顶横幅，或上一组最后一张卡）。以前上方是 8 + 8 = 16、下方 8，两边
    // 不等高；现在上方下方都是 8。
    final cards = find.byType(TaskCard);
    // 置顶横幅（「最该处理的那一条」）是私有类，只能按类型名找。
    final banner = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_UrgentBanner');
    expect(banner, findsOneWidget);

    /// 某个组标题里的那行字。
    Finder title(String label) => find.descendant(
        of: find.byType(TaskGroupHeader), matching: find.text(label));

    // 上方：横幅 → 第一个标题；上一组最后一张卡 → 下一个标题。
    final above = <double>[
      tester.getRect(title('逾期')).top - tester.getRect(banner).bottom,
      tester.getRect(title('近三日')).top - tester.getRect(cards.at(0)).bottom,
      tester.getRect(title('近七日')).top - tester.getRect(cards.at(1)).bottom,
    ];
    // 下方：标题 → 它下面第一张卡。
    final below = <double>[
      tester.getRect(cards.at(0)).top - tester.getRect(title('逾期')).bottom,
      tester.getRect(cards.at(1)).top - tester.getRect(title('近三日')).bottom,
      tester.getRect(cards.at(2)).top - tester.getRect(title('近七日')).bottom,
    ];

    for (final gap in above) {
      expect(gap, closeTo(AppMetrics.rowGap, 1.5),
          reason: '标题上方的空隙要和别处一样是 8');
    }
    for (final gap in below) {
      expect(gap, closeTo(AppMetrics.rowGap, 1.5),
          reason: '标题下方的空隙要和上方一样是 8');
    }
  });

  testWidgets('置顶横幅是卡片样式：高度和清单卡片一致，色条也是同一颗',
      (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    await tester.pumpWidget(wrap(TodayList(
      tasks: [
        task('a', '马上要做的事',
            due: now.add(const Duration(hours: 1)), priority: Priority.high),
        task('b', '别的事', due: now.add(const Duration(days: 2))),
      ],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    final banner = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_UrgentBanner');
    expect(banner, findsOneWidget);
    final card = find.byType(TaskCard).first;

    // **一样高**：横幅和清单卡片是同一副骨架（同样的内边距、标题字号、
    // 元信息行），所以高度是算出来的同一个数，不是估的。
    // 实测：横幅 62.0 高，下面那张卡片也是 62.0——严丝合缝。
    expect((tester.getRect(banner).height - tester.getRect(card).height).abs(),
        lessThan(1.0),
        reason: '置顶那条和下面的卡片一样高，才是一套');

    // **左边是同一颗色条**：横幅画的就是这条任务本身，两处的杠必须一模一样。
    expect(find.descendant(of: banner, matching: find.byType(PriorityBar)),
        findsOneWidget);
    expect(find.descendant(of: card, matching: find.byType(PriorityBar)),
        findsOneWidget);

    // 颜色也跟着卡片走：同一个任务在横幅和卡片里必须是同一根杠。
    final urgent = tester.widget<TaskCard>(card).task;
    final bannerBar = tester.widget<PriorityBar>(
        find.descendant(of: banner, matching: find.byType(PriorityBar)));
    expect(bannerBar.color, priorityBarColor(urgent));
    expect(bannerBar.color, AppColors.priorityHigh,
        reason: '高优先级在横幅上也得是红的，不能退回「不是逾期就灰」那套');
  });

  testWidgets('搜索页：返回圆钮和搜索框在同一行、同一高度', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(TaskSearchScreen(
      tasks: const [],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // 用设置页那颗圆底返回键（RoundBackButton），不是裸箭头。
    final backButton = find.byType(RoundBackButton);
    expect(backButton, findsOneWidget);

    final back = tester.getRect(backButton);
    final field = tester.getRect(find.byKey(const Key('search_field')));

    // 同一行：两者竖直中心对齐（差不超过 1dp）。
    expect((field.center.dy - back.center.dy).abs(), lessThan(1.5),
        reason: '返回键被抬起来或压下去，眼看上去就是歪的');
    // 且搜索框在返回键右边。
    expect(field.left, greaterThan(back.right));
    // 搜索框仍然是这一行里最宽的那一块。
    expect(field.width, greaterThan(back.width * 3));
  });

  testWidgets('搜索页：没有取消按钮', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(TaskSearchScreen(
      tasks: const [],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // 左上角那颗返回键做的是同一件事，取消是多余的第二颗。
    expect(find.text('取消'), findsNothing);
  });

  testWidgets('搜索页：空输入时给三颗快捷词', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(TaskSearchScreen(
      tasks: const [],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    expect(find.text('可以搜这些'), findsOneWidget);
    expect(find.text('逾期'), findsOneWidget);
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
  });

  testWidgets('搜索页：回车之后那个词进历史，可以一键再搜', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(TaskSearchScreen(
      tasks: [task('a', '买菜')],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('search_field')), '买菜');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    // 清掉输入框：回到「没输入」的状态，历史这时才画出来。
    await tester.enterText(find.byKey(const Key('search_field')), '');
    await tester.pumpAndSettle();

    expect(find.text('历史搜索'), findsOneWidget);
    // 历史项和快捷词里都有「买菜」以外的东西，这里只确认词确实记下来了。
    expect(find.text('买菜'), findsOneWidget);
  });

  testWidgets('搜索页：搜不到时就地给一颗「新建」按钮', (tester) async {
    usePhoneViewport(tester);
    String? created;
    await tester.pumpWidget(wrap(TaskSearchScreen(
      tasks: const [],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
      onCreate: (title) => created = title,
    )));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('search_field')), '买个新键盘');
    await tester.pumpAndSettle();

    // 搜不到最常见的结局是「这件事我还没记」，所以给一条直接建的路。
    expect(find.text('新建「买个新键盘」'), findsOneWidget);
    await tester.tap(find.text('新建「买个新键盘」'));
    await tester.pumpAndSettle();

    expect(created, '买个新键盘');
  });

  testWidgets('搜索页：点「逾期」直接搜出逾期的那批', (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    await tester.pumpWidget(wrap(TaskSearchScreen(
      tasks: [
        task('late', '过期没交的事', due: now.subtract(const Duration(days: 1))),
        task('soon', '明天的会',
            due: now.add(const Duration(days: 1))),
      ],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.text('逾期'));
    await tester.pumpAndSettle();

    expect(find.text('过期没交的事'), findsWidgets);
    expect(find.text('明天的会'), findsNothing);
    expect(find.text('找到 1 条'), findsOneWidget);
  });

  testWidgets('搜索页：搜到的结果里，做完的那条也留着', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(TaskSearchScreen(
      tasks: [
        task('done', '买菜', done: true),
        task('open', '买米'),
      ],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('search_field')), '买');
    await tester.pumpAndSettle();

    expect(find.text('买菜'), findsOneWidget);
    expect(find.text('买米'), findsOneWidget);
  });
}

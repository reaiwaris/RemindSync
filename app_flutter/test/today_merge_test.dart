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
///   · 搜索页：返回键在最上、搜索框在它下面、没有取消按钮，还留着历史搜索。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/search_screen.dart';
import 'package:remindsync/ui/tag_filter_bar.dart';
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
  }) =>
      TaskItem(
        id: id,
        title: title,
        dueAt: due,
        tags: tags,
        done: done,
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

  testWidgets('第一组标题上方不多空一段，后面的组才留白', (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    await tester.pumpWidget(wrap(TodayList(
      tasks: [
        task('a', '逾期的事', due: now.subtract(const Duration(days: 1))),
        task('b', '三天后的事', due: now.add(const Duration(days: 2))),
      ],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    // 第一组的标题要贴着列表顶部（列表自己已经有 14 的内边距）。
    // 找标题所在的那行 Padding，读它的 top。
    EdgeInsets paddingOf(String label) {
      final padding = find
          .ancestor(of: find.text(label), matching: find.byType(Padding))
          .first;
      return tester.widget<Padding>(padding).padding as EdgeInsets;
    }

    expect(paddingOf('逾期').top, 0,
        reason: '第一组上方再加 12 就成了「逾期上面空一大块」');
    expect(paddingOf('近三日').top, greaterThan(0),
        reason: '中间那些组仍然需要一段留白把两组分开');
  });

  testWidgets('纵向间距只有两档：卡片一格、组间两格', (tester) async {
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

    /// 标题自带的那圈 Padding。
    EdgeInsets headerPadding(String label) {
      final padding = find
          .ancestor(of: find.text(label), matching: find.byType(Padding))
          .first;
      return tester.widget<Padding>(padding).padding as EdgeInsets;
    }

    // 标题与它下面第一张卡：一格。
    expect(headerPadding('逾期').bottom, AppMetrics.rowGap);
    expect(headerPadding('近三日').bottom, AppMetrics.rowGap);

    // 组与组之间：两格。以前是 10 / 12 / 6 / 14 四个不同的数，
    // 从上往下读间距忽宽忽窄。
    expect(headerPadding('近三日').top, AppMetrics.groupGap);
    expect(AppMetrics.groupGap, AppMetrics.rowGap * 2,
        reason: '组间正好是两格，节奏才是「一致」的');

    // 卡片之间也是一格：找卡片外面那层 bottom padding。
    final rows = tester
        .widgetList<Padding>(find.byType(Padding))
        .where((p) => p.padding is EdgeInsets &&
            ((p.padding as EdgeInsets).bottom == AppMetrics.rowGap &&
                (p.padding as EdgeInsets).left == 0 &&
                (p.padding as EdgeInsets).top == 0))
        .toList();
    expect(rows, isNotEmpty, reason: '卡片之间用 rowGap');
  });

  testWidgets('搜索页：返回键在最上，搜索框在它下面', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(TaskSearchScreen(
      tasks: const [],
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    )));
    await tester.pumpAndSettle();

    final back = tester.getRect(find.byTooltip('返回'));
    final field = tester.getRect(find.byKey(const Key('search_field')));

    // 搜索框在返回键下方：以前两者挤在同一行，输入框只剩一半宽。
    expect(field.top, greaterThanOrEqualTo(back.bottom - 1));
    // 搜索框比返回键宽得多：这才是「独占一行」。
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

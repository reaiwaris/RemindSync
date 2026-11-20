/// 「今日页 / 清单页合并」之后的行为。
///
/// 用户报的是：今日页和清单页长得一模一样，看着像同一个功能写了两遍。
/// 于是清单页去掉，搜索挪到顶栏，今日页列出**全部**待办，标签筛选变成看得见
/// 的一排筛选片。
///
/// 这些断言守的就是那几件新事：
///   · 今日页能看到「近十五日」那一组（以前它在清单页里，清单页没了就没地方
///     看了）；
///   · 标签筛选片画在明面上，点一下就换一组；
///   · 搜索是一整页，空输入时给几颗能直接点的快捷词。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/search_screen.dart';
import 'package:remindsync/ui/tag_filter_bar.dart';

/// 筛选状态住在外面（和 HomeShell 一样）：换一颗片，整页跟着重画。
class _Host extends StatefulWidget {
  const _Host({required this.tasks, required this.tags});

  final List<TaskItem> tasks;
  final List<String> tags;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  String selected = '';

  @override
  Widget build(BuildContext context) {
    return TodayList(
      tasks: widget.tasks,
      tags: widget.tags,
      selectedTag: selected,
      onSelectTag: (tag) => setState(() => selected = tag),
      onComplete: (_, __) {},
      onDelete: (_) {},
      onEdit: (_) {},
    );
  }
}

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

  testWidgets('标签筛选片画在明面上：全部 + 每个标签都看得见', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(wrap(_Host(
      tasks: [
        task('w', '工作的事', tags: const ['工作']),
        task('l', '生活的事', tags: const ['生活']),
      ],
      tags: const ['工作', '生活'],
    )));
    await tester.pumpAndSettle();

    expect(find.byType(TagFilterBar), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('#工作'), findsOneWidget);
    expect(find.text('#生活'), findsOneWidget);
  });

  testWidgets('点一颗筛选片：只剩那一组的任务', (tester) async {
    usePhoneViewport(tester);
    final now = DateTime.now();
    await tester.pumpWidget(wrap(_Host(
      tasks: [
        task('w', '工作的事',
            due: now.add(const Duration(days: 1)), tags: const ['工作']),
        task('l', '生活的事',
            due: now.add(const Duration(days: 2)), tags: const ['生活']),
      ],
      tags: const ['工作', '生活'],
    )));
    await tester.pumpAndSettle();

    // 两张卡都在。
    expect(find.text('工作的事'), findsWidgets);
    expect(find.text('生活的事'), findsWidgets);

    await tester.tap(find.text('#工作'));
    await tester.pumpAndSettle();

    expect(find.text('工作的事'), findsWidgets);
    expect(find.text('生活的事'), findsNothing);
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

/// 删除一条之后，**下面那条不能跟着从界面上消失**。
///
/// 用户报的现象：今日 / 清单页删除一条任务，紧接着它下面的那条也空了；
/// 切到别的页面再切回来，下面那条又出现——说明数据没被删，是列表的
/// **界面状态错位**：
///
///   · 被删的卡片在 `SizeTransition` 里已经收到 0 高度（删除动画的终点）；
///   · 列表重建时，同一位置的 `TaskCard` 没有 `key`，Flutter 按**位置**
///     复用 Element / State，于是被删那张的「零高度 + 全透明」状态被
///     下面那条新卡继承，看起来就是「两条一起没了」。
///
/// 这个测试把那条路径原样走一遍：从卡片的删除动画开始（[TaskCardFx]），
/// 到父级重新加载、重新分组（和 HomeShell 的删除路径一致），中间**不切页**。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';
import 'package:remindsync/ui/task_card.dart';

void main() {
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  /// 三条同一分组（近三日）的任务。用「两天后」而不是「今天几点」：
  /// 分组不会因为跑测试时刚好过了某个整点而换组。
  List<TaskItem> threeTasks() {
    final now = DateTime.now();
    final due = DateTime(now.year, now.month, now.day, 12)
        .add(const Duration(days: 2));
    return [
      TaskItem(id: 'a', title: '任务 A', dueAt: due),
      TaskItem(id: 'b', title: '任务 B', dueAt: due.add(const Duration(hours: 1))),
      TaskItem(id: 'c', title: '任务 C', dueAt: due.add(const Duration(hours: 2))),
    ];
  }

  /// 一个缩小的 HomeShell：删除只写「库」，然后走同一条 `_reload` 路径。
  ///
  /// 真正的 HomeShell 要打开 SQLite，测试里拖不动；这里保留它删除后的行为：
  /// 先落库，再从库里重新读一遍并重新分组——不再对 `_tasks` 做局部 remove。
  Widget harness({required bool listsPage}) => MaterialApp(
        home: Scaffold(
          body: _DeletingList(tasks: threeTasks(), listsPage: listsPage),
        ),
      );

  /// 按任务 id 找卡片：不依赖 key，删除前后都能找到（找不到才是真的没了）。
  Finder cardOf(String id) => find.byWidgetPredicate(
        (widget) => widget is TaskCard && widget.task.id == id,
      );

  /// 读分组标题旁边那个数字（「近三日 3」里的 3）。
  Finder groupCountText(String label, String count) {
    final header = find.ancestor(
      of: find.text(label),
      matching: find.byType(Row),
    ).first;
    return find.descendant(of: header, matching: find.text(count));
  }

  Future<void> expectMiddleDeleteLeavesRest(
    WidgetTester tester, {
    required bool listsPage,
  }) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(harness(listsPage: listsPage));
    await tester.pumpAndSettle();

    // 三条都在同一组里。
    expect(find.text('近三日'), findsOneWidget);
    expect(groupCountText('近三日', '3'), findsOneWidget);
    expect(cardOf('a'), findsOneWidget);
    expect(cardOf('b'), findsOneWidget);
    expect(cardOf('c'), findsOneWidget);

    // 走用户实际的删除路径：卡片播放溶解动画，动画结束才通知父级删除。
    expect(TaskCardFx.requestDelete('b'), isTrue);
    await tester.pump();
    // 比 260ms 的退场动画长一点，让 onDelete 真正触发。
    await tester.pump(const Duration(milliseconds: 300));
    // 父级重新加载 + 重新分组。
    await tester.pumpAndSettle();

    // 被删的那条走了。
    expect(find.text('任务 B'), findsNothing);
    expect(cardOf('b'), findsNothing);

    // 下面的任务 C **立即**还在——没有切页、没有重建整棵树。
    expect(cardOf('c'), findsOneWidget);
    expect(find.text('任务 C').hitTestable(), findsOneWidget,
        reason: '任务 C 不能被删掉的那张卡的零高度状态吃掉');

    // 而且是真的占着位置，不是留了一个不可见的空壳。
    for (final id in ['a', 'c']) {
      final card = cardOf(id);
      expect(card, findsOneWidget);
      expect(
        tester.getSize(card).height,
        greaterThan(20),
        reason: '任务 $id 的卡片应该还有正常高度，不能被 SizeTransition 收成 0',
      );
    }

    // 每张卡都有稳定 key：下一次重建按 id 复用，而不是按位置。
    expect(find.byKey(const ValueKey('a')), findsOneWidget);
    expect(find.byKey(const ValueKey('c')), findsOneWidget);

    // 分组数量重新算过：从 3 变成 2。
    expect(groupCountText('近三日', '2'), findsOneWidget);
    expect(groupCountText('近三日', '3'), findsNothing);
  }

  testWidgets('今日页删除中间一条：剩下的两条立即都在，分组数量跟着减一',
      (tester) async {
    await expectMiddleDeleteLeavesRest(tester, listsPage: false);
  });

  testWidgets('清单页删除中间一条：剩下的两条立即都在，分组数量跟着减一',
      (tester) async {
    await expectMiddleDeleteLeavesRest(tester, listsPage: true);
  });
}

class _DeletingList extends StatefulWidget {
  const _DeletingList({required this.tasks, required this.listsPage});

  final List<TaskItem> tasks;

  /// true 渲染「清单」页，false 渲染「今日」页。
  final bool listsPage;

  @override
  State<_DeletingList> createState() => _DeletingListState();
}

class _DeletingListState extends State<_DeletingList> {
  /// 数据库：`null` 表示这一行已经被软删除。
  late final Map<String, TaskItem?> _rows = {
    for (final task in widget.tasks) task.id: task,
  };

  late List<TaskItem> _tasks = List.of(widget.tasks);

  /// 和 HomeShell._reload 一样：从库里重新读，重新算分组。
  Future<void> _reload() async {
    // 一次异步往返：删除落库不是同步的。
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    setState(() {
      _tasks = [
        for (final row in _rows.values)
          if (row != null) row,
      ];
    });
  }

  void _delete(TaskItem task) {
    _rows[task.id] = null;
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.listsPage) {
      return ListsScreen(
        tasks: _tasks,
        // 清单已经移除：这里只有固定的一档「全部」。
        lists: const ['全部'],
        onComplete: (_, __) {},
        onDelete: _delete,
        onEdit: (_) {},
      );
    }
    return TodayList(
      tasks: _tasks,
      onComplete: (_, __) {},
      onDelete: _delete,
      onEdit: (_) {},
    );
  }
}

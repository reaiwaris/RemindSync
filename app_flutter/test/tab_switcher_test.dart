/// tab 切换的过渡层：结构恒定，State 不丢。
///
/// 用户报过「从别的页面返回，今日页逾期分类下面出现一大块灰色」——那块灰是
/// Flutter release 模式下的错误框（`RenderErrorBox`，无界高度下高 100000dp），
/// 说明有东西在重建过程中抛了异常。
///
/// 根因在这里：旧写法用 `AnimatedSwitcher`，它认的是「child 这个 **Widget
/// 实例**变了没有」。首页每次重建（从设置页返回就会重建）都会重新 `_body()`
/// 一次，拿到新实例 —— `AnimatedSwitcher` 于是以为「换页了」，把整棵 tab
/// 子树拆掉重建，State 全丢、GlobalKey 转交。
///
/// 这几条测试把「结构恒定」这件事钉死。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/error_guard.dart';
import 'package:remindsync/ui/tab_switcher.dart';

void main() {
  testWidgets('父级重建（动画开关变了）不重建内容：State 不丢', (tester) async {
    var inits = 0;

    Widget host(bool animated) => MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: TabSwitcher(
                    tabId: 0,
                    animated: animated,
                    builder: (context) => _Counter(onInit: () => inits++),
                  ),
                ),
              ],
            ),
          ),
        );

    await tester.pumpWidget(host(true));
    expect(inits, 1);

    // 模拟「在设置页把动画效果关掉，然后返回」：父级重建 + 动画开关变了。
    await tester.pumpWidget(host(false));
    await tester.pumpAndSettle();

    expect(inits, 1,
        reason: '只是父级重建，内容的 State 不该被重建 —— '
            '重建就会丢滚动位置、丢日历看的那天，还可能撞上 GlobalKey');
  });

  testWidgets('父级重建（动画开关没变）同样不重建内容', (tester) async {
    var inits = 0;

    Widget host() => MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: TabSwitcher(
                    tabId: 0,
                    animated: true,
                    builder: (context) => _Counter(onInit: () => inits++),
                  ),
                ),
              ],
            ),
          ),
        );

    await tester.pumpWidget(host());
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    expect(inits, 1);
  });

  testWidgets('真的换 tab 时内容才重建', (tester) async {
    var inits = 0;

    Widget host(int tabId) => MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: TabSwitcher(
                    tabId: tabId,
                    animated: true,
                    // 两个 tab 的内容是**不同类型**的（真实 App 里是今日页和
                    // 日历页），这样才能看出内容确实换了。
                    builder: (context) => tabId == 0
                        ? _Counter(onInit: () => inits++)
                        : _OtherCounter(onInit: () => inits++),
                  ),
                ),
              ],
            ),
          ),
        );

    await tester.pumpWidget(host(0));
    expect(inits, 1);

    await tester.pumpWidget(host(1));
    await tester.pumpAndSettle();
    expect(inits, 2, reason: '换 tab 本来就该换内容');
  });

  testWidgets('动画开关关掉时换 tab：直接到终态，不播动画', (tester) async {
    Widget host(int tabId) => MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: TabSwitcher(
                    tabId: tabId,
                    animated: false,
                    builder: (context) => const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        );

    await tester.pumpWidget(host(0));
    await tester.pumpWidget(host(1));
    // 一帧就到位：内容不透明、也没有滑动位移。
    await tester.pump();

    final fade = tester.widget<FadeTransition>(find.descendant(
      of: find.byType(TabSwitcher),
      matching: find.byType(FadeTransition),
    ));
    expect(fade.opacity.value, 1.0);
  });

  testWidgets('带 GlobalKey 的内容：父级重建不撞车', (tester) async {
    final key = GlobalKey();

    Widget host(bool animated) => MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: TabSwitcher(
                    tabId: 0,
                    animated: animated,
                    builder: (context) => SizedBox(key: key, height: 10),
                  ),
                ),
              ],
            ),
          ),
        );

    await tester.pumpWidget(host(true));
    await tester.pumpWidget(host(false));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('错误兜底：空卡片有高度上限，撑不爆列表', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          // 滚动视图里的子项高度是无界的——Flutter 默认的错误框正是在这里
          // 涨成 100000dp，把整块列表区顶成一片灰。
          body: SingleChildScrollView(
            child: Column(
              children: [
                BrokenCard(),
                Text('下面还在'),
              ],
            ),
          ),
        ),
      ),
    );

    final size = tester.getSize(find.byType(BrokenCard));
    expect(size.height, lessThanOrEqualTo(BrokenCard.maxHeight),
        reason: '兜底卡片必须有上限，否则跟默认错误框一样会撑爆页面');
    expect(find.text('下面还在'), findsOneWidget,
        reason: '一块空卡片不该把后面的内容顶出屏幕');
  });
}

/// 记一次 initState 的计数器。
class _Counter extends StatefulWidget {
  const _Counter({required this.onInit});

  final VoidCallback onInit;

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// 第二个 tab 的内容：类型跟 [_Counter] 一样就不算换了。
class _OtherCounter extends StatefulWidget {
  const _OtherCounter({required this.onInit});

  final VoidCallback onInit;

  @override
  State<_OtherCounter> createState() => _OtherCounterState();
}

class _OtherCounterState extends State<_OtherCounter> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

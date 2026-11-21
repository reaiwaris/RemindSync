/// 悬浮底部栏底下那道渐变磨砂幕布。
///
/// 用户报的是「底部栏悬浮的时候跟底部有个重叠的现象」：悬浮栏浮在内容上面，
/// 列表滚到底时卡片会从胶囊底下穿过去，白卡片和胶囊撞在一起。
///
/// 这条幕布就是解决这件事的：
///   * 栏那一段给一层磨砂——内容进到栏的范围就被糊掉；
///   * 栏上面再接一截渐变带——内容从清晰一路溶进页面底色。
///
/// 参照的是 iOS 的 scroll edge effect（`UIScrollEdgeEffect`，挂在滚动视图上
/// 而不是玻璃上）：它用一小段距离把内容逐步糊掉，并随滚动淡入。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  const barHeight = 76.0;

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [BottomScrollEdge(barHeight: barHeight)],
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('幕布贴着屏幕底：栏那一段 + 上面一截渐变带', (tester) async {
    await pump(tester);

    final edge = tester.getRect(find.byType(BottomScrollEdge));
    // 底边就是屏幕底：内容从这一带往上溶。
    expect(edge.bottom, closeTo(2800 / 3, 0.5));
    // 高度 = 栏那一段 + 渐变带。
    expect(edge.height, closeTo(barHeight + AppMetrics.bottomEdgeFade, 0.5));
  });

  testWidgets('栏那一段有磨砂，内容进到栏的范围就被糊掉', (tester) async {
    await pump(tester);

    final filters = find.descendant(
        of: find.byType(BottomScrollEdge), matching: find.byType(BackdropFilter));
    expect(filters, findsWidgets, reason: '没有磨砂的话内容只是被盖住，不是被糊掉');
  });

  testWidgets('磨砂是逐层递进的，不是一整块', (tester) async {
    await pump(tester);

    // 一整块磨砂的话，上沿会是一条**直线**：内容在那里突然就糊了。用户报
    // 「不是突然就出现一个模糊区域，就是一个渐变」——所以这里要好几层，越靠
    // 下面越强、盖的范围越小。
    final filters = find
        .descendant(
            of: find.byType(BottomScrollEdge), matching: find.byType(BackdropFilter))
        .evaluate()
        .toList();
    expect(filters.length, greaterThanOrEqualTo(3),
        reason: '一层糊不出渐变，得一层层叠上去');

    // 每层盖住的高度：一层比一层矮（越强的糊盖得越窄）。
    final heights = filters
        .map((e) => (e.findRenderObject()! as RenderBox).size.height)
        .toList();
    for (var i = 1; i < heights.length; i++) {
      expect(heights[i], lessThan(heights[i - 1]),
          reason: '越强的糊应该盖得越窄');
    }

    // 顶层那一层最弱：它自己的上沿几乎看不出来（用户看到的硬边就是它）。
    final top = (filters.first.findRenderObject()! as RenderBox).size.height;
    expect(top, closeTo(barHeight + AppMetrics.bottomEdgeFade, 0.5),
        reason: '最弱的一层盖住整条带');
  });

  testWidgets('每一层磨砂都被裁一刀：不然整页都糊了', (tester) async {
    await pump(tester);

    // [BackdropFilter] 模糊的是它所在的**整个图层**：不裁的话滤镜的输入范围
    // 是整张画布，整页内容都跟着糊（用户报过的就是这个）。玻璃面那边也是
    // 靠外面的 ClipRRect 才只糊玻璃那一块（见 `GlassSurface`）。
    //
    // 这里除了断言「有 ClipRect」，还要断言它**套在滤镜外面**——并排摆着
    // 等于没裁。
    final clips = find.descendant(
      of: find.byType(BottomScrollEdge),
      matching: find.byType(ClipRect),
    );
    final filters = find.descendant(
        of: find.byType(BottomScrollEdge), matching: find.byType(BackdropFilter));

    expect(filters, findsWidgets);
    expect(clips, findsNWidgets(filters.evaluate().length),
        reason: '少一刀就糊成整页了');

    for (final filter in filters.evaluate()) {
      expect(
        find.descendant(of: clips, matching: find.byElementPredicate(
            (e) => e.widget == filter.widget)),
        findsOneWidget,
        reason: '滤镜必须在 ClipRect 里面',
      );
    }
  });

  testWidgets('底色是渐变：从透明一路到底部最浓', (tester) async {
    await pump(tester);

    final gradients = tester
        .widgetList<DecoratedBox>(find.descendant(
            of: find.byType(BottomScrollEdge), matching: find.byType(DecoratedBox)))
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>()
        .toList();

    expect(gradients, hasLength(1));
    final g = gradients.first;
    // 上沿全透明：内容在幕布顶上还是清楚的。
    expect(g.colors.first.a, 0.0);
    // 越往下越浓。
    for (var i = 1; i < g.colors.length; i++) {
      expect(g.colors[i].a, greaterThan(g.colors[i - 1].a));
    }
    // 底部不到 1：留着一点内容在底下，用户才看得出「下面还有」。
    expect(g.colors.last.a, lessThan(1.0));
  });

  testWidgets('幕布不吃手势：底下的列表照样能滚', (tester) async {
    await pump(tester);

    expect(
      find.descendant(
          of: find.byType(BottomScrollEdge), matching: find.byType(IgnorePointer)),
      findsOneWidget,
      reason: '幕布盖在列表上，不挡住的话底下一块就滚不动了',
    );
  });
}

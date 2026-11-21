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

    expect(
      find.descendant(
          of: find.byType(BottomScrollEdge), matching: find.byType(BackdropFilter)),
      findsOneWidget,
      reason: '没有磨砂的话内容只是被盖住，不是被糊掉',
    );
  });

  testWidgets('两段底色接得上：交界处不透明度是同一个数', (tester) async {
    await pump(tester);

    // 渐变带那一段：上沿透明、下沿 _edgeAlpha。
    // 栏那一段：上沿 _edgeAlpha、下沿 _floorAlpha。
    final gradients = tester
        .widgetList<DecoratedBox>(find.descendant(
            of: find.byType(BottomScrollEdge), matching: find.byType(DecoratedBox)))
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>()
        .toList();

    expect(gradients, hasLength(2));
    // 上面那段：透明 → 有色。
    expect(gradients[0].colors.first.a, 0.0);
    expect(gradients[0].colors.last.a, greaterThan(0));
    // 下面那段：跟上面那段**同色同浓度**接着往下走。
    expect(gradients[1].colors.first.a, gradients[0].colors.last.a,
        reason: '两段的交界必须接得上，不然中间有一条硬边');
    expect(gradients[1].colors.last.a, greaterThan(gradients[1].colors.first.a));
    // 底色不到 1：留着一点内容在底下，用户才看得出「下面还有」。
    expect(gradients[1].colors.last.a, lessThan(1.0));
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

  testWidgets('磨砂必须被裁一刀：不然整页都糊了', (tester) async {
    await pump(tester);

    // [BackdropFilter] 模糊的是它所在的**整个图层**，不裁的话滤镜的输入范围
    // 是整张画布——整页内容都跟着糊。玻璃面那边是靠外面的 ClipRRect 才只糊
    // 玻璃那一块的（见 `GlassSurface`）。这里也必须有同一刀。
    final clip = find.descendant(
      of: find.byType(BottomScrollEdge),
      matching: find.byType(ClipRect),
    );
    expect(clip, findsOneWidget, reason: '少这一刀，整页都糊');

    // 裁剪必须真的套在滤镜外面，而不是并排摆着。
    final filter = find.descendant(
        of: find.byType(BottomScrollEdge), matching: find.byType(BackdropFilter));
    expect(
      find.descendant(of: clip, matching: filter),
      findsOneWidget,
      reason: '滤镜必须在 ClipRect 里面',
    );
  });

  testWidgets('磨砂只作用在幕布那一段：上面的内容还是清楚的', (tester) async {
    await pump(tester);

    // [BackdropFilter] 模糊的是它所在的**整个图层**：不裁的话滤镜的输入范围
    // 是整张画布，整页内容都跟着糊（用户报过的就是这个）。玻璃面那边也是
    // 靠外面的 ClipRRect 才只糊玻璃那一块（见 `GlassSurface`）。
    //
    // 这里除了断言「有 ClipRect」，还要断言它**套在滤镜外面**——并排摆着
    // 等于没裁。
    final clip = find.descendant(
      of: find.byType(BottomScrollEdge),
      matching: find.byType(ClipRect),
    );
    expect(clip, findsOneWidget, reason: '少这一刀，整页都糊');

    final filter = find.descendant(
        of: find.byType(BottomScrollEdge), matching: find.byType(BackdropFilter));
    expect(filter, findsOneWidget);
    expect(
      find.descendant(of: clip, matching: filter),
      findsOneWidget,
      reason: '滤镜必须在 ClipRect 里面',
    );

    // 裁剪之后磨砂只作用在幕布那一段：它的盒子就是栏的高度，不是整屏。
    final box = tester.renderObject<RenderBox>(filter);
    expect(box.size.height, closeTo(barHeight, 0.5));
    expect(box.size.width, closeTo(400, 0.5), reason: '整屏宽，不是更宽');
  });
}

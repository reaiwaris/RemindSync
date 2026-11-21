/// 悬浮底部栏底下那道渐变幕布。
///
/// 用户报的是「底部栏悬浮的时候跟底部有个重叠的现象」：悬浮栏浮在内容上面，
/// 列表滚到底时卡片会从胶囊底下穿过去，白卡片和胶囊撞在一起。
///
/// 这条幕布就是解决这件事的，而且是**纯颜色渐变**：从页面底色（完全透明）
/// 一路渐变到实心的页面底色，内容溶进底色里，而不是撞在胶囊上。
///
/// 之前用「多层不同强度的模糊」叠出渐变，实测是「下面突然多了一块方形的
/// 模糊区」——模糊的边界永远是硬的，叠几层也叠不出渐变。现在不再用滤镜。
///
/// 渐变的中段锚在**胶囊上沿**上（那一处浓度 0.85），不是一条固定曲线：
/// 带子随手势条高度和渐变带长度变，固定曲线一摊薄，胶囊上沿的浓度就掉下去，
/// 用户就说「分不清哪个是悬浮栏的边界」。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  const barHeight = 76.0;

  setUp(() {
    // 外观是全局静态值：别的测试改过要复位，否则底色断言会读到深色/玻璃值。
    AppColors.applyBrightness(Brightness.light);
    AppColors.glassEnabled = false;
  });

  tearDown(() {
    AppColors.applyBrightness(Brightness.light);
    AppColors.glassEnabled = false;
  });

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

  /// 幕布上那条渐变：颜色表和落点表。
  LinearGradient gradientOf(WidgetTester tester) {
    final gradients = tester
        .widgetList<DecoratedBox>(find.descendant(
            of: find.byType(BottomScrollEdge),
            matching: find.byType(DecoratedBox)))
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>()
        .toList();
    expect(gradients, hasLength(1), reason: '幕布就该是一条渐变，不多不少');
    return gradients.first;
  }

  testWidgets('幕布贴着屏幕底：栏那一段 + 上面一截渐变带', (tester) async {
    await pump(tester);

    final edge = tester.getRect(find.byType(BottomScrollEdge));
    // 底边就是屏幕底：内容从这一带往上溶。
    expect(edge.bottom, closeTo(2800 / 3, 0.5));
    // 高度 = 栏那一段 + 渐变带。
    expect(edge.height, closeTo(barHeight + AppMetrics.bottomEdgeFade, 0.5));
  });

  testWidgets('幕布是纯颜色渐变，不再有模糊层', (tester) async {
    await pump(tester);

    // 之前这里叠了四层不同 sigma 的 `BackdropFilter`，做出来的观感是「下面
    // 突然多了一块方形的模糊区」——模糊的边界永远是硬的，叠不出渐变。
    // 现在整条幕布只有颜色，再没有任何滤镜。
    expect(
      find.descendant(
          of: find.byType(BottomScrollEdge), matching: find.byType(BackdropFilter)),
      findsNothing,
      reason: '要的是颜色渐变，别又把模糊加回来',
    );
  });

  testWidgets('渐变从透明一路到底部最浓，没有断点', (tester) async {
    await pump(tester);

    final g = gradientOf(tester);
    final colors = g.colors;
    final stops = g.stops!;
    // 上沿全透明：内容在幕布顶上还是清楚的。
    expect(colors.first.a, 0.0);
    // 底部完全溶进页面底色：内容不会跟胶囊撞在一起。
    expect(colors.last.a, 1.0);
    // 中间一路递上去，没有哪一段是平的（那就是「一块区域」的形状）。
    for (var i = 1; i < colors.length; i++) {
      expect(colors[i].a, greaterThan(colors[i - 1].a),
          reason: '第 $i 档比上一档淡，渐变就断了');
    }
    // 落点也从 0 走到 1，且跟颜色一一对应。
    expect(stops, hasLength(colors.length));
    expect(stops.first, 0.0);
    expect(stops.last, 1.0);
    for (var i = 1; i < stops.length; i++) {
      expect(stops[i], greaterThan(stops[i - 1]));
    }
  });

  testWidgets('渐变只有一个色相：明暗只差在不透明度上', (tester) async {
    await pump(tester);

    final g = gradientOf(tester);
    final colors = g.colors;
    final first = colors.first;
    for (final c in colors) {
      expect(c.r, closeTo(first.r, 0.001));
      expect(c.g, closeTo(first.g, 0.001));
      expect(c.b, closeTo(first.b, 0.001));
    }
    // 浅色主题下这个色相是页面底色本身（白）。
    expect(first.r, closeTo(AppColors.page.r, 0.001));
  });

  testWidgets('渐变方向是从上往下', (tester) async {
    await pump(tester);

    final g = gradientOf(tester);
    expect(g.begin, Alignment.topCenter);
    expect(g.end, Alignment.bottomCenter);
  });

  testWidgets('胶囊上沿那一处的浓度是 0.85：栏的边界才看得清', (tester) async {
    await pump(tester);

    final g = gradientOf(tester);
    final colors = g.colors;
    final stops = g.stops!;
    const band = barHeight + AppMetrics.bottomEdgeFade;

    // 胶囊上沿（从屏幕底往上 bottomGap + height 那一处）在幕布里的相对位置。
    const capsuleTop =
        AppMetrics.floatingBarBottomGap + AppMetrics.floatingBarHeight;
    const anchor = (band - capsuleTop) / band;

    // 在锚点上插值出浓度。
    double alphaAtAnchor() {
      for (var i = 1; i < stops.length; i++) {
        if (stops[i] >= anchor) {
          final u = (anchor - stops[i - 1]) / (stops[i] - stops[i - 1]);
          return colors[i - 1].a + (colors[i].a - colors[i - 1].a) * u;
        }
      }
      return colors.last.a;
    }

    // 用户报过「悬浮底部栏跟后面元素有重叠，看不清哪个是栏的边界」：
    // 胶囊上沿如果只遮掉四成多，卡片的下缘还透得出来，两边就糊在一起。
    // 这里把那一处的浓度钉在 0.85——只剩 15% 的内容透出来。
    expect(alphaAtAnchor(), closeTo(0.85, 0.01),
        reason: '胶囊上沿的浓度被改了，用户那条「边界看不清」就会回来');

    // 锚点之前也不能有死平的段落：那样上沿会留一道起痕。
    final before = stops.indexWhere((s) => s >= anchor);
    for (var i = 1; i < before; i++) {
      expect(colors[i].a, greaterThan(colors[i - 1].a));
    }
  });

  testWidgets('渐变带够长：够把卡片下缘化掉', (tester) async {
    await pump(tester);

    // 32 那一版太短，最后一张卡片的下缘还露在幕布外面，跟胶囊撞在一起。
    // 48 是重新量过的一档。
    expect(AppMetrics.bottomEdgeFade, greaterThanOrEqualTo(48));

    final edge = tester.getRect(find.byType(BottomScrollEdge));
    expect(edge.height, closeTo(barHeight + 48, 0.5));
  });

  testWidgets('深色主题下渐变换成深色那一档', (tester) async {
    AppColors.applyBrightness(Brightness.dark);
    await pump(tester);

    final g = gradientOf(tester);
    final colors = g.colors;
    // 深色主题下页面底色是近黑：幕布是一层黑纱，而不是白纱。
    expect(colors.first.r, lessThan(0.5));
    expect(colors.first.r, closeTo(AppColors.page.r, 0.001));
    // 深浅两套是同一个形状，只是颜色反过来。
    expect(colors.first.a, 0.0);
    expect(colors.last.a, 1.0);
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

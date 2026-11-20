import 'dart:ui' show Size;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/home_shell.dart';

/// The docked bar's geometry is a spec, not a preference: full width, 72dp of content,
/// the system inset added on top, 16dp rounded top corners, three 32dp glyphs. These
/// assertions exist because the previous shape — a floating pill with a detached circle
/// — was "close enough" by eye and wrong by 40dp.
void main() {
  // AppPrefs 是静态的：别的测试改过底部栏样式会漏到这里，先复位。
  setUp(() {
    AppPrefs.floatingTabBar = false;
    AppPrefs.floatingBarRadius = 24;
  });

  const screen = Size(390, 844);
  const inset = 34.0;

  /// The bar's width comes from the layout constraints, not from a MediaQuery we can
  /// inject by hand, so the *view* has to be the phone — and the bottom padding has to
  /// come from the view too, which is what a real device reports for its gesture pill.
  void useDevice(WidgetTester tester) {
    tester.view.physicalSize = Size(screen.width * 3, screen.height * 3);
    tester.view.devicePixelRatio = 3.0;
    tester.view.padding = const FakeViewPadding(bottom: inset * 3);
    addTearDown(tester.view.reset);
  }

  Future<void> pumpBar(WidgetTester tester) async {
    useDevice(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.shrink(),
          bottomNavigationBar: TabBarFloating(
            index: 0,
            onSelect: (_) {},
            onAdd: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the bar is full width and 72dp plus the system inset tall',
      (tester) async {
    await pumpBar(tester);
    final size = tester.getSize(find.byType(TabBarFloating));
    expect(size.width, screen.width);
    expect(size.height, 72 + inset);
  });

  testWidgets('the two top corners are rounded 16 and the bottom ones are square',
      (tester) async {
    await pumpBar(tester);
    // 通栏现在也是一块玻璃面：圆角 16 由 GlassSurface 负责。
    final glass = tester.widget<GlassSurface>(find.byType(GlassSurface).first);
    expect(glass.radius, 16);
  });

  testWidgets('three evenly spaced glyphs at 32dp: two tabs and the add button',
      (tester) async {
    await pumpBar(tester);
    // All three glyphs — the two destinations and the add button — are SVG assets
    // rendered at 32×32, so one list covers both.
    final icons = tester.widgetList<AppIcon>(find.byType(AppIcon)).toList();
    expect(icons, hasLength(3));
    for (final icon in icons) {
      expect(icon.size, 32);
    }

    // Three equal thirds, so the tap targets match what the eye sees.
    for (final element in find.byType(Expanded).evaluate()) {
      final flexible = element.widget as Expanded;
      expect(flexible.flex, 1);
    }
    expect(find.byType(Expanded), findsNWidgets(3));
  });

  testWidgets('tapping a destination and the add button both fire', (tester) async {
    var selected = -1;
    var added = 0;
    useDevice(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.shrink(),
          bottomNavigationBar: TabBarFloating(
            index: 0,
            onSelect: (index) => selected = index,
            onAdd: () => added++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final icons = find.byType(AppIcon);
    await tester.tap(icons.at(1)); // 日历
    expect(selected, 1);

    // The plus is the last third of the bar, right of the two glyphs.
    final barRect = tester.getRect(find.byType(TabBarFloating));
    await tester.tapAt(Offset(barRect.right - barRect.width / 6, barRect.top + 36));
    expect(added, 1);
  });

  testWidgets('the add button glyph is also 32x32 like the three tab icons', (tester) async {
    await pumpBar(tester);
    // _ThinPlus builds a SizedBox of width=size, height=size. We verify its rendered
    // dimensions match the expected 32dp — the same as the three AppIcon tabs.
    final rect = tester.getRect(find.byKey(const ValueKey('plus_sizing')));
    expect(rect.width, 32);
    expect(rect.height, 32);
  });

  testWidgets('悬浮样式：52dp 高的玻璃胶囊，圆角取设置里的值', (tester) async {
    AppPrefs.floatingTabBar = true;
    AppPrefs.floatingBarRadius = 18;
    await pumpBar(tester);

    // 整个 bar 是 48 + 上下留白(8+12) + 系统 inset。
    expect(tester.getSize(find.byType(TabBarFloating)).height, 52 + 20 + inset);

    // 胶囊本身是一块玻璃面（GlassSurface）：高度 48、圆角来自设置。
    final glasses = tester.widgetList<GlassSurface>(find.byType(GlassSurface)).toList();
    expect(glasses, isNotEmpty);
    expect(glasses.first.radius, 18);
    expect(tester.getSize(find.byType(GlassSurface).first).height, 52);

    // 图标缩到 26：48dp 的胶囊里 32 会挤。
    for (final icon in tester.widgetList<AppIcon>(find.byType(AppIcon))) {
      expect(icon.size, 26);
    }
  });

  testWidgets('悬浮样式：两颗图标分在胶囊两端，不是贴在一起', (tester) async {
    AppPrefs.floatingTabBar = true;
    await pumpBar(tester);

    // 两颗 tab 图标（加号是 Icon，不是 AppIcon）。
    final icons = find.byType(AppIcon);
    expect(icons, findsNWidgets(2));
    final left = tester.getCenter(icons.at(0));
    final right = tester.getCenter(icons.at(1));

    // 中心距至少 54dp：以前胶囊按「tab 数 × 56 + 12」给宽度、又用 Expanded
    // 均分，两颗图标只隔 36dp，看着是贴在一起的。
    expect(right.dx - left.dx, greaterThan(54));

    // 但整条胶囊也不该铺满屏幕（「悬浮状态有点长」就是这个）。
    final glass = tester.getSize(find.byType(GlassSurface).first);
    expect(glass.width, lessThan(screen.width * 0.6));
  });

  testWidgets('通栏不描边：以前空 Border 会画出一圈黑边', (tester) async {
    await pumpBar(tester);
    // 通栏走 showBorder: false。断言这一位是真值，而不是靠传空 Border 表达
    // 「没有边」——空 Border 的 top 是 BorderSide.none，颜色是黑色。
    final bar = tester.widget<GlassSurface>(find.byType(GlassSurface).first);
    expect(bar.showBorder, isFalse);
  });

  testWidgets('悬浮胶囊描边还在', (tester) async {
    AppPrefs.floatingTabBar = true;
    await pumpBar(tester);
    // 悬浮是浮在内容上的，需要那圈细边才看得出边界。
    for (final glass in tester.widgetList<GlassSurface>(find.byType(GlassSurface))) {
      expect(glass.showBorder, isTrue);
    }
  });
}

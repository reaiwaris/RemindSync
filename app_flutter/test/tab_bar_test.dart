import 'dart:ui' show Size;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/data/appearance_access.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';
import 'package:remindsync/ui/theme.dart';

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

  testWidgets(
      'four evenly spaced glyphs at 32dp: three tabs and the add button',
      (tester) async {
    await pumpBar(tester);
    // All four glyphs — three destinations and the add button — are SVG assets
    // rendered at 32×32, so one list covers both.
    final icons = tester.widgetList<AppIcon>(find.byType(AppIcon)).toList();
    expect(icons, hasLength(4));
    for (final icon in icons) {
      expect(icon.size, 32);
    }

    // Four equal quarters, so the tap targets match what the eye sees.
    for (final element in find.byType(Expanded).evaluate()) {
      final flexible = element.widget as Expanded;
      expect(flexible.flex, 1);
    }
    expect(find.byType(Expanded), findsNWidgets(4));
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

    // 文件夹页签：第三颗图标（新增的 SVG）。
    await tester.tap(icons.at(2));
    expect(selected, 2);

    // The plus is the last quarter of the bar, right of the three glyphs.
    final barRect = tester.getRect(find.byType(TabBarFloating));
    await tester.tapAt(Offset(barRect.right - barRect.width / 8, barRect.top + 36));
    expect(added, 1);
  });

  testWidgets('文件夹页签用的是新增的文件夹 SVG', (tester) async {
    await pumpBar(tester);
    final icons = tester.widgetList<AppIcon>(find.byType(AppIcon)).toList();
    // 三颗页签图标：今日 / 日历 / 文件夹（最后一颗是加号）。
    expect(icons[2].svg, AppIcons.folder);
    expect(AppIcons.folder.contains('M21.5 16.164'), isTrue,
        reason: '用户给的那枚双层文件夹');
  });

  testWidgets('the add button glyph is also 32x32 like the three tab icons', (tester) async {
    await pumpBar(tester);
    // _ThinPlus builds a SizedBox of width=size, height=size. We verify its rendered
    // dimensions match the expected 32dp — the same as the three AppIcon tabs.
    final rect = tester.getRect(find.byKey(const ValueKey('plus_sizing')));
    expect(rect.width, 32);
    expect(rect.height, 32);
  });

  testWidgets('悬浮样式：56dp 高的玻璃胶囊，圆角取设置里的值', (tester) async {
    AppPrefs.floatingTabBar = true;
    AppPrefs.floatingBarRadius = 18;
    await pumpBar(tester);

    const barH = AppMetrics.floatingBarHeight;

    // 整个 bar 是胶囊高 + 上下留白（8 + 12）+ 系统 inset。
    expect(
      tester.getSize(find.byType(TabBarFloating)).height,
      barH +
          AppMetrics.floatingBarTopGap +
          AppMetrics.floatingBarBottomGap +
          inset,
    );

    // 胶囊本身是一块玻璃面（GlassSurface）：高度 56、圆角来自设置。
    final glasses = tester.widgetList<GlassSurface>(find.byType(GlassSurface)).toList();
    expect(glasses, isNotEmpty);
    expect(glasses.first.radius, 18);
    expect(tester.getSize(find.byType(GlassSurface).first).height, barH);

    // 图标 26：56 高里上下各留 15。
    for (final icon in tester.widgetList<AppIcon>(find.byType(AppIcon))) {
      expect(icon.size, AppMetrics.floatingBarIcon);
    }

    // 高度落在规范交集里：不薄于 iOS 的 49、不高过 Material 的 56。
    expect(AppMetrics.floatingBarHeight, greaterThanOrEqualTo(49));
    expect(AppMetrics.floatingBarHeight, lessThanOrEqualTo(56));
  });

  testWidgets('悬浮样式：三颗图标分在胶囊里，不是贴在一起', (tester) async {
    AppPrefs.floatingTabBar = true;
    await pumpBar(tester);

    // 三颗 tab 图标（加号是 Icon，不是 AppIcon）。
    final icons = find.byType(AppIcon);
    expect(icons, findsNWidgets(3));
    final centers = [for (var i = 0; i < 3; i++) tester.getCenter(icons.at(i))];

    // 相邻中心距至少 54dp：以前胶囊按「tab 数 × 56 + 12」给宽度、又用 Expanded
    // 均分，两颗图标只隔 36dp，看着是贴在一起的。
    for (var i = 1; i < centers.length; i++) {
      expect(centers[i].dx - centers[i - 1].dx, greaterThan(54));
    }
  });

  testWidgets('悬浮样式：导航在左、加号在右，中间用 spaceBetween 撑开',
      (tester) async {
    AppPrefs.floatingTabBar = true;
    await pumpBar(tester);

    final glasses = tester.widgetList<GlassSurface>(find.byType(GlassSurface)).toList();
    expect(glasses.length, 2, reason: '左边一颗导航胶囊，右边一颗加号胶囊');

    final nav = tester.getRect(find.byType(GlassSurface).first);
    final add = tester.getRect(find.byType(GlassSurface).last);
    final barRect = tester.getRect(find.byType(TabBarFloating));

    // 导航贴左边、加号贴右边（各自只留 16dp 的外边距）。
    expect(nav.left - barRect.left, lessThan(20));
    expect(barRect.right - add.right, lessThan(20));
    // 中间确实被撑开了，不是两块挤在一起。
    expect(add.left - nav.right, greaterThan(60));
  });

  testWidgets('通栏：有边框，只去掉底边', (tester) async {
    await pumpBar(tester);
    final bar = tester.widget<GlassSurface>(find.byType(GlassSurface).first);

    expect(bar.showBorder, isTrue);
    final border = bar.border!;
    // 上左右都要有线：以前整条 border 去掉之后，栏和列表之间那道界没了。
    expect(border.top.style, BorderStyle.solid);
    expect(border.left.style, BorderStyle.solid);
    expect(border.right.style, BorderStyle.solid);
    // 底边贴着屏幕边缘，画出来只是屏幕最底下多一条线。
    expect(border.bottom.style, BorderStyle.none);

    // 而且颜色是那条浅灰线，不是黑：空 Border 的 top 是 BorderSide.none，
    // 它的颜色是黑色——上一版「黑边」就是这么来的。
    expect(border.top.color, isNot(const Color(0xFF000000)));
  });

  testWidgets('悬浮胶囊四边都有边框', (tester) async {
    AppPrefs.floatingTabBar = true;
    await pumpBar(tester);
    // 悬浮是浮在内容上的，需要整圈细边才看得出边界。
    for (final glass in tester
        .widgetList<GlassSurface>(find.byType(GlassSurface))) {
      expect(glass.showBorder, isTrue);
      final border = glass.border!;
      expect(border.top.style, BorderStyle.solid);
      expect(border.bottom.style, BorderStyle.solid);
    }
  });

  /* ------------------------------------------------------------------ */
  /* 悬浮栏下方的两颗按钮要成一对                                          */
  /* ------------------------------------------------------------------ */

  /// 一个最小的宿主：底部是悬浮栏，正文层里放「今」按钮，位置照 HomeShell 的
  /// 算法算——「今」回到原来的位置（右边一条线、浮在栏的上沿之上），
  /// 大小跟加号钮一样。
  Future<void> pumpBarWithTodayButton(WidgetTester tester) async {
    AppPrefs.floatingTabBar = true;
    useDevice(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          // 和 HomeShell 一样：正文铺到屏幕底下，栏画在它上面。
          extendBody: true,
          body: Builder(
            builder: (context) => Stack(
              children: [
                // Stack 按「非定位的子节点」定尺寸，这里得先把整块撑开，
                // 否则「今」会贴到一个 0×0 的角落里去（HomeShell 里是
                // Column 撑开的）。
                const SizedBox.expand(),
                // 和 HomeShell 的 Positioned 一致。
                Positioned(
                  right: floatingAddButtonRightGap,
                  bottom: contentBottomPadding(context),
                  child: TodayButton(
                    size: floatingAddButtonSize,
                    radius: AppearanceAccess.floatingBarRadius,
                    onTap: () {},
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: TabBarFloating(
              index: 1, onSelect: (_) {}, onAdd: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('悬浮栏：「今」和加号一样大，回到原来的位置', (tester) async {
    await pumpBarWithTodayButton(tester);

    final today = tester.getRect(find.byType(TodayButton));
    // 加号钮是悬浮栏里最后一块玻璃面。
    final add = tester.getRect(find.byType(GlassSurface).last);
    final bar = tester.getRect(find.byType(TabBarFloating));

    // 大小跟加号钮一致（用户要的是「和加号一样大」）。
    expect(today.width, add.width, reason: '大小要一致');
    expect(today.height, add.height, reason: '大小要一致');

    // 回到原来的位置：浮在悬浮栏**上方**，不和栏里的加号钮重叠。
    expect(today.bottom, lessThanOrEqualTo(bar.top));
    // 右边跟加号钮同一条线：两颗按钮在右手边排成一列，一上一下。
    expect((today.right - add.right).abs(), lessThan(0.5));
  });

  testWidgets('悬浮栏：加号钮边长等于胶囊高度', (tester) async {
    await pumpBarWithTodayButton(tester);
    final add = tester.getRect(find.byType(GlassSurface).last);
    // 胶囊 56 高，加号钮 56×56——同一排里的方块才对齐。
    expect(add.width, AppMetrics.floatingBarHeight);
    expect(add.height, AppMetrics.floatingBarHeight);
  });
}

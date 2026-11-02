/// 窗口尺寸类：手机 / 平板 / 横竖屏的判断，布局都靠它。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/adaptive.dart';

void main() {
  Widget probe(Size size, void Function(AppLayout) onLayout) {
    return MediaQuery(
      data: MediaQueryData(size: size),
      child: Builder(builder: (context) {
        onLayout(AppLayout.of(context));
        return const SizedBox.shrink();
      }),
    );
  }

  testWidgets('手机竖屏：底部栏，单列', (tester) async {
    late AppLayout layout;
    await tester.pumpWidget(probe(const Size(390, 844), (l) => layout = l));
    expect(layout.isCompact, isTrue);
    expect(layout.useRail, isFalse);
    expect(layout.contentMaxWidth, double.infinity);
  });

  testWidgets('平板竖屏：底部导航（宽度不够放侧栏），正文限宽', (tester) async {
    late AppLayout layout;
    await tester.pumpWidget(probe(const Size(800, 1200), (l) => layout = l));
    expect(layout.isTablet, isTrue);
    expect(layout.isLandscape, isFalse);
    expect(layout.useRail, isFalse, reason: '竖屏用底部栏，侧栏会挤扁列表');
    expect(layout.contentMaxWidth, 1180);
  });

  testWidgets('平板横屏：右侧导航 + 可分栏', (tester) async {
    late AppLayout layout;
    await tester.pumpWidget(probe(const Size(1280, 800), (l) => layout = l));
    expect(layout.isTablet, isTrue);
    expect(layout.isLandscape, isTrue);
    expect(layout.useRail, isTrue);
    expect(layout.twoPane, isTrue);
  });

  testWidgets('手机横屏不会变成平板布局', (tester) async {
    late AppLayout layout;
    await tester.pumpWidget(probe(const Size(844, 390), (l) => layout = l));
    expect(layout.isTablet, isFalse);
    expect(layout.useRail, isFalse);
  });

  testWidgets('平板竖屏一律单列：不做竖屏双栏', (tester) async {
    late AppLayout layout;
    await tester.pumpWidget(probe(const Size(760, 1024), (l) => layout = l));
    expect(layout.isTablet, isTrue);
    // 平板只支持横屏多栏；竖屏退回手机那套单列，避免样式做不全。
    expect(layout.twoPane, isFalse);
    expect(layout.calendarTwoPane, isFalse);
  });
}

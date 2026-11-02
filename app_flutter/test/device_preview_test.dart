/// 设备预览页：三种形态都要能渲染出来，不能因为断点写法崩掉。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/device_preview.dart';

void main() {
  testWidgets('设备预览能同时渲染手机与两种平板形态', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: DevicePreviewPage()));
    await tester.pumpAndSettle();

    expect(find.text('手机 390×844'), findsOneWidget);

    // 后面两种在列表下方：直接拖外层列表（预览内部也有滚动，不能用
    // scrollUntilVisible，它会因为找到多个 Scrollable 报错）。
    final outer = find.byType(ListView).first;
    await tester.drag(outer, const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('平板竖屏 800×1280'), findsOneWidget);

    await tester.drag(outer, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('平板横屏 1280×800'), findsOneWidget);

    // 预览里画的是真实卡片。
    expect(find.textContaining('报名截止时间'), findsWidgets);
  });
}

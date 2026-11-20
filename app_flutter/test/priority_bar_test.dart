/// 卡片左侧那条优先级色条要跟卡片圆角「一体」。
///
/// 用户报的是：把「设置 → 圆角」调大之后，色条还是原来那个上下 10dp 的固定
/// 缩进——卡片左侧的弧线已经向内收了一大截，色条的上下两端就戳在弧线外面，
/// 看着像贴了一张纸条。
///
/// 现在缩进按圆角算（见 `task_card.dart` 里的 `_PriorityBar`）：圆角越大，
/// 色条的上下缩进越大、色条本身越短。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/theme.dart';
import 'package:remindsync/ui/task_card.dart';

void main() {
  /// 卡片里那条色条：9dp 宽的那个 Container。
  ///
  /// 不去碰私有类型，按「宽 9 + 带圆角底色」认出它。
  Finder barFinder() => find.byWidgetPredicate((widget) {
        if (widget is! Container) return false;
        final size = widget.constraints?.maxWidth;
        final decoration = widget.decoration;
        if (decoration is! BoxDecoration) return false;
        return size == 9 && decoration.color != null;
      });

  /// 色条上下的缩进。
  ///
  /// 直接读 `Container.margin`：`getRect` 拿到的是**含 margin 的外框**
  /// （Container 的 margin 实现在最外层 Padding 上），圆角变大时外框高度
  /// 由卡片撑开、并不变，量不出色条本身短了多少。
  EdgeInsets barMargin(WidgetTester tester) {
    expect(barFinder(), findsOneWidget);
    final container = tester.widget<Container>(barFinder());
    return container.margin! as EdgeInsets;
  }

  Widget host() => MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: TaskCard(
              task: const TaskItem(
                id: 'a',
                title: '一件事',
                priority: Priority.high,
              ),
              onComplete: (_) {},
              onDelete: () {},
              onEdit: () {},
            ),
          ),
        ),
      );

  testWidgets('圆角调大之后色条上下缩进变大（跟着弧线收）', (tester) async {
    addTearDown(() => AppRadius.base = 8);

    AppRadius.base = 8;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    final small = barMargin(tester);

    // 32 是滑块上限。弧线在色条左边缘处已经向内收了约 12dp，
    // 色条必须跟着收，否则两端会戳在卡片弧线外面。
    AppRadius.base = 32;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    final large = barMargin(tester);

    expect(large.top, greaterThan(small.top),
        reason: '圆角变大时色条要跟着收，否则两端会戳在卡片弧线外面');
    expect(large.bottom, greaterThan(small.bottom));
  });

  testWidgets('缩进有上下限：小圆角不贴死、大圆角不至于把色条缩没', (tester) async {
    addTearDown(() => AppRadius.base = 8);

    for (final radius in [8.0, 20.0, 32.0]) {
      AppRadius.base = radius;
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      final m = barMargin(tester);
      expect(m.top, greaterThanOrEqualTo(10.0),
          reason: 'r=$radius 时色条不该顶到卡片边线上');
      expect(m.top, lessThanOrEqualTo(18.0),
          reason: 'r=$radius 时缩进再大色条就短得看不见了');
    }
  });

  testWidgets('色条的圆头始终是半宽：胶囊头在哪个圆角下都成立', (tester) async {
    addTearDown(() => AppRadius.base = 8);
    AppRadius.base = 24;
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    final container = tester.widget<Container>(barFinder());
    final decoration = container.decoration as BoxDecoration;
    final radius = decoration.borderRadius as BorderRadius;
    expect(radius.topLeft.x, 4.5, reason: '9dp 宽的条，半宽 4.5 就是半圆头');
  });
}

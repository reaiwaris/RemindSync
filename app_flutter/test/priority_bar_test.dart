/// 卡片前面的优先级色条已经去掉（用户要求），只在元信息里留一颗小圆点。
/// 这里守住「色条不要再回来」这个回归点。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/theme.dart';
import 'package:remindsync/ui/task_card.dart';

void main() {
  testWidgets('卡片前面不再画优先级色条，改成元信息里一颗小圆点', (tester) async {
    addTearDown(() => AppRadius.base = 8);
    AppRadius.base = 8;

    await tester.pumpWidget(
      MaterialApp(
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
      ),
    );
    await tester.pumpAndSettle();

    final bar = find.byWidgetPredicate((widget) {
      if (widget is! Container) return false;
      final decoration = widget.decoration;
      if (decoration is! BoxDecoration) return false;
      return widget.constraints?.maxWidth == 9 && decoration.color != null;
    });
    expect(bar, findsNothing, reason: '前面的竖直色条已经删除');

    final dot = find.byWidgetPredicate((widget) {
      if (widget is! Container) return false;
      final decoration = widget.decoration;
      if (decoration is! BoxDecoration) return false;
      return widget.constraints?.maxWidth == 7 &&
          decoration.shape == BoxShape.circle;
    });
    expect(dot, findsOneWidget, reason: '优先级改成元信息里的小圆点');
  });
}

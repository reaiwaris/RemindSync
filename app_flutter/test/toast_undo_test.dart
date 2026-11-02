import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/ui/toast_overlay.dart';

void main() {
  testWidgets('the toast says what happened and offers an undo', (tester) async {
    var undone = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showToast(
                context,
                '写周报 已标记完成',
                action: SnackBarAction(label: '撤回', onPressed: () => undone++),
              ),
              child: const Text('触发'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('触发'));
    await tester.pumpAndSettle();

    expect(find.text('写周报 已标记完成'), findsOneWidget);
    expect(find.text('撤回'), findsOneWidget);

    await tester.tap(find.text('撤回'));
    await tester.pumpAndSettle();

    expect(undone, 1);
  });

  testWidgets('a toast without an undo has no button', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showToast(context, '保存好了'),
              child: const Text('触发'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('触发'));
    await tester.pumpAndSettle();

    expect(find.text('保存好了'), findsOneWidget);
    expect(find.text('撤回'), findsNothing);
  });

  testWidgets('the undo toast stays long enough to be used', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showToast(
                context,
                '任务 已删除',
                action: SnackBarAction(label: '撤回', onPressed: () {}),
              ),
              child: const Text('触发'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('触发'));
    await tester.pumpAndSettle();

    // 两秒半太短，撤回根本来不及点；有撤回按钮时多留一会儿。
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('撤回'), findsOneWidget);
  });
}

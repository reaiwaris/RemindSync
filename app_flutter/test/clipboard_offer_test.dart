/// 剪贴板 / 无障碍识别到的任务：一条扁胶囊，左边两行，右边「添加」。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/clipboard_offer.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: child,
            ),
          ),
        ),
      );

  final due = DateTime(2026, 10, 19, 8, 30);

  testWidgets('一条胶囊：标题 + 日期时间 + 铃铛数量 + 添加', (tester) async {
    var added = 0;
    await tester.pumpWidget(wrap(ClipboardOfferCard(
      text: '去乌市 10月19日 8:30',
      title: '去乌市',
      dueAt: due,
      reminders: const [5],
      onAdd: (title, at, reminders) => added += 1,
      onDismiss: () {},
    )));
    await tester.pumpAndSettle();

    expect(find.text('去乌市'), findsOneWidget);
    expect(find.text('10月19日 08:30'), findsOneWidget);
    expect(find.text('1'), findsOneWidget); // 铃铛旁边的提醒数量
    expect(find.text('添加'), findsOneWidget);

    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(added, 1);
  });

  testWidgets('时间和铃铛都是可点的区域', (tester) async {
    await tester.pumpWidget(wrap(ClipboardOfferCard(
      text: '去乌市',
      title: '去乌市',
      dueAt: due,
      reminders: const [5],
      onAdd: (title, at, reminders) {},
      onDismiss: () {},
    )));
    await tester.pumpAndSettle();

    // 卡片里除了「添加」，还有两个可点手势区域（时间、铃铛）。
    expect(find.byType(GestureDetector), findsAtLeastNWidgets(3));
    expect(find.text('10月19日 08:30'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('左滑可以忽略这条', (tester) async {
    var dismissed = 0;
    await tester.pumpWidget(wrap(ClipboardOfferCard(
      text: '去乌市',
      title: '去乌市',
      dueAt: due,
      reminders: const [5],
      onAdd: (title, at, reminders) {},
      onDismiss: () => dismissed += 1,
    )));
    await tester.pumpAndSettle();

    // 两层 Dismissible（外层上下、内层左右），拖内层那颗。
    await tester.drag(find.byKey(const ValueKey('clipboard_offer')),
        const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(dismissed, 1);
  });

  testWidgets('长标题只占一行，不把胶囊撑高', (tester) async {
    await tester.pumpWidget(wrap(ClipboardOfferCard(
      text: '很长' * 40,
      title: '很长' * 40,
      dueAt: due,
      reminders: const [0],
      onAdd: (title, at, reminders) {},
      onDismiss: () {},
    )));
    await tester.pumpAndSettle();

    final text = tester.widget<Text>(find.textContaining('很长'));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(tester.getSize(find.byType(ClipboardOfferCard)).height,
        lessThan(140));
  });

  testWidgets('上滑也能消失', (tester) async {
    var dismissed = 0;
    await tester.pumpWidget(wrap(ClipboardOfferCard(
      text: '去乌市',
      title: '去乌市',
      dueAt: due,
      reminders: const [5],
      onAdd: (title, at, reminders) {},
      onDismiss: () => dismissed += 1,
    )));
    await tester.pumpAndSettle();

    await tester.drag(find.byKey(const ValueKey('clipboard_offer_vertical')),
        const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(dismissed, 1);
  });
}

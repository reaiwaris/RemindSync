/// 识别卡：和清单卡片同一套字号/颜色/图标尺寸，圆角 5、按钮圆角 4、
/// 距顶部安全区 5px、200ms 淡入 + 轻微下移。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/ui/clipboard_offer.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  final due = DateTime(2026, 10, 19, 8, 30);

  Widget wrap(Widget child, {double topInset = 0}) => MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(padding: EdgeInsets.only(top: topInset)),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );

  ClipboardOfferCard card() => ClipboardOfferCard(
        text: '去乌市 10月19日 8:30',
        title: '去乌市',
        dueAt: due,
        reminders: const [5],
        onAdd: (title, at, reminders) {},
        onDismiss: () {},
      );

  testWidgets('一条卡片：标题 + 日期时间 + 铃铛数量 + 添加', (tester) async {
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

  testWidgets('卡片四圆角 5px，内部「添加」按钮圆角 4px', (tester) async {
    await tester.pumpWidget(wrap(card()));
    await tester.pumpAndSettle();

    final surface = tester.widget<Container>(
      find.byKey(const ValueKey('clip_offer_surface')),
    );
    final cardDecoration = surface.decoration! as BoxDecoration;
    final radius = cardDecoration.borderRadius! as BorderRadius;
    expect(radius.topLeft.x, 5);
    expect(radius.topRight.x, 5);
    expect(radius.bottomLeft.x, 5);
    expect(radius.bottomRight.x, 5);

    final button = tester.widget<Container>(
      find.byKey(const ValueKey('clip_offer_add')),
    );
    final buttonDecoration = button.decoration! as BoxDecoration;
    expect(buttonDecoration.borderRadius, BorderRadius.circular(4));
  });

  testWidgets('字号/颜色/图标尺寸与清单卡片一致（复用同一套常量）', (tester) async {
    await tester.pumpWidget(wrap(card()));
    await tester.pumpAndSettle();

    // 标题：AppText.cardTitle（17 / w600 / ink）。
    final title = tester.widget<Text>(find.text('去乌市'));
    expect(title.style!.fontSize, AppText.cardTitle.fontSize);
    expect(title.style!.fontWeight, AppText.cardTitle.fontWeight);
    expect(title.style!.color, AppColors.ink);

    // 时间：AppText.cardMeta（13 / inkMeta）。
    final time = tester.widget<Text>(find.text('10月19日 08:30'));
    expect(time.style!.fontSize, AppText.cardMeta.fontSize);
    expect(time.style!.color, AppColors.inkMeta);

    // 铃铛：和清单卡片同一个尺寸/颜色。
    final bell = tester.widget<AppIcon>(find.byType(AppIcon));
    expect(bell.size, AppMetrics.cardMetaIcon);
    expect(bell.color, AppColors.inkMeta);
  });

  testWidgets('距顶部安全区 5px：clipOfferTop = padding.top + 5', (tester) async {
    double? top;
    await tester.pumpWidget(wrap(
      Builder(builder: (context) {
        top = clipOfferTop(context);
        return const SizedBox.shrink();
      }),
      topInset: 24,
    ));
    expect(top, 29);

    // 真的摆进 Stack 里也落在同一个位置。
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(padding: const EdgeInsets.only(top: 24)),
            child: Scaffold(
              body: Builder(
                builder: (context) => Stack(
                  children: [
                    Positioned(
                      left: 16,
                      right: 16,
                      top: clipOfferTop(context),
                      child: card(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(ClipboardOfferCard)).dy, 29);
  });

  test('出现/消失的动画是 200ms，且与首页用的是同一个常量', () {
    expect(clipOfferAnimation, const Duration(milliseconds: 200));
  });

  testWidgets('时间和铃铛都是可点的区域', (tester) async {
    await tester.pumpWidget(wrap(card()));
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

  testWidgets('长标题只占一行，不把卡片撑高', (tester) async {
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

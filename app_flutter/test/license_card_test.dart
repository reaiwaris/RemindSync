/// 许可证卡片：代码画出来的那张，底色、二维码、图标都得跟着明暗走。
///
/// 以前这是一张**照片**：切到浅色模式时它还是深色的，整页看着像贴了张
/// 别人家的图过来。现在卡面是用代码画出来的，这一批用例守着三件事：
///
///  1. 底色：浅色 #E3E3E3、深色 #191919；
///  2. 二维码与爱发电 logo 各有深浅两套，跟着模式换；
///  3. 点缀色是 #9373D5。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/ui/license_card.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 卡片住在**被推出来的**独立页上：那一页不跟着 AppColors 的全局值一起
  /// 重画，卡面得自己按 Theme 给的明暗取色。所以这里用 Theme 的明暗来切换。
  Widget app(Brightness brightness, {bool licensed = false}) => MaterialApp(
        theme: brightness == Brightness.dark
            ? ThemeData.dark()
            : ThemeData.light(),
        home: Scaffold(
          body: Center(child: LicenseCardView(licensed: licensed)),
        ),
      );

  /// 把卡片拍下来：找它身上那层带底色的 Container。
  Color cardColor(WidgetTester tester) {
    final containers = tester
        .widgetList<Container>(find.descendant(
          of: find.byType(LicenseCardView),
          matching: find.byType(Container),
        ))
        .toList();
    // 第一个 Container 就是卡面本身（外面那层没有装饰）。
    final box = containers.first.decoration as BoxDecoration;
    return box.color!;
  }

  List<String> cardAssets(WidgetTester tester) => tester
      .widgetList<Image>(find.descendant(
        of: find.byType(LicenseCardView),
        matching: find.byType(Image),
      ))
      .map((image) => (image.image as AssetImage).assetName)
      .toList();

  testWidgets('浅色模式：卡面是 #E3E3E3，二维码用黑码浅底那套', (tester) async {
    await tester.pumpWidget(app(Brightness.light));
    await tester.pumpAndSettle();

    expect(cardColor(tester), const Color(0xFFE3E3E3));
    expect(
      cardAssets(tester),
      containsAll(<String>[
        'assets/images/license-qr-light.png',
        'assets/images/afdian-logo-light.png',
      ]),
    );
  });

  testWidgets('深色模式：卡面是 #191919，二维码用白码深底那套', (tester) async {
    await tester.pumpWidget(app(Brightness.dark));
    await tester.pumpAndSettle();

    expect(cardColor(tester), const Color(0xFF191919));
    expect(
      cardAssets(tester),
      containsAll(<String>[
        'assets/images/license-qr-night.png',
        'assets/images/afdian-logo-night.png',
      ]),
    );
  });

  testWidgets('点缀色是 #9373D5，深浅两套都一样', (tester) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.pumpWidget(app(brightness));
      await tester.pumpAndSettle();

      expect(AppColors.licenseAccent, const Color(0xFF9373D5));
      // 「一次买断」用点缀色，「永久使用」用正文色：一眼就分得清哪句是承诺。
      final spans = tester
          .widgetList<Text>(find.byType(Text))
          .expand((text) {
            final span = text.textSpan;
            return span is TextSpan
                ? (span.children ?? const <InlineSpan>[])
                : const <InlineSpan>[];
          })
          .whereType<TextSpan>()
          .toList();
      expect(
        spans.any((span) =>
            span.text == '一次买断' &&
            span.style?.color == AppColors.licenseAccent),
        isTrue,
      );
      expect(
        spans.any((span) =>
            span.text == '永久使用' &&
            span.style?.color ==
                AppColors.licenseCardInkFor(brightness)),
        isTrue,
      );
    }
  });

  testWidgets('已激活：卡面写着「已激活」，右下角不再摆购买二维码',
      (tester) async {
    await tester.pumpWidget(app(Brightness.light, licensed: true));
    await tester.pumpAndSettle();

    expect(find.text('已激活'), findsOneWidget);
    expect(find.textContaining('一次买断'), findsNothing);
    // 只剩爱发电的小兔子：购买码换成了许可证徽标。
    expect(cardAssets(tester), ['assets/images/afdian-logo-light.png']);
  });

  testWidgets('功能对比表：五行都在，「没有」画一横而不是对勾', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.light(),
      home: const Scaffold(body: Center(child: LicenseCompareTable())),
    ));
    await tester.pumpAndSettle();

    expect(find.text('普通\\激活'), findsOneWidget);
    expect(find.text('普通'), findsOneWidget);
    expect(find.text('激活后'), findsOneWidget);
    for (final row in [
      '待办·提醒·日历·小部件',
      '多设备同步（自填WebDAV）',
      '强提醒（全屏）',
      '外观自定义（后续持续更新）',
      '后续更新的功能',
    ]) {
      expect(find.text(row), findsOneWidget, reason: '对比表里缺少「$row」');
    }
    // 对勾总数 = 普通版那列 1 个（待办本来就是有的）+ 激活后那列 5 个 = 6。
    expect(
      find.byWidgetPredicate((w) => w is AppIcon && w.svg == AppIcons.check),
      findsNWidgets(6),
    );
  });

  testWidgets('切换深浅色时卡面跟着换（被推出来的页面也会重画）',
      (tester) async {
    await tester.pumpWidget(app(Brightness.light));
    await tester.pumpAndSettle();
    expect(cardColor(tester), const Color(0xFFE3E3E3));

    await tester.pumpWidget(app(Brightness.dark));
    await tester.pumpAndSettle();
    expect(cardColor(tester), const Color(0xFF191919));
  });
}

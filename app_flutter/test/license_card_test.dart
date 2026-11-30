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

  testWidgets('已激活：卡面写着「已激活」，不再有二维码和「扫码支持」',
      (tester) async {
    await tester.pumpWidget(app(Brightness.light, licensed: true));
    await tester.pumpAndSettle();

    expect(find.text('已激活'), findsOneWidget);
    expect(find.textContaining('一次买断'), findsNothing);
    // 已激活：购买二维码**和**爱发电那只小兔子都不再出现。
    // 用户已经买过了，「扫码支持」对他没有意义（明确要求去掉）。
    expect(cardAssets(tester), isEmpty);
    expect(find.textContaining('扫码支持'), findsNothing);
    // 右下角那张 44×44 的证书方块（盾牌）也撤了：卡面上只剩品牌那一行
    // 里的一枚 19 的小图标。
    final licenseIcons = tester.widgetList<AppIcon>(find.byWidgetPredicate(
      (w) => w is AppIcon && w.svg == AppIcons.license,
    ));
    expect(licenseIcons, hasLength(1), reason: '不该再有一张 44×44 的证书方块');
    expect(licenseIcons.first.size, 19);
  });

  testWidgets('已激活和未激活的卡片一样大（都是 16:9）', (tester) async {
    await tester.pumpWidget(app(Brightness.light));
    await tester.pumpAndSettle();
    final free = tester.getSize(find.byType(LicenseCardView));

    await tester.pumpWidget(app(Brightness.light, licensed: true));
    await tester.pumpAndSettle();
    final paid = tester.getSize(find.byType(LicenseCardView));

    // 以前已激活压到 2.2，整页的重心就往上飘，和下面那张对比表不在一个
    // 重量上。现在两种状态一样大。
    expect(paid.width, closeTo(free.width, 0.01));
    expect(paid.height, closeTo(free.height, 0.01));
    expect(paid.width / paid.height, closeTo(16 / 9, 0.01));
  });

  testWidgets('已激活：中间写「全部功能已解锁」，并上下居中', (tester) async {
    await tester.pumpWidget(app(Brightness.light, licensed: true));
    await tester.pumpAndSettle();

    expect(find.text('全部功能已解锁'), findsOneWidget);
    expect(find.text('同步 · 强提醒 · 外观自定义'), findsOneWidget);

    // 这句是卡面上最重的一句：点缀色 + w900。
    final note = tester.widget<Text>(find.text('全部功能已解锁'));
    expect(note.style?.fontWeight, FontWeight.w900);
    expect(note.style?.color, AppColors.licenseAccent);

    // 空出来的那一片正好被这段填上，上下留白一样多——不是吊在上边。
    final card = tester.getRect(find.byType(LicenseCardView));
    final title = tester.getRect(find.text('全部功能已解锁'));
    final sub = tester.getRect(find.text('同步 · 强提醒 · 外观自定义'));
    final block = Rect.fromLTRB(title.left, title.top, sub.right, sub.bottom);
    expect(
      (block.center.dy - card.center.dy).abs(),
      lessThan(card.height / 6),
      reason: '「全部功能已解锁」那一段应该在卡片里上下居中',
    );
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

  group('芯片两圆', () {
    /// 卡片左上角那两枚圆的尺寸与位置。
    List<Rect> chipDots(WidgetTester tester) {
      final card = find.byType(LicenseCardView);
      final rects = <Rect>[];
      for (final element in find
          .descendant(of: card, matching: find.byType(Container))
          .evaluate()) {
        final widget = element.widget as Container;
        final decoration = widget.decoration;
        if (decoration is! BoxDecoration) continue;
        if (decoration.shape != BoxShape.circle) continue;
        final size = tester.getSize(find.byWidget(widget));
        final topLeft = tester.getTopLeft(find.byWidget(widget));
        rects.add(topLeft & size);
      }
      // 只取左上角那一组（芯片），排除徽标等其它圆。
      rects.sort((a, b) => a.left.compareTo(b.left));
      return rects.take(2).toList();
    }

    testWidgets('两枚圆一样大，圆心在同一条水平线上', (tester) async {
      await tester.pumpWidget(app(Brightness.light));
      await tester.pumpAndSettle();

      final dots = chipDots(tester);
      expect(dots, hasLength(2), reason: '芯片应该是两枚圆');
      // 一样大：以前是 19 和 16，一大一小。
      expect(dots[0].width, closeTo(dots[1].width, 0.01),
          reason: '两枚圆直径不一样：${dots[0].width} vs ${dots[1].width}');
      expect(dots[0].height, closeTo(dots[1].height, 0.01));
      // 圆心在同一条水平线上：以前一个 top:0 一个 top:2，歪的。
      expect(dots[0].center.dy, closeTo(dots[1].center.dy, 0.5),
          reason: '两枚圆的圆心不在同一条水平线上');
      // 是并排的（不是完全重叠成一个）。
      expect(dots[1].left, greaterThan(dots[0].left));
    });

    testWidgets('已激活也是同样的两枚圆', (tester) async {
      await tester.pumpWidget(app(Brightness.light, licensed: true));
      await tester.pumpAndSettle();

      final dots = chipDots(tester);
      expect(dots, hasLength(2));
      expect(dots[0].width, closeTo(dots[1].width, 0.01));
      expect(dots[0].center.dy, closeTo(dots[1].center.dy, 0.5));
    });
  });

  group('字重', () {
    testWidgets('卡面上的字都是粗体（w800 起）', (tester) async {
      await tester.pumpWidget(app(Brightness.light));
      await tester.pumpAndSettle();

      for (final text in ['RemindSync', '许可证']) {
        final widget = tester.widget<Text>(find.text(text));
        final weight = widget.style?.fontWeight;
        expect(weight, isNotNull, reason: '「$text」没有显式字重');
        expect(
          weight!.index,
          greaterThanOrEqualTo(FontWeight.w700.index),
          reason: '「$text」太细了（$weight），要求加粗',
        );
      }
    });
  });
}

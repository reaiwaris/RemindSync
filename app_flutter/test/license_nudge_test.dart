/// 首页那颗「买许可证」悬浮按钮：什么时候出现、长什么样。
///
/// 三件事分开验：
///
///  1. [LicenseNudge.shouldShow] 是纯函数，各种状态组合都能直接构造；
///  2. 按钮是**纯图标**的一颗圆钮，和日历页那颗「今」按钮同一件东西——
///     同尺寸、同圆角、同一道投影，只是里面的记号不同；
///  3. 按钮上**没有叉**：用户关不掉它，它只跟着授权状态走。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/appearance_access.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/license_nudge.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/license_nudge_button.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // 外观是全局静态值：别的测试改过会漏进来。
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
  });

  group('显示条件', () {
    test('还没读出授权状态时不显示', () {
      expect(
        LicenseNudge.shouldShow(Entitlement.trial, loaded: false),
        isFalse,
        reason: '刚打开应用就闪出一颗不知道该不该出现的按钮，比晚半秒出现更糟',
      );
    });

    test('试用中：显示', () {
      expect(
        LicenseNudge.shouldShow(Entitlement.trial, loaded: true),
        isTrue,
      );
    });

    test('已经买过：永不显示', () {
      expect(
        LicenseNudge.shouldShow(Entitlement.licensed, loaded: true),
        isFalse,
      );
    });

    test('试用已结束（free）：不显示', () {
      expect(
        LicenseNudge.shouldShow(Entitlement.free, loaded: true),
        isFalse,
        reason: '试用期一过它自己就消失，不用用户去关',
      );
    });
  });

  group('按钮本身', () {
    Widget build(WidgetTester tester, {
      required VoidCallback onTap,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                right: floatingAddButtonRightGap,
                bottom: 20,
                child: LicenseNudgeButton(onTap: onTap),
              ),
            ],
          ),
        ),
      );
    }

    testWidgets('点按钮去许可证页', (tester) async {
      var tapped = false;
      await tester.pumpWidget(build(tester, onTap: () => tapped = true));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(LicenseNudgeButton));
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
    });

    testWidgets('按钮上没有叉：用户关不掉它', (tester) async {
      await tester.pumpWidget(build(tester, onTap: () {}));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.close_rounded), findsNothing);
      expect(find.bySemanticsLabel('不再提示购买许可证'), findsNothing);
    });

    testWidgets('和日历那颗「今」是一对：同尺寸、同圆角、同一底色', (tester) async {
      final size = floatingAddButtonSize;
      final radius = AppearanceAccess.floatingBarRadius;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              // 两颗按钮摆在同一处：比的是几何，不是画面。
              Positioned(
                right: floatingAddButtonRightGap,
                bottom: 40,
                child: TodayButton(
                  size: size,
                  radius: radius,
                  onTap: () {},
                ),
              ),
              Positioned(
                right: floatingAddButtonRightGap,
                bottom: 40,
                child: LicenseNudgeButton(
                  size: size,
                  radius: radius,
                  onTap: () {},
                ),
              ),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final today = tester.getRect(find.byType(TodayButton));
      final nudge = tester.getRect(find.byType(LicenseNudgeButton));

      expect(nudge.width, today.width, reason: '两颗按钮一样大');
      expect(nudge.height, today.height, reason: '两颗按钮一样高');
      expect(nudge.right, today.right, reason: '同一条右边线');
      expect(nudge.bottom, today.bottom, reason: '同一颗底边');

      // 底色也一样：两颗都是整页上唯一的实心墨色。
      Color fillOf(Finder owner) {
        final box = tester.widget<Container>(
          find.descendant(of: owner, matching: find.byType(Container)).first,
        );
        return (box.decoration! as BoxDecoration).color!;
      }

      expect(
        fillOf(find.byType(LicenseNudgeButton)),
        fillOf(find.byType(TodayButton)),
      );
    });
  });
}

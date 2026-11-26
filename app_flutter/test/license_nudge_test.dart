/// 首页那颗「买许可证」悬浮按钮：什么时候出现、按叉能不能关掉、关掉之后是不是
/// 真的不回来了。
///
/// 三件事分开验：
///
///  1. [LicenseNudge.shouldShow] 是纯函数，各种状态组合都能直接构造；
///  2. 「按过叉」要**写进本地**：杀应用再开，然不出现；
///  3. 右上角那颗小叉要**真的点得到**——它有一半露在按钮外面，如果控件没给
///     它留出位置，Flutter 的命中测试会把这块漏掉，按了没反应。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/license_nudge.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/appearance_access.dart';
import 'package:remindsync/ui/license_nudge_button.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final memory = <String, String>{};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    memory.clear();
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    // 外观是全局静态值：别的测试改过会漏进来。
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
    LicenseNudge.resetForTest();
  });

  tearDown(LicenseNudge.resetForTest);

  group('显示条件', () {
    test('还没读出本地状态时不显示', () {
      expect(
        LicenseNudge.shouldShow(Entitlement.trial, loaded: false),
        isFalse,
        reason: '刚打开应用就闪出一颗不知道该不该出现的按钮，比晚半秒出现更糟',
      );
    });

    test('试用中且没关过：显示', () {
      expect(
        LicenseNudge.shouldShow(
          Entitlement.trial,
          loaded: true,
          dismissed: false,
        ),
        isTrue,
      );
    });

    test('已经买过：永不显示', () {
      expect(
        LicenseNudge.shouldShow(
          Entitlement.licensed,
          loaded: true,
          dismissed: false,
        ),
        isFalse,
      );
    });

    test('试用已结束（free）：不显示', () {
      expect(
        LicenseNudge.shouldShow(
          Entitlement.free,
          loaded: true,
          dismissed: false,
        ),
        isFalse,
      );
    });

    test('用户按过叉：不再显示', () {
      expect(
        LicenseNudge.shouldShow(
          Entitlement.trial,
          loaded: true,
          dismissed: true,
        ),
        isFalse,
      );
    });
  });

  group('关掉就真的不回来了', () {
    test('dismiss() 写进本地，之后读出来就是「关过」', () async {
      await LicenseNudge.load();
      expect(LicenseNudge.dismissed, isFalse);

      await LicenseNudge.dismiss();
      expect(LicenseNudge.dismissed, isTrue);
      expect(memory[LicenseNudge.dismissedKey], '1');

      // 模拟重启：状态清掉，再从本地读一次。
      LicenseNudge.resetForTest();
      await LicenseNudge.load();
      expect(LicenseNudge.dismissed, isTrue);
      expect(
        LicenseNudge.shouldShow(Entitlement.trial),
        isFalse,
        reason: '关掉之后就该永远不出现，不能每次启动又冒出来',
      );
    });

    test('本地没有记录时不算关过', () async {
      await LicenseNudge.load();
      expect(LicenseNudge.dismissed, isFalse);
      expect(LicenseNudge.shouldShow(Entitlement.trial), isTrue);
    });
  });

  group('按钮本身', () {
    Widget build(WidgetTester tester, {
      required VoidCallback onTap,
      required VoidCallback onDismiss,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                right: 20,
                bottom: 20,
                child: LicenseNudgeButton(
                  onTap: onTap,
                  onDismiss: onDismiss,
                ),
              ),
            ],
          ),
        ),
      );
    }

    testWidgets('点按钮本体去许可证页', (tester) async {
      var tapped = false;
      var dismissed = false;
      await tester.pumpWidget(build(
        tester,
        onTap: () => tapped = true,
        onDismiss: () => dismissed = true,
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('许可证'));
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
      expect(dismissed, isFalse);
    });

    testWidgets('点右上角的小叉：关掉，不跳页', (tester) async {
      var tapped = false;
      var dismissed = false;
      await tester.pumpWidget(build(
        tester,
        onTap: () => tapped = true,
        onDismiss: () => dismissed = true,
      ));
      await tester.pumpAndSettle();

      // 小叉的语义标签就是它：直接按语义节点，不用算坐标。
      final close = find.bySemanticsLabel('不再提示购买许可证');
      expect(close, findsOneWidget);

      await tester.tap(close);
      await tester.pumpAndSettle();

      expect(dismissed, isTrue);
      expect(tapped, isFalse, reason: '按叉是「关掉」，不是「去许可证页」');
    });

    testWidgets('小叉有一半露在按钮外面，但它真的点得到', (tester) async {
      var dismissed = false;
      await tester.pumpWidget(build(
        tester,
        onTap: () {},
        onDismiss: () => dismissed = true,
      ));
      await tester.pumpAndSettle();

      // 按钮本体的右边线比小叉的外缘还往右 11dp：小叉确实是探出去的。
      final body = tester.getRect(find.text('许可证'));
      // 小叉那枚可见的圆（触控区比它大一圈，按圆来量）。
      final badge = tester.getRect(
        find
            .ancestor(
              of: find.byIcon(Icons.close_rounded),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(badge.right, greaterThan(body.right));

      // 按小叉**露在按钮外面**的那一半（圆的最右边 3dp）。
      await tester.tapAt(Offset(badge.right - 3, badge.center.dy));
      await tester.pumpAndSettle();

      expect(
        dismissed,
        isTrue,
        reason: '小叉露在外面的那一半也必须能按到（控件要给它留出位置）',
      );
    });

    testWidgets('和日历那颗「今」是一对：同高、同一底线、小叉对齐同一条右边线',
        (tester) async {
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
                  height: size,
                  radius: radius,
                  onTap: () {},
                  onDismiss: () {},
                ),
              ),
            ],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final today = tester.getRect(find.byType(TodayButton));
      // 胶囊本体：钥匙图标所在的那只 Container。
      final pill = tester.getRect(
        find
            .ancestor(
              of: find.byIcon(Icons.vpn_key_rounded),
              matching: find.byType(Container),
            )
            .first,
      );
      // 小叉那枚可见的圆。
      final badge = tester.getRect(
        find
            .ancestor(
              of: find.byIcon(Icons.close_rounded),
              matching: find.byType(Container),
            )
            .first,
      );

      expect(pill.height, today.height,
          reason: '两颗按钮一样高，才像一对');
      expect(pill.bottom, today.bottom,
          reason: '同一颗底边：浮在底部栏上方的那条线上');
      expect(badge.right, today.right,
          reason: '小叉的外缘和「今」按钮的右边线齐平（也就是加号钮那条线）');
    });
  });
}

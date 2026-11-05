/// 未激活时，许可证卡片下方要出现「扫码购买」的二维码；已激活时整块不出现。
///
/// 授权状态用 [LicenseStore.debugSetAccess] 构造，不依赖真实的试用天数：试用中
/// 和试用结束（`fullAccess` 一个 true 一个 false）都要看得到二维码，只有已激活
/// 才收起来。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const qrKey = ValueKey('license_buy_qr');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    // 外观这几项是全局静态值，别的测试改过会漏进来。
    AppPrefs.radius = AppPrefs.defaultRadius;
    AppPrefs.compact = AppPrefs.defaultCompact;
    AppPrefs.motionEnabled = AppPrefs.defaultMotionEnabled;
    AppPrefs.floatingTabBar = AppPrefs.defaultFloatingTabBar;
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
    for (final entry in PriorityColors.defaults.entries) {
      PriorityColors.values[entry.key] = entry.value;
    }
    PriorityColors.apply();
    AppRadius.base = AppPrefs.defaultRadius;
    await AppBackground.instance.clear();
  });

  tearDown(() async {
    LicenseStore.instance.debugClearAccess();
    await AppBackground.instance.clear();
    AppPrefs.radius = AppPrefs.defaultRadius;
    AppPrefs.compact = AppPrefs.defaultCompact;
    AppPrefs.motionEnabled = AppPrefs.defaultMotionEnabled;
    AppPrefs.floatingTabBar = AppPrefs.defaultFloatingTabBar;
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
  });

  void usePhoneViewport(WidgetTester tester) {
    // 设置页很长：视口给足，许可证卡片（在最下面）也一次建出来。
    tester.view.physicalSize = const Size(1200, 9000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Widget buildSettings() => MaterialApp(
        home: SettingsScreen(
          onOpenData: () {},
          taskCount: 0,
          openCount: 0,
          overdueCount: 0,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
        ),
      );

  Future<void> openLicenseCard(WidgetTester tester) async {
    // 卡片标题是「许可证」。展开之后正文才建出来。
    await tapVisible(tester, find.text('许可证'));
  }

  testWidgets('试用中（fullAccess 为 true，但还没买）：二维码可见', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );
    expect(LicenseStore.instance.fullAccess, isTrue);
    expect(LicenseStore.instance.activated, isFalse);

    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();
    await openLicenseCard(tester);

    expect(find.byKey(qrKey), findsOneWidget);
    expect(find.text('还没有激活码？'), findsOneWidget);
    expect(
      find.text('扫码购买激活码 · 购买后把激活码粘贴到上面的输入框'),
      findsOneWidget,
    );
    // 图片按 180dp 限宽。
    final image = tester.widget<Image>(
      find.descendant(of: find.byKey(qrKey), matching: find.byType(Image)),
    );
    expect((image.image as AssetImage).assetName, 'assets/images/buy-license.jpg');
    final imageSize = tester.getSize(
      find.descendant(of: find.byKey(qrKey), matching: find.byType(Image)),
    );
    expect(imageSize.width, 180);
  });

  testWidgets('试用已结束（fullAccess 为 false）：二维码可见', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.free,
      enforced: true,
    );
    expect(LicenseStore.instance.fullAccess, isFalse);

    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();
    await openLicenseCard(tester);

    expect(find.byKey(qrKey), findsOneWidget);
  });

  testWidgets('已激活：许可证卡片里找不到二维码，也没有「还没有激活码？」',
      (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );

    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();
    await openLicenseCard(tester);

    // 卡片确实展开了（正文在），只是购买入口不在。
    expect(find.text('已激活'), findsWidgets);
    expect(find.byKey(qrKey), findsNothing);
    expect(find.text('还没有激活码？'), findsNothing);
  });

  testWidgets('激活成功之后二维码立刻消失（同一个页面，不重建）', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.free,
      enforced: true,
    );

    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();
    await openLicenseCard(tester);
    expect(find.byKey(qrKey), findsOneWidget);

    // 页面上激活了：LicenseStore 通知，设置页跟着重建。
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    await tester.pumpAndSettle();

    expect(find.byKey(qrKey), findsNothing);
  });

  testWidgets('点二维码会打开放大的大图', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();
    await openLicenseCard(tester);

    final image = find.descendant(
      of: find.byKey(qrKey),
      matching: find.byType(Image),
    );
    await tester.ensureVisible(image);
    await tester.pumpAndSettle();
    await tester.tap(image);
    await tester.pumpAndSettle();

    expect(find.byType(InteractiveViewer), findsOneWidget);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
  });
}

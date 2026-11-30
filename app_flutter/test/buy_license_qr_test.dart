/// 未激活时，许可证页要有「扫码购买」的二维码；已激活时整块不出现。
///
/// 授权状态用 [LicenseStore.debugSetAccess] 构造，不依赖真实的试用天数：试用中
/// 和试用结束（`fullAccess` 一个 true 一个 false）都要看得到二维码，只有已激活
/// 才收起来。
///
/// 这一批用例从设置页搬到了独立的许可证页（[LicenseScreen]）：购买入口以前是
/// 设置页最下面那张可展开的卡片里的一个角落，用户几乎找不到。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/license_card.dart';
import 'package:remindsync/ui/license_screen.dart';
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
    // 许可证页是一整页：视口给足，二维码那张卡也一次建出来。
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget buildLicensePage() => const MaterialApp(home: LicenseScreen());

  testWidgets('试用中（fullAccess 为 true，但还没买）：二维码可见', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );
    expect(LicenseStore.instance.fullAccess, isTrue);
    expect(LicenseStore.instance.activated, isFalse);

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    expect(find.byKey(qrKey), findsOneWidget);
    expect(find.text('还没有激活码？'), findsOneWidget);
    expect(
      find.text('扫码购买激活码 · 购买后把激活码粘贴到下面的「输入激活码」里'),
      findsOneWidget,
    );
    // 图片按 150dp 限宽：不再能点开放大，就得保证本身够大才扫得稳。
    final image = tester.widget<Image>(
      find.descendant(of: find.byKey(qrKey), matching: find.byType(Image)),
    );
    // 深浅两套：浅色模式用黑码浅底的那张。
    expect(
      (image.image as AssetImage).assetName,
      'assets/images/license-qr-light.png',
    );
    final imageSize = tester.getSize(
      find.descendant(of: find.byKey(qrKey), matching: find.byType(Image)),
    );
    expect(imageSize.width, 150);
  });

  testWidgets('试用已结束（fullAccess 为 false）：二维码可见', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.free,
      enforced: true,
    );
    expect(LicenseStore.instance.fullAccess, isFalse);

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    expect(find.byKey(qrKey), findsOneWidget);
  });

  testWidgets('已激活：页面上找不到二维码，也没有「还没有激活码？」',
      (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    // 购买入口不在。
    expect(find.byKey(qrKey), findsNothing);
    expect(find.text('还没有激活码？'), findsNothing);
    // 卡片上写着「已激活」——那是卡面自己的状态字。
    expect(find.text('已激活'), findsOneWidget);
    // 但展开区里的细节一个字都不露：卡面已经说清楚了。
    expect(find.text('许可证 ID'), findsNothing);
    expect(find.text('签发日期'), findsNothing);
    expect(find.text('最多设备数'), findsNothing);
  });

  testWidgets('激活成功之后二维码立刻消失（同一个页面，不重建）', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.free,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();
    expect(find.byKey(qrKey), findsOneWidget);

    // 页面上激活了：LicenseStore 通知，页面跟着重建。
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    await tester.pumpAndSettle();

    expect(find.byKey(qrKey), findsNothing);
  });

  testWidgets('点二维码不会打开放大的大图', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    final image = find.descendant(
      of: find.byKey(qrKey),
      matching: find.byType(Image),
    );
    await tester.ensureVisible(image);
    await tester.pumpAndSettle();
    await tester.tap(image);
    await tester.pumpAndSettle();

    // 整页的照片一律不放大：点哪儿都不会弹出一张大图。
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('点功能对比表也不会打开放大的大图', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    // 对比表是用代码画的（不再是那张照片），整张表也不点开放大。
    final compare = find.byType(LicenseCompareTable);
    expect(compare, findsOneWidget);
    await tester.ensureVisible(compare);
    await tester.pumpAndSettle();
    await tester.tap(compare);
    await tester.pumpAndSettle();

    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('最上方是代码画出来的许可证卡：试用卡写着买断，已激活卡不再摆二维码',
      (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    // 这张卡是用代码画的（不是一张照片）：页面上就是这张组件。
    final card = find.byType(LicenseCardView);
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.textContaining('一次买断')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.textContaining('永久使用')),
      findsOneWidget,
    );
    expect(find.text('已激活'), findsNothing);
    // 卡面右下角是购买二维码，左下角是爱发电的小兔子：两张图。
    expect(
      find.descendant(of: card, matching: find.byType(Image)),
      findsNWidgets(2),
    );

    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    await tester.pumpAndSettle();

    expect(find.text('已激活'), findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.textContaining('一次买断')),
      findsNothing,
    );
    // 已激活时二维码和爱发电那只小兔子**都不再出现**：卡面上只剩代码画的
    // 部分（芯片、状态字、品牌、一张证书图标）。
    expect(
      find.descendant(of: card, matching: find.byType(Image)),
      findsNothing,
    );
  });
}

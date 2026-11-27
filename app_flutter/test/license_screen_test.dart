/// 许可证独立页：设置里的入口跳得对不对，三种授权状态各写各的，各段都在。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/license_screen.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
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
    tester.view.physicalSize = const Size(1200, 9000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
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

  Widget buildLicensePage() => const MaterialApp(home: LicenseScreen());

  testWidgets('设置里的「许可证」跳到独立页', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();

    expect(find.byType(LicenseScreen), findsNothing);

    final row = find.text('许可证');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.byType(LicenseScreen), findsOneWidget);
    // 独立页有自己的标题和功能对比。
    expect(find.text('功能对比'), findsOneWidget);
  });

  testWidgets('试用中：状态条写「试用中 · 还剩几天」', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    expect(find.text('试用中 · 还剩 3 天'), findsOneWidget);
    expect(find.text('已激活'), findsNothing);
  });

  testWidgets('已激活：信息全收在卡片下面，点一下才展开', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    LicenseStore.instance.debugSetInfo(const LicenseInfo(
      licenseId: 'RSYNC1-TEST-0001',
      maxDevices: 3,
      issuedAt: '2026-11-09',
    ));

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    // 收着的时候，页面上一个字都不露：卡面上已经写着「已激活」了，
    // 再摊一条「已激活 · RSYNC1-T」是重复。
    expect(find.text('已激活'), findsNothing);
    expect(find.text('许可证 ID'), findsNothing);
    expect(find.text('签发日期'), findsNothing);
    expect(find.text('最多设备数'), findsNothing);
    // 「查看许可证信息」那一行也去掉了：点卡片就是展开，没有第二层提示。
    expect(find.text('查看许可证信息'), findsNothing);

    // 点一下卡片，下面才展开。
    await tester.tap(find.byKey(const ValueKey('license_hero_card')));
    await tester.pumpAndSettle();

    expect(find.text('已激活'), findsOneWidget);
    expect(find.text('许可证 ID'), findsOneWidget);
    expect(find.text('签发日期'), findsOneWidget);
    expect(find.text('最多设备数'), findsOneWidget);
    // 只显示前 8 位：够核对，又不容易被截图复用。
    expect(find.text('RSYNC1-T'), findsOneWidget);
    // 已激活时点卡片是展开信息，不是放大看图。
    expect(find.byType(InteractiveViewer), findsNothing);

    // 再点一下收回去。
    await tester.tap(find.byKey(const ValueKey('license_hero_card')));
    await tester.pumpAndSettle();
    expect(find.text('已激活'), findsNothing);
    expect(find.text('许可证 ID'), findsNothing);
  });

  testWidgets('试用中：二维码默认摊开，页面上没有任何一行提示字', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    // 扫码是主路径，不该藏起来。
    expect(find.byKey(const ValueKey('license_buy_qr')), findsOneWidget);

    // 「显示购买二维码」「查看许可证信息」这类提示行全没了：卡片上本来
    // 就画着二维码，页面上再说一遍是多余的。
    expect(find.text('显示购买二维码'), findsNothing);
    expect(find.text('查看许可证信息'), findsNothing);
    expect(find.text('收起'), findsNothing);
  });

  testWidgets('未激活：点卡片能全屏看大图，里面只有保存和关闭', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('license_hero_card')));
    await tester.pumpAndSettle();

    // 全屏看大图：有一颗下载按钮和一颗关闭按钮。
    expect(find.text('下载图片'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    // 不做双指放大：那行提示和 InteractiveViewer 一起没了。
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('双指可以放大看清楚'), findsNothing);
  });

  testWidgets('试用已结束：状态条说「本地待办照常」，并列出停用/可用',
      (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.free,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    expect(find.text('本地待办照常，其余暂时收起'), findsOneWidget);
    expect(
      find.text('已停用：外观自定义（颜色 / 圆角 / 底部栏 / 背景）、强提醒、多设备同步。'),
      findsOneWidget,
    );
    expect(find.text('仍可用：本地待办、提醒、日历、搜索、备份。'), findsOneWidget);
    expect(
      find.text('输入激活码即可恢复；原来的外观与强提醒设置会自动回来，数据没有丢。'),
      findsOneWidget,
    );
  });

  testWidgets('功能对比那一段用的是那张对比图', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    final assets = tester
        .widgetList<Image>(find.byType(Image))
        .map((image) => (image.image as AssetImage).assetName)
        .toList();
    expect(assets, contains('assets/images/license-compare.png'));
  });

  testWidgets('点「输入激活码」弹出对话框', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('license_activate_button')));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('粘贴激活码（RSYNC1.…）'), findsOneWidget);
  });

  testWidgets('页面最下面那三条说明都在', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    // 说明区有自己的小标题，跟「功能对比」是同一套分段。
    expect(find.text('购买说明'), findsOneWidget);
    expect(
      find.text('一次付费，永久使用，没有订阅、没有续费。'),
      findsOneWidget,
    );
    expect(
      find.text('离线验签：激活码在本机验签，不联网、不上传任何信息。'),
      findsOneWidget,
    );
    expect(
      find.text('数据归你：任务存在本机，同步走你自己的网盘。'),
      findsOneWidget,
    );
  });
}

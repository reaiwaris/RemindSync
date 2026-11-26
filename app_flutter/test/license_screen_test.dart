/// 许可证独立页：设置里的入口跳得对不对，三种授权状态各写各的，功能对比表在不在。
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
    // 独立页有自己的标题和状态卡。
    expect(find.text('功能对比'), findsOneWidget);
  });

  testWidgets('试用中：状态卡写「试用中」和还剩几天', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    expect(find.text('试用中'), findsOneWidget);
    expect(find.text('还剩 3 天'), findsOneWidget);
    expect(find.text('已激活'), findsNothing);
  });

  testWidgets('已激活：状态卡写「已激活」，并列出许可证信息', (tester) async {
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

    expect(find.text('已激活'), findsWidgets);
    expect(find.text('许可证 ID'), findsOneWidget);
    expect(find.text('签发日期'), findsOneWidget);
    expect(find.text('最多设备数'), findsOneWidget);
    // 只显示前 8 位：够核对，又不容易被截图复用。
    expect(find.text('RSYNC1-T'), findsOneWidget);
  });

  testWidgets('试用已结束：状态卡说「本地待办照常」，并列出停用/可用', (tester) async {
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
  });

  testWidgets('功能对比表把每一条都列出来', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.trial,
      enforced: true,
    );

    await tester.pumpWidget(buildLicensePage());
    await tester.pumpAndSettle();

    expect(find.text('本地待办 · 提醒 · 日历 · 小部件'), findsOneWidget);
    expect(find.text('导出 JSON / ICS'), findsOneWidget);
    expect(find.text('多设备同步（WebDAV 加密）'), findsOneWidget);
    expect(find.text('外观自定义（颜色 · 底部栏样式）'), findsOneWidget);
    // 两列表头。
    expect(find.text('普通'), findsOneWidget);
    expect(find.text('激活后'), findsOneWidget);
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

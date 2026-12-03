/// 试用到期后的三处降级，以及激活之后的恢复。
///
/// 这组测试直接构造「已过期 / 已激活」的授权状态（[LicenseStore.debugSetAccess]），
/// 不依赖 `kRequireLicenseForSync` 这个交付期开关：闸门当前是开着的，测试也把
/// 它明确写成开，所以它测的就是用户真实会走的那条路。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/appearance_access.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/reminder_service.dart';
import 'package:remindsync/sync/sync_settings.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/license_screen.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    tempDir = await Directory.systemTemp.createTemp('remindsync_degrade_');

    // 每一项都从默认值开始，避免测试之间互相污染。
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
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    AppPrefs.radius = AppPrefs.defaultRadius;
    AppPrefs.compact = AppPrefs.defaultCompact;
    AppPrefs.motionEnabled = AppPrefs.defaultMotionEnabled;
    AppPrefs.floatingTabBar = AppPrefs.defaultFloatingTabBar;
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
  });

  /// 试用已到期、未激活，并且闸门是开的——用户真实会遇到的降级状态。
  void expireTrial() => LicenseStore.instance.debugSetAccess(
        entitlement: Entitlement.free,
        enforced: true,
      );

  void activate() => LicenseStore.instance.debugSetAccess(
        entitlement: Entitlement.licensed,
        enforced: true,
      );

  void usePhoneViewport(WidgetTester tester) {
    // 设置页很长：给一个足够高的视口，所有卡片一次全部构建出来，避免
    // 「find 找不到」其实只是还没滚到。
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

  Widget buildSettings(SyncSettings settings) => MaterialApp(
        home: SettingsScreen(
          onOpenData: () {},
          taskCount: 0,
          openCount: 0,
          overdueCount: 0,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
          initialSettings: settings,
        ),
      );

  test('真实路径：试用起点在 4 天前 → 读出「未激活」，三处全部降级', () async {
    // 不走 debug 状态：把本地存的试用起点改到 4 天前，再按启动路径 load 一次。
    await PrefsBackend.write(
      'license_trial_started_at',
      DateTime.now().subtract(const Duration(days: 4)).toIso8601String(),
    );
    await PrefsBackend.write('license_code', '');
    LicenseStore.instance.debugClearAccess();

    await LicenseStore.instance.load();

    expect(LicenseStore.instance.entitlement, Entitlement.free);
    expect(LicenseStore.instance.fullAccess, isFalse);
    expect(appearanceAllowed, isFalse);
    expect(strongReminderAllowed, isFalse);
    expect(syncAllowed, isFalse);
    expect(syncUiVisible, isFalse);
    expect(
      syncEntryVisible(const SyncSettings(
        url: 'https://dav.example.com/dav',
        username: 'me',
        password: 'app-password',
      )),
      isFalse,
    );
  });

  test('试用到期：外观生效值回默认，存储值原样保留；激活后恢复', () {
    // 用户精心调过的一套外观（存储值）。
    AppPrefs.radius = 18;
    AppPrefs.compact = true;
    AppPrefs.motionEnabled = false;
    AppPrefs.floatingTabBar = true;
    AppPrefs.floatingBarRadius = 28;
    PriorityColors.values['high'] = '112233';
    PriorityColors.apply();

    expireTrial();
    AppearanceAccess.apply();

    // 生效值：全部回出厂默认。
    expect(AppearanceAccess.allowed, isFalse);
    expect(AppearanceAccess.radius, AppPrefs.defaultRadius);
    expect(AppearanceAccess.compact, isFalse);
    expect(AppearanceAccess.motionEnabled, isTrue);
    expect(AppearanceAccess.floatingTabBar, isFalse);
    expect(AppearanceAccess.floatingBarRadius, 24);
    expect(AppRadius.base, AppPrefs.defaultRadius, reason: '渲染层读的圆角也必须是默认值');
    expect(AppColors.priorityHighOverride, isNull,
        reason: '降级后优先级颜色也回默认');

    // 存储值：一个都没被删。
    expect(AppPrefs.radius, 18);
    expect(AppPrefs.compact, isTrue);
    expect(AppPrefs.motionEnabled, isFalse);
    expect(AppPrefs.floatingTabBar, isTrue);
    expect(AppPrefs.floatingBarRadius, 28);
    expect(PriorityColors.values['high'], '112233');

    // 激活：不用用户重设，原来那一套立刻回来。
    activate();
    AppearanceAccess.apply();
    expect(AppearanceAccess.allowed, isTrue);
    expect(AppearanceAccess.radius, 18);
    expect(AppearanceAccess.compact, isTrue);
    expect(AppearanceAccess.motionEnabled, isFalse);
    expect(AppearanceAccess.floatingTabBar, isTrue);
    expect(AppearanceAccess.floatingBarRadius, 28);
    expect(AppRadius.base, 18);
    expect(AppColors.priorityHighOverride, PriorityColors.colorOf('high'));
  });

  test('试用到期：背景图不渲染但路径与参数保留；激活后恢复', () async {
    final image = File('${tempDir.path}/background.jpg')
      ..writeAsBytesSync(const [0x00, 0x01, 0x02, 0x03]);
    await PrefsBackend.write('background_path', image.path);
    await AppBackground.instance.load();
    expect(AppBackground.instance.enabled, isTrue);

    expireTrial();

    expect(AppBackground.instance.effectiveEnabled, isFalse);
    expect(AppBackground.instance.effectivePath, isNull);
    expect(AppBackground.instance.effectiveBlur, 8);
    // 存储值还在：路径、原始模糊、原始透明度。
    expect(AppBackground.instance.path, image.path);
    expect(AppBackground.instance.enabled, isTrue);

    activate();

    expect(AppBackground.instance.effectiveEnabled, isTrue);
    expect(AppBackground.instance.effectivePath, image.path);
  });

  test('试用到期：强提醒降级为普通通知（照常响）；激活后恢复强提醒', () {
    expireTrial();

    expect(ReminderService.strongEnabledFor(true), isFalse);
    final downgraded = ReminderService.detailsFor(strong: true);
    expect(downgraded.android?.channelId, ReminderService.channelId,
        reason: '降级后必须走普通通知渠道，不能静默不响');
    expect(downgraded.android?.playSound, isTrue,
        reason: '降级只取消亮屏全屏，声音和震动不能一起没掉');
    expect(downgraded.android?.importance.name, 'max');
    // 普通提醒本来就不受影响。
    expect(ReminderService.detailsFor(strong: false).android?.channelId,
        ReminderService.channelId);

    activate();

    expect(ReminderService.strongEnabledFor(true), isTrue);
    final strong = ReminderService.detailsFor(strong: true);
    expect(strong.android?.channelId, ReminderService.strongChannelId,
        reason: '激活后同一条任务恢复全屏强提醒');
  });

  testWidgets('试用到期：同步入口和外观卡片都不渲染；激活后恢复',
      (tester) async {
    usePhoneViewport(tester);

    const configured = SyncSettings(
      url: 'https://dav.example.com/dav',
      username: 'me',
      password: 'app-password',
      credential: 'twelve word recovery code',
    );

    expireTrial();
    expect(syncUiVisible, isFalse);
    expect(syncEntryVisible(configured), isFalse,
        reason: '顶栏云图标和设置卡片读的是同一个判断');

    await tester.pumpWidget(buildSettings(configured));
    await tester.pumpAndSettle();

    // 同步入口：整张卡片、立即同步按钮都不在（不是灰掉）。
    expect(find.text('同步'), findsNothing);
    expect(find.text('立即同步'), findsNothing);
    // 外观控件同样不出现。
    expect(find.text('外观'), findsNothing);
    // 以前配过同步：告诉用户本机数据还在。
    expect(find.textContaining('本机数据仍在，激活后自动恢复'), findsOneWidget);

    // 「许可证」现在是一整页：点进去把「停用了什么 / 还能用什么 / 怎么恢复」
    // 写清楚。
    expect(find.text('未激活 · 试用已结束'), findsWidgets);
    await tapVisible(tester, find.text('许可证'));
    expect(find.byType(LicenseScreen), findsOneWidget);
    expect(find.textContaining('已停用：外观自定义'), findsOneWidget);
    expect(find.textContaining('仍可用：本地待办'), findsOneWidget);
    expect(find.textContaining('数据没有丢'), findsOneWidget);

    // 回设置页：同步卡片、外观卡片、立即同步按钮都回来。
    await tapVisible(tester, find.byIcon(Icons.arrow_back_ios_new_rounded));
    expect(find.byType(LicenseScreen), findsNothing);

    activate();
    await tester.pumpAndSettle();

    expect(find.text('外观'), findsOneWidget);
    expect(find.text('同步'), findsOneWidget);
    expect(find.text('已激活 · —'), findsWidgets);

    await tapVisible(tester, find.text('同步').first);
    expect(find.text('立即同步'), findsOneWidget);
  });
}

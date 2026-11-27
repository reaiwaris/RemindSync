/// 「外观」独立页：设置里点进去就是一页，分五组，每条都带一句人话说明。
///
/// 以前这些设置挤在设置页一张可展开的卡片里——展开以后是几十行文字加滑杆，
/// 用户要上下翻很久才找得到自己那一条。现在它是独立的一页，这一批用例就
/// 守着三件事：
///
///  1. 设置里的「外观」这一行跳得对不对；
///  2. 五组（底栏 / 背景 / 界面 / 颜色 / 日历）都在，每条都有一句说明；
///  3. 改一条，存储值真的跟着变。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/appearance_screen.dart';
import 'package:remindsync/ui/background.dart';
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
    // 外观这几项是全局静态值，别的测试改过会漏进来。
    AppPrefs.radius = AppPrefs.defaultRadius;
    AppPrefs.compact = AppPrefs.defaultCompact;
    AppPrefs.motionEnabled = AppPrefs.defaultMotionEnabled;
    AppPrefs.floatingTabBar = AppPrefs.defaultFloatingTabBar;
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
    AppPrefs.hapticsEnabled = true;
    AppPrefs.weekStartsOnMonday = true;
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
    AppPrefs.hapticsEnabled = true;
    AppPrefs.weekStartsOnMonday = true;
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 4200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget buildSettings() => const MaterialApp(
        home: SettingsScreen(
          onOpenData: _noop,
          taskCount: 0,
          openCount: 0,
          overdueCount: 0,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
        ),
      );

  Widget buildAppearancePage() => const MaterialApp(home: AppearanceScreen());

  testWidgets('设置里的「外观」跳到独立页', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();

    expect(find.byType(AppearanceScreen), findsNothing);

    final row = find.text('外观');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.byType(AppearanceScreen), findsOneWidget);
    // 独立页有自己的标题和一句副标题。
    expect(find.text('一处调好，整个应用跟着变'), findsOneWidget);
  });

  testWidgets('独立页分五组：底栏 / 背景 / 界面 / 颜色 / 日历', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildAppearancePage());
    await tester.pumpAndSettle();

    for (final group in ['底栏', '背景', '界面', '颜色', '日历']) {
      expect(find.text(group), findsOneWidget, reason: '缺少「$group」这一组');
    }
  });

  testWidgets('每一条都有一句人话说明', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildAppearancePage());
    await tester.pumpAndSettle();

    for (final hint in [
      '悬浮时底栏是一颗浮起来的胶囊，能透出下面的内容',
      '卡片、弹窗、列表的圆角大小',
      '紧凑模式一行能塞下更多内容',
      '页面切换、卡片浮起时的那点动效',
      '按钮、下拉、滑动这些操作要不要震一下',
      '清单和日历按哪一天算一周的开头',
    ]) {
      expect(find.text(hint), findsOneWidget, reason: '缺少说明「$hint」');
    }
  });

  testWidgets('关掉「动画效果」，存储值跟着变', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildAppearancePage());
    await tester.pumpAndSettle();

    expect(AppPrefs.motionEnabled, isTrue);
    // 「动画效果」是这一页上的第一个开关。
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(AppPrefs.motionEnabled, isFalse);

    // 复原，免得影响别的测试。
    await AppPrefs.setMotionEnabled(true);
  });

  testWidgets('底栏切「悬浮 / 通栏」，存储值跟着变', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildAppearancePage());
    await tester.pumpAndSettle();

    expect(AppPrefs.floatingTabBar, isFalse);
    await tester.tap(find.text('悬浮').first);
    await tester.pumpAndSettle();
    expect(AppPrefs.floatingTabBar, isTrue);

    await tester.tap(find.text('通栏').first);
    await tester.pumpAndSettle();
    expect(AppPrefs.floatingTabBar, isFalse);
  });

  testWidgets('「每周从哪天开始」切到周日，存储值跟着变', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildAppearancePage());
    await tester.pumpAndSettle();

    expect(AppPrefs.weekStartsOnMonday, isTrue);
    await tester.tap(find.text('周日').first);
    await tester.pumpAndSettle();
    expect(AppPrefs.weekStartsOnMonday, isFalse);

    await tester.tap(find.text('周一').first);
    await tester.pumpAndSettle();
    expect(AppPrefs.weekStartsOnMonday, isTrue);
  });

  testWidgets('没激活（试用结束）：只给一张说明卡，五组都不出现', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.free,
      enforced: true,
    );

    await tester.pumpWidget(buildAppearancePage());
    await tester.pumpAndSettle();

    expect(
      find.text('已停用：外观自定义（颜色 / 圆角 / 底部栏 / 背景）、强提醒、多设备同步。'),
      findsOneWidget,
    );
    // 一条设置都不给看：外观自定义是会员功能。
    expect(find.text('动画效果'), findsNothing);
    expect(find.text('每周从哪天开始'), findsNothing);
    expect(find.text('优先级颜色'), findsNothing);
  });
}

void _noop() {}

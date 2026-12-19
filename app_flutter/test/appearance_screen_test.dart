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

import 'package:remindsync/data/app_theme_style.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/strong_vibration.dart';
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
    // 整体风格也是全局静态值：上一组用例选过「复古」会漏进来。
    AppThemeStylePreference.selected = AppThemeStyle.classic;
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    // 震动节奏也是全局静态值，别的测试改过会漏进来。
    StrongVibrationPreference.selected = StrongVibrationPatterns.fallback;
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
    AppThemeStylePreference.selected = AppThemeStyle.classic;
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    StrongVibrationPreference.selected = StrongVibrationPatterns.fallback;
  });

  void usePhoneViewport(WidgetTester tester) {
    // 够高：整页六组一次全铺开，下面几组不用滚也能被 find 到。
    tester.view.physicalSize = const Size(1200, 7200);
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

  testWidgets('页面只用盒子分组：盒子自己带标题，盒子之间不放文字', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildAppearancePage());
    await tester.pumpAndSettle();

    // 每一块盒子自己的标题。
    for (final title in [
      // 顶部四套整体主题。
      '主题样式',
      '样式',
      '背景',
      '圆角',
      '优先级颜色',
      // 震动节奏已经挪到「设置 → 通知」，这里不再有一份。
      '每周从哪天开始',
    ]) {
      expect(find.text(title), findsWidgets, reason: '缺少盒子「$title」');
    }

    // 以前页面上有三分之一的字是在**分类**（大区标题 + 一句说明 + 组名）。
    // 现在这些都不该出现，只剩盒子。
    for (final removed in [
      '这些是你每天都会看见的东西：底栏、背景、圆角、颜色。',
      '提醒响起来的样子，以及锁屏上那张常驻的待办卡片。',
      '和日期有关的全局习惯。',
    ]) {
      expect(find.text(removed), findsNothing, reason: '不该再有分类说明「$removed」');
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
    expect(find.text('震动节奏'), findsNothing);
  });

  group('整体主题', () {
    testWidgets('顶部四张主题卡：默认 / 复古 / 纸张 / 简洁', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      expect(find.text('主题样式'), findsOneWidget);
      for (final style in AppThemeStyle.values) {
        expect(
            find.byKey(ValueKey('theme_style_${style.name}')), findsOneWidget,
            reason: '缺少主题卡「${style.name}」');
        expect(find.text(themeStyleLabel(style)), findsOneWidget);
      }
    });

    testWidgets('选「复古」：立刻全局生效并持久化', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      expect(AppThemeStylePreference.selected, AppThemeStyle.classic);
      expect(AppColors.page, const Color(0xFFFFFFFF));

      await tester.tap(find.byKey(const ValueKey('theme_style_retro')));
      await tester.pumpAndSettle();

      expect(AppThemeStylePreference.selected, AppThemeStyle.retro);
      // 取色口径已经换成复古：暖米色底、深棕墨、复古圆角。
      expect(AppColors.page, const Color(0xFFF2E7D4));
      expect(AppColors.ink, const Color(0xFF33261A));
      expect(AppRadius.radius, 4);
      // 持久化：存的是英文 id，重启后能原样读回。
      expect(await _storedThemeStyle(), 'retro');
    });

    testWidgets('四套主题都能选中并记录', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      for (final style in AppThemeStyle.values) {
        await tester.tap(find.byKey(ValueKey('theme_style_${style.name}')));
        await tester.pumpAndSettle();
        expect(AppThemeStylePreference.selected, style);
        expect(await _storedThemeStyle(), style.name);
      }
    });
  });
}

/// 从存储里读回主题风格（模拟重启后 [AppThemeStylePreference.load] 拿到的值）。
Future<String?> _storedThemeStyle() async {
  final raw = await PrefsBackend.read(AppThemeStylePreference.key);
  return raw;
}

void _noop() {}

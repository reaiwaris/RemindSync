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
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/app_theme_style.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/lock_card.dart';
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
    AppPrefs.tapToComplete = false;
    // 整体风格也是全局静态值：上一组用例选过「复古」会漏进来。
    AppThemeStylePreference.selected = AppThemeStyle.classic;
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    // 震动节奏也是全局静态值，别的测试改过会漏进来。
    StrongVibrationPreference.selected = StrongVibrationPatterns.fallback;
    // 锁屏卡片的两项设置同样是全局静态值。
    // 锁屏待办默认关；这一页的用例要看到开关下面的细项，所以显式打开。
    LockCardPreference.enabled = true;
    LockCardPreference.hours = LockCardPreference.defaultHours;
    LockCardPreference.background = LockCardPreference.defaultBackground;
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
    AppPrefs.tapToComplete = false;
    AppThemeStylePreference.selected = AppThemeStyle.classic;
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    StrongVibrationPreference.selected = StrongVibrationPatterns.fallback;
    // 锁屏待办默认关；这一页的用例要看到开关下面的细项，所以显式打开。
    LockCardPreference.enabled = true;
    LockCardPreference.hours = LockCardPreference.defaultHours;
    LockCardPreference.background = LockCardPreference.defaultBackground;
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
      '锁屏待办',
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

  group('锁屏待办', () {
    testWidgets('开关和提前小时数都在，缺一不可', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      expect(find.text('锁屏待办'), findsOneWidget);
      expect(find.text('有新安排进入提前量时，点亮屏幕提示一次'), findsOneWidget);
      expect(find.text('提前多久显示'), findsOneWidget);
      // 几档提前量都在。
      for (final hours in LockCardPreference.hoursOptions) {
        expect(find.text('$hours 小时'), findsOneWidget, reason: '缺少「$hours 小时」这一档');
      }
      // 同一条只提示一次：这是修掉「每次锁屏都被盖住」之后的行为。
      expect(find.text('窗口里最多两条；同一条只提示一次，上滑收起、点一下进应用'), findsOneWidget);
    });

    testWidgets('写清楚还差哪两个前提，并且能一键去授权', (tester) async {
      usePhoneViewport(tester);
      final calls = <MethodCall>[];
      const channel = MethodChannel('app.remindsync/reminder');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'canOverlay') return false;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      // 这张卡片是自己画的、盖在锁屏上的页面：没有「显示在其他应用上层」
      // 就根本拉不起来；系统后台杀进程也会让它不出现。两样都得写出来。
      expect(find.text('要让它出现在锁屏上，还需要'), findsOneWidget);
      expect(find.text('显示在其他应用上层'), findsOneWidget);
      expect(find.text('在系统设置里允许「后台运行 / 自启动」，否则锁屏上不会出现'),
          findsOneWidget);
      // 那条「正在运行」是系统强制的前台服务通知，得提前说清楚。
      expect(find.text('它会在通知栏留一条「正在运行」——那是系统对常驻服务的要求，不是卡片本身。'),
          findsOneWidget);
      // 提示出现时锁屏时钟会被临时顶掉——这是页面方案的客观行为，先说明。
      expect(find.text('提示出现时，锁屏时钟会临时让位一次，上滑就回去。'), findsOneWidget);

      expect(find.text('去授权'), findsOneWidget);
      await tester.tap(find.text('去授权'));
      await tester.pump();
      // 点完之后会等一小会儿再回问权限状态（用户可能刚在系统页里开了），
      // 把那一次延时推过去，别留一个挂着的定时器。
      await tester.pump(const Duration(seconds: 1));
      expect(
        calls.where((c) => c.method == 'requestOverlay'),
        hasLength(1),
        reason: '点「去授权」要真的拉起系统设置页',
      );
    });

    testWidgets('关掉开关：存下来，并且告诉原生把卡片收起来', (tester) async {
      usePhoneViewport(tester);
      final calls = <MethodCall>[];
      const channel = MethodChannel('app.remindsync/lockcard');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      expect(LockCardPreference.enabled, isTrue);
      // 找到「锁屏常驻」那一行的开关（前面还有别的开关，所以按顺序取）。
      final switchFinder = find.byType(Switch);
      await tester.tap(switchFinder.last);
      await tester.pumpAndSettle();

      expect(LockCardPreference.enabled, isFalse);
      expect(calls.where((c) => c.method == 'cancel'), hasLength(1));
    });

    testWidgets('改提前小时数：存下来，并且让原生重算', (tester) async {
      usePhoneViewport(tester);
      final calls = <MethodCall>[];
      const channel = MethodChannel('app.remindsync/lockcard');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      expect(LockCardPreference.hours, 3);
      await tester.tap(find.text('6 小时'));
      await tester.pumpAndSettle();

      expect(LockCardPreference.hours, 6);
      final setHours = calls.where((c) => c.method == 'setHours').toList();
      expect(setHours, hasLength(1));
      expect(setHours.first.arguments, 6);
    });

    testWidgets('卡片底色三档都在，选一个就存下来并让原生重贴', (tester) async {
      usePhoneViewport(tester);
      final calls = <MethodCall>[];
      const channel = MethodChannel('app.remindsync/lockcard');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      expect(find.text('卡片底色'), findsOneWidget);
      for (final label in ['跟随应用', '无背景', '毛玻璃']) {
        expect(find.text(label), findsWidgets, reason: '缺少「$label」这一档');
      }
      expect(LockCardPreference.background, LockCardBackground.follow);

      await tester.tap(find.text('毛玻璃').last);
      await tester.pumpAndSettle();

      expect(LockCardPreference.background, LockCardBackground.glass);
      final setStyle = calls.where((c) => c.method == 'setStyle').toList();
      expect(setStyle, hasLength(1), reason: '换底色要通知原生重贴，不能只存下来');
      final args = setStyle.first.arguments as Map<Object?, Object?>;
      expect(args['bg'], 'glass');
      expect(args['dark'], isA<bool>());
    });
  });

  group('整体主题', () {
    testWidgets('顶部四张主题卡：默认 / 复古 / 纸张 / 简洁', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(buildAppearancePage());
      await tester.pumpAndSettle();

      expect(find.text('主题样式'), findsOneWidget);
      for (final style in AppThemeStyle.values) {
        expect(find.byKey(ValueKey('theme_style_${style.name}')), findsOneWidget,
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
      expect(AppRadius.radius, 10);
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

  testWidgets('「点击卡片完成」默认关，打开后存储值跟着变', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(buildAppearancePage());
    await tester.pumpAndSettle();

    expect(AppPrefs.tapToComplete, isFalse);
    final row = find.text('点击卡片完成');
    expect(row, findsOneWidget);
    final toggle = find.descendant(
      of: find.ancestor(of: row, matching: find.byType(Row)).first,
      matching: find.byType(Switch),
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(AppPrefs.tapToComplete, isTrue);
    expect(await _storedTapToComplete(), '1');

    // 复原，免得影响别的测试。
    await AppPrefs.setTapToComplete(false);
  });
}

/// 从存储里读回主题风格（模拟重启后 [AppThemeStylePreference.load] 拿到的值）。
Future<String?> _storedThemeStyle() async {
  final raw = await PrefsBackend.read(AppThemeStylePreference.key);
  return raw;
}

/// 从存储里读回「点击卡片完成」。
Future<String?> _storedTapToComplete() => PrefsBackend.read('tap_to_complete');

void _noop() {}

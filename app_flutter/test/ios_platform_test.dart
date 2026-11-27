/// iOS 版的平台分岔：安卓专属的能力在 iOS 上要**消失**，而不是变成死按钮。
///
/// 这个应用要同时活在安卓和 iOS 上，但两边能做的事不一样：
///
///  * 强提醒（亮屏全屏）、十一项系统权限页、应用内下载 APK 自更新——
///    这三样在 iOS 上都没有等价物；
///  * 普通提醒、任务、清单、日历、同步、备份这些是两边都有的。
///
/// 判定统一放在 `lib/data/platform_caps.dart`，界面上按它分岔。
/// 这里守住两件事：
///
///  1. 能力表本身跟平台对得上（改错了这里，界面就跟着错）；
///  2. iOS 上那些安卓专属入口真的不画了，安卓上照旧。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/app_update.dart';
import 'package:remindsync/data/platform_caps.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/ui/reminder_picker.dart';
import 'package:remindsync/ui/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 测试环境里系统语言是 en_US，「跟随系统」会解析成英文；这里固定成简体中文，
    // 才能按中文文案找行。
    appLocale.value = AppLocale.zhHans;
  });

  group('平台能力表', () {
    test('安卓：全部能力都在', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        expect(PlatformCaps.isAndroid, isTrue);
        expect(PlatformCaps.isIOS, isFalse);
        expect(PlatformCaps.supportsStrongReminder, isTrue);
        expect(PlatformCaps.supportsPermissionsPage, isTrue);
        expect(PlatformCaps.supportsInAppUpdate, isTrue);
        expect(PlatformCaps.supportsCrossAppClipboardWatch, isTrue);
        expect(PlatformCaps.supportsHomeWidget, isTrue);
        expect(PlatformCaps.supportsFixedBackgroundPolling, isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('iOS：安卓专属的几项都不支持', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(PlatformCaps.isIOS, isTrue);
        expect(PlatformCaps.isAndroid, isFalse);
        expect(PlatformCaps.supportsStrongReminder, isFalse);
        expect(PlatformCaps.supportsPermissionsPage, isFalse);
        expect(PlatformCaps.supportsInAppUpdate, isFalse);
        expect(PlatformCaps.supportsCrossAppClipboardWatch, isFalse);
        expect(PlatformCaps.supportsHomeWidget, isFalse);
        expect(PlatformCaps.supportsFixedBackgroundPolling, isFalse);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('设置页按平台分岔', () {
    void useTallViewport(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
    }

    Widget buildSettings() => SettingsScreen(
          onOpenData: _noop,
          taskCount: 3,
          openCount: 2,
          overdueCount: 1,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
          // 安卓上进入设置页会自动查一次更新；这里注入假实现，免得测试真的
          // 往 Gitee 发请求（测试环境里 HttpClient 会被拦掉）。
          onCheckUpdate: () async =>
              const UpdateCheckResult.failed(currentVersion: '1.85.33'),
        );

    testWidgets('安卓：权限入口和检查更新都在', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      useTallViewport(tester);

      try {
        await tester.pumpWidget(
            MaterialApp(home: Scaffold(body: buildSettings())));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('权限'));
        await tester.pumpAndSettle();
        expect(find.text('权限'), findsOneWidget,
            reason: '安卓上十一项权限是真的，这一行必须留着');
        expect(find.text('通知、闹钟、后台等'), findsOneWidget);

        // 「检查更新」在默认收起的「关于」卡片里，先展开再看。
        await tester.ensureVisible(find.text('关于'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('关于'));
        await tester.pumpAndSettle();
        expect(find.text('检查更新'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('iOS：权限入口和检查更新都不画', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      useTallViewport(tester);

      try {
        await tester.pumpWidget(
            MaterialApp(home: Scaffold(body: buildSettings())));
        await tester.pumpAndSettle();

        // 十一项权限在 iOS 上一项都不成立，画出来只会让人以为功能坏了。
        expect(find.text('权限'), findsNothing);
        expect(find.text('通知、闹钟、后台等'), findsNothing);
        // 应用内下载 APK 自更新在 iOS 上不存在。
        expect(find.text('检查更新'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('提醒面板按平台分岔', () {
    Future<void> openPicker(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showReminderPicker(context, selected: const {0}),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('安卓：强提醒开关在', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await openPicker(tester);
        expect(find.text('强提醒（全屏）'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('iOS：强提醒开关不画', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await openPicker(tester);
        // iOS 上没有全屏强提醒，摆一个开关出来只会让人以为开了会亮屏。
        expect(find.text('强提醒（全屏）'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}

void _noop() {}

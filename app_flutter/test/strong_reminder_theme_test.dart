/// 强提醒页跟随深浅色：主题从哪来、锁屏独立入口怎么拿到、浅色那一套长什么样。
///
/// 用户实测的问题：切了浅色主题，锁屏强提醒页仍然是全黑——因为那一页的配色
/// 写死成一套深色，锁屏入口也从来不去读主题。这里把「读同一份偏好」和「浅色
/// 那套色值」都钉死，免得下次回滚时又退回固定深色。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/theme_preference.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/strong_reminder_main.dart';
import 'package:remindsync/ui/strong_reminder_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _pageChannel = MethodChannel('app.remindsync/strong');
const MethodChannel _reminderChannel = MethodChannel('app.remindsync/reminder');

/// 浅色那一套里允许出现的两种底色。
const Color _lightPage = Color(0xFFFFFFFF);
const Color _darkPage = Color(0xFF0B0B0A);

Map<String, dynamic> _sampleData() => <String, dynamic>{
      'taskId': 't1',
      'key': 'k1',
      'title': '整理数据',
      'body': '',
      'dueAt': DateTime(2026, 11, 6, 17, 9).millisecondsSinceEpoch,
    };

/// WCAG 相对亮度对比度：白底上的次要文字要 > 4.5:1 才看得清。
double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}

String _read(String path) => File(path).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    appLocale.value = AppLocale.zhHans;
    AppPrefs.compact = false;
  });

  /// 把锁屏入口那一页 pump 出来；两个原生通道都 mock 掉。
  Future<void> pumpLockApp(WidgetTester tester, ThemeMode mode) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_pageChannel, (call) async {
      if (call.method == 'getData') return _sampleData();
      return null;
    });
    messenger.setMockMethodCallHandler(_reminderChannel, (call) async => true);
    addTearDown(() {
      messenger.setMockMethodCallHandler(_pageChannel, null);
      messenger.setMockMethodCallHandler(_reminderChannel, null);
    });
    await tester.pumpWidget(StrongReminderLockApp(themeMode: mode));
    await tester.pumpAndSettle();
  }

  Color? pageBackground(WidgetTester tester) =>
      tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor;

  group('A · 提醒页跟随深浅色', () {
    test('两套色值：浅色是白底深字，深色保持原样', () {
      final light = StrongReminderPalette.of(Brightness.light);
      expect(light.brightness, Brightness.light);
      expect(light.background, _lightPage);
      expect(light.card, const Color(0xFFF7F7F5));
      expect(light.ink, const Color(0xFF0A0A0A));
      expect(light.secondary, const Color(0xFF5E5E5E));

      final dark = StrongReminderPalette.of(Brightness.dark);
      expect(dark.brightness, Brightness.dark);
      expect(dark.background, const Color(0xFF0B0B0A));
      expect(dark.card, const Color(0xFF151513));
      expect(dark.ink, const Color(0xFFF4F4F1));
      expect(dark.secondary, const Color(0xFFA6A6A1));
    });

    test('紧凑密度只换尺寸，不换颜色', () {
      final normal = StrongReminderPalette.of(Brightness.light);
      final dense =
          StrongReminderPalette.of(Brightness.light, dense: true);
      expect(normal.dense, isFalse);
      expect(dense.dense, isTrue);
      expect(dense.background, normal.background);
      expect(dense.ink, normal.ink);
    });

    test('浅色底上的次要文字对比度 > 4.5:1', () {
      final light = StrongReminderPalette.of(Brightness.light);
      expect(_contrast(light.secondary, light.background), greaterThan(4.5));
      expect(_contrast(light.secondary, light.card), greaterThan(4.5));
      expect(_contrast(light.ink, light.background), greaterThan(7));
    });

    testWidgets('① 浅色主题：页面底色是白的，不是 #0B0B0A', (tester) async {
      await pumpLockApp(tester, ThemeMode.light);
      expect(find.byType(StrongReminderScreen), findsOneWidget);
      expect(pageBackground(tester), _lightPage);
      expect(pageBackground(tester), isNot(_darkPage),
          reason: '用户实测「切浅色后提醒页还是全黑」就是这个底色');
    });

    testWidgets('② 深色主题：页面仍是深色', (tester) async {
      await pumpLockApp(tester, ThemeMode.dark);
      expect(pageBackground(tester), _darkPage);
    });

    testWidgets('③ 跟随系统 + 系统深色 → 深色页', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await pumpLockApp(tester, ThemeMode.system);
      expect(pageBackground(tester), _darkPage);
    });

    testWidgets('③ 跟随系统 + 系统浅色 → 浅色页', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await pumpLockApp(tester, ThemeMode.system);
      expect(pageBackground(tester), _lightPage);
    });

    testWidgets('页面文字跟着页面明暗走（浅色下是深字）', (tester) async {
      await pumpLockApp(tester, ThemeMode.light);
      final title = tester.widget<Text>(find.text('整理数据'));
      expect(title.style?.color, const Color(0xFF0A0A0A));
    });
  });

  group('B · 主题偏好是唯一口径', () {
    test('load 读的是 shared_preferences（锁屏引擎唯一能读的存储）', () async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'light'});
      expect(await ThemePreference.load(), ThemeMode.light);
      SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
      expect(await ThemePreference.load(), ThemeMode.dark);
    });

    test('shared_preferences 读不到时回落到数据库', () async {
      SharedPreferences.setMockInitialValues({});
      PrefsBackend.useDatabase(
        read: (key) async => key == ThemePreference.key ? 'light' : null,
        write: (key, value) async {},
      );
      addTearDown(() {
        PrefsBackend.useDatabase(
          read: (key) async => null,
          write: (key, value) async {},
        );
      });
      expect(await ThemePreference.load(), ThemeMode.light);
    });

    test('两条存储都没有 / 都坏了 → 跟随系统', () async {
      SharedPreferences.setMockInitialValues({});
      PrefsBackend.useDatabase(
        read: (key) async => throw StateError('database is gone'),
        write: (key, value) async => throw StateError('database is gone'),
      );
      addTearDown(() {
        PrefsBackend.useDatabase(
          read: (key) async => null,
          write: (key, value) async {},
        );
      });
      expect(await ThemePreference.load(), ThemeMode.system);
    });

    test('save 双写：同一个 key、同一个值，两条存储都有', () async {
      SharedPreferences.setMockInitialValues({});
      final database = <String, String>{};
      PrefsBackend.useDatabase(
        read: (key) async => database[key],
        write: (key, value) async => database[key] = value,
      );
      addTearDown(() {
        PrefsBackend.useDatabase(
          read: (key) async => null,
          write: (key, value) async {},
        );
      });

      await ThemePreference.save(ThemeMode.dark);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_mode'), 'dark',
          reason: '锁屏那个独立引擎只有这一份可读');
      expect(database['theme_mode'], 'dark',
          reason: '某些 ROM 上 shared_preferences 会抛，数据库是兜底');
      // 再读回来还是同一档。
      expect(await ThemePreference.load(), ThemeMode.dark);
    });

    test('紧凑密度也留一份到 shared_preferences（锁屏引擎读的正是它）', () async {
      SharedPreferences.setMockInitialValues({});
      final database = <String, String>{};
      PrefsBackend.useDatabase(
        read: (key) async => database[key],
        write: (key, value) async => database[key] = value,
      );
      addTearDown(() {
        AppPrefs.compact = false;
        PrefsBackend.useDatabase(
          read: (key) async => null,
          write: (key, value) async {},
        );
      });

      await AppPrefs.setCompact(true);
      expect(database['compact'], '1', reason: '主应用照旧走数据库');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('compact'), '1',
          reason: '锁屏入口没有数据库，只能从这里读回紧凑模式');
    });

    test('主应用启动 / 设置页 / 锁屏入口都登记到 ThemePreference 上', () {
      final mainDart = _read('lib/main.dart');
      expect(mainDart.contains('await ThemePreference.load()'), isTrue,
          reason: '启动时用同一口径读');
      expect(mainDart.contains('ThemePreference.save('), isTrue,
          reason: '改主题时用同一口径写');
      expect(mainDart.contains("prefs.setString('theme_mode'"), isFalse,
          reason: '不要再有第二套写盘逻辑，否则两边会分叉');

      final settings = _read('lib/ui/settings_screen.dart');
      expect(settings.contains('ThemePreference.save('), isTrue);
      expect(settings.contains("PrefsBackend.write('theme_mode'"), isFalse,
          reason: '设置页以前只写数据库，锁屏引擎读不到');
    });

    testWidgets('④ 锁屏入口读到的偏好就是页面用的那一档', (tester) async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'light'});
      final mode = await ThemePreference.load();
      await pumpLockApp(tester, mode);
      expect(pageBackground(tester), _lightPage,
          reason: '入口把存储里的 ThemeMode 直接交给 MaterialApp.themeMode');

      SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
      final darkMode = await ThemePreference.load();
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpLockApp(tester, darkMode);
      expect(pageBackground(tester), _darkPage);
    });

    test('锁屏入口在 runApp 之前 await，不靠 Intent extra', () {
      final entry = _read('lib/strong_reminder_main.dart');
      expect(entry.contains('await ThemePreference.load()'), isTrue);
      expect(entry.contains('themeMode: themeMode'), isTrue);
      final loadAt = entry.indexOf('await ThemePreference.load()');
      final runAppAt = entry.indexOf('runApp(');
      expect(loadAt >= 0 && loadAt < runAppAt, isTrue,
          reason: '晚一步就会先画一帧默认明暗再跳回来');
      expect(entry.contains('StrongReminderPalette.lockScreen'), isFalse);
    });
  });
}

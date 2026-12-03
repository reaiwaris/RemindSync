/// 强提醒页（锁屏独立引擎）的语言适配。
///
/// 它跑在**另一个 Flutter 引擎**里：主应用内存中的 `appLocale` 到这里是初始值
/// （简体中文）。所以这一页以前无论用户选了哪门语言都显示中文——`tr()` 没坏，
/// 是入口没把语言读进来。这里钉住两件事：
///   1. 语言一旦设成英文，页面上的文案必须是英文；
///   2. 那个独立入口必须在 `runApp` 之前调 `loadLocale()`。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/strong_reminder_main.dart';

const MethodChannel _pageChannel = MethodChannel('app.remindsync/strong');
const MethodChannel _reminderChannel = MethodChannel('app.remindsync/reminder');

Map<String, dynamic> _sampleData() => <String, dynamic>{
      'taskId': 't1',
      'key': 'k1',
      'title': 'Tidy up the data',
      'body': '',
      'dueAt': DateTime(2026, 11, 6, 17, 9).millisecondsSinceEpoch,
    };

Future<void> _pumpLockApp(WidgetTester tester) async {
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
  await tester.pumpWidget(const StrongReminderLockApp(themeMode: ThemeMode.dark));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    appLocale.value = AppLocale.zhHans;
    AppPrefs.compact = false;
  });

  tearDown(() {
    appLocale.value = AppLocale.zhHans;
  });

  group('强提醒页跟随语言', () {
    testWidgets('英文环境：页面上的固定文案是英文', (tester) async {
      appLocale.value = AppLocale.en;
      await _pumpLockApp(tester);

      // 「上滑关闭页面」在英文表里是 "Swipe up to close"。
      expect(find.text(tr('上滑关闭页面')), findsOneWidget);
      expect(find.text('上滑关闭页面'), findsNothing,
          reason: '选了英文就不该再冒出中文');
      // 自动关闭那句也要跟着走。
      expect(
        find.textContaining(tr('这一页将在 {t} 后自动关闭', args: {'t': '5:00'})
            .split('{').first),
        findsWidgets,
      );
    });

    testWidgets('中文环境：仍然是中文', (tester) async {
      appLocale.value = AppLocale.zhHans;
      await _pumpLockApp(tester);
      expect(find.text('上滑关闭页面'), findsOneWidget);
    });

    test('入口函数在 runApp 之前读语言偏好', () {
      final source = File('lib/strong_reminder_main.dart').readAsStringSync();
      final load = source.indexOf('loadLocale()');
      final runApp = source.indexOf('runApp(StrongReminderLockApp');
      expect(load, greaterThan(-1),
          reason: '独立引擎必须自己调 loadLocale()，否则页面永远是中文');
      expect(runApp, greaterThan(-1));
      expect(load, lessThan(runApp),
          reason: '语言要在 runApp 之前读好，否则第一帧还是中文');
    });

    /// 真正的坑：语言只写进了 SQLite 的 meta 表，而锁屏引擎没有数据库。
    ///
    /// 上一版只加了 `loadLocale()`、没改存取方式，所以那一页读到的还是 null，
    /// 回退到「跟随系统」——系统是中文就照样显示中文。主题一直是对的，因为它
    /// 两边各写一份。这里把「语言也必须两边都写」钉死。
    test('语言必须同时写进 shared_preferences（锁屏引擎只读得到那份）', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await setLocale(AppLocale.en);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('locale'), 'en',
          reason: '锁屏强提醒是另一个引擎，只能读 shared_preferences');

      // 再读回来也应该是英文（而不是回退到跟随系统）。
      appLocale.value = AppLocale.zhHans;
      await loadLocale();
      expect(appLocale.value, AppLocale.en);
    });

    test('数据库里有、镜像里没有时，读到之后要补一份镜像', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      PrefsBackend.useDatabase(
        read: (key) async => key == 'locale' ? 'ja' : null,
        write: (key, value) async {},
      );
      addTearDown(() => PrefsBackend.useDatabase(
            read: (key) async => null,
            write: (key, value) async {},
          ));

      await loadLocale();
      expect(appLocale.value, AppLocale.ja);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('locale'), 'ja',
          reason: '老用户的语言只在数据库里，读到时顺手补镜像，锁屏那页才读得到');
    });
  });
}

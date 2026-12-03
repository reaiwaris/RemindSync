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
  });
}

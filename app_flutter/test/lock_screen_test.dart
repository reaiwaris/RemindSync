/// 锁屏可见性：只能在原生侧验证的那条约束。
///
/// `showWhenLocked` / `turnScreenOn` 是 Activity 的属性；挂在 MainActivity 上，
/// 用户锁屏亮屏就能看到任务列表。现在只有那个独立的强提醒页带这两个属性，
/// 主界面永远只能解锁后看。
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/reminder_service.dart';

/// 取出 XML 里某个标签开始的那一段（到下一个 `>` 为止，够判断属性了）。
String _tagBlock(String xml, String name) {
  final start = xml.indexOf('android:name=".$name"');
  if (start < 0) return '';
  final open = xml.lastIndexOf('<', start);
  final close = xml.indexOf('>', start);
  return xml.substring(open, close + 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final manifest =
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

  group('C · 锁屏只给强提醒页', () {
    test('主界面没有 showWhenLocked / turnScreenOn', () {
      final main = _tagBlock(manifest, 'MainActivity');
      expect(main, isNotEmpty);
      expect(main.contains('showWhenLocked'), isFalse,
          reason: '主界面一旦带它，锁屏亮屏就能看到任务列表');
      expect(main.contains('turnScreenOn'), isFalse,
          reason: '主界面不该在锁屏上亮屏');
    });

    test('强提醒页是独立 Activity，并且带着这两个属性', () {
      final strong = _tagBlock(manifest, 'StrongReminderActivity');
      expect(strong, isNotEmpty, reason: '强提醒需要自己的页面');
      expect(strong.contains('android:exported="false"'), isTrue,
          reason: '只由应用自己拉起，不暴露给别的应用');
      expect(strong.contains('android:showWhenLocked="true"'), isTrue);
      expect(strong.contains('android:turnScreenOn="true"'), isTrue);
      expect(strong.contains('android:excludeFromRecents="true"'), isTrue);
    });

    test('强提醒走原生全屏 Intent 通知，指向提醒页而不是主界面', () {
      final alarm =
          File('android/app/src/main/kotlin/app/remindsync/remindsync/StrongAlarm.kt')
              .readAsStringSync();
      expect(alarm.contains('setFullScreenIntent'), isTrue,
          reason: '锁屏上要能全屏弹出，靠的就是它');
      expect(alarm.contains('StrongReminderActivity.intent'), isTrue,
          reason: '全屏意图必须指向轻量提醒页，而不是整个应用');
      expect(alarm.contains('CATEGORY_ALARM'), isTrue);
      expect(alarm.contains('VISIBILITY_PUBLIC'), isTrue);
      expect(alarm.contains('IMPORTANCE_MAX'), isTrue);
      expect(alarm.contains('setBypassDnd'), isTrue,
          reason: '有勿扰访问权时，强提醒应该和系统闹钟一样穿透勿扰');

      final page = File(
              'android/app/src/main/kotlin/app/remindsync/remindsync/StrongReminderActivity.kt')
          .readAsStringSync();
      expect(page.contains('setShowWhenLocked(true)'), isTrue);
      expect(page.contains('appendAction'), isTrue,
          reason: '「完成 / 稍后」要能交给 Dart 侧执行');
    });

    test('Flutter 的强提醒通知不再设 fullScreenIntent（那会把整个应用拉起来）',
        () {
      final source = File('lib/data/reminder_service.dart').readAsStringSync();
      expect(source.contains('fullScreenIntent: false, // 强提醒走原生闹钟'), isTrue);
      expect(source.contains('fullScreenIntent: false,'), isTrue);
      expect(source.contains('fullScreenIntent: true,'), isFalse,
          reason: '插件生成的全屏意图指向 MainActivity，会把整个应用盖到锁屏上');
    });

    test('锁屏提醒页按下的「完成 / 稍后」能被 Dart 侧取走', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('app.remindsync/reminder');
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'popStrongActions') {
          return '[{"taskId":"a","action":"done"},'
              '{"taskId":"b","action":"snooze","minutes":5}]';
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
      });

      final actions = await ReminderService.popStrongActions();
      expect(actions, hasLength(2));
      expect(actions.first.isDone, isTrue);
      expect(actions.last.isSnooze, isTrue);
      expect(actions.last.minutes, 5);
    });
  });
}

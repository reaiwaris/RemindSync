/// 锁屏可见性与锁屏提醒页：只能在原生侧 / 入口文件层面验证的那几条约束。
///
/// `showWhenLocked` / `turnScreenOn` 是 Activity 的属性；挂在 MainActivity 上，
/// 用户锁屏亮屏就能看到任务列表。现在只有独立的 `StrongReminderFlutterActivity`
/// 带这两个属性，它用单独的 Dart entrypoint 渲染应用原本那个提醒页。
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/reminder_service.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/strong_reminder_main.dart';
import 'package:remindsync/ui/strong_reminder_screen.dart';

/// 取出 XML 里某个标签开始的那一段（到下一个 `>` 为止，够判断属性了）。
String _tagBlock(String xml, String name) {
  final start = xml.indexOf('android:name=".$name"');
  if (start < 0) return '';
  final open = xml.lastIndexOf('<', start);
  final close = xml.indexOf('>', start);
  return xml.substring(open, close + 1);
}

String _read(String path) => File(path).readAsStringSync();

const _manifestPath = 'android/app/src/main/AndroidManifest.xml';
const _activityPath =
    'android/app/src/main/kotlin/app/remindsync/remindsync/StrongReminderFlutterActivity.kt';
const _alarmPath =
    'android/app/src/main/kotlin/app/remindsync/remindsync/StrongAlarm.kt';
const _actionsPath =
    'android/app/src/main/kotlin/app/remindsync/remindsync/StrongActions.kt';
const _mainKtPath =
    'android/app/src/main/kotlin/app/remindsync/remindsync/MainActivity.kt';
const _entryPath = 'lib/strong_reminder_main.dart';
const _screenPath = 'lib/ui/strong_reminder_screen.dart';

const _pageChannel = MethodChannel('app.remindsync/strong');
const _reminderChannel = MethodChannel('app.remindsync/reminder');

Map<String, dynamic> _sampleData() => <String, dynamic>{
      'taskId': 't1',
      'key': 'k1',
      'title': '整理数据',
      'body': '',
      'dueAt': DateTime(2026, 11, 6, 17, 9).millisecondsSinceEpoch,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    appLocale.value = AppLocale.zhHans;
  });

  group('C · 锁屏只给强提醒页', () {
    test('主界面没有 showWhenLocked / turnScreenOn', () {
      final main = _tagBlock(_read(_manifestPath), 'MainActivity');
      expect(main, isNotEmpty);
      expect(main.contains('showWhenLocked'), isFalse,
          reason: '主界面一旦带它，锁屏亮屏就能看到任务列表');
      expect(main.contains('turnScreenOn'), isFalse,
          reason: '主界面不该在锁屏上亮屏');
    });

    test('强提醒页是独立 Activity，并且只在这一页上锁屏可见 + 亮屏', () {
      final strong =
          _tagBlock(_read(_manifestPath), 'StrongReminderFlutterActivity');
      expect(strong, isNotEmpty, reason: '强提醒需要自己的页面');
      expect(strong.contains('android:exported="false"'), isTrue,
          reason: '只由应用自己拉起，不暴露给别的应用');
      expect(strong.contains('android:showWhenLocked="true"'), isTrue);
      expect(strong.contains('android:turnScreenOn="true"'), isTrue);
      expect(strong.contains('android:excludeFromRecents="true"'), isTrue);
      expect(strong.contains('android:taskAffinity=""'), isTrue,
          reason: '放在独立任务里，关掉后不会停在主界面上');
    });

    test('强提醒走原生全屏 Intent 通知，指向提醒页而不是主界面', () {
      final alarm = _read(_alarmPath);
      expect(alarm.contains('setFullScreenIntent'), isTrue,
          reason: '锁屏上要能全屏弹出，靠的就是它');
      expect(alarm.contains('StrongReminderFlutterActivity.intent'), isTrue,
          reason: '全屏意图必须指向独立提醒页，而不是整个应用');
      expect(alarm.contains('CATEGORY_ALARM'), isTrue);
      expect(alarm.contains('VISIBILITY_PUBLIC'), isTrue);
      expect(alarm.contains('IMPORTANCE_MAX'), isTrue);
      expect(alarm.contains('setBypassDnd'), isTrue,
          reason: '有勿扰访问权时，强提醒应该和系统闹钟一样穿透勿扰');
      expect(alarm.contains('EXTRA_DUE_AT'), isTrue,
          reason: '提醒页要显示任务时间，而不是提前量那一刻');
    });

    test('Flutter 的强提醒通知不再设 fullScreenIntent（那会把整个应用拉起来）',
        () {
      final source = _read('lib/data/reminder_service.dart');
      expect(source.contains('fullScreenIntent: false, // 强提醒走原生闹钟'), isTrue);
      expect(source.contains('fullScreenIntent: false,'), isTrue);
      expect(source.contains('fullScreenIntent: true,'), isFalse,
          reason: '插件生成的全屏意图指向 MainActivity，会把整个应用盖到锁屏上');
    });

    test('锁屏提醒页按下的「完成 / 稍后」能被 Dart 侧取走', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_reminderChannel, (call) async {
        if (call.method == 'popStrongActions') {
          return '[{"taskId":"a","action":"done"},'
              '{"taskId":"b","action":"snooze","minutes":5}]';
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(_reminderChannel, null);
      });

      final actions = await ReminderService.popStrongActions();
      expect(actions, hasLength(2));
      expect(actions.first.isDone, isTrue);
      expect(actions.last.isSnooze, isTrue);
      expect(actions.last.minutes, 5);
    });
  });

  group('D · 锁屏页复用应用原本的 Flutter 提醒页', () {
    test('入口在 root library（main.dart）里，只渲染提醒页，不碰主界面 / 任务库', () {
      // 引擎是按 **root library**（编译入口 main.dart）去找入口函数名的。
      // 入口放错文件时：analyze / test / build 全绿，真机锁屏页却是一片黑——
      // 所以这里把「名字、位置、可达性」三件事一起钉死。
      final mainDart = _read('lib/main.dart');
      expect(mainDart.contains("@pragma('vm:entry-point')"), isTrue,
          reason: 'release 的 AOT 会裁掉没有静态调用者的入口');
      expect(mainDart.contains('void strongReminderMain()'), isTrue,
          reason: '入口函数必须写在 main.dart 这个 root library 里');
      expect(
        mainDart.contains('strongReminderMain() => runStrongReminderApp()'),
        isTrue,
        reason: 'main.dart 里只留名字，实现转调 strong_reminder_main.dart',
      );
      expect(mainDart.contains("import 'strong_reminder_main.dart'"), isTrue,
          reason: 'kernel / AOT 只编译从 main.dart 可达的文件');

      // 原生侧 executeDartEntrypoint 用的名字必须和 Dart 侧符号逐字一致。
      final activity = _read(_activityPath);
      final nativeEntry =
          RegExp(r'DART_ENTRYPOINT = "([^"]+)"').firstMatch(activity)?.group(1);
      expect(nativeEntry, 'strongReminderMain');
      expect(mainDart.contains('void $nativeEntry()'), isTrue,
          reason: '原生要的入口名在 main.dart 里找不到，真机就是黑屏');

      final entry = _read(_entryPath);
      expect(entry.contains('void runStrongReminderApp()'), isTrue);
      expect(entry.contains('ui/strong_reminder_screen.dart'), isTrue,
          reason: '锁屏页必须复用应用原本那一页');
      expect(entry.contains('home_shell.dart'), isFalse,
          reason: '主界面一旦被 import，就有把任务列表带上锁屏的风险');
      expect(entry.contains('task_store.dart'), isFalse,
          reason: '锁屏页不打开任务数据库');
      expect(entry.contains("import 'main.dart'"), isFalse,
          reason: '锁屏页不该从 main() 启动');
    });

    test('原生 Activity 指定这个 entrypoint，并保留锁屏 / 亮屏属性', () {
      final activity = _read(_activityPath);
      expect(
          activity.contains('override fun getDartEntrypointFunctionName()'),
          isTrue);
      expect(activity.contains('DART_ENTRYPOINT = "strongReminderMain"'), isTrue);
      expect(activity.contains('setShowWhenLocked(true)'), isTrue);
      expect(activity.contains('setTurnScreenOn(true)'), isTrue);
      expect(
        activity.contains('FLAG_SHOW_WHEN_LOCKED') &&
            activity.contains('FLAG_TURN_SCREEN_ON'),
        isTrue,
        reason: 'Android 8.1 以下要靠 window flag',
      );
    });

    test('上一版用原生 View 拼的提醒页已经删除', () {
      expect(
        File(
          'android/app/src/main/kotlin/app/remindsync/remindsync/StrongReminderActivity.kt',
        ).existsSync(),
        isFalse,
        reason: '视觉不一致的根因就是它；现在统一走 Flutter 提醒页',
      );
    });

    test('提醒页有上滑关闭与右滑完成两套手势', () {
      final screen = _read(_screenPath);
      expect(screen.contains('onVerticalDragEnd'), isTrue, reason: '上滑关闭');
      expect(screen.contains('onHorizontalDragEnd'), isTrue, reason: '右滑完成');
      expect(screen.contains('completeFraction = 0.30'), isTrue,
          reason: '右滑阈值固定成屏幕宽度的 30%');
      expect(screen.contains('closeFraction = 0.30'), isTrue,
          reason: '上滑阈值同样是 30%：60% 那版用户根本划不到');
      expect(screen.contains('flingVelocity'), isTrue,
          reason: '短促一甩也要能关，不能只认长距离拖动');
      expect(screen.contains('widget.onComplete()'), isTrue,
          reason: '右滑过阈值要真的标记完成');
      expect(screen.contains("invokeMethod<void>('leaveApp')"), isTrue,
          reason: '上滑只关闭页面，不记录完成');
    });

    test('锁屏页用应用深色主题的色值与圆角', () {
      final screen = _read(_screenPath);
      // 锁屏那一套固定 token：和主应用的深色页保持一致。
      expect(screen.contains('Color(0xFF0B0B0A)'), isTrue, reason: '页面底色');
      expect(screen.contains('Color(0xFF151513)'), isTrue, reason: '卡片底色');
      expect(screen.contains('Color(0xFFF4F4F1)'), isTrue, reason: '正文');
      expect(screen.contains('Color(0xFFA6A6A1)'), isTrue, reason: '次要文字');
      expect(screen.contains('radius: 28'), isTrue, reason: '卡片圆角拉满 28dp');
      expect(screen.contains('static const StrongReminderPalette lockScreen'),
          isTrue, reason: '锁屏页必须显式选锁屏那一套配色');

      final entry = _read(_entryPath);
      expect(entry.contains('StrongReminderPalette.lockScreen'), isTrue,
          reason: '独立入口要把锁屏配色传给同一页');
    });

    test('完成 / 稍后写进 strong_actions.json 队列，关闭不写', () {
      final activity = _read(_activityPath);
      expect(
          activity.contains('PAGE_CHANNEL = "app.remindsync/strong"'), isTrue);
      expect(activity.contains('recordAction(StrongActions.ACTION_DONE)'),
          isTrue);
      expect(
          activity.contains('recordAction(StrongActions.ACTION_SNOOZE'), isTrue);
      // 关闭（上滑 / 返回）只 finish，不经过 recordAction。
      expect(activity.contains('"leaveApp" ->'), isTrue);
      expect(activity.contains('"dismiss" ->'), isTrue);

      final actions = _read(_actionsPath);
      expect(actions.contains('ACTION_FILE = "strong_actions.json"'), isTrue);
      expect(actions.contains('fun popActions('), isTrue);
      expect(actions.contains('put("action", action)'), isTrue);
      expect(actions.contains('put("minutes", minutes)'), isTrue);

      final mainKt = _read(_mainKtPath);
      expect(mainKt.contains('StrongActions.popActions(applicationContext)'),
          isTrue,
          reason: '主界面回到前台时要把队列取走执行');
    });

    testWidgets('锁屏打开的是应用那一页：标题、时间、手势提示都在', (tester) async {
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

      await tester.pumpWidget(const StrongReminderLockApp());
      await tester.pumpAndSettle();

      expect(find.text('整理数据'), findsOneWidget);
      expect(find.text('17:09'), findsOneWidget);
      expect(find.byType(StrongReminderScreen), findsOneWidget);
      expect(find.text('上滑关闭页面'), findsOneWidget,
          reason: '上滑关闭的手势提示');
      expect(find.text('滑动标记已完成'), findsOneWidget,
          reason: '右滑完成的手势提示');
    });

    testWidgets('右滑过阈值会调用完成动作', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(_pageChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'getData') return _sampleData();
        return null;
      });
      messenger.setMockMethodCallHandler(_reminderChannel, (call) async => true);
      addTearDown(() {
        messenger.setMockMethodCallHandler(_pageChannel, null);
        messenger.setMockMethodCallHandler(_reminderChannel, null);
      });

      await tester.pumpWidget(const StrongReminderLockApp());
      await tester.pumpAndSettle();

      // 800 宽的测试画布：向右滑 400 > 30%，应触发完成。
      await tester.drag(
        find.byType(StrongReminderScreen),
        const Offset(400, 0),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(calls, contains('complete'));
    });

    testWidgets('上滑只关闭，不记录完成', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(_pageChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'getData') return _sampleData();
        return null;
      });
      messenger.setMockMethodCallHandler(_reminderChannel, (call) async {
        calls.add(call.method);
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(_pageChannel, null);
        messenger.setMockMethodCallHandler(_reminderChannel, null);
      });

      await tester.pumpWidget(const StrongReminderLockApp());
      await tester.pumpAndSettle();

      // 600 高的测试画布：上滑 500 > 30%，远远过阈值。
      await tester.drag(
        find.byType(StrongReminderScreen),
        const Offset(0, -500),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(calls, isNot(contains('complete')));
      expect(calls, contains('leaveApp'));
    });
  });
}

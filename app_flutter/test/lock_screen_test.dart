/// 锁屏可见性与锁屏提醒页：只能在原生侧 / 入口文件层面验证的那几条约束。
///
/// `showWhenLocked` / `turnScreenOn` 是 Activity 的属性；挂在 MainActivity 上，
/// 用户锁屏亮屏就能看到任务列表。现在只有独立的 `StrongReminderFlutterActivity`
/// 带这两个属性，它用单独的 Dart entrypoint 渲染应用原本那个提醒页。
library;

import 'dart:io';

import 'package:flutter/material.dart';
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

/// 取出某个函数从签名到配对右花括号的那一段（按花括号计数，够读 Kotlin 了）。
String _functionBlock(String source, String signature) {
  final start = source.indexOf(signature);
  if (start < 0) return '';
  final open = source.indexOf('{', start);
  if (open < 0) return '';
  var depth = 0;
  for (var index = open; index < source.length; index++) {
    final char = source[index];
    if (char == '{') depth += 1;
    if (char == '}') {
      depth -= 1;
      if (depth == 0) return source.substring(start, index + 1);
    }
  }
  return source.substring(start);
}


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
      expect(entry.contains('Future<void> runStrongReminderApp()'), isTrue);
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

    test('提醒页跟着主题明暗取色，没有「锁屏专用固定深色」', () {
      final screen = _read(_screenPath);
      // 两个入口（应用内 / 锁屏独立引擎）都按 Theme 的 brightness 取一套。
      expect(screen.contains('StrongReminderPalette.of('), isTrue);
      expect(screen.contains('Theme.of(context).brightness'), isTrue,
          reason: '页面必须读当前主题，而不是写死一档');
      expect(screen.contains('dense: AppPrefs.compact'), isTrue,
          reason: '紧凑密度也要带上，锁屏页不能和主应用长得不一样');
      expect(screen.contains('static const StrongReminderPalette'), isFalse,
          reason: '上一版写死的锁屏深色，就是「切了浅色提醒页还是全黑」的根因');

      // 浅色一套：白底、浅灰卡片、近黑正文、6.5:1 的次要文字。
      expect(screen.contains('Color(0xFFFFFFFF)'), isTrue, reason: '浅色页面底色');
      expect(screen.contains('Color(0xFFF7F7F5)'), isTrue, reason: '浅色卡片');
      expect(screen.contains('Color(0xFF0A0A0A)'), isTrue, reason: '浅色正文');
      expect(screen.contains('Color(0xFF5E5E5E)'), isTrue, reason: '浅色次要文字');

      // 深色那一套保持原样。
      expect(screen.contains('Color(0xFF0B0B0A)'), isTrue, reason: '深色页面底色');
      expect(screen.contains('Color(0xFF151513)'), isTrue, reason: '深色卡片');
      expect(screen.contains('Color(0xFFF4F4F1)'), isTrue, reason: '深色正文');
      expect(screen.contains('Color(0xFFA6A6A1)'), isTrue, reason: '深色次要文字');

      final entry = _read(_entryPath);
      expect(entry.contains('await ThemePreference.load()'), isTrue,
          reason: '锁屏引擎只能从存储里读主题，必须在 runApp 之前读');
      expect(entry.contains('themeMode: themeMode'), isTrue,
          reason: '读到的那一档要交给根 Widget 的 MaterialApp');
    });

    test('原生首帧窗口底色读同一份偏好（flutter.theme_mode）', () {
      final activity = _read(_activityPath);
      expect(activity.contains('"FlutterSharedPreferences"'), isTrue);
      expect(activity.contains('"flutter.theme_mode"'), isTrue,
          reason: 'shared_preferences 插件的 key 前缀');
      expect(activity.contains('applyWindowBackground()'), isTrue);
      expect(activity.contains('#FFFFFF'), isTrue, reason: '浅色主题下首帧不能先闪黑');
      expect(activity.contains('UI_MODE_NIGHT_MASK'), isTrue,
          reason: '「跟随系统」时按系统深色开关');
    });

    test('完成走队列，关闭不写', () {
      final activity = _read(_activityPath);
      expect(
          activity.contains('PAGE_CHANNEL = "app.remindsync/strong"'), isTrue);
      expect(activity.contains('recordAction(StrongActions.ACTION_DONE)'),
          isTrue);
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

    test('「稍后」立刻在原生侧重排闹钟：now + 分钟数，不等 Dart 队列', () {
      final activity = _read(_activityPath);
      final body = _functionBlock(activity, 'private fun snooze(');
      expect(body, isNotEmpty, reason: '稍后要有一个原生函数负责重排');
      expect(body.contains('StrongAlarm.schedule('), isTrue,
          reason: '根因：以前只 StrongActions.append 入队，等主应用下次启动才重排；'
              '锁屏场景用户不会打开应用，于是 5 分钟后什么都不发生');
      expect(
        body.contains('System.currentTimeMillis() + minutesSafe * 60_000L'),
        isTrue,
        reason: '下一次提醒必须是 now + 分钟数',
      );
      expect(body.contains('StrongActions.snoozeKey(taskId)'), isTrue,
          reason: 'key 要和 Dart 侧 cancelStrongAlarm 的 snooze: 前缀一致');
      expect(body.contains('dueAtMillis = at'), isTrue,
          reason: '重排出来的那一页要显示新的提醒时刻');
      // 返回 true 才代表真的排上了：Dart 侧据此显示「已稍后」。
      expect(activity.contains('result.success(snooze(minutes))'), isTrue);
      expect(activity.contains('"snooze" ->'), isTrue);
    });

    test('稍后分钟数可配置，默认 5', () {
      final screen = _read(_screenPath);
      expect(screen.contains('defaultSnoozeMinutes = 5'), isTrue);
      expect(screen.contains('this.snoozeMinutes = defaultSnoozeMinutes'), isTrue);
      expect(screen.contains('widget.snoozeMinutes'), isTrue);

      final actions = _read(_actionsPath);
      expect(actions.contains('DEFAULT_SNOOZE_MINUTES = 5'), isTrue);
      expect(actions.contains('fun snoozeKey('), isTrue);

      final activity = _read(_activityPath);
      expect(activity.contains('StrongActions.DEFAULT_SNOOZE_MINUTES'), isTrue,
          reason: '页面没带分钟数时原生用同一个默认值');
      expect(activity.contains('coerceIn(1, 24 * 60)'), isTrue);
    });

    test('稍后动作带 rescheduled 标记，Dart 侧不会再排一遍', () {
      final actions = _read(_actionsPath);
      expect(actions.contains('put("rescheduled", rescheduled)'), isTrue);
      expect(actions.contains('rescheduled: Boolean = false'), isTrue);

      final dart = _read('lib/data/reminder_service.dart');
      expect(dart.contains('rescheduled: item[\'rescheduled\'] == true'), isTrue);

      final shell = _read('lib/ui/home_shell.dart');
      expect(shell.contains('if (!action.rescheduled)'), isTrue,
          reason: '已经原生重排过的不要再排一次，否则「稍后」会被推后两遍');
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

    testWidgets('点「稍后 5 分钟」：通知原生重排、显示已稍后、然后关闭页面',
        (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final snoozes = <MethodCall>[];
      final reminderCalls = <String>[];
      messenger.setMockMethodCallHandler(_pageChannel, (call) async {
        if (call.method == 'getData') return _sampleData();
        if (call.method == 'snooze') {
          snoozes.add(call);
          // 原生排上闹钟才会回 true。
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(_reminderChannel, (call) async {
        reminderCalls.add(call.method);
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(_pageChannel, null);
        messenger.setMockMethodCallHandler(_reminderChannel, null);
      });

      await tester.pumpWidget(const StrongReminderLockApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('strong-reminder-snooze')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      // 1) 动作到了原生：分钟数是 5（页面默认值）。原生侧拿它排 now+5min。
      expect(snoozes, hasLength(1));
      expect(snoozes.single.method, 'snooze');
      expect((snoozes.single.arguments as Map)['minutes'], 5);

      // 2) 页面上看得见「已稍后 5 分钟」，而不是点了没反应。
      expect(find.text('已稍后 5 分钟'), findsOneWidget);

      // 3) 提示停留一会儿后自动关闭：锁屏页的关闭就是通知原生 leaveApp。
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 300));
      expect(reminderCalls, contains('leaveApp'));
    });

    testWidgets('原生没排上时留在页面上，不谎报「已稍后」', (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final reminderCalls = <String>[];
      messenger.setMockMethodCallHandler(_pageChannel, (call) async {
        if (call.method == 'getData') return _sampleData();
        if (call.method == 'snooze') return false;
        return null;
      });
      messenger.setMockMethodCallHandler(_reminderChannel, (call) async {
        reminderCalls.add(call.method);
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(_pageChannel, null);
        messenger.setMockMethodCallHandler(_reminderChannel, null);
      });

      await tester.pumpWidget(const StrongReminderLockApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('strong-reminder-snooze')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      expect(find.text('已稍后 5 分钟'), findsNothing);
      expect(find.text('没能安排稍后提醒，请再试一次'), findsOneWidget);
      expect(reminderCalls, isNot(contains('leaveApp')),
          reason: '没排上就留在页面上，用户还能再点一次或直接完成');
    });
  });

  group('E · 震动、通知与优先级颜色', () {
    const vibrationPath =
        'android/app/src/main/kotlin/app/remindsync/remindsync/StrongVibration.kt';

    test('强震动按用户选的那一档播：节奏由 Dart 给，原生只照着播', () {
      final source = _read(vibrationPath);
      expect(source, isNotEmpty, reason: '震动的节奏单独放一个文件里');

      // 节奏现在由 Dart 侧定义并传过来（见 lib/data/strong_vibration.dart），
      // 原生不再自己写一份：原生再写一份，改了一处另一处就悄悄走偏。
      expect(source.contains('fun stepsFrom('), isTrue,
          reason: '原生要能解析 Dart 传来的节奏');
      expect(source.contains('createWaveform(step.timings, step.amplitudes'),
          isTrue);
      // 兜底那一份还在（用户还没在外观里选过时用它），而且必须是多段的。
      expect(source.contains('private val DEFAULT_STEPS = listOf('), isTrue,
          reason: '要有多段节奏轮流上，而不是一段固定波形');
      expect(RegExp(r'Step\(').allMatches(source).length >= 3, isTrue,
          reason: '至少三段');
      // 力度也要起伏（Android 8+ 的 amplitudes）。
      expect(source.contains('amplitudes = intArrayOf('), isTrue,
          reason: '光换疏密不够，力度也得有强有弱');
      // 循环播放，直到用户处理掉。
      expect(source.contains('handler.postDelayed'), isTrue);
      expect(source.contains('fun stop('), isTrue);
    });

    test('两个 Activity 用的是同一段强震动', () {
      for (final path in [
        _mainKtPath,
        _activityPath,
      ]) {
        final source = _read(path);
        expect(source.contains('StrongVibration.start('), isTrue,
            reason: '$path 要用同一段节奏');
        expect(source.contains('StrongVibration.stop('), isTrue);
        // 旧的那段单频率长震不许再出现。
        expect(source.contains('longArrayOf(0, 1200, 400, 900'), isFalse,
            reason: '$path 里还留着旧节奏');
      }
    });

    test('通知栏的震动也跟着换（新渠道 + 有起伏的节奏）', () {
      final alarm = _read(_alarmPath);
      expect(alarm.contains('reminders_strong_lock_v2'), isTrue,
          reason: '渠道属性建好就不能改，换节奏只能另开一条渠道');
      expect(alarm.contains('deleteNotificationChannel(OLD_CHANNEL_ID)'), isTrue,
          reason: '旧渠道要删掉，免得系统设置里出现两个相近的名字');
      // 渠道的震动图案跟着用户在「外观」里选的「震动节奏」走：图案是 Dart 侧
      // 算好写进 shared_preferences 的，原生照着读。
      expect(alarm.contains('vibrationPattern = pattern'), isTrue);
      expect(alarm.contains('channelVibrationPattern(context)'), isTrue,
          reason: '图案要从 Dart 写的那一串读');
      expect(alarm.contains('strong_vibration_channel_pattern'), isTrue,
          reason: '和 Dart 侧用同一个 key，不然原生读到的永远是兜底值');
      // 兜底那一份还在，而且和 Dart 的默认档一致：短促三连 + 两下 + 一记长震。
      expect(
        alarm.contains(
          '0, 70, 80, 70, 80, 70, 260, 220, 120, 120, 240, 520, 420'),
        isTrue,
        reason: '通知的震动也要换：短促三连 + 两下 + 一记长震',
      );
    });

    test('点通知只把应用打开，不再顺手弹一次强提醒页', () {
      final alarm = _read(_alarmPath);
      // 打开应用的那个 Intent 不带任务 id：带了，Dart 侧就会再弹一次全屏页。
      final open = _functionBlock(alarm, 'internal fun notifyStrong(');
      expect(open, isNotEmpty);
      final openApp = _functionBlock(open, 'val openApp = Intent(');
      expect(openApp, isNotEmpty, reason: '通知的点击目标是打开应用');
      expect(openApp.contains('EXTRA_TASK_ID'), isFalse,
          reason: '带了任务 id，用户点完通知应用里就会又冒出强提醒页');
      expect(openApp.contains('MainActivity::class.java'), isTrue);
    });

    test('优先级和它的颜色一路带到提醒页', () {
      final service = _read('lib/data/reminder_service.dart');
      expect(service.contains("'priority': priority"), isTrue,
          reason: '排闹钟时就把优先级交过去');
      expect(service.contains("'priorityColor': priorityColor"), isTrue);

      final alarm = _read(_alarmPath);
      expect(alarm.contains('EXTRA_PRIORITY'), isTrue);
      expect(alarm.contains('EXTRA_PRIORITY_COLOR'), isTrue);
      expect(alarm.contains('setColor(color)'), isTrue,
          reason: '通知本体的图标也要染上优先级颜色');

      final activity = _read(_activityPath);
      expect(activity.contains('"priority" to'), isTrue,
          reason: '提醒页要拿到优先级');
      expect(activity.contains('"priorityColor" to'), isTrue);

      final entry = _read(_entryPath);
      expect(entry.contains('_priorityOf(data['), isTrue);
      expect(entry.contains('_colorOf(data['), isTrue);
    });

    testWidgets('锁屏提醒页标题上面那条线是优先级颜色，不再一律是灰的',
        (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_pageChannel, (call) async {
        if (call.method == 'getData') {
          return <String, dynamic>{
            ..._sampleData(),
            'priority': 'high',
            'priorityColor': '#E5484D',
          };
        }
        return null;
      });
      messenger.setMockMethodCallHandler(_reminderChannel, (call) async => true);
      addTearDown(() {
        messenger.setMockMethodCallHandler(_pageChannel, null);
        messenger.setMockMethodCallHandler(_reminderChannel, null);
      });

      await tester.pumpWidget(const StrongReminderLockApp());
      await tester.pumpAndSettle();

      final bar = tester.widget<Container>(
        find.byKey(const ValueKey('strong-reminder-priority-bar')),
      );
      final color = (bar.decoration! as BoxDecoration).color;
      expect(color, const Color(0xFFE5484D),
          reason: '高优先级的色条应该是红的，不是灰的');
    });
  });
}

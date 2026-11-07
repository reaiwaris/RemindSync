/// 桌面图标角标：数字 = 今日逾期数；0 也写 0；开关关掉写 0。
///
/// 这一组还守住一条用户明确要求过的底线：**角标的任何路径都不发通知**。
/// Flutter 测试跑不到 Kotlin，所以对原生源码做断言（项目里
/// `lock_screen_test.dart` / `schema_test.dart` 也是这么守原生约定的）：
/// `TaskBadge.kt` 里不能出现 notify / NotificationCompat / setNumber /
/// setTimeoutAfter，只能调 `ShortcutBadgerCompat.setBadge`。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/task_badge.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/data_screen.dart';

/// 原生侧两个文件（相对仓库里的 app_flutter 目录）。
const String _badgeKt =
    'android/app/src/main/kotlin/app/remindsync/remindsync/TaskBadge.kt';
const String _activityKt =
    'android/app/src/main/kotlin/app/remindsync/remindsync/MainActivity.kt';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppPrefs.badgeOverdue = true;
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(TaskBadge.channel, (call) async {
      calls.add(call);
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(TaskBadge.channel, null);
    AppPrefs.badgeOverdue = true;
  });

  TaskItem task(
    String id, {
    Duration? dueIn,
    bool done = false,
    bool deleted = false,
  }) {
    final now = DateTime.now();
    return TaskItem(
      id: id,
      title: '任务 $id',
      dueAt: dueIn == null ? null : now.add(dueIn),
      done: done,
      deletedAt: deleted ? now : null,
    );
  }

  List<TaskItem> sample() => [
        // 两条逾期：一小时前、两天前。
        task('a', dueIn: const Duration(hours: -1)),
        task('b', dueIn: const Duration(days: -2)),
        // 还没到点、已完成、没有时间、已经删除：都不算。
        task('c', dueIn: const Duration(hours: 4)),
        task('d', dueIn: const Duration(days: -1), done: true),
        task('e'),
        task('f', dueIn: const Duration(days: -1), deleted: true),
      ];

  test('角标数 = 今日逾期数（不算未到点 / 已完成 / 已删除 / 无时间）', () {
    expect(TaskBadge.countOverdue(sample()), 2);
    expect(TaskBadge.countOverdue(const []), 0);
  });

  test('有逾期：只发一条 set，参数是数字', () async {
    await TaskBadge.apply(sample());

    expect(calls, hasLength(1));
    expect(calls.single.method, 'set');
    expect(calls.single.arguments, 2);
  });

  test('没有逾期：0 也写 0（不能不发，否则旧数字会留在图标上）', () async {
    await TaskBadge.apply([
      task('x', dueIn: const Duration(hours: 3)),
      task('y', dueIn: const Duration(days: -1), done: true),
    ]);

    expect(calls, hasLength(1));
    expect(calls.single.method, 'set');
    expect(calls.single.arguments, 0,
        reason: 'count = 0 时也要写 0，把上一次的角标清掉');
  });

  test('角标路径不发任何通知：Dart 侧只会调 set', () async {
    await TaskBadge.apply(sample());
    await TaskBadge.apply(const []);

    expect(calls, isNotEmpty);
    expect(
      calls.every((call) => call.method == 'set'),
      isTrue,
      reason: '角标通道只允许 set；出现 notify/clear 之类就说明又发了通知：'
          '${calls.map((call) => call.method).toList()}',
    );
  });

  test('开关关掉：也写 0', () async {
    await TaskBadge.setEnabled(false, sample());

    expect(AppPrefs.badgeOverdue, isFalse);
    expect(calls.last.method, 'set');
    expect(calls.last.arguments, 0);
  });

  test('通道不存在时静默失败，不抛异常', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(TaskBadge.channel, null);
    await expectLater(TaskBadge.apply(sample()), completes);
  });

  group('原生侧源码：只写启动器角标', () {
    late String badgeSource;
    late String activitySource;

    setUpAll(() {
      badgeSource = _stripComments(File(_badgeKt).readAsStringSync());
      activitySource = _stripComments(File(_activityKt).readAsStringSync());
    });

    test('没有任何发通知的路径（断言无 notify）', () {
      for (final forbidden in <String>[
        'notify(',
        'NotificationCompat',
        'NotificationManagerCompat',
        'setNumber(',
        'setTimeoutAfter(',
        'import android.app.NotificationChannel',
        'new NotificationChannel(',
        'createNotificationChannel(',
      ]) {
        expect(
          badgeSource.contains(forbidden),
          isFalse,
          reason: 'TaskBadge.kt 里不该再出现「$forbidden」：角标不能靠通知显示',
        );
      }
    });

    test('只调 ShortcutBadgerCompat 写启动器角标，失败只记日志', () {
      expect(badgeSource.contains('ShortcutBadgerCompat.setBadge(context, value)'),
          isTrue);
      expect(badgeSource.contains('Log.d(TAG,'), isTrue,
          reason: '写失败要留一行日志，而不是悄悄吞掉或改发通知');
    });

    test('0 也写 0：update 不把 0 当成「什么都不做」', () {
      expect(badgeSource.contains('count.coerceAtLeast(0)'), isTrue);
      expect(badgeSource.contains('ShortcutBadgerCompat.setBadge(context, value)'),
          isTrue);
    });

    test('旧版本的 badge_only 通知在启动时被 cancel、渠道被删掉', () {
      // cleanupLegacy 里两步都要有。
      expect(badgeSource.contains('cancel(LEGACY_NOTIFICATION_ID)'), isTrue,
          reason: '旧版本挂出的通知必须被 cancel');
      expect(
        badgeSource.contains('deleteNotificationChannel(LEGACY_CHANNEL_ID)'),
        isTrue,
        reason: '旧版本的 badge_only 渠道要从通知设置里删掉',
      );

      // 而且是「启动时」调：MainActivity.onCreate 里调一次 cleanupLegacy。
      final onCreateAt = activitySource.indexOf('override fun onCreate');
      final onDestroyAt = activitySource.indexOf('override fun onDestroy');
      expect(onCreateAt, greaterThan(0), reason: '找不到 MainActivity.onCreate');
      expect(onDestroyAt, greaterThan(onCreateAt),
          reason: '找不到 MainActivity.onDestroy');
      final onCreate = activitySource.substring(onCreateAt, onDestroyAt);
      expect(onCreate.contains('TaskBadge.cleanupLegacy(applicationContext)'),
          isTrue,
          reason: '启动时要清理旧版本残留，不能等用户打开设置页');
    });
  });

  testWidgets('「我的数据」页的开关能关掉角标', (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: DataScreen(tasks: [
        task('a', dueIn: const Duration(hours: -1)),
      ]),
    ));
    await tester.pumpAndSettle();

    final label = find.text('桌面角标显示逾期数');
    await tester.ensureVisible(label);
    await tester.pumpAndSettle();
    expect(label, findsOneWidget);
    expect(find.textContaining('不支持的桌面不会显示'), findsOneWidget);

    expect(find.byType(Switch), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(AppPrefs.badgeOverdue, isFalse);
    expect(calls.last.method, 'set');
    expect(calls.last.arguments, 0,
        reason: '关掉开关要把角标写 0');
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });
}

/// 去掉 Kotlin 注释再断言：文档里可以写「不再有 notify」，代码里不能有。
String _stripComments(String source) => source
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'//.*'), '');

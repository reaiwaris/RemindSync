/// 桌面图标角标：数字 = 今日逾期数；0 时撤掉；开关关掉也撤掉。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/task_badge.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/data_screen.dart';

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

  test('没有逾期：0 不写数字，改为 clear 清除角标', () async {
    await TaskBadge.apply([
      task('x', dueIn: const Duration(hours: 3)),
      task('y', dueIn: const Duration(days: -1), done: true),
    ]);

    expect(calls, hasLength(1));
    expect(calls.single.method, 'clear');
    expect(calls.any((call) => call.method == 'set'), isFalse,
        reason: 'count = 0 时不该写角标数字');
  });

  test('开关关掉：不发 set，直接 clear 掉角标', () async {
    await TaskBadge.setEnabled(false, sample());

    expect(AppPrefs.badgeOverdue, isFalse);
    expect(calls.any((call) => call.method == 'set'), isFalse);
    expect(calls.last.method, 'clear');
  });

  test('通道不存在时静默失败，不抛异常', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(TaskBadge.channel, null);
    await expectLater(TaskBadge.apply(sample()), completes);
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
    expect(find.textContaining('支持的桌面'), findsOneWidget);

    expect(find.byType(Switch), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(AppPrefs.badgeOverdue, isFalse);
    expect(calls.any((call) => call.method == 'clear'), isTrue,
        reason: '关掉开关要立刻清掉角标');
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });
}

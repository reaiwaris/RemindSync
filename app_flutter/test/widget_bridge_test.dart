/// 桌面小组件的快照：哪些清单该出现、出现的是哪一次。
///
/// 用户报的现象是「桌面上只显示不重复的清单，重复的一条都不显示」。
/// 根因在 `widget_bridge.dart`：重复任务的 `dueAt` 是**整串重复的起点**
/// （3 月 6 日），不是它今天几点发生。旧代码直接拿 `dueAt` 去比「是不是
/// 今天」，于是「每天 07:00」那条只有在起点恰好是今天时才露脸。
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/widget_bridge.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/model/task.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('app.remindsync/widgets');

  setUp(() {
    appLocale.value = AppLocale.zhHans;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// 让原生把快照收下，返回解析后的内容。
  Future<Map<String, dynamic>> snapshotOf(List<TaskItem> tasks) async {
    String? payload;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'update') payload = call.arguments as String;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await WidgetBridge.sync(tasks);
    expect(payload, isNotNull, reason: '快照应该被送到原生侧');
    return jsonDecode(payload!) as Map<String, dynamic>;
  }

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  /// 一条「每天 07:00」的重复任务，起点是三天前（还没做过今天这一次）。
  TaskItem daily({String id = 'r1', String title = '喝水'}) => TaskItem(
        id: id,
        title: title,
        dueAt: today.subtract(const Duration(days: 3)).add(
              const Duration(hours: 7),
            ),
        repeat: RepeatRule.daily,
      );

  test('重复任务也出现在小组件上（起点在三天前，照样该显示）', () async {
    final snapshot = await snapshotOf([daily()]);

    final hero = snapshot['hero'] as Map<String, dynamic>?;
    expect(hero, isNotNull, reason: '重复任务必须能出现在小组件上');
    expect(hero!['title'], '喝水');
  });

  test('重复任务显示的是今天这一次的时刻，不是整串重复的起点', () async {
    final snapshot = await snapshotOf([daily()]);

    final hero = snapshot['hero'] as Map<String, dynamic>;
    final meta = hero['meta'] as String;
    final startDay = today.subtract(const Duration(days: 3));
    expect(meta.contains('${startDay.month}月${startDay.day}日'), isFalse,
        reason: '不该显示整串重复的起点那一天，实际是 $meta');
    expect(meta.contains('07:00'), isTrue,
        reason: '第二行应该是今天这一次的时刻（每天都是 07:00），实际是 $meta');
  });

  test('重复任务的第二行写清楚重复规则', () async {
    final snapshot = await snapshotOf([daily()]);

    final hero = snapshot['hero'] as Map<String, dynamic>;
    expect((hero['meta'] as String).contains('每天'), isTrue,
        reason: '组件上分不出「每天都来」和「今天才有」，要写清楚');
  });

  test('今天已经做完的那一次，顺延到下一次（不进今天的数）', () async {
    final task = daily().copyWith(
      completedDays: [
        '${today.year.toString().padLeft(4, '0')}-'
            '${today.month.toString().padLeft(2, '0')}-'
            '${today.day.toString().padLeft(2, '0')}',
      ],
    );

    final snapshot = await snapshotOf([task]);

    // 今天这一次已经做完了 → 组件上今天没有待办，显示的是明天那一次。
    expect(snapshot['kind'], 'tomorrow');
    expect(snapshot['todayPendingCount'], 0);
    final hero = snapshot['hero'] as Map<String, dynamic>;
    expect(hero['title'], '喝水');
    expect((hero['meta'] as String).contains('明天'), isTrue);
  });

  test('不重复的任务照旧按它自己的时间显示', () async {
    final tomorrow = today.add(const Duration(days: 1, hours: 9));
    final snapshot = await snapshotOf([
      TaskItem(id: 's1', title: '交周报', dueAt: tomorrow),
    ]);

    expect(snapshot['kind'], 'tomorrow');
    final hero = snapshot['hero'] as Map<String, dynamic>;
    expect(hero['title'], '交周报');
    expect((hero['meta'] as String).contains('明天'), isTrue);
  });

  test('重复任务和不重复的任务一起算进今天', () async {
    final snapshot = await snapshotOf([
      TaskItem(
        id: 's1',
        title: '一次性',
        dueAt: today.add(const Duration(hours: 23, minutes: 59)),
      ),
      daily(title: '重复'),
    ]);

    expect(snapshot['todayPendingCount'], 2,
        reason: '重复的那条必须算进来，否则今天的件数就少了一条');
  });
}

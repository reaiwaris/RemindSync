/// 锁屏上那张待办卡片：推给原生的候选对不对、开关和提前小时数怎么走。
///
/// 这一层只管「Dart 交给原生的是什么」。**窗口怎么算、什么时候出现、显示
/// 几条**在原生那边（`LockCardNotifier.kt`）——它必须能在应用没运行的时候
/// 自己做这些事，所以那部分逻辑只有一份，就放在原生侧。
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/lock_card.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/model/task.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('app.remindsync/lockcard');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    LockCardBridge.resetCacheForTesting();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    // 默认是关的（见 defaultEnabled 的注释）；这一组测的是「开着的时候」的行为。
    // 锁屏功能默认关闭；这个文件专门验证功能代码，所以临时打开。
    LockCardBridge.featureEnabled = true;
    LockCardPreference.enabled = true;
    LockCardPreference.hours = LockCardPreference.defaultHours;
    LockCardPreference.background = LockCardPreference.defaultBackground;
    LockCardPreference.position = LockCardPreference.defaultPosition;
    LockCardPreference.scope = LockCardPreference.defaultScope;
    LockCardPreference.radius = LockCardPreference.defaultRadius;
    LockCardPreference.opacity = LockCardPreference.defaultOpacity;
    LockCardPreference.offset = LockCardPreference.defaultOffset;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    LicenseStore.instance.debugClearAccess();
  });

  tearDown(() => LicenseStore.instance.debugClearAccess());

  final now = DateTime.now();

  /// 推过去的那一份快照。
  Map<String, dynamic> payloadOf() {
    final update = calls.where((c) => c.method == 'update').toList();
    expect(update, hasLength(1), reason: '应该推一次快照给原生');
    return jsonDecode(update.first.arguments as String) as Map<String, dynamic>;
  }

  List<Map<String, dynamic>> tasksOf(Map<String, dynamic> payload) =>
      (payload['tasks'] as List<dynamic>).cast<Map<String, dynamic>>();

  test('候选按时间排序，逾期的排在最前面', () async {
    await LockCardBridge.sync([
      TaskItem(
        id: 'soon',
        title: '一小时后',
        dueAt: now.add(const Duration(hours: 1)),
      ),
      TaskItem(
        id: 'late',
        title: '昨天的事',
        dueAt: now.subtract(const Duration(days: 1)),
      ),
      TaskItem(
        id: 'far',
        title: '十天后',
        dueAt: now.add(const Duration(days: 10)),
      ),
    ]);

    final tasks = tasksOf(payloadOf());
    expect(
      tasks.map((t) => t['title']).toList(),
      ['昨天的事', '一小时后', '十天后'],
      reason: '逾期的当然也是「要做的」，而且它最急，应该排最前',
    );
  });

  test('窗口外的任务也要带上：原生靠它算「下一条什么时候进窗口」', () async {
    await LockCardBridge.sync([
      TaskItem(
        id: 'far',
        title: '十天后',
        dueAt: now.add(const Duration(days: 10)),
      ),
    ]);

    final tasks = tasksOf(payloadOf());
    expect(tasks, hasLength(1));
    expect(tasks.first['title'], '十天后');
  });

  test('已完成的任务不进候选', () async {
    await LockCardBridge.sync([
      TaskItem(
        id: 'done',
        title: '做完了',
        dueAt: now.add(const Duration(hours: 1)),
        done: true,
      ),
    ]);

    expect(tasksOf(payloadOf()), isEmpty);
  });

  test('提前小时数跟着设置走，原生那边也存一份', () async {
    LockCardPreference.hours = 6;
    await LockCardBridge.sync([
      TaskItem(id: 'a', title: '一件事', dueAt: now.add(const Duration(hours: 1))),
    ]);

    expect(payloadOf()['hours'], 6);
  });

  test('推送里带上底色档位和明暗：原生按这两个自己挑底和字色', () async {
    LockCardPreference.background = LockCardBackground.glass;
    await LockCardBridge.sync([
      TaskItem(id: 'a', title: '一件事', dueAt: now.add(const Duration(hours: 1))),
    ]);

    final payload = payloadOf();
    expect(payload['bg'], 'glass');
    expect(payload['dark'], isA<bool>());
  });

  test('推送里带上锁屏位置、显示范围和圆角', () async {
    LockCardPreference.position = LockCardPosition.center;
    LockCardPreference.scope = LockCardScope.window;
    LockCardPreference.radius = 30;
    await LockCardBridge.sync([
      TaskItem(id: 'a', title: '一件事', dueAt: now.add(const Duration(hours: 1))),
    ]);

    final payload = payloadOf();
    expect(payload['position'], 'center');
    expect(payload['scope'], 'window');
    expect(payload['radius'], 30);
    expect(payload['opacity'], LockCardPreference.defaultOpacity);
    expect(payload['offset'], LockCardPreference.defaultOffset);
    expect(payload['strings']['lockTitle'], '锁屏清单');
  });

  test('每一条都带上了到点时刻：原生要靠它算窗口', () async {
    final due = now.add(const Duration(hours: 2));
    await LockCardBridge.sync([
      TaskItem(id: 'a', title: '一件事', dueAt: due),
    ]);

    final task = tasksOf(payloadOf()).first;
    expect(task['dueAt'], due.millisecondsSinceEpoch);
  });

  test('重复任务按「今天这一次」投影，和桌面上看到的是同一时刻', () async {
    final today = DateTime(now.year, now.month, now.day);
    await LockCardBridge.sync([
      TaskItem(
        id: 'r1',
        title: '每天七点',
        dueAt: today.subtract(const Duration(days: 3)).add(
              const Duration(hours: 7),
            ),
        repeat: RepeatRule.daily,
      ),
    ]);

    final task = tasksOf(payloadOf()).first;
    final due = DateTime.fromMillisecondsSinceEpoch(task['dueAt'] as int);
    expect(due.day, today.day, reason: '应该落在今天这一次，不是整串重复的起点');
    expect(due.hour, 7);
  });

  test('关掉开关：不再推快照，改为把卡片收起来', () async {
    LockCardPreference.enabled = false;
    await LockCardBridge.sync([
      TaskItem(id: 'a', title: '一件事', dueAt: now.add(const Duration(hours: 1))),
    ]);

    expect(calls.where((c) => c.method == 'update'), isEmpty);
    expect(calls.where((c) => c.method == 'cancel'), hasLength(1));
  });

  test('没激活：这是会员功能，卡片收起来', () async {
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.free,
      enforced: true,
    );
    await LockCardBridge.sync([
      TaskItem(id: 'a', title: '一件事', dueAt: now.add(const Duration(hours: 1))),
    ]);

    expect(calls.where((c) => c.method == 'update'), isEmpty);
    expect(calls.where((c) => c.method == 'cancel'), hasLength(1));
  });

  test('改了提前小时数：只通知原生改数字，不用重推任务列表', () async {
    await LockCardBridge.setHours(12);

    expect(calls.where((c) => c.method == 'setHours'), hasLength(1));
    expect(calls.first.arguments, 12);
    expect(calls.where((c) => c.method == 'update'), isEmpty);
  });

  test('重新打开：让原生按上一次的任务列表再算一次', () async {
    await LockCardBridge.resume();

    expect(calls.where((c) => c.method == 'resume'), hasLength(1));
  });

  group('偏好', () {
    test('存了再读回来，还是那一档', () async {
      await LockCardPreference.save(enabled: false, hours: 6);
      // 默认是关的（见 defaultEnabled 的注释）；这一组测的是「开着的时候」的行为。
      LockCardPreference.enabled = true;
      LockCardPreference.hours = LockCardPreference.defaultHours;

      await LockCardPreference.load();

      expect(LockCardPreference.enabled, isFalse);
      expect(LockCardPreference.hours, 6);
    });

    test('读不到就用默认值：开、提前 3 小时', () async {
      await LockCardPreference.load();

      expect(LockCardPreference.enabled, LockCardPreference.defaultEnabled);
      expect(LockCardPreference.hours, LockCardPreference.defaultHours);
      expect(LockCardPreference.defaultHours, 3);
    });

    test('存了一个不认识的档位：退回默认，不留一个乱七八糟的值', () async {
      await LockCardPreference.save(hours: 6);
      await PrefsBackend.write(LockCardPreference.hoursKey, '37');

      await LockCardPreference.load();

      expect(LockCardPreference.hours, LockCardPreference.defaultHours);
    });

    test('底色档位存了再读回来，还是那一档', () async {
      await LockCardPreference.save(background: LockCardBackground.none);
      LockCardPreference.background = LockCardPreference.defaultBackground;

      await LockCardPreference.load();

      expect(LockCardPreference.background, LockCardBackground.none);
    });

    test('底色的 id 认不出来就用「跟随应用」', () async {
      expect(LockCardPreference.defaultBackground, LockCardBackground.follow);
      expect(LockCardPreference.backgroundFromId('blur'),
          LockCardBackground.follow);
      expect(
          LockCardPreference.backgroundFromId(null), LockCardBackground.follow);
      expect(LockCardPreference.backgroundFromId('glass'),
          LockCardBackground.glass);
    });

    test('锁屏位置和显示范围存了再读回来', () async {
      await LockCardPreference.save(
        position: LockCardPosition.bottom,
        scope: LockCardScope.window,
      );
      LockCardPreference.position = LockCardPreference.defaultPosition;
      LockCardPreference.scope = LockCardPreference.defaultScope;
      await LockCardPreference.load();
      expect(LockCardPreference.position, LockCardPosition.bottom);
      expect(LockCardPreference.scope, LockCardScope.window);
      expect(LockCardPreference.positionFromId('nope'),
          LockCardPreference.defaultPosition);
      expect(LockCardPreference.scopeFromId('nope'),
          LockCardPreference.defaultScope);
    });
  });
  test('锁屏圆角、背景透明度和高低位置存了再读回来', () async {
    await LockCardPreference.save(radius: 31, opacity: 65, offset: 42);
    LockCardPreference.radius = LockCardPreference.defaultRadius;
    LockCardPreference.opacity = LockCardPreference.defaultOpacity;
    LockCardPreference.offset = LockCardPreference.defaultOffset;
    await LockCardPreference.load();
    expect(LockCardPreference.radius, 31);
    expect(LockCardPreference.opacity, 65);
    expect(LockCardPreference.offset, 42);
  });
  test('功能默认停用时只清掉旧浮层，不推任务', () async {
    LockCardBridge.featureEnabled = false;
    await LockCardBridge.sync([
      TaskItem(id: 'a', title: '暂时不要', dueAt: now),
    ]);
    expect(calls.where((c) => c.method == 'update'), isEmpty);
    expect(calls.where((c) => c.method == 'cancel'), hasLength(1));
  });
}

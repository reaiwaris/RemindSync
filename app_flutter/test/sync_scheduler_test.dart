/// 同步节奏：不做事就不发请求。
///
/// 用户的原话是「一定要避免网盘被限流」：以前每 15 分钟跑一轮完整同步，两台
/// 设备一天几百个请求，坚果云很快就回 503。现在只有「本机改过数据」「用户
/// 主动刷新」和「每 8 分钟一个 manifest 请求」三种情况会碰到网盘；索引没变
/// 就到此为止。规则都在 [SyncScheduler] 里，这组测试逐条钉住它。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/sync/manifest_mark.dart';
import 'package:remindsync/sync/sync_scheduler.dart';

void main() {
  late List<String> calls;
  late int checks;
  late DateTime clock;
  late bool canSync;
  late bool cooling;
  late bool timely;
  late bool syncing;
  late ManifestMark? remote;
  late SyncScheduler scheduler;

  /// 生产用的是 30 秒防抖 / 8 分钟检查；测试把它调小，免得每个用例都真等。
  SyncScheduler build({
    Duration debounce = const Duration(milliseconds: 20),
    Duration checkInterval = const Duration(minutes: 10),
    bool scheduleFirstCheck = true,
  }) {
    calls = <String>[];
    checks = 0;
    clock = DateTime(2026, 11, 5, 12);
    canSync = true;
    cooling = false;
    timely = true;
    syncing = false;
    remote = const ManifestMark('baseline');
    scheduler = SyncScheduler(
      onSync: (reason) async => calls.add(reason),
      canSync: () => canSync,
      coolingDown: () => cooling,
      timelySync: () => timely,
      isSyncing: () => syncing,
      checkRemote: () async {
        checks += 1;
        return remote;
      },
      now: () => clock,
      debounce: debounce,
      checkInterval: checkInterval,
    );
    addTearDown(scheduler.stop);
    // 一次成功同步：基线 = 网盘上现在那份，接着开始计时。
    if (scheduleFirstCheck) scheduler.noteSuccess(clock, remote);
    return scheduler;
  }

  test('生产节奏就是 30 秒防抖、30 分钟补同步、8 分钟轻量检查', () {
    expect(SyncScheduler.defaultDebounce, const Duration(seconds: 30));
    expect(SyncScheduler.resumeCatchUpAfter, const Duration(minutes: 30));
    expect(SyncScheduler.defaultCheckInterval, const Duration(minutes: 8),
        reason: '6–10 分钟里选 8：请求量比 6 少三成，及时性只差两分钟');
  });

  test('没有本地改动、距上次成功不到 30 分钟：反复切前后台都不发同步', () async {
    final scheduler = build(scheduleFirstCheck: false);
    scheduler.noteLastSuccessAt(clock);
    for (var i = 0; i < 5; i++) {
      scheduler.enterBackground();
      clock = clock.add(const Duration(minutes: 1));
      await scheduler.enterForeground();
    }
    expect(calls, isEmpty, reason: '切出去看一眼消息不该产生完整同步');
  });

  test('距上次成功超过 30 分钟：回到前台补一轮', () async {
    final scheduler = build(scheduleFirstCheck: false);
    scheduler.noteLastSuccessAt(clock);
    clock = clock.add(const Duration(minutes: 31));
    await scheduler.enterForeground();
    expect(calls, ['resume']);
  });

  test('改一条任务：30 秒内只产生一轮', () async {
    final scheduler = build(debounce: const Duration(milliseconds: 30));
    scheduler.noteSuccess(clock);

    scheduler.noteLocalChange();
    expect(scheduler.hasPendingChanges, isTrue);
    expect(scheduler.isWaitingForDebounce, isTrue);
    // 一次编辑会连着改标题、时间、标签：都得合并进同一轮。
    scheduler.noteLocalChange();
    scheduler.noteLocalChange();
    expect(calls, isEmpty, reason: '防抖窗口内不该发请求');

    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(calls, ['local-change'], reason: '三次改动只该合成一轮');

    // 推成功之后就没有待推的改动了。
    scheduler.noteSuccess(clock);
    expect(scheduler.hasPendingChanges, isFalse);
  });

  test('后台期间的改动，回到前台立刻补推（哪怕刚同步过）', () async {
    final scheduler = build(scheduleFirstCheck: false);
    scheduler.noteLastSuccessAt(clock);
    scheduler.enterBackground();
    scheduler.noteLocalChange();
    expect(calls, isEmpty, reason: '应用在后台，本机改动不立刻推');

    await scheduler.enterForeground();
    expect(calls, ['resume']);
    // 结果还没回来之前，改动仍然算「没推上去」。
    expect(scheduler.hasPendingChanges, isTrue);
    scheduler.noteSuccess(clock);
    expect(scheduler.hasPendingChanges, isFalse);
  });

  test('下拉刷新：立即同步，不用等 30 分钟的窗口', () async {
    final scheduler = build();
    scheduler.noteLastSuccessAt(clock);
    await scheduler.refreshNow();
    expect(calls, ['pull']);
  });

  test('冷却期内不请求；改动留着，冷却结束再补', () async {
    final scheduler = build(debounce: const Duration(milliseconds: 20));
    scheduler.noteLastSuccessAt(clock);
    cooling = true;

    scheduler.noteLocalChange();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(calls, isEmpty, reason: '冷却期内自动同步一个请求都不该发');

    clock = clock.add(const Duration(minutes: 31));
    await scheduler.enterForeground();
    expect(calls, isEmpty, reason: '还是冷却中，回前台也不发');
    expect(scheduler.hasPendingChanges, isTrue, reason: '改动不能丢，冷却结束要补');

    cooling = false;
    await scheduler.enterForeground();
    expect(calls, ['resume']);
  });

  test('没激活或没填同步密钥：什么触发都不发请求', () async {
    final scheduler = build();
    canSync = false;
    scheduler.noteLocalChange();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await scheduler.enterForeground();
    await scheduler.refreshNow();
    expect(calls, isEmpty);
  });

  test('停用之后连攒着的改动一起清掉', () async {
    final scheduler = build();
    scheduler.enterBackground();
    scheduler.noteLocalChange();
    expect(scheduler.hasPendingChanges, isTrue);
    scheduler.stop();
    expect(scheduler.hasPendingChanges, isFalse);
  });

  group('轻量检查（8 分钟一个 manifest 请求）', () {
    test('索引没变：每一轮只查一次，不跑完整同步', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      expect(scheduler.isWaitingForCheck, isTrue, reason: '同步成功之后立刻开始计时');

      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(checks, greaterThanOrEqualTo(2), reason: '到点就该查一次');
      expect(calls, isEmpty, reason: 'manifest 没变，不该跑完整同步');
    });

    test('索引变了：才跑一轮完整同步', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      remote = const ManifestMark('changed-by-another-device');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(calls, ['poll']);
    });

    test('后台 / 锁屏也照查（不依赖 AppLifecycleState == resumed）', () async {
      final scheduler = build(checkInterval: const Duration(milliseconds: 30));
      scheduler.enterBackground();
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(checks, greaterThanOrEqualTo(2),
          reason: '用户开了自启动 / 后台不限制，锁屏时也要把别的设备的改动拉下来');
      expect(scheduler.isWaitingForCheck, isTrue);
    });

    test('冷却期不检查', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      cooling = true;
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(checks, isZero, reason: '冷却期每 8 分钟去撞一次 503 只会封得更久');
    });

    test('正在同步中：跳过本轮', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      syncing = true;
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(checks, isZero);
    });

    test('关掉「及时同步」：完全不轮询', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      timely = false;
      scheduler.noteTimelyCheckChanged();
      expect(scheduler.isWaitingForCheck, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(checks, isZero, reason: '关掉开关就是纯事件驱动');
    });

    test('重新打开开关：重新开始计时', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      timely = false;
      scheduler.noteTimelyCheckChanged();
      timely = true;
      scheduler.noteTimelyCheckChanged();
      expect(scheduler.isWaitingForCheck, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(checks, greaterThanOrEqualTo(1));
    });

    test('一轮完整同步结束之后重新计时（不会刚同步完又立刻查）', () async {
      build(checkInterval: const Duration(milliseconds: 200));
      expect(scheduler.isWaitingForCheck, isTrue);
      // 一次完整同步刚刚结束：计时从现在重新算，200ms 内不会再查。
      scheduler.noteSuccess(clock, remote);
      expect(scheduler.isWaitingForCheck, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(checks, isZero, reason: '刚同步完不该马上又查一次');
    });

    test('同步失败（没有 noteSuccess）时下一轮还会再试', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      remote = const ManifestMark('changed');
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(calls, ['poll']);
      // 这一轮失败了：基线还是旧的，下一轮照样会把同一个变化再报一次。
      remote = const ManifestMark('changed');
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(calls, ['poll', 'poll']);
    });
  });

  test('轮询计时器在 scheduler 里，页面不自己起计时器', () {
    final shell = File('lib/ui/home_shell.dart').readAsStringSync();
    expect(shell.contains('Timer.periodic'), isFalse,
        reason: '页面只接线；节奏（含轻量检查）全在 SyncScheduler 里');
    expect(shell.contains('SyncScheduler'), isTrue);

    final cadence = File('lib/sync/sync_scheduler.dart').readAsStringSync();
    expect(cadence.contains('defaultCheckInterval'), isTrue);
    expect(cadence.contains('checkRemote'), isTrue);

    final dialog = File('lib/ui/sync_status_dialog.dart').readAsStringSync();
    expect(dialog.contains('nextSyncAt'), isFalse);
    expect(dialog.contains('下次约 {n} 分钟后'), isFalse,
        reason: '检查到没变化时不会开始同步，没有「下次几点」可报');
  });
}

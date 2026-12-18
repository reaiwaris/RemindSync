/// 同步节奏：不做事就不发请求。
///
/// 用户的原话是「一定要避免网盘被限流」：以前每 15 分钟跑一轮完整同步，两台
/// 设备一天几百个请求，坚果云很快就回 503。现在只有「本机改过数据」「用户
/// 主动刷新」和「每 8 分钟一个 manifest 请求」三种情况会碰到网盘；索引没变
/// 就到此为止。规则都在 [SyncScheduler] 里，这组测试逐条钉住它。
library;

import 'dart:async';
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
  late bool syncing;
  late bool checkFails;
  late bool syncOk;
  late ManifestMark? remote;

  /// 每一次检查报上来的结果（`onCheck` 落盘那条路）。
  late List<SyncCheckResult> recorded;
  late SyncScheduler scheduler;

  /// 生产用的是 30 秒防抖 / 8 分钟检查；测试把它调小，免得每个用例都真等。
  /// 等某个条件成立（最多 5 秒）。
  ///
  /// 这些用例用的是**真实计时器**，30ms 的间隔在机器一忙的时候会晚到：
  /// 写死 Future.delayed(50ms) 会出现两种假失败——一轮都没跑（拿到空列表），
  /// 或者挤进好几轮（次数对不上）。等条件成立既稳，又不改语义。
  Future<void> waitFor(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
  SyncScheduler build({
    Duration debounce = const Duration(milliseconds: 20),
    Duration checkInterval = const Duration(minutes: 10),
    bool scheduleFirstCheck = true,
  }) {
    calls = <String>[];
    checks = 0;
    recorded = <SyncCheckResult>[];
    clock = DateTime(2026, 11, 5, 12);
    canSync = true;
    cooling = false;
    syncing = false;
    checkFails = false;
    syncOk = true;
    remote = const ManifestMark('baseline');
    scheduler = SyncScheduler(
      onSync: (reason) async {
        calls.add(reason);
        return syncOk;
      },
      canSync: () => canSync,
      coolingDown: () => cooling,
      isSyncing: () => syncing,
      checkRemote: () async {
        checks += 1;
        if (checkFails) throw StateError('找不网盘');
        return remote;
      },
      onCheck: (at, result) => recorded.add(result),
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

  test('没有本地改动、距上次成功不到 30 分钟：反复切前后台不产生请求', () async {
    final scheduler = build(scheduleFirstCheck: false);
    // 生产里冷启动会把「上次成功同步之后网盘上的指纹」一起灌回调度器
    // （`noteLastRemoteMark`）。不灌的话，冷启动那次检查不知道基线，必然当成
    // 「变了」→ 跑一轮完整同步。这里按生产的样子把基线也给它。
    scheduler.noteLastRemoteMark(remote);
    scheduler.noteLastSuccessAt(clock);
    for (var i = 0; i < 5; i++) {
      scheduler.enterBackground();
      clock = clock.add(const Duration(minutes: 1));
      await scheduler.enterForeground();
    }
    expect(calls, isEmpty, reason: '切出去看一眼消息不该产生完整同步');
    // 完整同步刚成功过也算「刚查过」：五次切前后台，一次请求都不该有。
    expect(checks, isZero, reason: '回到前台要等距上次检查 / 同步满一个间隔才补查');
  });

  test('距上次成功同步超过 8 分钟：回到前台补一个轻量检查', () async {
    final scheduler = build(
      checkInterval: const Duration(minutes: 8),
      scheduleFirstCheck: false,
    );
    scheduler.noteLastRemoteMark(remote);
    scheduler.noteLastSuccessAt(clock);
    clock = clock.add(const Duration(minutes: 9));
    await scheduler.enterForeground();
    expect(checks, 1, reason: '超过一个检查间隔就该补一个 GET');
    expect(calls, isEmpty, reason: '索引没变，不跑完整同步');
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

  test('严格单飞：同步在跑时又触发，合并成「跑完再补一轮」，不并发两套请求', () async {
    final gate = Completer<void>();
    var active = 0;
    var maxActive = 0;
    var runs = 0;
    final scheduler = SyncScheduler(
      onSync: (reason) async {
        runs += 1;
        active += 1;
        if (active > maxActive) maxActive = active;
        if (runs == 1) await gate.future;
        active -= 1;
        return true;
      },
      canSync: () => true,
      now: () => clock,
      debounce: const Duration(milliseconds: 20),
      checkInterval: const Duration(minutes: 8),
    );
    addTearDown(scheduler.stop);
    scheduler.noteSuccess(clock, const ManifestMark('m'));

    final first = scheduler.refreshNow();
    final second = scheduler.refreshNow();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(runs, 1, reason: '第一轮还没回来，不能并发第二轮');
    expect(maxActive, 1);

    gate.complete();
    await first;
    await second;
    // 排队的触发补跑一次，但只有一次（多次触发合并）。
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (runs < 2 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(runs, 2, reason: '跑完要补上排队的那一次，而且只补一次');
    expect(maxActive, 1, reason: '任何时刻都只有一轮完整同步在碰网盘');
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
      await waitFor(() => scheduler.lastCheckResult == SyncCheckResult.changed);
      // 只看语义，不锁次数：这里的计时器是真的，30ms 的间隔碰上机器一忙，
      // 50ms 的等待里可能挤进两轮——那是**正确行为**（到点就该查），
      // 断言写死成 1 次只会在负载高的时候假报失败。
      expect(calls, isNotEmpty, reason: '索引变了就该跑一轮完整同步');
      expect(calls.every((c) => c == 'poll'), isTrue);
    });

    test('后台 / 锁屏不轮询：切到后台就停掉计时器，回前台再武装', () async {
      final scheduler = build(checkInterval: const Duration(milliseconds: 30));
      scheduler.enterBackground();
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(checks, isZero,
          reason: '后台不再每 8 分钟发一个 GET：这会累积成坚果云的请求数限流');
      expect(scheduler.isWaitingForCheck, isFalse, reason: '后台不保留检查计时器');

      await scheduler.enterForeground();
      // 刚查过 / 还没到间隔时不立刻查，但计时器必须重新开始计划下一轮。
      await waitFor(() => scheduler.isWaitingForCheck);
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

    test('「及时同步」开关已经删掉：检查永远开着，没有关掉的分支', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      // 以前这里点一下开关就能让 8 分钟检查彻底停掉；现在没有那个入口了，
      // 计时器一直在跑，到点就查。
      expect(scheduler.isWaitingForCheck, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(checks, greaterThanOrEqualTo(1));
      expect(scheduler.isWaitingForCheck, isTrue, reason: '查完继续排下一轮');
    });

    test('锁屏太久之后回到前台：立刻补一次检查，不再等满 8 分钟', () async {
      build(checkInterval: const Duration(minutes: 8));
      clock = clock.add(const Duration(minutes: 40));
      // 20 分钟前同步过（不到 30 分钟，不补完整同步），上次检查是 40 分钟前。
      scheduler.noteLastSuccessAt(clock.subtract(const Duration(minutes: 20)));
      scheduler.noteLastCheck(clock.subtract(const Duration(minutes: 40)),
          SyncCheckResult.unchanged);

      await scheduler.enterForeground();
      expect(checks, 1, reason: '超过一个间隔就该立刻查一次');
      expect(calls, isEmpty, reason: '没变化就不用跑完整同步');
    });

    test('刚查过（不到 8 分钟）：回到前台不重复检查', () async {
      build(checkInterval: const Duration(minutes: 8));
      scheduler.noteLastRemoteMark(remote);
      scheduler.noteLastSuccessAt(clock);
      scheduler.noteLastCheck(
          clock.subtract(const Duration(minutes: 1)), SyncCheckResult.unchanged);
      await scheduler.enterForeground();
      expect(checks, isZero,
          reason: '距上次检查不到 8 分钟、距上次同步不到 30 分钟，不额外发请求');
      expect(calls, isEmpty, reason: '索引没变，不跑完整同步');
    });

    test('冷启动：距上次检查满一个间隔就补一次检查（不用等 8 分钟）', () async {
      build(checkInterval: const Duration(minutes: 8));
      // 重启后灌回来的三样：上次成功时间、检查时间、manifest 指纹。
      scheduler.noteLastRemoteMark(remote);
      scheduler.noteLastSuccessAt(clock.subtract(const Duration(minutes: 20)));
      scheduler.noteLastCheck(
          clock.subtract(const Duration(minutes: 40)), SyncCheckResult.unchanged);
      await scheduler.enterForeground(reason: 'startup');
      expect(checks, 1, reason: '已经过期就该马上补一个 GET');
      expect(calls, isEmpty);
    });

    test('冷启动：刚刚检查过就不重复查（重启不额外发请求）', () async {
      build(checkInterval: const Duration(minutes: 8));
      scheduler.noteLastRemoteMark(remote);
      scheduler.noteLastSuccessAt(clock);
      scheduler.noteLastCheck(clock, SyncCheckResult.unchanged);
      await scheduler.enterForeground(reason: 'startup');
      expect(checks, isZero);
      expect(calls, isEmpty);
    });

    test('正在检查时不重复发第二个 GET', () async {
      final gate = Completer<ManifestMark?>();
      var reads = 0;
      final slow = SyncScheduler(
        onSync: (reason) async => true,
        canSync: () => true,
        checkRemote: () async {
          reads += 1;
          return gate.future;
        },
        now: () => clock,
        checkInterval: const Duration(minutes: 8),
      );
      addTearDown(slow.stop);
      slow.noteLastRemoteMark(remote);
      slow.noteLastSuccessAt(clock.subtract(const Duration(minutes: 10)));

      final first = slow.enterForeground();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      // 前一个检查还没回来，用户又切了一次前台。
      final second = slow.enterForeground();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(reads, 1, reason: '检查在飞时不能再发一个请求');

      gate.complete(remote);
      await first;
      await second;
    });

    test('每次检查都记下时间和结果：无变化', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      // 等**条件成立**，不要死等固定毫秒：机器忙的时候（例如同时跑别的测试文件）
      // 90ms 可能刚好卡在检查还没跑完的缝隙里，这条就会假失败。
      await waitFor(() => scheduler.lastCheckAt != null);
      expect(scheduler.lastCheckAt, isNotNull);
      expect(scheduler.lastCheckResult, SyncCheckResult.unchanged);
      expect(recorded, contains(SyncCheckResult.unchanged));
      expect(calls, isEmpty);
    });

    test('发现变化并同步成功：结果记成「有变化，已同步」', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      remote = const ManifestMark('changed-by-another-device');
      await waitFor(() => scheduler.lastCheckResult == SyncCheckResult.changed);
      // 只看语义，不锁次数：这里的计时器是真的，30ms 的间隔碰上机器一忙，
      // 50ms 的等待里可能挤进两轮——那是**正确行为**（到点就该查），
      // 断言写死成 1 次只会在负载高的时候假报失败。
      expect(calls, isNotEmpty, reason: '索引变了就该跑一轮完整同步');
      expect(calls.every((c) => c == 'poll'), isTrue);
      expect(scheduler.lastCheckResult, SyncCheckResult.changed);
      expect(recorded, contains(SyncCheckResult.changed));
    });

    test('发现变化但同步没成功：结果如实记成 changedFailed', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      syncOk = false;
      remote = const ManifestMark('changed');
      await waitFor(
          () => scheduler.lastCheckResult == SyncCheckResult.changedFailed);
      // 只看语义，不锁次数：这里的计时器是真的，30ms 的间隔碰上机器一忙，
      // 50ms 的等待里可能挤进两轮——那是**正确行为**（到点就该查），
      // 断言写死成 1 次只会在负载高的时候假报失败。
      expect(calls, isNotEmpty, reason: '索引变了就该跑一轮完整同步');
      expect(calls.every((c) => c == 'poll'), isTrue);
      expect(scheduler.lastCheckResult, SyncCheckResult.changedFailed,
          reason: '不能把「有变化但没同步成功」写成「已同步」');
    });

    test('检查请求本身失败：记成 error，下一轮照常再查', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      checkFails = true;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(scheduler.lastCheckResult, SyncCheckResult.error);
      expect(calls, isEmpty, reason: '连索引都没读到，不该跑完整同步');

      // 下一轮恢复正常：检查继续，节奏不被打乱。
      checkFails = false;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(scheduler.lastCheckResult, SyncCheckResult.unchanged);
    });

    test('网盘上还没有索引：记成 noData，不跑完整同步', () async {
      build(checkInterval: const Duration(milliseconds: 30));
      remote = null;
      await waitFor(() => scheduler.lastCheckResult == SyncCheckResult.noData);
      expect(scheduler.lastCheckResult, SyncCheckResult.noData);
      expect(calls, isEmpty);
    });

    test('冷启动读回的指纹就是基线：没变化时一个同步都不跑', () async {
      final now = DateTime(2026, 11, 5, 12);
      var syncs = 0;
      var reads = 0;
      final cold = SyncScheduler(
        onSync: (reason) async {
          syncs += 1;
          return true;
        },
        canSync: () => true,
        checkRemote: () async {
          reads += 1;
          return const ManifestMark('same-as-last-time');
        },
        now: () => now,
        debounce: const Duration(milliseconds: 20),
        checkInterval: const Duration(milliseconds: 20),
      );
      addTearDown(cold.stop);
      // 重启后从偏好里灌回来的三样东西。
      cold.noteLastSuccessAt(now);
      cold.noteLastRemoteMark(const ManifestMark('same-as-last-time'));
      cold.noteLastCheck(now, SyncCheckResult.unchanged);

      await cold.enterForeground();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(reads, greaterThanOrEqualTo(1));
      expect(syncs, isZero, reason: '指纹对得上：只发 GET，不跑完整同步');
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
      await waitFor(() => calls.isNotEmpty);
      final firstRound = calls.length;
      expect(calls.every((c) => c == 'poll'), isTrue);
      // 这一轮失败了：基线还是旧的，下一轮照样会把同一个变化再报一次。
      remote = const ManifestMark('changed');
      await waitFor(() => calls.length > firstRound);
      expect(calls.length, greaterThan(firstRound),
          reason: '失败之后下一轮还要再试一次');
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

  test('「及时同步」开关在代码里彻底消失', () {
    // 不只是界面上没有：调度器、偏好、页面里都不能再留着「关掉检查」这条路。
    // 留着任何一条，某台设备就可能永远不检查——这正是这次要修的问题。
    for (final path in [
      'lib/sync/sync_scheduler.dart',
      'lib/data/preferences.dart',
      'lib/ui/settings_screen.dart',
      'lib/ui/home_shell.dart',
      'lib/main.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source.contains('timelySync'), isFalse, reason: '$path 还留着 timelySync');
      expect(source.contains('noteTimelyCheckChanged'), isFalse,
          reason: '$path 还留着开关的分支');
      // 连「读那个偏好」都不该有：旧版本的 0 不能再让一台设备不做检查。
      expect(source.contains("read('timely_sync')"), isFalse,
          reason: '$path 还在读已删除的 timely_sync');
      expect(source.contains('setTimelySync'), isFalse,
          reason: '$path 还在写已删除的 timely_sync');
    }
    // 检查节奏写死在调度器里：8 分钟，用户改不了。
    expect(SyncScheduler.defaultCheckInterval, const Duration(minutes: 8));
  });

  test('检查结果的名字能存下来、也能读回来（重启后还看得见）', () {
    for (final result in SyncCheckResult.values) {
      expect(parseSyncCheckResult(result.name), result);
    }
    expect(parseSyncCheckResult(''), isNull);
    expect(parseSyncCheckResult(null), isNull);
    expect(parseSyncCheckResult('不认识的结果'), isNull);
  });
}

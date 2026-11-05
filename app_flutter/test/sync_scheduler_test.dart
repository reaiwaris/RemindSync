/// 同步节奏：不做事就不发请求。
///
/// 用户的原话是「一定要避免网盘被限流」：以前每 15 分钟定时轮询，两台设备一天
/// 几百个请求，坚果云很快就回 503。现在节奏由「数据变了没有」决定，规则都在
/// [SyncScheduler] 里，这组测试逐条钉住它。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/sync/sync_scheduler.dart';

void main() {
  late List<String> calls;
  late DateTime clock;
  late bool canSync;
  late bool cooling;

  /// 生产用的是 30 秒；测试把它调小，免得每个用例都真等半分钟。
  SyncScheduler build({
    Duration debounce = const Duration(milliseconds: 20),
  }) {
    calls = <String>[];
    clock = DateTime(2026, 11, 5, 12);
    canSync = true;
    cooling = false;
    return SyncScheduler(
      onSync: (reason) async => calls.add(reason),
      canSync: () => canSync,
      coolingDown: () => cooling,
      now: () => clock,
      debounce: debounce,
    );
  }

  test('生产节奏就是 30 秒防抖、30 分钟补同步', () {
    expect(SyncScheduler.defaultDebounce, const Duration(seconds: 30));
    expect(SyncScheduler.resumeCatchUpAfter, const Duration(minutes: 30));
  });

  test('没有本地改动、距上次成功不到 30 分钟：反复切前后台都不发请求', () async {
    final scheduler = build();
    scheduler.noteLastSuccessAt(clock);
    for (var i = 0; i < 5; i++) {
      scheduler.enterBackground();
      clock = clock.add(const Duration(minutes: 1));
      await scheduler.enterForeground();
    }
    expect(calls, isEmpty, reason: '切出去看一眼消息不该产生任何同步请求');
  });

  test('距上次成功超过 30 分钟：回到前台补一轮', () async {
    final scheduler = build();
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
    final scheduler = build();
    scheduler.noteLastSuccessAt(clock);
    scheduler.enterBackground();
    scheduler.noteLocalChange();
    expect(calls, isEmpty, reason: '应用在后台，一个请求都不发');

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

  test('主界面里没有定时轮询，弹窗里也没有「下次 sync」倒计时', () {
    final shell = File('lib/ui/home_shell.dart').readAsStringSync();
    expect(shell.contains('Timer.periodic'), isFalse,
        reason: '同步节奏必须由「数据变了没有」决定，不能有定时器');
    expect(shell.contains('_pollInterval'), isFalse);
    expect(shell.contains('_startPolling'), isFalse);

    final dialog = File('lib/ui/sync_status_dialog.dart').readAsStringSync();
    expect(dialog.contains('nextSyncAt'), isFalse);
    expect(dialog.contains('下次约 {n} 分钟后'), isFalse,
        reason: '没有定时器了，就不该再显示「下次约 X 分钟后」');
  });
}

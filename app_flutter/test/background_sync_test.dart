/// 后台同步的接线契约：入口名、结果状态、开关的 enqueue / cancel。
///
/// `flutter test` 跑在 Dart VM 里，执行不了 Kotlin，所以这里做的是**源码契约**
/// 测试：Kotlin 里的常量与结构必须和 Dart 侧逐字对上。这类错误（入口名差一个
/// 字母、状态拼错）在真机上表现为「后台永远不同步」，而普通的 analyze / test
/// 都不会发现——这些断言就是为它准备的。
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/background_sync_main.dart';
import 'package:remindsync/sync/background_sync_work.dart';

const String _androidDir =
    'android/app/src/main/kotlin/app/remindsync/remindsync';

String _source(String path) => File(path).readAsStringSync();

/// 取 Kotlin `const val NAME = "..."` 的字符串值。
String _kotlinConst(String source, String name) {
  final match = RegExp('const val $name\\s*=\\s*"([^"]*)"').firstMatch(source);
  expect(match, isNotNull, reason: 'Kotlin 里找不到 $name');
  return match!.group(1)!;
}

/// 取一个 Kotlin 函数体（从函数签名的 `{` 到配平的 `}`）。
String _functionBody(String source, String signature) {
  final start = source.indexOf(signature);
  expect(start, greaterThanOrEqualTo(0), reason: '找不到 $signature');
  final open = source.indexOf('{', start);
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    if (source[i] == '{') depth++;
    if (source[i] == '}') {
      depth--;
      if (depth == 0) return source.substring(open, i + 1);
    }
  }
  fail('$signature 的括号没有配平');
}

void main() {
  final worker = _source('$_androidDir/SyncCheckWorker.kt');
  final scheduler = _source('$_androidDir/SyncWorkScheduler.kt');
  final mainSource = _source('lib/main.dart');

  group('Dart 入口', () {
    test('入口函数写在 root library，名字与 Kotlin 逐字一致', () {
      expect(_kotlinConst(worker, 'DART_ENTRYPOINT'), 'backgroundSyncMain');
      // AOT 只认 root library（lib/main.dart）里这个带 pragma 的函数名。
      // 用正则而不是 contains：仓库在 Windows 上检出时是 CRLF。
      expect(
        mainSource,
        matches(RegExp(
          r"@pragma\('vm:entry-point'\)\s*\r?\n\s*void backgroundSyncMain\(\)",
        )),
      );
      // 实现放在 background_sync_main.dart，由 main.dart import 进来保证可达。
      expect(mainSource, contains("import 'background_sync_main.dart';"));
      expect(
        _source('lib/background_sync_main.dart'),
        contains('Future<void> runBackgroundSync()'),
      );
    });

    test('通道名两边一致', () {
      expect(_kotlinConst(worker, 'CHANNEL'), BackgroundSyncWork.channel.name);
    });

    test('结果状态两边逐字一致', () {
      final kotlinStatuses = <String, String>{
        'STATUS_DISABLED': BackgroundSyncStatus.disabled,
        'STATUS_SKIPPED': BackgroundSyncStatus.skipped,
        'STATUS_UNCHANGED': BackgroundSyncStatus.unchanged,
        'STATUS_SYNCED': BackgroundSyncStatus.synced,
        'STATUS_THROTTLED': BackgroundSyncStatus.throttled,
        'STATUS_NETWORK': BackgroundSyncStatus.network,
        'STATUS_FAILED': BackgroundSyncStatus.failed,
      };
      for (final entry in kotlinStatuses.entries) {
        expect(
          _kotlinConst(worker, entry.key),
          entry.value,
          reason: '${entry.key} 与 Dart 的 ${entry.value} 不一致',
        );
      }
      // 两边覆盖的是同一组状态：少一个，Kotlin 的 when 就会走到兜底分支。
      expect(kotlinStatuses.values.toSet(), BackgroundSyncStatus.all.toSet());
    });

    test('限流 → success，网络 → retry', () {
      // 语义靠 Kotlin 的 when 分支保证：限流绝不能重试，网络要重试。
      final whenStart = worker.indexOf('return when (result)');
      expect(whenStart, greaterThanOrEqualTo(0));
      final whenBlock = worker.substring(whenStart);
      final throttled = whenBlock.indexOf('STATUS_THROTTLED');
      final successAfterThrottle =
          whenBlock.indexOf('Result.success()', throttled);
      expect(successAfterThrottle, greaterThan(throttled),
          reason: '限流必须返回 Result.success()');
      final network = whenBlock.indexOf('STATUS_NETWORK');
      expect(network, greaterThan(throttled));
      expect(whenBlock.indexOf('Result.retry()', network),
          greaterThan(network), reason: '网络受限必须返回 Result.retry()');
    });
  });

  group('开关决定排程', () {
    test('关掉时只 cancel、不 enqueue', () {
      final body = _functionBody(scheduler, 'fun apply(');
      final enabled = body.indexOf('if (enabled)');
      final enqueue = body.indexOf('enqueueUniquePeriodicWork');
      final otherwise = body.indexOf('} else {');
      final cancel = body.indexOf('cancelUniqueWork');
      expect(enabled, greaterThanOrEqualTo(0), reason: 'apply 必须按开关分支');
      expect(enqueue, greaterThan(enabled),
          reason: 'enqueue 必须在 if (enabled) 里面');
      expect(otherwise, greaterThan(enqueue));
      expect(cancel, greaterThan(otherwise),
          reason: '开关关掉时必须 cancelUniqueWork，否则 15 分钟后还会跑一次');
    });

    test('周期 15 分钟、要求联网、唯一任务用 KEEP', () {
      expect(
        scheduler,
        contains(
            'PeriodicWorkRequestBuilder<SyncCheckWorker>(15, TimeUnit.MINUTES)'),
      );
      expect(scheduler, contains('NetworkType.CONNECTED'));
      expect(scheduler, contains('ExistingPeriodicWorkPolicy.KEEP'));
    });

    test('任务真正跑之前还会再检查一次开关', () {
      expect(
        worker,
        contains('if (!SyncWorkScheduler.isEnabled(applicationContext))'),
      );
    });
  });

  group('Dart 把开关发给原生', () {
    testWidgets('关掉时发 enabled=false', (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(BackgroundSyncWork.channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(BackgroundSyncWork.channel, null);
      });

      await BackgroundSyncWork.setEnabled(false);

      expect(calls, hasLength(1));
      expect(calls.single.method, BackgroundSyncWork.setEnabledMethod);
      expect(calls.single.arguments, <String, Object?>{'enabled': false});
    });
  });
}

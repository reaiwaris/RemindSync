/// 应用内更新：下载进度、取消、失败兜底，以及安装桥的结果映射。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:remindsync/data/apk_update.dart';

/// 一个可以手动推进的 HTTP 客户端：把 [StreamController] 当成响应体。
class _FakeClient extends http.BaseClient {
  _FakeClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late String targetPath;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('remindsync_apk_test_');
    targetPath = '${temp.path}${Platform.pathSeparator}RemindSync-1.99.0.apk';
  });

  tearDown(() async {
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  /// 轮询等一个异步副作用发生（下载器要等文件系统、事件循环各跑几轮）。
  Future<void> waitUntil(
    bool Function() condition, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!condition()) {
      if (DateTime.now().isAfter(deadline)) {
        fail('等不到预期状态（超时 ${timeout.inMilliseconds}ms）');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<ApkDownloadResult> download(
    http.Client client, {
    void Function(int percent)? onProgress,
    DownloadCancellation? cancellation,
    Duration? idleTimeout,
  }) {
    return ApkDownloader(
      client: client,
      idleTimeout: idleTimeout ?? const Duration(seconds: 5),
    ).download(
      url: Uri.parse('https://gitee.com/x/RemindSync-1.99.0.apk'),
      targetPath: targetPath,
      onProgress: onProgress ?? (_) {},
      cancellation: cancellation ?? DownloadCancellation(),
    );
  }

  group('APK 下载', () {
    test('进度按 content-length 报 0 → 50 → 100，文件字节完整', () async {
      final controller = StreamController<List<int>>();
      final percents = <int>[];
      final future = download(
        _FakeClient(
          (_) async => http.StreamedResponse(
            controller.stream,
            200,
            contentLength: 4,
          ),
        ),
        onProgress: percents.add,
      );

      controller.add([1, 2]);
      await Future<void>.delayed(Duration.zero);
      controller.add([3, 4]);
      await controller.close();

      final result = await future;
      expect(result.status, ApkDownloadStatus.completed);
      expect(result.filePath, targetPath);
      expect(result.receivedBytes, 4);
      expect(percents.first, 0);
      expect(percents, containsAllInOrder([0, 50, 100]));
      expect(await File(targetPath).length(), 4);
    });

    test('取消会立刻中止，并删掉半截 APK', () async {
      final controller = StreamController<List<int>>();
      final percents = <int>[];
      final cancellation = DownloadCancellation();
      final future = download(
        _FakeClient(
          (_) async => http.StreamedResponse(
            controller.stream,
            200,
            contentLength: 100,
          ),
        ),
        onProgress: percents.add,
        cancellation: cancellation,
      );

      controller.add(List<int>.filled(10, 1));
      await waitUntil(() => percents.contains(10));

      cancellation.cancel();
      final result = await future;
      expect(result.status, ApkDownloadStatus.cancelled);
      expect(File(targetPath).existsSync(), isFalse,
          reason: '取消后不该把半截安装包留在磁盘上');

      final before = percents.length;
      controller.add(List<int>.filled(10, 1));
      await Future<void>.delayed(Duration.zero);
      expect(percents.length, before, reason: '取消后进度回调必须停下');
      await controller.close();
    });

    test('HTTP 500 收口成 http 失败，不抛异常', () async {
      final result = await download(
        _FakeClient(
          (_) async => http.StreamedResponse(
            const Stream<List<int>>.empty(),
            500,
          ),
        ),
      );

      expect(result.status, ApkDownloadStatus.failed);
      expect(result.failure, ApkDownloadFailure.http);
      expect(File(targetPath).existsSync(), isFalse);
    });

    test('数据流报错收口成 network 失败', () async {
      final controller = StreamController<List<int>>();
      final future = download(
        _FakeClient(
          (_) async => http.StreamedResponse(
            controller.stream,
            200,
            contentLength: 100,
          ),
        ),
      );

      controller.addError(const SocketException('offline'));
      final result = await future;
      expect(result.status, ApkDownloadStatus.failed);
      expect(result.failure, ApkDownloadFailure.network);
      expect(File(targetPath).existsSync(), isFalse);
    });

    test('长时间没有数据算超时，并删掉半截文件', () async {
      final controller = StreamController<List<int>>();
      final future = download(
        _FakeClient(
          (_) async => http.StreamedResponse(
            controller.stream,
            200,
            contentLength: 100,
          ),
        ),
        idleTimeout: const Duration(milliseconds: 30),
      );

      final result = await future;
      expect(result.status, ApkDownloadStatus.failed);
      expect(result.failure, ApkDownloadFailure.timeout);
      expect(File(targetPath).existsSync(), isFalse);
      await controller.close();
    });

    test('写盘失败收口成 storage 失败', () async {
      // 让 parent 是一个普通文件：create(recursive: true) 必然失败。
      final blocker = File('${temp.path}${Platform.pathSeparator}blocker');
      await blocker.writeAsString('x');
      targetPath = '${blocker.path}${Platform.pathSeparator}RemindSync.apk';

      final result = await download(
        _FakeClient(
          (_) async => http.StreamedResponse(
            Stream<List<int>>.value(const [1, 2, 3, 4]),
            200,
            contentLength: 4,
          ),
        ),
      );

      expect(result.status, ApkDownloadStatus.failed);
      expect(result.failure, ApkDownloadFailure.storage);
    });
  });

  group('ApkBridge', () {
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ApkBridge.channel, null);
    });

    test('文件名带版本号', () {
      expect(
        const ApkBridge().fileNameFor('1.99.0'),
        'RemindSync-1.99.0.apk',
      );
    });

    test('downloadPath / install 的通道参数与结果映射', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ApkBridge.channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'downloadPath' => '/data/x/RemindSync-1.99.0.apk',
          'install' => 'needs_permission',
          _ => null,
        };
      });

      const bridge = ApkBridge();
      expect(await bridge.downloadPath('RemindSync-1.99.0.apk'),
          '/data/x/RemindSync-1.99.0.apk');
      expect(await bridge.install('/data/x/RemindSync-1.99.0.apk'),
          ApkInstallOutcome.needsPermission);

      expect(calls[0].method, 'downloadPath');
      expect(calls[0].arguments, {'fileName': 'RemindSync-1.99.0.apk'});
      expect(calls[1].method, 'install');
      expect(calls[1].arguments, {'path': '/data/x/RemindSync-1.99.0.apk'});
    });

    test('安装器说 opened / 未知结果 / 没有原生侧时的映射', () async {
      const bridge = ApkBridge();

      for (final entry in {
        'opened': ApkInstallOutcome.opened,
        'no_activity': ApkInstallOutcome.unavailable,
        'failed': ApkInstallOutcome.unavailable,
      }.entries) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(ApkBridge.channel, (_) async => entry.key);
        expect(await bridge.install('/x.apk'), entry.value);
      }

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ApkBridge.channel, null);
      expect(await bridge.install('/x.apk'), ApkInstallOutcome.unavailable);
      expect(await bridge.downloadPath('x.apk'), isNull);
    });
  });
}

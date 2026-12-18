import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'apk_file.dart';

/// 应用内更新：下载 APK → 交给系统安装器。
///
/// 这里只放「能脱离界面单独测」的部分：
///
/// * [ApkDownloader]：流式下载，边下边报 0–100%，可取消，超时/断网/写盘失败
///   都收口成 [ApkDownloadResult]，不往界面抛异常；
/// * [ApkBridge]：一条 MethodChannel，向原生要落盘路径、把 APK 交给安装器；
/// * [waitForAppResume]：跳去「安装未知应用」设置后，等用户回来再装一次。
///
/// 真正把文件写到哪、安装 Intent 怎么发，见 Kotlin 的 `ApkInstaller`。

/// 建立连接最多等多久。连不上就当作下载失败。
const Duration apkConnectTimeout = Duration(seconds: 20);

/// 连接建立后，最多多久没收到任何数据就判定超时。
///
/// 不用「整次下载最多几分钟」：APK 大小和网速差别太大，慢速网络下强行掐断
/// 反而更糟。这里只看「有没有在动」。
const Duration apkIdleTimeout = Duration(seconds: 45);

/// 下载结果。
enum ApkDownloadStatus { completed, cancelled, failed }

/// 下载失败的分类。界面按它给不同的人话提示。
enum ApkDownloadFailure {
  /// 连接或传输超时。
  timeout,

  /// 断网、连接被重置、流报错。
  network,

  /// 服务器返回了非 2xx。
  http,

  /// 本地写文件失败（没有空间 / 没有权限 / 目录不可用）。
  storage,

  /// 服务器返回了 0 字节。
  empty,
}

/// 一次下载的结果；取消也算一种明确结果，不当异常。
@immutable
class ApkDownloadResult {
  const ApkDownloadResult._(
    this.status, {
    this.filePath,
    this.failure,
    this.receivedBytes = 0,
  });

  const ApkDownloadResult.completed(String filePath, int receivedBytes)
      : this._(
          ApkDownloadStatus.completed,
          filePath: filePath,
          receivedBytes: receivedBytes,
        );

  const ApkDownloadResult.cancelled() : this._(ApkDownloadStatus.cancelled);

  const ApkDownloadResult.failed(ApkDownloadFailure failure)
      : this._(ApkDownloadStatus.failed, failure: failure);

  final ApkDownloadStatus status;

  /// 下载完成时的本地绝对路径。
  final String? filePath;

  /// 失败原因；只有 [ApkDownloadStatus.failed] 时非空。
  final ApkDownloadFailure? failure;

  /// 实际写盘字节数。
  final int receivedBytes;

  bool get isCompleted => status == ApkDownloadStatus.completed;
  bool get isCancelled => status == ApkDownloadStatus.cancelled;
  bool get isFailed => status == ApkDownloadStatus.failed;
}

/// 下载取消开关。
///
/// 下载器监听 [whenCancelled]：一取消就断开数据流、关文件、删掉半截 APK，
/// 不会把半个安装包留在磁盘上。
class DownloadCancellation {
  final Completer<void> _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;

  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}

/// APK 下载器。
///
/// [client] / 超时都只给测试注入用；传 null 时自己建一个 http.Client，
/// 并在结束时关掉。
class ApkDownloader {
  ApkDownloader({
    http.Client? client,
    this.connectTimeout = apkConnectTimeout,
    this.idleTimeout = apkIdleTimeout,
  }) : _client = client;

  final http.Client? _client;
  final Duration connectTimeout;
  final Duration idleTimeout;

  /// 流式下载 [url] 到 [targetPath]。
  ///
  /// * [onProgress] 收到 0–100 的整数百分比（不知道总大小时只报 0 和 100）；
  /// * [cancellation] 取消后立刻结束并删除半截文件；
  /// * 任何异常都收口成 [ApkDownloadResult.failed]，不抛给调用方。
  Future<ApkDownloadResult> download({
    required Uri url,
    required String targetPath,
    required void Function(int percent) onProgress,
    required DownloadCancellation cancellation,
  }) async {
    // 浏览器里没有可写的应用目录，也没有安装 APK 的能力：不发起下载。
    if (kIsWeb) return const ApkDownloadResult.failed(ApkDownloadFailure.storage);
    final client = _client ?? http.Client();
    ApkFileWriter? sink;
    StreamSubscription<List<int>>? subscription;
    var received = 0;
    var lastPercent = 0;

    try {
      final request = http.Request('GET', url)
        ..headers['Accept'] = 'application/octet-stream';
      // 连接阶段也允许取消：不等 20 秒超时，用户点「取消」立刻结束。
      final sendFuture = client.send(request);
      final response = await Future.any<http.StreamedResponse?>([
        sendFuture.timeout(connectTimeout),
        cancellation.whenCancelled.then<http.StreamedResponse?>((_) => null),
      ]);

      if (response == null) {
        // 取消时连接可能稍后才成功：把响应体丢掉，不能让它挂在后台。
        unawaited(sendFuture.then<void>(
          (lateResponse) => lateResponse.stream.drain<void>(),
          onError: (_) {},
        ));
        return const ApkDownloadResult.cancelled();
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>();
        return const ApkDownloadResult.failed(ApkDownloadFailure.http);
      }
      if (cancellation.isCancelled) {
        return const ApkDownloadResult.cancelled();
      }

      sink = await openApkFileWriter(targetPath);
      onProgress(0);

      final total = response.contentLength ?? -1;
      final finished = Completer<void>();
      Object? streamError;
      StackTrace? streamStack;

      subscription = response.stream.timeout(idleTimeout).listen(
        (chunk) {
          if (cancellation.isCancelled) return;
          sink?.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final percent = (received * 100 ~/ total).clamp(0, 100);
            if (percent != lastPercent) {
              lastPercent = percent;
              onProgress(percent);
            }
          }
        },
        onDone: () {
          if (!finished.isCompleted) finished.complete();
        },
        onError: (Object error, StackTrace stack) {
          streamError = error;
          streamStack = stack;
          if (!finished.isCompleted) finished.complete();
        },
        cancelOnError: true,
      );

      // 取消要立刻生效：数据流卡住时也把完成信号放出来。
      unawaited(cancellation.whenCancelled.then((_) async {
        await subscription?.cancel();
        if (!finished.isCompleted) finished.complete();
      }));

      await finished.future;
      // 关掉写入器后还要能删掉半截文件，所以先把句柄留一份再清空 sink。
      final writer = sink;
      await _closeQuietly(sink);
      sink = null;

      if (cancellation.isCancelled) {
        await _deleteQuietly(writer);
        return const ApkDownloadResult.cancelled();
      }
      if (streamError != null) {
        await _deleteQuietly(writer);
        debugPrint('apk download stream failed: $streamError\n$streamStack');
        return ApkDownloadResult.failed(
          streamError is TimeoutException
              ? ApkDownloadFailure.timeout
              : ApkDownloadFailure.network,
        );
      }
      if (received <= 0) {
        await _deleteQuietly(writer);
        return const ApkDownloadResult.failed(ApkDownloadFailure.empty);
      }

      onProgress(100);
      return ApkDownloadResult.completed(targetPath, received);
    } on TimeoutException {
      await _closeQuietly(sink);
      await _deleteQuietly(sink);
      sink = null;
      return const ApkDownloadResult.failed(ApkDownloadFailure.timeout);
    } on ApkStorageFailure catch (error) {
      await _closeQuietly(sink);
      await _deleteQuietly(sink);
      sink = null;
      debugPrint('apk download write failed: $error');
      return const ApkDownloadResult.failed(ApkDownloadFailure.storage);
    } on Object catch (error) {
      await _closeQuietly(sink);
      await _deleteQuietly(sink);
      sink = null;
      debugPrint('apk download failed: $error');
      return const ApkDownloadResult.failed(ApkDownloadFailure.network);
    } finally {
      await _closeQuietly(sink);
      if (_client == null) client.close();
    }
  }
}

Future<void> _closeQuietly(ApkFileWriter? sink) async {
  if (sink == null) return;
  try {
    await sink.close();
  } on Object {
    // 已经关过 / 磁盘已断开：没有可补救的。
  }
}

Future<void> _deleteQuietly(ApkFileWriter? sink) async {
  if (sink == null) return;
  try {
    await sink.delete();
  } on Object {
    // 删不掉就留给系统清理缓存目录，不能因此让下载流程变成异常。
  }
}

/// 「安装」的三种外部结果。
enum ApkInstallOutcome {
  /// 系统安装界面已拉起。
  opened,

  /// Android 8+ 还没允许「安装未知应用」：原生已经跳到设置页，回来后重试。
  needsPermission,

  /// 文件不存在 / 系统没有安装器 / 拉起失败：界面退回到「打开下载页」。
  unavailable,
}

/// 与 Kotlin 侧 `ApkInstaller.CHANNEL` 逐字一致。
class ApkBridge {
  const ApkBridge();

  static const MethodChannel channel = MethodChannel('app.remindsync/apk');

  /// 向原生要一个可写的 APK 路径（应用外部私有目录，卸载即清）。
  String fileNameFor(String version) => 'RemindSync-$version.apk';

  Future<String?> downloadPath(String fileName) async {
    if (kIsWeb) return null;
    try {
      return await channel.invokeMethod<String>(
        'downloadPath',
        <String, String>{'fileName': fileName},
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('apk path failed: $error');
      return null;
    } on Object catch (error) {
      debugPrint('apk path failed: $error');
      return null;
    }
  }

  Future<ApkInstallOutcome> install(String path) async {
    if (kIsWeb) return ApkInstallOutcome.unavailable;
    try {
      final outcome = await channel.invokeMethod<String>(
        'install',
        <String, String>{'path': path},
      );
      return switch (outcome) {
        'opened' => ApkInstallOutcome.opened,
        'needs_permission' => ApkInstallOutcome.needsPermission,
        _ => ApkInstallOutcome.unavailable,
      };
    } on MissingPluginException {
      return ApkInstallOutcome.unavailable;
    } on PlatformException catch (error) {
      debugPrint('apk install failed: $error');
      return ApkInstallOutcome.unavailable;
    } on Object catch (error) {
      debugPrint('apk install failed: $error');
      return ApkInstallOutcome.unavailable;
    }
  }
}

/// 等应用从后台回到前台（用户刚去「安装未知应用」设置里点了允许）。
///
/// 返回 true 表示回来了；[timeout] 内没回来返回 false，调用方据此收尾，
/// 不会一直挂着一个 await。
Future<bool> waitForAppResume({
  Duration timeout = const Duration(minutes: 3),
}) {
  final binding = WidgetsBinding.instance;
  final completer = Completer<bool>();
  late _AppResumeObserver observer;
  Timer? timer;

  void finish(bool resumed) {
    if (completer.isCompleted) return;
    timer?.cancel();
    binding.removeObserver(observer);
    completer.complete(resumed);
  }

  observer = _AppResumeObserver(() => finish(true));
  binding.addObserver(observer);
  timer = Timer(timeout, () => finish(false));
  return completer.future;
}

class _AppResumeObserver extends WidgetsBindingObserver {
  _AppResumeObserver(this.onResume);

  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}

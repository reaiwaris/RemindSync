import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/apk_update.dart';
import 'package:remindsync/data/app_update.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假原生桥：不碰 MethodChannel，只记住安装过哪些路径。
class _FakeBridge extends ApkBridge {
  _FakeBridge({this.installOutcome = ApkInstallOutcome.opened});

  final ApkInstallOutcome installOutcome;
  final List<String> installed = <String>[];
  var pathCalls = 0;

  @override
  Future<String?> downloadPath(String fileName) async {
    pathCalls++;
    return '/fake/$fileName';
  }

  @override
  Future<ApkInstallOutcome> install(String path) async {
    installed.add(path);
    return installOutcome;
  }
}

/// 假下载器：`immediate` 直接返回结果；否则挂起，由测试推进进度 / 取消。
class _FakeDownloader extends ApkDownloader {
  _FakeDownloader({this.immediate, this.progress = const []});

  final ApkDownloadResult? immediate;
  final List<int> progress;

  final Completer<ApkDownloadResult> _done = Completer<ApkDownloadResult>();
  DownloadCancellation? cancellation;

  @override
  Future<ApkDownloadResult> download({
    required Uri url,
    required String targetPath,
    required void Function(int percent) onProgress,
    required DownloadCancellation cancellation,
  }) {
    this.cancellation = cancellation;
    for (final percent in progress) {
      onProgress(percent);
    }
    if (immediate != null) {
      return Future<ApkDownloadResult>.value(immediate);
    }
    cancellation.whenCancelled.then((_) {
      if (!_done.isCompleted) {
        _done.complete(const ApkDownloadResult.cancelled());
      }
    });
    return _done.future;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appLocale.value = AppLocale.zhHans;
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  SettingsScreen buildScreen({
    Future<UpdateCheckResult> Function()? onCheckUpdate,
    Future<bool> Function(String url)? onOpenUrl,
    ApkBridge? apkBridge,
    ApkDownloader? apkDownloader,
  }) {
    return SettingsScreen(
      onOpenData: () {},
      taskCount: 3,
      openCount: 2,
      overdueCount: 1,
      notificationsAllowed: true,
      exactAlarmAllowed: true,
      onCheckUpdate: onCheckUpdate,
      onOpenUrl: onOpenUrl,
      apkBridge: apkBridge,
      apkDownloader: apkDownloader,
    );
  }

  const releaseUrl =
      'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.85.15';
  const apkUrl =
      'https://gitee.com/warisablimit/RemindSync/releases/download/v1.85.15/RemindSync-1.85.15.apk';

  UpdateCheckResult releaseWithApk() => const UpdateCheckResult.updateAvailable(
        currentVersion: '1.85.14',
        latestVersion: '1.85.15',
        downloadUrl: releaseUrl,
        apkUrl: apkUrl,
      );

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openAbout(WidgetTester tester) async {
    await tapVisible(tester, find.text('关于'));
  }

  testWidgets('进设置页自动查一次；「检查更新」按钮再查一次', (tester) async {
    usePhoneViewport(tester);
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(onCheckUpdate: () async {
        calls++;
        return const UpdateCheckResult.upToDate(
          currentVersion: '1.85.14',
          latestVersion: '1.85.14',
        );
      }),
    ));
    await tester.pumpAndSettle();

    // 打开设置页就查一次有没有新版本：查了，红点才有意义。
    expect(calls, 1);

    await openAbout(tester);
    // 展开「关于」本身不会再发请求。
    expect(calls, 1);
    expect(find.text('检查更新'), findsOneWidget);

    await tapVisible(tester, find.text('检查更新'));
    expect(calls, 2);
    expect(find.text('已是最新版本（当前 1.85.14）'), findsOneWidget);
  });

  testWidgets('发现新版本：「关于」那一行箭头左边亮一个小红点', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.updateAvailable(
          currentVersion: '1.85.14',
          latestVersion: '1.85.15',
          downloadUrl: releaseUrl,
          apkUrl: apkUrl,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final dot = find.byKey(const ValueKey('settings_new_version_dot'));
    expect(dot, findsOneWidget);

    // 红点要在**最右侧那个向下箭头**的左边，不是随便塞在行里。
    final chevron = find.descendant(
      of: find.byType(SettingsRow),
      matching: find.byIcon(Icons.arrow_forward_ios_rounded),
    );
    expect(chevron, findsWidgets);
    final dotRect = tester.getRect(dot.first);
    final chevronRect = tester.getRect(chevron.first);
    expect(dotRect.right, lessThan(chevronRect.left));
  });

  testWidgets('已是最新版本时没有红点', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.upToDate(
          currentVersion: '1.85.14',
          latestVersion: '1.85.14',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings_new_version_dot')), findsNothing);
  });

  testWidgets('有新版且带 APK 资产：三个按钮，「打开下载页」传对地址', (tester) async {
    usePhoneViewport(tester);
    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => releaseWithApk(),
        onOpenUrl: (url) async {
          opened = url;
          return true;
        },
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));

    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('当前 1.85.14 → 最新 1.85.15'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    expect(find.text('打开下载页'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);

    await tester.tap(find.text('打开下载页'));
    await tester.pumpAndSettle();

    expect(opened, releaseUrl);
    expect(find.text('发现新版本'), findsNothing);
  });

  testWidgets('release 里没有 APK 资产：不出现「立即更新」，回退下载页', (tester) async {
    usePhoneViewport(tester);
    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.updateAvailable(
          currentVersion: '1.85.14',
          latestVersion: '1.85.15',
          downloadUrl: releaseUrl,
          // 故意不带 apkUrl。
        ),
        onOpenUrl: (url) async {
          opened = url;
          return true;
        },
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));

    expect(find.text('立即更新'), findsNothing);
    expect(find.text('打开下载页'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);

    await tester.tap(find.text('打开下载页'));
    await tester.pumpAndSettle();
    expect(opened, releaseUrl);
  });

  testWidgets('「立即更新」：进度框显示百分比，取消后中止并提示', (tester) async {
    usePhoneViewport(tester);
    final downloader = _FakeDownloader(progress: const [43]);
    final bridge = _FakeBridge();
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => releaseWithApk(),
        apkBridge: bridge,
        apkDownloader: downloader,
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));
    await tester.tap(find.text('立即更新'));
    await tester.pump();
    await tester.pump();

    expect(find.text('正在下载 43%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(downloader.cancellation, isNotNull);
    expect(downloader.cancellation!.isCancelled, isFalse);
    expect(bridge.pathCalls, 1);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(downloader.cancellation!.isCancelled, isTrue);
    expect(find.text('正在下载 43%'), findsNothing);
    expect(find.text('已取消下载'), findsOneWidget);
  });

  testWidgets('下载失败：人话提示 + 「打开下载页」兜底', (tester) async {
    usePhoneViewport(tester);
    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => releaseWithApk(),
        apkBridge: _FakeBridge(),
        apkDownloader: _FakeDownloader(
          immediate: const ApkDownloadResult.failed(ApkDownloadFailure.timeout),
        ),
        onOpenUrl: (url) async {
          opened = url;
          return true;
        },
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();

    expect(find.text('下载失败'), findsOneWidget);
    expect(find.textContaining('下载超时'), findsOneWidget);
    expect(find.text('打开下载页'), findsOneWidget);

    await tester.tap(find.text('打开下载页'));
    await tester.pumpAndSettle();

    expect(opened, releaseUrl);
    expect(find.text('下载失败'), findsNothing);
  });

  testWidgets('下载完成会交给安装桥；安装界面拉不起来时回退下载页', (tester) async {
    usePhoneViewport(tester);
    String? opened;
    final bridge = _FakeBridge(installOutcome: ApkInstallOutcome.unavailable);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => releaseWithApk(),
        apkBridge: bridge,
        apkDownloader: _FakeDownloader(
          immediate:
              const ApkDownloadResult.completed('/fake/RemindSync-1.85.15.apk', 10),
        ),
        onOpenUrl: (url) async {
          opened = url;
          return true;
        },
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();

    expect(bridge.installed, ['/fake/RemindSync-1.85.15.apk']);
    expect(find.text('无法启动安装'), findsOneWidget);
    expect(find.text('打开下载页'), findsOneWidget);

    await tester.tap(find.text('打开下载页'));
    await tester.pumpAndSettle();
    expect(opened, releaseUrl);
  });

  testWidgets('有新版时点「稍后」只关弹窗，不打开浏览器', (tester) async {
    usePhoneViewport(tester);
    var openCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.updateAvailable(
          currentVersion: '1.85.14',
          latestVersion: '1.85.15',
          downloadUrl: 'https://gitee.com/warisablimit/RemindSync/releases',
        ),
        onOpenUrl: (_) async {
          openCalls++;
          return true;
        },
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    expect(openCalls, 0);
    expect(find.text('发现新版本'), findsNothing);
  });

  testWidgets('接口失败给一句人话，不抛异常也不卡界面', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.failed(
          currentVersion: '1.85.14',
          failure: UpdateFailure.offline,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));

    // 连不上就说「连不上」，不再是一句笼统的「检查失败，请稍后重试」。
    expect(find.text('连不上更新服务器，检查一下网络再试'), findsOneWidget);
    // 还能继续点，说明页面没有卡在「检查中」。
    expect(find.text('检查更新'), findsOneWidget);
  });

  testWidgets('超时：说「没响应（超时）」', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.failed(
          currentVersion: '1.85.14',
          failure: UpdateFailure.timeout,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));

    expect(find.text('更新服务器没响应（超时），稍后再试'), findsOneWidget);
  });

  testWidgets('状态码异常：把码报出来', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.failed(
          currentVersion: '1.85.14',
          failure: UpdateFailure.badStatus,
          statusCode: 503,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));

    expect(find.text('更新服务器返回 503，稍后再试'), findsOneWidget);
  });

  testWidgets('内容看不懂：说「看不懂」', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.failed(
          currentVersion: '1.85.14',
          failure: UpdateFailure.badResponse,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));

    expect(find.text('更新服务器返回的内容看不懂，稍后再试'), findsOneWidget);
  });

  testWidgets('注入实现直接抛异常时也只提示检查失败', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => throw StateError('boom'),
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));

    // 注入实现炸了也要落到「连不上」这一档，而不是白屏或卡住。
    expect(find.text('连不上更新服务器，检查一下网络再试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('浏览器打不开时 toast 出地址兜底', (tester) async {
    usePhoneViewport(tester);
    const releaseUrl =
        'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.85.15';
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.updateAvailable(
          currentVersion: '1.85.14',
          latestVersion: '1.85.15',
          downloadUrl: releaseUrl,
        ),
        onOpenUrl: (_) async => false,
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));
    await tester.tap(find.text('打开下载页'));
    await tester.pumpAndSettle();

    expect(find.text('没能打开浏览器，请手动访问 $releaseUrl'), findsOneWidget);
  });
}

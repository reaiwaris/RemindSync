import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/app_update.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    );
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openAbout(WidgetTester tester) async {
    await tapVisible(tester, find.text('关于'));
  }

  testWidgets('「检查更新」只在点击时请求，已是最新时提示当前版本', (tester) async {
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

    await openAbout(tester);
    // 展开「关于」本身不应该发请求——没有自动检查。
    expect(calls, 0);
    expect(find.text('检查更新'), findsOneWidget);

    await tapVisible(tester, find.text('检查更新'));
    expect(calls, 1);
    expect(find.text('已是最新版本（当前 1.85.14）'), findsOneWidget);
  });

  testWidgets('有新版时弹出「当前 → 最新」和两个按钮，「打开下载页」传对地址', (tester) async {
    usePhoneViewport(tester);
    String? opened;
    const releaseUrl =
        'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.85.15';
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.updateAvailable(
          currentVersion: '1.85.14',
          latestVersion: '1.85.15',
          downloadUrl: releaseUrl,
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

    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('当前 1.85.14 → 最新 1.85.15'), findsOneWidget);
    expect(find.text('打开下载页'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);

    await tester.tap(find.text('打开下载页'));
    await tester.pumpAndSettle();

    expect(opened, releaseUrl);
    expect(find.text('发现新版本'), findsNothing);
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
        onCheckUpdate: () async =>
            const UpdateCheckResult.failed(currentVersion: '1.85.14'),
      ),
    ));
    await tester.pumpAndSettle();

    await openAbout(tester);
    await tapVisible(tester, find.text('检查更新'));

    expect(find.text('检查失败，请稍后重试'), findsOneWidget);
    // 还能继续点，说明页面没有卡在「检查中」。
    expect(find.text('检查更新'), findsOneWidget);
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

    expect(find.text('检查失败，请稍后重试'), findsOneWidget);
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

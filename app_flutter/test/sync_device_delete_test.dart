/// 同步页的设备列表：**别的设备**可以从列表里删掉，本机不行。
///
/// 删的只是网盘上那条在场记录（`presence/<派生名>`），不是吊销——对方手上的钥匙
/// 仍然有效。所以按钮只出现在别的设备那一行，并且点之前有一次说明性的确认。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/sync/sync_engine.dart';
import 'package:remindsync/sync/sync_settings.dart';
import 'package:remindsync/ui/settings_screen.dart';

SyncDevice _device(String id, String name,
        {String platform = 'windows', bool isCurrent = false}) =>
    SyncDevice(
      deviceId: id,
      name: name,
      platform: platform,
      lastSeenAt: DateTime.now().subtract(const Duration(minutes: 2)),
      isCurrent: isCurrent,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    appLocale.value = AppLocale.zhHans;
    AppPrefs.compact = false;
  });

  Future<void> pumpSyncPage(
    WidgetTester tester, {
    required List<SyncDevice> devices,
    required Future<void> Function(SyncDevice) forget,
  }) async {
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        onOpenData: () {},
        taskCount: 0,
        openCount: 0,
        overdueCount: 0,
        notificationsAllowed: true,
        exactAlarmAllowed: true,
        openSyncOnStart: true,
        initialSettings: const SyncSettings(
          url: 'https://dav.example.com/dav/',
          username: 'u',
          password: 'p',
          root: 'remindsync',
          credential: 'alpha beta gamma',
        ),
        loadDevices: () async => devices,
        forgetDevice: forget,
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('只有别的设备带删除按钮，本机没有', (tester) async {
    final forgotten = <String>[];
    await pumpSyncPage(
      tester,
      devices: [
        _device('other', '办公室电脑'),
        _device('me', '我的手机', platform: 'android', isCurrent: true),
      ],
      forget: (device) async => forgotten.add(device.deviceId),
    );

    expect(find.text('办公室电脑'), findsOneWidget);
    expect(find.text('我的手机'), findsOneWidget);
    // 「这台设备」只标一次（本机那行）。
    expect(find.text('这台设备'), findsOneWidget);
    // 删除按钮只有一个：本机那行不该有。
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
  });

  testWidgets('点删除要确认；确认后回调那一台设备', (tester) async {
    final forgotten = <String>[];
    await pumpSyncPage(
      tester,
      devices: [
        _device('other', '办公室电脑'),
        _device('me', '我的手机', platform: 'android', isCurrent: true),
      ],
      forget: (device) async => forgotten.add(device.deviceId),
    );

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // 确认框说清楚「这不是吊销」。
    expect(find.text('从设备列表里删除？'), findsOneWidget);
    expect(find.textContaining('这不是吊销'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(forgotten, ['other']);
  });

  testWidgets('取消就不删', (tester) async {
    final forgotten = <String>[];
    await pumpSyncPage(
      tester,
      devices: [_device('other', '办公室电脑')],
      forget: (device) async => forgotten.add(device.deviceId),
    );

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(forgotten, isEmpty);
  });
}

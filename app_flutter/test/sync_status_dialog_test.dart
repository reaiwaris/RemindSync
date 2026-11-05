import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/sync/sync_engine.dart';
import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/ui/sync_status_dialog.dart';

SyncDevice _device(String id, String name,
    {String platform = 'windows', bool isCurrent = false}) {
  return SyncDevice(
    deviceId: id,
    name: name,
    platform: platform,
    lastSeenAt: DateTime.now().subtract(const Duration(hours: 2)),
    isCurrent: isCurrent,
  );
}

void main() {
  test('the badge cloud follows the state of the sync', () {
    // Nothing set up yet: the cloud carries an alarm.
    expect(
      syncIconFor(
          configured: false, syncing: false, failed: false, everSynced: false),
      AppIcons.cloudAlert,
    );
    // A sync that did not go through: the same alarm.
    expect(
      syncIconFor(
          configured: true, syncing: false, failed: true, everSynced: true),
      AppIcons.cloudAlert,
    );
    // A sync in flight: the arrow points into the cloud.
    expect(
      syncIconFor(
          configured: true, syncing: true, failed: false, everSynced: true),
      AppIcons.cloudUpload,
    );
    // Never synced: the arrow points out of the cloud.
    expect(
      syncIconFor(
          configured: true, syncing: false, failed: false, everSynced: false),
      AppIcons.cloudSync,
    );
    // All in sync: a tick.
    expect(
      syncIconFor(
          configured: true, syncing: false, failed: false, everSynced: true),
      AppIcons.cloudCheck,
    );
  });

  testWidgets('the dialog names the device and lists the others as cards',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSyncStatusDialog(
                context,
                deviceName: '我的手机',
                readStatus: () => const SyncStatus(
                  label: '已同步 · 14:30',
                  detail: '拉取 3 条，推送 1 条',
                  lastSyncAt: null,
                ),
                loadDevices: () async => [
                  _device('a', '办公室电脑'),
                  _device('b', '我的手机', platform: 'android', isCurrent: true),
                ],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    // This device and its state.
    expect(find.text('云同步'), findsOneWidget);
    expect(find.text('已同步 · 14:30'), findsOneWidget);
    expect(find.text('我的手机'), findsOneWidget);
    expect(find.text('本机'), findsOneWidget);

    // The other device is a card of its own, with its platform and its age.
    expect(find.text('办公室电脑'), findsOneWidget);
    expect(find.textContaining('Windows'), findsOneWidget);
    expect(find.textContaining('小时前'), findsOneWidget);
  });

  testWidgets('the dialog shows the basics: drive, folder and key',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSyncStatusDialog(
                context,
                deviceName: '我的手机',
                readStatus: () => const SyncStatus(
                  label: '已同步 · 22:50',
                  server: 'dav.jianguoyun.com',
                  folder: 'remindsync',
                  keyState: '已解锁 · 3F2A-9C41',
                ),
                loadDevices: () async => const [],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    // 状态之外还有配置：和哪个网盘说话、目录叫什么、钥匙有没有握在手里。
    expect(find.text('网盘'), findsOneWidget);
    expect(find.text('dav.jianguoyun.com'), findsOneWidget);
    expect(find.text('同步目录'), findsOneWidget);
    expect(find.text('remindsync'), findsOneWidget);
    expect(find.text('同步密钥'), findsOneWidget);
    expect(find.text('已解锁 · 3F2A-9C41'), findsOneWidget);
  });

  testWidgets('an empty device list says so', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSyncStatusDialog(
                context,
                deviceName: '我的手机',
                readStatus: () => const SyncStatus(
                  label: '还没设置网盘，先去设置里填上',
                ),
                loadDevices: () async => const [],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('还没设置网盘，先去设置里填上'), findsOneWidget);
    expect(find.text('网盘上还没有别的设备说过话。'), findsOneWidget);
  });

  testWidgets('the problems the sync ran into are on screen', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSyncStatusDialog(
                context,
                deviceName: '我的手机',
                readStatus: () => const SyncStatus(
                  label: '上次同步没成功',
                  problems: ['19:32 · 网盘账号或应用密码不正确（401）'],
                ),
                loadDevices: () async => const [],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('上次同步没成功'), findsOneWidget);
    expect(find.textContaining('网盘账号或应用密码不正确'), findsOneWidget);
  });

  testWidgets('the sheet has a manual sync button now that polling is gone',
      (tester) async {
    var tapped = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSyncStatusDialog(
                context,
                deviceName: '我的手机',
                readStatus: () => const SyncStatus(label: '已同步 · 22:50'),
                loadDevices: () async => const [],
                onSyncNow: () => tapped += 1,
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    // 没有定时轮询之后，这是首页上唯一「现在就去拿一次」的入口。
    expect(find.text('立即同步'), findsOneWidget);
    await tester.tap(find.text('立即同步'));
    await tester.pumpAndSettle();
    expect(tapped, 1);
  });

  testWidgets('the sync pass in flight disables the manual button',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSyncStatusDialog(
                context,
                deviceName: '我的手机',
                readStatus: () =>
                    const SyncStatus(label: '正在同步…', syncing: true),
                loadDevices: () async => const [],
                onSyncNow: () {},
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开'));
    // 转圈不会停，手动 pump。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final button = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('立即同步'),
        matching: find.byType(TextButton),
      ),
    );
    expect(button.onPressed, isNull, reason: '同步进行中不该再点一次');
  });

  testWidgets('a problem that shows up while the dialog is open appears',
      (tester) async {
    // The app keeps a status the dialog reads over and over: a sync that fails
    // while the dialog is open has to be visible without closing it.
    var status = const SyncStatus(label: '正在同步…', syncing: true);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSyncStatusDialog(
                context,
                deviceName: '我的手机',
                readStatus: () => status,
                loadDevices: () async => const [],
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开'));
    // The spinner in the dialog turns forever while a sync is running, so the
    // tree never goes quiet: pump by hand instead of waiting for it to settle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('正在同步…'), findsOneWidget);

    // The sync fails while the dialog is still open.
    status = const SyncStatus(
      label: '上次同步没成功',
      problems: ['19:40 · 读取 vault.bin 失败：HTTP 404'],
    );
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();

    expect(find.text('正在同步…'), findsNothing);
    expect(find.text('上次同步没成功'), findsOneWidget);
    expect(find.textContaining('HTTP 404'), findsOneWidget);
  });
}

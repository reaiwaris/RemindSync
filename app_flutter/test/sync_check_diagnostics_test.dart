/// 「8 分钟检查到底跑没跑」——两条证据链。
///
/// 1. **它真的会发请求**：冷启动、同步目录留空时，轻量检查以前一个请求都不发
///    （`_resolvedRoot` 只有跑过完整同步才有值），于是另一台设备改了数据，
///    这台设备直到用户真的打开应用之前都不会同步——就是「半小时都不动」。
///    这里用真实 [SyncController] + 一个本地 HTTP 服务器钉住它。
/// 2. **它被记下来了**：每次检查都会 `onCheck(时间, 结果)`，上层写进偏好，
///    同步面板显示「上次检查：3 分钟前（无变化）」。
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/sync_controller.dart';
import 'package:remindsync/sync/sync_scheduler.dart';
import 'package:remindsync/sync/sync_settings.dart';
import 'package:remindsync/sync/sync_store.dart';
import 'package:remindsync/ui/sync_status_dialog.dart';

class _Store implements SyncStore {
  final Map<String, String> state = <String, String>{};

  @override
  Future<List<TaskItem>> loadAll() async => const [];

  @override
  Future<void> upsert(TaskItem task) async {}

  @override
  Future<void> delete(String id) async {}

  @override
  Future<SyncDocument?> loadDocument(String docId) async => null;

  @override
  Future<List<String>> loadDocumentIds() async => const [];

  @override
  Future<void> saveDocument(String docId, SyncDocument document) async {}

  @override
  Future<void> deleteDocument(String docId) async {}

  @override
  Future<String?> readState(String key) async => state[key];

  @override
  Future<void> writeState(String key, String value) async {
    state[key] = value;
  }

  @override
  Future<List<String>> loadLists() async => const [];

  @override
  Future<bool> addList(String name) async => false;

  @override
  Future<void> deleteList(String name) async {}

  @override
  Future<void> resetSyncState() async {
    state.clear();
  }
}

void main() {
  /// 一台只认某个目录下 `manifest.bin` 的网盘，顺手记下每个请求的路径。
  ///
  /// 用 [MockClient] 而不是真的起 HTTP 服务器：检查这条路以前 new 了一个
  /// 内置客户端的 [SyncEngine]，没法插桩，于是「冷启动到底打没打请求」只能靠
  /// 肉眼。现在 [SyncController.client] 可以换掉。
  MockClient fakeDrive(
    List<String> requests, {
    int status = 200,
    String path = '/remindsync/manifest.bin',
  }) {
    return MockClient((request) async {
      requests.add(request.url.path);
      if (request.url.path == path && status == 200) {
        return http.Response.bytes(utf8.encode('sealed-manifest-bytes'), 200);
      }
      return http.Response('nope', status == 200 ? 404 : status);
    });
  }

  SyncSettings settingsFor() => const SyncSettings(
        url: 'https://dav.example.com',
        username: 'u',
        password: 'p',
        credential: 'twelve words',
        deviceId: 'test-device',
      );

  group('轻量检查真的会发请求', () {
    test('冷启动 + 同步目录留空：自己找到 remindsync 里的索引', () async {
      final requests = <String>[];
      final controller = SyncController(
        store: _Store(),
        deviceId: 'test-device',
        client: fakeDrive(requests),
      );
      // 关键：还没跑过任何一轮完整同步（`_resolvedRoot` 为 null），用户也没填
      // 目录。以前这里直接返回 null ——「检查在跑，但一个请求都不发」。
      final mark = await controller.checkManifestMark(settingsFor());

      expect(mark, isNotNull,
          reason: '返回 null 就等于「8 分钟检查从来没有真的问过网盘」');
      expect(requests, ['/remindsync/manifest.bin'],
          reason: '只该发一个请求，而且要打在电脑端那个目录上');
      expect(controller.resolvedRoot, 'remindsync');

      // 目录定下来之后，下一次检查还是只发一个请求。
      await controller.checkManifestMark(settingsFor());
      expect(requests, hasLength(2));
    });

    test('冷启动先用上次成功同步的目录：一个请求到底', () async {
      final requests = <String>[];
      final store = _Store();
      // 上一轮成功同步把目录写进了本地库（坚果云那种 /dav 形态）。
      store.state['syncRoot'] = 'dav/remindsync';
      final controller = SyncController(
        store: store,
        deviceId: 'test-device',
        client: fakeDrive(requests, path: '/dav/remindsync/manifest.bin'),
      );

      final mark = await controller.checkManifestMark(settingsFor());
      expect(mark, isNotNull);
      expect(requests, ['/dav/remindsync/manifest.bin'],
          reason: '记住的目录是对的，就不该再猜别的目录、多打无效请求');
    });

    test('检查出错会抛出来，上层才记得下「检查失败」', () async {
      final requests = <String>[];
      final controller = SyncController(
        store: _Store(),
        deviceId: 'test-device',
        client: fakeDrive(requests, status: 401),
      );
      await expectLater(
        controller.checkManifestMark(settingsFor()),
        throwsA(isA<StateError>()),
        reason: '以前这里被吞成 null，界面永远显示「已同步」，看不出根本没连上',
      );
    });

    test('网盘上一个候选目录都没有：返回 null（没有可比的东西）', () async {
      final requests = <String>[];
      final controller = SyncController(
        store: _Store(),
        deviceId: 'test-device',
        // 哪个候选目录都没有 manifest.bin。
        client: fakeDrive(requests, path: '/nothing-here/manifest.bin'),
      );
      final mark = await controller.checkManifestMark(settingsFor());
      expect(mark, isNull);
    });

    test('用户自己填了目录：只查那一个，不猜', () async {
      final requests = <String>[];
      final controller = SyncController(
        store: _Store(),
        deviceId: 'test-device',
        client: fakeDrive(requests, path: '/backup/manifest.bin'),
      );
      final mark = await controller.checkManifestMark(
          settingsFor().copyWith(root: 'backup'));
      expect(mark, isNotNull);
      expect(requests, ['/backup/manifest.bin']);
    });
  });

  group('同步面板上的诊断三行', () {
    /// 弹出同步面板，读一个固定的状态。
    Future<void> openPanel(WidgetTester tester, SyncStatus status) async {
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
      await tester.pumpAndSettle();
    }

    testWidgets('有检查记录：上次检查 / 上次成功同步 / 本轮检查间隔', (tester) async {
      final now = DateTime.now();
      await openPanel(
        tester,
        SyncStatus(
          label: '已同步 · 22:50',
          lastSyncAt: now.subtract(const Duration(minutes: 3)),
          lastCheckAt: now.subtract(const Duration(minutes: 3)),
          lastCheckResult: SyncCheckResult.unchanged,
          checkInterval: const Duration(minutes: 8),
        ),
      );

      expect(find.text('本轮检查间隔：8 分钟'), findsOneWidget);
      expect(find.text('上次检查：3 分钟前（无变化）'), findsOneWidget);
      expect(find.text('上次成功同步：3 分钟前'), findsOneWidget);
      // 旧的、说明不了任何事的那一行不该再出现。
      expect(find.text('每 8 分钟自动检查'), findsNothing);
    });

    testWidgets('发现变化并同步成功：括号里写「有变化，已同步」', (tester) async {
      final now = DateTime.now();
      await openPanel(
        tester,
        SyncStatus(
          label: '已同步 · 22:50',
          lastSyncAt: now,
          lastCheckAt: now.subtract(const Duration(minutes: 1)),
          lastCheckResult: SyncCheckResult.changed,
        ),
      );
      expect(find.text('上次检查：1 分钟前（有变化，已同步）'), findsOneWidget);
    });

    testWidgets('从没检查过：写「尚未检查」，而不是空白', (tester) async {
      await openPanel(tester, const SyncStatus(label: '还没有同步过'));
      expect(find.text('上次检查：尚未检查'), findsOneWidget);
      expect(find.text('上次成功同步：还没有同步过'), findsOneWidget);
    });

    testWidgets('检查失败要看得出来', (tester) async {
      final now = DateTime.now();
      await openPanel(
        tester,
        SyncStatus(
          label: '上次同步没成功',
          lastCheckAt: now.subtract(const Duration(minutes: 5)),
          lastCheckResult: SyncCheckResult.error,
        ),
      );
      expect(find.text('上次检查：5 分钟前（检查失败）'), findsOneWidget);
    });

    test('格式：「上次检查：X 分钟前（结果）」，没查过就是「尚未检查」', () {
      final now = DateTime.now();
      expect(syncCheckLine(null, null), '上次检查：尚未检查');
      expect(
        syncCheckLine(now.subtract(const Duration(minutes: 9)),
            SyncCheckResult.unchanged),
        '上次检查：9 分钟前（无变化）',
      );
      expect(
        syncCheckLine(now.subtract(const Duration(minutes: 2)),
            SyncCheckResult.changed),
        '上次检查：2 分钟前（有变化，已同步）',
      );
    });
  });
}

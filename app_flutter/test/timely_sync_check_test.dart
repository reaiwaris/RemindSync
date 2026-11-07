/// 轻量检查「只查索引」的证明：真实 [SyncEngine] + 一个会计数的 HTTP 客户端。
///
/// 用户的诉求是「别的设备改了数据，这边最多 8 分钟就能看到，但别把网盘请求
/// 翻倍」。所以这里断言的是**请求本身**：一轮检查只发一个 `GET manifest.bin`，
/// 没有 vault、没有 PROPFIND、没有 presence；内容没变时一个同步都不会开始。
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/manifest_mark.dart';
import 'package:remindsync/sync/sync_engine.dart';
import 'package:remindsync/sync/sync_scheduler.dart';
import 'package:remindsync/sync/sync_store.dart';

class _MemoryStore implements SyncStore {
  final Map<String, SyncDocument> documents = <String, SyncDocument>{};
  final Map<String, String> state = <String, String>{};

  @override
  Future<List<TaskItem>> loadAll() async => <TaskItem>[];

  @override
  Future<void> upsert(TaskItem task) async {}

  @override
  Future<void> delete(String id) async {}

  @override
  Future<SyncDocument?> loadDocument(String docId) async => documents[docId];

  @override
  Future<List<String>> loadDocumentIds() async => documents.keys.toList();

  @override
  Future<void> saveDocument(String docId, SyncDocument document) async {
    documents[docId] = document;
  }

  @override
  Future<void> deleteDocument(String docId) async {
    documents.remove(docId);
  }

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
    documents.clear();
  }
}

SyncEngine _engine(http.Client client) => SyncEngine(
      config: const SyncConfig(
        url: 'https://dav.example.com/dav',
        username: 'me',
        password: 'app-password',
        root: 'remindsync',
      ),
      store: _MemoryStore(),
      // 轻量检查不解密，密钥只是占位。
      contentKey: Uint8List(32),
      nameKey: Uint8List(32),
      deviceId: 'test-device',
      client: client,
    );

void main() {
  test('一次检查 = 一个 GET manifest.bin', () async {
    final requests = <http.Request>[];
    final body = Uint8List.fromList(List<int>.filled(96, 3));
    final engine = _engine(MockClient((request) async {
      requests.add(request);
      return http.Response.bytes(body, 200);
    }));

    final mark = await engine.readManifestMark();
    expect(requests, hasLength(1), reason: '轻量检查只能发一个请求');
    expect(requests.single.method, 'GET');
    expect(requests.single.url.toString(),
        endsWith('/remindsync/manifest.bin'));
    expect(requests.single.headers['authorization'], startsWith('Basic '));
    expect(mark, isNotNull);

    // 同样的内容算出来同样的指纹：这就是「没变」的判据。
    final again = await engine.readManifestMark();
    expect(again, mark);
    expect(again == const ManifestMark('never'), isFalse);
  });

  test('内容没变：每轮只发 1 个请求，而且不跑完整同步', () async {
    final requests = <http.Request>[];
    final body = Uint8List.fromList(List<int>.filled(96, 9));
    final engine = _engine(MockClient((request) async {
      requests.add(request);
      return http.Response.bytes(body, 200);
    }));

    // 先取一次基线（模拟一轮成功同步之后记下的指纹）。
    final baseline = await engine.readManifestMark();
    expect(baseline, isNotNull);
    requests.clear();

    var syncs = 0;
    final scheduler = SyncScheduler(
      onSync: (reason) async {
        syncs += 1;
        return true;
      },
      canSync: () => true,
      checkRemote: () => engine.readManifestMark(),
      checkInterval: const Duration(milliseconds: 100),
    );
    addTearDown(scheduler.stop);
    scheduler.noteSuccess(DateTime.now(), baseline);

    // 100ms 的间隔，等 130ms：只该到点一次。
    await Future<void>.delayed(const Duration(milliseconds: 130));
    expect(requests, hasLength(1),
        reason: '一轮检查只发一个请求，不该顺带 PROPFIND / presence / vault');
    expect(syncs, 0, reason: 'manifest 没变就该立刻结束');

    // 再来一轮：仍然是每轮一个请求。
    await Future<void>.delayed(const Duration(milliseconds: 110));
    expect(requests.length, greaterThanOrEqualTo(2));
    for (final request in requests) {
      expect(request.method, 'GET');
      expect(request.url.path, endsWith('manifest.bin'),
          reason: '除了 manifest，一个别的请求都不该有');
    }
    expect(syncs, 0);
  });

  test('内容变了：才跑一轮完整同步', () async {
    final requests = <http.Request>[];
    var body = Uint8List.fromList(List<int>.filled(32, 1));
    final engine = _engine(MockClient((request) async {
      requests.add(request);
      return http.Response.bytes(body, 200);
    }));

    final baseline = await engine.readManifestMark();
    requests.clear();

    var syncs = 0;
    final scheduler = SyncScheduler(
      onSync: (reason) async {
        syncs += 1;
        return true;
      },
      canSync: () => true,
      checkRemote: () => engine.readManifestMark(),
      checkInterval: const Duration(milliseconds: 60),
    );
    addTearDown(scheduler.stop);
    scheduler.noteSuccess(DateTime.now(), baseline);

    // 另一台设备写下了新的 manifest。
    body = Uint8List.fromList(List<int>.filled(32, 2));
    await Future<void>.delayed(const Duration(milliseconds: 90));

    expect(requests, hasLength(1));
    expect(syncs, 1, reason: '发现变化之后才值得跑完整同步');
  });
}

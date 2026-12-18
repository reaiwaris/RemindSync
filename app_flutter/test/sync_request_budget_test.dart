/// 一次完整同步到底打多少个请求，以及限流之后的退避。
///
/// 用户的反馈是「这么点数据怎么就限流了」。这里用真实的 [SyncController] +
/// 一个会计数的 HTTP 客户端，把请求数钉死：
///
///  * 以前一轮完整同步**无条件**先发 3 个 `MKCOL`、再 `GET manifest`、
///    无条件 `PUT manifest`、再 `PUT presence`——哪怕数据一个字节都没变，也是
///    6 个请求；连续触发几轮就很容易撞上坚果云按请求数的 503。
///  * 现在目录只在网盘上还没有 manifest 时才建；没有本机推送就不重写
///    manifest；presence 最多 30 分钟写一次。什么都没变的一轮只剩一个
///    `GET manifest.bin`。
///  * 503 / 429 带 `Retry-After` 时按服务器说的等，连续失败则指数退避。
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/sync_controller.dart';
import 'package:remindsync/sync/sync_engine.dart';
import 'package:remindsync/sync/sync_settings.dart';
import 'package:remindsync/sync/sync_store.dart';
import 'package:remindsync/sync/vault.dart';

class _MemoryStore implements SyncStore {
  final Map<String, SyncDocument> documents = <String, SyncDocument>{};
  final Map<String, String> state = <String, String>{};

  @override
  Future<List<TaskItem>> loadAll() async => const <TaskItem>[];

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
  Future<List<String>> loadLists() async => const <String>[];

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

/// 一个最小的 WebDAV：GET / PUT / MKCOL / DELETE，记下每一次请求。
class _FakeDrive {
  _FakeDrive(this.files);

  final Map<String, List<int>> files;
  final List<http.Request> requests = <http.Request>[];

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (request.method == 'MKCOL') return http.Response('', 201);
    if (request.method == 'DELETE') {
      files.remove(path);
      return http.Response('', 204);
    }
    if (request.method == 'PUT') {
      files[path] = request.bodyBytes;
      return http.Response('', 201);
    }
    if (request.method == 'GET') {
      final body = files[path];
      if (body == null) return http.Response('', 404);
      return http.Response.bytes(body, 200, headers: {'etag': '"e1"'});
    }
    return http.Response('', 405);
  });

  int countOf(String method, {String? pathEndsWith, String? pathContains}) =>
      requests.where((r) {
        if (r.method != method) return false;
        if (pathEndsWith != null && !r.url.path.endsWith(pathEndsWith)) {
          return false;
        }
        if (pathContains != null && !r.url.path.contains(pathContains)) {
          return false;
        }
        return true;
      }).length;

  List<String> summary() => [
        for (final r in requests) '${r.method} ${r.url.path}',
      ];
}

const _settings = SyncSettings(
  url: 'https://dav.example.com/dav',
  username: 'me',
  password: 'app-password',
  root: 'remindsync',
  credential: 'passphrase-1',
  deviceId: 'test-device',
  deviceName: '手机',
);

Future<_FakeDrive> _driveWithVault() async {
  final master = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
  final created = await VaultFile.create(
    passphrase: 'passphrase-1',
    masterKey: master,
    random: Random(7),
    // 测试用便宜参数：Argon2id 在这里不值得等几秒。
    opsLimit: 1,
    memLimit: 8 * 1024 * 1024,
  );
  return _FakeDrive({
    '/dav/remindsync/vault.bin': utf8.encode(created.vaultJson),
  });
}

SyncEngine _engine(http.Client client) => SyncEngine(
      config: const SyncConfig(
        url: 'https://dav.example.com/dav',
        username: 'me',
        password: 'app-password',
        root: 'remindsync',
      ),
      store: _MemoryStore(),
      contentKey: Uint8List(32),
      nameKey: Uint8List(32),
      deviceId: 'test-device',
      client: client,
    );

void main() {
  test('一轮什么都没变的完整同步：只有 1 个 GET manifest，没有 MKCOL / PUT',
      () async {
    final drive = await _driveWithVault();
    final store = _MemoryStore();
    final controller = SyncController(
      store: store,
      deviceId: 'test-device',
      client: drive.client,
    );

    // 第一轮：空网盘，推外观偏好，建目录、写 manifest、写 presence。
    final first = await controller.sync(_settings);
    expect(first.ok, isTrue, reason: first.message);
    final firstCount = drive.requests.length;
    expect(drive.countOf('GET', pathEndsWith: 'vault.bin'), 1,
        reason: '解锁只读一次 vault.bin，别先探测一次再读一次');

    drive.requests.clear();
    final second = await controller.sync(_settings);
    expect(second.ok, isTrue, reason: second.message);

    expect(
      drive.summary(),
      ['GET /dav/remindsync/manifest.bin'],
      reason: '数据没变：不 MKCOL、不重写 manifest、不重复写 presence，'
          '也不需要在 host 上重新解锁（同一把钥匙在本次进程里已经解过）',
    );
    expect(drive.requests.length, 1);
    // 第一轮里 presence 写了一次；第二轮 30 分钟内不再写。
    expect(firstCount, greaterThan(1));
  });

  test('presence 最多 30 分钟写一次：连续同步不会再 PUT presence', () async {
    final drive = await _driveWithVault();
    final controller = SyncController(
      store: _MemoryStore(),
      deviceId: 'test-device',
      client: drive.client,
    );
    final first = await controller.sync(_settings);
    expect(first.ok, isTrue, reason: first.message);
    expect(drive.countOf('PUT', pathContains: '/presence/'), 1);

    for (var i = 0; i < 3; i++) {
      final again = await controller.sync(_settings);
      expect(again.ok, isTrue, reason: again.message);
    }
    expect(drive.countOf('PUT', pathContains: '/presence/'), 1,
        reason: 'presence 只是给人看的在场记录，不该每一轮都写一次');
  });

  test('同时触发两轮完整同步：单飞，只发一套请求', () async {
    final drive = await _driveWithVault();
    final controller = SyncController(
      store: _MemoryStore(),
      deviceId: 'test-device',
      client: drive.client,
    );
    // 先解锁并同步一轮，之后网盘上只有 manifest 可读。
    await controller.sync(_settings);
    drive.requests.clear();

    final outcomes = await Future.wait([
      controller.sync(_settings),
      controller.sync(_settings),
    ]);
    expect(outcomes.every((outcome) => outcome.ok), isTrue);
    expect(drive.requests, hasLength(1),
        reason: '同一时刻只允许一轮同步在跑，后到的直接复用它的结果');
  });

  test('429 / 503 的 Retry-After 会被带出来', () async {
    final engine = _engine(MockClient((request) async {
      return http.Response('', 503, headers: {'retry-after': '120'});
    }));
    await expectLater(
      engine.readManifestMark(),
      throwsA(
        isA<SyncThrottled>().having(
          (error) => error.retryAfter,
          'retryAfter',
          const Duration(seconds: 120),
        ),
      ),
    );
  });

  test('连续限流指数退避：30 → 60 → 120 分钟，并尊重更长的 Retry-After', () {
    final first = SyncController(store: _MemoryStore(), deviceId: 'd');
    first.noteRateLimited();
    expect(first.cooldownMinutes, 30);
    first.noteRateLimited();
    expect(first.cooldownMinutes, 60,
        reason: '还在限流窗口里又撞一次，就该等更久，而不是每 30 分钟准时再撞');
    first.noteRateLimited();
    expect(first.cooldownMinutes, 120);
    first.noteRateLimited();
    expect(first.cooldownMinutes, 120, reason: '封顶 2 小时');

    final retry = SyncController(store: _MemoryStore(), deviceId: 'd');
    retry.noteRateLimited(retryAfter: const Duration(hours: 3));
    expect(retry.cooldownMinutes, 180, reason: '服务器要求更久就按服务器的来');

    final shorter = SyncController(store: _MemoryStore(), deviceId: 'd');
    shorter.noteRateLimited(retryAfter: const Duration(minutes: 5));
    expect(shorter.cooldownMinutes, 30,
        reason: 'Retry-After 比冷却短时保留原来的 30 分钟，不被压短');
  });

  test('轻量检查撞上 503 也会进冷却，且按 Retry-After 延长', () async {
    final requests = <http.Request>[];
    final controller = SyncController(
      store: _MemoryStore(),
      deviceId: 'test-device',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response('', 503, headers: {'retry-after': '7200'});
      }),
    );
    await expectLater(
      controller.checkManifestMark(_settings),
      throwsA(isA<SyncThrottled>()),
    );
    expect(requests, hasLength(1), reason: '一次检查只发一个 GET');
    expect(controller.coolingDown, isTrue);
    expect(controller.cooldownMinutes, 120,
        reason: 'Retry-After 2 小时比 30 分钟长，按服务器的来');
  });
}

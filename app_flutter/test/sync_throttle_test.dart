/// 限流（429 / 503）时不能白干：进度必须落盘，下一轮接着来。
///
/// ## 这条守的是什么
///
/// 第三台设备第一次同步要拉**全部历史**。oplog 只增不删（电脑端 1.3.84 的修复
/// 就是为了不删它），所以新设备要 GET 的条数比谁都多。坚果云这类网盘按请求数
/// 限流，连着拉几百条必然回 503。
///
/// 以前拉取循环里进度只在**整轮结束时**保存一次：
///
///     for (...) { ... _applied.add(opId); }
///     await _saveAppliedOps(_applied);      // ← 只有这里
///
/// 一撞限流，这一轮就白干：下一轮从第一条开始重拉，再撞一次限流，越试越糟，
/// 新设备几乎永远同步不完——用户看到的就是「加了第三台设备，一直限流」。
///
/// 现在：
///  * 遇到 429/503 **先把进度落盘再抛**（抛出去上层才能进 30 分钟冷却）；
///  * 每 20 条落一次盘并停 150ms（见 `pullProgressBatch` / `pullThrottle`）。
///
/// 这里钉住三件事：
///  1. 限流时抛异常（上层才认得出是限流，会冷却而不是继续敲）；
///  2. 抛之前**已经应用的那些条不会再拉一遍**（第二轮请求数明显变少）；
///  3. 不撞限流时正常拉完，一批行的进度不影响结果。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:remindsync/crdt/hlc.dart';
import 'package:remindsync/crypto/envelope.dart';
import 'package:remindsync/crypto/key_derivation.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/sync_engine.dart';
import 'package:remindsync/sync/sync_store.dart';

class _MemoryStore implements SyncStore {
  final List<TaskItem> tasks = <TaskItem>[];
  final Map<String, SyncDocument> documents = <String, SyncDocument>{};
  final Map<String, String> state = <String, String>{};

  @override
  Future<List<TaskItem>> loadAll() async => List<TaskItem>.from(tasks);

  @override
  Future<void> upsert(TaskItem task) async {
    tasks.removeWhere((item) => item.id == task.id);
    tasks.add(task);
  }

  @override
  Future<void> delete(String id) async {
    tasks.removeWhere((item) => item.id == id);
  }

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
  Future<void> deleteList(String name) async => false;

  @override
  Future<void> resetSyncState() async {
    state.clear();
    documents.clear();
  }
}

void main() {
  const url = 'https://dav.example.com/dav';
  const root = 'remindsync';

  /// 造一个网盘：`opCount` 条任务 op。`failAfter` 之后的所有 oplog GET 都回 503。
  ///
  /// 除了引擎和存储，还把钥匙和 client 一起交出去：第二条用例要用**同一个
  /// store** 再起一个引擎，验证「进度落盘之后不再重拉」。
  Future<
      ({
        SyncEngine engine,
        _MemoryStore store,
        List<String> hit,
        Uint8List contentKey,
        Uint8List nameKey,
        MockClient client,
      })> build({
    required int opCount,
    int? failAfter,
  }) async {
    final masterKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final subkeys = await KeyDerivation.subkeys(masterKey);
    final stamp = Hlc(DateTime.now().millisecondsSinceEpoch - 60000, 0, 'desktop');

    final oplogIndex = <String, dynamic>{};
    final files = <String, Uint8List>{};
    for (var i = 0; i < opCount; i += 1) {
      final opId = 'op-$i';
      oplogIndex[opId] = {
        'size': 1,
        'hlc': hlcToJson(stamp),
        'deviceId': 'desktop',
      };
      final op = <String, dynamic>{
        'opId': opId,
        'deviceId': 'desktop',
        'hlc': hlcToJson(stamp),
        'docId': 't:task-$i',
        'kind': 'update',
        'patches': [
          {'key': 'title', 'value': '任务 $i', 'hlc': hlcToJson(stamp)},
          {'key': 'createdAt', 'value': stamp.wallMs, 'hlc': hlcToJson(stamp)},
        ],
        'ts': stamp.wallMs,
      };
      final file = await KeyDerivation.fileNameFor(
        nameKey: subkeys.name,
        logicalPath: 'oplog/$opId',
      );
      files['/dav/$root/oplog/$file'] = await Envelope.seal(
        key: subkeys.content,
        plaintext: Uint8List.fromList(utf8.encode(jsonEncode(op))),
      );
    }

    files['/dav/$root/manifest.bin'] = await Envelope.seal(
      key: subkeys.content,
      plaintext: Uint8List.fromList(
        utf8.encode(jsonEncode(<String, dynamic>{
          'version': 1,
          'deviceId': 'desktop',
          'deviceName': '电脑',
          'oplogIndex': oplogIndex,
          'updatedAt': stamp.wallMs,
        })),
      ),
    );

    // 记下每次 oplog GET 打到的是哪一条：用来判断「第二轮有没有重拉」。
    final hit = <String>[];
    var served = 0;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'MKCOL') return http.Response('', 201);
      if (request.method == 'PUT') {
        files[path] = request.bodyBytes;
        return http.Response('', 201);
      }
      if (request.method == 'PROPFIND') return http.Response('', 207);
      if (request.method == 'GET') {
        if (path.contains('/oplog/')) {
          hit.add(path);
          if (failAfter != null && served >= failAfter) {
            return http.Response('', 503);
          }
          served += 1;
        }
        final body = files[path];
        if (body == null) return http.Response('', 404);
        return http.Response.bytes(body, 200);
      }
      return http.Response('', 405);
    });

    final store = _MemoryStore();
    final engine = SyncEngine(
      config: const SyncConfig(
        url: url,
        username: 'me',
        password: 'secret',
        root: root,
      ),
      store: store,
      contentKey: subkeys.content,
      nameKey: subkeys.name,
      deviceId: 'phone000000000001',
      deviceName: '手机',
      client: client,
    );
    return (
      engine: engine,
      store: store,
      hit: hit,
      contentKey: subkeys.content,
      nameKey: subkeys.name,
      client: client,
    );
  }

  test('撞上 503：先存进度再抛，让上层去冷却', () async {
    // 40 条，拉到第 25 条开始限流（跨过了 20 条那一次落盘）。
    final b = await build(opCount: 40, failAfter: 25);

    await expectLater(
      b.engine.syncOnce(),
      throwsA(
        predicate<Object>(
          (e) => e.toString().contains('503'),
          '异常里要带状态码，上层靠它认出「这是限流」',
        ),
      ),
    );
  });

  test('限流之后重来：已经应用过的不再重拉（这就是「不白干」）', () async {
    final b = await build(opCount: 40, failAfter: 25);

    // 第一轮：拿到一批后撞限流。
    try {
      await b.engine.syncOnce();
    } catch (_) {
      // 预期内。
    }
    final firstRoundHits = b.hit.length;
    expect(firstRoundHits, greaterThan(0));

    // 关键：进度必须**已经落盘**（存在 store 里，不是只在本轮内存里）。
    final raw = b.store.state['appliedOps'];
    expect(raw, isNotNull, reason: '撞限流时没有把进度存下来，下一轮只能从头再来');
    final applied = (jsonDecode(raw!) as List).cast<String>();
    expect(applied, isNotEmpty);
    // 已经应用的条数应该和这一轮成功 GET 的条数对得上，不能是 0。
    expect(applied.length, greaterThanOrEqualTo(20));

    // 第二轮：同一个 store、同一个网盘（现在不限流了）。
    // 已经 applied 的那些不该再发一次请求。
    final second = await build(opCount: 40);
    final engine2 = SyncEngine(
      config: const SyncConfig(
        url: url,
        username: 'me',
        password: 'secret',
        root: root,
      ),
      store: b.store,
      contentKey: second.contentKey,
      nameKey: second.nameKey,
      deviceId: 'phone000000000001',
      deviceName: '手机',
      client: second.client,
    );
    await engine2.syncOnce();

    // 第二轮打到网盘上的 oplog GET，应当明显少于全量 40 条
    // （已应用的会被 appliedOps 挡掉）。
    expect(
      second.hit.length,
      lessThan(40),
      reason: '第二轮把 40 条全拉了一遍，说明进度没生效',
    );
  });

  test('一路顺畅时 40 条全拉下来', () async {
    final b = await build(opCount: 40);
    final outcome = await b.engine.syncOnce();
    expect(outcome.ok, isTrue, reason: outcome.message);
    expect(b.store.tasks.length, 40);
  });
}

/// 同步的「精准」：本机刚改的东西，不能被远端悄悄盖掉。
///
/// 这是混合逻辑时钟（HLC）最该守住的一条。本机拉取时必须**看见**远端的
/// 时间戳，之后本机这一轮的每一次改动才排得比它后面。
///
/// 以前那个时钟是每一轮新造的、也从来不 observe 远端：手机时间慢一分钟、
/// 或者电脑端刚写完的那条更「新」，手机刚改的标题就会被按「谁新谁赢」
/// 盖掉——用户明明刚改过，那条改动却没过去，而且本机还留着旧值，
/// 下一轮又推回去，两边来回打架。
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

/// 手机用的那份存储：和 app 里的 SQLite 存储一个契约，但放在内存里。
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
  Future<bool> deleteList(String name) async => false;

  @override
  Future<void> resetSyncState() async {
    state.clear();
    documents.clear();
  }
}

void main() {
  const url = 'https://dav.example.com/dav';
  const root = 'remindsync';

  test('远端时间戳更「新」时，本机这一轮的改动排在它后面', () async {
    final masterKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final subkeys = await KeyDerivation.subkeys(masterKey);

    // 远端那条：时间戳比现在晚一小时（真实世界里两台设备对不齐钟是常事）。
    final remoteStamp = Hlc(
      DateTime.now().millisecondsSinceEpoch + 3600000,
      0,
      'desktop',
    );
    const remoteOpId = 'remote-op-1';
    final remoteOp = <String, dynamic>{
      'opId': remoteOpId,
      'deviceId': 'desktop',
      'hlc': hlcToJson(remoteStamp),
      'docId': 't:remote-task',
      'kind': 'update',
      'patches': [
        {
          'key': 'title',
          'value': '远端写的标题',
          'hlc': hlcToJson(remoteStamp),
        },
      ],
      'ts': remoteStamp.wallMs,
    };
    final manifest = <String, dynamic>{
      'version': 1,
      'deviceId': 'desktop',
      'deviceName': '电脑',
      'oplogIndex': {
        remoteOpId: {
          'size': 1,
          'hlc': hlcToJson(remoteStamp),
          'deviceId': 'desktop',
        },
      },
      'updatedAt': remoteStamp.wallMs,
    };

    final remoteFile = await KeyDerivation.fileNameFor(
      nameKey: subkeys.name,
      logicalPath: 'oplog/$remoteOpId',
    );
    final files = <String, Uint8List>{
      '/dav/$root/manifest.bin': await Envelope.seal(
        key: subkeys.content,
        plaintext: Uint8List.fromList(utf8.encode(jsonEncode(manifest))),
      ),
      '/dav/$root/oplog/$remoteFile': await Envelope.seal(
        key: subkeys.content,
        plaintext: Uint8List.fromList(utf8.encode(jsonEncode(remoteOp))),
      ),
    };

    // 网盘上收到的每一次 PUT 都记下来：最后要检查本机推上去的那一条。
    final pushed = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'MKCOL') return http.Response('', 201);
      if (request.method == 'PUT') {
        final bytes = request.bodyBytes;
        if (path.startsWith('/dav/$root/oplog/')) {
          // 推上去的是**加密过**的操作：解开看它带的时间戳。
          final plain = await Envelope.open(key: subkeys.content, envelope: bytes);
          pushed.add(jsonDecode(utf8.decode(plain)) as Map<String, dynamic>);
        }
        files[path] = bytes;
        return http.Response('', 201);
      }
      if (request.method == 'GET') {
        final body = files[path];
        if (body == null) return http.Response('', 404);
        return http.Response.bytes(body, 200);
      }
      return http.Response('', 405);
    });

    final store = _MemoryStore();
    await store.upsert(TaskItem(id: 'remote-task', title: '本地的标题'));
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

    // 第一轮：把远端那条拉下来。
    final first = await engine.syncOnce();
    expect(first.ok, isTrue, reason: first.message);
    expect(
      store.tasks.firstWhere((task) => task.id == 'remote-task').title,
      '远端写的标题',
    );

    // 本机改标题。
    await store.upsert(TaskItem(id: 'remote-task', title: '本机改的标题'));

    // 第二轮：推上去。
    final second = await engine.syncOnce();
    expect(second.ok, isTrue, reason: second.message);
    expect(second.pushed, greaterThan(0), reason: '本机的修改没有推出去');

    final taskOp = pushed.where((op) => op['docId'] == 't:remote-task').toList();
    expect(taskOp, isNotEmpty, reason: '没有推到任务的改动');
    final stamp = hlcFromJson(taskOp.last['hlc']);
    expect(stamp, isNotNull);
    // 关键：这一条必须排在远端那条**后面**，否则远端会按「谁新谁赢」把它盖掉，
    // 用户刚改的标题就白改了。
    expect(
      compareHlc(stamp!, remoteStamp),
      greaterThan(0),
      reason: '本机的改动没有排在远端那条后面：'
          '${hlcToString(stamp)} vs ${hlcToString(remoteStamp)}',
    );
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/lan_sync.dart';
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
  Future<void> deleteList(String name) async {}

  @override
  Future<void> resetSyncState() async {
    state.clear();
    documents.clear();
  }
}

const _secret = 'pair-secret';
const _fingerprint = 'FP-TEST-0001';

late Directory _root;
late LanSyncServer _server;

SyncEngine _engine(_MemoryStore store, {String key = _fingerprint}) {
  return SyncEngine(
    config: SyncConfig(
      url: 'http://127.0.0.1:${_server.boundPort}',
      username: 'remindsync',
      password: _secret,
      root: '',
    ),
    store: store,
    contentKey: Uint8List.fromList(List<int>.generate(32, (i) => i)),
    nameKey: Uint8List.fromList(List<int>.generate(32, (i) => i + 1)),
    deviceId: 'device-${store.hashCode}',
    deviceName: '测试设备',
    extraHeaders: {'x-remindsync-key': key},
  );
}

int _countFiles(String dir) {
  final d = Directory('${_root.path}/$dir');
  if (!d.existsSync()) return 0;
  return d.listSync().whereType<File>().length;
}

void main() {
  setUp(() async {
    _root = await Directory.systemTemp.createTemp('lan-sync-test');
    _server = LanSyncServer(directory: _root, port: 0);
    _server.fingerprint = _fingerprint;
    _server.allowClient(_secret);
    await _server.start();
    await _server.writeVault(Uint8List.fromList(utf8.encode('vault')));
  });

  tearDown(() async {
    await _server.stop();
    if (_root.existsSync()) await _root.delete(recursive: true);
  });

  test('two clients share one LAN drive; a second pass adds no duplicate op',
      () async {
    final a = _MemoryStore();
    a.tasks.add(TaskItem(
      id: 't1',
      title: '来自手机 A 的任务',
      dueAt: DateTime.now().add(const Duration(hours: 1)),
      createdAt: DateTime.now(),
    ));

    final first = await _engine(a).syncOnce();
    expect(first.ok, isTrue);
    // 一条任务 + 一条外观偏好，都是内容寻址的 oplog 文件。
    expect(_countFiles('oplog'), greaterThan(0));
    expect(File('${_root.path}/manifest.bin').existsSync(), isTrue);

    final b = _MemoryStore();
    final second = await _engine(b).syncOnce();
    expect(second.ok, isTrue);
    expect(b.tasks.map((t) => t.title), contains('来自手机 A 的任务'));

    // B 第一次同步会把 B 自己的外观偏好推上去（这是它的第一份文档），
    // 从那之后重复同步不应再产生任何新 oplog。
    final opsAfterBoth = _countFiles('oplog');
    await _engine(b).syncOnce();
    await _engine(a).syncOnce();
    expect(_countFiles('oplog'), opsAfterBoth);
    expect(a.tasks, hasLength(1));
    expect(b.tasks, hasLength(1));
    expect(b.tasks.single.title, '来自手机 A 的任务');
  });

  test('the host can publish its own tasks into its share (self pass)',
      () async {
    final a = _MemoryStore();
    a.tasks.add(TaskItem(
      id: 'self-1',
      title: '本机自己的任务',
      dueAt: DateTime.now().add(const Duration(hours: 2)),
      createdAt: DateTime.now(),
    ));
    final self = _server.selfPeer;
    final engine = SyncEngine(
      config: SyncConfig(
        url: self.baseUrl,
        username: 'remindsync',
        password: self.secret,
        root: '',
      ),
      store: a,
      contentKey: Uint8List.fromList(List<int>.generate(32, (i) => i)),
      nameKey: Uint8List.fromList(List<int>.generate(32, (i) => i + 1)),
      deviceId: 'self-device',
      deviceName: '本机',
      extraHeaders: {'x-remindsync-key': _fingerprint},
    );
    await engine.syncOnce();
    expect(_countFiles('oplog'), greaterThan(0));

    // 另一台设备从这份共享目录里能读到它。
    final b = _MemoryStore();
    await _engine(b).syncOnce();
    expect(b.tasks.map((t) => t.title), contains('本机自己的任务'));
  });

  test('a wrong key fingerprint is refused (anti-impersonation)', () async {
    final store = _MemoryStore();
    final wrong = _engine(store, key: 'SOMEONE-ELSE');
    await expectLater(wrong.syncOnce(), throwsA(isA<StateError>()));
  });

  test('path traversal is rejected', () async {
    // 纯函数这一层：`..` 必须直接判死，不能靠 normalize 兜底。
    expect(LanSyncServer.resolveWithin(_root.path, ['..', 'vault.bin']), isNull);
    expect(LanSyncServer.resolveWithin(_root.path, ['.', 'vault.bin']), isNull);
    expect(LanSyncServer.resolveWithin(_root.path, [r'..\vault.bin']), isNull);

    // HTTP 这一层：编码后的反斜杠不能被当成「根目录里的一个文件名」。
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(
          'http://127.0.0.1:${_server.boundPort}/%2e%2e%5cvault.bin'));
      request.headers.set('authorization',
          'Basic ${base64Encode(utf8.encode('remindsync:$_secret'))}');
      request.headers.set('x-remindsync-key', _fingerprint);
      final response = await request.close();
      await response.drain<void>();
      expect(response.statusCode, HttpStatus.forbidden);
    } finally {
      client.close(force: true);
    }
  });

  test('unauthenticated GET is refused', () async {
    final response = await http
        .get(Uri.parse('http://127.0.0.1:${_server.boundPort}/vault.bin'));
    expect(response.statusCode, 401);
  });

  test('pairing code hands out a secret; a wrong code does not', () async {
    final base = 'http://127.0.0.1:${_server.boundPort}/.remindsync/pair';
    final wrong = await http.post(Uri.parse(base),
        body: jsonEncode({'code': '000000'}));
    expect(wrong.statusCode, 403);

    final right = await http.post(Uri.parse(base),
        body: jsonEncode({'code': _server.pairingCode}));
    expect(right.statusCode, 200);
    final json = jsonDecode(right.body) as Map<String, dynamic>;
    expect(json['fingerprint'], _fingerprint);
    expect((json['secret'] as String).isNotEmpty, isTrue);
  });

  test('an unreachable LAN peer yields a reason, so the caller can fall back',
      () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = probe.port;
    await probe.close();
    final peer = LanPeer(
      deviceId: 'gone',
      name: '已经关掉的电脑',
      host: '127.0.0.1',
      port: closedPort,
      secret: 'x',
      keyFingerprint: _fingerprint,
    );
    final reason = await LanPairing.check(peer,
        timeout: const Duration(milliseconds: 800));
    expect(reason, isNotNull);
    expect(reason, contains('局域网'));
    // 地址解析：裸 IP、带端口、带协议都能认。
    expect(LanPairing.parseAddress('192.168.1.9')!.port, 48620);
    expect(LanPairing.parseAddress('192.168.1.9:9000')!.port, 9000);
    expect(LanPairing.parseAddress('http://192.168.1.9:9001')!.port, 9001);
    expect(LanPairing.parseAddress('  '), isNull);
  });
}

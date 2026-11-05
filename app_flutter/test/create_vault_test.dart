/// 空网盘上的第一台设备：创建 `vault.bin`。
///
/// 以前手机只能「加入」别人建好的 vault：网盘空着的时候，填什么都失败——解锁
/// 要求 `vault.bin` 已经存在，而创建只有桌面端会做。这些测试守住新的一条路：
/// **任何一台设备都能当第一台**，而且绝不覆盖网盘上已有的数据。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/crypto/key_derivation.dart';
import 'package:remindsync/crypto/recovery_words.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/sync_controller.dart';
import 'package:remindsync/sync/sync_settings.dart';
import 'package:remindsync/sync/sync_store.dart';
import 'package:remindsync/sync/vault.dart';

/// 一个够用的内存 WebDAV。[files] 是「路径 → 内容」。
///
/// 只实现创建流程真的会走到的几个动词：MKCOL / PROPFIND / GET / PUT / DELETE。
/// PUT 认 `If-None-Match: *`，这正是「不许覆盖」的那道闸。
class _Dav {
  final Map<String, List<int>> files = <String, List<int>>{};

  /// 一共收到多少个请求（用来证明「口令太短时一个请求都没发」）。
  int requests = 0;

  /// 401 / 403 的开关。
  bool unauthorized = false;
  bool forbidden = false;

  /// GET vault.bin 一律回 404：模拟探测被绕过的情形，专门验证 PUT 的 412。
  bool hideVaultOnGet = false;

  /// 有没有在 PUT 上见到 `If-None-Match: *`。
  bool sawIfNoneMatch = false;

  late HttpServer _server;

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      requests += 1;
      final path = Uri.decodeComponent(request.uri.path);
      if (unauthorized) return _reply(request, 401);
      if (forbidden) return _reply(request, 403);

      switch (request.method) {
        case 'MKCOL':
          return _reply(request, 201);
        case 'PROPFIND':
          return _reply(
            request,
            207,
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:"></d:multistatus>',
          );
        case 'DELETE':
          files.remove(path);
          return _reply(request, 204);
        case 'GET':
        case 'HEAD':
          if (hideVaultOnGet && path.endsWith('/vault.bin')) {
            return _reply(request, 404);
          }
          final bytes = files[path];
          if (bytes == null) return _reply(request, 404);
          return _reply(request, 200, bytes);
        case 'PUT':
          if (request.headers.value('if-none-match') == '*') {
            sawIfNoneMatch = true;
            if (files.containsKey(path)) {
              await request.drain<void>();
              return _reply(request, 412);
            }
          }
          final body = <int>[];
          await for (final chunk in request) {
            body.addAll(chunk);
          }
          files[path] = body;
          return _reply(request, 201);
      }
      return _reply(request, 405);
    });
  }

  Future<void> close() => _server.close(force: true);

  Future<void> _reply(HttpRequest request, int code, [Object? body]) async {
    request.response.statusCode = code;
    if (body is String) {
      request.response.headers.contentType =
          ContentType('application', 'xml', charset: 'utf-8');
      request.response.add(utf8.encode(body));
    } else if (body is List<int>) {
      request.response.add(body);
    }
    await request.response.close();
  }
}

/// 和 App 的 SQLite 存储同一份契约，只是放在内存里。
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
  Future<List<String>> loadLists() async => state.containsKey('lists')
      ? (state['lists']!.split(',').where((name) => name.isNotEmpty).toList())
      : const [];

  @override
  Future<bool> addList(String name) async {
    final current = await loadLists();
    if (current.contains(name)) return false;
    state['lists'] = [...current, name].join(',');
    return true;
  }

  @override
  Future<void> deleteList(String name) async {
    final current = await loadLists();
    state['lists'] = current.where((item) => item != name).join(',');
  }

  @override
  Future<void> resetSyncState() async {
    state.clear();
    documents.clear();
  }
}

void main() {
  // 测试里用桌面端的「便宜参数」：opslimit 1、8 MiB。默认的 3 / 64 MiB 在
  // 纯 Dart 的 Argon2id 上要几秒，创建一次要算两份，测试会慢得没必要。
  // 参数写在文件里，生产默认值由 VaultFile.default* 决定、另有单元测试覆盖。
  const opsLimit = 1;
  const memLimit = 8 * 1024 * 1024;

  SyncSettings settingsFor(_Dav dav, {String deviceId = 'dev-a'}) => SyncSettings(
        url: dav.url,
        username: 'u',
        password: 'p',
        deviceId: deviceId,
        deviceName: '测试手机',
      );

  VaultFile vaultOnDrive(_Dav dav) =>
      VaultFile.parse(utf8.decode(dav.files['/remindsync/vault.bin']!));

  test('空网盘：创建成功，vault.bin 上传，返回 12 词，之后用这 12 词能解锁', () async {
    final dav = _Dav();
    await dav.start();
    addTearDown(dav.close);

    final store = _MemoryStore();
    await store.upsert(TaskItem(
      id: 'a1',
      title: '手机上已有的任务',
      createdAt: DateTime(2026, 1, 1, 9),
    ));
    final settings = settingsFor(dav);
    final controller = SyncController(store: store, deviceId: 'dev-a');

    final words = await controller.createVaultOnDrive(
      settings,
      'passphrase-1',
      opsLimit: opsLimit,
      memLimit: memLimit,
    );

    // 1. 12 词回来了，而且是自洽的（校验位对得上）。
    expect(words, hasLength(12));
    expect(RecoveryWords.isWellFormed(words), isTrue);

    // 2. 文件写到了桌面端的默认目录，而不是地址根上。
    expect(controller.hasVault, isTrue);
    expect(controller.resolvedRoot, 'remindsync');
    expect(dav.files.containsKey('/remindsync/vault.bin'), isTrue,
        reason: 'vault.bin 应该按电脑端的默认目录 remindsync/ 上传');

    // 3. 用这 12 个词能打开同一份数据，拿到的就是 controller 手上那把主密钥。
    final vault = vaultOnDrive(dav);
    expect(vault.wrapAlg, 'AES-KW');
    final byWords = await VaultFile.unlockWithRecovery(
      vault: vault,
      recoveryCode: words.join(' '),
    );
    expect(byWords, hasLength(32));
    expect(KeyDerivation.fingerprint(byWords), controller.fingerprint);

    // 4. 同一把主密钥也包在口令那一份里：两个入口都能开。
    final byPass = await VaultFile.unlockWithPassphrase(
      vault: vault,
      passphrase: 'passphrase-1',
    );
    expect(byPass, byWords);

    // 5. 本机现有任务已经按原来的推送逻辑上去了。
    expect(
      dav.files.keys.where((path) => path.startsWith('/remindsync/oplog/')),
      isNotEmpty,
      reason: '创建后应该把本机任务推一轮，否则另一台设备看不到任何东西',
    );
    expect(dav.files.keys, contains('/remindsync/manifest.bin'));
  });

  test('网盘上已经有 vault：再次创建被拒绝，原文件一个字节都没动', () async {
    final dav = _Dav();
    await dav.start();
    addTearDown(dav.close);

    // A 先当第一台。
    final first = SyncController(store: _MemoryStore(), deviceId: 'dev-a');
    await first.createVaultOnDrive(
      settingsFor(dav),
      'passphrase-1',
      opsLimit: opsLimit,
      memLimit: memLimit,
    );
    final before = List<int>.of(dav.files['/remindsync/vault.bin']!);

    // B 也想当第一台：必须被拒绝——那里面可能是别人还没抄下来的钥匙。
    final second = SyncController(store: _MemoryStore(), deviceId: 'dev-b');
    await expectLater(
      second.createVaultOnDrive(
        settingsFor(dav, deviceId: 'dev-b'),
        'another-passphrase',
        opsLimit: opsLimit,
        memLimit: memLimit,
      ),
      throwsA(predicate((error) =>
          '$error'.contains('已经有数据') && '$error'.contains('不能覆盖'))),
    );

    expect(dav.files['/remindsync/vault.bin'], before, reason: '原 vault 不能被覆盖');
    expect(second.hasVault, isTrue, reason: '被拒绝之后界面要能切回「用 12 词连接」');
  });

  test('探测被绕过时，PUT 上的 If-None-Match: * 也会挡住覆盖（412）', () async {
    final dav = _Dav();
    await dav.start();
    addTearDown(dav.close);

    final original =
        utf8.encode('{"version":1,"wrapAlg":"AES-KW","wraps":[]}');
    dav.files['/remindsync/vault.bin'] = original;
    // 服务器看不到已有文件（GET 回 404）：能挡住的只有 PUT 的条件写。
    dav.hideVaultOnGet = true;

    final controller = SyncController(store: _MemoryStore(), deviceId: 'dev-a');
    await expectLater(
      controller.createVaultOnDrive(
        settingsFor(dav),
        'passphrase-1',
        opsLimit: opsLimit,
        memLimit: memLimit,
      ),
      throwsA(predicate((error) => '$error'.contains('已经有数据'))),
    );

    expect(dav.sawIfNoneMatch, isTrue, reason: '创建必须带 If-None-Match: *，不能无脑覆盖');
    expect(dav.files['/remindsync/vault.bin'], original);
  });

  test('两台设备：A 创建，B 用 12 词解锁，读到同一份数据', () async {
    final dav = _Dav();
    await dav.start();
    addTearDown(dav.close);

    final storeA = _MemoryStore();
    await storeA.upsert(TaskItem(
      id: 'a1',
      title: 'A 建的任务',
      notes: '两台设备都要看到这一条',
      createdAt: DateTime(2026, 1, 1, 9),
    ));
    final controllerA = SyncController(store: storeA, deviceId: 'dev-a');
    final words = await controllerA.createVaultOnDrive(
      settingsFor(dav),
      'passphrase-1',
      opsLimit: opsLimit,
      memLimit: memLimit,
    );

    // B 是新设备：除了网盘地址和这 12 个词，什么都没有。
    final storeB = _MemoryStore();
    final controllerB = SyncController(store: storeB, deviceId: 'dev-b');
    final settingsB = settingsFor(dav, deviceId: 'dev-b').copyWith(
      credential: words.join(' '),
    );
    await controllerB.unlock(settingsB);
    expect(controllerB.fingerprint, controllerA.fingerprint,
        reason: '两边算出来的主密钥必须一样，否则永远读不到同一份数据');

    final outcome = await controllerB.engine(settingsB).syncOnce();
    expect(outcome.ok, isTrue, reason: outcome.message);
    final titles = storeB.tasks.map((task) => task.title).toList();
    expect(titles, contains('A 建的任务'), reason: 'B 没有拉到 A 上传的任务：${outcome.message}');
    expect(storeB.tasks.first.notes, '两台设备都要看到这一条');
  });

  test('口令少于 8 位：直接拒绝，一个请求都不发', () async {
    final dav = _Dav();
    await dav.start();
    addTearDown(dav.close);

    final controller = SyncController(store: _MemoryStore(), deviceId: 'dev-a');
    await expectLater(
      controller.createVaultOnDrive(settingsFor(dav), '1234567'),
      throwsA(predicate((error) => '$error'.contains('至少 8'))),
    );

    expect(dav.requests, 0, reason: '口令校验要在任何网络请求之前');
    expect(dav.files, isEmpty);
    expect(controller.hasVault, isFalse);
  });

  test('401：说成账号或应用密码不正确，不建文件', () async {
    final dav = _Dav();
    await dav.start();
    addTearDown(dav.close);
    dav.unauthorized = true;

    final controller = SyncController(store: _MemoryStore(), deviceId: 'dev-a');
    await expectLater(
      controller.createVaultOnDrive(
        settingsFor(dav),
        'passphrase-1',
        opsLimit: opsLimit,
        memLimit: memLimit,
      ),
      throwsA(predicate((error) =>
          '$error'.contains('账号或应用密码不正确') && '$error'.contains('401'))),
    );
    expect(dav.files, isEmpty);
  });

  test('403：说清楚是地址/权限问题，别让用户去改密码', () async {
    final dav = _Dav();
    await dav.start();
    addTearDown(dav.close);
    dav.forbidden = true;

    final controller = SyncController(store: _MemoryStore(), deviceId: 'dev-a');
    await expectLater(
      controller.createVaultOnDrive(
        settingsFor(dav),
        'passphrase-1',
        opsLimit: opsLimit,
        memLimit: memLimit,
      ),
      throwsA(predicate((error) =>
          '$error'.contains('不允许访问') && '$error'.contains('WebDAV 根路径'))),
    );
    expect(dav.files, isEmpty);
  });
}

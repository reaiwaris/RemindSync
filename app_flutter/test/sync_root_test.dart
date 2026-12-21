/// Which folder inside the drive the phone talks to.
///
/// The two clients disagreed about a blank 同步目录: the desktop app always writes
/// into `remindsync/` under the address, while this app used to read "blank" as
/// "the address itself". Two clients, one drive, two folders — they could not
/// have synced, and nothing said so.
///
/// A blank field now means "work it out": `remindsync/` is tried first, the bare
/// address second, and a filled-in field is always used exactly as typed.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/sync_controller.dart';
import 'package:remindsync/sync/sync_settings.dart';
import 'package:remindsync/sync/sync_store.dart';

/// The vault the desktop writes, with the recovery code that opens it.
///
/// Same vector `vault_test.dart` uses: Argon2id13 with the cheap test cost, so
/// this stays a few hundred milliseconds rather than a second per unlock.
const String _words =
    'river stone apple cloud tiger maple ocean ember frost honey ivory temple';
const String _vaultJson =
    '{"version":1,"createdAt":0,"wrapAlg":"AES-KW","wraps":[{"type":"passphrase","kdf":{"alg":"argon2id13","salt":"5CqHH1KBE6RhwSypoePHNg","opslimit":1,"memlimit":8388608},"nonce":"","ciphertext":"0HVtks8z2nO1SbIyXJ2Y77-ombP3EhfVg1_JKyGIyYzOp3xCHTeDQQ"},{"type":"recovery","kdf":{"alg":"argon2id13","salt":"OOeDxnenX8L_MuTRPBQNoQ","opslimit":1,"memlimit":8388608},"nonce":"","ciphertext":"2hnXqiORHIsxGFkZxdUD9tof6mRxbseggxbDL0h1U8VpdWr2PBC6GQ"}]}';

/// A store with nothing in it: these tests are about which folder on the drive
/// the phone reads, not about tasks.
class _EmptyStore implements SyncStore {
  final Map<String, String> state = <String, String>{};

  /// 这一轮有没有把「已经同步过」的记录清掉。
  bool reset = false;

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
    reset = true;
    state.clear();
  }
}

void main() {
  /// A drive that only answers under the paths handed to it.
  Future<HttpServer> serve(Map<String, String> files) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final body = files[request.uri.path];
      if (body == null) {
        request.response.statusCode = 404;
        await request.response.close();
        return;
      }
      request.response.statusCode = 200;
      request.response.add(utf8.encode(body));
      await request.response.close();
    });
    return server;
  }

  SyncSettings settingsFor(String url) => SyncSettings(
        url: url,
        username: 'u',
        password: 'p',
        credential: _words,
        deviceId: 'test-device',
      );

  test('a blank folder finds the desktop vault under remindsync', () async {
    final server = await serve(<String, String>{
      // The desktop's folder. The bare address holds a *different* vault — the
      // leftover that made the phone unlock one vault and trip over another's data.
      '/remindsync/vault.bin': _vaultJson,
      '/vault.bin': '{"version":1,"wrapAlg":"AES-KW","wraps":[]}',
    });
    addTearDown(() => server.close(force: true));

    final controller =
        SyncController(store: _EmptyStore(), deviceId: 'test-device');
    await controller.unlock(settingsFor('http://127.0.0.1:${server.port}'));

    // The desktop's folder won, even though the address itself has a vault too.
    expect(controller.resolvedRoot, 'remindsync');
  });

  test('同一目录换了同步密钥，会清掉旧 vault 的同步记录', () async {
    final server = await serve(<String, String>{
      '/remindsync/vault.bin': _vaultJson,
    });
    addTearDown(() => server.close(force: true));

    final store = _EmptyStore()
      ..state['syncRoot'] = 'remindsync'
      ..state['syncVault'] = 'old-vault-fingerprint';
    final controller =
        SyncController(store: store, deviceId: 'test-device');
    await controller.unlock(settingsFor('http://127.0.0.1:${server.port}'));

    expect(store.reset, isTrue);
    expect(store.state['syncVault'], controller.fingerprint);
  });

  test('升级后老设备没有 vault 指纹时，会重传一次本机任务', () async {
    final futureVault =
        _vaultJson.replaceFirst('"createdAt":0', '"createdAt":4102444800000');
    final server = await serve(<String, String>{
      '/remindsync/vault.bin': futureVault,
    });
    addTearDown(() => server.close(force: true));

    final store = _EmptyStore()
      ..state['syncRoot'] = 'remindsync'
      ..state['lastSyncAt'] = '2100-01-02T00:00:00.000Z';
    final controller =
        SyncController(store: store, deviceId: 'test-device');
    await controller.unlock(settingsFor('http://127.0.0.1:${server.port}'));

    expect(store.reset, isTrue);
  });

  test('主机名没带 /dav 时，优先用电脑端那个 /dav 目录', () async {
    final server = await serve(<String, String>{
      // 电脑端（坚果云的地址存成 .../dav）：真正要读的那一份。
      '/dav/remindsync/vault.bin': _vaultJson,
      // 手机以前自己写的那一份，就在主机名下面。它也在，但不是要的那个。
      '/remindsync/vault.bin': '{"version":1,"wrapAlg":"AES-KW","wraps":[]}',
    });
    addTearDown(() => server.close(force: true));

    final controller =
        SyncController(store: _EmptyStore(), deviceId: 'test-device');
    await controller.unlock(settingsFor('http://127.0.0.1:${server.port}')
        .copyWith(root: 'remindsync'));

    // 两边必须落在同一个目录上：地址补上 /dav，目录还是 remindsync。
    expect(controller.resolvedRoot, startsWith('dav/'));
    expect(controller.resolvedRoot, contains('remindsync'));
  });

  test('with no remindsync folder the address itself is used', () async {
    final server = await serve(<String, String>{
      '/vault.bin': _vaultJson,
    });
    addTearDown(() => server.close(force: true));

    final controller =
        SyncController(store: _EmptyStore(), deviceId: 'test-device');
    await controller.unlock(settingsFor('http://127.0.0.1:${server.port}'));

    expect(controller.resolvedRoot, '');
  });

  test('a typed folder is used exactly as typed', () async {
    final server = await serve(<String, String>{
      '/backup/vault.bin': _vaultJson,
      '/remindsync/vault.bin': _vaultJson,
    });
    addTearDown(() => server.close(force: true));

    final controller =
        SyncController(store: _EmptyStore(), deviceId: 'test-device');
    await controller.unlock(
        settingsFor('http://127.0.0.1:${server.port}').copyWith(root: 'backup'));

    expect(controller.resolvedRoot, 'backup');
  });

  test('when nothing is there the message names the folder it tried', () async {
    final server = await serve(<String, String>{});
    addTearDown(() => server.close(force: true));

    final controller =
        SyncController(store: _EmptyStore(), deviceId: 'test-device');
    await expectLater(
      controller.unlock(settingsFor('http://127.0.0.1:${server.port}')),
      throwsA(predicate((error) =>
          '$error'.contains('vault.bin 不存在') && '$error'.contains('同步目录'))),
    );
  });

  test('换了同步目录之后，本机「已同步」的记录会被清掉', () async {
    // 第一轮：只有主机名下面那个目录（手机以前自己用的那个）。
    final files = <String, String>{'/remindsync/vault.bin': _vaultJson};
    final server = await serve(files);
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}';

    final store = _EmptyStore();
    final controller = SyncController(store: store, deviceId: 'test-device');
    await controller.unlock(settingsFor(url));
    expect(controller.resolvedRoot, 'remindsync');
    expect(store.reset, isFalse, reason: '第一次同步没有可清的东西');
    expect(store.state['syncRoot'], 'remindsync');

    // 第二轮：电脑端的 /dav 目录出现了，解析结果变了。
    files['/dav/remindsync/vault.bin'] = _vaultJson;
    final again = SyncController(store: store, deviceId: 'test-device');
    await again.unlock(settingsFor(url));

    expect(again.resolvedRoot, 'dav/remindsync');
    expect(store.reset, isTrue, reason: '换了目录就要把整份历史重新发一遍');
    expect(store.state['syncRoot'], 'dav/remindsync');
  });
}

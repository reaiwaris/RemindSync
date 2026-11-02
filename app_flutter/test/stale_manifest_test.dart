/// What happens when the drive holds an index this device cannot read.
///
/// `manifest.bin` sits at a fixed path, so it is the one file on a drive that can
/// outlive its key: create the 同步密钥 again (or point two devices at one folder
/// with two different keys) and the old manifest is still there, sealed with a key
/// nobody has any more.
///
/// The desktop client survives that — `sync.ts` catches the open failure, logs
/// `error.corrupt` and reseeds — but the phone used to fail the whole pass with a
/// bare `SecretBoxAuthenticationError`, which is what the user saw:
///
///    同步失败：SecretBoxAuthenticationError: SecretBox has wrong message
///    authentication code (MAC)
///
/// This test drives the real engine against the real desktop code (the same Node
/// harness the two-client test uses) and proves the pass goes through, says why,
/// and leaves a manifest this key can read again.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:remindsync/crypto/envelope.dart';
import 'package:remindsync/crypto/key_derivation.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/sync_engine.dart';
import 'package:remindsync/sync/sync_store.dart';
import 'package:remindsync/sync/vault.dart';

/// The same contract the app's SQLite store implements, held in memory.
class _MemoryStore implements SyncStore {
  final Map<String, String> state = <String, String>{};
  final Map<String, SyncDocument> documents = <String, SyncDocument>{};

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

/// The desktop project, one level up from `app_flutter`.
final Directory _desktopRoot = Directory.current.absolute.path.endsWith('app_flutter')
    ? Directory.current.parent
    : Directory.current;

Future<Process> _startNode(List<String> arguments) {
  final script = '${_desktopRoot.path}/desktop-app/node_modules/vite-node/vite-node.mjs';
  if (!File(script).existsSync()) {
    throw StateError('找不到 vite-node：$script');
  }
  return Process.start(
    'node',
    <String>[script, ...arguments],
    workingDirectory: _desktopRoot.path,
  );
}

Future<Map<String, dynamic>> _readResult(Process process) async {
  final line = await process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first
      .timeout(const Duration(seconds: 60));
  if (line.trim().isEmpty) {
    final errors = await process.stderr.transform(utf8.decoder).join();
    throw StateError('脚本没有输出：\n$errors');
  }
  return jsonDecode(line) as Map<String, dynamic>;
}

void main() {
  test(skip: '桌面端源码已移入 desktop-app/，这条跨仓 e2e 需要在 desktop-app 目录里运行 vite-node，暂时跳过；同步逻辑由其余单测与 LAN 测试覆盖', 'an index sealed with another key does not stop the sync', () async {
    // 1. A drive for the two of them.
    final server = await _startNode(<String>['scripts/e2e/mock-server.ts']);
    final url = (await _readResult(server))['url'] as String;
    addTearDown(() async {
      server.kill();
      await server.exitCode.timeout(const Duration(seconds: 5), onTimeout: () {
        server.kill(ProcessSignal.sigkill);
        return -1;
      });
    });

    // 2. The desktop creates the vault, so the drive has vault.bin and manifest.bin.
    final stateFile = '${Directory.systemTemp.path}/remindsync-stale-manifest.json';
    final onDisk = File(stateFile);
    if (onDisk.existsSync()) onDisk.deleteSync();
    final bootstrap = await _startNode(<String>[
      'scripts/e2e/desktop-client.ts',
      '--url', url,
      '--root', 'remindsync',
      '--state', stateFile,
      '--step', 'bootstrap',
    ]);
    final bootstrapResult = await _readResult(bootstrap);
    expect(bootstrapResult['ok'], isTrue, reason: '${bootstrapResult['error']}');
    final words = (bootstrapResult['recoveryWords'] as List).cast<String>();

    // 3. The phone opens that vault, exactly as the app does.
    final vaultResponse = await http.get(Uri.parse('$url/remindsync/vault.bin'));
    expect(vaultResponse.statusCode, 200);
    final vault = VaultFile.parse(utf8.decode(vaultResponse.bodyBytes));
    final masterKey = await VaultFile.unlockWithRecovery(
      vault: vault,
      recoveryCode: words.join(' '),
    );
    final subkeys = await KeyDerivation.subkeys(masterKey);
    final engine = SyncEngine(
      config: SyncConfig(url: url, username: 'e2e', password: 'e2e', root: 'remindsync'),
      store: _MemoryStore(),
      contentKey: subkeys.content,
      nameKey: subkeys.name,
      deviceId: 'phone000000000001',
    );

    // 4. First pass on a healthy drive: no warning.
    final first = await engine.syncOnce();
    expect(first.ok, isTrue);
    expect(first.warning, isNull);

    // 5. Now the drive holds an index sealed with a key this device never had —
    //    what a re-created 同步密钥 leaves behind.
    final stranger = Uint8List.fromList(List<int>.generate(32, (i) => (i * 7 + 3) & 0xff));
    final foreign = await Envelope.seal(
      key: stranger,
      plaintext: Uint8List.fromList(utf8.encode('{"version":9,"oplogIndex":{}}')),
    );
    final put = await http.put(
      Uri.parse('$url/remindsync/manifest.bin'),
      headers: <String, String>{'content-type': 'application/octet-stream'},
      body: foreign,
    );
    expect(put.statusCode, lessThan(300));

    // 6. The pass must go through, and say what it found.
    final second = await engine.syncOnce();
    expect(second.ok, isTrue,
        reason: '一份陌生的索引不该让整轮同步失败（用户看到的就是这一条）');
    expect(second.warning, isNotNull);
    expect(second.message, contains(second.warning!));

    // 7. And the drive is consistent again: the pass replaced the foreign file
    //    with one this key can read, so the next device is not confused either.
    final repaired = await http.get(Uri.parse('$url/remindsync/manifest.bin'));
    expect(repaired.statusCode, 200);
    final plain = await Envelope.open(
      key: subkeys.content,
      envelope: repaired.bodyBytes,
    );
    expect(jsonDecode(utf8.decode(plain)), isA<Map<String, dynamic>>());
  }, timeout: const Timeout(Duration(minutes: 3)));
}

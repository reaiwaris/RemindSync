/// The proof that the sync really works: two clients, one WebDAV drive.
///
/// One client is the desktop app — the real `src/core/sync.ts` engine, run
/// headless by `scripts/e2e/desktop-client.ts`. The other is this app: the real
/// [SyncEngine], the real crypto, the real field mapping. They share nothing
/// but the drive, so anything they agree on has to be the protocol.
///
/// The test walks the whole story:
///
///   1. the desktop creates the vault and publishes it,
///   2. the phone opens that vault with the twelve words and pulls the
///      desktop's task,
///   3. the phone writes a task of its own and pushes it,
///   4. the desktop pulls again and finds the phone's task,
///   5. and the phone still has the desktop's task afterwards — one device's
///      write does not wipe the other's.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:remindsync/crypto/key_derivation.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/sync_engine.dart';
import 'package:remindsync/sync/sync_store.dart';
import 'package:remindsync/sync/vault.dart';

/// The store the phone uses in this test: the same contract as the app's
/// SQLite store, but in memory.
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

/// The desktop repository, one directory up from this package.
Directory get _desktopRoot {
  final parent = Directory.current.parent;
  if (!Directory('${parent.path}/desktop-app/scripts/e2e').existsSync()) {
    throw StateError('找不到桌面端代码：${parent.path}');
  }
  return parent;
}

Future<Process> _startNode(List<String> arguments) async {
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

/// Read the first JSON line the script printed.
///
/// The mock server keeps running, so its output stream never ends — waiting for
/// the end of the stream would hang the test.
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
  test(skip: '桌面端源码已移入 desktop-app/，这条跨仓 e2e 需要在 desktop-app 目录里运行 vite-node，暂时跳过；同步逻辑由其余单测与 LAN 测试覆盖', 'the phone and the desktop share one WebDAV drive', () async {
    // 1. A WebDAV host for the two of them to talk to.
    final server = await _startNode(<String>['scripts/e2e/mock-server.ts']);
    final serverResult = await _readResult(server);
    final url = serverResult['url'] as String;
    addTearDown(() async {
      server.kill();
      await server.exitCode.timeout(const Duration(seconds: 5), onTimeout: () {
        server.kill(ProcessSignal.sigkill);
        return -1;
      });
    });

    // 2. The desktop creates the vault and puts a task on the drive.
    final stateFile = '${Directory.systemTemp.path}/remindsync-e2e-state.json';
    final stateFileOnDisk = File(stateFile);
    if (stateFileOnDisk.existsSync()) stateFileOnDisk.deleteSync();
    final bootstrap = await _startNode(<String>[
      'scripts/e2e/desktop-client.ts',
      '--url',
      url,
      '--root',
      'remindsync',
      '--state',
      stateFile,
      '--step',
      'bootstrap',
    ]);
    final bootstrapResult = await _readResult(bootstrap);
    expect(bootstrapResult['ok'], isTrue, reason: '${bootstrapResult['error']}');
    final recoveryWords = (bootstrapResult['recoveryWords'] as List).cast<String>();
    expect(recoveryWords, hasLength(12));

    final addTask = await _startNode(<String>[
      'scripts/e2e/desktop-client.ts',
      '--url',
      url,
      '--root',
      'remindsync',
      '--state',
      stateFile,
      '--step',
      'add',
      '--title',
      '桌面写的任务',
    ]);
    final addResult = await _readResult(addTask);
    expect(addResult['ok'], isTrue, reason: '${addResult['error']}');
    final desktopTasks = (addResult['tasks'] as List).cast<Map<String, dynamic>>();
    expect(desktopTasks, hasLength(1));
    expect(desktopTasks.first['title'], '桌面写的任务');

    // 3. The phone opens the vault the desktop published, with the twelve words.
    final vaultResponse = await http.get(Uri.parse('$url/remindsync/vault.bin'));
    expect(vaultResponse.statusCode, 200);
    final vault = VaultFile.parse(utf8.decode(vaultResponse.bodyBytes));
    final masterKey = await VaultFile.unlockWithRecovery(
      vault: vault,
      recoveryCode: recoveryWords.join(' '),
    );
    final subkeys = await KeyDerivation.subkeys(masterKey);

    final store = _MemoryStore();
    final phoneEngine = SyncEngine(
      // The mock host does not check the credentials, but the app insists on
      // a filled-in account, so give it one.
      config: SyncConfig(url: url, username: 'e2e', password: 'e2e', root: 'remindsync'),
      store: store,
      contentKey: subkeys.content,
      nameKey: subkeys.name,
      deviceId: 'phone000000000001',
      deviceName: 'e2e-phone',
    );

    // 4. The phone pulls: the desktop's task shows up here.
    final firstSync = await phoneEngine.syncOnce();
    expect(firstSync.ok, isTrue, reason: firstSync.message);
    final pulled = store.tasks.where((task) => task.title == '桌面写的任务').toList();
    expect(pulled, hasLength(1), reason: '手机没有拉到桌面的任务：${firstSync.message}');
    expect(pulled.first.priority, Priority.high);
    expect(pulled.first.dueAt, isNotNull);
    expect(pulled.first.tags, contains('桌面'));
    expect(pulled.first.listName, '工作');

    // 5. The phone writes a task of its own and pushes it.
    await store.upsert(TaskItem(
      id: 'phone-task-1',
      title: '手机写的任务',
      listName: '工作',
      dueAt: DateTime(2026, 10, 21, 9),
      priority: Priority.low,
      notes: '手机上的备注',
      createdAt: DateTime(2026, 10, 20, 12),
    ));
    final secondSync = await phoneEngine.syncOnce();
    expect(secondSync.ok, isTrue, reason: secondSync.message);
    expect(secondSync.pushed, greaterThan(0), reason: '手机没有推送自己的修改');

    // 6. The desktop pulls again and finds the phone's task.
    final desktopSync = await _startNode(<String>[
      'scripts/e2e/desktop-client.ts',
      '--url',
      url,
      '--root',
      'remindsync',
      '--state',
      stateFile,
      '--step',
      'sync',
    ]);
    final desktopResult = await _readResult(desktopSync);
    expect(desktopResult['ok'], isTrue, reason: '${desktopResult['error']}');
    // 6a. 标签：手机给任务加标签，电脑端要能看到。
    //
    // 标签走 `tag:<名字> = true` 这种字段，纯文本，理论上不会像清单那样按 id 分裂。
    await store.upsert(TaskItem(
      id: 'phone-task-1',
      title: '手机写的任务',
      listName: '工作',
      dueAt: DateTime(2026, 10, 21, 9),
      priority: Priority.low,
      notes: '手机上的备注',
      tags: const ['标签甲', '标签乙'],
      createdAt: DateTime(2026, 10, 20, 12),
    ));
    final tagSync = await phoneEngine.syncOnce();
    expect(tagSync.ok, isTrue, reason: tagSync.message);
    final tagResult = await _startNode(<String>[
      'scripts/e2e/desktop-client.ts',
      '--url', url,
      '--root', 'remindsync',
      '--state', stateFile,
      '--step', 'sync',
    ]);
    final tagPayload = await _readResult(tagResult);
    final tagTasks = (tagPayload['tasks'] as List).cast<Map<String, dynamic>>();
    final tagged = tagTasks.firstWhere(
      (task) => task['title'] == '手机写的任务',
      orElse: () => <String, dynamic>{},
    );
    expect(tagged['tags'], contains('标签甲'),
        reason: '电脑端没有收到标签：${tagged['tags']}');

    // 6a-2. 电脑端删掉一个标签，手机端要跟着消失。
    final untag = await _startNode(<String>[
      'scripts/e2e/desktop-client.ts',
      '--url', url,
      '--root', 'remindsync',
      '--state', stateFile,
      '--step', 'tag',
      '--id', 'phone-task-1',
      // 电脑端时钟慢一小时：真实环境里两端时间本来就对不齐。
      '--skew', '-3600000',
      '--removeTag', '标签甲',
    ]);
    final untagResult = await _readResult(untag);
    expect(untagResult['ok'], isTrue, reason: '${untagResult['error']}');

    final afterUntag = await phoneEngine.syncOnce();
    expect(afterUntag.ok, isTrue, reason: afterUntag.message);
    final localTask =
        store.tasks.firstWhere((task) => task.id == 'phone-task-1');
    expect(localTask.tags, isNot(contains('标签甲')),
        reason: '电脑端删掉的标签在手机上还在：${localTask.tags}');

    // 6a-3. 电脑端**加**标签，手机端也要出现。
    final addTag = await _startNode(<String>[
      'scripts/e2e/desktop-client.ts',
      '--url', url,
      '--root', 'remindsync',
      '--state', stateFile,
      '--step', 'tag',
      '--id', 'phone-task-1',
      '--addTag', '电脑加的',
    ]);
    final addTagResult = await _readResult(addTag);
    expect(addTagResult['ok'], isTrue, reason: '${addTagResult['error']}');

    final afterAdd = await phoneEngine.syncOnce();
    expect(afterAdd.ok, isTrue, reason: afterAdd.message);
    final addedTask =
        store.tasks.firstWhere((task) => task.id == 'phone-task-1');
    expect(addedTask.tags, contains('电脑加的'),
        reason: '电脑端加的标签手机没收到：${addedTask.tags}');

    final seen = (desktopResult['tasks'] as List).cast<Map<String, dynamic>>();
    final titles = seen.map((task) => task['title']).toList();
    expect(titles, contains('桌面写的任务'));
    expect(titles, contains('手机写的任务'), reason: '桌面没有看到手机写的任务');
    final phoneTask = seen.firstWhere((task) => task['title'] == '手机写的任务');
    expect(phoneTask['priority'], 'low');
    expect(phoneTask['dueAt'], isA<int>());

    // 7. And the phone still has the desktop's task: one side's write did not
    //    wipe the other.
    final thirdSync = await phoneEngine.syncOnce();
    expect(thirdSync.ok, isTrue, reason: thirdSync.message);
    final titlesOnPhone = store.tasks.map((task) => task.title).toList();
    expect(titlesOnPhone, contains('桌面写的任务'));
    expect(titlesOnPhone, contains('手机写的任务'));

    // 8. A delete travels too: the phone deletes the desktop's task, and the
    //    desktop no longer sees it.
    await store.delete(pulled.first.id);
    final deleteSync = await phoneEngine.syncOnce();
    expect(deleteSync.ok, isTrue, reason: deleteSync.message);
    expect(deleteSync.pushed, greaterThan(0), reason: '删除没有推送出去');

    final desktopAfterDelete = await _startNode(<String>[
      'scripts/e2e/desktop-client.ts',
      '--url',
      url,
      '--root',
      'remindsync',
      '--state',
      stateFile,
      '--step',
      'sync',
    ]);
    final afterResult = await _readResult(desktopAfterDelete);
    expect(afterResult['ok'], isTrue, reason: '${afterResult['error']}');
    final titlesAfter = (afterResult['tasks'] as List)
        .cast<Map<String, dynamic>>()
        .map((task) => task['title'])
        .toList();
    expect(titlesAfter, isNot(contains('桌面写的任务')), reason: '桌面还留着手机删掉的任务');
    expect(titlesAfter, contains('手机写的任务'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}

/// 「电脑端建的清单，手机上找不到」这条 bug 的回归测试。
///
/// 现象：两端都显示「已同步」，任务本身也确实过去了，但手机端的清单页里
/// 没有电脑端那张清单——按清单筛选也筛不出来。
///
/// 根因是两端的清单模型不一样：
///
///  * 手机端有**独立的清单表**（`lists`：name + position + deleted_at），
///    清单页、筛选项都是照着这张表画的；
///  * 电脑端**没有清单实体**，清单只是任务上的一个字符串字段
///    （`listId` / `listName` 存的都是名字，见 `adapter.ts`）。
///
/// 所以电脑端「建清单」不会产生任何清单数据，任务同步过去时只带了一个
/// `listName`。手机端把任务落库了，却没人把这个名字补进清单表——任务上
/// 写着「测试」，清单表里没有「测试」。
///
/// 修法：拉取时把任务上出现过的清单名补进本地清单表（[SyncEngine] 里的
/// `_seenListNames`）。这里钉住三件事：
///
///  1. 拉到带清单名的任务 → 清单表里出现这个名字；
///  2. 补进来的清单不会重复（下一轮同步不会变成两个）；
///  3. 没带清单名的任务不会被塞进某个清单。
///
/// 空清单（一条任务都没有）不在这条修复的范围里：那需要清单自己作为一份
/// 文档同步（`l:<id>`），两端目前都不写，见 `sync_engine.dart` 的 3b。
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
///
/// 清单表刻意做得和真实那张一样（按加入顺序、同名不重复），这样「补进来
/// 会不会重复」才测得出来。
class _MemoryStore implements SyncStore {
  final List<TaskItem> tasks = <TaskItem>[];
  final Map<String, SyncDocument> documents = <String, SyncDocument>{};
  final Map<String, String> state = <String, String>{};

  /// 清单表：名字 → 位置。顺序按位置排。
  final Map<String, int> lists = <String, int>{};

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
  Future<List<String>> loadLists() async {
    final names = lists.keys.toList()
      ..sort((a, b) => lists[a]!.compareTo(lists[b]!));
    return names;
  }

  @override
  Future<bool> addList(String name) async {
    if (lists.containsKey(name)) return false;
    final next = lists.isEmpty
        ? 0
        : lists.values.reduce((a, b) => a > b ? a : b) + 1;
    lists[name] = next;
    return true;
  }

  @override
  Future<void> deleteList(String name) async {
    lists.remove(name);
  }

  @override
  Future<void> resetSyncState() async {
    state.clear();
    documents.clear();
  }
}

void main() {
  const url = 'https://dav.example.com/dav';
  const root = 'remindsync';

  /// 造一个只回放远端数据的网盘：`ops` 是电脑端写的那些操作。
  Future<(SyncEngine, _MemoryStore, List<Map<String, dynamic>>)> setUpDrive({
    required List<Map<String, dynamic>> ops,
    _MemoryStore? store,
    List<String> orphanOpIds = const <String>[],
  }) async {
    final masterKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final subkeys = await KeyDerivation.subkeys(masterKey);
    final stamp = Hlc(DateTime.now().millisecondsSinceEpoch - 60000, 0, 'desktop');

    final oplogIndex = <String, dynamic>{};
    final files = <String, Uint8List>{};
    for (final op in ops) {
      final opId = op['opId'] as String;
      oplogIndex[opId] = {
        'size': 1,
        'hlc': hlcToJson(stamp),
        'deviceId': 'desktop',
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

    final manifest = <String, dynamic>{
      'version': 1,
      'deviceId': 'desktop',
      'deviceName': '电脑',
      'oplogIndex': oplogIndex,
      'updatedAt': stamp.wallMs,
    };
    // 索引里登记了、文件却不在的那些：用来测「取不到文件」这条诊断。
    for (final opId in orphanOpIds) {
      oplogIndex[opId] = {
        'size': 1,
        'hlc': hlcToJson(stamp),
        'deviceId': 'desktop',
      };
    }
    files['/dav/$root/manifest.bin'] = await Envelope.seal(
      key: subkeys.content,
      plaintext: Uint8List.fromList(utf8.encode(jsonEncode(manifest))),
    );

    final pushed = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'MKCOL') return http.Response('', 201);
      if (request.method == 'PUT') {
        final bytes = request.bodyBytes;
        if (path.startsWith('/dav/$root/oplog/')) {
          final plain =
              await Envelope.open(key: subkeys.content, envelope: bytes);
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
      if (request.method == 'PROPFIND') return http.Response('', 207);
      return http.Response('', 405);
    });

    final engine = SyncEngine(
      config: const SyncConfig(
        url: url,
        username: 'me',
        password: 'secret',
        root: root,
      ),
      store: store ?? _MemoryStore(),
      contentKey: subkeys.content,
      nameKey: subkeys.name,
      deviceId: 'phone000000000001',
      deviceName: '手机',
      client: client,
    );
    return (engine, store ?? _MemoryStore(), pushed);
  }

  /// 电脑端写的一条任务：清单只写在任务的 `listId` / `listName` 上。
  Map<String, dynamic> desktopTaskOp({
    required String taskId,
    required String title,
    String? listName,
  }) {
    final stamp = Hlc(DateTime.now().millisecondsSinceEpoch - 60000, 0, 'desktop');
    final patches = <Map<String, dynamic>>[
      {'key': 'title', 'value': title, 'hlc': hlcToJson(stamp)},
      {'key': 'createdAt', 'value': stamp.wallMs, 'hlc': hlcToJson(stamp)},
    ];
    if (listName != null) {
      // 电脑端两个字段都写名字（adapter.ts 的 taskToFields）。
      patches.add({
        'key': 'listId',
        'value': listName,
        'hlc': hlcToJson(stamp),
      });
      patches.add({
        'key': 'listName',
        'value': listName,
        'hlc': hlcToJson(stamp),
      });
    }
    return <String, dynamic>{
      'opId': 'op-$taskId',
      'deviceId': 'desktop',
      'hlc': hlcToJson(stamp),
      'docId': 't:$taskId',
      'kind': 'update',
      'patches': patches,
      'ts': stamp.wallMs,
    };
  }

  test('电脑端建的清单：任务同步过来时，清单名也补进手机端的清单表', () async {
    final store = _MemoryStore();
    final (engine, _, _) = await setUpDrive(
      ops: [
        desktopTaskOp(taskId: 'task-1', title: '测试', listName: '测试'),
      ],
      store: store,
    );

    final outcome = await engine.syncOnce();
    expect(outcome.ok, isTrue, reason: outcome.message);

    // 任务确实到了（这一直是好的）。
    expect(store.tasks, hasLength(1));
    expect(store.tasks.single.listName, '测试');

    // 关键：清单表里也要有它。以前这里是空的——任务在、清单不在，
    // 手机端的清单页就找不到电脑端那张清单。
    expect(
      await store.loadLists(),
      contains('测试'),
      reason: '电脑端建的清单没有补进手机端的清单表',
    );
  });

  test('同一张清单不会被补成两个', () async {
    final store = _MemoryStore();
    final (engine, _, _) = await setUpDrive(
      ops: [
        desktopTaskOp(taskId: 'task-1', title: '甲', listName: '工作'),
        desktopTaskOp(taskId: 'task-2', title: '乙', listName: '工作'),
        desktopTaskOp(taskId: 'task-3', title: '丙', listName: '工作'),
      ],
      store: store,
    );

    final first = await engine.syncOnce();
    expect(first.ok, isTrue, reason: first.message);

    final lists = await store.loadLists();
    expect(lists.where((name) => name == '工作'), hasLength(1),
        reason: '三条任务同属一张清单，清单表里只该有一条');
  });

  test('多轮同步之间也不会重复补', () async {
    final store = _MemoryStore();
    final (engine, _, _) = await setUpDrive(
      ops: [desktopTaskOp(taskId: 'task-1', title: '甲', listName: '工作')],
      store: store,
    );

    await engine.syncOnce();
    await engine.syncOnce();
    await engine.syncOnce();

    expect(store.lists, hasLength(1), reason: '同一张清单补出了多行');
  });

  test('没带清单名的任务不会被塞进某个清单', () async {
    final store = _MemoryStore();
    final (engine, _, _) = await setUpDrive(
      ops: [desktopTaskOp(taskId: 'task-1', title: '随手记')],
      store: store,
    );

    final outcome = await engine.syncOnce();
    expect(outcome.ok, isTrue, reason: outcome.message);

    expect(store.tasks, hasLength(1));
    expect(await store.loadLists(), isEmpty,
        reason: '任务没有清单，不该凭空造一张空名清单出来');
  });

  test('补进来的清单名和任务上写的一致（不会变成一串 id）', () async {
    final store = _MemoryStore();
    final (engine, _, _) = await setUpDrive(
      ops: [
        desktopTaskOp(taskId: 'task-1', title: '测试', listName: '测试'),
      ],
      store: store,
    );

    await engine.syncOnce();

    final lists = await store.loadLists();
    expect(lists, ['测试']);
    // 手机端清单是按名字对齐的：名字里出现 uuid 就说明映射又走偏了。
    for (final name in lists) {
      expect(
        RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-').hasMatch(name),
        isFalse,
        reason: '清单表里不该出现内部 id：$name',
      );
    }
  });

  test('老版本同步下来、清单表还缺着的任务，下一轮同步补上', () async {
    // 用户升级前就已经同步过这条任务了：任务在本地，清单表里没有它。
    // 那条 op 早就 applied 过，这一轮不会再走 _applyRemote —— 只靠
    // 「拉取时顺手记」永远补不到它了。
    final store = _MemoryStore();
    await store.upsert(
      const TaskItem(id: 'old-task', title: '早就同步下来的', listName: '历史清单'),
    );
    expect(store.lists, isEmpty, reason: '前提：清单表里还没有它');

    final (engine, _, _) = await setUpDrive(ops: [], store: store);
    final outcome = await engine.syncOnce();
    expect(outcome.ok, isTrue, reason: outcome.message);

    expect(
      await store.loadLists(),
      contains('历史清单'),
      reason: '本地已有任务上的清单名没有被补进清单表',
    );
  });

  /// 「已同步却什么都没有」这类故障最难查的原因：拉取失败的三种情况
  /// （文件取不到、解不开、索引里没有）以前**全都静默**。现在要把数字
  /// 说出来，用户一眼就能分开「电脑端没推」和「推了手机读不了」。
  test('索引里有、文件却取不到：提示里要报出这个数字', () async {
    final store = _MemoryStore();
    final (engine, _, _) = await setUpDrive(
      ops: [],
      store: store,
      orphanOpIds: ['op-lost-1', 'op-lost-2'],
    );

    final outcome = await engine.syncOnce();
    expect(outcome.ok, isTrue, reason: outcome.message);
    expect(outcome.warning, isNotNull,
        reason: '有记录拉不下来却什么都不提示，用户只看到「已同步」');
    expect(outcome.warning, contains('2'),
        reason: '要报出具体几条取不到：${outcome.warning}');
    expect(outcome.warning, contains('取不到'),
        reason: '要说清是「取不到文件」，不是笼统的失败：${outcome.warning}');
  });

  test('一切正常时不报诊断（不拿正常同步去打扰用户）', () async {
    final store = _MemoryStore();
    final (engine, _, _) = await setUpDrive(
      ops: [desktopTaskOp(taskId: 'task-1', title: '正常', listName: '工作')],
      store: store,
    );

    final outcome = await engine.syncOnce();
    expect(outcome.ok, isTrue, reason: outcome.message);
    expect(outcome.warning, isNull, reason: '没有拉不下来的东西就别报警');
  });
}

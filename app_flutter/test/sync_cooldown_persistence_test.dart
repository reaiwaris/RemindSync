/// 限流冷却要能撑过一次进程重启。
///
/// 之前冷却只在内存里：用户每次重新打开应用都会立刻再撞一次 503，网盘还在
/// 限流窗口里就越撞越久。这里守住两件事：
///  1. noteRateLimited 会通知上层持久化；
///  2. 新进程的 controller 用 restoreRateLimit 能把冷却和退避次数灌回来。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/sync_controller.dart';
import 'package:remindsync/sync/sync_store.dart';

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

void main() {
  test('限流冷却和退避次数可以跨 controller 恢复', () {
    final store = _MemoryStore();
    var saved = 0;
    final first = SyncController(
      store: store,
      deviceId: 'phone',
      onRateLimitChanged: () => saved += 1,
    );

    first.noteRateLimited();
    expect(first.coolingDown, isTrue);
    expect(first.rateLimitStreak, 1);
    expect(saved, 1);

    // 新的进程：一开始不知道刚才的限流。
    final second = SyncController(store: store, deviceId: 'phone');
    expect(second.coolingDown, isFalse);

    // 上层把落盘的冷却截止时间和连续次数灌回来。
    second.restoreRateLimit(
      until: first.cooldownUntil,
      streak: first.rateLimitStreak,
    );
    expect(second.coolingDown, isTrue);
    expect(second.rateLimitStreak, 1);
    expect(second.cooldownMinutes, greaterThan(0));
  });

  test('已经过期的冷却不会把新进程一直锁住，但退避次数保留', () {
    final store = _MemoryStore();
    final controller = SyncController(store: store, deviceId: 'phone');
    controller.restoreRateLimit(
      until: DateTime.now().subtract(const Duration(minutes: 1)),
      streak: 3,
    );
    expect(controller.coolingDown, isFalse);
    expect(controller.rateLimitStreak, 3);

    controller.noteRateLimited();
    expect(controller.rateLimitStreak, 4);
  });
}

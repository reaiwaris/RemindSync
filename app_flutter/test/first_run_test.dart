import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/first_run.dart';
import 'package:remindsync/model/task.dart';

/// 首次安装的引导：只有一条清单、一条任务，且只建一次。
class _FakeStore implements FirstRunSeedStore {
  final Map<String, String> meta = {};
  final List<String> lists = [];
  final List<TaskItem> tasks = [];

  @override
  Future<String?> getMetaString(String key) async => meta[key];

  @override
  Future<void> setMetaString(String key, String value) async {
    meta[key] = value;
  }

  @override
  Future<bool> addList(String name) async {
    if (lists.contains(name)) return false;
    lists.add(name);
    return true;
  }

  @override
  Future<void> upsert(TaskItem task) async {
    tasks.removeWhere((t) => t.id == task.id);
    tasks.add(task);
  }
}

void main() {
  test('首次启动只建一个「上手」清单和一条 +2 小时的任务', () async {
    final store = _FakeStore();
    // 23:30 启动：跨天到次日 01:30，用本地时间算。
    final now = DateTime(2026, 11, 2, 23, 30);
    await seedFirstRunGuide(store, now: now);

    expect(store.lists, [firstRunGuideListName]);
    expect(store.tasks, hasLength(1));
    expect(store.tasks.single.listName, firstRunGuideListName);
    expect(store.tasks.single.dueAt, DateTime(2026, 11, 3, 1, 30));
    expect(store.tasks.single.done, isFalse);
  });

  test('第二次启动不会新增；删掉之后也不会重建', () async {
    final store = _FakeStore();
    final now = DateTime(2026, 11, 2, 10);
    await seedFirstRunGuide(store, now: now);

    await seedFirstRunGuide(store, now: now.add(const Duration(days: 1)));
    expect(store.lists, hasLength(1));
    expect(store.tasks, hasLength(1));

    store.lists.clear();
    store.tasks.clear();
    await seedFirstRunGuide(store, now: now.add(const Duration(days: 2)));
    expect(store.lists, isEmpty);
    expect(store.tasks, isEmpty);
  });

  test('用户先建了同名清单也不会出现两个', () async {
    final store = _FakeStore();
    store.lists.add(firstRunGuideListName);
    await seedFirstRunGuide(store, now: DateTime(2026, 11, 2, 9));
    expect(store.lists, hasLength(1));
    expect(store.tasks.single.listName, firstRunGuideListName);
  });
}

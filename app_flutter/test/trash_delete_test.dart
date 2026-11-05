/// 删除必须只删「那一条」；删除后要能作为回收站条目找回来。
///
/// 这组测试守的是用户报过的事故：删除一条重复任务时，旧代码拿 `listName`
/// 去扫同清单的全部任务，再连清单一起删，看起来就是「删一个，别的清单全没了」。
///
/// 决策逻辑本身是纯的（[planSoftDelete] / [planRestore]），所以测试直接构造
/// 三条同名、同清单的任务 + 两条别的，验证只动被点的那一条。真正的 SQL
/// （`deleted_at`、`moveToTrash` 的 `WHERE id = ?`）由 TaskStore 执行，见
/// lib/data/task_store.dart。
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/task_deletion.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/model/trash.dart';

void main() {
  TaskItem task(String id, String title, String list) =>
      TaskItem(id: id, title: title, listName: list);

  late List<TaskItem> seeded;

  setUp(() {
    // 三条**同名、同清单**的任务 + 两条别的：旧代码按 listName 扫，会把
    // 工作里的三条一起删掉，还可能带走整张「工作」清单。
    seeded = [
      task('a', '重复任务', '工作'),
      task('b', '重复任务', '工作'),
      task('c', '重复任务', '工作'),
      task('d', '别的任务', '个人'),
      task('e', '订阅邮件', '订阅'),
    ];
  });

  test('删一条同名任务：只有它被拿掉，其余原样保留', () {
    final target = seeded[1]; // b
    final plan = planSoftDelete(seeded, target);

    expect(plan.trashedId, 'b');
    expect(plan.remaining.map((item) => item.id).toSet(), {'a', 'c', 'd', 'e'},
        reason: '同名的 a/c 和别的 d/e 都不能被带走');
    expect(plan.remaining.length, 4);
  });

  test('进最近删除的是被点的那一条，类型是任务', () {
    final target = seeded[1];
    final deleted = target.copyWith(deletedAt: DateTime.now());
    final entry = TrashEntry.task(deleted);

    expect(entry.isTask, isTrue);
    expect(entry.isList, isFalse);
    expect(entry.task!.id, 'b');
    expect(entry.task!.title, '重复任务');
    expect(entry.deletedAt, deleted.deletedAt);
  });

  test('从最近删除恢复：按 id 回到原位，五条都在', () {
    final target = seeded[1];
    final plan = planSoftDelete(seeded, target);
    final restored = planRestore(plan.remaining, target, 1);

    expect(restored.length, 5);
    expect(restored.map((item) => item.id).toSet(), {'a', 'b', 'c', 'd', 'e'});
    expect(restored[1].id, 'b', reason: '恢复应回到原来的位置');
    // 恢复的同名任务仍属于原清单，没有改名或改归属。
    expect(restored[1].listName, '工作');
  });

  test('重复清单「删除全部」也只按 id 删这一条（不会扫同清单）', () {
    // 重复任务在库里只有一行（repeat 规则描述整串），所以「全部」就是这一条。
    final target = seeded[0];
    final plan = planSoftDelete(seeded, target);

    expect(plan.trashedId, 'a');
    expect(plan.remaining.where((item) => item.listName == '工作').length, 2,
        reason: '同清单的 b/c 不能被当成「这一串」删掉');
    expect(plan.remaining.map((item) => item.id), containsAll(['b', 'c']));
  });

  test('清单也能作为回收站条目：类型可区分、按名字恢复', () {
    final at = DateTime.now();
    final entry = TrashEntry.list('工作', at);

    expect(entry.isList, isTrue);
    expect(entry.isTask, isFalse);
    expect(entry.listName, '工作');
    expect(entry.deletedAt, at);
  });
}

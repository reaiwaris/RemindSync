import '../model/task.dart';

/// 删除 / 恢复一条任务时的纯决策。
///
/// 删除必须只认 [TaskItem.id]。同名任务（用户说的「重复清单」）和同一清单里
/// 的其它任务都可能是**别的条目**，按 title / listName / 下标匹配会一次带走
/// 一片——这正是「删一个，别的清单全没了」的根因。把决定做成纯函数，测试
/// 可以直接构造同名数据验证，不必去碰数据库或界面。

/// 从 [tasks] 里拿掉 [target]，返回剩下的列表和要软删除的 id。
///
/// [trashedId] 永远是 `target.id` 本身；调用方拿它去 `moveToTrash(id)`，
/// 存储层也只按主键更新一行。
({List<TaskItem> remaining, String trashedId}) planSoftDelete(
  List<TaskItem> tasks,
  TaskItem target,
) {
  final remaining = <TaskItem>[
    for (final item in tasks)
      if (item.id != target.id) item,
  ];
  return (remaining: remaining, trashedId: target.id);
}

/// 把 [task] 插回 [index]（越界就放到末尾），用于删除后的「撤回 / 恢复」。
List<TaskItem> planRestore(
  List<TaskItem> tasks,
  TaskItem task,
  int index,
) {
  final restored = <TaskItem>[
    for (final item in tasks)
      if (item.id != task.id) item,
  ];
  restored.insert(index < 0 || index > restored.length ? restored.length : index, task);
  return restored;
}

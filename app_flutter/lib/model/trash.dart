import 'task.dart';

/// 最近删除里的一条：任务或清单。
///
/// 以前这里只放任务，清单被删掉就直接从 `lists` 表消失。现在两种都打时间戳，
/// 界面按 [kind] 区分显示，恢复时各走各的路径（任务按 id，清单按名字）。
enum TrashKind { task, list }

class TrashEntry {
  const TrashEntry._({
    required this.kind,
    required this.deletedAt,
    this.task,
    this.listName,
  });

  factory TrashEntry.task(TaskItem task) => TrashEntry._(
        kind: TrashKind.task,
        deletedAt: task.deletedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
        task: task,
      );

  factory TrashEntry.list(String name, DateTime deletedAt) => TrashEntry._(
        kind: TrashKind.list,
        deletedAt: deletedAt,
        listName: name,
      );

  final TrashKind kind;
  final DateTime deletedAt;

  /// [kind] 为 task 时的任务。
  final TaskItem? task;

  /// [kind] 为 list 时的清单名。
  final String? listName;

  bool get isTask => kind == TrashKind.task;
  bool get isList => kind == TrashKind.list;
}

/// 回收站里的一条清单（名字 + 删除时间）。
class TrashList {
  const TrashList({required this.name, required this.deletedAt});

  final String name;
  final DateTime deletedAt;
}

import 'dart:convert';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'task_store.dart';

/// A plain-JSON snapshot of the task table.
///
/// This is deliberately *not* the encrypted sync format. It is the thing a user
/// pastes into a note when they want a copy of their data somewhere else — so it is
/// readable, versioned, and independent of the sync protocol. Restoring merges by
/// id, which makes importing the same file twice a no-op rather than a duplicate
/// explosion.
class Backup {
  /// Marker so a random JSON blob is rejected instead of silently importing nothing.
  static const String format = 'remindsync.backup';
  static const int version = 1;

  static String encode(List<TaskItem> tasks) {
    return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
      'format': format,
      'version': version,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'tasks': <Object?>[for (final task in tasks) TaskStore.toMap(task)],
    });
  }

  /// Throws [FormatException] with a human-readable reason when the input is not a
  /// backup this app can read.
  static List<TaskItem> decode(String source) {
    final Object? parsed;
    try {
      parsed = jsonDecode(source);
    } on FormatException {
      throw FormatException(tr('不是有效的 JSON'));
    }
    if (parsed is! Map) {
      throw FormatException(tr('顶层应该是一个对象'));
    }
    if (parsed['format'] != format) {
      throw FormatException(tr('不是 RemindSync 的备份'));
    }
    final rows = parsed['tasks'];
    if (rows is! List) {
      throw FormatException(tr('缺少 tasks 数组'));
    }
    final tasks = <TaskItem>[];
    for (final row in rows) {
      if (row is Map) {
        final task = TaskStore.fromMap(Map<String, Object?>.from(row));
        // An empty id would collide with every other malformed row.
        if (task.id.isEmpty) continue;
        tasks.add(task);
      }
    }
    if (tasks.isEmpty) {
      throw FormatException(tr('备份里没有可导入的任务'));
    }
    return tasks;
  }
}

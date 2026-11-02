/// The phone's translation into the shared document format.
///
/// The other clients — the desktop (`src/core/crdt.ts`) and the Android client
/// (`Crdt.kt`) — agreed on a field vocabulary for a task document. This file is
/// the phone's side of that agreement, and it is deliberately the *only* place
/// where a task becomes fields and back again.
///
/// The rules, copied from the desktop:
///
/// | Field        | Meaning                                              |
/// | ------------ | ---------------------------------------------------- |
/// | `title`      | the text                                             |
/// | `notes`      | the long text                                        |
/// | `due`        | `{at, isAllDay, tz}` or `null`                       |
/// | `recurrence` | `FREQ=DAILY` … or `null`                             |
/// | `priority`   | `none` \| `low` \| `medium` \| `high`                |
/// | `status`     | `todo` \| `done` \| `cancelled`                      |
/// | `completedAt`| epoch ms or `null`                                   |
/// | `createdAt`  | epoch ms                                              |
/// | `listId`     | the list the task belongs to                         |
/// | `source`     | `manual` \| `ai` \| `import`                         |
/// | `order`      | a fractional index: where the task sits in its list   |
/// | `deleted`    | `true` once the task is gone                          |
/// | `reminders`  | `[{id, offsetSecs, absolute, label, firedAt}]`        |
/// | `tag:<name>` | `true` — a tag is a field of its own                  |
///
/// Three fields are the phone's own and the other clients simply do not know
/// them: `dueEnd` (a task that spans a range), `reminderOffsets` (the raw
/// minute offsets) and `strongReminder` (a full-screen alert). A client that
/// does not understand a field keeps it in the document untouched, so nothing
/// is lost on the way through another device.
library;

import '../model/task.dart';

/// The field names the other clients use.
class TaskFields {
  const TaskFields._();

  static const title = 'title';
  static const notes = 'notes';
  static const due = 'due';
  static const recurrence = 'recurrence';
  static const priority = 'priority';
  static const status = 'status';
  static const completedAt = 'completedAt';
  static const createdAt = 'createdAt';
  static const listId = 'listId';

  /// 清单的可读名字。电脑端写的是它自己的清单 id，光有 id 手机只能显示一串 UUID。
  static const listName = 'listName';
  static const source = 'source';
  static const order = 'order';
  static const deleted = 'deleted';
  static const deletedAt = 'deletedAt';
  static const reminders = 'reminders';

  /// The phone's own fields.
  static const dueEnd = 'dueEnd';
  static const reminderOffsets = 'reminderOffsets';
  static const strongReminder = 'strongReminder';

  /// A tag is a field of its own: `tag:work` is `true`.
  static String tag(String name) => 'tag:$name';
}

/// The alphabet the desktop's fractional index uses, and the width of a key.
const _orderAlphabet = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ'
    'abcdefghijklmnopqrstuvwxyz';
const _orderWidth = 12;

/// A stable order key for a task.
///
/// The desktop orders a list by a fractional index — a 12-character key where
/// the alphabetical order *is* the position in the list. The phone does not
/// reorder a list by hand, so it only needs a key that never changes and that
/// sorts the same way on every device: one derived from the task id.
String orderKeyFor(String taskId) {
  var hash = 0x811c9dc5;
  for (final unit in taskId.codeUnits) {
    hash = (hash ^ unit) & 0xffffffff;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  final out = StringBuffer();
  var value = hash;
  for (var i = 0; i < _orderWidth; i++) {
    out.write(_orderAlphabet[value % _orderAlphabet.length]);
    value ~/= _orderAlphabet.length;
  }
  return out.toString();
}

/// The fields of a task document, in the shared format.
Map<String, Object?> taskToFields(TaskItem task) {
  final fields = <String, Object?>{
    TaskFields.title: task.title,
    TaskFields.notes: task.notes ?? '',
    TaskFields.due: task.dueAt == null
        ? null
        : {
            'at': task.dueAt!.millisecondsSinceEpoch,
            'isAllDay': task.isAllDay,
            'tz': null,
          },
    TaskFields.recurrence: _recurrenceOf(task.repeat),
    TaskFields.priority: task.priority.name,
    TaskFields.status: task.done ? 'done' : 'todo',
    TaskFields.completedAt: task.completedAt?.millisecondsSinceEpoch,
    TaskFields.createdAt:
        (task.createdAt ?? DateTime.now()).millisecondsSinceEpoch,
    TaskFields.listId: task.listName ?? '',
    TaskFields.listName: task.listName ?? '',
    TaskFields.source: 'manual',
    TaskFields.order: orderKeyFor(task.id),
    // 软删除：删了也留在库里（「最近删除」），但文档上要有墓碑，
    // 别的设备才知道它已经不在列表里了。
    TaskFields.deleted: task.deletedAt != null,
    TaskFields.deletedAt: task.deletedAt?.millisecondsSinceEpoch,
    TaskFields.reminders: [
      for (var i = 0; i < task.reminderOffsets.length; i++)
        {
          'id': 'r$i',
          'offsetSecs': task.reminderOffsets[i] * 60,
          'absolute': null,
          'label': null,
          'firedAt': null,
        },
    ],
    // The phone's own fields.
    TaskFields.dueEnd: task.dueEnd?.millisecondsSinceEpoch,
    TaskFields.reminderOffsets: task.reminderOffsets.join(','),
    TaskFields.strongReminder: task.strongReminder,
  };
  for (final tag in task.tags) {
    fields[TaskFields.tag(tag)] = true;
  }
  // 重复任务的「这一天完成了」也随文档走，否则换设备后完成记录就丢了。
  for (final day in task.completedDays) {
    fields['completedDay:$day'] = true;
  }
  return fields;
}

/// A task document read back from the shared format.
///
/// Returns `null` for a document that was deleted — that is how a removal
/// travels between devices.
TaskItem? fieldsToTask(String id, Map<String, Object?> values) {
  // `deleted` 是墓碑：别的设备删掉了它。但如果带了 `deletedAt`，
  // 说明删除还在一日之内 —— 保留成本地的一条「最近删除」，还能恢复。
  if (values[TaskFields.deleted] == true &&
      _millis(values[TaskFields.deletedAt]) == null) {
    return null;
  }

  final due = _dueOf(values[TaskFields.due]);
  final offsets = _offsetsOf(values);
  final priority = _priorityOf(values[TaskFields.priority]);
  final status = values[TaskFields.status] as String? ?? 'todo';
  final tags = <String>[
    for (final entry in values.entries)
      if (entry.key.startsWith('tag:') && entry.value == true)
        entry.key.substring(4),
  ]..sort();
  // 重复任务的按天完成记录。
  final completedDays = <String>[
    for (final entry in values.entries)
      if (entry.key.startsWith('completedDay:') && entry.value == true)
        entry.key.substring('completedDay:'.length),
  ]..sort();

  return TaskItem(
    id: id,
    title: values[TaskFields.title] as String? ?? '',
    listName:
        _listNameOf(values[TaskFields.listId], values[TaskFields.listName]),
    dueAt: due?.millisecondsSinceEpoch == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(due!.millisecondsSinceEpoch!),
    isAllDay: due?.isAllDay ?? false,
    dueEnd: _millis(values[TaskFields.dueEnd]),
    priority: priority,
    done: status == 'done' || status == 'cancelled',
    reminderCount: offsets.isEmpty ? 0 : offsets.length,
    reminderOffsets: offsets,
    tags: tags,
      completedDays: completedDays,
    repeat: _repeatOf(values[TaskFields.recurrence]),
    notes: values[TaskFields.notes] as String? ?? '',
    strongReminder: values[TaskFields.strongReminder] == true,
    completedAt: _millis(values[TaskFields.completedAt]),
    deletedAt: _millis(values[TaskFields.deletedAt]),
    createdAt: _millis(values[TaskFields.createdAt]),
  );
}

/// The fields of a list document, in the shared format.
Map<String, Object?> listToFields(String name, int position) => {
      'name': name,
      'icon': 'list',
      'order': orderKeyFor('$name-$position'),
      'createdAt': DateTime.now().millisecondsSinceEpoch,
      'deleted': false,
    };

/// `FREQ=DAILY` and friends — the form the desktop writes.
String? _recurrenceOf(RepeatRule rule) {
  switch (rule) {
    case RepeatRule.none:
      return null;
    case RepeatRule.daily:
      return 'FREQ=DAILY';
    case RepeatRule.weekdays:
      return 'WEEKDAYS';
    case RepeatRule.weekly:
      return 'FREQ=WEEKLY';
    case RepeatRule.monthly:
      return 'FREQ=MONTHLY';
    case RepeatRule.yearly:
      return 'FREQ=YEARLY';
  }
}

RepeatRule _repeatOf(Object? value) {
  if (value is! String) return RepeatRule.none;
  final upper = value.toUpperCase();
  if (upper.contains('DAILY')) return RepeatRule.daily;
  if (upper.contains('WEEKDAYS')) return RepeatRule.weekdays;
  if (upper.contains('WEEKLY')) return RepeatRule.weekly;
  if (upper.contains('MONTHLY')) return RepeatRule.monthly;
  if (upper.contains('YEARLY')) return RepeatRule.yearly;
  return RepeatRule.none;
}

Priority _priorityOf(Object? value) {
  final name = value is String ? value : 'none';
  return Priority.values.firstWhere(
    (priority) => priority.name == name,
    orElse: () => Priority.none,
  );
}

/// The due date of a document: `{at, isAllDay, tz}`.
({int? millisecondsSinceEpoch, bool isAllDay})? _dueOf(Object? value) {
  if (value is! Map) return null;
  final at = (value['at'] as num?)?.toInt();
  return (millisecondsSinceEpoch: at, isAllDay: value['isAllDay'] == true);
}

/// The list a document belongs to.
///
/// The desktop names its lists by id; the phone names them by their text, and
/// that text is what travels on the wire.
///
/// When the document also carries [TaskFields.listName] — the desktop writes both
/// — the readable name wins: a raw id in the list row is what showed up as
/// `b062b5ef-be8e-4e11-…` on the phone.
String? _listNameOf(Object? value, [Object? readable]) {
  if (readable is String && readable.isNotEmpty) return readable;
  if (value is! String || value.isEmpty) return null;
  // 兜底：另一端只写了内部 uuid 的时候，绝不把 uuid 摊给用户看。
  // 清单名会由电脑端补齐（`ensureListNames`）后同步过来，在那之前先归到收件箱。
  if (_looksLikeUuid(value)) return '收件箱';
  return value;
}

/// `b062b5ef-be8e-4e11-a7b9-1ffd79e5d…` 这种形状就是内部 id，不是给人看的名字。
bool _looksLikeUuid(String value) =>
    RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-')
        .hasMatch(value);

/// The reminder offsets of a document, in minutes.
///
/// The shared format keeps them in seconds; the phone keeps the minute offsets
/// it was given, because that is what the reminder service needs.
List<int> _offsetsOf(Map<String, Object?> values) {
  final raw = values[TaskFields.reminderOffsets];
  if (raw is String && raw.isNotEmpty) {
    return raw
        .split(',')
        .map((part) => int.tryParse(part.trim()))
        .whereType<int>()
        .toList(growable: false);
  }
  final reminders = values[TaskFields.reminders];
  if (reminders is! List) return const [];
  return [
    for (final reminder in reminders)
      if (reminder is Map && (reminder['offsetSecs'] as num?) != null)
        ((reminder['offsetSecs'] as num).toInt() / 60).round(),
  ];
}

DateTime? _millis(Object? value) {
  if (value is! num) return null;
  return DateTime.fromMillisecondsSinceEpoch(value.toInt());
}

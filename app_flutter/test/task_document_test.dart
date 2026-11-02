/// The phone's side of the shared document format.
///
/// The desktop (`src/core/crdt.ts`) reads these fields, so the names, the value
/// shapes and the round trip are a contract — not an implementation detail.
/// `test/two_client_sync_test.dart` proves the two programs agree over a real
/// drive; this file pins the details that test would only notice by accident.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/sync/task_document.dart';

void main() {
  group('task fields', () {
    test('carry the names the desktop reads', () {
      final fields = taskToFields(const TaskItem(id: 'abc', title: '写周报'));

      expect(fields['title'], '写周报');
      expect(fields['notes'], '');
      expect(fields['priority'], 'none');
      expect(fields['status'], 'todo');
      expect(fields['source'], 'manual');
      expect(fields['deleted'], false);
      expect(fields['listId'], '');
      expect(fields.containsKey('due'), isTrue);
      expect(fields.containsKey('recurrence'), isTrue);
      expect(fields.containsKey('order'), isTrue);
      expect(fields.containsKey('reminders'), isTrue);
      expect(fields.containsKey('createdAt'), isTrue);
    });

    test('a due date is an object, not a string', () {
      final due = DateTime(2026, 10, 21, 9, 30);
      final fields = taskToFields(TaskItem(id: 'abc', title: '开会', dueAt: due));

      final value = fields['due'];
      expect(value, isA<Map>());
      final map = value as Map;
      expect(map['at'], due.millisecondsSinceEpoch);
      expect(map['isAllDay'], isFalse);
      expect(map['tz'], isNull);
    });

    test('a repeat rule is the FREQ string the desktop writes', () {
      expect(taskToFields(const TaskItem(id: 'a', title: 'x'))['recurrence'], isNull);
      expect(
        taskToFields(const TaskItem(id: 'a', title: 'x', repeat: RepeatRule.daily))['recurrence'],
        'FREQ=DAILY',
      );
      expect(
        taskToFields(const TaskItem(id: 'a', title: 'x', repeat: RepeatRule.yearly))['recurrence'],
        'FREQ=YEARLY',
      );
    });

    test('a tag is a field of its own', () {
      final fields = taskToFields(const TaskItem(id: 'a', title: 'x', tags: ['工作', '急']));

      expect(fields['tag:工作'], isTrue);
      expect(fields['tag:急'], isTrue);
      expect(fields.containsKey('tags'), isFalse);
    });

    test('reminders travel in seconds, the way the desktop keeps them', () {
      final fields = taskToFields(
        const TaskItem(id: 'a', title: 'x', reminderOffsets: [0, 10]),
      );

      final reminders = fields['reminders'] as List;
      expect(reminders, hasLength(2));
      expect((reminders.first as Map)['offsetSecs'], 0);
      expect((reminders.last as Map)['offsetSecs'], 600);
    });

    test('a task survives the round trip', () {
      final task = TaskItem(
        id: 'abc',
        title: '和张总 review 方案',
        listName: '工作',
        dueAt: DateTime(2026, 10, 21, 9, 30),
        isAllDay: false,
        dueEnd: DateTime(2026, 10, 21, 10, 30),
        priority: Priority.high,
        done: false,
        reminderCount: 2,
        reminderOffsets: const [0, 10],
        tags: const ['工作'],
        repeat: RepeatRule.weekly,
        notes: '带上上周的数据',
        strongReminder: true,
        completedAt: DateTime(2026, 10, 20, 8),
        createdAt: DateTime(2026, 10, 19, 7),
      );

      final back = fieldsToTask('abc', taskToFields(task));

      expect(back, isNotNull);
      expect(back!.title, task.title);
      expect(back.listName, '工作');
      expect(back.dueAt, task.dueAt);
      expect(back.dueEnd, task.dueEnd);
      expect(back.priority, Priority.high);
      expect(back.reminderOffsets, const [0, 10]);
      expect(back.tags, const ['工作']);
      expect(back.repeat, RepeatRule.weekly);
      expect(back.notes, '带上上周的数据');
      expect(back.strongReminder, isTrue);
      expect(back.completedAt, task.completedAt);
      expect(back.createdAt, task.createdAt);
    });

    test('a deleted document has no task', () {
      final fields = taskToFields(const TaskItem(id: 'abc', title: 'x'));
      fields['deleted'] = true;

      expect(fieldsToTask('abc', fields), isNull);
    });

    test('the order key is stable and sorts the same everywhere', () {
      final first = orderKeyFor('task-1');
      final second = orderKeyFor('task-2');

      expect(first, hasLength(12));
      expect(orderKeyFor('task-1'), first);
      expect(first == second, isFalse);
    });
  });
}

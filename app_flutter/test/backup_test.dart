import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/backup.dart';
import 'package:remindsync/model/task.dart';

/// The import path is the one place where a user hands the app arbitrary text, so
/// its failure modes matter more than its happy path.
void main() {
  TaskItem sample({String id = 'a', String title = '写文档'}) => TaskItem(
        id: id,
        title: title,
        listName: '工作',
        dueAt: DateTime(2026, 10, 20, 22, 30),
        priority: Priority.high,
        reminderCount: 1,
        tags: const ['deep-work'],
      );

  test('a snapshot survives a round trip', () {
    final source = [sample(), sample(id: 'b', title: '开会')];
    final decoded = Backup.decode(Backup.encode(source));

    expect(decoded.length, 2);
    expect(decoded.first.id, 'a');
    expect(decoded.first.title, '写文档');
    expect(decoded.first.listName, '工作');
    expect(decoded.first.priority, Priority.high);
    expect(decoded.first.reminderCount, 1);
    expect(decoded.first.tags, ['deep-work']);
    expect(decoded.first.dueAt, DateTime(2026, 10, 20, 22, 30));
  });

  test('export is tagged so a foreign JSON file is rejected', () {
    final json = jsonDecode(Backup.encode([sample()])) as Map<String, Object?>;
    expect(json['format'], Backup.format);
    expect(json['version'], Backup.version);
  });

  test('invalid input fails with a message rather than importing nothing', () {
    expect(() => Backup.decode('not json'), throwsFormatException);
    expect(() => Backup.decode('{"tasks": []}'), throwsFormatException);
    expect(
      () => Backup.decode('{"format":"remindsync.backup","tasks":[]}'),
      throwsFormatException,
    );
    expect(
      () => Backup.decode('{"format":"something-else","tasks":[{"id":"a"}]}'),
      throwsFormatException,
    );
  });

  test('rows without an id are skipped instead of colliding', () {
    final decoded = Backup.decode(
      '{"format":"remindsync.backup","version":1,'
      '"tasks":[{"id":"","title":"bad"},{"id":"ok","title":"good"}]}',
    );
    expect(decoded.map((task) => task.id), ['ok']);
  });
}

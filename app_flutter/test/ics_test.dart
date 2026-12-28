import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/ics.dart';
import 'package:remindsync/model/task.dart';

void main() {
  TaskItem task({
    String id = 't1',
    String title = '交报告',
    DateTime? due,
    bool allDay = false,
    List<int> reminders = const [10],
  }) {
    return TaskItem(
      id: id,
      title: title,
      dueAt: due ?? DateTime(2026, 3, 6, 15, 0),
      isAllDay: allDay,
      priority: Priority.high,
      tags: const ['工作'],
      notes: '第一行\n第二行',
      repeat: RepeatRule.weekly,
      reminderCount: reminders.length,
      reminderOffsets: reminders,
    );
  }

  test('exports standard VEVENT + VALARM + RRULE', () {
    final text = Ics.encode([task()], defaultAlarmMinutes: 5);
    expect(text.startsWith('BEGIN:VCALENDAR\r\n'), isTrue);
    expect(text.trimRight().endsWith('END:VCALENDAR'), isTrue);
    expect(text, contains('BEGIN:VEVENT'));
    expect(text, contains('UID:t1@remindsync'));
    expect(text, contains('SUMMARY:交报告'));
    expect(text, contains('CATEGORIES:工作'));
    expect(text, contains('PRIORITY:1'));
    expect(text, contains('RRULE:FREQ=WEEKLY'));
    expect(text, contains('TRIGGER:-PT10M'));
    expect(text, contains('SEQUENCE:0'));
    expect(text, contains('CREATED:'));
    expect(text, contains('LAST-MODIFIED:'));
    expect(text, contains('DTSTART:20260306T070000Z'));
  });

  test('imports VEVENTs, alarms, categories and priority', () {
    const source = 'BEGIN:VCALENDAR\r\n'
        'VERSION:2.0\r\n'
        'BEGIN:VEVENT\r\n'
        'UID:abc@example.com\r\n'
        'DTSTART:20260306T150000Z\r\n'
        'DTEND:20260306T153000Z\r\n'
        'SUMMARY:季度评审\\, 第一轮\r\n'
        'DESCRIPTION:准备材料\\n打印附件\r\n'
        'CATEGORIES:工作,重要\\,紧急\r\n'
        'PRIORITY:1\r\n'
        'RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR\r\n'
        'BEGIN:VALARM\r\n'
        'ACTION:DISPLAY\r\n'
        'TRIGGER:-PT30M\r\n'
        'END:VALARM\r\n'
        'BEGIN:VALARM\r\n'
        'ACTION:DISPLAY\r\n'
        'TRIGGER:-PT0M\r\n'
        'END:VALARM\r\n'
        'END:VEVENT\r\n'
        'END:VCALENDAR\r\n';
    final tasks = Ics.decode(source);
    expect(tasks, hasLength(1));
    final item = tasks.single;
    expect(item.id, 'ics-abc@example.com');
    expect(item.title, '季度评审, 第一轮');
    expect(item.notes, '准备材料\n打印附件');
    expect(item.priority, Priority.high);
    expect(item.tags, ['工作', '重要,紧急']);
    expect(item.repeat, RepeatRule.weekdays);
    expect(item.reminderOffsets, [0, 30]);
    expect(item.dueAt!.toUtc(), DateTime.utc(2026, 3, 6, 15));
  });

  test('round-trips own export and keeps all-day date', () {
    final original = task(
      id: 't2',
      title: '全天安排',
      due: DateTime(2026, 4, 1),
      allDay: true,
      reminders: const [5, 30],
    );
    final decoded = Ics.decode(Ics.encode([original]))..single;
    final item = decoded.single;
    expect(item.id, 't2');
    expect(item.title, '全天安排');
    expect(item.isAllDay, isTrue);
    expect(item.dueAt, DateTime(2026, 4, 1));
    expect(item.reminderOffsets, [5, 30]);
  });

  test('imports standard DURATION when DTEND is absent', () {
    const source = 'BEGIN:VCALENDAR\r\n'
        'VERSION:2.0\r\n'
        'BEGIN:VEVENT\r\n'
        'UID:duration@example.com\r\n'
        'DTSTART:20260306T150000Z\r\n'
        'DURATION:PT1H30M\r\n'
        'SUMMARY:标准时长\r\n'
        'END:VEVENT\r\n'
        'END:VCALENDAR\r\n';
    final item = Ics.decode(source).single;
    expect(item.dueAt!.toUtc(), DateTime.utc(2026, 3, 6, 15));
    expect(item.dueEnd!.toUtc(), DateTime.utc(2026, 3, 6, 16, 30));
  });

  test('rejects a file without events', () {
    expect(
      () => Ics.decode('BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n'),
      throwsA(isA<FormatException>()),
    );
  });
}

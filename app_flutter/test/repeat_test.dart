import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';

/// Repeating tasks used to be a dropdown that stored nothing. The rules are now real, and
/// the month/year cases are the ones that break in every reminder app: advancing
/// 1 月 31 日 by a month must land on 2 月 28 日, not spill into March.
void main() {
  TaskItem task({required DateTime due, required RepeatRule repeat}) => TaskItem(
        id: 't',
        title: '交房租',
        listName: '个人',
        dueAt: due,
        priority: Priority.high,
        repeat: repeat,
      );

  test('daily and weekly add whole days', () {
    final daily = task(due: DateTime(2026, 10, 19, 9), repeat: RepeatRule.daily);
    expect(daily.nextOccurrence().dueAt, DateTime(2026, 10, 20, 9));

    final weekly = task(due: DateTime(2026, 10, 19, 9), repeat: RepeatRule.weekly);
    expect(weekly.nextOccurrence().dueAt, DateTime(2026, 10, 26, 9));
  });

  test('monthly clamps the day instead of overflowing', () {
    final end = task(due: DateTime(2026, 1, 31, 8, 30), repeat: RepeatRule.monthly);
    expect(end.nextOccurrence().dueAt, DateTime(2026, 2, 28, 8, 30));

    final march = task(due: DateTime(2026, 1, 30, 8), repeat: RepeatRule.monthly);
    expect(march.nextOccurrence().dueAt, DateTime(2026, 2, 28, 8));
  });

  test('monthly rolls over the year', () {
    final december = task(due: DateTime(2026, 12, 15, 7), repeat: RepeatRule.monthly);
    expect(december.nextOccurrence().dueAt, DateTime(2027, 1, 15, 7));
  });

  test('yearly handles a leap day', () {
    final leap = task(due: DateTime(2024, 2, 29, 6), repeat: RepeatRule.yearly);
    expect(leap.nextOccurrence().dueAt, DateTime(2025, 2, 28, 6));
  });

  test('completing a repeating task reopens it and keeps every other field', () {
    final original = task(due: DateTime(2026, 10, 19, 9), repeat: RepeatRule.daily);
    final next = original.nextOccurrence();
    expect(next.done, isFalse);
    expect(next.id, original.id);
    expect(next.title, original.title);
    expect(next.listName, original.listName);
    expect(next.priority, original.priority);
    expect(next.repeat, original.repeat);
  });

  test('a non-repeating task is left where it is', () {
    final once = task(due: DateTime(2026, 10, 19, 9), repeat: RepeatRule.none);
    expect(once.nextOccurrence().dueAt, DateTime(2026, 10, 19, 9));
  });

  test('labels round-trip through the picker strings', () {
    for (final rule in RepeatRule.values) {
      expect(RepeatRuleInfo.fromLabel(rule.label), rule);
    }
    expect(RepeatRuleInfo.fromLabel('不重复'), RepeatRule.none);
    expect(RepeatRuleInfo.fromLabel('不知道'), RepeatRule.none);
  });
}

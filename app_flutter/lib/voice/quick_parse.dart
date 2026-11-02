/// Turns one sentence into a task: "明天下午三点提醒我交方案".
///
/// Ported from the Kotlin implementation (`android-native/.../QuickParse.kt`), which
/// is covered by fifteen test cases. The rules are the same on purpose — a phone and
/// a desktop that disagree about what "下周三" means would produce different
/// deadlines from the same sentence.
///
/// The grammar is deliberately small and Chinese-first. What it does not understand
/// stays in the title rather than being guessed at: a silently wrong deadline is
/// worse than no deadline.
class ParsedTask {
  const ParsedTask({
    required this.title,
    this.dueAt,
    this.isAllDay = false,
    this.priority = 'none',
    this.tags = const [],
    this.reminderOffsetSecs,
  });

  final String title;
  final DateTime? dueAt;
  final bool isAllDay;

  /// none | low | medium | high
  final String priority;
  final List<String> tags;

  /// Seconds before [dueAt]; 0 means "at the due time".
  final int? reminderOffsetSecs;

  @override
  String toString() =>
      'ParsedTask(title: $title, dueAt: $dueAt, allDay: $isAllDay, '
      'priority: $priority, tags: $tags, reminder: $reminderOffsetSecs)';
}

class QuickParse {
  static const _digits = {
    '零': 0, '〇': 0, '一': 1, '两': 2, '二': 2, '三': 3, '四': 4,
    '五': 5, '六': 6, '七': 7, '八': 8, '九': 9, '十': 10,
  };

  /// Chinese numerals up to 59, which covers hours and minutes.
  static int? _cnNumber(String text) {
    if (text.isEmpty) return null;
    final direct = int.tryParse(text);
    if (direct != null) return direct;

    final tenIndex = text.indexOf('十');
    if (tenIndex < 0) {
      var value = 0;
      for (final character in text.split('')) {
        final digit = _digits[character];
        if (digit == null) return null;
        value = value * 10 + digit;
      }
      return value;
    }
    final tens = tenIndex == 0 ? 1 : _digits[text[0]];
    final ones = tenIndex == text.length - 1 ? 0 : _digits[text[tenIndex + 1]];
    if (tens == null || ones == null) return null;
    return tens * 10 + ones;
  }

  static DateTime _startOfDay(DateTime now) =>
      DateTime(now.year, now.month, now.day);

  static ParsedTask parse(String input, {DateTime? now}) {
    final moment = now ?? DateTime.now();
    var text = input.trim();
    final consumed = <String>[];

    /* ---- tags: #work or 【工作】 ---- */
    final tags = <String>[];
    for (final match in RegExp(r'#([^\s#]+)').allMatches(text)) {
      tags.add(match.group(1)!);
      consumed.add(match.group(0)!);
    }
    for (final match in RegExp(r'【([^】]+)】').allMatches(text)) {
      tags.add(match.group(1)!);
      consumed.add(match.group(0)!);
    }

    /* ---- priority ---- */
    var priority = 'none';
    if (RegExp(r'(紧急|加急|重要|！！！)').hasMatch(text)) {
      priority = 'high';
    } else if (text.contains('!!')) {
      // Two marks is a nudge; making it urgent too would empty the top level.
      priority = 'medium';
    } else if (RegExp(r'(不急|随便|有空)').hasMatch(text)) {
      priority = 'low';
    }
    for (final match in RegExp(r'(紧急|加急|重要|不急|随便|有空|!+)').allMatches(text)) {
      consumed.add(match.group(0)!);
    }

    /* ---- reminder offset ---- */
    int? reminderOffset;
    final reminder = RegExp(r'提前\s*([0-9一两二三四五六七八九十]+)\s*(分钟|分|小时|钟头|天)').firstMatch(text);
    if (reminder != null) {
      final amount = _cnNumber(reminder.group(1)!)?.toDouble() ?? 0;
      switch (reminder.group(2)) {
        case '小时':
        case '钟头':
          reminderOffset = (amount * 3600).round();
        case '天':
          reminderOffset = (amount * 86400).round();
        default:
          reminderOffset = (amount * 60).round();
      }
      consumed.add(reminder.group(0)!);
    } else if (RegExp(r'(提醒我|记得提醒|到时候提醒)').hasMatch(text)) {
      reminderOffset = 0;
      for (final match in RegExp(r'(提醒我|记得提醒|到时候提醒)').allMatches(text)) {
        consumed.add(match.group(0)!);
      }
    }

    /* ---- date ---- */
    final offset = _dayOffset(text, moment, consumed);

    /* ---- next month + day, e.g. 下个月五号 ---- */
    DateTime? explicitMonthDay;
    final monthDay = RegExp(r'(下{0,1})个月([0-9一两二三四五六七八九十]+)[号日]').firstMatch(text);
    if (monthDay != null) {
      final monthsAhead = monthDay.group(1)!.isEmpty ? 0 : 1;
      final day = _cnNumber(monthDay.group(2)!);
      if (day != null) {
        var year = moment.year;
        var month = moment.month + monthsAhead;
        while (month > 12) {
          month -= 12;
          year += 1;
        }
        explicitMonthDay = DateTime(year, month, day.clamp(1, 28));
        consumed.add(monthDay.group(0)!);
      }
    }

    /* ---- time of day ---- */
    final time = _timeOfDay(text, consumed);
    final saysAllDay = RegExp(r'(全天|一整天)').hasMatch(text);
    if (saysAllDay) {
      for (final match in RegExp(r'(全天|一整天)').allMatches(text)) {
        consumed.add(match.group(0)!);
      }
    }

    DateTime? dueAt;
    var isAllDay = false;
    if (offset != null || time != null || saysAllDay || explicitMonthDay != null) {
      DateTime day;
      if (explicitMonthDay != null) {
        day = DateTime(explicitMonthDay.year, explicitMonthDay.month, explicitMonthDay.day);
      } else {
        day = _startOfDay(moment).add(Duration(days: offset ?? 0));
      }

      if (time != null && !saysAllDay) {
        day = DateTime(day.year, day.month, day.day, time[0], time[1]);
      } else {
        // A date with no time is an all-day item at 09:00 — a 00:00 deadline would
        // read as overdue the moment it was created.
        isAllDay = true;
        day = DateTime(day.year, day.month, day.day, 9);
      }

      // A specific time that has already passed is almost always meant for the same
      // time tomorrow; nobody types "today 9:00" at two in the afternoon intending
      // an already-overdue task. An explicit all-day item is left alone.
      if (time != null && !saysAllDay && day.isBefore(moment)) {
        day = day.add(const Duration(days: 1));
      }
      dueAt = day;
    }

    // A reminder needs a time to attach to.
    if (dueAt == null) reminderOffset = null;

    /* ---- title: whatever we did not understand ---- */
    var title = text;
    for (final piece in consumed.toList()..sort((a, b) => b.length.compareTo(a.length))) {
      title = title.replaceAll(piece, ' ');
    }
    title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    title = title.replaceAll(RegExp(r'^[,，。.\-、]+|[,，。.\-、]+$'), '');

    return ParsedTask(
      title: title.isEmpty ? input.trim() : title,
      dueAt: dueAt,
      isAllDay: isAllDay,
      priority: priority,
      tags: tags.toSet().toList(),
      reminderOffsetSecs: reminderOffset,
    );
  }

  /// Days from today, or null when the text says nothing about a date.
  static int? _dayOffset(String text, DateTime now, List<String> consumed) {
    const relative = {
      '今天': 0, '今日': 0, '今晚': 0, '今早': 0, '今晨': 0,
      '明天': 1, '明日': 1, '明晚': 1, '后天': 2, '大后天': 3,
    };
    for (final entry in relative.entries) {
      if (text.contains(entry.key)) {
        consumed.add(entry.key);
        return entry.value;
      }
    }

    // 下周三 / 周三 / 星期三 / 礼拜三
    final weekday = RegExp(r'(下{0,2})(?:周|星期|礼拜)([一二三四五六日天末])').firstMatch(text);
    if (weekday == null) return null;

    final weekOffset = weekday.group(1) == ''
        ? 0
        : weekday.group(1)!.length;
    final target = switch (weekday.group(2)) {
      '一' => DateTime.monday,
      '二' => DateTime.tuesday,
      '三' => DateTime.wednesday,
      '四' => DateTime.thursday,
      '五' => DateTime.friday,
      '六' => DateTime.saturday,
      '末' => DateTime.saturday,
      _ => DateTime.sunday,
    };

    // Measured from Monday, because the Chinese weekday idioms are week-relative:
    // 下周三 means the Wednesday of the *next calendar week* — five days away when
    // said on a Friday, nine when said on a Monday. Anchoring on today gets one of
    // those wrong.
    final sinceMonday = (now.weekday - DateTime.monday) % 7;
    final targetSinceMonday = (target - DateTime.monday) % 7;
    var delta = targetSinceMonday - sinceMonday;
    if (weekOffset == 0) {
      // Bare 周三 means the next one; on a Wednesday that is a week away.
      if (delta <= 0) delta += 7;
    } else {
      delta += weekOffset * 7;
    }
    consumed.add(weekday.group(0)!);
    return delta;
  }

  /// Hour and minute on a 24-hour clock.
  static List<int>? _timeOfDay(String text, List<String> consumed) {
    final clock = RegExp(r'(\d{1,2})[:：](\d{2})').firstMatch(text);
    if (clock != null) {
      consumed.add(clock.group(0)!);
      return [int.parse(clock.group(1)!), int.parse(clock.group(2)!)];
    }

    // 今晚/今早/明晚 carry both a day and a period: 今晚八点 is 20:00 today, not
    // 08:00 tomorrow. The day part is also consumed by _dayOffset; matching here as
    // well is what keeps the hour on the right side of noon.
    final spoken = RegExp(
      r'(早上|上午|中午|下午|傍晚|晚上|夜里|今晚|今早|明晚|明早)?\s*([0-9一两二三四五六七八九十]{1,3})\s*[点時时]\s*(半|[0-9一两二三四五六七八九十]{1,3}分?)?',
    ).firstMatch(text);
    if (spoken == null) return null;

    final period = spoken.group(1);
    var hour = _cnNumber(spoken.group(2)!);
    if (hour == null) return null;

    final minuteText = spoken.group(3);
    int minute;
    if (minuteText == null || minuteText.isEmpty) {
      minute = 0;
    } else if (minuteText == '半') {
      minute = 30;
    } else {
      minute = _cnNumber(minuteText.replaceAll('分', '')) ?? 0;
    }

    // 下午三点 = 15:00, but "下午 15 点" must not become 27:00.
    const pms = ['下午', '傍晚', '晚上', '夜里', '今晚', '明晚'];
    if (pms.contains(period) && hour < 12) hour += 12;
    if (period == '中午' && hour < 12) hour += 12;
    if (hour > 23) hour -= 12;

    consumed.add(spoken.group(0)!);
    return [hour, minute];
  }
}

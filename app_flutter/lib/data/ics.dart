import 'dart:convert';

import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'preferences.dart';

/// Calendar import/export in iCalendar (RFC 5545) format.
///
/// `.ics` is what Feishu / DingTalk / iCloud Calendar / Google Calendar / Apple
/// Calendar understand. It deliberately carries a standard `VEVENT` with
/// `VALARM` reminders, rather than the app's private JSON shape.
class Ics {
  static bool _tzReady = false;

  static void _ensureTimeZones() {
    if (_tzReady) return;
    tz_data.initializeTimeZones();
    _tzReady = true;
  }

  static String encode(
    List<TaskItem> tasks, {
    DateTime? now,
    int? defaultAlarmMinutes,
  }) {
    final at = now ?? DateTime.now();
    final defaultAlarm = defaultAlarmMinutes ?? AppPrefs.defaultReminderMinutes;
    final lines = <String>[
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//RemindSync//RemindSync App//EN',
      'CALSCALE:GREGORIAN',
      'METHOD:PUBLISH',
      'X-WR-CALNAME:RemindSync',
    ];

    for (final task in tasks) {
      if (task.isDeleted || task.done || task.dueAt == null) continue;
      final due = task.dueAt!;
      final end = task.dueEnd;
      final uid = '${task.id}@remindsync';
      lines
        ..add('BEGIN:VEVENT')
        ..add('UID:${_escape(uid)}')
        ..add('DTSTAMP:${_utcStamp(at)}')
        ..add('SEQUENCE:0')
        ..add('CREATED:${_utcStamp(task.createdAt ?? at)}')
        ..add('LAST-MODIFIED:${_utcStamp(at)}');
      if (task.isAllDay) {
        lines
          ..add('DTSTART;VALUE=DATE:${_dateOnly(due)}')
          ..add(
              'DTEND;VALUE=DATE:${_dateOnly(end ?? due.add(const Duration(days: 1)))}');
      } else {
        lines
          ..add('DTSTART:${_utcStamp(due)}')
          ..add(
              'DTEND:${_utcStamp(end ?? due.add(const Duration(minutes: 30)))}');
      }
      lines
        ..add(
            'SUMMARY:${_escape(task.title.isEmpty ? tr('未命名任务') : task.title)}')
        ..add('STATUS:CONFIRMED')
        ..add('TRANSP:OPAQUE');
      if (task.notes != null && task.notes!.trim().isNotEmpty) {
        lines.add('DESCRIPTION:${_escape(task.notes!.trim())}');
      }
      if (task.tags.isNotEmpty) {
        lines.add('CATEGORIES:${task.tags.map(_escape).join(',')}');
      }
      final priority = switch (task.priority) {
        Priority.high => 1,
        Priority.medium => 5,
        Priority.low => 9,
        Priority.none => 0,
      };
      if (priority > 0) lines.add('PRIORITY:$priority');
      final rule = switch (task.repeat) {
        RepeatRule.daily => 'FREQ=DAILY',
        RepeatRule.weekdays => 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
        RepeatRule.weekly => 'FREQ=WEEKLY',
        RepeatRule.monthly => 'FREQ=MONTHLY',
        RepeatRule.yearly => 'FREQ=YEARLY',
        RepeatRule.none => null,
      };
      if (rule != null) lines.add('RRULE:$rule');

      final offsets = task.reminderCount > 0
          ? (task.reminderOffsets.isEmpty
              ? <int>[defaultAlarm]
              : task.reminderOffsets)
          : const <int>[];
      for (final minutes in offsets) {
        lines
          ..add('BEGIN:VALARM')
          ..add('ACTION:DISPLAY')
          ..add(
              'DESCRIPTION:${_escape(task.title.isEmpty ? tr('未命名任务') : task.title)}')
          ..add('TRIGGER:-PT${minutes < 0 ? 0 : minutes}M')
          ..add('END:VALARM');
      }
      lines.add('END:VEVENT');
    }

    lines.add('END:VCALENDAR');
    return '${lines.map(_fold).join('\r\n')}\r\n';
  }

  static List<TaskItem> decode(String source) {
    final text = source.replaceFirst(RegExp(r'^\uFEFF'), '').trim();
    if (text.isEmpty) throw FormatException(tr('日历文件是空的'));
    if (!text.toUpperCase().contains('BEGIN:VCALENDAR')) {
      throw FormatException(tr('不是有效的 .ics 日历文件'));
    }
    final lines = _unfold(text);
    final events = <_VEvent>[];
    _VEvent? current;
    var inAlarm = false;
    for (final line in lines) {
      final parsed = _Property.tryParse(line);
      if (parsed == null) continue;
      final name = parsed.name;
      final value = parsed.value;
      if (name == 'BEGIN' && value.toUpperCase() == 'VEVENT') {
        current = _VEvent();
        continue;
      }
      if (name == 'END' && value.toUpperCase() == 'VEVENT') {
        if (current != null) events.add(current);
        current = null;
        continue;
      }
      if (current == null) continue;
      if (name == 'BEGIN' && value.toUpperCase() == 'VALARM') {
        inAlarm = true;
        continue;
      }
      if (name == 'END' && value.toUpperCase() == 'VALARM') {
        inAlarm = false;
        continue;
      }
      if (inAlarm) {
        if (name == 'TRIGGER') {
          final minutes = _triggerMinutes(value);
          if (minutes != null) current.alarms.add(minutes);
        }
        continue;
      }
      switch (name) {
        case 'UID':
          current.uid = value.trim();
        case 'SUMMARY':
          current.summary = _unescape(value).trim();
        case 'DESCRIPTION':
          current.description = _unescape(value).trim();
        case 'CATEGORIES':
          current.categories = _splitCategories(value);
        case 'PRIORITY':
          current.priority = int.tryParse(value.trim()) ?? 0;
        case 'STATUS':
          current.status = value.trim().toUpperCase();
        case 'RRULE':
          current.repeat = _parseRepeat(value);
        case 'DTSTART':
          final parsedDate = _parseDate(value, parsed.params);
          if (parsedDate != null) {
            current.start = parsedDate.$1;
            current.allDay = parsedDate.$2;
          }
        case 'DTEND':
          final parsedDate = _parseDate(value, parsed.params);
          if (parsedDate != null) current.end = parsedDate.$1;
        case 'DURATION':
          final minutes = _triggerMinutes(value);
          if (minutes != null) current.durationMinutes = minutes;
      }
    }
    if (events.isEmpty) throw FormatException(tr('日历文件里没有可导入的事件'));

    final tasks = <TaskItem>[];
    final seen = <String>{};
    for (final event in events) {
      if (event.start == null) continue;
      if (event.status == 'CANCELLED') continue;
      final rawUid = event.uid.trim();
      final id = rawUid.isEmpty
          ? 'ics-${event.start!.microsecondsSinceEpoch}-${tasks.length}'
          : rawUid.endsWith('@remindsync')
              ? rawUid.substring(0, rawUid.length - '@remindsync'.length)
              : 'ics-$rawUid';
      if (!seen.add(id)) continue;
      final offsets = event.alarms.where((value) => value >= 0).toSet().toList()
        ..sort();
      final rawPriority = event.priority;
      final priority = rawPriority <= 0
          ? Priority.none
          : rawPriority <= 4
              ? Priority.high
              : rawPriority <= 8
                  ? Priority.medium
                  : Priority.low;
      final end = event.end ??
          (event.durationMinutes == null
              ? null
              : event.start!.add(Duration(minutes: event.durationMinutes!)));
      tasks.add(TaskItem(
        id: id,
        title:
            event.summary.trim().isEmpty ? tr('未命名任务') : event.summary.trim(),
        dueAt: event.start,
        dueEnd: end,
        isAllDay: event.allDay,
        priority: priority,
        done: event.status == 'COMPLETED',
        reminderCount: offsets.length,
        reminderOffsets: offsets,
        tags: event.categories,
        repeat: event.repeat,
        notes: event.description.isEmpty ? null : event.description,
        createdAt: DateTime.now(),
      ));
    }
    if (tasks.isEmpty) throw FormatException(tr('日历文件里没有可导入的事件'));
    return tasks;
  }

  static String _fold(String line) {
    if (utf8.encode(line).length <= 75) return line;
    final out = <String>[];
    var current = '';
    var bytes = 0;
    for (final rune in line.runes) {
      final char = String.fromCharCode(rune);
      final length = utf8.encode(char).length;
      if (bytes + length > 73 && current.isNotEmpty) {
        out.add(current);
        current = '';
        bytes = 0;
      }
      current += char;
      bytes += length;
    }
    if (current.isNotEmpty) out.add(current);
    return out.join('\r\n ');
  }

  static String _escape(String value) => value
      .replaceAll('\\', '\\\\')
      .replaceAll(';', '\\;')
      .replaceAll(',', '\\,')
      .replaceAll('\r\n', '\\n')
      .replaceAll('\n', '\\n');

  static String _unescape(String value) => value
      .replaceAll('\\n', '\n')
      .replaceAll('\\N', '\n')
      .replaceAll('\\,', ',')
      .replaceAll('\\;', ';')
      .replaceAll('\\\\', '\\');

  static String _utcStamp(DateTime date) {
    final d = date.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year.toString().padLeft(4, '0')}${two(d.month)}${two(d.day)}'
        'T${two(d.hour)}${two(d.minute)}${two(d.second)}Z';
  }

  static String _dateOnly(DateTime date) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${date.year.toString().padLeft(4, '0')}${two(date.month)}${two(date.day)}';
  }

  static List<String> _unfold(String source) {
    final out = <String>[];
    for (final raw in source.split(RegExp(r'\r\n|\n|\r'))) {
      if ((raw.startsWith(' ') || raw.startsWith('\t')) && out.isNotEmpty) {
        out[out.length - 1] = out.last + raw.substring(1);
      } else {
        out.add(raw);
      }
    }
    return out;
  }

  static List<String> _splitCategories(String value) {
    final out = <String>[];
    var current = '';
    for (var i = 0; i < value.length; i++) {
      final char = value[i];
      if (char == '\\' && i + 1 < value.length) {
        current += char + value[++i];
      } else if (char == ',') {
        final item = _unescape(current).trim();
        if (item.isNotEmpty) out.add(item);
        current = '';
      } else {
        current += char;
      }
    }
    final item = _unescape(current).trim();
    if (item.isNotEmpty) out.add(item);
    return out;
  }

  static (DateTime, bool)? _parseDate(String raw, Map<String, String> params) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final allDay =
        params['VALUE']?.toUpperCase() == 'DATE' || !value.contains('T');
    try {
      if (allDay) {
        if (value.length < 8) return null;
        return (
          DateTime(
              int.parse(value.substring(0, 4)),
              int.parse(value.substring(4, 6)),
              int.parse(value.substring(6, 8))),
          true,
        );
      }
      final utc = value.endsWith('Z');
      final core = utc ? value.substring(0, value.length - 1) : value;
      final tIndex = core.indexOf('T');
      if (tIndex != 8) return null;
      final day = core.substring(0, 8);
      final time = core.substring(9);
      final year = int.parse(day.substring(0, 4));
      final month = int.parse(day.substring(4, 6));
      final date = int.parse(day.substring(6, 8));
      final hour = time.length >= 2 ? int.parse(time.substring(0, 2)) : 0;
      final minute = time.length >= 4 ? int.parse(time.substring(2, 4)) : 0;
      final second = time.length >= 6 ? int.parse(time.substring(4, 6)) : 0;
      if (utc) {
        return (
          DateTime.utc(year, month, date, hour, minute, second).toLocal(),
          false
        );
      }
      final tzid = (params['TZID'] ?? '').replaceAll('"', '');
      if (tzid.isNotEmpty) {
        _ensureTimeZones();
        try {
          final location = tz.getLocation(tzid);
          return (
            tz.TZDateTime(location, year, month, date, hour, minute, second)
                .toLocal(),
            false,
          );
        } on Object {
          // Unknown Windows-style TZID: treat the wall time as local.
        }
      }
      return (DateTime(year, month, date, hour, minute, second), false);
    } on Object {
      return null;
    }
  }

  static RepeatRule _parseRepeat(String value) {
    final parts = <String, String>{};
    for (final part in value.split(';')) {
      final index = part.indexOf('=');
      if (index > 0)
        parts[part.substring(0, index).toUpperCase()] =
            part.substring(index + 1).toUpperCase();
    }
    switch (parts['FREQ']) {
      case 'DAILY':
        return RepeatRule.daily;
      case 'WEEKLY':
        final byDay = parts['BYDAY'] ?? '';
        final days = byDay.split(',').where((day) => day.isNotEmpty).toSet();
        if (days.isNotEmpty &&
            days.every((day) =>
                day.endsWith('MO') ||
                day.endsWith('TU') ||
                day.endsWith('WE') ||
                day.endsWith('TH') ||
                day.endsWith('FR')) &&
            !byDay.contains('SA') &&
            !byDay.contains('SU')) {
          return RepeatRule.weekdays;
        }
        return RepeatRule.weekly;
      case 'MONTHLY':
        return RepeatRule.monthly;
      case 'YEARLY':
        return RepeatRule.yearly;
    }
    return RepeatRule.none;
  }

  static int? _triggerMinutes(String raw) {
    final value = raw.trim();
    final match = RegExp(
            r'^([+-])?P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$')
        .firstMatch(value);
    if (match == null) return null;
    final weeks = int.tryParse(match.group(2) ?? '') ?? 0;
    final days = int.tryParse(match.group(3) ?? '') ?? 0;
    final hours = int.tryParse(match.group(4) ?? '') ?? 0;
    final minutes = int.tryParse(match.group(5) ?? '') ?? 0;
    final seconds = int.tryParse(match.group(6) ?? '') ?? 0;
    final total = weeks * 7 * 24 * 60 +
        days * 24 * 60 +
        hours * 60 +
        minutes +
        (seconds / 60).ceil();
    return total;
  }
}

class _Property {
  const _Property(this.name, this.params, this.value);
  final String name;
  final Map<String, String> params;
  final String value;

  static _Property? tryParse(String line) {
    final colon = line.indexOf(':');
    if (colon <= 0) return null;
    final head = line.substring(0, colon);
    final parts = head.split(';');
    final name = parts.first.trim().toUpperCase();
    if (name.isEmpty) return null;
    final params = <String, String>{};
    for (final part in parts.skip(1)) {
      final eq = part.indexOf('=');
      if (eq > 0) {
        params[part.substring(0, eq).trim().toUpperCase()] =
            part.substring(eq + 1).trim();
      }
    }
    return _Property(name, params, line.substring(colon + 1));
  }
}

class _VEvent {
  String uid = '';
  String summary = '';
  String description = '';
  String status = '';
  int priority = 0;
  List<String> categories = const <String>[];
  RepeatRule repeat = RepeatRule.none;
  DateTime? start;
  DateTime? end;
  int? durationMinutes;
  bool allDay = false;
  final List<int> alarms = <int>[];
}

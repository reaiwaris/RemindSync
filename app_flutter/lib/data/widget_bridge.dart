import 'dart:convert';

import '../../l10n/app_locale.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../model/task.dart';
import 'priority_color.dart';

/// 桌面小组件的数据源。
///
/// 小组件是原生画的（`TaskWidgetProvider`），它读不到 sqflite 的数据库，所以这里
/// 在每次任务变化后写一份**极小的快照**过去：只有今天剩余的标题、时间、重要程度，
/// 不写备注、不带 id。原生侧只读不写，快照坏了顶多显示成空，不会反过来影响应用。
///
/// 键名带 `flutter.` 前缀：shared_preferences 在 Android 上把值写进
/// `FlutterSharedPreferences` 这个 SharedPreferences 文件，键名都会加上这个前缀，
/// 原生侧按 `flutter.widget_snapshot` 取。
class WidgetBridge {
  WidgetBridge._();

  static const MethodChannel _channel = MethodChannel('app.remindsync/widgets');
  static const String snapshotKey = 'widget_snapshot';

  /// 把当前任务整理成小组件要的形状，写进偏好，再让所有实例重画。
  ///
  /// [tasks] 是应用里的全部任务；这里自己筛出「今天还没做」的那些，调用方不用管。
  static Future<void> sync(List<TaskItem> tasks) async {
    // 网页版没有桌面小组件，也不往原生通道送快照。
    if (kIsWeb) return;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final dayAfter = today.add(const Duration(days: 2));

    // 每条任务在组件里代表「哪一次发生」。
    //
    // 重复任务的 dueAt 是**整串重复的起点**（3 月 6 日），不是它今天几点发生。
    // 以前直接拿 dueAt 去比「是不是今天」，于是「每天 07:00」那条只有起点
    // 恰好是今天时才露脸，其余时候整个消失——用户看到的现象就是「桌面上
    // 只有不重复的清单，重复的一条都不显示」。
    //
    // 这里把重复任务投影到它**当前这一次**（今天这一次，没做完就是今天；
    // 今天已经做完了就顺延到下一次），和非重复任务放在一起比。
    final pending = <TaskItem>[
      for (final task in tasks)
        if (!task.done && task.dueAt != null) ...projectOccurrence(task, now),
    ];

    final todayAll = <TaskItem>[
      for (final task in pending)
        if (!task.dueAt!.isBefore(today) && task.dueAt!.isBefore(tomorrow))
          task,
    ]..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));

    final upcoming =
        todayAll.where((task) => !task.dueAt!.isBefore(now)).toList();
    final overdueToday =
        todayAll.where((task) => task.dueAt!.isBefore(now)).toList();

    // 今天的事优先：最近的、还没到点的那件。
    // 今天没有未到点的，就取**离现在最近**的那条逾期（也就是最晚的那条逾期）。
    // 今天一条都没有，才退去看明天第一条。
    TaskItem? hero;
    var kind = 'upcoming';
    if (upcoming.isNotEmpty) {
      hero = upcoming.first;
    } else if (overdueToday.isNotEmpty) {
      hero = overdueToday.last;
      kind = 'overdue';
    } else {
      final tomorrowTasks = <TaskItem>[
        for (final task in pending)
          if (!task.dueAt!.isBefore(tomorrow) && task.dueAt!.isBefore(dayAfter))
            task,
      ]..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
      if (tomorrowTasks.isNotEmpty) {
        hero = tomorrowTasks.first;
        kind = 'tomorrow';
      }
    }

    // 旧的 hero/rows 字段仍留给 1×4 与旧快照兼容；4×2 专用 list 见下。
    final nearestOverdue = overdueToday.isEmpty ? null : overdueToday.last;
    final rows = <Map<String, Object?>>[
      for (final task
          in todayAll.where((task) => !identical(task, hero)).take(3))
        rowFor(task, now),
    ];

    final doneToday = tasks.where((task) {
      // 重复任务当天勾掉的那一次也算「今天已完成」。
      if (task.repeat != RepeatRule.none) {
        return task.completedDays.contains(dayKey(today));
      }
      if (!task.done) return false;
      final at = task.completedAt ?? task.dueAt;
      if (at == null) return false;
      return !at.isBefore(today) && at.isBefore(tomorrow);
    }).length;

    final snapshot = <String, Object?>{
      'hero': hero == null ? null : rowFor(hero, now),
      'kind': kind,
      'overdueHero':
          nearestOverdue == null ? null : rowFor(nearestOverdue, now),
      'othersCount': rows.length,
      'othersText': _othersText(
          todayAll.where((task) => !identical(task, hero)).toList()),
      'stats': tr('今天 {n} 件 · 已完成 {done}',
          args: {'n': '${todayAll.length}', 'done': '$doneToday'}),
      // 2×2 下面两个方块要的两个数：今天逾期的条数、今天还没做完的条数。
      'overdueCount': overdueToday.length,
      'todayPendingCount': todayAll.length,
      'rows': rows,
      // 4×2 的列表：最近逾期（最多两条）+ 今天按时间排，最多五条。
      'list': [
        for (final task in widgetListTasks(tasks, now)) rowFor(task, now),
      ],
      // 小组件里的固定文案：Kotlin 没有 i18n，这些由 Flutter 翻译好传过去。
      'strings': <String, String>{
        'emptyApp': tr('打开一次 RemindSync'),
        'emptyToday': tr('今天没有安排了'),
        'emptyMeta': tr('读一次数据就会显示最近的清单'),
        'emptyTomorrow': tr('明天也没有安排'),
        'noSchedule': tr('今天没有安排'),
        'todayUnit': tr('{n} 件', args: {'n': ''}).trim(),
      },
      'at': now.millisecondsSinceEpoch,
    };

    final payload = jsonEncode(snapshot);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(snapshotKey, payload);
    } catch (error) {
      // 快照写不上就不写：小组件显示上一次的内容，比整页崩掉好。
    }
    await push(payload);
  }

  /// 4×2 小组件那五行：最近逾期的两条在前，再接今天按时间排的，最多五条。
  /// 预览和原生快照共用这一份，避免两边显示的条数或顺序不一样。
  static List<TaskItem> widgetListTasks(List<TaskItem> tasks, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final pending = <TaskItem>[
      for (final task in tasks)
        if (!task.done && task.dueAt != null) ...projectOccurrence(task, now),
    ];
    final overdue = pending
        .where((task) => task.dueAt!.isBefore(today))
        .toList()
      ..sort((a, b) => b.dueAt!.compareTo(a.dueAt!));
    final todayAll = pending
        .where((task) =>
            !task.dueAt!.isBefore(today) &&
            task.dueAt!.isBefore(today.add(const Duration(days: 1))))
        .toList()
      ..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    return <TaskItem>[
      ...overdue.take(2),
      ...todayAll,
    ].take(5).toList();
  }

  /// 把一条任务投影到它在组件里代表的那一次。
  ///
  /// * 不重复：就是它自己。
  /// * 重复：今天这一次（今天发生、还没做完、也没被跳过）就落在今天；今天
  ///   已经做完了，或者今天本来就不是重复日，就顺延到下一次还没到的发生时间。
  ///
  /// 算不出下一次（规则被改坏、或者往后所有日子都被跳过了）就退回它原本的
  /// dueAt —— **绝不把重复任务从组件上抹掉**：「凭空消失」比「时间不太准」
  /// 更糟。
  ///
  /// 锁屏卡片（`lock_card.dart`）也用这一份投影：两处对「重复任务今天几点
  /// 发生」的判断必须是同一套，否则桌面上和锁屏上会显示不同的时刻。
  static List<TaskItem> projectOccurrence(TaskItem task, DateTime now) {
    final due = task.dueAt!;
    if (task.repeat == RepeatRule.none) return [task];
    final today = DateTime(now.year, now.month, now.day);
    if (occursOn(task, today) && !isCompletedOn(task, today)) {
      return [
        task.copyWith(
          dueAt: DateTime(
              today.year, today.month, today.day, due.hour, due.minute),
          done: false,
          clearCompletedAt: true,
        ),
      ];
    }
    final next = nextFutureOccurrence(task, after: now);
    if (next == null) return [task];
    return [
      task.copyWith(
        dueAt: DateTime(next.year, next.month, next.day, due.hour, due.minute),
        done: false,
        clearCompletedAt: true,
      ),
    ];
  }

  /// 一条任务在小组件里的样子：和应用卡片上的三行一一对应。
  ///
  /// 锁屏卡片（`lock_card.dart`）用的是**同一份**：桌面上和锁屏上看到的
  /// 一定是同一条、同一个时刻。
  static Map<String, Object?> rowFor(TaskItem task, DateTime now) => {
        'title': task.title.trim().isEmpty ? tr('未命名任务') : task.title.trim(),
        'meta': metaFor(task, now),
        'count': task.reminderCount,
        // 清单已经移除：不再往小组件传清单名。
        'strong': task.strongReminder,
        'priority': task.priority.name,
        'priorityColor': priorityColorHex(task.priority),
        'overdue': task.dueAt!.isBefore(now),
        'clock': clockFor(task.dueAt!),
        // 原生那边要自己算「这一条现在在不在窗口里」，得知道它到底几点到点。
        'dueAt': task.dueAt!.millisecondsSinceEpoch,
        // 重复规则的名字（已翻译）：原生那边拼时间行时也要它。
        'repeat': task.repeat == RepeatRule.none ? '' : task.repeat.label,
      };

  /// 卡片第二行的前半段：逾期/今天/明天 + 时间，和应用卡片上那一行同构。
  ///
  /// 重复任务在前面加一句重复规则（「每天 · 18:00」）：组件上分不出「这条
  /// 每天都会来」和「今天才有这一件」，写清楚用户才不会被同一条天天出现
  /// 弄糊涂。规则名用的是现成的翻译（[RepeatRuleInfo.label]），不多造词条。
  static String metaFor(TaskItem task, DateTime now) {
    final due = task.dueAt!;
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(due.year, due.month, due.day);
    final gap = day.difference(today).inDays;
    final clock = clockFor(due);
    final base = switch (gap) {
      _ when due.isBefore(now) => tr('逾期 · {clock}', args: {'clock': '$clock'}),
      0 => clock,
      1 => tr('明天 {clock}', args: {'clock': '$clock'}),
      _ => tr('{month}月{day}日 {clock}', args: {
          'month': '${due.month}',
          'day': '${due.day}',
          'clock': clock,
        }),
    };
    if (task.repeat == RepeatRule.none) return base;
    return '${task.repeat.label} · $base';
  }

  /// 「今天还有 4 件 · 逾期 2 件」：4×1 下方那一行和 2×2 的第二张卡都用它。
  static String _othersText(List<TaskItem> rest) {
    if (rest.isEmpty) return tr('今天没有别的安排了');
    final live = rest.where(
      (task) =>
          !(task.repeat != RepeatRule.none && isCompletedOn(task, task.dueAt!)),
    );
    final overdue =
        live.where((task) => task.dueAt!.isBefore(DateTime.now())).length;
    final total = live.length;
    return overdue > 0
        ? tr('今天还有 {total} 件 · 逾期 {overdue} 件',
            args: {'total': '$total', 'overdue': '$overdue'})
        : tr('今天还有 {total} 件', args: {'total': '$total'});
  }

  /// 把快照交给原生，并让它重画。
  static Future<void> push(String payload) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('update', payload);
    } on MissingPluginException {
      // 非 Android，或者原生还没接上：忽略。
    } on PlatformException {
      // 同上。
    }
  }

  /// 让桌面上所有小组件重画（不改数据）。
  static Future<void> refresh() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('refresh');
    } on MissingPluginException {
    } on PlatformException {}
  }

  static String clockFor(DateTime at) =>
      '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
}

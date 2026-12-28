import '../l10n/app_locale.dart';

/// The task model, and the sample rows the screens can be built against.
///
/// Kept deliberately close to the fields the web and Kotlin clients use
/// (`dueAt`, `isAllDay`, `priority`, `status`, `tags`, `reminderOffsetSecs`), so
/// the sync layer can map documents onto these objects without a translation step
/// that would hide a disagreement about what a field means.

enum Priority { none, low, medium, high }

/// 删除重复任务时的范围。
///
/// 重复的任务住在同名清单里（"每天"、"每周"……），删的时候得让用户说清楚是
/// 只删这一条，还是把这个重复的整组都删掉。
enum DeleteScope {
  /// 只删这一条。
  thisOne,

  /// 把这个重复的所有条目都删掉。
  series,
}

/// How a task repeats.
///
/// Stored (and synced) as the enum's index, so the integer values are part of the
/// format: never reorder them.
enum RepeatRule { none, daily, weekdays, weekly, monthly, yearly }

extension RepeatRuleInfo on RepeatRule {
  String get label {
    switch (this) {
      case RepeatRule.none:
        return tr('不重复');
      case RepeatRule.daily:
        return tr('每天');
      case RepeatRule.weekdays:
        return tr('周一至周五');
      case RepeatRule.weekly:
        return tr('每周');
      case RepeatRule.monthly:
        return tr('每月');
      case RepeatRule.yearly:
        return tr('每年');
    }
  }

  /// 不随语言变化的中文标签：存库、比较、回填都用它。
  String get rawLabel {
    switch (this) {
      case RepeatRule.none:
        return '不重复';
      case RepeatRule.daily:
        return '每天';
      case RepeatRule.weekdays:
        return '周一至周五';
      case RepeatRule.weekly:
        return '每周';
      case RepeatRule.monthly:
        return '每月';
      case RepeatRule.yearly:
        return '每年';
    }
  }

  static RepeatRule fromLabel(String label) {
    for (final rule in RepeatRule.values) {
      // 按「中文原值」匹配：label 会随语言变化，rawLabel 不会。
      if (rule.rawLabel == label) return rule;
    }
    return RepeatRule.none;
  }
}

class TaskItem {
  final String id;
  final String title;
  final String? listName;
  final DateTime? dueAt;
  final bool isAllDay;

  /// When the task spans a range, the end; otherwise null.
  final DateTime? dueEnd;
  final Priority priority;
  final bool done;
  final int reminderCount;

  /// 提前多少分钟提醒，0 表示准点。一条任务可以同时设多个提醒。
  final List<int> reminderOffsets;
  final List<String> tags;
  final RepeatRule repeat;

  /// 重复任务里被「单独跳过」的那些天（`yyyy-mm-dd`）。
  ///
  /// 删掉一个重复任务时不能删整条（那会把所有重复都删了），只能把那一天记下来，
  /// 之后 [occursOn] 就不再在那天出现。
  final List<String> skippedDays;

  /// 重复任务里「已经完成过」的那些天（`yyyy-mm-dd`）。
  ///
  /// 重复任务不能像一次性任务那样整体标记完成——那样整串都会消失。完成一次只是
  /// 把「今天」记下来：日历里那天显示成已完成，而之后的日子照常出现。
  final List<String> completedDays;

  /// 备注。
  final String? notes;

  /// 强提醒：提醒时用全屏通知（会弹出全屏提醒界面），而不是普通横幅。
  ///
  /// 系统只在应用有「全屏通知」权限时才会真的全屏弹出，界面上会写清楚这一点。
  final bool strongReminder;

  /// 什么时候完成的。
  ///
  /// 「近期」那一栏按它筛出最近三天完成的任务；没完成过就是 null。
  final DateTime? completedAt;

  /// 什么时候建的。统计里的「新建数」按它算。
  final DateTime? createdAt;

  /// 什么时候被删的。
  ///
  /// 删除不再是 DELETE：先记时间进「最近删除」，24 小时内可以捞回来，
  /// 过期由启动时的清理任务真正删掉。null 表示没删。
  final DateTime? deletedAt;

  /// 是不是躺在「最近删除」里。
  bool get isDeleted => deletedAt != null;

  const TaskItem({
    required this.id,
    required this.title,
    this.listName,
    this.dueAt,
    this.isAllDay = false,
    this.dueEnd,
    this.priority = Priority.none,
    this.done = false,
    this.reminderCount = 0,
    this.reminderOffsets = const [],
    this.tags = const [],
    this.repeat = RepeatRule.none,
    this.skippedDays = const [],
    this.completedDays = const [],
    this.notes,
    this.strongReminder = false,
    this.completedAt,
    this.createdAt,
    this.deletedAt,
  });

  bool get isOverdue {
    if (done || dueAt == null) return false;
    // 重复任务：逾期与否看**今天**这一次有没有做完。
    // 一条「每天」的任务 dueAt 是很久以前，如果拿 dueAt 那天去比对，
    // 今天补做完了它也仍然显示红色——用户报过这个。
    if (repeat != RepeatRule.none) {
      final now = DateTime.now();
      if (isCompletedOn(this, now)) return false;
      // 今天的时刻已经过了，才算逾期。
      return dueAt!.isBefore(now) && !isCompletedOn(this, dueAt!);
    }
    return dueAt!.isBefore(DateTime.now());
  }

  /// The same task moved to its next occurrence, reopened.
  ///
  /// Completing a repeating task does not finish it — it rolls the due date forward and
  /// keeps it open, which is what every reminder app does and what the 重复 picker was
  /// promising while the model had nowhere to put the answer.
  TaskItem nextOccurrence() {
    final from = dueAt ?? DateTime.now();
    return copyWith(dueAt: _advance(from, repeat), done: false);
  }

  /// One step forward. Month and year steps clamp the day, so 1 月 31 日 → 2 月 28 日
  /// rather than overflowing into March.
  static DateTime _advance(DateTime from, RepeatRule rule) {
    switch (rule) {
      case RepeatRule.none:
        return from;
      case RepeatRule.daily:
        return from.add(const Duration(days: 1));
      case RepeatRule.weekdays:
        // 下一个工作日：周五之后直接跳到周一。
        var next = from.add(const Duration(days: 1));
        while (next.weekday > DateTime.friday) {
          next = next.add(const Duration(days: 1));
        }
        return next;
      case RepeatRule.weekly:
        return from.add(const Duration(days: 7));
      case RepeatRule.monthly:
        return _addMonths(from, 1);
      case RepeatRule.yearly:
        return _addMonths(from, 12);
    }
  }

  static DateTime _addMonths(DateTime from, int months) {
    final monthIndex = from.month - 1 + months;
    final year = from.year + monthIndex ~/ 12;
    final month = monthIndex % 12 + 1;
    final lastDay = DateTime(year, month + 1, 0).day;
    final day = from.day > lastDay ? lastDay : from.day;
    return DateTime(year, month, day, from.hour, from.minute, from.second);
  }

  TaskItem copyWith({
    bool? done,
    DateTime? dueAt,
    RepeatRule? repeat,
    List<String>? skippedDays,
    List<String>? completedDays,
    Priority? priority,
    String? listName,
    int? reminderCount,
    List<int>? reminderOffsets,
    String? notes,
    bool? strongReminder,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    DateTime? createdAt,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    DateTime? dueEnd,
    bool clearDueEnd = false,
  }) =>
      TaskItem(
        id: id,
        title: title,
        listName: listName ?? this.listName,
        dueAt: dueAt ?? this.dueAt,
        isAllDay: isAllDay,
        dueEnd: clearDueEnd ? null : (dueEnd ?? this.dueEnd),
        priority: priority ?? this.priority,
        done: done ?? this.done,
        reminderCount: reminderCount ?? this.reminderCount,
        reminderOffsets: reminderOffsets ?? this.reminderOffsets,
        tags: tags,
        repeat: repeat ?? this.repeat,
        skippedDays: skippedDays ?? this.skippedDays,
        completedDays: completedDays ?? this.completedDays,
        notes: notes ?? this.notes,
        strongReminder: strongReminder ?? this.strongReminder,
        completedAt:
            clearCompletedAt ? null : (completedAt ?? this.completedAt),
        createdAt: createdAt ?? this.createdAt,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      );
}

final List<TaskItem> demoTasks = [
  TaskItem(
    id: '1',
    title: '测试提醒（可以删掉）',
    dueAt: DateTime.now().subtract(const Duration(days: 1, hours: 2)),
    priority: Priority.high,
    reminderCount: 1,
  ),
  TaskItem(
    id: '2',
    title: '开会提醒我',
    dueAt:
        DateTime.now().subtract(const Duration(days: 1, hours: 1, minutes: 30)),
    priority: Priority.medium,
    reminderCount: 1,
  ),
  TaskItem(
    id: '3',
    title: '提交前端开发文档',
    dueAt: DateTime.now().copyWith(hour: 20, minute: 0),
    priority: Priority.high,
    reminderCount: 1,
    listName: '工作',
  ),
  TaskItem(
    id: '4',
    title: '规划下次考试',
    dueAt: DateTime.now().copyWith(hour: 20, minute: 0),
    dueEnd: DateTime.now().copyWith(hour: 20, minute: 30),
    priority: Priority.medium,
    reminderCount: 1,
  ),
  TaskItem(
    id: '5',
    title: '准备考试',
    dueAt: DateTime.now().copyWith(hour: 22, minute: 0),
    dueEnd: DateTime.now().copyWith(hour: 0, minute: 30),
    priority: Priority.low,
    reminderCount: 1,
  ),
  TaskItem(
    id: '6',
    title: '测试代码',
    dueAt: DateTime.now().add(const Duration(days: 3)),
    priority: Priority.high,
    reminderCount: 1,
    listName: '工作',
  ),
  TaskItem(
    id: '7',
    title: '去乌市',
    dueAt: DateTime.now().add(const Duration(days: 2)),
    priority: Priority.medium,
    reminderCount: 1,
    listName: '个人',
  ),
  TaskItem(
    id: '8',
    title: '谈项目',
    dueAt: DateTime.now().add(const Duration(days: 2)),
    priority: Priority.none,
    reminderCount: 1,
  ),
];

/// Groups the way the design groups them: overdue first, then today, then the
/// next few days. Each group knows its own label so the list can render headers
/// without the screen re-deriving them.
class TaskGroup {
  final String label;
  final List<TaskItem> tasks;
  const TaskGroup(this.label, this.tasks);
}

/// 列表里的先后：提醒（due）时间早的在前，没设时间的排在最后。
///
/// 用户报的是「现在没有排序」：清单和今日都按建库/同步的顺序摆，哪天先出现
/// 全看运气。提醒类应用里，一天里先做什么本来就有先后——排掉才看得懂。
///
/// 同一时刻（重复任务很常见：每天 07:00）按标题排，标题也一样时再按 id：
/// Dart 的 `List.sort` 不稳定，少了最后这一级，同一个输入在两端也可能给出
/// 不同的顺序。标题用 `compareTo`（按 UTF-16 code unit 逐字比），两端都是
/// 同一个语义，不牵扯本地区排序规则。
int compareTasksByDue(TaskItem a, TaskItem b) {
  final aDue = a.dueAt;
  final bDue = b.dueAt;
  if (aDue == null && bDue != null) return 1;
  if (aDue != null && bDue == null) return -1;
  if (aDue != null && bDue != null) {
    final byDue = aDue.compareTo(bDue);
    if (byDue != 0) return byDue;
  }
  final byTitle = a.title.compareTo(b.title);
  if (byTitle != 0) return byTitle;
  return a.id.compareTo(b.id);
}

/// 复制一份排好序的列表（原列表不动）。
List<TaskItem> sortedByDue(Iterable<TaskItem> tasks) =>
    List<TaskItem>.of(tasks)..sort(compareTasksByDue);

/// 日历里「这一天」的清单顺序：**未完成的在前，已完成的在后**。
///
/// 完成过的那一条不从日历里消失（那是用户的历史），只是排在后面并画成灰色
/// 划线；排序只决定每一段内部的先后，不能把已完成的混进未完成中间去。
List<TaskItem> sortCalendarDayTasks(Iterable<TaskItem> tasks, DateTime day) {
  final sorted = List<TaskItem>.of(tasks);
  sorted.sort((a, b) {
    final aDone = isCompletedOn(a, day) || a.done;
    final bDone = isCompletedOn(b, day) || b.done;
    if (aDone != bDone) return aDone ? 1 : -1;
    // 段内按**当天**的时刻排。重复任务的 dueAt 是整串重复的起点
    // （3 月 6 日），拿它去排会把「每天 20:00」排到「11:00」前面——
    // 用户在日历上看到的就是「18 点在 11 点上面」。
    final at = occurrenceTimeOn(a, day);
    final bt = occurrenceTimeOn(b, day);
    if (at != null && bt != null) {
      final byTime = at.compareTo(bt);
      if (byTime != 0) return byTime;
    } else if (at != null) {
      return -1;
    } else if (bt != null) {
      return 1;
    }
    final byTitle = a.title.compareTo(b.title);
    if (byTitle != 0) return byTitle;
    return a.id.compareTo(b.id);
  });
  return sorted;
}

/// 任务在 [day] 那一天是几点。
///
/// 一次性任务用它自己的到期时刻；重复任务用**当天**的时分——它的 dueAt 是
/// 整串重复的起点，起点早不代表那天是几点。
DateTime? occurrenceTimeOn(TaskItem task, DateTime day) {
  final due = task.dueAt;
  if (due == null) return null;
  return DateTime(day.year, day.month, day.day, due.hour, due.minute);
}

/// 逾期超过这么多天（按日历天算），用户多半已经放弃这条了。
///
/// 列表不再显示它，但历史还在：日历里按天翻得到，搜索「逾期」也翻得到。
const int staleOverdueDays = 7;

/// 「最该处理」最多往回看多少天：比这更久的逾期不再占着置顶。
const int urgentOverdueDays = 3;

/// 今天是哪一天（零点）。
DateTime startOfDayOf(DateTime moment) =>
    DateTime(moment.year, moment.month, moment.day);

/// 逾期了几个日历天：昨天到期算 1 天，今天到期算 0。
int daysOverdue(DateTime due, DateTime now) =>
    startOfDayOf(now).difference(startOfDayOf(due)).inDays;

/// 这条是不是「久到没人管」的逾期：一次性任务逾期超过 [staleOverdueDays] 天。
///
/// 重复任务不算：它每天都发生一次，起点早不代表这一条被放弃了。
bool isStaleOverdue(TaskItem task, {DateTime? now}) {
  if (task.done) return false;
  if (task.repeat != RepeatRule.none) return false;
  final due = task.dueAt;
  if (due == null) return false;
  final clock = now ?? DateTime.now();
  if (!due.isBefore(clock)) return false;
  return daysOverdue(due, clock) > staleOverdueDays;
}

/// 这条任务在 [now] 这一刻是不是逾期的。
///
/// 和 [TaskItem.isOverdue] 同一套规则，只是这里能传入固定的「现在」——
/// 测试不用跟着真实时钟跑，跨整点的断言也不会忽红忽绿。
bool isOverdueAt(TaskItem task, DateTime now) {
  if (task.done || task.dueAt == null) return false;
  if (task.repeat != RepeatRule.none) {
    if (isCompletedOn(task, now)) return false;
    final occurrence = nextPendingOccurrence(task, after: now);
    return occurrence != null && occurrence.isBefore(now);
  }
  return task.dueAt!.isBefore(now);
}

/// 逾期提醒要展示的条目：只取最近 [urgentOverdueDays] 天、还没被点掉的。
/// 重复任务用当前这一次，不拿很久以前的起点算「逾期三天」。
List<({TaskItem task, DateTime due, String key})> recentOverdueTasks(
  Iterable<TaskItem> tasks, {
  DateTime? now,
  Set<String> acknowledged = const {},
}) {
  final clock = now ?? DateTime.now();
  final out = <({TaskItem task, DateTime due, String key})>[];
  for (final task in tasks) {
    if (task.dueAt == null) continue;
    final occurrence = currentOccurrence(task, now: clock);
    final due = occurrence.dueAt;
    if (due == null || !due.isBefore(clock) || occurrence.done) continue;
    if (daysOverdue(due, clock) > urgentOverdueDays) continue;
    final key = '${task.id}|${due.millisecondsSinceEpoch}';
    if (acknowledged.contains(key)) continue;
    out.add((task: task, due: due, key: key));
  }
  out.sort((a, b) => b.due.compareTo(a.due));
  return out;
}

/// 本周从星期几开始（周一）。
DateTime startOfWeek(DateTime moment) {
  final day = startOfDayOf(moment);
  return day.subtract(Duration(days: day.weekday - 1));
}

/// 列表里显示的那一份：重复任务投影到**当前这一次**。
///
/// 搜索结果里也要用：不然一条「每天 07:00」会显示成它当初的起始日
/// （3 月 6 日），看着像一条很久以前就逾期的旧任务。
TaskItem currentOccurrence(TaskItem task, {DateTime? now}) {
  if (task.repeat == RepeatRule.none) return task;
  final at = nextPendingOccurrence(task, after: now);
  if (at == null) return task;
  return task.copyWith(dueAt: at, done: false, clearCompletedAt: true);
}

/// 把任务分成「逾期 / 今日 / 近三日 / 以后 / 无截止」几组。
///
/// [onlySoon] 为真时只保留前三个组：首页要的是「眼下该处理的」，
/// 把「以后」和「没有截止时间」也列出来只会让首页变成另一个清单页——
/// 那些内容在「清单」页里完整可见。
/// 这条任务**下一次还没完成**的发生日（含时分）。
///
/// 「每天」的任务今天勾掉后，今日列表里应该出现**明天**那一次，而不是整条
/// 消失——用户今天做完一次，不代表这件事从列表里没了。
DateTime? nextPendingOccurrence(TaskItem task, {DateTime? after}) {
  final from = after ?? DateTime.now();
  final due = task.dueAt;
  if (due == null) return null;
  if (task.repeat == RepeatRule.none) {
    return task.done ? null : due;
  }
  var day = DateTime(from.year, from.month, from.day);
  final time = DateTime(due.year, due.month, due.day);
  final keep = from.isAfter(time) ? from : time;
  day = DateTime(keep.year, keep.month, keep.day);
  for (var i = 0; i < 400; i++) {
    if (occursOn(task, day) && !isCompletedOn(task, day)) {
      return DateTime(day.year, day.month, day.day, due.hour, due.minute);
    }
    day = day.add(const Duration(days: 1));
  }
  return null;
}

/// 重复任务**未来的**下一次：今天这一次已经过点但没做，也算「这一次过去了」，
/// 直接给下一次。
///
/// 排闹钟只能用这个——用 [nextPendingOccurrence] 会拿到今天那个已经过去的
/// 时刻，于是「逾期未完成」的重复任务永远排不上提醒。
DateTime? nextFutureOccurrence(TaskItem task, {DateTime? after}) {
  final from = after ?? DateTime.now();
  if (task.repeat == RepeatRule.none)
    return nextPendingOccurrence(task, after: from);
  final due = task.dueAt;
  if (due == null) return null;

  var day = DateTime(from.year, from.month, from.day);
  for (var i = 0; i < 400; i++) {
    if (occursOn(task, day) && !isCompletedOn(task, day)) {
      final at = DateTime(day.year, day.month, day.day, due.hour, due.minute);
      if (at.isAfter(from)) return at;
    }
    day = day.add(const Duration(days: 1));
  }
  return null;
}

List<TaskGroup> groupTasks(
  List<TaskItem> tasks, {
  /// 今日页：只到「近七日」，更远的留给清单页。
  bool onlySoon = false,

  /// 清单页：不要「今日」这一段（今天的事在今日页）。
  bool hideToday = false,

  /// 只留「今日」这一组。
  ///
  /// 平板三栏的右栏就是「今天要做的事」，左栏摆的是其余各组——右栏要是把
  /// 全部分组再画一遍，同一张卡一屏出现两次，用户会以为点不动。
  bool onlyToday = false,

  /// 「现在」是哪一刻。只有测试会传：分组结果取决于「今天这一次过没过点」，
  /// 不传就是真实时间。测试里传一个固定时刻，才不会出现「23:50 之后这条
  /// 断言必挂」这种按时钟开关的红灯。
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final today = DateTime(clock.year, clock.month, clock.day);
  final overdue = <TaskItem>[];
  final dueToday = <TaskItem>[];
  final soon = <TaskItem>[];
  final later = <TaskItem>[];
  final far = <TaskItem>[];
  final undated = <TaskItem>[];

  for (final task in tasks) {
    if (task.done) continue;
    final due = task.dueAt;

    // ── 重复任务 ─────────────────────────────────────────────────────────
    // 重复任务在列表里永远只占**一张卡**：当前这一次（今天该做但还没做的），
    // 或者处理完之后的下一次。
    //
    // 「逾期」按**当次实例**判断：今天是重复日、今天这一次的时间已经过了、
    // 还没勾 → 它就在「逾期」里（卡片标「逾期 · 07:00」）。不能因为"还有
    // 下一次"就跳过今天直接翻到明天——那正是用户报的「10 点了，逾期里没有
    // 起床，今日列表却显示明天」。
    //
    // 跨天之后昨天那一次不再构造出来（这里只看 today），所以它不会永远挂在
    // 逾期里；日历页仍按 [occursOn] 展开每一天，昨天那条作为历史留得住。
    if (task.repeat != RepeatRule.none && due != null) {
      final todayOccurs = occursOn(task, today) &&
          !isCompletedOn(task, today) &&
          !task.skippedDays.contains(dayKey(today));
      if (todayOccurs) {
        final at =
            DateTime(today.year, today.month, today.day, due.hour, due.minute);
        final shown =
            task.copyWith(dueAt: at, done: false, clearCompletedAt: true);
        if (at.isBefore(clock)) {
          // 今天这一次的时间已经过了、还没勾：就是逾期的这一次。
          overdue.add(shown);
        } else {
          dueToday.add(shown);
        }
        continue;
      }

      // 今天这一次已经处理过（做完 / 跳过），或者今天根本不是重复日：
      // 显示**未来的下一次**。
      // 这里必须用 nextFutureOccurrence：_nextListDay 会把「今天还没做」
      // 又算回来，过点的任务就会一直卡在今天。
      final next = nextFutureOccurrence(task, after: clock);
      // 算不出下一次就退回原定那天：**绝不把重复任务从列表上删掉**，
      // 用户看到的「任务凭空消失」基本都是这一类兜底没做。
      final day = next == null
          ? DateTime(due.year, due.month, due.day)
          : DateTime(next.year, next.month, next.day);
      final gap = day.difference(today).inDays;
      final shown = task.copyWith(
        dueAt: DateTime(day.year, day.month, day.day, due.hour, due.minute),
        done: false,
        clearCompletedAt: true,
      );
      if (gap <= 0) {
        dueToday.add(shown);
      } else if (gap <= 3) {
        soon.add(shown);
      } else if (gap <= 7) {
        later.add(shown);
      } else if (gap <= 15) {
        far.add(shown);
      }
      continue;
    }

    if (due == null) {
      undated.add(task);
      continue;
    }

    // ── 一次性任务 ───────────────────────────────────────────────────────
    final day = DateTime(due.year, due.month, due.day);
    final gap = day.difference(today).inDays;
    if (due.isBefore(clock)) {
      // 逾期只列最近七天：更早的属于历史，用户多半已经放弃了，天天挂在
      // 最上面没有意义。历史还在——日历里按天翻得到，搜索「逾期」也翻得到。
      if (gap >= -staleOverdueDays) overdue.add(task);
    } else if (day == today) {
      dueToday.add(task);
    } else if (gap <= 3) {
      soon.add(task);
    } else if (gap <= 7) {
      later.add(task);
    } else if (gap <= 15) {
      far.add(task);
    }
  }

  // 组内的先后：提醒时间早的在前；没设时间的排最后（这几个组本身不收没时间的
  // 任务，排序仍走同一条规则，输入从哪里来都一致）。分组顺序不动：
  // 逾期 → 今日 → 近三日 → 近七日 → 近十五日。
  overdue.sort(compareTasksByDue);
  dueToday.sort(compareTasksByDue);
  soon.sort(compareTasksByDue);
  later.sort(compareTasksByDue);
  far.sort(compareTasksByDue);

  // 只留「今日」这一组：平板三栏的右栏用（其余各组在左栏）。
  if (onlyToday) {
    return [
      if (dueToday.isNotEmpty) TaskGroup(tr('今日'), dueToday),
    ];
  }

  return [
    if (overdue.isNotEmpty) TaskGroup(tr('逾期'), overdue),
    if (!hideToday && dueToday.isNotEmpty) TaskGroup(tr('今日'), dueToday),
    if (soon.isNotEmpty) TaskGroup(tr('近三日'), soon),
    if (later.isNotEmpty) TaskGroup(tr('近七日'), later),
    if (!onlySoon && far.isNotEmpty) TaskGroup(tr('近十五日'), far),
  ];
}

/// `yyyy-mm-dd`，和「跳过」记录里用的格式一致。
String dayKey(DateTime day) => '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// `yyyy-mm-ddTHH:mm`：完成记录要用**精确时刻**，而不只是哪一天。
///
/// 旧数据里存的是纯 `yyyy-mm-dd`，读取时按日期前缀匹配，所以两种都认。
String stampKey(DateTime at) =>
    '${dayKey(at)}T${at.hour.toString().padLeft(2, '0')}:'
    '${at.minute.toString().padLeft(2, '0')}';

/// 从完成记录里取出「哪一天」（兼容旧的纯日期写法）。
String dayOfStamp(String stamp) =>
    stamp.length >= 10 ? stamp.substring(0, 10) : stamp;

/// 从完成记录里取出「完成的时刻」；旧数据只有日期时返回当天的 00:00。
DateTime? timeOfStamp(String stamp) {
  final day = DateTime.tryParse(dayOfStamp(stamp));
  if (day == null) return null;
  if (stamp.length >= 16) {
    final time = stamp.substring(11, 16).split(':');
    final hour = int.tryParse(time[0]) ?? 0;
    final minute = int.tryParse(time[1]) ?? 0;
    return DateTime(day.year, day.month, day.day, hour, minute);
  }
  return DateTime(day.year, day.month, day.day);
}

/// 这一天这条任务是否已经完成。
///
/// 一次性任务看 `done`；重复任务看那一天有没有被记进 [TaskItem.completedDays]。
bool isCompletedOn(TaskItem task, DateTime day) {
  if (task.repeat == RepeatRule.none) return task.done;
  final key = dayKey(day);
  // 完成记录带时刻（yyyy-mm-ddTHH:mm），这里按日期前缀比较。
  return task.completedDays.any((stamp) => dayOfStamp(stamp) == key);
}

/// 这一天完成的具体时刻（没有记录就返回 null）。
DateTime? completedAtOn(TaskItem task, DateTime day) {
  if (task.repeat == RepeatRule.none) return task.completedAt;
  final key = dayKey(day);
  for (final stamp in task.completedDays) {
    if (dayOfStamp(stamp) == key) return timeOfStamp(stamp);
  }
  return null;
}

/// 这条任务在某一天是否「发生」——把重复规则展开成一个个日历实例。
///
/// 电脑端早就这么做了（`occurrenceMap`）：设了「每天」的任务会在日历上铺满，
/// 而不是只有第一天。手机端原来只看 `dueAt` 那一天，于是「每天」的任务在手机上
/// 只出现在第一天，日历看起来像空的。
///
/// 规则按步长向后推，直到达到 [day] 或者超过它；这样不需要预先生成整段区间。
bool occursOn(TaskItem task, DateTime day) {
  final due = task.dueAt;
  if (due == null) return false;
  final startOfDay = DateTime(day.year, day.month, day.day);
  final dueDay = DateTime(due.year, due.month, due.day);

  // 重复任务在原定日期之前不该出现。
  if (startOfDay.isBefore(dueDay)) return false;
  // 被单独跳过的那一天不出现（删一条重复任务只删那一天）。
  final key = dayKey(startOfDay);
  if (task.skippedDays.contains(key)) return false;
  if (task.done) {
    // 已完成的一次只算它自己的那天；重复的下一次仍然会出现。
    if (startOfDay == dueDay) return true;
  }

  switch (task.repeat) {
    case RepeatRule.none:
      return startOfDay == dueDay;
    case RepeatRule.daily:
      return true;
    case RepeatRule.weekdays:
      // 周一到周五都算一次；周末不出现。
      return startOfDay.weekday <= DateTime.friday;
    case RepeatRule.weekly:
      return startOfDay.difference(dueDay).inDays % 7 == 0;
    case RepeatRule.monthly:
      return startOfDay.day == dueDay.day;
    case RepeatRule.yearly:
      return startOfDay.day == dueDay.day && startOfDay.month == dueDay.month;
  }
}

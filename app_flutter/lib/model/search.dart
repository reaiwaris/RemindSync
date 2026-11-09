import 'task.dart';

/// 搜索计划：用户输入 → 「他要找哪一类任务」。
///
/// **完全本地**：没有网络请求，也没有后台模型——就是一张关键词表加几条判断。
/// 用户搜「逾期」，他不是想找标题里有「逾期」两个字的任务，是想看**所有
/// 逾期的那一批**（包括早就搁置的旧账）；搜「今天」是想看今天要做的事。
///
/// 认出来的意图：
///
///   * 「逾期」→ 所有逾期的（**不限多少天**：历史也翻得到）；
///   * 「今天 / 明天 / 后天 / 本周」→ 那一段时间的；
///   * 「已完成 / 未完成」→ 做完的、没做完的；
///   * 剩下的字当关键字，在标题、标签、备注里找。
///
/// 意图词要**单独成词**才算：「今天的会议」是在找标题，「逾期」才是在找逾期
/// 的那一批。混在一起（「逾期清单」）时按关键字找，但只要标题里有这一整串，
/// 照样算命中。
class SearchPlan {
  const SearchPlan({
    this.words = const [],
    this.fullQuery = '',
    this.includeOverdue = false,
    this.doneOnly = false,
    this.pendingOnly = false,
    this.day,
    this.thisWeek = false,
  });

  /// 剩下的关键字（标题 / 标签 / 备注里找）。
  final List<String> words;

  /// 整句输入：标题里就有这一串时也算命中。
  final String fullQuery;

  /// 找所有逾期的，**不限多少天**。
  final bool includeOverdue;

  /// 只找已完成的。
  final bool doneOnly;

  /// 只找没做完的。
  final bool pendingOnly;

  /// 某一天（今天 / 明天 / 后天）。
  final DateTime? day;

  /// 本周之内。
  final bool thisWeek;

  /// 逾期（含历史）的说法。
  static const List<String> _overdueWords = [
    '逾期', '逾期的', '逾期清单', '逾期任务', '过期', '超期', 'overdue',
  ];

  /// 已完成。
  static const List<String> _doneWords = [
    '已完成', '完成', '已完成任务', '做完了', 'done', 'finished',
  ];

  /// 没做完。
  static const List<String> _pendingWords = [
    '未完成', '没完成', '待办', '未完成的任务', 'todo',
  ];

  /// 今天。
  static const List<String> _todayWords = ['今天', '今日', 'today'];

  /// 明天。
  static const List<String> _tomorrowWords = ['明天', '明日', 'tomorrow'];

  /// 后天。
  static const List<String> _afterTomorrowWords = ['后天', 'day after tomorrow'];

  /// 本周。
  static const List<String> _weekWords = ['本周', '这周', 'this week'];

  /// 从输入里读出计划。
  ///
  /// [now] 只给测试用：跨天、跨周的判断都跟「现在」有关。
  static SearchPlan parse(String query, {DateTime? now}) {
    final clock = now ?? DateTime.now();
    final raw = query.trim().toLowerCase();
    if (raw.isEmpty) return const SearchPlan();

    var includeOverdue = false;
    var doneOnly = false;
    var pendingOnly = false;
    var thisWeek = false;
    DateTime? day;
    final words = <String>[];

    for (final token in raw.split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      // 「未完成」要排在「完成」前面认：不然「未完成」会被当成「完成」。
      if (_overdueWords.contains(token)) {
        includeOverdue = true;
      } else if (_pendingWords.contains(token)) {
        pendingOnly = true;
      } else if (_doneWords.contains(token)) {
        doneOnly = true;
      } else if (_todayWords.contains(token)) {
        day = startOfDayOf(clock);
      } else if (_tomorrowWords.contains(token)) {
        day = startOfDayOf(clock).add(const Duration(days: 1));
      } else if (_afterTomorrowWords.contains(token)) {
        day = startOfDayOf(clock).add(const Duration(days: 2));
      } else if (_weekWords.contains(token)) {
        thisWeek = true;
      } else {
        words.add(token);
      }
    }

    return SearchPlan(
      words: words,
      fullQuery: raw,
      includeOverdue: includeOverdue,
      doneOnly: doneOnly,
      pendingOnly: pendingOnly,
      day: day,
      thisWeek: thisWeek,
    );
  }

  /// 这条任务是不是结果之一。
  bool matches(TaskItem task, {DateTime? now}) {
    final clock = now ?? DateTime.now();

    // 久到没人管的逾期不进结果：列表里也不显示它，只有明确搜「逾期」
    // 才会把历史翻出来。
    if (!includeOverdue && isStaleOverdue(task, now: clock)) return false;

    final haystack = _haystack(task);

    // 整句输入直接命中：用户搜的就是标题里的那一串。
    if (fullQuery.isNotEmpty && haystack.contains(fullQuery)) return true;

    if (!_passesIntent(task, clock)) return false;
    if (words.isEmpty) return true;
    return words.any(haystack.contains);
  }

  /// 意图条件：这一条属于用户要的那一类吗。
  bool _passesIntent(TaskItem task, DateTime clock) {
    if (doneOnly && !task.done) return false;
    if (pendingOnly && task.done) return false;
    if (includeOverdue && !isOverdueAt(task, clock)) return false;

    if (day != null) {
      // 重复任务按「那天有没有发生」算，一次性任务按它自己的到期日算。
      final hit = task.repeat != RepeatRule.none
          ? occursOn(task, day!)
          : _sameDay(task.dueAt, day!);
      if (!hit) return false;
    }

    if (thisWeek) {
      final start = startOfWeek(clock);
      final end = start.add(const Duration(days: 7));
      final due = task.repeat != RepeatRule.none
          ? nextPendingOccurrence(task, after: clock)
          : task.dueAt;
      if (due == null) return false;
      if (due.isBefore(start) || !due.isBefore(end)) return false;
    }

    return true;
  }

  /// 标题、标签、备注拼成一段可以搜的文字。
  static String _haystack(TaskItem task) =>
      '${task.title} ${task.tags.join(' ')} ${task.notes ?? ''}'.toLowerCase();

  static bool _sameDay(DateTime? a, DateTime b) =>
      a != null && a.year == b.year && a.month == b.month && a.day == b.day;
}

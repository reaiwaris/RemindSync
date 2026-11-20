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
  ///
  /// 键一律小写：输入先转小写再查表，中文不受影响，英文/德文的大小写统一。
  ///
  /// 每种意图都收齐了各语言的写法：搜索页那三颗快捷词（逾期 / 今天 /
  /// 已完成）填进输入框的就是**翻译后的那个词**，不认它就等于那颗按钮在
  /// 非中文界面里点了没反应。法语「en retard」带空格，所以整句也要能认。
  static const Map<String, _Intent> _intents = {
    // 逾期
    '逾期': _Intent.overdue,
    '逾期的': _Intent.overdue,
    '逾期清单': _Intent.overdue,
    '逾期任务': _Intent.overdue,
    '过期': _Intent.overdue,
    '超期': _Intent.overdue,
    'overdue': _Intent.overdue,
    '期限切れ': _Intent.overdue,
    'atrasada': _Intent.overdue,
    'en retard': _Intent.overdue,
    'überfällig': _Intent.overdue,
    // 已完成
    '已完成': _Intent.done,
    '完成': _Intent.done,
    '已完成任务': _Intent.done,
    '做完了': _Intent.done,
    'done': _Intent.done,
    'finished': _Intent.done,
    'completed': _Intent.done,
    '完了': _Intent.done,
    'completadas': _Intent.done,
    'terminées': _Intent.done,
    'erledigt': _Intent.done,
    // 未完成
    '未完成': _Intent.pending,
    '没完成': _Intent.pending,
    '待办': _Intent.pending,
    '未完成的任务': _Intent.pending,
    'todo': _Intent.pending,
    '未完了': _Intent.pending,
    'pendiente': _Intent.pending,
    'en cours': _Intent.pending,
    'offen': _Intent.pending,
    // 今天
    '今天': _Intent.today,
    '今日': _Intent.today,
    'today': _Intent.today,
    'hoy': _Intent.today,
    'aujourd’hui': _Intent.today,
    'heute': _Intent.today,
    // 明天
    '明天': _Intent.tomorrow,
    '明日': _Intent.tomorrow,
    'tomorrow': _Intent.tomorrow,
    'mañana': _Intent.tomorrow,
    'demain': _Intent.tomorrow,
    'morgen': _Intent.tomorrow,
    // 后天
    '后天': _Intent.afterTomorrow,
    'day after tomorrow': _Intent.afterTomorrow,
    '明後日': _Intent.afterTomorrow,
    'pasado mañana': _Intent.afterTomorrow,
    'après-demain': _Intent.afterTomorrow,
    'übermorgen': _Intent.afterTomorrow,
    // 本周
    '本周': _Intent.week,
    '这周': _Intent.week,
    'this week': _Intent.week,
  };

  /// 从输入里读出计划。
  ///
  /// [now] 只给测试用：跨天、跨周的判断都跟「现在」有关。
  static SearchPlan parse(String query, {DateTime? now}) {
    final clock = now ?? DateTime.now();
    final raw = query.trim().toLowerCase();
    if (raw.isEmpty) return const SearchPlan();

    // 整句就是一个意图词时，先按整句认：法语「en retard」带空格，拆成两个
    // 单词就变成关键字了（「en」「retard」都得出现在标题里才命中）。
    final whole = _intents[raw];
    if (whole != null) {
      return _plan(raw: raw, words: const [], intents: {whole}, clock: clock);
    }

    // 拆成单词再认：认不出来的当关键字，在标题、标签、备注里找。
    final intents = <_Intent>{};
    final words = <String>[];
    for (final token in raw.split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      final intent = _intents[token];
      if (intent == null) {
        words.add(token);
        continue;
      }
      intents.add(intent);
    }
    return _plan(raw: raw, words: words, intents: intents, clock: clock);
  }

  /// 把认出来的意图拼成一份计划。
  static SearchPlan _plan({
    required String raw,
    required List<String> words,
    required Set<_Intent> intents,
    required DateTime clock,
  }) {
    DateTime? day;
    var includeOverdue = false;
    var doneOnly = false;
    var pendingOnly = false;
    var thisWeek = false;
    for (final intent in intents) {
      switch (intent) {
        case _Intent.overdue:
          includeOverdue = true;
        case _Intent.done:
          doneOnly = true;
        case _Intent.pending:
          pendingOnly = true;
        case _Intent.today:
          day = startOfDayOf(clock);
        case _Intent.tomorrow:
          day = startOfDayOf(clock).add(const Duration(days: 1));
        case _Intent.afterTomorrow:
          day = startOfDayOf(clock).add(const Duration(days: 2));
        case _Intent.week:
          thisWeek = true;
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

/// 用户想找的**那一类**任务：不是标题里的字，是「哪一批」。
enum _Intent {
  /// 所有逾期的（不限多少天）。
  overdue,

  /// 已做完的。
  done,

  /// 还没做完的。
  pending,

  /// 今天。
  today,

  /// 明天。
  tomorrow,

  /// 后天。
  afterTomorrow,

  /// 本周之内。
  week,
}

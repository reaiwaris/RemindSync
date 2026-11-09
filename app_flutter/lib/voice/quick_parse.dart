/// Turns one sentence into a task: "明天下午三点提醒我交方案".
///
/// 中文优先，**完全离线**：所有判断都是本地正则 + 日期算术，没有任何网络请求。
/// 认不出来的部分留在标题里，不猜——猜错一个截止时间，比没有时间更糟。
///
/// 界面要做的两件事，解析器都得给得出：
///  1. 认出来的时间 / 标签 / 优先级**在原文里的位置**（[ParsedSegment]），
///     这样标题那一行才能把它们画成灰底圆角的标签，明说「这段不算进标题」；
///  2. 剩下的干净标题（[ParsedTask.title]）。
///
/// 早期版本是从原文里逐个删掉「认出来的片段」，删完再拼标题。那样拿不到位置，
/// 界面只能把时间另外画在别处。现在改成「先标出每一段，再一次性解冲突」：
/// 重叠时**更长的那段赢**（"大后天" 不会被 "后天" 截胡，"每周三" 不会被
/// "每周" + "周三" 拆开），剩下的按原文顺序拼回标题。
library;

/// 原文里被认出来的那一段。
enum SegmentKind {
  /// 时间/日期（"明天九点"、"18:30"、"下周五"）。
  time,

  /// 标签（"#工作"、【个人】）。
  tag,

  /// 优先级（"紧急"、"!!"、"不急"）。
  priority,

  /// 重复（"每天"、"每周"）。
  repeat,

  /// 提醒提前量（"提前 10 分钟"）。
  reminder,
}

/// 一段被认出来的文字在**原文**里的位置。
class ParsedSegment {
  const ParsedSegment({
    required this.start,
    required this.end,
    required this.kind,
  });

  /// 起点（含）。
  final int start;

  /// 终点（不含）。
  final int end;

  final SegmentKind kind;

  int get length => end - start;

  /// 这一段在原文里是什么话。
  String textIn(String source) => source.substring(start, end);

  @override
  String toString() => 'ParsedSegment($kind, $start..$end)';
}

class ParsedTask {
  const ParsedTask({
    required this.title,
    this.dueAt,
    this.isAllDay = false,
    this.priority = 'none',
    this.tags = const [],
    this.reminderOffsetSecs,
    this.segments = const [],
    this.repeat,
  });

  final String title;
  final DateTime? dueAt;
  final bool isAllDay;

  /// none | low | medium | high
  final String priority;
  final List<String> tags;

  /// Seconds before [dueAt]; 0 means "at the due time".
  final int? reminderOffsetSecs;

  /// 认出来的那些段在原文里的位置：界面据此画灰底圆角的标签。
  final List<ParsedSegment> segments;

  /// 认出来的重复规则（中文原值，和 `RepeatRuleInfo.fromLabel` 对得上）。
  final String? repeat;

  /// 认出来的那几段合起来是什么话——给界面上那句「这句话读成了什么」用。
  String segmentText(String source) => segments
      .map((segment) => source.substring(segment.start, segment.end))
      .join(' ');

  @override
  String toString() =>
      'ParsedTask(title: $title, dueAt: $dueAt, allDay: $isAllDay, '
      'priority: $priority, tags: $tags, reminder: $reminderOffsetSecs)';
}

/// 解析过程中命中的一段。
class _Hit {
  _Hit(this.start, this.end, this.kind, {this.payload});

  final int start;
  final int end;
  final SegmentKind kind;

  /// 命中这一段的语义结果（标签名、优先级、小时数……）。
  final Object? payload;

  int get length => end - start;
}

class QuickParse {
  static const _digits = {
    '零': 0,
    '〇': 0,
    '一': 1,
    '两': 2,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
    '十': 10,
  };

  /// 中文数字（0–59，够钟点和分钟用）。
  ///
  /// 十一、二十三、二十五这些都能读出来：十位看「十」前面的字，个位看后面的字。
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

  /// 一个数：阿拉伯数字或中文数字都能读。
  static int? _number(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    return int.tryParse(trimmed) ?? _cnNumber(trimmed);
  }

  /// 数字或中文数字构成的「量」。
  static const _numberPattern = r'[0-9]{1,3}|[零〇一两二三四五六七八九十]{1,3}';

  /// 「半」和数字合成一个量：半 = 0.5，其余是整数。
  ///
  /// [half] 是「半」那个词，[digits] 是它后面的数字（「半」自己没有数字）。
  static double? _amountOf(String? half, String? digits) {
    if (half == '半') return 0.5;
    if (digits == null) return null;
    return _number(digits)?.toDouble();
  }

  /// 一个量 + 一个单位 → 时长。
  static Duration? _durationOf(double amount, String unit) => switch (unit) {
        // 「两个半小时」：两个钟头再加半个。
        '半小时' => Duration(minutes: ((amount + 0.5) * 60).round()),
        '小时' || '钟头' => Duration(minutes: (amount * 60).round()),
        '天' => Duration(days: amount.round()),
        '周' => Duration(days: (amount * 7).round()),
        _ => Duration(minutes: amount.round()),
      };

  static DateTime _startOfDay(DateTime now) =>
      DateTime(now.year, now.month, now.day);

  /// 时段词：自带小时数（没写钟点时的默认值），有的还自带「哪一天」。
  static const Map<String, int> _periodHour = {
    '凌晨': 3,
    '早上': 8,
    '早晨': 8,
    '上午': 9,
    '中午': 12,
    '下午': 14,
    '傍晚': 18,
    '晚上': 20,
    '夜里': 22,
    '半夜': 0,
    '今晚': 20,
    '明晚': 20,
    '今早': 8,
    '明早': 8,
  };

  /// 时段词暗含的日期偏移。
  static const Map<String, int> _periodDayOffset = {
    '今晚': 0,
    '今早': 0,
    '明晚': 1,
    '明早': 1,
  };

  /// 这些时段里的钟点要 +12（"下午三点" = 15:00）。
  static const _pm = {'下午', '傍晚', '晚上', '夜里', '今晚', '明晚'};

  /// 星期的中文单字。
  static const Map<String, int> _weekday = {
    '一': DateTime.monday,
    '二': DateTime.tuesday,
    '三': DateTime.wednesday,
    '四': DateTime.thursday,
    '五': DateTime.friday,
    '六': DateTime.saturday,
    '日': DateTime.sunday,
    '天': DateTime.sunday,
    '末': DateTime.saturday,
  };

  static const Map<String, int> _weekdayEn = {
    'monday': DateTime.monday,
    'tuesday': DateTime.tuesday,
    'wednesday': DateTime.wednesday,
    'thursday': DateTime.thursday,
    'friday': DateTime.friday,
    'saturday': DateTime.saturday,
    'sunday': DateTime.sunday,
  };

  /// 相对今天第几天的词：长的排前面，"大后天" 不能被 "后天" 截胡。
  static const Map<String, int> _relativeDay = {
    '大后天': 3,
    '后天': 2,
    '明天': 1,
    '明日': 1,
    '明儿': 1,
    '今天': 0,
    '今日': 0,
    '今儿': 0,
    '昨天': -1,
    '昨日': -1,
  };

  /// 英文的相对日期词。
  static const Map<String, int> _relativeDayEn = {
    'day after tomorrow': 2,
    'tomorrow': 1,
    'today': 0,
    'tonight': 0,
    'yesterday': -1,
  };

  static ParsedTask parse(String input, {DateTime? now}) {
    final moment = now ?? DateTime.now();
    final source = input;
    final hits = <_Hit>[];

    _collectTags(source, hits);
    _collectPriority(source, hits);
    _collectRepeat(source, hits);
    final explicitOffset = _collectReminderOffsets(source, hits);

    final timeHit = _collectTime(source, hits, moment);
    final dayHit = _collectDay(source, hits, moment);

    final kept = _resolve(hits);
    final covered = List<bool>.filled(source.length, false);
    for (final hit in kept) {
      for (var i = hit.start; i < hit.end && i < covered.length; i++) {
        covered[i] = true;
      }
    }

    final segments = <ParsedSegment>[
      for (final hit in kept)
        ParsedSegment(start: hit.start, end: hit.end, kind: hit.kind),
    ]..sort((a, b) => a.start.compareTo(b.start));

    final title = _titleOf(source, covered);

    final tags = <String>[
      for (final hit in kept)
        if (hit.kind == SegmentKind.tag) hit.payload! as String,
    ];

    var priority = 'none';
    for (final hit in kept) {
      if (hit.kind != SegmentKind.priority) continue;
      final level = hit.payload! as String;
      if (level == 'high') {
        priority = 'high';
        break;
      }
      if (level == 'medium' && priority == 'none') priority = 'medium';
      if (level == 'low' && priority == 'none') priority = 'low';
    }

    String? repeat;
    for (final hit in kept) {
      if (hit.kind == SegmentKind.repeat) {
        repeat = hit.payload! as String;
        break;
      }
    }
    // 「每周三」= 每七天一次的那个周三：重复规则藏在星期里，也要认出来。
    repeat ??= dayHit?.repeat;

    int? reminderOffset = explicitOffset;
    if (reminderOffset == null &&
        kept.any((hit) => hit.kind == SegmentKind.reminder)) {
      // 只是嘴上说了句「提醒我」：没有明确提前量时按准点算。
      reminderOffset = 0;
    }

    final dueAt = _dueOf(
      moment,
      timeHit: timeHit,
      dayHit: dayHit,
      saysAllDay: RegExp(r'(全天|一整天|整天)').hasMatch(source),
    );

    // 提醒要挂在某个时间上；没有时间的提醒是死的，直接丢掉。
    if (dueAt == null) reminderOffset = null;

    // 有日期没钟点 = 全天，记在当天上午九点（零点会一建出来就逾期）。
    // 「三小时后」这种相对时间自带钟点，不算全天。
    final isAllDay = dueAt != null &&
        (timeHit == null || RegExp(r'(全天|一整天|整天)').hasMatch(source));

    return ParsedTask(
      title: title.isEmpty ? input.trim() : title,
      dueAt: dueAt,
      isAllDay: isAllDay,
      priority: priority,
      tags: tags.toSet().toList(),
      reminderOffsetSecs: reminderOffset,
      segments: segments,
      repeat: repeat,
    );
  }

  /* ---------------------------------------------------------------- */
  /* 各类片段                                                          */
  /* ---------------------------------------------------------------- */

  static void _collectTags(String source, List<_Hit> hits) {
    for (final match in RegExp(r'#([^\s#]+)').allMatches(source)) {
      hits.add(_Hit(match.start, match.end, SegmentKind.tag,
          payload: match.group(1)!));
    }
    for (final match in RegExp(r'【([^】]+)】').allMatches(source)) {
      hits.add(_Hit(match.start, match.end, SegmentKind.tag,
          payload: match.group(1)!));
    }
  }

  static void _collectPriority(String source, List<_Hit> hits) {
    for (final match in RegExp(r'非常重要|很着急|很重要|紧急|加急|重要').allMatches(source)) {
      hits.add(
          _Hit(match.start, match.end, SegmentKind.priority, payload: 'high'));
    }
    for (final match in RegExp(r'不着急|不急|随便|有空|不赶').allMatches(source)) {
      hits.add(
          _Hit(match.start, match.end, SegmentKind.priority, payload: 'low'));
    }
    for (final match in RegExp(r'!{2,}').allMatches(source)) {
      // 两个叹号是提醒，三个才是紧急——不然顶层优先级会被日常小事占满。
      hits.add(_Hit(match.start, match.end, SegmentKind.priority,
          payload: match.group(0)!.length >= 3 ? 'high' : 'medium'));
    }
  }

  static void _collectRepeat(String source, List<_Hit> hits) {
    // 「每周三」交给星期规则（连带把重复认成每周），这里别抢。
    //
    // 注意：这些正则是**普通**字符串——Dart 的 raw 字符串不做插值，
    // 写成 r'每周$guard' 会把 `$guard` 当字面量，规则就永远匹配不上。
    const weekdayGuard = '(?![一二三四五六日天末])';
    final rules = <String, String>{
      '每天|天天|每日|每晚': '每天',
      '每周$weekdayGuard|每星期$weekdayGuard': '每周',
      '每月$weekdayGuard': '每月',
      '每年': '每年',
      '每个工作日|工作日|周一至周五': '周一至周五',
    };
    for (final entry in rules.entries) {
      for (final match in RegExp(entry.key).allMatches(source)) {
        hits.add(_Hit(match.start, match.end, SegmentKind.repeat,
            payload: entry.value));
      }
    }
  }

  /// 认出「提前 N 分钟」这种明确提前量；顺带把「提醒我」那句口头禅也从标题里拿走。
  ///
  /// 返回明确提前量（秒）；只有口头禅时返回 null，由调用方按准点算。
  static int? _collectReminderOffsets(String source, List<_Hit> hits) {
    int? explicit;
    // 注意：这里是**普通**字符串，不是 raw 字符串——Dart 的 raw 字符串不做插值，
    // 写成 r'...($_numberPattern)...' 会把 `$numberPattern` 当字面量，正则永远匹配不上。
    final pattern = RegExp(
      '提前\\s*($_numberPattern)\\s*(分钟|分|小时|钟头|天)',
    );
    for (final match in pattern.allMatches(source)) {
      final amount = _number(match.group(1)!);
      if (amount == null) continue;
      final unit = match.group(2)!;
      final seconds = switch (unit) {
        '小时' || '钟头' => amount * 3600,
        '天' => amount * 86400,
        _ => amount * 60,
      };
      hits.add(
          _Hit(match.start, match.end, SegmentKind.reminder, payload: seconds));
      explicit ??= seconds;
    }

    // 「提醒我」「记得提醒」「到时候提醒」：从标题里拿走，但**不**当作提前量。
    //
    // 句子里光有「提醒我」只是一句口头话；照那样用的话，「开会提醒我」会把已经
    // 选好的「5 分钟前」悄悄改成准点，然后准点又响一次，看起来就是「提醒了两遍」。
    for (final match in RegExp(r'(提醒我|记得提醒|到时候提醒)').allMatches(source)) {
      hits.add(_Hit(match.start, match.end, SegmentKind.reminder, payload: 0));
    }
    return explicit;
  }

  /// 认出钟点。返回第一个时间命中的语义。
  static _TimeHit? _collectTime(String source, List<_Hit> hits, DateTime now) {
    _TimeHit? best;

    void offer(_TimeHit candidate, int start, int end) {
      final range = _trimRange(source, start, end);
      hits.add(_Hit(range.$1, range.$2, SegmentKind.time));
      if (best == null) best = candidate;
    }

    // 1) 9:30 / 9:30pm / 9：30（前面可以带 "at"）
    for (final match in RegExp(
      r'(?:at\s*)?(\d{1,2})[:：](\d{2})\s*(am|pm|a\.m\.|p\.m\.)?',
      caseSensitive: false,
    ).allMatches(source)) {
      var hour = int.parse(match.group(1)!);
      final minute = int.parse(match.group(2)!);
      final marker = match.group(3)?.toLowerCase();
      if (marker != null) {
        if (marker.startsWith('p')) {
          if (hour < 12) hour += 12;
        } else if (marker.startsWith('a') && hour == 12) {
          hour = 0;
        }
      }
      if (hour > 23 || minute > 59) continue;
      offer(_TimeHit(hour: hour, minute: minute), match.start, match.end);
    }

    // 2) 9am / 9 pm / at 9am
    for (final match in RegExp(
      r'(?:at\s*)?(\d{1,2})\s*(am|pm|a\.m\.|p\.m\.)',
      caseSensitive: false,
    ).allMatches(source)) {
      var hour = int.parse(match.group(1)!);
      final marker = match.group(2)!.toLowerCase();
      if (marker.startsWith('p')) {
        if (hour < 12) hour += 12;
      } else if (marker.startsWith('a') && hour == 12) {
        hour = 0;
      }
      if (hour > 23) continue;
      offer(_TimeHit(hour: hour, minute: 0), match.start, match.end);
    }

    // 3) 下午三点 / 九点四十五 / 三点半 / 三点一刻 / 今晚八点
    final spoken = RegExp(
      '(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上|夜里|半夜|今晚|明晚|今早|明早)?'
      '\\s*($_numberPattern)\\s*[点點时時]'
      '\\s*(半|一刻|$_numberPattern分|$_numberPattern)?',
    );
    for (final match in spoken.allMatches(source)) {
      final period = match.group(1);
      var hour = _number(match.group(2)!);
      if (hour == null) continue;
      final minuteText = match.group(3);
      var minute = 0;
      if (minuteText != null && minuteText.isNotEmpty) {
        if (minuteText == '半') {
          minute = 30;
        } else if (minuteText == '一刻') {
          // 三点一刻 = 3:15。
          minute = 15;
        } else {
          minute = _number(minuteText.replaceAll('分', '')) ?? 0;
        }
      }
      if (period != null) {
        if (_pm.contains(period) && hour < 12) hour += 12;
        if (period == '中午' && hour < 12) hour += 12;
      }
      if (hour > 23) hour -= 12;
      if (hour < 0 || hour > 23 || minute > 59) continue;
      offer(
        _TimeHit(
          hour: hour,
          minute: minute,
          dayOffset: period == null ? null : _periodDayOffset[period],
        ),
        match.start,
        match.end,
      );
    }

    // 4) 光一个时段词："晚上开会" = 20:00。
    for (final match
        in RegExp('(${_periodHour.keys.join('|')})').allMatches(source)) {
      final period = match.group(1)!;
      offer(
        _TimeHit(
          hour: _periodHour[period]!,
          minute: 0,
          dayOffset: _periodDayOffset[period],
        ),
        match.start,
        match.end,
      );
    }

    // 5) 十分钟后 / 两小时后 / 三天后 / 半小时后：相对现在算。
    for (final match in RegExp(
      '(半|($_numberPattern))\\s*个?\\s*(半小时|分钟|分|小时|钟头|天|周)\\s*(后|以后|之后)',
    ).allMatches(source)) {
      final amount = _amountOf(match.group(1), match.group(2));
      if (amount == null) continue;
      final delta = _durationOf(amount, match.group(3)!);
      if (delta == null) continue;
      final when = now.add(delta);
      offer(
        _TimeHit(absolute: when, hour: when.hour, minute: when.minute),
        match.start,
        match.end,
      );
    }

    // 5b) 没写「后」的相对时长：「一个小时开会」「十分钟后…」
    //
    // 待办里「一个小时开会」就是「一小时以后开会」；但「看了两小时书」「拉伸
    // 20分钟」里的时长说的是**这件事要做多久**，不能当成时间——认错了会凭空
    // 多出一个到期时间，用户还以为自己记了个截止点。
    //
    // 所以边界只认**句子开头**或**紧跟标点**（逗号、句号、分号……）：
    // 中文习惯把时间放在动作前面（「一个小时开会」），把时长放在动作后面
    // （「拉伸 20分钟」）。中间只隔一个空格时，前面已经有动作了，那就是时长。
    //
    // 单位只收「小时 / 分钟 / 钟头」：「三天」「五分」这种裸词太容易撞上
    // 成语（「三天两头」「十分满意」），宁可漏认也不要认错。
    for (final match in RegExp(
      '(^|[,，、。.;；:：])(半|($_numberPattern))\\s*个?\\s*(半小时|小时|钟头|分钟)',
    ).allMatches(source)) {
      final prefix = match.group(1)!;
      // 后面跟着「后」的，交给上面 5) 那条规则（它连「几」一起吃掉）。
      final tail = source.substring(match.end);
      if (tail.startsWith('后') ||
          tail.startsWith('以后') ||
          tail.startsWith('之后')) {
        continue;
      }
      final amount = _amountOf(match.group(2), match.group(3));
      if (amount == null) continue;
      final delta = _durationOf(amount, match.group(4)!);
      if (delta == null) continue;
      final when = now.add(delta);
      offer(
        _TimeHit(absolute: when, hour: when.hour, minute: when.minute),
        match.start + prefix.length,
        match.end,
      );
    }

    // 5c) 「一会儿」「稍后」「待会儿」：说法含糊，按半个钟头算。
    for (final match in RegExp(
      '(过一会儿|过会儿|一会儿后|一会儿|待会儿|稍后|待会|一会后)',
    ).allMatches(source)) {
      final when = now.add(const Duration(minutes: 30));
      offer(
        _TimeHit(absolute: when, hour: when.hour, minute: when.minute),
        match.start,
        match.end,
      );
    }

    // 5d) 一刻钟 = 15 分钟。
    for (final match in RegExp('一刻钟').allMatches(source)) {
      final when = now.add(const Duration(minutes: 15));
      offer(
        _TimeHit(absolute: when, hour: when.hour, minute: when.minute),
        match.start,
        match.end,
      );
    }

    // 6) 英文：in 2 hours / in 30 minutes
    for (final match in RegExp(
      r'\bin\s+(\d+)\s*(minutes?|mins?|hours?|hrs?|days?)\b',
      caseSensitive: false,
    ).allMatches(source)) {
      final amount = int.tryParse(match.group(1)!);
      if (amount == null) continue;
      final unit = match.group(2)!.toLowerCase();
      final delta = unit.startsWith('min')
          ? Duration(minutes: amount)
          : unit.startsWith('h')
              ? Duration(hours: amount)
              : Duration(days: amount);
      final when = now.add(delta);
      offer(
        _TimeHit(absolute: when, hour: when.hour, minute: when.minute),
        match.start,
        match.end,
      );
    }

    // 6b) 英文的词数：in an hour / in half an hour / in a minute。
    for (final match in RegExp(
      r'\bin\s+(half\s+an\s+hour|an?\s+(?:hour|minute|day)|a\s+couple\s+of\s+hours)\b',
      caseSensitive: false,
    ).allMatches(source)) {
      final text =
          match.group(1)!.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final minutes = switch (text) {
        'half an hour' => 30,
        'an hour' || 'hour' => 60,
        'a minute' || 'minute' => 1,
        'a day' || 'day' => 1440,
        'a couple of hours' => 120,
        _ => null,
      };
      if (minutes == null) continue;
      final when = now.add(Duration(minutes: minutes));
      offer(
        _TimeHit(absolute: when, hour: when.hour, minute: when.minute),
        match.start,
        match.end,
      );
    }

    return best;
  }

  /// 认出日期。返回第一个日期命中的语义。
  static _DayHit? _collectDay(String source, List<_Hit> hits, DateTime now) {
    _DayHit? best;

    void offer(_DayHit candidate, int start, int end) {
      final range = _trimRange(source, start, end);
      hits.add(_Hit(range.$1, range.$2, SegmentKind.time));
      if (best == null) best = candidate;
    }

    // 1) 今天 / 明天 / 大后天（长的在前）
    for (final entry in _relativeDay.entries) {
      final index = source.indexOf(entry.key);
      if (index < 0) continue;
      offer(_DayHit(offset: entry.value), index, index + entry.key.length);
    }

    // 2) 英文：today / tomorrow / tonight / day after tomorrow
    for (final entry in _relativeDayEn.entries) {
      final match = RegExp(entry.key, caseSensitive: false).firstMatch(source);
      if (match == null) continue;
      offer(_DayHit(offset: entry.value), match.start, match.end);
    }

    // 3) N天后
    for (final match in RegExp(
      '($_numberPattern)\\s*天\\s*(后|以后|之后)',
    ).allMatches(source)) {
      final amount = _number(match.group(1)!);
      if (amount == null) continue;
      offer(_DayHit(offset: amount), match.start, match.end);
    }

    // 4) 周三 / 下周三 / 下下周五 / 每周三 / 礼拜一
    final weekday = RegExp(
      '(下下|下|这|本|每)?\\s*(?:周|星期|礼拜)([一二三四五六日天末])',
    ).firstMatch(source);
    if (weekday != null) {
      final prefix = weekday.group(1) ?? '';
      final target = _weekday[weekday.group(2)!]!;
      final sinceMonday = (now.weekday - DateTime.monday) % 7;
      final targetSinceMonday = (target - DateTime.monday) % 7;
      var delta = targetSinceMonday - sinceMonday;
      String? repeat;
      if (prefix == '每') {
        // 「每周三」= 每七天一次的那个周三。
        if (delta <= 0) delta += 7;
        repeat = '每周';
      } else if (prefix == '这' || prefix == '本') {
        if (delta < 0) delta += 7;
      } else if (prefix == '下') {
        delta += 7;
      } else if (prefix == '下下') {
        delta += 14;
      } else {
        // 光秃秃一个「周三」= 下一个周三（今天说「周三」就是七天以后）。
        if (delta <= 0) delta += 7;
      }
      offer(_DayHit(offset: delta, repeat: repeat), weekday.start, weekday.end);
    }

    // 5) 英文星期：next monday / on friday
    for (final entry in _weekdayEn.entries) {
      final match = RegExp(
        '(next\\s+|on\\s+|this\\s+)?${entry.key}\\b',
        caseSensitive: false,
      ).firstMatch(source);
      if (match == null) continue;
      final prefix = (match.group(1) ?? '').trim().toLowerCase();
      final sinceMonday = (now.weekday - DateTime.monday) % 7;
      final targetSinceMonday = (entry.value - DateTime.monday) % 7;
      var delta = targetSinceMonday - sinceMonday;
      if (prefix == 'next') {
        delta += 7;
      } else if (delta <= 0) {
        delta += 7;
      }
      offer(_DayHit(offset: delta), match.start, match.end);
    }

    // 6) 11月9日 / 12/25
    final monthDay = RegExp(
      '($_numberPattern)\\s*月\\s*($_numberPattern)\\s*[号日]',
    ).firstMatch(source);
    if (monthDay != null) {
      final month = _number(monthDay.group(1)!);
      final day = _number(monthDay.group(2)!);
      if (month != null && day != null && month >= 1 && month <= 12) {
        var year = now.year;
        var target = DateTime(year, month, day.clamp(1, 28));
        if (target.isBefore(_startOfDay(now))) {
          year += 1;
          target = DateTime(year, month, day.clamp(1, 28));
        }
        offer(
          _DayHit(date: target, offset: null),
          monthDay.start,
          monthDay.end,
        );
      }
    }

    // 7) 下个月五号 / 下月5号
    final nextMonth = RegExp(
      '下\\s*个?\\s*月\\s*($_numberPattern)\\s*[号日]',
    ).firstMatch(source);
    if (nextMonth != null) {
      final day = _number(nextMonth.group(1)!);
      if (day != null) {
        var year = now.year;
        var month = now.month + 1;
        while (month > 12) {
          month -= 12;
          year += 1;
        }
        offer(
          _DayHit(
            date: DateTime(year, month, day.clamp(1, 28)),
            offset: null,
          ),
          nextMonth.start,
          nextMonth.end,
        );
      }
    }

    // 8) 5号（这个月；已经过了就顺延到下个月）
    final dayOfMonth = RegExp('($_numberPattern)\\s*[号日]').firstMatch(source);
    if (dayOfMonth != null) {
      final day = _number(dayOfMonth.group(1)!);
      if (day != null && day >= 1 && day <= 31) {
        var target = DateTime(now.year, now.month, day);
        if (target.isBefore(_startOfDay(now))) {
          var year = now.year;
          var month = now.month + 1;
          if (month > 12) {
            month = 1;
            year += 1;
          }
          target = DateTime(year, month, day);
        }
        offer(_DayHit(date: target, offset: null), dayOfMonth.start,
            dayOfMonth.end);
      }
    }

    // 9) 月底 / 月末
    final monthEnd = RegExp(r'(本月底|月底|月末)').firstMatch(source);
    if (monthEnd != null) {
      final first = DateTime(now.year, now.month + 1, 0);
      offer(
        _DayHit(
            date: DateTime(first.year, first.month, first.day), offset: null),
        monthEnd.start,
        monthEnd.end,
      );
    }

    // 10) 周末 = 这个星期六
    final weekend = RegExp('周末').firstMatch(source);
    if (weekend != null) {
      final sinceMonday = (now.weekday - DateTime.monday) % 7;
      var delta = DateTime.saturday - DateTime.monday - sinceMonday;
      if (delta < 0) delta += 7;
      offer(_DayHit(offset: delta), weekend.start, weekend.end);
    }

    return best;
  }

  /* ---------------------------------------------------------------- */
  /* 解冲突 + 拼标题                                                   */
  /* ---------------------------------------------------------------- */

  /// 把一段命中的范围收紧：两头的空白不算「认出来的内容」。
  ///
  /// 正则里常有 `\s*`，它会把「明天 十点」中间那个空格一起吞掉；留着的话，
  /// 标题里就会多出一个空格，而界面上画出来的灰底标签也会把空格包进去。
  static (int, int) _trimRange(String source, int start, int end) {
    var s = start;
    var e = end;
    while (s < e && _isSpace(source[s])) {
      s++;
    }
    while (e > s && _isSpace(source[e - 1])) {
      e--;
    }
    return (s, e);
  }

  static bool _isSpace(String c) =>
      c == ' ' || c == '\t' || c == '\n' || c == '\r';

  /// 重叠时**更长的那段赢**；一样长时先收集到的赢（规则表就是优先级表）。
  static List<_Hit> _resolve(List<_Hit> hits) {
    final sorted = [...hits]..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        if (byStart != 0) return byStart;
        final byLength = b.length.compareTo(a.length);
        if (byLength != 0) return byLength;
        return 0;
      });
    final kept = <_Hit>[];
    for (final hit in sorted) {
      var clash = false;
      for (final other in kept) {
        if (hit.start < other.end && other.start < hit.end) {
          clash = true;
          break;
        }
      }
      if (!clash) kept.add(hit);
    }
    return kept;
  }

  /// 把没被认走的字拼成标题：认走的段落变成一个空格，再压掉多余空白。
  static String _titleOf(String source, List<bool> covered) {
    final buffer = StringBuffer();
    var i = 0;
    while (i < source.length) {
      if (covered[i]) {
        buffer.write(' ');
        while (i < source.length && covered[i]) {
          i++;
        }
        continue;
      }
      var j = i;
      while (j < source.length && !covered[j]) {
        j++;
      }
      buffer.write(source.substring(i, j));
      i = j;
    }
    var title = buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    title = title.replaceAll(
      RegExp(r'^[,，。.\-、;；:：!！?？]+|[,，。.\-、;；:：!！?？]+$'),
      '',
    );
    return title;
  }

  /// 把「哪一天」和「几点」拼成一个时刻。
  static DateTime? _dueOf(
    DateTime now, {
    required _TimeHit? timeHit,
    required _DayHit? dayHit,
    required bool saysAllDay,
  }) {
    // 「十分钟后」这类相对时间自带绝对时刻，不用再拼日期。
    final absolute = timeHit?.absolute;
    if (absolute != null) return absolute;

    final hasDate = dayHit != null;
    final hasTime = timeHit != null;
    if (!hasDate && !hasTime) return null;

    DateTime day;
    final exactDate = dayHit?.date;
    if (exactDate != null) {
      day = DateTime(exactDate.year, exactDate.month, exactDate.day);
    } else {
      final offset = dayHit?.offset ?? timeHit?.dayOffset ?? 0;
      day = _startOfDay(now).add(Duration(days: offset));
    }

    if (!hasTime || saysAllDay) {
      // 有日期没钟点 = 全天，记在当天上午九点（零点会一建出来就逾期）。
      return DateTime(day.year, day.month, day.day, 9);
    }

    final clock = timeHit;
    var when = DateTime(day.year, day.month, day.day, clock.hour, clock.minute);
    // 写下来的钟点已经过去了，多半是说明天：没人会在下午两点写「今天九点」。
    if (when.isBefore(now)) {
      when = when.add(const Duration(days: 1));
    }
    return when;
  }
}

/// 一个时间命中的语义。
class _TimeHit {
  _TimeHit({this.hour = 0, this.minute = 0, this.dayOffset, this.absolute});

  final int hour;
  final int minute;

  /// 时段词暗含的日期偏移（"明晚" = +1 天）。
  final int? dayOffset;

  /// 相对现在的绝对时刻（"十分钟后"）。
  final DateTime? absolute;
}

/// 一个日期命中的语义。
class _DayHit {
  _DayHit({this.offset, this.date, this.repeat});

  /// 相对今天第几天。
  final int? offset;

  /// 绝对日期（"11月9日"）。
  final DateTime? date;

  /// 这个日期暗含的重复规则（"每周三" → 每周）。
  final String? repeat;

  /// 这个日期是「全天」性质的（没有钟点）。
  bool get isAllDay => date != null;
}

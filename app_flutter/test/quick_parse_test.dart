import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/voice/quick_parse.dart';

/// The parser, checked against a fixed clock.
///
/// Dates are where a reminder app is easiest to get quietly wrong: "tomorrow" off by
/// one, a time that has already passed today, "Wednesday" said on a Wednesday. Every
/// case pins an exact instant, so a regression shows up as a wrong timestamp rather
/// than as something that merely looks plausible.
///
/// Reference moment: Friday 2026-10-16 14:00.
void main() {
  final now = DateTime(2026, 10, 16, 14, 0);

  DateTime at(int dayOffset, int hour, [int minute = 0]) {
    final base =
        DateTime(now.year, now.month, now.day).add(Duration(days: dayOffset));
    return DateTime(base.year, base.month, base.day, hour, minute);
  }

  test('parses the sentence from the placeholder', () {
    final parsed = QuickParse.parse('明天下午三点提醒我交方案', now: now);
    expect(parsed.dueAt, at(1, 15));
    expect(parsed.title, '交方案');
    expect(parsed.reminderOffsetSecs, 0);
  });

  test('parses a clock time with a colon', () {
    final parsed = QuickParse.parse('今天 18:30 提交报告', now: now);
    expect(parsed.dueAt, at(0, 18, 30));
    expect(parsed.title, '提交报告');
  });

  test('next Wednesday is five days away when today is Friday', () {
    // The Chinese weekday idioms are week-relative, not day-relative.
    final parsed = QuickParse.parse('下周三上午十点开会', now: now);
    expect(parsed.dueAt, at(5, 10));
    expect(parsed.title, '开会');
  });

  test('a weekday later this week stays this week', () {
    final parsed = QuickParse.parse('周日 09:00 体检', now: now);
    expect(parsed.dueAt, at(2, 9));
  });

  test('a bare date becomes an all-day task at nine', () {
    final parsed = QuickParse.parse('后天交房租', now: now);
    expect(parsed.isAllDay, isTrue);
    expect(parsed.dueAt, at(2, 9));
    expect(parsed.title, '交房租');
  });

  test('a time already past today rolls to tomorrow', () {
    final parsed = QuickParse.parse('今天 9:00 交表', now: now);
    expect(parsed.dueAt, at(1, 9));
  });

  test('half past is understood', () {
    expect(QuickParse.parse('明天下午三点半开会', now: now).dueAt, at(1, 15, 30));
  });

  test('an explicit reminder offset is parsed', () {
    final parsed = QuickParse.parse('明天下午三点开会 提前30分钟', now: now);
    expect(parsed.reminderOffsetSecs, 1800);
    expect(parsed.title, '开会');
  });

  test('hours and days work as offsets too', () {
    expect(QuickParse.parse('明天十点 提前2小时', now: now).reminderOffsetSecs, 7200);
    expect(QuickParse.parse('后天十点 提前1天', now: now).reminderOffsetSecs, 86400);
  });

  test('priority words map to levels', () {
    expect(QuickParse.parse('紧急 处理合同', now: now).priority, 'high');
    expect(QuickParse.parse('写周报!!', now: now).priority, 'medium');
    expect(QuickParse.parse('不急 整理书架', now: now).priority, 'low');
    expect(QuickParse.parse('买牛奶', now: now).priority, 'none');
  });

  test('tags come from both spellings and leave the title clean', () {
    final parsed = QuickParse.parse('整理发票 #工作 #财务', now: now);
    expect(parsed.tags, ['工作', '财务']);
    expect(parsed.title, '整理发票');

    final another = QuickParse.parse('【个人】给妈妈打电话', now: now);
    expect(another.tags, ['个人']);
    expect(another.title, '给妈妈打电话');
  });

  test('text with no date keeps its words and has no deadline', () {
    final parsed = QuickParse.parse('买牛奶', now: now);
    expect(parsed.dueAt, isNull);
    expect(parsed.reminderOffsetSecs, isNull);
    expect(parsed.title, '买牛奶');
  });

  test('a reminder without a time is dropped rather than stored dead', () {
    final parsed = QuickParse.parse('买牛奶 提醒我', now: now);
    expect(parsed.dueAt, isNull);
    expect(parsed.reminderOffsetSecs, isNull);
    expect(parsed.title, '买牛奶');
  });

  test('an empty title falls back to the original text', () {
    expect(QuickParse.parse('明天', now: now).title, '明天');
  });

  test('chinese numerals up to fifty-nine are understood', () {
    expect(QuickParse.parse('明天二十三点睡', now: now).dueAt, at(1, 23));
    expect(QuickParse.parse('明天九点四十五出发', now: now).dueAt, at(1, 9, 45));
  });

  test('next month with a day is understood', () {
    final parsed = QuickParse.parse('下个月五号交报告', now: now);
    expect(parsed.dueAt?.month, 11);
    expect(parsed.dueAt?.day, 5);
    expect(parsed.title, '交报告');
  });

  test('tonight keeps today rather than rolling forward', () {
    final parsed = QuickParse.parse('今晚八点跑步', now: now);
    expect(parsed.dueAt, at(0, 20));
    expect(parsed.title, '跑步');
  });

  group('认出来的那几段要带着位置', () {
    test('时间段标出来，标题里就不再有它', () {
      final parsed = QuickParse.parse('明天九点开会', now: now);
      expect(parsed.title, '开会');
      expect(parsed.segments, isNotEmpty);
      // 界面上就是靠这些位置把「明天九点」画成灰底圆角。
      final words = parsed.segments.map((s) => s.textIn('明天九点开会')).join(' ');
      expect(words, contains('明天'));
      expect(words, contains('九点'));
    });

    test('标签按井号分开，几个井号就是几个标签', () {
      final parsed = QuickParse.parse('买菜 #家 #超市', now: now);
      expect(parsed.tags, ['家', '超市']);
      expect(parsed.title, '买菜');
    });
  });

  group('更认得出来的时间', () {
    test('一个时段词自己就是一个钟点', () {
      expect(QuickParse.parse('晚上 跑步', now: now).dueAt, at(0, 20));
      // 「中午」是十二点，而参考时刻已经是下午两点：这个钟点过去了，
      // 和写死的钟点一样顺延到明天。
      expect(QuickParse.parse('中午 吃饭', now: now).dueAt, at(1, 12));
    });

    test('某月某号认得出确切日期', () {
      final parsed = QuickParse.parse('11月9日 体检', now: now);
      expect(parsed.dueAt?.month, 11);
      expect(parsed.dueAt?.day, 9);
      expect(parsed.title, '体检');
    });

    test('月底是那个月的最后一天', () {
      final parsed = QuickParse.parse('月底 交房租', now: now);
      expect(parsed.dueAt?.day, 31);
    });

    test('几小时后是相对现在的时刻', () {
      final parsed = QuickParse.parse('三小时后 喝水', now: now);
      expect(parsed.dueAt, now.add(const Duration(hours: 3)));
      expect(parsed.title, '喝水');
    });

    test('每周三既认得出星期，也认得出重复', () {
      final parsed = QuickParse.parse('每周三 站会', now: now);
      expect(parsed.dueAt, at(5, 9));
      expect(parsed.repeat, '每周');
      expect(parsed.title, '站会');
    });

    test('英文的 tomorrow 和 9am 也认得', () {
      final parsed = QuickParse.parse('tomorrow at 9am meeting', now: now);
      expect(parsed.dueAt, at(1, 9));
      expect(parsed.title, 'meeting');
    });

    test('明天下午加半小时', () {
      expect(QuickParse.parse('明天下午两点半 面试', now: now).dueAt, at(1, 14, 30));
    });

    test('没写「后」的相对时长也算时间', () {
      // 「一个小时开会」= 一个小时以后开会。
      final parsed = QuickParse.parse('一个小时开会', now: now);
      expect(parsed.dueAt, now.add(const Duration(hours: 1)));
      expect(parsed.title, '开会');

      expect(QuickParse.parse('十分钟站会', now: now).dueAt,
          now.add(const Duration(minutes: 10)));
      expect(QuickParse.parse('半小时取快递', now: now).dueAt,
          now.add(const Duration(minutes: 30)));
      expect(QuickParse.parse('两个半小时吃饭', now: now).dueAt,
          now.add(const Duration(minutes: 150)));
      // 前面有动作（隔了空格）就不是时间了，见下面「时长不是时间」那条。
      expect(QuickParse.parse('拉伸 20分钟', now: now).dueAt, isNull);
    });

    test('时长不是时间：「看了两小时书」不该被当成两小时以后', () {
      final parsed = QuickParse.parse('看了两小时书', now: now);
      expect(parsed.dueAt, isNull);
      expect(parsed.title, '看了两小时书');
    });

    test('动词后面的时长留在标题里，不会凭空多出到期时间', () {
      // 用户反馈过的真实例子：写「拉伸 20分钟」，以前会被读成「20 分钟后拉伸」。
      final parsed = QuickParse.parse('拉伸 20分钟', now: now);
      expect(parsed.dueAt, isNull);
      expect(parsed.title, '拉伸 20分钟');
      expect(parsed.segments.where((s) => s.kind == SegmentKind.time), isEmpty);

      // 动词后面带空格、带「后」是两回事：写了「后」那就是时间。
      final withAfter = QuickParse.parse('拉伸 20分钟后', now: now);
      expect(withAfter.dueAt, now.add(const Duration(minutes: 20)));
      expect(withAfter.title, '拉伸');

      // 动词后面不带空格，同样是时长。
      expect(QuickParse.parse('拉伸20分钟', now: now).dueAt, isNull);
      expect(QuickParse.parse('跑了半小时', now: now).dueAt, isNull);
      expect(QuickParse.parse('睡了八小时', now: now).dueAt, isNull);
    });

    test('时间放在句首或标点后面才算时间', () {
      // 句首：待办的第一句几乎总是「什么时候做什么」。
      expect(QuickParse.parse('二十分钟后取件', now: now).dueAt,
          now.add(const Duration(minutes: 20)));
      // 标点后面也算新的一句。
      expect(QuickParse.parse('买牛奶，三小时后喝', now: now).dueAt,
          now.add(const Duration(hours: 3)));
    });

    test('一会儿、稍后按半个钟头算', () {
      expect(QuickParse.parse('一会儿 打电话', now: now).dueAt,
          now.add(const Duration(minutes: 30)));
      expect(QuickParse.parse('稍后 买牛奶', now: now).dueAt,
          now.add(const Duration(minutes: 30)));
    });

    test('一刻钟是十五分钟，三点一刻是三点十五', () {
      expect(QuickParse.parse('一刻钟后 歇会儿', now: now).dueAt,
          now.add(const Duration(minutes: 15)));
      // 三点一刻在参考时刻（下午两点）之前，所以顺延到明天。
      expect(QuickParse.parse('三点一刻 站会', now: now).dueAt, at(1, 3, 15));
    });

    test('英文的 in an hour 也认得', () {
      expect(QuickParse.parse('in an hour meeting', now: now).dueAt,
          now.add(const Duration(hours: 1)));
      expect(QuickParse.parse('in half an hour tea', now: now).dueAt,
          now.add(const Duration(minutes: 30)));
    });
  });
}

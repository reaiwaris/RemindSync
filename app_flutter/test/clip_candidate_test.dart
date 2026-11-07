import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/clip_candidate.dart';

void main() {
  final fixedNow = DateTime(2026, 11, 7, 11, 30);

  group('无障碍事件取字', () {
    test('选区事件能产出候选文本', () {
      const screenText = '明天 10 点 交方案';
      final selected = clipTextFromSelection(
        screenText,
        0,
        screenText.length,
      );
      expect(selected, '明天 10 点 交方案');

      final candidates = parseClipCandidates(selected!, now: fixedNow);
      expect(candidates, hasLength(1));
      expect(candidates.first.title, '交方案');
      expect(candidates.first.dueAt, isNotNull);
    });

    test('空选区 / 起止越界 / 太短都不产出文本', () {
      expect(clipTextFromSelection('一段文字', 2, 2), isNull);
      expect(clipTextFromSelection('一段文字', -1, 4), isNull);
      expect(clipTextFromSelection('一段文字', 0, 99), isNull);
      expect(clipTextFromSelection('一段文字', 0, 1), isNull);
      expect(clipTextFromSelection(null, 0, 4), isNull);
    });

    test('ACTION_COPY 事件优先用节点全文，没有节点时用事件文本', () {
      expect(
        clipTextFromCopyAction(nodeText: '买牛奶'),
        '买牛奶',
      );
      expect(
        clipTextFromCopyAction(eventText: const ['买牛奶', '两盒']),
        '买牛奶 两盒',
      );
      expect(
        clipTextFromCopyAction(nodeText: '  ', eventText: const ['短']),
        isNull,
      );
    });
  });

  group('多行文本的标题 / 备注切分', () {
    test('第一行当标题，其余行当备注', () {
      final candidates = parseClipCandidates(
        '买牛奶\n记得买两盒\n顺路取快递',
        now: fixedNow,
      );
      expect(candidates, hasLength(1));
      expect(candidates.first.title, '买牛奶');
      expect(candidates.first.note, '记得买两盒\n顺路取快递');
      expect(candidates.first.dueAt, fixedNow.add(const Duration(hours: 1)));
    });

    test('去掉开头序号、项目符号和表情', () {
      expect(parseClipCandidates('1. 买牛奶', now: fixedNow).first.title, '买牛奶');
      expect(parseClipCandidates('② 😀 交电费', now: fixedNow).first.title, '交电费');
      expect(parseClipCandidates('- 取快递', now: fixedNow).first.title, '取快递');
    });

    test('标题超过 30 字：先在句读处截断', () {
      const long = '这是一段很长很长的第一行文字，后面还有很多内容需要截断掉不要了';
      final title = parseClipCandidates(long, now: fixedNow).first.title;
      expect(title, '这是一段很长很长的第一行文字');
      expect(title.runes.length, lessThanOrEqualTo(30));
    });

    test('多行且每行都像任务时，一行一条候选', () {
      final candidates = parseClipCandidates(
        '1. 买牛奶\n2. 交电费\n3. 取快递',
        now: fixedNow,
      );
      expect(candidates.map((c) => c.title), ['买牛奶', '交电费', '取快递']);
      expect(candidates.every((c) => c.dueAt != null), isTrue);
    });
  });

  group('时间提取', () {
    test('明天 10 点会把时间抽走，标题里不留时间', () {
      final candidates = parseClipCandidates(
        '明天 10 点 交方案\n会议室 A',
        now: fixedNow,
      );
      expect(candidates.first.title, '交方案');
      expect(candidates.first.note, '会议室 A');
      expect(candidates.first.dueAt, isNotNull);
      expect(candidates.first.dueAt!.hour, 10);
      expect(candidates.first.dueAt!.day, fixedNow.day + 1);
    });

    test('时间写在第二行也能识别出来', () {
      final candidates = parseClipCandidates(
        '买牛奶\n明天 10 点',
        now: fixedNow,
      );
      expect(candidates.first.title, '买牛奶');
      expect(candidates.first.dueAt, isNotNull);
      expect(candidates.first.dueAt!.hour, 10);
    });

    test('没有时间也给默认提醒，不让候选丢掉', () {
      final candidates = parseClipCandidates('买牛奶', now: fixedNow);
      expect(candidates, hasLength(1));
      expect(candidates.first.dueAt, fixedNow.add(const Duration(hours: 1)));
    });

    test('只有日期（下周一）也识别成当天 9:00', () {
      final candidates = parseClipCandidates('下周一 交方案', now: fixedNow);
      expect(candidates.first.title, '交方案');
      expect(candidates.first.dueAt!.hour, 9);
      expect(candidates.first.dueAt!.weekday, DateTime.monday);
    });
  });

  group('5 秒内不重复', () {
    test('同一段文字 5 秒内只收一次，过了窗口再收', () {
      final deduper = ClipDeduper();
      final start = DateTime(2026, 11, 7, 11, 30);
      expect(deduper.accept('买牛奶', start), isTrue);
      expect(
        deduper.accept('买牛奶', start.add(const Duration(seconds: 4))),
        isFalse,
      );
      expect(
        deduper.accept('买牛奶', start.add(const Duration(seconds: 6))),
        isTrue,
      );
    });

    test('不同文字不互相压制', () {
      final deduper = ClipDeduper();
      final start = DateTime(2026, 11, 7, 11, 30);
      expect(deduper.accept('买牛奶', start), isTrue);
      expect(deduper.accept('交电费', start), isTrue);
    });
  });
}

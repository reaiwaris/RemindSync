/// 「复制之后弹不弹卡」的判定：前台剪贴板兜底 + 去重。
///
/// 用户实测「微信里复制完切回应用还是什么都不弹」。根因是 Android 10+ 只允许
/// **有窗口焦点**的应用读剪贴板，而 `resumed` 回调常常早于窗口拿到焦点，只读
/// 一次必然读到 null。这里把「重试到拿到」和「同一条不重复弹」都钉住。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/clip_candidate.dart';
import 'package:remindsync/data/clip_probe.dart';

void main() {
  group('前台读剪贴板要重试', () {
    test('第一次被系统拒绝（null），第二次拿到：仍然算识别成功', () async {
      var reads = 0;
      final text = await readClipboardWhenFocused(
        read: () async {
          reads += 1;
          // 前两次模拟「窗口还没拿到焦点」。
          return reads < 3 ? null : '明天十点交方案';
        },
        wait: (_) async {},
      );
      expect(text, '明天十点交方案');
      expect(reads, 3);
    });

    test('一直读不到就放弃，不无限等', () async {
      var reads = 0;
      final text = await readClipboardWhenFocused(
        read: () async {
          reads += 1;
          return null;
        },
        wait: (_) async {},
        attempts: 4,
      );
      expect(text, isNull);
      expect(reads, 4);
    });

    test('空字符串 / 纯空白不算读到', () async {
      var reads = 0;
      final text = await readClipboardWhenFocused(
        read: () async {
          reads += 1;
          return reads == 1 ? '   ' : '';
        },
        wait: (_) async {},
        attempts: 2,
      );
      expect(text, isNull);
      expect(reads, 2);
    });

    test('拿到就立刻返回，不再多读', () async {
      var reads = 0;
      final text = await readClipboardWhenFocused(
        read: () async {
          reads += 1;
          return '今晚八点拿快递';
        },
        wait: (_) async {},
      );
      expect(text, '今晚八点拿快递');
      expect(reads, 1);
    });
  });

  group('只有「新内容」才弹卡', () {
    test('和上次看过的一样：不弹', () {
      expect(
        isFreshClipText('去乌市', lastSeen: '去乌市', dismissed: ''),
        isFalse,
      );
    });

    test('用户忽略过的那段：不弹', () {
      expect(
        isFreshClipText('去乌市', lastSeen: '', dismissed: '去乌市'),
        isFalse,
      );
    });

    test('换了内容：弹', () {
      expect(
        isFreshClipText('明天交方案', lastSeen: '去乌市', dismissed: '去乌市'),
        isTrue,
      );
    });

    test('空白不算', () {
      expect(isFreshClipText('   ', lastSeen: '', dismissed: ''), isFalse);
    });
  });

  group('什么样的剪贴板文字才值得问', () {
    test('带时间的一句话：是', () {
      expect(looksLikeClipTask('明天十点交方案'), isTrue);
    });

    test('网址不是任务', () {
      expect(looksLikeClipTask('https://example.com/a'), isFalse);
      expect(looksLikeClipTask('http://example.com'), isFalse);
    });

    test('纯号码不是任务', () {
      expect(looksLikeClipTask('138 0000 0000'), isFalse);
      expect(looksLikeClipTask('12345'), isFalse);
    });

    test('太短 / 太长都不问', () {
      expect(looksLikeClipTask('ab'), isFalse);
      expect(looksLikeClipTask('长' * 1001), isFalse);
    });
  });

  group('兜底路径真的能出一条候选', () {
    test('前台读到「微信里复制的那句」→ 拆出候选任务', () async {
      // 模仿 HomeShell._checkClipboard：读剪贴板 → 判新 → 判像任务 → 拆候选。
      final text = await readClipboardWhenFocused(
        read: () async => '明天下午三点提醒我交方案',
        wait: (_) async {},
      );
      expect(text, isNotNull);
      expect(isFreshClipText(text!, lastSeen: '', dismissed: ''), isTrue);
      expect(looksLikeClipTask(text), isTrue);

      final candidates = parseClipCandidates(text, now: DateTime(2026, 11, 7, 9));
      expect(candidates, isNotEmpty);
      expect(candidates.first.title, contains('交方案'));
      expect(candidates.first.dueAt, isNotNull);
    });

    test('多行聊天记录：第一行标题，其余当备注', () async {
      final text = await readClipboardWhenFocused(
        read: () async => '买牛奶\n明天上午十点\n顺路取快递',
        wait: (_) async {},
      );
      final candidates = parseClipCandidates(text!);
      expect(candidates, hasLength(1));
      expect(candidates.first.title, '买牛奶');
      expect(candidates.first.note, contains('顺路取快递'));
    });
  });
}

import '../voice/quick_parse.dart';

/// 无障碍 `TYPE_VIEW_TEXT_SELECTION_CHANGED` 的取字规则。
///
/// 原生侧 `ClipWatchService` 用同一套判断：选区起点/终点合法、选中内容非空
/// 且长度合理才算一次「复制」。返回 null 表示这次事件不值得处理。
String? clipTextFromSelection(String? nodeText, int fromIndex, int toIndex) {
  if (nodeText == null || nodeText.isEmpty) return null;
  if (fromIndex < 0 || toIndex <= fromIndex || toIndex > nodeText.length) {
    return null;
  }
  final selected = nodeText.substring(fromIndex, toIndex).trim();
  return selected.length >= 2 ? selected : null;
}

/// 无障碍 `TYPE_VIEW_TEXT_CHANGED` + `ACTION_COPY` 的取字规则。
///
/// 优先节点全文；有些应用只把文字塞在事件里，退回事件文本拼接。
String? clipTextFromCopyAction({
  String? nodeText,
  List<String> eventText = const [],
}) {
  final node = nodeText?.trim() ?? '';
  if (node.isNotEmpty) return node.length >= 2 ? node : null;
  final joined = eventText.join(' ').trim();
  return joined.length >= 2 ? joined : null;
}

/// 一段「刚复制/刚选中」的文字拆出来的一条任务候选。
class ClipCandidate {
  const ClipCandidate({
    required this.title,
    this.note = '',
    this.dueAt,
  });

  /// 第一行（清理序号/表情、抽掉时间之后），过长会截断。
  final String title;

  /// 第一行之外的原文，作为任务备注。
  final String note;

  /// 从文字里认出来的提醒时间；认不出来时给一个一小时后的默认值。
  final DateTime? dueAt;
}

/// 把复制来的多行文字拆成候选任务。
///
/// 规则（与原生 `ClipText.kt` 保持一致）：
///  * 第一行当标题：去掉开头的序号/项目符号/表情，超长时在第一个句读处截断，
///    再不行截到 30 字加省略号；
///  * 其余行当备注；
///  * 文字里有时间/日期就交给现有的 [QuickParse] 抽走，标题里不再留时间；
///  * 多行且每行都像一条独立任务时，每行各生成一条候选。
List<ClipCandidate> parseClipCandidates(String raw, {DateTime? now}) {
  final moment = now ?? DateTime.now();
  final rawLines =
      raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final lines = <({String text, bool marked})>[];
  for (final rawLine in rawLines) {
    final text = stripClipLeadingNoise(rawLine);
    if (text.isEmpty) continue;
    lines.add((text: text, marked: _hasListMarker(rawLine)));
  }
  if (lines.isEmpty) return const [];

  // 多行文本有两种：第一行标题 + 后面备注，或者每行都是一条独立任务。
  // 后者要求每行都带序号/项目符号，或每行自己带一个可识别的时间——
  // 否则「买牛奶 / 两盒 / 顺路取快递」会被误拆成三条。
  final looksMulti = lines.length >= 2 &&
      lines.every((line) =>
          line.marked ||
          QuickParse.parse(line.text, now: moment).dueAt != null);

  if (looksMulti) {
    final candidates = <ClipCandidate>[];
    for (final line in lines) {
      final parsed = QuickParse.parse(line.text, now: moment);
      final title = _shortenTitle(
        parsed.dueAt == null ? line.text : _nonEmpty(parsed.title, line.text),
      );
      if (title.isEmpty) continue;
      candidates.add(ClipCandidate(
        title: title,
        dueAt: parsed.dueAt ?? _defaultDue(moment),
      ));
    }
    return candidates;
  }

  final lineTexts = lines.map((line) => line.text).toList();
  final firstLine = lineTexts.first;
  final firstParsed = QuickParse.parse(firstLine, now: moment);
  // 时间可能写在第二行（例如「买牛奶\n明天 10 点」）：整段再试一次。
  final wholeParsed = lineTexts.length > 1
      ? QuickParse.parse(lineTexts.join(' '), now: moment)
      : null;
  final dueAt = firstParsed.dueAt ?? wholeParsed?.dueAt ?? _defaultDue(moment);
  final title = _shortenTitle(
    firstParsed.dueAt == null
        ? firstLine
        : _nonEmpty(firstParsed.title, firstLine),
  );

  return [
    ClipCandidate(
      title: title,
      note: lineTexts.length > 1 ? lineTexts.sublist(1).join('\n') : '',
      dueAt: dueAt,
    ),
  ];
}

bool _hasListMarker(String rawLine) {
  return RegExp(r'^\s*(?:[\(\（]?\d{1,2}[\.\、\)\）)]|[①-⑳]|[-*•·])\s*')
      .hasMatch(rawLine);
}

/// 去掉一行开头的序号（`1.` / `1、` / `(2)` / `①`）、项目符号和表情。
String stripClipLeadingNoise(String line) {
  var text = line.trim();
  // 序号 / 项目符号。
  text = text.replaceFirst(
    RegExp(r'^\s*(?:[\(\（]?\d{1,2}[\.\、\)\）)]|[①-⑳]|[-*•·])\s*'),
    '',
  );
  // 开头的表情（含变体选择符、零宽连接符）和空白。
  while (text.isNotEmpty) {
    final rune = text.runes.first;
    if (_isLeadingEmoji(rune) || rune == 0x20 || rune == 0x3000) {
      text = String.fromCharCodes(text.runes.skip(1));
    } else {
      break;
    }
  }
  return text.trim();
}

bool _isLeadingEmoji(int rune) {
  return (rune >= 0x1F000 && rune <= 0x1FAFF) ||
      (rune >= 0x2600 && rune <= 0x27BF) ||
      (rune >= 0xFE00 && rune <= 0xFE0F) ||
      rune == 0x200D;
}

String _nonEmpty(String value, String fallback) {
  final trimmed = value.trim();
  return trimmed.isEmpty ? fallback : trimmed;
}

/// 标题超过 30 字：先在第一个句读处截断，截不动再硬截 30 字加省略号。
String _shortenTitle(String raw) {
  final title = raw.trim();
  if (title.runes.length <= 30) return title;
  final match = RegExp(r'[。，,！!？?；;]').firstMatch(title);
  if (match != null && match.start > 0) {
    final head = title.substring(0, match.start).trim();
    if (head.isNotEmpty && head.runes.length <= 30) return head;
  }
  return '${String.fromCharCodes(title.runes.take(30))}…';
}

/// 没写时间时的默认提醒：一小时后（悬浮卡里还能改）。
DateTime _defaultDue(DateTime now) => now.add(const Duration(hours: 1));

/// 同一段文字 5 秒内不重复弹卡。
class ClipDeduper {
  String? _lastText;
  DateTime? _lastAt;

  /// [now] 可注入，便于测试；返回 true 表示这条可以弹。
  bool accept(String text, DateTime now,
      {Duration window = const Duration(seconds: 5)}) {
    final normalized = text.trim();
    if (normalized.isEmpty) return false;
    final last = _lastText;
    final at = _lastAt;
    if (last == normalized && at != null && now.difference(at) < window) {
      return false;
    }
    _lastText = normalized;
    _lastAt = now;
    return true;
  }

  void reset() {
    _lastText = null;
    _lastAt = null;
  }
}

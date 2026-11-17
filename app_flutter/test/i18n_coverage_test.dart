/// 国际化覆盖率：守住「切了语言还显示中文」这条底线。
///
/// 三类检查：
///  1. `_zh`（简体中文原文表）里的每个 key，在 7 个目标语言表里都要有非空、
///     且不等于中文原文的词条；繁体走 `toHant()` 逐字转换，转换后同形的少量
///     词列在白名单里。
///  2. 源码里每个静态 `tr('中文')` key 必须在英文表里有翻译——英文是回退语言，
///     它缺词条就等于英文界面上冒出中文。日/西/法/德同样要逐条齐全：选了
///     那门语言就得看到那门语言，不能靠回退到英文/中文「顶上」。
///  3. `lib/` 下的中文字面量必须包在 `tr(...)` 里；数据结构常量、协议字段、
///     解析词表用 `test/i18n_whitelist.dart` 或行尾 `// l10n-key` 标记列明。
///
/// 白名单的每条都写了理由。往白名单里加东西之前，先确认它真的不该翻译。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/l10n/ai_i18n.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/l10n/docs_en.dart';
import 'package:remindsync/l10n/docs_i18n.dart';
import 'package:remindsync/l10n/languages.dart';
import 'package:remindsync/l10n/settings_en.dart';
import 'package:remindsync/l10n/sync_en.dart';
import 'package:remindsync/l10n/ui_en.dart';

import 'i18n_whitelist.dart';

/// 汉字（不含标点）。中文标点、全角符号单独出现不算文案。
final RegExp _cjk = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]');
final RegExp _interpolationVar = RegExp(r'\$[A-Za-z_][A-Za-z0-9_]*');

void main() {
  final english = <String, String>{
    ...settingsEn,
    ...uiEn,
    ...syncEn,
    ...aiEn,
  };
  final tables = <String, Map<String, String>>{
    'English': english,
    '日本語': {...ja, ...aiJa},
    'Español': {...es, ...aiEs},
    'Français': {...fr, ...aiFr},
    'Deutsch': {...de, ...aiDe},
  };
  final sources = _scanSources();

  group('语言表覆盖率', () {
    test('_zh 的每个 key 在 7 个语言表里都有真实翻译', () {
      final problems = <String>[];
      for (final entry in zhSource.entries) {
        for (final table in tables.entries) {
          final value = table.value[entry.key];
          if (value == null || value.trim().isEmpty) {
            problems.add('${entry.key} 在 ${table.key} 表里缺失');
          } else if (value == entry.value &&
              !(i18nLocaleSameFormAllowed[table.key]?.contains(entry.key) ??
                  false)) {
            problems.add('${entry.key} 在 ${table.key} 表里仍是中文原文「$value」');
          }
        }
        final hant = toHant(entry.value);
        if (hant == entry.value && !i18nZhHantSameForm.contains(entry.key)) {
          problems.add('${entry.key} 的繁体转换结果与简体相同「$hant」');
        }
      }
      expect(
        problems,
        isEmpty,
        reason: '简体原文表的 ${zhSource.length} 个 key 应覆盖全部语言：\n'
            '${problems.join('\n')}',
      );
    });

    test('每个静态 tr() key 在英文表里都有翻译', () {
      final problems = <String>[];
      for (final literal in sources.where((l) => l.wrappedInTr)) {
        final key = _dartUnescape(literal.text);
        if (key.contains(r'$')) {
          problems.add('${literal.where} 用了插值当 key：「$key」— 表里永远匹配不到');
          continue;
        }
        if (!_cjk.hasMatch(key)) continue;
        final value = english[key];
        if (value == null || value.trim().isEmpty) {
          problems.add('${literal.where} 「$key」 在英文表里缺失');
        } else if (value == key && !i18nIntentionalSameAsSource.contains(key)) {
          problems.add('${literal.where} 「$key」 的英文仍是中文原文');
        }
      }
      expect(problems, isEmpty, reason: '英文是回退语言，缺词条会直接显示中文：\n'
          '${problems.join('\n')}');
    });

    test('每个静态 tr() key 在日/西/法/德四张表里都有翻译，不靠别的语言顶上', () {
      final problems = <String>[];
      for (final literal in sources.where((l) => l.wrappedInTr)) {
        final key = _dartUnescape(literal.text);
        // 插值当 key 的永远匹配不到表，不算缺口（上面那条测试会拦）。
        if (key.contains(r'$')) continue;
        if (!_cjk.hasMatch(key)) continue;
        for (final table in tables.entries) {
          if (table.key == 'English') continue;
          final value = table.value[key];
          if (value == null || value.trim().isEmpty) {
            problems.add('${literal.where} 「$key」 在 ${table.key} 表里缺失');
          } else if (value == key &&
              !(i18nLocaleSameFormAllowed[table.key]?.contains(key) ?? false)) {
            problems.add('${literal.where} 「$key」 在 ${table.key} 表里仍是中文原文');
          }
        }
      }
      expect(
        problems,
        isEmpty,
        reason: '选了这门语言就应看到这门语言；缺词条会回退到英文/中文，'
            '等于「用别的语言代替」：\n${problems.join('\n')}',
      );
    });

    test('长文档（使用手册/隐私说明/免责声明）在日/西/法/德都有整篇译文', () {
      final problems = <String>[];
      final docs = <String, List<String>>{
        '日本語': [manualJa, privacyJa, termsJa],
        'Español': [manualEs, privacyEs, termsEs],
        'Français': [manualFr, privacyFr, termsFr],
        'Deutsch': [manualDe, privacyDe, termsDe],
      };
      final english = <String>[manualEn, privacyEn, termsEn];
      const names = <String>['使用手册', '隐私说明', '免责声明与授权'];
      for (final entry in docs.entries) {
        for (var i = 0; i < entry.value.length; i++) {
          final text = entry.value[i];
          if (text.trim().isEmpty) {
            problems.add('${entry.key} 的「${names[i]}」是空的');
          } else if (text == english[i]) {
            problems.add('${entry.key} 的「${names[i]}」和英文完全一样，等于没翻');
          }
        }
      }
      expect(
        problems,
        isEmpty,
        reason: '这三篇是整页长文，之前日/西/法/德只能看英文——那也是「用别的语言代替」：\n'
            '${problems.join('\n')}',
      );
    });

    test('语言表里没有空词条', () {
      final problems = <String>[];
      final all = <String, Map<String, String>>{
        'zhHant': zhHant,
        'ja': ja,
        'es': es,
        'fr': fr,
        'de': de,
        'settingsEn': settingsEn,
        'uiEn': uiEn,
        'syncEn': syncEn,
        'aiEn': aiEn,
        'aiJa': aiJa,
        'aiEs': aiEs,
        'aiFr': aiFr,
        'aiDe': aiDe,
      };
      for (final table in all.entries) {
        for (final entry in table.value.entries) {
          if (entry.value.trim().isEmpty) {
            problems.add('${table.key}：「${entry.key}」是空词条');
          }
        }
      }
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  });

  group('源码字面量覆盖率', () {
    test('lib/ 下没有漏在 tr() 外面的中文字面量', () {
      final problems = <String>[];
      for (final literal in sources) {
        final text = _stripInterpolation(literal.text);
        if (!_cjk.hasMatch(text)) continue;
        if (literal.wrappedInTr) continue;
        if (literal.lineMarked) continue;
        final allowed = i18nLiteralWhitelist[literal.file];
        if (allowed != null && allowed.containsKey(literal.text)) continue;
        final prefixes = i18nLiteralPrefixWhitelist[literal.file];
        final trimmed = literal.text.trimLeft();
        if (prefixes != null && prefixes.keys.any(trimmed.startsWith)) continue;
        problems.add('${literal.where} 未翻译：「${literal.text}」');
      }
      expect(
        problems,
        isEmpty,
        reason: '这些中文字面量切到英文/日文后仍是中文。要么包 tr()，要么在 '
            'test/i18n_whitelist.dart 里写明为什么不翻：\n${problems.join('\n')}',
      );
    });

    test('白名单没有过期条目', () {
      final problems = <String>[];
      for (final entry in i18nLiteralWhitelist.entries) {
        final literals = sources
            .where((l) => l.file == entry.key)
            .map((l) => l.text)
            .toSet();
        for (final key in entry.value.keys) {
          if (!literals.contains(key)) {
            problems.add('${entry.key} 里的白名单词条「$key」在源码里已经不存在了');
          }
        }
      }
      for (final file in i18nLiteralFileWhitelist.keys) {
        if (!File(file).existsSync()) {
          problems.add('整文件白名单指向了不存在的文件：$file');
        }
      }
      for (final entry in i18nLiteralPrefixWhitelist.entries) {
        final texts =
            sources.where((l) => l.file == entry.key).map((l) => l.text).toList();
        for (final prefix in entry.value.keys) {
          if (!texts.any((text) => text.trimLeft().startsWith(prefix))) {
            problems.add('${entry.key} 里的前缀白名单「$prefix」在源码里已经不存在了');
          }
        }
      }
      expect(problems, isEmpty, reason: '白名单要跟着代码一起更新：\n'
          '${problems.join('\n')}');
    });
  });
}

/// 一行里的一个中文字符串字面量。
class _Literal {
  const _Literal({
    required this.file,
    required this.line,
    required this.text,
    required this.wrappedInTr,
    required this.lineMarked,
  });

  final String file;
  final int line;

  /// 字面量内容（不含引号/raw 前缀），插值原样保留。
  final String text;
  final bool wrappedInTr;

  /// 行尾有 `// l10n-key`：声明这串是查表用的 key，不是显示文案。
  final bool lineMarked;

  String get where => '$file:$line';
}

List<_Literal> _scanSources() {
  final literals = <_Literal>[];
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .where((file) => !_relative(file).startsWith('lib/l10n/'))
      .toList()
    ..sort((a, b) => _relative(a).compareTo(_relative(b)));
  for (final file in files) {
    final rel = _relative(file);
    if (i18nLiteralFileWhitelist.containsKey(rel)) continue;
    final src = file.readAsStringSync();
    final lines = src.split('\n');
    for (final literal in _scanDart(src)) {
      final lineText = literal.line - 1 < lines.length
          ? lines[literal.line - 1]
          : '';
      if (lineText.contains('debugPrint(')) continue;
      literals.add(_Literal(
        file: rel,
        line: literal.line,
        text: literal.text,
        wrappedInTr: literal.wrappedInTr,
        lineMarked: lineText.contains('// l10n-key'),
      ));
    }
  }
  return literals;
}

String _relative(File file) => file.path.replaceAll(r'\', '/');

class _RawLiteral {
  const _RawLiteral(this.line, this.text, this.wrappedInTr);
  final int line;
  final String text;
  final bool wrappedInTr;
}

/// 扫出源码里的字符串字面量，跳过注释。
List<_RawLiteral> _scanDart(String src) {
  final out = <_RawLiteral>[];
  final n = src.length;
  var i = 0;
  var line = 1;
  var lastEnd = -1;
  while (i < n) {
    final c = src[i];
    if (c == '\n') {
      line++;
      i++;
      continue;
    }
    if (c == '/' && i + 1 < n) {
      if (src[i + 1] == '/') {
        while (i < n && src[i] != '\n') {
          i++;
        }
        continue;
      }
      if (src[i + 1] == '*') {
        i += 2;
        var depth = 1;
        while (i < n && depth > 0) {
          if (src.startsWith('/*', i)) {
            depth++;
            i += 2;
          } else if (src.startsWith('*/', i)) {
            depth--;
            i += 2;
          } else {
            if (src[i] == '\n') line++;
            i++;
          }
        }
        continue;
      }
    }
    if (c != "'" && c != '"') {
      i++;
      continue;
    }
    final start = i;
    final startLine = line;
    var raw = false;
    if (i > 0 && src[i - 1] == 'r') {
      raw = i < 2 || !_isIdentChar(src[i - 2]);
    }
    final quote = src.startsWith('$c$c$c', i) ? '$c$c$c' : c;
    i += quote.length;
    final bodyStart = i;
    var closed = false;
    while (i < n) {
      if (src.startsWith(quote, i)) {
        closed = true;
        break;
      }
      if (src[i] == '\n') {
        if (quote.length == 1) break;
        line++;
        i++;
        continue;
      }
      if (!raw && src[i] == r'\') {
        i += 2;
        continue;
      }
      if (!raw && src[i] == r'$' && i + 1 < n && src[i + 1] == '{') {
        // 跳过 ${...}，里面的引号不能结束外层字面量。
        i += 2;
        var depth = 1;
        while (i < n && depth > 0) {
          final d = src[i];
          if (d == "'" || d == '"') {
            final q = src.startsWith('$d$d$d', i) ? '$d$d$d' : d;
            i += q.length;
            while (i < n && !src.startsWith(q, i)) {
              if (src[i] == '\n') line++;
              i++;
            }
            i += q.length;
            continue;
          }
          if (d == '{') {
            depth++;
          } else if (d == '}') {
            depth--;
          }
          if (d == '\n') line++;
          i++;
        }
        continue;
      }
      i++;
    }
    if (!closed) continue;
    final body = src.substring(bodyStart, i);
    i += quote.length;
    // Dart 的相邻字符串字面量会被拼成一个实参（tr('…' '…')），
    // 第二段前面只有空白：合并成一条，继承前一段的 tr 包裹状态。
    var wrapped = _precededByTr(src, start);
    final gap = src.substring(lastEnd < 0 ? 0 : lastEnd, start);
    final adjacent = lastEnd >= 0 && gap.trim().isEmpty && out.isNotEmpty;
    if (adjacent) {
      final previous = out.removeLast();
      wrapped = wrapped || previous.wrappedInTr;
      out.add(_RawLiteral(previous.line, previous.text + body, wrapped));
    } else {
      out.add(_RawLiteral(startLine, body, wrapped));
    }
    lastEnd = i;
  }
  return out;
}

bool _isIdentChar(String c) {
  final code = c.codeUnitAt(0);
  return (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5a) ||
      (code >= 0x61 && code <= 0x7a) ||
      code == 0x5f ||
      code == 0x24;
}

/// 这个字面量是不是 `tr(...)` 的第一个参数。
bool _precededByTr(String src, int start) {
  var j = start - 1;
  if (j >= 0 && src[j] == 'r' && (j == 0 || !_isIdentChar(src[j - 1]))) j--;
  while (j >= 0 && ' \t\r\n'.contains(src[j])) {
    j--;
  }
  if (j < 0 || src[j] != '(') return false;
  j--;
  while (j >= 0 && ' \t\r\n'.contains(src[j])) {
    j--;
  }
  return j >= 1 && src.substring(j - 1, j + 1) == 'tr';
}

/// 把字面量里的 `\n`、`\'` 等还原成真实字符，才能和语言表里的 key 对齐。
String _dartUnescape(String body) {
  const simple = {
    'n': '\n',
    'r': '\r',
    't': '\t',
    '\\': '\\',
    r'$': r'$',
    "'": "'",
    '"': '"',
  };
  return body.replaceAllMapped(RegExp(r'\\(.)'), (match) {
    final value = simple[match.group(1)];
    return value ?? match.group(0)!;
  });
}

/// 去掉插值表达式，只看真正的文案部分。
String _stripInterpolation(String body) {
  final buffer = StringBuffer();
  var i = 0;
  while (i < body.length) {
    if (body.startsWith(r'${', i)) {
      var depth = 0;
      var j = i + 1;
      while (j < body.length) {
        if (body[j] == '{') depth++;
        if (body[j] == '}') {
          depth--;
          if (depth == 0) break;
        }
        j++;
      }
      i = j + 1;
      continue;
    }
    buffer.write(body[i]);
    i++;
  }
  return buffer.toString().replaceAll(_interpolationVar, '');
}

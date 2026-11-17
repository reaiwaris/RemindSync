// 一次性工具：量出各语言表缺哪些 key。
//
// 用法：dart run tool/i18n_gap.dart
// 扫描逻辑与 test/i18n_coverage_test.dart 一致（相邻字面量合并、转义还原、
// 跳过 debugPrint 行），避免把「其实有」的词条误报成缺失。
//
// 统计口径 = 简体原文表 zhSource 的 key ∪ 源码里静态 tr() 的 key：
// 这两处的并集就是「界面上可能出现的中文」，任何一种语言缺一条就等于回退。
import 'dart:convert';
import 'dart:io';

import 'package:remindsync/l10n/ai_i18n.dart';
import 'package:remindsync/l10n/languages.dart';
import 'package:remindsync/l10n/settings_en.dart';
import 'package:remindsync/l10n/sync_en.dart';
import 'package:remindsync/l10n/ui_en.dart';

final RegExp cjk = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]');

class Raw {
  const Raw(this.text, this.wrappedInTr, this.line);
  final String text;
  final bool wrappedInTr;
  final int line;
}

bool isIdentChar(String c) {
  final code = c.codeUnitAt(0);
  return (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5a) ||
      (code >= 0x61 && code <= 0x7a) ||
      code == 0x5f ||
      code == 0x24;
}

bool precededByTr(String src, int start) {
  var j = start - 1;
  if (j >= 0 && src[j] == 'r' && (j == 0 || !isIdentChar(src[j - 1]))) j--;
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

List<Raw> scanDart(String src) {
  final out = <Raw>[];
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
      raw = i < 2 || !isIdentChar(src[i - 2]);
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
          if (d == '{') depth++;
          if (d == '}') depth--;
          if (src[i] == '\n') line++;
          i++;
        }
        continue;
      }
      i++;
    }
    if (!closed) continue;
    final body = src.substring(bodyStart, i);
    i += quote.length;
    var wrapped = precededByTr(src, start);
    final gap = src.substring(lastEnd < 0 ? 0 : lastEnd, start);
    final adjacent = lastEnd >= 0 && gap.trim().isEmpty && out.isNotEmpty;
    if (adjacent) {
      final previous = out.removeLast();
      wrapped = wrapped || previous.wrappedInTr;
      out.add(Raw(previous.text + body, wrapped, previous.line));
    } else {
      out.add(Raw(body, wrapped, startLine));
    }
    lastEnd = i;
  }
  return out;
}

String unescape(String body) {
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

void main() {
  final sourceKeys = <String>{};
  final files = <File>[];
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is! File) continue;
    if (!entity.path.endsWith('.dart')) continue;
    if (entity.path.replaceAll('\\', '/').startsWith('lib/l10n/')) continue;
    files.add(entity);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final src = file.readAsStringSync();
    final lines = src.split('\n');
    for (final literal in scanDart(src)) {
      if (!literal.wrappedInTr) continue;
      // 和测试一致：debugPrint 行不参与。
      final lineText = literal.line - 1 < lines.length
          ? lines[literal.line - 1]
          : '';
      if (lineText.contains('debugPrint(')) continue;
      final key = unescape(literal.text);
      if (!cjk.hasMatch(key)) continue;
      // 插值当 key 的永远匹配不到表，不算缺口（测试也会拦）。
      if (key.contains(r'$')) continue;
      sourceKeys.add(key);
    }
  }

  final zhKeys = <String>{};
  final all = <String>{...zhKeys, ...sourceKeys}.toList()..sort();

  final tables = <String, Map<String, String>>{
    'en': {...settingsEn, ...uiEn, ...syncEn, ...aiEn},
    'zhHant': zhHant,
    'ja': {...ja, ...aiJa},
    'es': {...es, ...aiEs},
    'fr': {...fr, ...aiFr},
    'de': {...de, ...aiDe},
  };

  final report = <String, dynamic>{
    'total': all.length,
    'zhSource': zhKeys.length,
    'sourceStatic': sourceKeys.length,
  };
  for (final entry in tables.entries) {
    final missing = <String>[];
    final sameAsSource = <String>[];
    for (final key in all) {
      final value = entry.value[key];
      if (value == null || value.trim().isEmpty) {
        missing.add(key);
      } else if (value == key && entry.key != 'zhHant') {
        sameAsSource.add(key);
      }
    }
    report[entry.key] = {'missing': missing, 'sameAsSource': sameAsSource};
    stdout.writeln('${entry.key}: 缺 ${missing.length} / ${all.length}'
        '${sameAsSource.isEmpty ? '' : '，与原文相同 ${sameAsSource.length}'}');
  }

  File('tool/i18n_gap.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(report),
  );

  // 缺失清单 + 英文参考译文，方便照着译文补其它语言。
  final en = tables['en']!;
  final sb = StringBuffer();
  for (final key in all) {
    if (tables['ja']!.containsKey(key)) continue;
    sb.writeln('$key\t${en[key] ?? ''}');
  }
  File('tool/i18n_missing.txt').writeAsStringSync(sb.toString());

  // 全量对照表：便于查某个界面词条在各语言里的实际写法。
  final lookup = <String, dynamic>{};
  for (final entry in tables.entries) {
    if (entry.key == 'zhHant') continue;
    final map = <String, String>{};
    for (final key in entry.value.keys) {
      final value = entry.value[key];
      if (value != null && value.trim().isNotEmpty) map[key] = value;
    }
    lookup[entry.key] = map;
  }
  File('tool/i18n_lookup.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(lookup),
  );

  stdout.writeln('key 总数：${all.length}；明细写入 tool/i18n_gap.json 与 tool/i18n_missing.txt');
}

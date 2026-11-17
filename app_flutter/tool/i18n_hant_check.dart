// 一次性检查：AI 这批新词条里的字，繁体转换表（hantChars / hantPhrases）收没收全。
//
// 用法：dart run tool/i18n_hant_check.dart
//
// 判据：
//  1. 词条里每个汉字，要么在 hantChars 里有对应写法（会被转换），
//     要么本来简繁同形（不在表里也没关系）。
//  2. 同一个词里既有会转的字、又混进没转的字，就是「简繁混排」——
//     比如「确认」转成「確認」，但「设置」没转成「設置」。
import 'dart:io';

import 'package:remindsync/l10n/ai_i18n.dart';
import 'package:remindsync/l10n/languages.dart';

final RegExp _cjk = RegExp(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]');

void main() {
  final all = <String, String>{...aiEn};
  final missing = <String, String>{};
  final mixed = <String>[];

  for (final key in all.keys) {
    final hant = toHant(key);
    final unmapped = <String>[];
    for (final ch in key.split('')) {
      if (!_cjk.hasMatch(ch)) continue;
      if (hantChars.containsKey(ch)) continue;
      // 表里没有：要么简繁同形，要么是表漏了的字。
      unmapped.add(ch);
    }
    if (unmapped.isEmpty) continue;
    // 整条都没转（说明这些字简繁同形），或者只转了一半（混排）。
    if (hant == key) {
      for (final ch in unmapped) {
        missing[ch] = hantChars[ch] ?? '（未收录）';
      }
    } else {
      mixed.add('$key → $hant  未收录的字：${unmapped.join('')}');
    }
  }

  stdout.writeln('词条总数：${all.length}');
  stdout.writeln('简繁同形、未收录的字（不用补）：${missing.keys.join(' ')}');
  stdout.writeln('');
  if (mixed.isEmpty) {
    stdout.writeln('没有简繁混排。');
  } else {
    stdout.writeln('可能混排的词条（${mixed.length} 条）：');
    for (final m in mixed) {
      stdout.writeln('  $m');
    }
  }
}

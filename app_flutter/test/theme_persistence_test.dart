import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/ui/theme.dart';

/// 主题在「设置页的标签 / 本地存的字符串 / ThemeMode」三者之间来回换算。
/// 这三条换算错一条，用户就会看到「选了深色，重开回到跟随系统」。
void main() {
  test('标签 → 模式', () {
    expect(themeModeFromLabel('深色'), ThemeMode.dark);
    expect(themeModeFromLabel('浅色'), ThemeMode.light);
    expect(themeModeFromLabel('跟随系统'), ThemeMode.system);
  });

  test('模式 → 存储值 → 模式：三种都能原样往返', () {
    for (final mode in ThemeMode.values) {
      final stored = prefsValueForMode(mode);
      expect(themeModeFromPrefs(stored), mode, reason: '$mode 往返丢了');
    }
  });

  test('存储值缺失或损坏时落到跟随系统', () {
    expect(themeModeFromPrefs(null), ThemeMode.system);
    expect(themeModeFromPrefs(''), ThemeMode.system);
    expect(themeModeFromPrefs('乱码'), ThemeMode.system);
  });

  test('圆角默认 16，且能被设置改动', () {
    // 全新安装的默认圆角是 16（需求：圆角默认 16）。
    expect(AppRadius.base, 16);
    final before = AppRadius.card;
    AppRadius.base = 8;
    expect(AppRadius.card, isNot(before));
    AppRadius.base = 16;
  });
}

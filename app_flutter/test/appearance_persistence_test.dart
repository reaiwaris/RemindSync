/// 外观设置必须真的存住：底部栏圆角、玻璃模糊这些「调完就回默认」最让人烦。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/preferences.dart';

void main() {
  test('悬浮栏圆角写完能读回（模拟重启）', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.setFloatingBarRadius(26);
    expect(memory['floating_bar_radius'], '26');

    // 模拟重启：清掉内存值，再从存储读。
    AppPrefs.floatingBarRadius = 24;
    await AppPrefs.load();
    expect(AppPrefs.floatingBarRadius, 26);
  });

  test('越界的圆角会被夹到 8–28', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.setFloatingBarRadius(99);
    expect(AppPrefs.floatingBarRadius, 28);
    await AppPrefs.setFloatingBarRadius(1);
    expect(AppPrefs.floatingBarRadius, 8);
  });

  test('启动时读回悬浮栏圆角（不是只读开关）', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.setFloatingBarRadius(26);
    expect(memory['floating_bar_radius'], '26');

    // 模拟重启：内存值回到默认，走 main 同样的启动读取路径。
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
    await AppPrefs.loadFloatingBarRadius();
    expect(AppPrefs.floatingBarRadius, 26,
        reason: '重启后不能回到 24：用户调过的圆角要留下');
  });
}

/// 激活信息必须真的存下来：用户「激活成功、杀掉应用又变未激活」是最伤的失败。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';

void main() {
  test('激活后能从存储里读回来（模拟重启）', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    final file = File('../out/self-codes.txt');
    if (!file.existsSync()) return; // CI / 别人 clone：跳过
    final code = file
        .readAsLinesSync()
        .firstWhere((line) => line.startsWith('RSYNC1.'), orElse: () => '');
    if (code.isEmpty) return;

    final store = LicenseStore.instance;
    await store.activate(code);
    expect(store.activated, isTrue);
    expect(memory['license_code'], isNotNull);

    // 模拟「杀掉应用再打开」：只能靠存储恢复。
    await store.load();
    expect(store.activated, isTrue, reason: '重启后应该仍然是已激活');
    expect(store.info!.licenseId.length, greaterThan(8));
  });
}

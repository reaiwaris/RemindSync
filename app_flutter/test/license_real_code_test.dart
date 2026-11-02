import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/license.dart';

/// 用仓库里真实生成的激活码验一遍：确认「发码工具」和「客户端公钥」是一对。
void main() {
  test('真实激活码能用内置公钥验过', () async {
    final file = File('../out/self-codes.txt');
    if (!file.existsSync()) {
      // 没有码的环境跳过（CI / 别人 clone）。
      return;
    }
    final code = file
        .readAsLinesSync()
        .firstWhere((line) => line.startsWith('RSYNC1.'), orElse: () => '');
    expect(code.isNotEmpty, isTrue);

    final info = await verifyLicense(code);
    expect(info.licenseId.length, greaterThan(8));
    expect(info.maxDevices, 10);
  });
}

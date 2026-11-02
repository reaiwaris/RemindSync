import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 启动这一步的规矩：界面必须能自己出来。
///
/// 这一组测试守的是一个真实踩过的坑：应用卡在系统启动图上（Android 12 之后
/// 就是那个放大的应用图标），进不去页面。原因是启动代码在第一帧之前就
/// `await` 了要用户操作的系统弹窗——申请通知权限会弹对话框，申请精确闹钟会
/// 跳设置页——用户不点，那个 await 就不回来，界面永远出不来。
///
/// 现在的规矩是：界面先出来（[BootScreen]），要等的事情在屏幕上写清楚，
/// 卡住了看得见、还能重试。
void main() {
  String read(String path) => File(path).readAsStringSync();

  test('the app paints its own screen before it waits for anything', () {
    final main = read('lib/main.dart');
    // 界面先出来：runApp 之前不能有任何 await。
    final runAppAt = main.indexOf('runApp(');
    expect(runAppAt, greaterThan(0), reason: 'main.dart 仍然会跑起应用');
    final before = main.substring(0, runAppAt);
    expect(
      before.contains('await '),
      isFalse,
      reason: 'runApp 之前不该有 await：'
          '那会让系统启动图一直挂着，看起来就是应用打不开',
    );
    expect(main.contains('BootScreen'), isTrue,
        reason: '启动要先摆出自己的一屏，而不是干等');
  });

  test('the app does not ask for permissions before the first frame', () {
    for (final path in ['lib/main.dart', 'lib/ui/boot_screen.dart']) {
      final source = read(path);
      for (final forbidden in <String>[
        'requestNotifications',
        'requestNotificationPermission',
        'requestPermissions',
        'requestExactAlarms',
        'requestFullScreenIntent',
      ]) {
        expect(
          source.contains(forbidden),
          isFalse,
          reason: '$path 里不该出现 $forbidden：'
              '它会弹系统对话框，用户不点的话应用就一直停在启动图上',
        );
      }
    }
  });

  test('the app starts even when the database cannot be opened', () {
    final boot = read('lib/ui/boot_screen.dart');
    // 打开数据库必须有退路：文件坏了、没权限，都要还能把界面打开。
    expect(boot.contains('openInMemory'), isTrue,
        reason: '数据库打不开时应该退到内存库，而不是让启动卡住');
  });

  test('the app waits for nothing that can hang forever', () {
    final boot = read('lib/ui/boot_screen.dart');
    // 启动里的每一步都要有上限：插件的通道、系统的对话框，都可能不回来。
    expect(boot.contains('.timeout('), isTrue,
        reason: '启动里的等待要有超时，免得界面出不来');
  });
}

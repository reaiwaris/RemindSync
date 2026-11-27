/// 交付版本不预置示例任务；「清空本机任务」之后界面要真的空掉。
///
/// 两条都是「源码级」的断言：这两处逻辑分别埋在 `main.dart`（启动时的首屏
/// 占位）和 `home_shell.dart`（清空之后要不要用空结果盖掉界面）里，都不是
/// 能单独拎出来跑的东西——但两处都出过一次用户看得见的错：
///
///  * 首屏塞过一份**只在内存里**的示例任务（`model/task.dart` 的
///    `demoTasks`）：它从来没进过库，于是点「清空本机任务」时库里查出来是空的、
///    界面却还留着内存里那一份，用户看着像根本没清；
///  * 清空之后用的是普通的 `_reload`：库空的时候它会留着当前列表不动
///    （怕把界面误清空），于是点了清空、任务还在屏幕上。
///
/// 这两条断言守住的就是这两处。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('交付版本不预置示例任务', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(
      main.contains('demoTasks'),
      isFalse,
      reason: '示例任务只该留在 model 里给测试和预览用，不能进首屏——'
          '它不进库，「清空本机任务」就清不掉它。',
    );
  });

  test('清空本机任务之后，用空结果盖掉界面', () {
    final shell = File('lib/ui/home_shell.dart').readAsStringSync();
    final start = shell.indexOf('onClearTasks:');
    expect(start, greaterThan(-1), reason: '设置页的清空入口不见了。');
    final region = shell.substring(start, start + 1500);
    expect(
      region.contains('_reload(authoritative: true)'),
      isTrue,
      reason: '清空之后必须用 authoritative 重载：普通的 _reload 遇到空库会'
          '留着界面上的列表不清，用户点了像没生效。',
    );
  });
}

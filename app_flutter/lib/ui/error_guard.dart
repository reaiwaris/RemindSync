import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'theme.dart';

/// release 模式下把 Flutter 的错误框换成一张空卡片，并把异常记下来。
///
/// ## 为什么要有这个兜底
///
/// Flutter 默认的错误框（`RenderErrorBox`）在 release 模式下是一块 **100000dp
/// 高**的灰块：它的 `computeDryLayout` 是 `constraints.constrain(Size(100000,
/// 100000))`，而滚动列表里的子项高度是**无界**的——于是它就取那个上界。
///
/// 后果是：**任何一个子 widget build 抛了异常，整块列表区都会被这块灰撑爆**。
/// 用户看到的是「页面下面一大块灰色」，既不知道出了什么事，别的内容也全被
/// 推到了屏幕外。
///
/// 换成有上限的空卡片（最多 96dp）之后，即使出了问题，也只是「一张卡没画出
/// 来」，页面其余部分照常用。
///
/// debug 模式下不换：Flutter 默认的错误框是黄黑条纹，一眼能看出哪块坏了，
/// 开发时比什么都好用。
///
/// ## 顺便把异常记下来
///
/// release 模式下 Flutter 只把异常打印到控制台，用户那边根本看不到，
/// 也不可能截给他。这里写进应用私有目录的 `error.log`：用户再遇到「又出
/// 灰块了」，把这个文件发出来就能直接定位。
///
/// **同步的**：启动时直接调，不能 `await`——那会把首帧往后推，用户看到的就是
/// 一段白屏（`startup_test.dart` 守着这条）。
void installErrorGuard() {
  if (!kDebugMode) {
    ErrorWidget.builder = (details) => const BrokenCard();
  }
  FlutterError.onError = (details) {
    // 仍然交给默认处理（打印到控制台），再额外写一份到文件。
    FlutterError.presentError(details);
    unawaited(
      ErrorLog.record(details.exceptionAsString(), details.stack),
    );
  };
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(ErrorLog.record(error, stack));
    // 返回 true = 「我们自己处理了」，别再让框架把它当未捕获异常。
    return true;
  };
}

/// 应用私有目录下的错误日志。
class ErrorLog {
  ErrorLog._();

  static const String fileName = 'error.log';

  /// 最多留这么多字，超了从最老的开始丢。
  static const int _maxChars = 64 * 1024;

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$fileName');
  }

  /// 记一条。写不进去就算了——记日志本身失败不能把 App 再弄崩一次。
  static Future<void> record(Object error, StackTrace? stack) async {
    try {
      final file = await _file();
      final old = await file.exists() ? await file.readAsString() : '';
      final entry = '[${DateTime.now().toIso8601String()}]\n'
          '$error\n'
          '$stack\n\n';
      var text = old + entry;
      if (text.length > _maxChars) {
        text = text.substring(text.length - _maxChars);
      }
      await file.writeAsString(text, flush: true);
    } on Object {
      // 记不上就算了。
    }
  }

  /// 读回日志（给「导出/查看」用）。
  static Future<String> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return '';
      return await file.readAsString();
    } on Object {
      return '';
    }
  }
}

/// 兜底用的空卡片：看起来像一张还没填内容的卡，不是一块灰。
class BrokenCard extends StatelessWidget {
  const BrokenCard({super.key});

  /// 高度上限。超过它就把整页撑爆了——Flutter 默认的错误框就是栽在这里。
  static const double maxHeight = 96;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      // **上限必须有**：没有它，在无界高度里这个盒子会涨到 100000dp，
      // 正好把 Flutter 默认错误框的毛病继承下来。
      constraints: const BoxConstraints(maxHeight: maxHeight),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.card,
          border: Border.all(color: AppColors.surfaceBorder),
        ),
      ),
    );
  }
}

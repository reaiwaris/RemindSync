import 'dart:io';

import 'package:path_provider/path_provider.dart';

const String errorLogFileName = 'error.log';

Future<File> _file() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/$errorLogFileName');
}

/// 读回日志。
Future<String> readErrorLog() async {
  try {
    final file = await _file();
    if (!await file.exists()) return '';
    return await file.readAsString();
  } on Object {
    return '';
  }
}

/// 覆盖写入日志。
Future<void> writeErrorLog(String text) async {
  final file = await _file();
  await file.writeAsString(text, flush: true);
}

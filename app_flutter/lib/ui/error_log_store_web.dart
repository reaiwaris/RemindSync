/// Web：没有应用私有目录，错误日志只留在这一个页面会话的内存里。
String _log = '';

/// 读回日志。
Future<String> readErrorLog() async => _log;

/// 覆盖写入日志。
Future<void> writeErrorLog(String text) async {
  _log = text;
}

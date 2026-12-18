import 'error_log_store_io.dart'
    if (dart.library.js_interop) 'error_log_store_web.dart' as impl;

/// 读回已记录的日志；没有时返回空串。
Future<String> readErrorLog() => impl.readErrorLog();

/// 覆盖写入日志。
Future<void> writeErrorLog(String text) => impl.writeErrorLog(text);

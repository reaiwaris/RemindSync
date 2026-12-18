import 'apk_file_base.dart';

/// Web：浏览器里没有可写的应用目录，应用内更新也整体不出现。
///
/// 这里只负责让代码在 Web 上可编译；真的被调用时按「写盘失败」处理。
Future<ApkFileWriter> openApkFileWriter(String path) async {
  throw const ApkStorageFailure('web has no writable app directory');
}

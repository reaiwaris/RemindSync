/// APK 下载落盘的平台抽象。
///
/// 手机 / 桌面写本地文件；Web 上没有可写目录（这个功能在 Web 上也整体隐藏），
/// 直接抛 [ApkStorageFailure] 让下载流程按「写盘失败」收口。
library;

/// 写盘的流式写入器。
abstract class ApkFileWriter {
  void add(List<int> chunk);

  Future<void> close();

  Future<void> delete();
}

/// 写盘失败（没有空间 / 没有权限 / 平台不支持）。
class ApkStorageFailure implements Exception {
  const ApkStorageFailure(this.message);

  final String message;

  @override
  String toString() => 'ApkStorageFailure: $message';
}

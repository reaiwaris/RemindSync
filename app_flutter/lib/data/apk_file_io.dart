import 'dart:io';

import 'apk_file_base.dart';

/// 非 Web：原来的 `File.openWrite()`，错误统一收口成 [ApkStorageFailure]。
Future<ApkFileWriter> openApkFileWriter(String path) async {
  try {
    final file = File(path);
    await file.parent.create(recursive: true);
    final sink = file.openWrite();
    return _IoApkFileWriter(file, sink);
  } on Object catch (error) {
    throw ApkStorageFailure('$error');
  }
}

class _IoApkFileWriter implements ApkFileWriter {
  _IoApkFileWriter(this._file, this._sink);

  final File _file;
  final IOSink _sink;

  @override
  void add(List<int> chunk) {
    _sink.add(chunk);
  }

  @override
  Future<void> close() async {
    try {
      await _sink.close();
    } on Object catch (error) {
      throw ApkStorageFailure('$error');
    }
  }

  @override
  Future<void> delete() async {
    try {
      if (await _file.exists()) await _file.delete();
    } on Object {
      // 删不掉就留给系统清理缓存目录，不能因此让下载流程变成异常。
    }
  }
}

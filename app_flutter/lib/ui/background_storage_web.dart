import 'dart:typed_data';

/// Web：没有应用私有目录，自定义背景整块功能隐藏。
bool get supportsBackgroundStorage => false;

Future<bool> backgroundFileExists(String path) async => false;

Future<Uint8List?> backgroundReadBytes(String path) async => null;

Future<String> backgroundSaveImage(Uint8List bytes) async {
  throw UnsupportedError('web has no writable app directory');
}

Future<void> backgroundDelete(String path) async {}

Future<void> backgroundEvict(String path) async {}

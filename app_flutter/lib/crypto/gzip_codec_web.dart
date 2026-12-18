import 'dart:typed_data';

import 'package:archive/archive.dart' show GZipDecoder;

/// Web：`dart:io` 用不了，换成 `package:archive` 的纯 Dart GZip 解码。
Uint8List gunzipBytes(List<int> data) {
  try {
    return GZipDecoder().decodeBytes(data);
  } on FormatException {
    rethrow;
  } on Object catch (error) {
    throw FormatException('gunzip failed: $error');
  }
}

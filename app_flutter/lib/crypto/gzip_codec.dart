/// 文件信封里 `flags & 1`（gzip）载荷的解压。
///
/// 原生端用 `dart:io` 的 gzip；Web 上不能 import `dart:io`，改用纯 Dart 的
/// `package:archive`。两边解出来的是同一份 GZip 数据，线格式不变。
library;

import 'dart:typed_data';

import 'gzip_codec_io.dart'
    if (dart.library.js_interop) 'gzip_codec_web.dart' as impl;

/// 解开 GZip 载荷；不是合法 GZip 时抛 [FormatException]。
Uint8List gunzipBytes(List<int> data) => impl.gunzipBytes(data);

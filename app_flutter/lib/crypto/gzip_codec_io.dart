import 'dart:io' show gzip;
import 'dart:typed_data';

/// 手机 / 桌面：沿用 `dart:io` 的 gzip 编解码器。
Uint8List gunzipBytes(List<int> data) => Uint8List.fromList(gzip.decode(data));

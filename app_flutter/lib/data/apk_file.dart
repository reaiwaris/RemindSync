import 'apk_file_base.dart';
import 'apk_file_io.dart' if (dart.library.js_interop) 'apk_file_web.dart' as impl;

export 'apk_file_base.dart';

/// 打开一个用于流式写入 APK 的写入器；目录不存在时会先建好。
Future<ApkFileWriter> openApkFileWriter(String path) =>
    impl.openApkFileWriter(path);

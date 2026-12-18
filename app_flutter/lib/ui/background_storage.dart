import 'dart:typed_data';

import 'background_storage_io.dart'
    if (dart.library.js_interop) 'background_storage_web.dart' as impl;

/// 自定义背景图需要把图片存进应用私有目录；Web 上没有可写目录，整块功能隐藏。
bool get supportsBackgroundStorage => impl.supportsBackgroundStorage;

/// 背景图文件是否还在（系统可能清掉应用私有目录里的旧文件）。
Future<bool> backgroundFileExists(String path) =>
    impl.backgroundFileExists(path);

/// 读出背景图字节；文件不存在时返回 null。
Future<Uint8List?> backgroundReadBytes(String path) =>
    impl.backgroundReadBytes(path);

/// 把新选的照片保存成一个新文件，返回它的路径。
///
/// 每次换图都写一个新文件名：`Image.file` 按路径缓存，路径不变就会一直显示
/// 上一张。
Future<String> backgroundSaveImage(Uint8List bytes) =>
    impl.backgroundSaveImage(bytes);

/// 删掉一张不再使用的背景图。
Future<void> backgroundDelete(String path) => impl.backgroundDelete(path);

/// 把旧路径从图片缓存里清掉。
Future<void> backgroundEvict(String path) => impl.backgroundEvict(path);

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// 把图片存到手机上的原生桥。
///
/// 许可证卡片上带着购买二维码，用户看清了想存下来：Android 10 以后存进系统
/// 相册，更早的版本存到应用目录并拉起系统的看图程序。这件事只能原生做——
/// Dart 侧没有写公共目录的权限。
class MediaBridge {
  const MediaBridge();

  /// 与 Kotlin 侧 `MediaSaver.CHANNEL` 逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/media');

  /// 存一张 Flutter 资产里的图片。
  ///
  /// [assetPath] 相对于 `assets/` 的路径，例如
  /// `assets/images/license-card-trial.png`。
  ///
  /// 返回值：
  ///  * `saved`：已经进系统相册；
  ///  * `opened`：存到应用目录并拉起了看图程序，用户从那儿另存；
  ///  * `failed`：没存成；
  ///  * `unavailable`：这台机器上没有这条通道（测试 / 桌面）。
  Future<String> saveAssetImage(
    String assetPath, {
    String displayName = 'RemindSync-image.png',
  }) async {
    // 浏览器不能写系统相册；下载图片的入口在 Web 上隐藏。
    if (kIsWeb) return 'unavailable';
    try {
      final result = await channel.invokeMethod<String>(
        'saveImage',
        <String, String>{
          'assetPath': assetPath,
          'displayName': displayName,
        },
      );
      return result ?? 'failed';
    } on MissingPluginException {
      // 桌面上没有这条通道：不是错误，只是存不了。
      return 'unavailable';
    } on PlatformException {
      return 'failed';
    }
  }

  /// 存一张**现成的位图**（PNG 字节）。
  ///
  /// 许可证卡片是用代码画出来的，磁盘上没有对应的图片文件；用户点「下载图片」
  /// 时先把卡片渲染成位图，再走这条路存进相册。
  ///
  /// 返回值的语义和 [saveAssetImage] 一样。
  Future<String> saveImageBytes(
    Uint8List bytes, {
    String displayName = 'RemindSync-image.png',
  }) async {
    if (kIsWeb) return 'unavailable';
    try {
      final result = await channel.invokeMethod<String>(
        'saveBytes',
        <String, Object>{
          'bytes': bytes,
          'displayName': displayName,
        },
      );
      return result ?? 'failed';
    } on MissingPluginException {
      return 'unavailable';
    } on PlatformException {
      return 'failed';
    }
  }
}

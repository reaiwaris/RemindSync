import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 用系统浏览器打开外部链接。
///
/// 项目里没有 `url_launcher`，所以走一条自己的 MethodChannel：原生侧用
/// `Intent.ACTION_VIEW` 拉起默认浏览器。只接受 http/https——别让一个接口
/// 返回值把用户带进 `intent://`、`file://` 之类的地址。
class UrlOpener {
  UrlOpener._();

  /// 与 Kotlin 侧 `MainActivity` 里的 channel 名逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/url');

  /// 打开成功返回 true；没有浏览器、插件缺失或地址不合法都返回 false，
  /// 调用方负责给一句 toast 兜底。
  static Future<bool> openExternal(String url) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return false;
    }
    try {
      return await channel.invokeMethod<bool>('open', trimmed) ?? false;
    } on MissingPluginException {
      // 测试 / 桌面环境没有原生侧：当作「没打开」，不抛异常。
      return false;
    } on PlatformException catch (error) {
      debugPrint('open external url failed: $error');
      return false;
    }
  }
}

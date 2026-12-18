import 'package:web/web.dart' as web;

/// Web：在新标签页里打开；被弹窗拦截或打不开时返回 false。
bool openInBrowser(String url) {
  try {
    return web.window.open(url, '_blank') != null;
  } catch (_) {
    return false;
  }
}

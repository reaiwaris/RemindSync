/// 背景图的绘制入口：手机 / 桌面用 `Image.file`，Web 上功能已隐藏、不画图。
library;

export 'background_image_io.dart'
    if (dart.library.js_interop) 'background_image_web.dart';

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/app_theme_style.dart';
import '../data/appearance_sync.dart';
import '../data/license.dart';
import '../data/platform_caps.dart';
import '../data/preferences.dart';
import '../l10n/app_locale.dart';
import 'background_image.dart';
import 'background_storage.dart';
import 'theme.dart';

/// 自定义背景：用户从相册选一张图，自己缩放/挪位置，整个应用垫在它上面。
///
/// 图片拷贝到应用私有目录（`background.jpg`），位置与模糊强度存在 meta 表里。
/// 用一个全局 notifier 驱动重建：切换背景不需要重启应用。
class AppBackground extends ChangeNotifier {
  AppBackground._();

  static final AppBackground instance = AppBackground._();

  static const _pathKey = 'background_path';
  static const _transformKey = 'background_transform';
  static const _blurKey = 'background_blur';
  static const _cardOpacityKey = 'glass_card_alpha';
  static const _largeOpacityKey = 'glass_large_alpha';

  /// 图片文件的绝对路径；为空表示没有自定义背景。
  ///
  /// 这是**存储值**：试用到期也不会删，激活后原样回来。界面读
  /// [effectivePath] / [effectiveEnabled]。
  String? _path;
  String? get path => _path;
  bool get enabled => (_path ?? '').isNotEmpty;

  /// 背景自定义现在能不能用（和外观自定义同一道闸门）。
  bool get customizationAllowed =>
      LicenseStore.instance.policy.appearanceAllowed;

  /// 界面实际该不该画背景图。
  ///
  /// 试用到期后一律 false，但 [_path] 与缩放/模糊/透明度都保留着，激活后
  /// 自动恢复——用户不用重新选图。
  bool get effectiveEnabled => customizationAllowed && enabled;

  /// 界面实际该读哪张图；降级时为 null。
  String? get effectivePath => effectiveEnabled ? _path : null;

  /// 缩放与位移（相对屏幕宽高的比例），跟着屏幕尺寸走。
  double _scale = 1;
  Offset _offset = Offset.zero;
  double get scale => _scale;
  Offset get offset => _offset;

  /// 背景的模糊量（0–24，默认 8）：用户自己调。
  double _blur = 8;
  double get blur => _blur;

  /// 生效值：降级后回到默认模糊 8，存储的 [_blur] 不变。
  double get effectiveBlur => customizationAllowed ? _blur : 8;

  /// 卡片/弹窗那层的模糊：跟背景同步，单独开一个入口会让人困惑。
  double get cardBlur => _blur;

  /// 卡片/弹窗的不透明度：0.80 = 只有 20% 背景透出来（默认），
  /// 0.10 = 几乎全透。这才是用户嘴里「毛玻璃强弱」的那个旋钮。
  double _cardOpacity = 0.80;
  double get cardOpacity => _cardOpacity;

  /// 生效值：降级后回到默认 0.80。
  double get effectiveCardOpacity => customizationAllowed ? _cardOpacity : 0.80;

  /// 大卡片（弹窗、底部栏、快速添加）的不透明度，0.50–0.90。
  double _largeOpacity = 0.80;
  double get largeOpacity => _largeOpacity;

  /// 生效值：降级后回到默认 0.80。
  double get effectiveLargeOpacity =>
      customizationAllowed ? _largeOpacity : 0.80;

  /// 背景图的平均亮度（0 暗 – 1 亮）。用来决定压暗多少：
  /// 亮图压得多一点，暗图少一点，文字在任何照片上都读得清。
  double _imageLuminance = 0.5;
  double get imageLuminance => _imageLuminance;

  Future<void> load() async {
    // 网页版没有可写的应用目录：不读本地路径，也不把旧值当背景。
    if (!PlatformCaps.supportsCustomBackground || !supportsBackgroundStorage) {
      _path = null;
      notifyListeners();
      return;
    }
    try {
      _path = await PrefsBackend.read(_pathKey);
      if (!enabled) {
        notifyListeners();
        return;
      }
      if (!await backgroundFileExists(_path!)) {
        // 文件被系统清掉了：当作没有背景，不留半张黑图。
        _path = null;
        await PrefsBackend.write(_pathKey, '');
        notifyListeners();
        return;
      }
      final raw = await PrefsBackend.read(_transformKey);
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw) as Map<String, Object?>;
        _scale = (data['s'] as num?)?.toDouble() ?? 1;
        _offset = Offset(
          (data['x'] as num?)?.toDouble() ?? 0,
          (data['y'] as num?)?.toDouble() ?? 0,
        );
      }
      final blurRaw = await PrefsBackend.read(_blurKey);
      _blur = (double.tryParse(blurRaw ?? '') ?? _blur).clamp(0.0, 24.0);
      AppBackgroundSync.blur = _blur;
      await _measureLuminance();
      final alphaRaw = await PrefsBackend.read(_cardOpacityKey);
      AppBackgroundSync.cardAlpha = _cardOpacity;
      _cardOpacity =
          (double.tryParse(alphaRaw ?? '') ?? _cardOpacity).clamp(0.10, 0.80);
    } on Object {
      // 读不到就当没有背景。
    }
    notifyListeners();
  }

  /// 把图片缩成 1×1 读一个像素，就知道整体亮不亮——比逐像素扫快得多。
  Future<void> _measureLuminance() async {
    final bytes = await backgroundReadBytes(_path ?? '');
    if (bytes == null) return;
    try {
      final codec = await ui.instantiateImageCodec(bytes,
          targetWidth: 1, targetHeight: 1);
      final frame = await codec.getNextFrame();
      final data =
          await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return;
      final r = data.getUint8(0) / 255;
      final g = data.getUint8(1) / 255;
      final b = data.getUint8(2) / 255;
      _imageLuminance = (0.2126 * r + 0.7152 * g + 0.0722 * b).clamp(0.0, 1.0);
      frame.image.dispose();
    } on Object {
      // 算不出来就用默认值，不影响显示。
    }
  }

  /// 从相册选一张，拷贝进应用目录并立刻生效。
  Future<bool> pickFromGallery() async {
    // Web 上背景功能整体隐藏；这里再兜一道，避免任何调用路径去碰文件系统。
    if (!PlatformCaps.supportsCustomBackground || !supportsBackgroundStorage) {
      return false;
    }
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      // 4K 以内足够铺满手机屏，再大只是白占内存。
      maxWidth: 2160,
      maxHeight: 2160,
      imageQuality: 88,
    );
    if (picked == null) return false;
    // 每次换图都写一个新文件名：`Image.file` 按路径缓存，路径不变就会一直
    // 显示上一张（用户「换了一张还是旧图」就是这个原因）。
    final target = await backgroundSaveImage(await picked.readAsBytes());
    final previous = _path;
    _path = target;
    await _measureLuminance();
    if (previous != null && previous.isNotEmpty) {
      await backgroundEvict(previous);
      await backgroundDelete(previous);
    }
    _scale = 1;
    _offset = Offset.zero;
    await PrefsBackend.write(_pathKey, target);
    await _saveTransform();
    notifyListeners();
    return true;
  }

  Future<void> setTransform(
      {required double scale, required Offset offset}) async {
    _scale = scale.clamp(1.0, 4.0);
    _offset = offset;
    await _saveTransform();
    notifyListeners();
  }

  /// 背景模糊：0 = 清晰照片，24 = 重度毛玻璃。
  Future<void> setBlur(double value) async {
    _blur = value.clamp(0.0, 24.0);
    AppBackgroundSync.blur = _blur;
    await PrefsBackend.write(_blurKey, _blur.toStringAsFixed(1));
    notifyListeners();
  }

  /// 小卡片不透明度：0.30–0.90（低于 30% 任务卡的文字会糊在照片上）。
  Future<void> setCardOpacity(double value) async {
    _cardOpacity = value.clamp(0.20, 0.90);
    AppColors.glassCardAlpha = _cardOpacity;
    AppBackgroundSync.cardAlpha = _cardOpacity;
    await PrefsBackend.write(_cardOpacityKey, _cardOpacity.toStringAsFixed(2));
    notifyListeners();
  }

  /// 大卡片不透明度：0.50–0.90（低于 0.5 会看不清文字，所以压住下限）。
  Future<void> setLargeOpacity(double value) async {
    _largeOpacity = value.clamp(0.50, 0.90);
    AppColors.glassLargeAlpha = _largeOpacity;
    AppBackgroundSync.largeAlpha = _largeOpacity;
    await PrefsBackend.write(
        _largeOpacityKey, _largeOpacity.toStringAsFixed(2));
    notifyListeners();
  }

  /// 授权变化后让背景层重画：生效值可能从「用户那张」变成「默认没有背景」。
  void refresh() => notifyListeners();

  Future<void> clear() async {
    _path = null;
    _scale = 1;
    _offset = Offset.zero;
    await PrefsBackend.write(_pathKey, '');
    notifyListeners();
  }

  Future<void> _saveTransform() async {
    await PrefsBackend.write(
      _transformKey,
      jsonEncode({'s': _scale, 'x': _offset.dx, 'y': _offset.dy}),
    );
  }
}

/// 铺满整屏的背景层：图片 + 模糊 + 压暗。
///
/// 放在 `Scaffold` 的 body 下面（Stack 底层），页面本身保留半透明底色，
/// 像素主题的底层点阵/棋盘纹：只画在页面空白处，卡片和文字盖在上面。
class _PixelPatternPainter extends CustomPainter {
  const _PixelPatternPainter({required this.dark});

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = (dark ? Colors.white : Colors.black).withValues(alpha: 0.07);
    final paint = Paint()..color = ink;
    const cell = 16.0;
    for (double y = 0; y < size.height; y += cell) {
      for (double x = 0; x < size.width; x += cell) {
        if (((x / cell).round() + (y / cell).round()).isEven) {
          canvas.drawRect(Rect.fromLTWH(x, y, 2, 2), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelPatternPainter oldDelegate) =>
      oldDelegate.dark != dark;
}

/// 这样卡片能透出背景，读起来又不会花。
class BackgroundLayer extends StatelessWidget {
  const BackgroundLayer({super.key, this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppBackground.instance,
      builder: (context, _) {
        final bg = AppBackground.instance;
        // 只读生效值：试用到期后即使本地还存着照片，也按「没有背景」渲染。
        final enabled = bg.effectiveEnabled;
        AppColors.glassEnabled = enabled;
        AppColors.glassCardAlpha = bg.effectiveCardOpacity;
        AppColors.glassLargeAlpha = bg.effectiveLargeOpacity;
        if (!enabled) {
          AppColors.glassCardAlpha = 0.80;
          AppColors.glassLargeAlpha = 0.80;
          if (AppColors.themeStyle == AppThemeStyle.pixel) {
            return ColoredBox(
              color: AppColors.page,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(
                    child: CustomPaint(
                      painter: _PixelPatternPainter(dark: AppColors.isDark),
                    ),
                  ),
                  if (child != null) child!,
                ],
              ),
            );
          }
          return ColoredBox(color: AppColors.page, child: child);
        }
        final size = MediaQuery.sizeOf(context);
        return Stack(
          fit: StackFit.expand,
          children: [
            // 先铺一层不透明的页面色，再画照片。
            //
            // 照片是异步解码的：解码完成之前 `Image.file` 那一帧什么都不画，
            // 底下就是安卓窗口自己的底色（通常是白）。壁纸开着却先闪一下白，
            // 靠的就是这一层挡住的——第一帧已经是「有色」的，不是空的。
            ColoredBox(color: AppColors.page),
            // 底图：按用户设置缩放/位移，铺满整屏。
            // 图片只解码一次（cacheWidth 按屏宽），切页面时不再重新加载、
            // 也就不会先白一下再出图。
            RepaintBoundary(
              child: ClipRect(
                child: Transform.scale(
                  scale: bg.scale,
                  child: Transform.translate(
                    offset: bg.offset,
                    child: backgroundImage(
                      bg.effectivePath!,
                      fit: BoxFit.cover,
                      width: size.width,
                      height: size.height,
                      cacheWidth:
                          (size.width * MediaQuery.devicePixelRatioOf(context))
                              .round(),
                      gaplessPlayback: true,
                      errorBuilder: (context, _, __) =>
                          ColoredBox(color: AppColors.page),
                    ),
                  ),
                ),
              ),
            ),
            // 模糊用 BackdropFilter 叠在图上，而不是去糊图片本身：
            // ImageFiltered + decal 会在边缘留一条暗边（就是那条「阴影」）。
            if (bg.effectiveBlur > 0)
              BackdropFilter(
                filter: ui.ImageFilter.blur(
                  sigmaX: bg.effectiveBlur,
                  sigmaY: bg.effectiveBlur,
                  tileMode: TileMode.clamp,
                ),
                child: const ColoredBox(color: Color(0x01000000)),
              ),
            // 垫一层，强度跟着图片亮度走。
            //
            // 浅色主题用**白纱**、深色主题用黑纱：浅色主题的字是黑的，
            // 在黑照片上直接看会糊；压一层白把照片提亮，黑字才站得住。
            // 两种主题用同一个公式：0.30 + 0.32 × 亮度。
            // 之前浅色用了 0.52 起，白纱太重，整屏发白、看不到照片。
            ColoredBox(
              color:
                  (AppColors.isDark ? Colors.black : Colors.white).withValues(
                alpha: AppColors.isDark
                    ? (0.30 + 0.32 * bg.imageLuminance).clamp(0.30, 0.50)
                    // 浅色再压轻一档：白纱一重整屏就发白，照片完全看不出。
                    : (0.15 + 0.30 * bg.imageLuminance).clamp(0.15, 0.42),
              ),
            ),
            if (child != null) child!,
          ],
        );
      },
    );
  }
}

/// 一块「磨砂玻璃」：圆角裁剪 + 卡片模糊 + 半透明底色。
///
/// 卡片、悬浮底部栏、平板右侧栏都用它——这样它们的通透度完全一致，
/// 用户调「卡片毛玻璃」时三处一起变。
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    required this.radius,
    this.color,
    this.border,
    this.height,
    this.topOnly = false,
    this.showBorder = true,
    this.elevation = 0,
    this.shadowColor,
    this.frost = false,
  });

  final Widget child;
  final double radius;

  /// 覆盖底色（默认用 [AppColors.surfaceRaised]）。
  final Color? color;
  final Border? border;
  final double? height;

  /// true = 只有上方左右圆角，下方是直角（贴着屏幕/键盘的弹层用）。
  final bool topOnly;

  /// 画不画那圈 1dp 描边。
  ///
  /// **贴着屏幕底边的通栏底部栏要关掉**：它宽度拉满、下面又是屏幕边缘，
  /// 描边在上面只会多出一道缝——层次交给「栏比页面浅一档」的底色差。
  ///
  /// 这个开关是**必须的**：以前只能靠传一个空 Border 来表达「不要边」，
  /// 但下面的 side 是拿 `border.top.color` 取颜色的，而 `Border()` 的
  /// `top` 是 [BorderSide.none]——它的颜色是**黑色**，width 又被硬编码成 1，
  /// 于是「不要边」实际画成了一圈黑边。
  final bool showBorder;

  /// 投影高度：弹窗用一点投影，它才是「浮」在页面上的，而不是贴上去的。
  final double elevation;

  /// 投影颜色（默认用 Material 的那一档）。
  final Color? shadowColor;

  /// 「遮布」磨砂：底部栏 / 侧栏背后永远垫一层模糊 + 半透明底，列表滚到栏下
  /// 会被糊掉，而不是和栏里的按钮叠成重影。
  ///
  /// 以前设了背景图就去掉这层遮布，结果卡片透过半透明栏清楚地叠在一起
  /// （用户报的「底部栏重影」）。现在无论有没有背景图，栏都保留磨砂；背景图
  /// 仍然能从栏的半透明底色里透出来，只是被虚化了。
  ///
  /// 这个开关只给底部栏 / 侧栏用；卡片和弹窗的磨砂逻辑不变。
  final bool frost;

  @override
  Widget build(BuildContext context) {
    final bg = AppBackground.instance;
    final baseFill = color ?? AppColors.surfaceRaised;
    // 默认状态下栏底是放在列表上面的「白板」：变成半透明，后面的模糊才看得见。
    // 有背景图时不走这一支（那时底色本来就带透明度）。
    // 底栏的底板至少保留 72% 不透明：即使把背景透明度调到很低，栏里的
    // 图标和文字也不该直接和下方卡片叠成重影。
    final fill = frost
        ? baseFill.withValues(
            alpha: baseFill.a >= 1
                ? 0.72
                : (baseFill.a < 0.72 ? 0.72 : baseFill.a),
          )
        : baseFill;
    final shape = topOnly
        ? BorderRadius.vertical(top: Radius.circular(radius))
        : BorderRadius.circular(radius);

    // 用 Material 而不是 DecoratedBox：ListTile 的点击水波要画在最近的
    // Material 上，套一层带底色的 DecoratedBox 会触发 Flutter 的断言。
    //
    // 描边**不挂在 Material.shape.side 上**：那个只能给一条边，四条边一样，
    // 而通栏底部栏要的是「有边框、只去掉底边」。所以这里用一层前层的
    // [DecoratedBox] 自己画，逐边控制。
    //
    // 默认（调用方没给 border）是四边一条 surfaceBorder 细线：浅色模式下
    // 底栏/卡片和页面底色太接近，只靠填充色分不出边界。
    final Border? stroke = !showBorder
        ? null
        : (border ?? Border.all(color: AppColors.surfaceBorder));

    Widget inner = Material(
      color: fill,
      elevation: elevation,
      shadowColor: shadowColor,
      // 投影本身就会把弹窗和背景分开，底色不能再被「表面色」染一层。
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: shape),
      clipBehavior: Clip.antiAlias,
      child: child,
    );

    if (stroke != null) {
      // DecorationPosition.foreground 画在内容之上；Decoration 不参与命中
      // 测试，不需要额外包 IgnorePointer。
      inner = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(borderRadius: shape, border: stroke),
        child: inner,
      );
    }

    // 什么时候要叠模糊：
    //  * 普通卡片 / 弹窗（frost=false）：只有在自定义背景图生效时才磨砂，
    //    否则本来就是不透明的面，不需要；
    //  * 底部栏 / 侧栏（frost=true）：永远磨砂。去掉它以后，半透明栏会把
    //    后面的清单卡片透出来叠成重影——用户要的是「加遮布」。
    final useBlur = frost ? true : bg.effectiveEnabled;
    if (!useBlur) {
      return SizedBox(
          height: height,
          child: ClipRRect(
            borderRadius: shape,
            child: inner,
          ));
    }

    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(
            // 卡片的磨砂固定 8：它由「不透明度」决定强弱，跟背景模糊无关。
            // 底栏的遮布略重一点（18），滚动的内容在栏后面才会真正化开。
            sigmaX: frost ? 18 : 8,
            sigmaY: frost ? 18 : 8,
            tileMode: TileMode.clamp,
          ),
          child: inner,
        ),
      ),
    );
  }
}

/// 悬浮底部栏底下那道**渐变幕布**：内容滚到底时溶进页面底色，而不是撞在栏上。
///
/// ## 为什么需要它
///
/// 悬浮栏是**浮在内容上面**的（Scaffold 的 `extendBody: true`），列表一路滚到
/// 屏幕最底下，卡片会从胶囊底下穿过去。白卡片和胶囊撞在一起，看上去就是
/// 「重叠」——用户报的就是这个。
///
/// 通栏样式没有这个问题：它自己带一条上边线，栏和列表是分开的两块。
///
/// ## 这里做的是**纯颜色渐变**，不是模糊渐变
///
/// 之前试过用「多层不同 sigma 的 `BackdropFilter` 叠出渐变」（CSS 那套渐变
/// 毛玻璃的翻版）。实测做出来的观感是「下面突然多了一块方形的模糊区」：
///
///  * 模糊的边界永远是硬的。每层各有一条 `ClipRect` 的上沿，多叠几层只是
///    多几条淡横线，叠不出真正的渐变；
///  * Flutter 里也照搬不了 CSS 的 mask 写法：`ShaderMask` 会把子树推进一张
///    新图层，`BackdropFilter` 在里面读到的是那张**空图层**，滤镜等于没做。
///
/// 颜色渐变没有边界问题：alpha 一路变，中间没有接缝，内容是被「洗」进
/// 页面底色里的，而不是被一块模糊区盖住。
///
/// ## 深浅主题各走各的色
///
/// 渐变的目标色是 [AppColors.page]：浅色主题是白、深色主题是近黑。同一张
/// 表，两种主题自动反过来——浅色像一层白纱，深色像一层黑纱。
///
/// ## 曲线的形状
///
/// **一条曲线走到底**：alpha = 1 − (1 − S(t))^k，其中 S 是 smootherstep。
///
///  * S 的两端一阶导都是 0，所以幕布顶端没有起痕（不会多出一条硬边）；
///  * alpha' 的绝对值**只有一个峰**。以前是两段曲线在胶囊上沿那儿拼一下：
///    浓度先升、再降、再升，中间那个谷在屏幕上看得见——用户说「这渐变像是
///    拼接了两三块」。现在没有谷了，整条幕布是一道连续的渐变；
///  * k 由胶囊上沿的位置反解，保证那儿的浓度正好是 [_solidAtAnchor]。
///
/// 为什么还要锚在胶囊上沿：带子会随手势条高度和渐变带长度变，固定曲线
/// 一摊薄，胶囊上沿那儿的浓度就掉下去了——内容透出两成，胶囊的轮廓和
/// 卡片的下缘又糊在一起，用户就说「看不出哪个是栏的边界」。
class BottomScrollEdge extends StatelessWidget {
  const BottomScrollEdge({super.key, required this.barHeight});

  /// 底部栏自己占的高度（栏高 + 上下留白 + 系统 inset）。
  ///
  /// 幕布就盖这么高：再往上是列表的正常区域，不该被吃掉。
  final double barHeight;

  /// 锚点处的浓度：胶囊上沿正好被遮掉这么多。
  ///
  /// 0.85 = 只透出 15% 的内容。剩下的那点留白是故意留的：全遮死的话胶囊
  /// 就是一块贴在白板上的方块，反而不像浮着的东西。
  static const double _solidAtAnchor = 0.85;

  /// 采样点数。24 个点足够把这条曲线铺平，肉眼看不出折线。
  static const int _samples = 24;

  @override
  Widget build(BuildContext context) {
    // 页面底色：浅色主题是白、深色主题是近黑，渐变跟着主题走。
    final ground = AppColors.page;
    const fade = AppMetrics.bottomEdgeFade;
    final band = barHeight + fade;

    // 胶囊上沿在幕布里的相对位置（从顶算）。
    //
    // 胶囊占住屏幕底部往上的 `[bottomGap, bottomGap + height]` 这一段；
    // 幕布比它高出来的那截（渐变带 + 系统 inset）才是渐变要走的行程。
    const capsuleTop =
        AppMetrics.floatingBarBottomGap + AppMetrics.floatingBarHeight;
    final anchor = ((band - capsuleTop) / band).clamp(0.08, 0.92).toDouble();

    final stops = <double>[];
    final alphas = <double>[];
    for (var i = 0; i < _samples; i++) {
      final t = i / (_samples - 1);
      stops.add(t);
      alphas.add(_veilAlpha(t, anchor));
    }

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: band,
      // 幕布是盖在列表上的：不能把底下的滚动手势吃掉。
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                for (var i = 0; i < alphas.length; i++)
                  ground.withValues(alpha: alphas[i]),
              ],
              stops: stops,
            ),
          ),
        ),
      ),
    );
  }

  /// 幕布上某个相对位置（0 = 顶端，1 = 屏幕底）的浓度。
  ///
  /// 一条曲线：alpha = 1 − (1 − S(t))^k。S 是 smootherstep（两端一阶导为
  /// 0），k 见 [_shapeExponent]。
  static double _veilAlpha(double t, double anchor) {
    final s = _smootherstep(t.clamp(0.0, 1.0));
    final k = _shapeExponent(anchor);
    return 1 - math.pow(1 - s, k).toDouble();
  }

  /// 指数 k：让胶囊上沿（[anchor]）那儿的浓度正好是 [_solidAtAnchor]。
  ///
  /// 反解出来的：1 − (1 − S(anchor))^k = 0.85 ⟹
  /// k = ln(0.15) / ln(1 − S(anchor))。
  ///
  /// 手势条高度、渐变带长度一变，锚点就跟着动，k 也跟着变——胶囊上沿那儿
  /// 的浓度永远钉在 0.85，胶囊的轮廓不会被内容糊掉。
  static double _shapeExponent(double anchor) {
    final base = 1 - _smootherstep(anchor.clamp(0.0, 1.0));
    if (base <= 0 || base >= 1) return 1;
    return math.log(1 - _solidAtAnchor) / math.log(base);
  }

  /// smootherstep：6u⁵−15u⁴+10u³。
  ///
  /// 两端的一阶、二阶导都是 0，所以用它做插值不会在起点或终点留一道痕。
  static double _smootherstep(double u) => u * u * u * (u * (u * 6 - 15) + 10);
}

/// 调整背景：拖动挪位置、双指/滑杆缩放、底部调模糊。
class BackgroundEditorPage extends StatefulWidget {
  const BackgroundEditorPage({super.key});

  @override
  State<BackgroundEditorPage> createState() => _BackgroundEditorPageState();
}

class _BackgroundEditorPageState extends State<BackgroundEditorPage> {
  late double _scale;
  late Offset _offset;
  late double _blur;

  double _startScale = 1;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;

  @override
  void initState() {
    super.initState();
    final bg = AppBackground.instance;
    _scale = bg.scale;
    _offset = bg.offset;
    _blur = bg.blur;
  }

  @override
  Widget build(BuildContext context) {
    final bg = AppBackground.instance;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(tr('调整背景'), style: const TextStyle(fontSize: 17)),
        actions: [
          TextButton(
            onPressed: () async {
              await bg.setTransform(scale: _scale, offset: _offset);
              await bg.setBlur(_blur);
              if (!mounted) return;
              Navigator.of(context).pop();
            },
            child: Text(tr('完成'), style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, constraints.maxHeight);
                return GestureDetector(
                  onScaleStart: (details) {
                    _startScale = _scale;
                    _startOffset = _offset;
                    _startFocal = details.localFocalPoint;
                  },
                  onScaleUpdate: (details) {
                    setState(() {
                      _scale = (_startScale * details.scale).clamp(1.0, 4.0);
                      _offset = _startOffset +
                          (details.localFocalPoint - _startFocal);
                      _clampOffset(size);
                    });
                  },
                  child: ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (bg.enabled)
                          Transform.scale(
                            scale: _scale,
                            child: Transform.translate(
                              offset: _offset,
                              child: ImageFiltered(
                                imageFilter: ui.ImageFilter.blur(
                                  sigmaX: _blur,
                                  sigmaY: _blur,
                                  tileMode: TileMode.decal,
                                ),
                                child: backgroundImage(bg.path!,
                                    fit: BoxFit.cover),
                              ),
                            ),
                          ),
                        IgnorePointer(
                          child: ColoredBox(
                            color: _blur > 0
                                ? AppColors.isDark
                                    ? const Color(0x66000000)
                                    : const Color(0x59000000)
                                : Colors.transparent,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Container(
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
            child: Column(
              children: [
                Row(
                  children: [
                    Text(tr('缩放'),
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 13)),
                    Expanded(
                      child: Slider(
                        value: _scale,
                        min: 1,
                        max: 4,
                        activeColor: Colors.white,
                        onChanged: (value) => setState(() => _scale = value),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text(tr('模糊'),
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 13)),
                    Expanded(
                      child: Slider(
                        value: _blur,
                        min: 0,
                        max: 24,
                        activeColor: Colors.white,
                        onChanged: (value) => setState(() => _blur = value),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  tr('拖动移动，双指缩放；模糊越大，卡片越像毛玻璃'),
                  style: const TextStyle(color: Colors.white38, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 别让图片被拖出屏幕外：留出一点边，永远铺得满。
  void _clampOffset(Size size) {
    final maxX = size.width * (_scale - 1) / 2;
    final maxY = size.height * (_scale - 1) / 2;
    _offset = Offset(
      _offset.dx.clamp(-maxX, maxX),
      _offset.dy.clamp(-maxY, maxY),
    );
  }
}

/// 把图片读成字节（给桌面端预览用，避免 File 路径在 web 上失效）。
Future<Uint8List?> readBackgroundBytes() async {
  // 降级时没有生效的背景，小组件也不该继续画用户那张图。
  final path = AppBackground.instance.effectivePath;
  if (path == null || path.isEmpty) return null;
  return backgroundReadBytes(path);
}

/// 顶部遮布：把 [BottomScrollEdge] 那条 smootherstep 幕布上下翻转 180°，
/// 顶部（`headerHeight` 这段）保持实底，往下用同样的曲线渐隐，让用户知道
/// 上面还有内容。和底部遮布共用一条曲线，不是简单的三段式渐变。
class TopScrollEdge extends StatelessWidget {
  const TopScrollEdge({
    super.key,
    required this.headerHeight,
    this.fade = AppMetrics.bottomEdgeFade,
    this.maxAlpha = 1,
  });

  final double headerHeight;
  final double fade;

  /// 顶部实底的最大浓度；设置页会传 0.85，让标题区也半透明、能透出背景。
  final double maxAlpha;

  // 注意：遮布高度就是 headerHeight，绝不往下伸进内容区；渐变只在这段高度内完成。

  @override
  Widget build(BuildContext context) {
    final band = math.max(1.0, headerHeight);
    final anchor = (fade / band).clamp(0.08, 0.92).toDouble();
    final ground = AppColors.page;
    const samples = 24;
    final stops = <double>[];
    final colors = <Color>[];
    for (var i = 0; i < samples; i++) {
      final t = i / (samples - 1);
      stops.add(t);
      // 翻转：顶部的 alpha 对应原底部幕布底端的浓度。
      final alpha = maxAlpha *
          BottomScrollEdge._veilAlpha((1 - t).clamp(0.0, 1.0), anchor);
      colors.add(ground.withValues(alpha: alpha));
    }
    return IgnorePointer(
      child: SizedBox(
        height: band,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
              stops: stops,
            ),
          ),
        ),
      ),
    );
  }
}

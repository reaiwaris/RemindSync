import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../data/appearance_sync.dart';
import '../data/license.dart';
import '../data/preferences.dart';
import '../l10n/app_locale.dart';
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
  bool get customizationAllowed => LicenseStore.instance.policy.appearanceAllowed;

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
  double get effectiveLargeOpacity => customizationAllowed ? _largeOpacity : 0.80;

  /// 背景图的平均亮度（0 暗 – 1 亮）。用来决定压暗多少：
  /// 亮图压得多一点，暗图少一点，文字在任何照片上都读得清。
  double _imageLuminance = 0.5;
  double get imageLuminance => _imageLuminance;

  Future<void> load() async {
    try {
      _path = await PrefsBackend.read(_pathKey);
      if (!enabled) {
        notifyListeners();
        return;
      }
      if (!File(_path!).existsSync()) {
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
    final file = File(_path ?? '');
    if (!file.existsSync()) return;
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1, targetHeight: 1);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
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
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      // 4K 以内足够铺满手机屏，再大只是白占内存。
      maxWidth: 2160,
      maxHeight: 2160,
      imageQuality: 88,
    );
    if (picked == null) return false;
    final dir = await getApplicationDocumentsDirectory();
    // 每次换图都写一个新文件名：`Image.file` 按路径缓存，路径不变就会一直
    // 显示上一张（用户「换了一张还是旧图」就是这个原因）。
    final target = File(
      '${dir.path}/background-${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    final previous = _path;
    await target.writeAsBytes(await picked.readAsBytes(), flush: true);
    _path = target.path;
    await _measureLuminance();
    if (previous != null && previous.isNotEmpty) {
      try {
        await FileImage(File(previous)).evict();
        final old = File(previous);
        if (old.existsSync()) await old.delete();
      } on Object {
        // 旧文件删不掉就算了，不影响新图。
      }
    }
    _scale = 1;
    _offset = Offset.zero;
    await PrefsBackend.write(_pathKey, target.path);
    await _saveTransform();
    notifyListeners();
    return true;
  }

  Future<void> setTransform({required double scale, required Offset offset}) async {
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
    await PrefsBackend.write(_largeOpacityKey, _largeOpacity.toStringAsFixed(2));
    notifyListeners();
  }

  /// 授权变化后让背景层重画：生效值可能从「用户那张」变成「默认没有背景」。
  void refresh() => notifyListeners();

  Future<void> clear() async {    _path = null;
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
                    child: Image.file(
                      File(bg.effectivePath!),
                      fit: BoxFit.cover,
                      width: size.width,
                      height: size.height,
                      cacheWidth:
                          (size.width * MediaQuery.devicePixelRatioOf(context))
                              .round(),
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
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
              color: (AppColors.isDark ? Colors.black : Colors.white)
                  .withValues(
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

  @override
  Widget build(BuildContext context) {
    final bg = AppBackground.instance;
    final fill = color ?? AppColors.surfaceRaised;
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

    // 读生效值：降级后没有背景图，也就不需要这层磨砂。
    if (!bg.effectiveEnabled) {
      return SizedBox(height: height, child: ClipRRect(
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
            // 栏/卡片的磨砂固定 8：它由「不透明度」决定强弱，跟背景模糊无关。
            sigmaX: 8,
            sigmaY: 8,
            tileMode: TileMode.clamp,
          ),
          child: inner,
        ),
      ),
    );
  }
}

/// 悬浮底部栏底下那道**渐变磨砂幕布**：内容滚到底时溶进去，而不是撞在栏上。
///
/// ## 为什么需要它
///
/// 悬浮栏是**浮在内容上面**的（Scaffold 的 `extendBody: true`），列表一路滚到
/// 屏幕最底下，卡片会从胶囊底下穿过去。白卡片和胶囊撞在一起，看上去就是
/// 「重叠」——用户报的就是这个。
///
/// 通栏样式没有这个问题：它自己带一条上边线，栏和列表是分开的两块。
///
/// ## 参照的是 iOS 的 scroll edge effect
///
/// 苹果把它单独做成一个对象（`UIScrollEdgeEffect`，挂在**滚动视图**上，不是
/// 挂在玻璃上）：玻璃负责「让人看清自己」，滚动边缘负责「别让内容从栏边上
/// 滑出去」。iOS 27 Safari 上实测它是**一段模糊**，不只是渐变——在最下面
/// 35dp 里逐步把内容糊掉，并随滚动位置淡入。
///
/// ## 这里怎么做出「渐变」
///
/// CSS 那套渐变毛玻璃是「多层不同 blur + 每层一个渐变 mask」，相邻 mask 的
/// 过渡区重叠，所以糊的强度一路递上去、没有硬边。
///
/// **Flutter 里照搬 mask 行不通**：`ShaderMask` 会把子树推进一张新图层，
/// `BackdropFilter` 在里面读到的是那张**空图层**，整层滤镜等于没做。所以这里
/// 改成「多层不同 blur + 每一层只盖住下面更小的一段」：
///
///   * 画的时候从弱到强：最弱的一层（1.5）盖住整条带，最强的（12）只盖住
///     下面三分之一；
///   * 相邻两层的范围是**重叠**的，糊的强度因此一路递上去；
///   * 每一层都套自己的 `ClipRect`——不裁的话滤镜的输入范围是整张画布，整页
///     都糊了（上一版就是这么翻车的，见 [GlassSurface] 的同一套写法）。
///
/// 最上面那层只有 1.5 的强度，它自己的上沿几乎看不出来；越往下强度越大，
/// 而底色渐变也越浓，正好把每一层的接缝盖住。
///
/// ## 为什么底色用页面色而不是纯白/纯黑
///
/// 页面上白卡片和底色本来就一样，幕布真正吃掉的是**卡片的边线、投影**——
/// 它们溶进底色，卡片就像被吸进去了，而不是「撞」在胶囊上。
/// 开着壁纸时这层底色就是一层薄雾：壁纸还透得出来，不会糊成一块白板。
class BottomScrollEdge extends StatelessWidget {
  const BottomScrollEdge({super.key, required this.barHeight});

  /// 底部栏自己占的高度（栏高 + 上下留白 + 系统 inset）。
  ///
  /// 幕布就盖这么高：再往上是列表的正常区域，不该被吃掉。
  final double barHeight;

  /// 每一层磨砂的强度，以及它盖住整条带的多少（从屏幕底部往上算）。
  ///
  /// **按画出来的顺序排**：最先画的最弱、盖得最广，后画的更强、盖得更窄。
  /// 相邻两段是重叠的（0.78 / 0.56 / 0.34），所以糊的强度是一路递上去的。
  static const List<_BlurStep> _steps = [
    _BlurStep(sigma: 1.5, cover: 1.0),
    _BlurStep(sigma: 3, cover: 0.78),
    _BlurStep(sigma: 6, cover: 0.56),
    _BlurStep(sigma: 12, cover: 0.34),
  ];

  /// 底色渐变：上沿全透明，往下越来越浓。
  ///
  /// 0.42 这一档落在第二层和第三层的接缝附近，0.78 落在最强那层的接缝附近
  /// ——每一道接缝都正好被底色盖住大半，所以看不出「这里换了个滤镜」。
  static const List<double> _fogStops = [0.0, 0.30, 1.0];
  static const List<double> _fogAlphas = [0.0, 0.42, 0.78];

  @override
  Widget build(BuildContext context) {
    final ground = AppColors.page;
    const fade = AppMetrics.bottomEdgeFade;
    final band = barHeight + fade;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: band,
      // 幕布是盖在列表上的：不能把底下的滚动手势吃掉。
      child: IgnorePointer(
        child: Stack(
          children: [
            // ① 磨砂：多层，从弱到强画上去，糊的强度一路递上来。
            for (final step in _steps)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: band * step.cover,
                // 每一层都要裁一刀：不裁的话滤镜的输入范围是整张画布，整页都
                // 糊了（用户报过的就是这个）。玻璃面那边也是靠外面的 ClipRRect
                // 才只糊玻璃那一块（见 [GlassSurface]）。
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(
                      sigmaX: step.sigma,
                      sigmaY: step.sigma,
                      tileMode: TileMode.clamp,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            // ② 底色渐变：内容从清晰一路溶进页面底色，接缝被它盖住。
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      for (var i = 0; i < _fogAlphas.length; i++)
                        ground.withValues(alpha: _fogAlphas[i]),
                    ],
                    stops: _fogStops,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 幕布里的一层磨砂：多强、盖住多大一段。
class _BlurStep {
  const _BlurStep({required this.sigma, required this.cover});

  /// 这一层的模糊半径。
  final double sigma;

  /// 它盖住整条幕布的多少（从屏幕底部往上算，1 = 整条）。
  final double cover;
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
                      _offset = _startOffset + (details.localFocalPoint - _startFocal);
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
                                child: Image.file(File(bg.path!),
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
  final file = File(path);
  if (!file.existsSync()) return null;
  return file.readAsBytes();
}

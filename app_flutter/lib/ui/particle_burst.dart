import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../data/appearance_access.dart';

/// 粒子动画的三种形态。
enum ParticleStyle {
  /// 删除：粒子从卡片的位置炸开、散掉、落下。
  burst,

  /// 完成：粒子从卡片里向上喷出，像按下「完成」的那一下。
  complete,

  /// 重塑：粒子从四周飞回卡片原来的位置，重新聚拢成形。撤回时用这个。
  reform,
}

/// 卡片位置的一小段动画。
///
/// 三种形态共用一套粒子系统：同样的绘制、同样的节奏，只是方向不同——
///
/// * [ParticleStyle.burst] 往外炸，用于删除；
/// * [ParticleStyle.complete] 往上喷，用于完成任务；
/// * [ParticleStyle.reform] 往回收拢，用于撤回时把任务"重塑"回列表里。
///
/// 画在应用的 `Overlay` 里而不是卡片自己的层里：粒子要飞出卡片的边界，而列表
/// 会裁剪子节点。动画在卡片的位置插入一个 Overlay 条目，放完自己撤掉，调用方
/// 不需要管收尾。
///
/// **性能**（这版优化过的部分，详见文件末尾的 [_ParticlePainter]）：
///
/// * 粒子数：删除 22 → 14，完成 34 → 20，收回 30 → 16；
/// * 每帧不再 `new` 任何 `Paint` / `RRect` / `Offset`：位置写进复用的
///   `Float32List`，整簇粒子按「大小 3 档 × 深浅 2 档」合并成最多 6 次
///   `drawRawPoints`（旧版是每个粒子 1 条拖尾 `drawLine` + 1 个 `drawRRect`，
///   22 个粒子就是 45 次 draw call、每帧 ~150 个临时对象）；
/// * 动画在应用切到后台时暂停（`AppLifecycleState`），回到前台接着放；
/// * 画布包在 [RepaintBoundary] 里，粒子的重绘不会带着整个 Overlay 一起重画。
void showParticleBurst(
  BuildContext context,
  Rect globalRect, {
  Color? color,
  int count = 14,
  ParticleStyle style = ParticleStyle.burst,
}) {
  // 关掉动画效果之后就不放粒子了：任务照样完成、照样删除，只是安静一点。
  // 读的是生效值：试用到期回到默认（动画开），用户原来关掉的选择仍然存着。
  if (!AppearanceAccess.motionEnabled) return;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  final drift = math.max(globalRect.width, globalRect.height) * 0.55;
  late OverlayEntry entry;
  var removed = false;

  entry = OverlayEntry(
    builder: (_) => _BurstLayer(
      rect: globalRect,
      drift: drift,
      count: count,
      color: color ?? const Color(0xFF6B6B6B),
      style: style,
      onDone: () {
        if (removed) return;
        removed = true;
        entry.remove();
      },
    ),
  );
  overlay.insert(entry);
}

/// 完成任务时的那一下：粒子往上喷，带一圈荡开的波纹。
void showCompletionBurst(BuildContext context, Rect globalRect,
    {Color? color}) {
  showParticleBurst(
    context,
    globalRect,
    color: color ?? const Color(0xFF5FB865),
    // 完成是这一整套动画里最显眼的一下，粒子比删除多一点，但不到原来的一半。
    count: 20,
    style: ParticleStyle.complete,
  );
}

/// 撤回时的那一下：粒子从四周飞回来，在卡片原来的位置重新聚拢。
void showParticleReform(BuildContext context, Rect globalRect, {Color? color}) {
  showParticleBurst(
    context,
    globalRect,
    color: color ?? const Color(0xFF0A0A0A),
    count: 16,
    style: ParticleStyle.reform,
  );
}

class _BurstLayer extends StatefulWidget {
  const _BurstLayer({
    required this.rect,
    required this.drift,
    required this.count,
    required this.color,
    required this.style,
    required this.onDone,
  });

  final Rect rect;
  final double drift;
  final int count;
  final Color color;
  final ParticleStyle style;
  final VoidCallback onDone;

  @override
  State<_BurstLayer> createState() => _BurstLayerState();
}

class _BurstLayerState extends State<_BurstLayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  late final List<_Particle> _particles;

  /// 应用不在前台时把动画停住：这一层在 Overlay 里，后台继续 60fps 没有意义。
  bool _paused = false;

  /// 完成时那圈荡开的波纹。删除与重塑不需要。
  bool get _hasShockwave => widget.style == ParticleStyle.complete;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // 每次都用同一个种子：同样的位置放同样的粒子，测试和重复观看不会闪。
    final random =
        math.Random(widget.rect.left.round() * 31 + widget.rect.top.round());

    // 画布是卡片外扩一圈后的矩形；粒子位置先换算成画布内坐标，
    // 每帧就不用再做减法（也不生成 Offset）。
    final halo = widget.drift + 24;
    final width = widget.rect.width;
    final height = widget.rect.height;

    _particles = List.generate(widget.count, (index) {
      // +halo：卡片左上角在画布里的坐标。
      final localX = halo + random.nextDouble() * width;
      final localY = halo + random.nextDouble() * height;
      final angle = random.nextDouble() * math.pi * 2;
      final speed = 0.35 + random.nextDouble() * 0.65;
      final size = 2.5 + random.nextDouble() * 3.5;
      final tone = random.nextDouble();
      // 每个粒子晚一点点出发，一簇一簇地散开比齐刷刷地飞更像"炸开"。
      final delay = random.nextDouble() * 0.28;
      final vx = math.cos(angle) * speed * widget.drift;
      final vy = math.sin(angle) * speed * widget.drift - widget.drift * 0.25;
      // 重塑时粒子从四周进场，所以起点在卡片外面。
      final approach = Offset(math.cos(angle), math.sin(angle)) *
          widget.drift *
          (0.5 + random.nextDouble() * 0.5);
      return _Particle(
        x: localX,
        y: localY,
        vx: vx,
        vy: vy,
        velocityLength: math.sqrt(vx * vx + vy * vy),
        sizeBucket: size < 3.7 ? 0 : (size < 5.0 ? 1 : 2),
        tone: tone,
        toneBucket: tone < 0.5 ? 0 : 1,
        delay: delay,
        approachX: approach.dx,
        approachY: approach.dy,
        approachAngle: approach.direction,
      );
    });

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    )
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          widget.onDone();
        }
      });

    // 从后台 / 冷启动进来时不要空转：等到 resumed 再放。
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _paused = lifecycle != null && lifecycle != AppLifecycleState.resumed;
    if (!_paused) _controller.forward();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final visible = state == AppLifecycleState.resumed;
    if (visible == !_paused) return;
    _paused = !visible;
    if (_paused) {
      if (_controller.isAnimating) _controller.stop();
    } else if (!_controller.isCompleted) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 这一层要比粒子飞到的范围还大，否则粒子会被自己的画布裁掉。
    final halo = widget.drift + 24;
    final area = widget.rect.inflate(halo);

    return IgnorePointer(
      child: Stack(
        children: [
          Positioned.fromRect(
            rect: area,
            // RepaintBoundary 只包住粒子画布（卡片外扩那一块），不包整屏：
            // 620ms 里每帧重画的只有这一小块，页面其它部分不会跟着进绘制流程。
            child: RepaintBoundary(
              key: const ValueKey('particle_burst_layer'),
              child: CustomPaint(
                // 画布本身不变，只有动画值在变：painter 只建一次，
                // 通过 `repaint` 直接触发重绘，不再每帧重建 AnimatedBuilder 子树。
                painter: _ParticlePainter(
                  particles: _particles,
                  animation: _controller,
                  color: widget.color,
                  center: widget.rect.center - area.topLeft,
                  style: widget.style,
                  shockwave: _hasShockwave,
                ),
                isComplex: true,
                willChange: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一个粒子预计算好的一切。
///
/// 位置 / 速度 / 尺寸 / 颜色深浅 / 延迟都在这里算完；每一帧只剩乘法、加法和
/// 一次 `drawRawPoints`，不再分配对象。
class _Particle {
  const _Particle({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.velocityLength,
    required this.sizeBucket,
    required this.tone,
    required this.toneBucket,
    required this.delay,
    required this.approachX,
    required this.approachY,
    required this.approachAngle,
  });

  /// 画布内坐标（画布 = 卡片外扩 halo）。
  final double x;
  final double y;

  final double vx;
  final double vy;
  final double velocityLength;

  /// 0..2：小 / 中 / 大。绘制时一档一次 draw call。
  final int sizeBucket;

  /// 0..1, 用来让粒子的颜色深浅不一，不至于一片死灰。
  final double tone;

  /// 0..1：深 / 浅。绘制时一档一次 draw call。
  final int toneBucket;

  /// 出发的延迟，0..1。
  final double delay;

  /// 重塑时的进场方向：从这个方向飞回卡片。
  final double approachX;
  final double approachY;
  final double approachAngle;
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter({
    required this.particles,
    required this.animation,
    required this.color,
    required this.center,
    required this.style,
    required this.shockwave,
  }) : super(repaint: animation) {
    // 缓冲区只在这里分配一次：每个粒子每帧往里面写坐标，不再 new 任何东西。
    // 6 = 大小 3 档 × 深浅 2 档；拖尾只按深浅分 2 档。
    _fill = List<Float32List>.generate(
      _buckets,
      (_) => Float32List(particles.length * 2),
      growable: false,
    );
    _trail = List<Float32List>.generate(
      _toneBuckets,
      (_) => Float32List(particles.length * 4),
      growable: false,
    );
    _fillUse = List<int>.filled(_buckets, 0);
    _trailUse = List<int>.filled(_toneBuckets, 0);

    // 颜色也是预先混好的：每帧只改 alpha。
    _toneColors = List<Color>.generate(
      _toneBuckets,
      (bucket) => Color.lerp(
        color,
        const Color(0xFFE8E8E8),
        (bucket == 0 ? 0.22 : 0.66),
      )!,
      growable: false,
    );
  }

  final List<_Particle> particles;
  final Animation<double> animation;
  final Color color;
  final Offset center;
  final ParticleStyle style;
  final bool shockwave;

  static const int _sizeBuckets = 3;
  static const int _toneBuckets = 2;
  static const int _buckets = _sizeBuckets * _toneBuckets;

  /// 三档粒子的直径（再乘上淡出时的缩放）。
  static const List<double> _diameters = <double>[3.4, 4.8, 6.2];

  late final List<Float32List> _fill;
  late final List<Float32List> _trail;
  late final List<int> _fillUse;
  late final List<int> _trailUse;
  late final List<Color> _toneColors;

  // 画笔复用：整个动画只有这几支 Paint。
  final Paint _dotPaint = Paint()
    ..style = PaintingStyle.fill
    ..strokeCap = StrokeCap.round;
  final Paint _trailPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  final Paint _ringPaint = Paint()..style = PaintingStyle.stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final fade = animation.value;
    final progress = Curves.easeOutCubic.transform(fade);
    if (shockwave) _paintShockwave(canvas, progress);

    // 一帧只重置计数器，不重建缓冲区。
    for (var i = 0; i < _buckets; i++) {
      _fillUse[i] = 0;
    }
    for (var i = 0; i < _toneBuckets; i++) {
      _trailUse[i] = 0;
    }

    for (final particle in particles) {
      // 每个粒子按自己的延迟起算，所以整簇是散开而不是齐步走。
      final local = ((progress - particle.delay) / (1 - particle.delay))
          .clamp(0.0, 1.0);
      if (local <= 0) continue;

      final bucket = particle.sizeBucket * _toneBuckets + particle.toneBucket;
      final slot = _fillUse[bucket];
      _writePosition(particle, local, _fill[bucket], slot * 2);
      _fillUse[bucket] = slot + 1;

      // 拖尾：把上一帧的位置连到当前位置，像被甩出去的一道痕。
      // 坐标写进同一条按深浅分组的线列表，最后一次 drawRawPoints 画完。
      if (style != ParticleStyle.reform && local > 0.04) {
        final tone = particle.toneBucket;
        final lineSlot = _trailUse[tone];
        final buffer = _trail[tone];
        _writePosition(particle, local, buffer, lineSlot * 4);
        _writePosition(
          particle,
          (local - 0.04).clamp(0.0, 1.0),
          buffer,
          lineSlot * 4 + 2,
        );
        _trailUse[tone] = lineSlot + 1;
      }
    }

    // ── 拖尾：最多 2 次 draw call（旧版是每个粒子 1 次 drawLine） ─────────
    if (style != ParticleStyle.reform) {
      _trailPaint.strokeWidth = 2.6;
      for (var tone = 0; tone < _toneBuckets; tone++) {
        final count = _trailUse[tone];
        if (count == 0) continue;
        _trailPaint.color = _toneColors[tone]
            .withValues(alpha: (0.28 * (1 - fade)).clamp(0.0, 1.0));
        canvas.drawRawPoints(
          ui.PointMode.lines,
          Float32List.sublistView(_trail[tone], 0, count * 4),
          _trailPaint,
        );
      }
    }

    // ── 粒子本体：最多 6 次 draw call（旧版是每个粒子一次 save / translate /
    //    rotate / drawRRect / restore） ──────────────────────────────────
    // 最后三分之一缩到没有：这是尘，不是点。
    final scale = (1 - Curves.easeIn.transform(fade)).clamp(0.0, 1.0);
    final sizeScale = 0.4 + 0.6 * scale;
    final alpha = ((1 - fade).clamp(0.0, 1.0)) * 0.9;

    for (var tone = 0; tone < _toneBuckets; tone++) {
      final dotColor = _toneColors[tone].withValues(alpha: alpha);
      for (var sizeBucket = 0; sizeBucket < _sizeBuckets; sizeBucket++) {
        final count = _fillUse[sizeBucket * _toneBuckets + tone];
        if (count == 0) continue;
        _dotPaint
          ..color = dotColor
          ..strokeWidth = _diameters[sizeBucket] * sizeScale;
        canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.sublistView(
            _fill[sizeBucket * _toneBuckets + tone],
            0,
            count * 2,
          ),
          _dotPaint,
        );
      }
    }
  }

  /// 把粒子在 [t] 时的坐标写进 [out] 的第 [index] / [index + 1] 位。
  ///
  /// 旧版返回 `Offset`（每帧每个粒子两个新对象），这里直接写缓冲区——
  /// 一帧下来 0 个临时 `Offset`。
  void _writePosition(
    _Particle particle,
    double t,
    Float32List out,
    int index,
  ) {
    if (style == ParticleStyle.reform) {
      final eased = Curves.easeInOutCubic.transform(t);
      final startX = particle.x + particle.approachX;
      final startY = particle.y + particle.approachY;
      // 收拢途中绕一小圈，最后转回原位——不然像被直线吸回去的。
      final swirl = math.sin(t * math.pi) * 14 * particle.tone;
      // Offset(-sin, cos) 是进场方向的垂直方向。
      out[index] = startX +
          (particle.x - startX) * eased -
          math.sin(particle.approachAngle) * swirl;
      out[index + 1] = startY +
          (particle.y - startY) * eased +
          math.cos(particle.approachAngle) * swirl;
      return;
    }

    // 删除与完成都是"从卡片里飞出去"：速度带一点阻尼，再加一点向下的重力，
    // 所以轨迹是弧线而不是直线。完成的那一下更偏向上方，像喷泉。
    final lift = style == ParticleStyle.complete ? 0.55 : 0.25;
    final gravity = style == ParticleStyle.complete ? 30.0 : 46.0;
    final damped = 1 - 0.35 * t;
    out[index] = particle.x + particle.vx * damped * t;
    out[index + 1] = particle.y +
        particle.vy * damped * t +
        gravity * (t * t) -
        particle.velocityLength * lift * 0.02;
  }

  /// 完成时那圈荡开的波纹：一枚空心的圆环，快速放大、淡出。
  void _paintShockwave(Canvas canvas, double progress) {
    final t = Curves.easeOutCubic.transform(progress.clamp(0.0, 0.7) / 0.7);
    if (t <= 0) return;
    final radius = 18 + t * 120;
    _ringPaint
      ..strokeWidth = 3 * (1 - t)
      ..color = color.withValues(alpha: 0.35 * (1 - t));
    canvas.drawCircle(center, radius, _ringPaint);
  }

  @override
  bool shouldRepaint(covariant _ParticlePainter old) =>
      old.animation != animation ||
      old.color != color ||
      old.style != style ||
      old.center != center;
}

import 'dart:math' as math;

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
void showParticleBurst(
  BuildContext context,
  Rect globalRect, {
  Color? color,
  int count = 22,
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
    count: 34,
    style: ParticleStyle.complete,
  );
}

/// 撤回时的那一下：粒子从四周飞回来，在卡片原来的位置重新聚拢。
void showParticleReform(BuildContext context, Rect globalRect, {Color? color}) {
  showParticleBurst(
    context,
    globalRect,
    color: color ?? const Color(0xFF0A0A0A),
    count: 30,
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
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_Particle> _particles;

  /// 完成时那圈荡开的波纹。删除与重塑不需要。
  bool get _hasShockwave => widget.style == ParticleStyle.complete;

  @override
  void initState() {
    super.initState();
    // 每次都用同一个种子：同样的位置放同样的粒子，测试和重复观看不会闪。
    final random =
        math.Random(widget.rect.left.round() * 31 + widget.rect.top.round());
    _particles = List.generate(widget.count, (index) {
      final origin = Offset(
        widget.rect.left + random.nextDouble() * widget.rect.width,
        widget.rect.top + random.nextDouble() * widget.rect.height,
      );
      final angle = random.nextDouble() * math.pi * 2;
      final speed = 0.35 + random.nextDouble() * 0.65;
      // 每个粒子晚一点点出发，一簇一簇地散开比齐刷刷地飞更像"炸开"。
      final delay = random.nextDouble() * 0.28;
      return _Particle(
        origin: origin,
        velocity: Offset(
          math.cos(angle) * speed * widget.drift,
          math.sin(angle) * speed * widget.drift - widget.drift * 0.25,
        ),
        size: 2.5 + random.nextDouble() * 3.5,
        spin: (random.nextDouble() - 0.5) * math.pi,
        tone: random.nextDouble(),
        delay: delay,
        // 重塑时粒子从四周进场，所以起点在卡片外面。
        approach: Offset(
              math.cos(angle),
              math.sin(angle),
            ) *
            widget.drift *
            (0.5 + random.nextDouble() * 0.5),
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
      })
      ..forward();
  }

  @override
  void dispose() {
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
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => CustomPaint(
                painter: _ParticlePainter(
                  particles: _particles,
                  // easeOutCubic：先快后慢，读起来像"一团尘"而不是碎片。
                  progress: Curves.easeOutCubic.transform(_controller.value),
                  fade: _controller.value,
                  color: widget.color,
                  origin: area.topLeft,
                  center: widget.rect.center - area.topLeft,
                  style: widget.style,
                  shockwave: _hasShockwave,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Particle {
  const _Particle({
    required this.origin,
    required this.velocity,
    required this.size,
    required this.spin,
    required this.tone,
    required this.delay,
    required this.approach,
  });

  final Offset origin;
  final Offset velocity;
  final double size;
  final double spin;

  /// 0..1, 用来让粒子的颜色深浅不一，不至于一片死灰。
  final double tone;

  /// 出发的延迟，0..1。
  final double delay;

  /// 重塑时的进场方向：从这个方向飞回卡片。
  final Offset approach;
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter({
    required this.particles,
    required this.progress,
    required this.fade,
    required this.color,
    required this.origin,
    required this.center,
    required this.style,
    required this.shockwave,
  });

  final List<_Particle> particles;
  final double progress;
  final double fade;
  final Color color;
  final Offset origin;

  /// 卡片的中点（相对画布左上角）。波纹从这里荡开。
  final Offset center;
  final ParticleStyle style;
  final bool shockwave;

  @override
  void paint(Canvas canvas, Size size) {
    if (shockwave) _paintShockwave(canvas);

    final paint = Paint()..style = PaintingStyle.fill;

    for (final particle in particles) {
      // 每个粒子按自己的延迟起算，所以整簇是散开而不是齐步走。
      final local =
          ((progress - particle.delay) / (1 - particle.delay)).clamp(0.0, 1.0);
      if (local <= 0) continue;

      final position = _positionOf(particle, local);
      final previous = _positionOf(particle, (local - 0.04).clamp(0.0, 1.0));

      // 拖尾：把上一帧的位置连到当前位置，像被甩出去的一道痕。
      if (style != ParticleStyle.reform && local > 0.04) {
        final trail = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = particle.size * 0.7
          ..color = color.withValues(alpha: 0.28 * (1 - fade));
        canvas.drawLine(previous, position, trail);
      }

      // 最后三分之一缩到没有：这是尘，不是点。
      final scale = (1 - Curves.easeIn.transform(fade)).clamp(0.0, 1.0);
      final radius = particle.size * (0.4 + 0.6 * scale) / 2;

      paint.color = Color.lerp(
        color,
        const Color(0xFFE8E8E8),
        particle.tone * 0.5,
      )!
          .withValues(alpha: (1 - fade).clamp(0.0, 1.0) * 0.9);

      canvas.save();
      canvas.translate(position.dx, position.dy);
      canvas.rotate(particle.spin * local);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset.zero, width: radius * 2, height: radius * 2),
          Radius.circular(radius * 0.4),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  /// 粒子在这一刻的位置。
  ///
  /// 删除与完成都是"从卡片里飞出去"：速度带一点阻尼，再加一点向下的重力，
  /// 所以轨迹是弧线而不是直线。完成的那一下更偏向上方，像喷泉。
  ///
  /// 重塑反过来：粒子从四周飞回卡片原来的位置，越靠近越慢，最后正好停在那儿。
  Offset _positionOf(_Particle particle, double t) {
    if (style == ParticleStyle.reform) {
      final eased = Curves.easeInOutCubic.transform(t);
      final start = particle.origin + particle.approach;
      final target = particle.origin;
      final base = Offset.lerp(start, target, eased)!;
      // 收拢途中绕一小圈，最后转回原位——不然像被直线吸回去的。
      final swirl = math.sin(t * math.pi) * 14 * particle.tone;
      final angle = particle.approach.direction;
      return base + Offset(-math.sin(angle), math.cos(angle)) * swirl;
    }

    final lift = style == ParticleStyle.complete ? 0.55 : 0.25;
    final gravity = style == ParticleStyle.complete
        ? const Offset(0, 30)
        : const Offset(0, 46);
    final damped = particle.velocity * (1 - 0.35 * t);
    return particle.origin -
        origin +
        damped * t +
        gravity * (t * t) +
        Offset(0, -particle.velocity.distance * lift * 0.02);
  }

  /// 完成时那圈荡开的波纹：一枚空心的圆环，快速放大、淡出。
  void _paintShockwave(Canvas canvas) {
    final t = Curves.easeOutCubic.transform(progress.clamp(0.0, 0.7) / 0.7);
    if (t <= 0) return;
    final radius = 18 + t * 120;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3 * (1 - t)
      ..color = color.withValues(alpha: 0.35 * (1 - t));
    canvas.drawCircle(center, radius, ring);
  }

  @override
  bool shouldRepaint(covariant _ParticlePainter old) =>
      old.progress != progress || old.color != color;
}

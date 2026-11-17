import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme.dart';

/// 录音时的声波动画。
///
/// 一排竖条，每根的高度按相位错开的正弦推出来，看起来像声音在流动。
/// 录音时幅度大、节奏快；停下来时几乎是一条平线——用户一眼就能看出
/// 「麦克风到底开着没有」，不用去猜那个红点是不是还在。
///
/// [level] 是「说话强度」（0~1），由外部在收到识别结果时抬高：
/// 说得越多、幅度越大，动画才像是在跟着人说话，而不是一段固定动画。
class VoiceWaveform extends StatefulWidget {
  const VoiceWaveform({
    super.key,
    required this.active,
    this.level = 0,
    this.barCount = 24,
    this.barWidth = 3,
    this.barGap = 3,
    this.height = 26,
    this.color,
  });

  /// 正在录音。
  final bool active;

  /// 说话强度，0~1。
  final double level;

  final int barCount;
  final double barWidth;
  final double barGap;
  final double height;

  /// 波形颜色，默认取主题的墨色。
  final Color? color;

  @override
  State<VoiceWaveform> createState() => _VoiceWaveformState();
}

class _VoiceWaveformState extends State<VoiceWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  /// 平滑过的强度：识别结果是跳着来的，直接用会一格一格地顿。
  double _level = 0;

  @override
  void initState() {
    super.initState();
    // **没在说话时不要空转**：一条永不结束的动画会让所有 `pumpAndSettle`
    // 卡死（测试里最难查的那种超时），也让设备白白刷新一帧。
    if (widget.active) _controller.repeat();
  }

  @override
  void didUpdateWidget(VoiceWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      _controller.repeat();
    } else if (!widget.active && oldWidget.active) {
      _controller.animateTo(0, duration: const Duration(milliseconds: 220));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.active ? widget.level.clamp(0.0, 1.0) : 0.0;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        // 强度自己往目标值靠：说话时慢慢涨上去，停了就慢慢落下来。
        final delta = target - _level;
        _level += delta * 0.18;
        final color = widget.color ?? AppColors.ink;
        return CustomPaint(
          size: Size(
            widget.barCount * (widget.barWidth + widget.barGap) -
                widget.barGap,
            widget.height,
          ),
          painter: _WavePainter(
            phase: _controller.value * math.pi * 2,
            level: _level,
            active: widget.active,
            color: color,
            barCount: widget.barCount,
            barWidth: widget.barWidth,
            barGap: widget.barGap,
          ),
        );
      },
    );
  }
}

class _WavePainter extends CustomPainter {
  const _WavePainter({
    required this.phase,
    required this.level,
    required this.active,
    required this.color,
    required this.barCount,
    required this.barWidth,
    required this.barGap,
  });

  final double phase;

  /// 平滑后的说话强度。
  final double level;

  final bool active;
  final Color color;
  final int barCount;
  final double barWidth;
  final double barGap;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final radius = Radius.circular(barWidth / 2);
    // 停着的时候几乎是一条平线，但不画成 0：那样会像坏了，而不是像停了。
    final base = active ? 0.16 + 0.84 * level : 0.10;
    final center = size.height / 2;

    for (var i = 0; i < barCount; i++) {
      // 每根条错开一点相位，波看起来是在「流动」，而不是一起闪。
      final wave = (math.sin(phase * 1.7 + i * 0.62) + 1) / 2;
      final extra = (math.sin(phase * 2.3 - i * 0.31) + 1) / 2;
      final factor = (wave * 0.72 + extra * 0.28);
      final barHeight = math.max(3.0, size.height * base * factor);
      final left = i * (barWidth + barGap);
      final top = center - barHeight / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, top, barWidth, barHeight),
          radius,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) {
    return old.phase != phase ||
        old.level != level ||
        old.active != active ||
        old.color != color;
  }
}

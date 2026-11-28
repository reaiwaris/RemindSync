import 'package:flutter/material.dart';

import '../data/strong_vibration.dart';

/// 一档震动节奏的**波形预览**。
///
/// 画的是这一档真实的节奏：横轴是时间，纵轴是力度。
///
///  * 每一根竖条 = 一次震动，**宽度**是它持续多久，**高度**是它多大力；
///  * 竖条之间的空隙 = 停顿；
///  * 段与段之间那一段长停顿画得比实际窄一点——不然「渐强」那一档里的
///    长停顿会把整条波形拉得稀稀拉拉，真正要看的「力度在往上走」反而
///    看不出来。
///
/// 用代码画而不是贴图：节奏是数据，画出来自然永远跟真震的一致；改一档
/// 节奏不用重新做资源。
class VibrationWaveform extends StatelessWidget {
  const VibrationWaveform({
    super.key,
    required this.pattern,
    required this.color,
    this.height = 30,
  });

  final StrongVibrationPattern pattern;

  /// 竖条的颜色（选中的那档用重一点）。
  final Color color;

  /// 波形区的高度。
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _WaveformPainter(pattern: pattern, color: color),
      ),
    );
  }
}

/// 波形里的一个格子：宽度按毫秒，力度 0 表示那一下是停。
class _Bar {
  const _Bar(this.width, this.amplitude);

  final double width;
  final int amplitude;
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({required this.pattern, required this.color});

  final StrongVibrationPattern pattern;
  final Color color;

  /// 段与段之间的停顿按这个毫秒数画（上限）。
  static const double _gapCap = 90;

  /// 满幅（255）对应多高。
  static const double _maxHeight = 26;

  /// 底线的高度：竖条从这条线往上长。
  static const double _baselineInset = 1.5;

  List<_Bar> _layout() {
    final bars = <_Bar>[];
    for (final step in pattern.steps) {
      for (final pulse in step.pulses) {
        bars.add(_Bar(pulse.durationMillis.toDouble(), pulse.amplitude));
      }
      // 这一段之后的停顿。
      bars.add(const _Bar(_gapCap, 0));
    }
    return bars;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bars = _layout();
    final total = bars.fold<double>(0, (sum, bar) => sum + bar.width);
    if (total <= 0 || size.width <= 0) return;
    final scale = size.width / total;
    final baseline = size.height - _baselineInset;

    // 底线：一条淡淡的横线，代表「这里是 0」。
    final line = Paint()
      ..color = color.withValues(alpha: 0.16)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, baseline),
      Offset(size.width, baseline),
      line,
    );

    final fill = Paint()..color = color;
    var x = 0.0;
    for (final bar in bars) {
      final width = bar.width * scale;
      if (bar.amplitude > 0) {
        final barHeight = (bar.amplitude / 255) * _maxHeight;
        final rect = Rect.fromLTWH(x, baseline - barHeight, width, barHeight);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect,
            Radius.circular(width / 2 > 3 ? 3 : width / 2),
          ),
          fill,
        );
      }
      x += width;
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.pattern.id != pattern.id || oldDelegate.color != color;
}

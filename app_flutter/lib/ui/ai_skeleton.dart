import 'package:flutter/material.dart';

import 'theme.dart';

/// AI 正在拆任务时占位用的骨架卡片。慢接口时用户至少看得到「还在动」，
/// 而不是按钮上一个小圈转完就突然冒出结果。
class AiTaskSkeletonList extends StatefulWidget {
  const AiTaskSkeletonList({super.key, this.count = 2});

  final int count;

  @override
  State<AiTaskSkeletonList> createState() => _AiTaskSkeletonListState();
}

class _AiTaskSkeletonListState extends State<AiTaskSkeletonList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 880),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_controller.value);
        final base = AppColors.surfaceRaised;
        final light = Color.lerp(base, AppColors.inkTertiary, 0.16) ?? base;
        final shimmer = Color.lerp(base, light, t) ?? light;
        return Column(
          children: [
            for (var i = 0; i < widget.count; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _card(shimmer),
            ],
          ],
        );
      },
    );
  }

  Widget _card(Color color) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: 0.62,
                  child: _bar(color, 14),
                ),
                const SizedBox(height: 9),
                FractionallySizedBox(
                  widthFactor: 0.42,
                  child: _bar(color, 10),
                ),
                const SizedBox(height: 9),
                Row(
                  children: [
                    _pill(color, 62),
                    const SizedBox(width: 7),
                    _pill(color, 48),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar(Color color, double height) {
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
  }

  Widget _pill(Color color, double width) {
    return Container(
      width: width,
      height: 18,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
      ),
    );
  }
}

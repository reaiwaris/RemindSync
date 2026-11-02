import 'package:flutter/material.dart';

import 'app_icons.dart';
import 'theme.dart';

/// 空状态：一枚图标、一句标题、一行提示。
///
/// 列表没有内容时，一句「今天没有待办」孤零零地飘在屏幕中间，看起来像出了
/// 错。给它一个图标和一句解释，空的时候才像是设计好的。
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    this.hint,
    this.icon,
  });

  final String title;
  final String? hint;

  /// 图标名，见 [AppIcons]。
  final String? icon;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: AppIcon(
                    icon!,
                    size: 26,
                    color: AppColors.inkTertiary,
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w600,
                color: AppColors.inkSecondary,
              ),
            ),
            if (hint != null) ...[
              const SizedBox(height: 6),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: AppColors.inkTertiary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

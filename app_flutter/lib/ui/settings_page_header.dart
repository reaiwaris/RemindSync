import 'package:flutter/material.dart';

import 'adaptive.dart';
import 'round_back_button.dart';
import 'theme.dart';

/// 设置主页面和所有设置子页面共用的标题条。
///
/// 布局固定为：左侧返回键 + 右侧大标题，标题下方小标题；整条无底色、无边框，
/// 在页面顶部固定不随内容滚动。
class SettingsPageHeader extends StatelessWidget {
  const SettingsPageHeader({
    super.key,
    required this.title,
    required this.subtitle,
    this.backKey,
    this.titleColor,
    this.subtitleColor,
    this.trailing,
    this.background,
  });

  final String title;
  final String subtitle;
  final Key? backKey;
  final Color? titleColor;
  final Color? subtitleColor;
  final Widget? trailing;

  /// 遮布底色；默认使用页面色。设置主页需要和普通子页区分时再传。
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final ink = titleColor ?? AppColors.ink;
    final subInk = subtitleColor ?? AppColors.inkSecondary;
    final side = AppLayout.of(context).isTablet ? 44.0 : 42.0;
    return SizedBox(
      height: side,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          RoundBackButton(key: backKey),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.pageTitle.copyWith(
                    fontSize: 23,
                    height: 1.05,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.pageSubtitle.copyWith(
                    fontSize: 12.5,
                    height: 1.15,
                    color: subInk,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

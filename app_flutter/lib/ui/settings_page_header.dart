import 'package:flutter/material.dart';

import 'background.dart';
import 'round_back_button.dart';
import 'theme.dart';

/// 设置主页面和所有设置子页面共用的标题条。
///
/// 布局固定为：左侧返回键 + 右侧大标题，标题下方小标题；整条使用和底部
/// 悬浮栏一致的磨砂遮布（[GlassSurface.frost]），跟着所在列表一起滚动。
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
    return GlassSurface(
      radius: AppRadius.radius,
      color: background ?? AppColors.page,
      frost: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 14, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RoundBackButton(key: backKey),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppText.pageTitle.copyWith(
                      fontSize: 28,
                      height: 1.12,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: AppText.pageSubtitle.copyWith(
                      color: subInk,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: trailing!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

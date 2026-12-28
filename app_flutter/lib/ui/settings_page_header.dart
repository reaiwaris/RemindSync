import 'package:flutter/material.dart';

import 'adaptive.dart';
import 'round_back_button.dart';
import 'theme.dart';

/// 设置主页面和所有设置子页面共用的标题条。
///
/// 布局固定为：左侧返回键 + 右侧大标题，标题下方小标题。标题条本身没有卡片
/// 边框，只在页面顶部覆盖一层从页面色渐隐到透明的遮布，内容从下方滚过时能
/// 看出上面还有内容。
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

/// 标题区高度（返回键边长）。
double settingsHeaderSide(BuildContext context) =>
    AppLayout.of(context).isTablet ? 44.0 : 42.0;

/// 标题区从状态栏往下占的高度。
double settingsHeaderTop(BuildContext context) => topInset(context) + 6;

/// 内容在标题遮布下方开始的位置。和设置卡片之间一样留 10。
double settingsContentTop(BuildContext context) =>
    settingsHeaderTop(context) + settingsHeaderSide(context) + 10;

/// 固定在顶部的渐变遮布：上实下透，下面是滚动内容，能看出上方仍有内容。
class SettingsHeaderOverlay extends StatelessWidget {
  const SettingsHeaderOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final top = settingsHeaderTop(context);
    final side = settingsHeaderSide(context);
    final ground = AppColors.page;
    return SizedBox(
      height: top + side + 14,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              ground,
              ground.withValues(alpha: 0.94),
              ground.withValues(alpha: 0),
            ],
            stops: const [0, 0.90, 1],
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, top, 20, 10),
          child: Align(alignment: Alignment.topCenter, child: child),
        ),
      ),
    );
  }
}

/// 所有设置页共用的滚动内容：标题遮布固定在顶部，列表内容从它下面滚过。
class SettingsPageContent extends StatelessWidget {
  const SettingsPageContent({
    super.key,
    required this.header,
    required this.children,
    this.bottomPadding,
  });

  final Widget header;
  final List<Widget> children;
  final double? bottomPadding;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(
              20,
              settingsContentTop(context),
              20,
              bottomPadding ?? bottomInset(context) + 28,
            ),
            children: children,
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SettingsHeaderOverlay(child: header),
        ),
      ],
    );
  }
}

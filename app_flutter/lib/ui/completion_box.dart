import 'package:flutter/material.dart';

import '../data/app_theme_style.dart';
import '../l10n/app_locale.dart';
import 'haptics.dart';
import 'theme.dart';

/// 任务卡上的完成框。
///
/// 用户要的是「有一格可以点」，不是点整张卡就算完成。所以完成/取消完成只发生
/// 在这颗框上；形状、描边和勾也按四套主题各画各的：
///
/// * 默认 → 圆角方框，勾上后黑（深色下白）底；
/// * 复古 → 小方框 + 粗描边 + 硬投影，像盖在牛皮纸上；
/// * 纸张 → 细圆框，轻勾；
/// * 简洁 → 直角小方框，细线，没有多余装饰。
class CompletionBox extends StatefulWidget {
  const CompletionBox({
    super.key,
    required this.checked,
    this.onTap,
  });

  final bool checked;
  final VoidCallback? onTap;

  @override
  State<CompletionBox> createState() => _CompletionBoxState();
}

class _CompletionBoxState extends State<CompletionBox> {
  bool _down = false;

  void _setDown(bool value) {
    if (_down == value || !mounted) return;
    setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    final style = AppColors.themeStyle;
    final check = Icon(
      style == AppThemeStyle.retro ? Icons.check : Icons.check_rounded,
      size: style == AppThemeStyle.paper ? 15 : 16,
      color: AppColors.page,
    );
    return Semantics(
      button: true,
      checked: widget.checked,
      label: tr('完成'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setDown(true),
        onTapUp: (_) => _setDown(false),
        onTapCancel: () => _setDown(false),
        onTap: () {
          Haptics.select();
          widget.onTap?.call();
        },
        child: AnimatedScale(
          scale: _down ? 0.84 : 1,
          duration: const Duration(milliseconds: 110),
          curve: style == AppThemeStyle.retro
              ? Curves.easeOutBack
              : Curves.easeOut,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: style == AppThemeStyle.paper ? 23 : 24,
                height: style == AppThemeStyle.paper ? 23 : 24,
                decoration: _decoration(style),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 170),
                  switchInCurve: Curves.easeOutBack,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, animation) =>
                      ScaleTransition(scale: animation, child: child),
                  child: widget.checked
                      ? KeyedSubtree(key: const ValueKey('done'), child: check)
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  BoxDecoration _decoration(AppThemeStyle style) =>
      completionBoxDecoration(style, checked: widget.checked);
}


/// 每套主题的完成框装饰。单独暴露出来是为了测试能直接验形状，而不用依赖颜色值。
BoxDecoration completionBoxDecoration(
  AppThemeStyle style, {
  required bool checked,
}) {
  final ink = AppColors.ink;
  final border = switch (style) {
    AppThemeStyle.classic => AppColors.inkTertiary,
    AppThemeStyle.retro => AppColors.ink,
    AppThemeStyle.paper => AppColors.surfaceBorder,
    AppThemeStyle.minimal => AppColors.inkTertiary,
  };
  switch (style) {
    case AppThemeStyle.classic:
      return BoxDecoration(
        color: checked ? ink : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: checked ? ink : border, width: 1.6),
      );
    case AppThemeStyle.retro:
      return BoxDecoration(
        color: checked ? ink : AppColors.surface,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: ink, width: 2.2),
        boxShadow: const [
          BoxShadow(color: Color(0x55000000), offset: Offset(2, 2)),
        ],
      );
    case AppThemeStyle.paper:
      return BoxDecoration(
        color: checked ? ink : AppColors.surface,
        shape: BoxShape.circle,
        border: Border.all(color: checked ? ink : border, width: 1.2),
      );
    case AppThemeStyle.minimal:
      return BoxDecoration(
        color: checked ? ink : Colors.transparent,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: checked ? ink : border, width: 1.2),
      );
  }
}

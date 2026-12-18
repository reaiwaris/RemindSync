import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import 'app_icons.dart';
import 'haptics.dart';
import 'theme.dart';

/// 今日页右下角那颗「买许可证」的悬浮按钮。
///
/// 位置、大小、圆角、底色、投影**全照抄日历页那颗「今」按钮**（见
/// [TodayButton]）：两颗按钮在右手边排成一列，一上一下，视觉上是一对。
///
/// 它是**纯图标**的一颗圆钮，不是带文字的胶囊：
///
///  * 今日页的右下角已经有底部栏那颗加号，再加一块带字的胶囊，两块东西挤在
///    一起，谁也压不过谁；
///  * 一颗实心墨色圆钮里放一枚「许可证」的图标，和「今」那颗并排时是同一
///    件东西——同一种形状、同一种底色、同一道投影，只是里面的记号不同；
///  * 想买授权的人点得进去，不想买的人一眼扫过去也不会被三个字拦住。
///
/// 它**没有关闭按钮**：试用期一到就自己消失，不需要用户去关。
class LicenseNudgeButton extends StatelessWidget {
  const LicenseNudgeButton({
    super.key,
    required this.onTap,
    this.size = 56,
    this.radius,
  });

  /// 点按钮：去许可证页。
  final VoidCallback onTap;

  /// 边长。跟「今」按钮一样大（[floatingAddButtonSize]）。
  final double size;

  /// 圆角；为空时用卡片圆角（跟随「设置 → 圆角」）。
  final double? radius;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tr('查看许可证'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          Haptics.select();
          onTap();
        },
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // 和「今」按钮同一个底色：应用是黑字白底，这颗按钮是整页上唯一一块
            // 实心墨色，它得读起来像按钮，而不是像一个标签。
            color: AppColors.ink,
            borderRadius: BorderRadius.circular(radius ?? AppRadius.radius),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: AppIcon(
            AppIcons.license,
            // 图标跟着按钮大小走：48 配 22，56 配 25，比例才不显得头重脚轻。
            size: size * 0.45,
            color: AppColors.onInk,
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'haptics.dart';
import 'theme.dart';

/// 全应用统一的返回键。
///
/// 以前它是**圆形**（42dp 实心圆 + 箭头）。用户要求「不要圆形，跟系统设置里
/// 那些按钮同步圆角」——所以现在改成和卡片、按钮同一套的 [AppRadius.control]
/// 圆角矩形，尺寸仍按最小触摸目标给。
///
/// 所有二级 / 三级页面都从这里取，不再各自手写一份，免得又漂移出两种样子。
class RoundBackButton extends StatelessWidget {
  const RoundBackButton({super.key, this.onTap});

  /// 点下去做什么。不传就是退当前页。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // 平板上按 44dp 的最小触摸目标给；手机是 42dp。
    final side = AppLayout.of(context).isTablet ? 44.0 : 42.0;
    return Semantics(
      button: true,
      label: tr('返回'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          Haptics.select();
          if (onTap != null) {
            onTap!();
          } else {
            Navigator.of(context).maybePop();
          }
        },
        child: Container(
          width: side,
          height: side,
          // 和「设置」里那些按钮/卡片同一套圆角，不再是正圆。
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadius.control,
          ),
          child: Icon(
            Icons.arrow_back_ios_new_rounded,
            size: 17,
            color: AppColors.ink,
          ),
        ),
      ),
    );
  }
}

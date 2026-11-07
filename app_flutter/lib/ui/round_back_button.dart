import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'haptics.dart';
import 'theme.dart';

/// 全应用统一的圆底返回键。
///
/// 「我的数据」页原来自己写了一份：42dp（平板 44dp）的实心圆 + 17dp 的返回箭头，
/// 没有描边也没有阴影。设置页后来为了「在壁纸上也看得见」给同一颗按钮加了 1px
/// 描边和投影，于是两个页面的返回键长得不一样了。
///
/// 用户的要求是「设置里的返回按钮跟我的数据里的一样，不要阴影和边框」，所以这里
/// 只保留「我的数据」那一份的样子，两个页面都从这里取——尺寸、图标、颜色、按下
/// 反馈只有一处定义，以后不会再各自漂移。
class RoundBackButton extends StatelessWidget {
  const RoundBackButton({super.key, this.onTap});

  /// 点下去做什么。不传就是退当前页。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // 平板上按 44dp 的最小触摸目标给；手机是 42dp 的圆。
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
          // 只有一层实心圆：不加描边、不加阴影。压在背景图上时靠底色和图标
          // 的对比区分，不再靠「浮起来」的效果。
          decoration: BoxDecoration(
            color: AppColors.surface,
            shape: BoxShape.circle,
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

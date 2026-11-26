import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import 'haptics.dart';
import 'theme.dart';

/// 今日页右下角那颗「买许可证」的悬浮按钮。
///
/// 位置、尺寸、圆角都照抄日历页那颗「今」按钮（见 [TodayButton]）：两颗按钮
/// 在右手边排成一列，一上一下，视觉上是一对。内容用**图标 + 文字**而不是一个
/// 孤零零的符号——「许可证」三个字能让人一眼知道这是买授权，点一颗钥匙只会
/// 让人猜。
///
/// 右上角那个小叉是「关掉我」：按了之后这颗按钮就不再出现（见
/// `data/license_nudge.dart`）。
///
/// ## 小叉为什么是「套」在角上的
///
/// 小叉是叠在按钮右上角的一枚徽标：圆心正好落在角上，所以有一半露在按钮外面。
/// 露出来的那一截也占地方，因此整个控件比按钮本体**多出一圈**（上面和右边各
/// [rightOverhang]），这圈留白是留给小叉的。
///
/// 这圈留白不是装饰，是**命中测试的地盘**：Flutter 的 [Stack] 只派发落在
/// 自己盒子范围内的点击。小叉如果画在盒子外面（负偏移），那部分就永远点不到。
/// 把盒子撑大，小叉才真的能按。
class LicenseNudgeButton extends StatelessWidget {
  const LicenseNudgeButton({
    super.key,
    required this.onTap,
    required this.onDismiss,
    this.height = 56,
    this.radius,
  });

  /// 点按钮本体：去许可证页。
  final VoidCallback onTap;

  /// 点右上角的小叉：关掉这颗按钮，以后不再出现。
  final VoidCallback onDismiss;

  /// 高度。跟「今」按钮一样高（[floatingAddButtonSize]）。
  final double height;

  /// 圆角；为空时用卡片圆角（跟随「设置 → 圆角」）。
  final double? radius;

  /// 小叉的直径。它比按钮小一号，挂在右上角、压着一半边。
  static const double _closeSize = 22;

  /// 小叉的点击区要比它自己大一点：22dp 的圆在手指上不好点。
  static const double _closeTouch = 30;

  /// 小叉从按钮右上角往外探出多少。
  ///
  /// 也是整个控件在按钮本体之外多留出来的那一圈：上面和右边各这么多。小叉的
  /// 圆心落在按钮的角上，所以往外探出的正好是它自己的半径。
  ///
  /// 摆按钮时要把这一截也算进去：把控件摆成「小叉的外缘」与底部栏那颗加号
  /// 钮的右边线齐平（[AppMetrics.floatingAddButtonRightGap]），整颗按钮才不会
  /// 显得往屏幕边上挤。
  static const double rightOverhang = _closeSize / 2;

  @override
  Widget build(BuildContext context) {
    final r = radius ?? AppRadius.base;
    return Stack(
      // 小叉有一半在按钮外面：不能裁。
      clipBehavior: Clip.none,
      children: [
        // 按钮本体：先给它留出小叉那一圈的位置，小叉才落在盒子里面、点得到。
        Padding(
          padding: const EdgeInsets.only(
            top: rightOverhang,
            right: rightOverhang,
          ),
          child: Semantics(
            button: true,
            label: tr('查看许可证'),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Haptics.select();
                onTap();
              },
              child: Container(
                height: height,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(r),
                  border: Border.all(color: AppColors.surfaceBorder),
                  // 和「今」按钮同一道投影：浮在内容上，不是贴上去的一块白板。
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x1F000000),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.vpn_key_rounded,
                      size: 18,
                      color: AppColors.ink,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      tr('许可证'),
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // 小叉：圆心压在按钮的右上角上，一半露在外面。
        //
        // 底色用不透明的页面色，压在半透明的按钮上也看得清边界。点击区比圆大一
        // 圈（30dp），但多出来的那圈只在**内侧**——外侧那 4dp 落在控件盒子之
        // 外，点不到；可见的 22dp 圆整个都在可点范围内。
        Positioned(
          top: -(_closeTouch - _closeSize) / 2,
          right: -(_closeTouch - _closeSize) / 2,
          child: Semantics(
            button: true,
            label: tr('不再提示购买许可证'),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Haptics.select();
                onDismiss();
              },
              child: SizedBox(
                width: _closeTouch,
                height: _closeTouch,
                child: Center(
                  child: Container(
                    width: _closeSize,
                    height: _closeSize,
                    decoration: BoxDecoration(
                      color: AppColors.page,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.surfaceBorder),
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 13,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

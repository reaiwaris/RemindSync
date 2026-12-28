import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import 'app_icons.dart';
import 'theme.dart';

/// 时间轴里那颗「有逾期」的提醒钮：浮在加号上方，右上角红点里是还没点过的
/// 逾期条数。点一次会跳到那一条并消掉一次，算是用户已经明白了。
class OverdueAlertButton extends StatelessWidget {
  const OverdueAlertButton({
    super.key,
    required this.count,
    required this.onTap,
    this.size = 48,
    this.radius,
  });

  final int count;
  final VoidCallback onTap;
  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final badgeText = count > 99 ? '99+' : '$count';
    return Semantics(
      button: true,
      label: tr('逾期 {n}', args: {'n': '$count'}),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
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
                AppIcons.warningOverdue,
                size: size * 0.46,
                color: AppColors.onInk,
              ),
            ),
            Positioned(
              top: -3,
              right: -3,
              child: Container(
                constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFE5484D),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppColors.page, width: 1.5),
                ),
                child: Text(
                  badgeText,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    height: 1,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

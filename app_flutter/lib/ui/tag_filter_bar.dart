import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import 'theme.dart';

/// 一排看得见的标签筛选片：「全部 / #工作 / #生活…」。
///
/// ## 为什么不再只靠左右滑
///
/// 以前切标签是**藏在手势里**的：在清单页上左右滑一下就换一组标签，界面上
/// 一个提示都没有。用户看到的只是一堆卡片和一个搜索框，根本不知道「还能
/// 按标签筛」——于是清单页看起来就是今日页的复制品。
///
/// 现在这排片直接摆出来：一眼看到有哪些标签、当前在看哪一组，点一下就换。
/// 左右滑仍然留着（那是老用户的肌肉记忆），但不再是唯一入口。
///
/// 选中态用「黑底白字」：整套设计里只有优先级用颜色，标签不抢那个位置，
/// 只靠明暗区分选中与否。
class TagFilterBar extends StatelessWidget {
  const TagFilterBar({
    super.key,
    required this.tags,
    required this.selected,
    required this.onSelect,
    this.allLabel,
  });

  /// 除了「全部」以外的标签（不带 #）。
  final List<String> tags;

  /// 当前选中的标签；空串表示「全部」。
  final String selected;

  /// 选中变了：回传新的标签（空串 = 全部）。
  final ValueChanged<String> onSelect;

  /// 「全部」那颗片上的字。默认用现成词条。
  final String? allLabel;

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty) return const SizedBox.shrink();
    final all = allLabel ?? tr('全部');
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        physics: const ClampingScrollPhysics(),
        children: [
          _chip(
            context,
            label: all,
            active: selected.isEmpty,
            onTap: () => onSelect(''),
          ),
          for (final tag in tags) ...[
            const SizedBox(width: 8),
            _chip(
              context,
              label: '#$tag',
              active: selected == tag,
              onTap: () => onSelect(tag),
            ),
          ],
        ],
      ),
    );
  }

  Widget _chip(
    BuildContext context, {
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active ? AppColors.ink : AppColors.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? AppColors.ink : AppColors.surfaceBorder,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: active ? AppColors.onInk : AppColors.inkSecondary,
          ),
        ),
      ),
    );
  }
}

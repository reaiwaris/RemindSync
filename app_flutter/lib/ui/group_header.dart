import 'package:flutter/material.dart';

import '../data/app_theme_style.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'theme.dart';

/// 一组任务的标题：「逾期 3」+ 右边一段日期范围。
///
/// ## 为什么分组标题要「更清楚」
///
/// 用户报的是「今日、近三日这些分类没有那么清楚」：不知道一段卡片归哪一组，
/// 也不知道一组里还剩几件。以前这里是 16 号常规字重的浅灰字（
/// [AppText.groupHeader]），混在卡片里几乎看不出来。
///
/// ## 现在的三档层次
///
/// 一段列表里只该有三种视觉重量，多了就乱：
///
///  * **分组**（本组件）—— 一眼扫过时要能分出「换组了」，所以名字 14/w700，
///    比卡片标题（17/w600）小一档但更重，靠字重而不是字号立住；
///  * **卡片** —— 主体，17/w600 的标题；
///  * **元信息** —— 时间、标签、件数、日期范围，12 号浅灰。
///
/// 件数不再是「一行灰字」，而是一颗小胶囊 [chipFill]：数字从文字流里跳出来，
/// 一眼能数。右侧补一段**具体日期**（「11月22日–11月24日」），把「近三日」
/// 这种相对说法变成看得清的日子——两组之间的界线因此不再含糊。
///
/// 整套设计里只有优先级用颜色，所以这里只有灰阶；唯一的例外是「逾期」——那不是
/// 装饰，是**状态**（本来就有橙色的逾期标记），用 [AppColors.overdueMark] 说清。
class TaskGroupHeader extends StatelessWidget {
  const TaskGroupHeader({
    super.key,
    required this.group,
    this.showRange = true,
  });

  final TaskGroup group;

  /// 右边那段日期范围。
  ///
  /// 搜索结果是平铺的（没有分组），那用不着；关掉即可。
  final bool showRange;

  @override
  Widget build(BuildContext context) {
    final range = showRange ? _rangeOf(group.tasks) : null;
    // 逾期是状态，不是分类：给它一点颜色，用户一眼就知道这段要赶紧处理。
    final overdue = group.label == tr('逾期');
    final style = AppColors.themeStyle;
    final family = switch (style) {
      AppThemeStyle.retro || AppThemeStyle.paper => 'serif',
      AppThemeStyle.pixel => 'monospace',
      AppThemeStyle.classic => null,
    };
    final labelStyle = TextStyle(
      fontSize: switch (style) {
        AppThemeStyle.retro => 15,
        AppThemeStyle.paper => 15,
        AppThemeStyle.pixel => 12,
        AppThemeStyle.classic => 14,
      },
      fontWeight: switch (style) {
        AppThemeStyle.paper => FontWeight.w500,
        AppThemeStyle.pixel => FontWeight.w700,
        _ => FontWeight.w700,
      },
      fontFamily: family,
      height: 1.2,
      letterSpacing: switch (style) {
        AppThemeStyle.pixel => 1.1,
        AppThemeStyle.retro => 0.5,
        AppThemeStyle.paper => 0.2,
        AppThemeStyle.classic => 0.2,
      },
      color: overdue
          ? AppColors.overdueMark
          : (style == AppThemeStyle.classic
              ? AppColors.inkSecondary
              : AppColors.ink),
    );
    final rangeStyle = TextStyle(
      fontSize: style == AppThemeStyle.pixel ? 11 : 12,
      fontWeight:
          style == AppThemeStyle.retro ? FontWeight.w600 : FontWeight.w500,
      fontFamily: family,
      fontStyle:
          style == AppThemeStyle.paper ? FontStyle.italic : FontStyle.normal,
      color: AppColors.inkTertiary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final rawLabel = Text(group.label, style: labelStyle);
    final label = style == AppThemeStyle.retro
        ? Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: labelStyle.color!.withValues(alpha: 0.55),
                  width: 1.5,
                ),
              ),
            ),
            padding: const EdgeInsets.only(bottom: 2),
            child: rawLabel,
          )
        : rawLabel;

    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        label,
        const SizedBox(width: 8),
        _countPill(group.tasks.length),
        const Spacer(),
        if (range != null) Text(range, style: rangeStyle),
      ],
    );

    final rule = switch (style) {
      AppThemeStyle.retro => Container(
          height: 2,
          color: AppColors.ink.withValues(alpha: 0.28),
        ),
      AppThemeStyle.paper => Container(
          height: 1,
          color: AppColors.surfaceBorder,
        ),
      AppThemeStyle.pixel => Container(
          height: 2,
          color: AppColors.inkTertiary.withValues(alpha: 0.45),
        ),
      AppThemeStyle.classic => null,
    };

    return Padding(
      // **上方不留内边距**：上方那 8 由它前面那个元素给出——列表顶边、置顶
      // 横幅，或者上一组最后一张卡的 bottom。标题自己再补一格就叠成 16，
      // 和下方的 8 不对称（用户说的「上方下方一律 8」）。
      //
      // 下方留一格（[AppMetrics.rowGap]）：标题 → 它下面第一张卡。
      padding: const EdgeInsets.only(
        left: 4,
        right: 4,
        bottom: AppMetrics.rowGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          row,
          if (rule != null) ...[
            const SizedBox(height: 4),
            rule,
          ],
        ],
      ),
    );
  }

  /// 件数：默认和纸张是圆胶囊；复古是方章；简洁是直角细框。
  Widget _countPill(int count) {
    final style = AppColors.themeStyle;
    final outlined =
        style == AppThemeStyle.paper || style == AppThemeStyle.pixel;
    final radius = switch (style) {
      AppThemeStyle.retro || AppThemeStyle.pixel => 2.0,
      AppThemeStyle.paper || AppThemeStyle.classic => 999.0,
    };
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: outlined ? Colors.transparent : AppColors.chipFill,
        borderRadius: BorderRadius.circular(radius),
        border: outlined
            ? Border.all(
                color: style == AppThemeStyle.pixel
                    ? AppColors.inkTertiary.withValues(alpha: 0.65)
                    : AppColors.surfaceBorder,
                width: 1,
              )
            : null,
      ),
      child: Text(
        '$count',
        style: TextStyle(
          fontSize: style == AppThemeStyle.pixel ? 10 : 11,
          fontWeight: FontWeight.w700,
          height: 1.3,
          color: AppColors.inkMeta,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  /// 这一组任务摊在哪些天里：一天就写一天，跨天写一段范围。
  ///
  /// 没有时间的任务不参与（它们不在任何一组里）。
  static String? _rangeOf(List<TaskItem> tasks) {
    DateTime? first;
    DateTime? last;
    for (final task in tasks) {
      final due = task.dueAt;
      if (due == null) continue;
      final day = DateTime(due.year, due.month, due.day);
      if (first == null || day.isBefore(first)) first = day;
      if (last == null || day.isAfter(last)) last = day;
    }
    if (first == null || last == null) return null;
    if (first == last) return _dayText(first);
    return '${_dayText(first)}–${_dayText(last)}';
  }

  /// 一天写成「11月22日」。用的是现成的词条，不另造格式。
  static String _dayText(DateTime day) => tr('{month}月{day}日', args: {
        'month': '${day.month}',
        'day': '${day.day}',
      });
}

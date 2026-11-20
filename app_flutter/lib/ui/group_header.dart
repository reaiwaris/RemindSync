import 'package:flutter/material.dart';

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
    this.first = false,
  });

  final TaskGroup group;

  /// 右边那段日期范围。
  ///
  /// 搜索结果是平铺的（没有分组），那用不着；关掉即可。
  final bool showRange;

  /// 是不是列表里的**第一组**。
  ///
  /// 第一组上方不需要再空开一段：列表自己已经有顶部内边距（14）和置顶横幅
  /// 后面的那 12，再加标题自己的 12 就成了「逾期上面空一大块」。中间那些组
  /// 才需要这段留白把两组分开。
  final bool first;

  @override
  Widget build(BuildContext context) {
    final range = showRange ? _rangeOf(group.tasks) : null;
    // 逾期是状态，不是分类：给它一点颜色，用户一眼就知道这段要赶紧处理。
    final overdue = group.label == tr('逾期');
    return Padding(
      // 纵向间距只有两种值（见 [AppMetrics.rowGap] / [AppMetrics.groupGap]）：
      //  * 标题与它下面第一张卡：一格（8）；
      //  * 上一组最后一张卡与这个标题：两格（16）。
      // 第一组不再加那两格（见 [first]）——列表顶部已经有一格了。
      padding: EdgeInsets.only(
        left: 4,
        right: 4,
        top: first ? 0 : AppMetrics.groupGap,
        bottom: AppMetrics.rowGap,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            group.label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.2,
              // 中文标题不需要大字距，0.2 只是让「近十五日」这种长一点的
              // 词不至于挤在一起。
              letterSpacing: 0.2,
              color: overdue ? AppColors.overdueMark : AppColors.inkSecondary,
            ),
          ),
          const SizedBox(width: 8),
          _countPill(group.tasks.length),
          const Spacer(),
          if (range != null)
            Text(
              range,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: AppColors.inkTertiary,
                // 等宽数字：几组叠在一起时日期对得齐，不会一行宽一行窄。
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
    );
  }

  /// 件数做成一颗小胶囊：一眼能数出来，不会看漏。
  Widget _countPill(int count) {
    return Container(
      // 最小宽度让「1」和「12」的胶囊看着一样宽，一组一组的更整齐。
      constraints: const BoxConstraints(minWidth: 20),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.chipFill,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          fontSize: 11,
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

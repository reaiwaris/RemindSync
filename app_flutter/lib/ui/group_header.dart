import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'theme.dart';

/// 一组任务的标题：「逾期 3」+ 右边一段日期范围。
///
/// 以前分组标题是 16 号、常规字重、浅灰的字（[AppText.groupHeader]），
/// 混在卡片里几乎看不出来——用户报的就是「今日、近三日这些分类没有那么
/// 清楚」：不知道一段卡片归哪一组，也不知道一组里还剩几件。
///
/// 现在：
///  * 名字加粗一档（w700），一眼能扫到；
///  * 件数做成一颗**小胶囊**，不再是一行灰字（灰色小字容易被当成说明）；
///  * 右边补一段**日期范围**（「11月22日–11月24日」）：把「近三日」这种
///    相对的说法变成具体的日子，两组之间不再含糊。
///
/// 整套设计里只有优先级用颜色，所以这里不颜色，只用字重和灰阶。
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
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 12, bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            group.label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 1.2,
              letterSpacing: 0.1,
              color: AppColors.inkSecondary,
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
              ),
            ),
        ],
      ),
    );
  }

  /// 件数做成一颗小胶囊：一眼能数出来，不会看漏。
  Widget _countPill(int count) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.chipFill,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: AppColors.inkMeta,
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

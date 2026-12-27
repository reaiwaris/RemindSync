import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'app_icons.dart';
import 'round_back_button.dart';
import 'settings_metrics.dart';
import 'settings_screen.dart';
import 'stats_view.dart';
import 'theme.dart';
import 'settings_page_header.dart';

/// The 我的数据 page.
///
/// Everything here is drawn from the task list already in memory — no database
/// query, no charting dependency. The charts are plain widgets and a couple of
/// custom painters, which keeps the page instant to open and offline-friendly.
class DataScreen extends StatefulWidget {
  const DataScreen({super.key, required this.tasks});

  final List<TaskItem> tasks;

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  StatsRange _range = StatsRange.week;
  StatsMetric _metric = StatsMetric.completed;

  @override
  Widget build(BuildContext context) {
    // Colours are read from AppColors, which is not an InheritedWidget, so nothing
    // would otherwise mark this screen dirty when the mode changes. Reading the
    // theme here creates that dependency: a light/dark switch rebuilds the screen
    // and every card on it picks up the new palette.
    Theme.of(context);
    final stats = TaskStats(
      tasks: widget.tasks,
      range: _range,
      metric: _metric,
    );

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        top: false,
        bottom: false,
        // 平板横屏整屏有 1280 宽：一行拉到那么长，图表的标题和数值会隔着
        // 半个屏幕。收在 980 里居中——手机本来就比它窄，一点没变。
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding:
                      EdgeInsets.fromLTRB(20, topInset(context) + 6, 20, 0),
                  child: SettingsPageHeader(
                    backKey: const ValueKey('data_back'),
                    title: tr('统计'),
                    subtitle:
                        tr('基于 {n} 条任务', args: {'n': '${widget.tasks.length}'}),
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                        20, 0, 20, bottomInset(context) + 28),
                    children: [
                      const SizedBox(height: 16),
                      // 「哪些提醒真的排上了」：以前挂在「设置 → 通知」里，那一页现在
                      // 只剩「允许通知 / 测试通知」两项，这个诊断入口挪到数据页。
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          Haptics.select();
                          Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) =>
                                ScheduledRemindersPage(tasks: widget.tasks),
                          ));
                        },
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: AppRadius.card,
                          ),
                          child: Row(
                            children: [
                              // 与设置页各行同一规格：22×22 图标、图标与文字间距 12。
                              AppIcon(
                                AppIcons.bell,
                                size: SettingsMetrics.iconSize,
                                color: AppColors.ink,
                              ),
                              const SizedBox(width: SettingsMetrics.iconGap),
                              Expanded(
                                child: Text(
                                  tr('已排好的提醒'),
                                  style: TextStyle(
                                      fontSize: 14.5, color: AppColors.ink),
                                ),
                              ),
                              Icon(Icons.chevron_right_rounded,
                                  size: 20, color: AppColors.inkTertiary),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      // 先给结论：完成率、已完成、逾期三张并排的卡。
                      StatsFacts(facts: _facts(stats)),
                      const SizedBox(height: 16),
                      StatsSection(
                        title: tr('状态分布'),
                        subtitle: tr('完成、未完成与逾期各占多少'),
                        child: StatsDonut(status: stats.status),
                      ),
                      const SizedBox(height: 16),
                      StatsSection(
                        title: tr('每周哪天最勤快'),
                        subtitle: tr('按完成的那一天算'),
                        child: StatsBars(
                          counts: stats.byWeekday,
                          labels: [
                            tr('一'),
                            tr('二'),
                            tr('三'),
                            tr('四'),
                            tr('五'),
                            tr('六'),
                            tr('日')
                          ],
                          color: AppColors.priorityLow,
                        ),
                      ),
                      const SizedBox(height: 16),
                      StatsSection(
                        title: tr('完成热力图'),
                        subtitle: tr('最近 12 周每天完成了多少'),
                        child: StatsHeatmap(days: stats.heatmap),
                      ),
                      const SizedBox(height: 16),
                      StatsSection(
                        title: tr('完成日历'),
                        subtitle: tr('这个月每天完成了多少'),
                        child: StatsCalendar(
                          days: stats.calendar,
                          month: DateTime(stats.now.year, stats.now.month),
                        ),
                      ),
                      const SizedBox(height: 16),
                      StatsSection(
                        title: tr('待办按优先级'),
                        subtitle: tr('还没做的任务各占多少'),
                        child: Column(
                          children: [
                            for (final priority in Priority.values)
                              StatsBarRow(
                                label: _priorityLabel(priority),
                                value: stats.byPriority[priority] ?? 0,
                                max: stats.byPriority.values.fold<int>(
                                  1,
                                  (a, b) => a > b ? a : b,
                                ),
                                color: _priorityColor(priority),
                              ),
                          ],
                        ),
                      ),
                      if (stats.byTag.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        StatsSection(
                          title: tr('标签分布'),
                          subtitle: tr('数量与完成率'),
                          child: Column(
                            children: [
                              for (final entry in stats.byTag)
                                StatsBarRow(
                                  label: entry.tag,
                                  value: entry.count,
                                  max: stats.byTag.first.count,
                                  color: AppColors.inkSecondary,
                                  trailing: '${(entry.rate * 100).round()}%',
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 六个数字：完成率、完成数、今天、连续天数、平均提前与总数。
  List<StatsFact> _facts(TaskStats stats) {
    final lead = stats.averageLead;
    final leadText = lead == null
        ? '—'
        : lead.inMinutes >= 60
            ? tr('{h} 小时',
                args: {'h': (lead.inMinutes / 60).toStringAsFixed(1)})
            : tr('{m} 分钟', args: {'m': '${lead.inMinutes}'});
    final rateParts = stats.completionRateParts;
    return [
      StatsFact(
        tr('完成率'),
        '${(stats.completionRate * 100).round()}%',
        hint: tr('完成 {done} / 该完成 {due}',
            args: {'done': '${rateParts.done}', 'due': '${rateParts.due}'}),
      ),
      StatsFact(
        stats.metric == StatsMetric.completed ? tr('已完成') : tr('新建'),
        '${stats.counted}',
        hint: tr('最近 {range}', args: {'range': stats.range.label}),
      ),
      StatsFact(
        tr('今天完成'),
        '${stats.completedToday}',
        hint: tr('今天有产出'),
      ),
      StatsFact(
        tr('连续完成'),
        tr('{n} 天', args: {'n': '${stats.streak}'}),
        hint: stats.streak > 0 ? tr('别断了') : tr('今天还没完成'),
      ),
      StatsFact(
        tr('平均提前'),
        leadText,
        hint: tr('比截止时间早多少'),
      ),
      StatsFact(
        tr('任务总数'),
        '${stats.tasks.length}',
        hint: tr('{n} 条还没做', args: {'n': '${stats.open.length}'}),
      ),
    ];
  }

  static String _priorityLabel(Priority priority) {
    switch (priority) {
      case Priority.high:
        return tr('高');
      case Priority.medium:
        return tr('中');
      case Priority.low:
        return tr('低');
      case Priority.none:
        return tr('无');
    }
  }

  static Color _priorityColor(Priority priority) {
    switch (priority) {
      case Priority.high:
        return AppColors.priorityHigh;
      case Priority.medium:
        return AppColors.priorityMedium;
      case Priority.low:
        return AppColors.priorityLow;
      case Priority.none:
        return AppColors.priorityNone;
    }
  }
}

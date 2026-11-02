import 'dart:math' as math;

import '../../l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../model/task.dart';
import 'theme.dart';

/// 统计看多长时间。
enum StatsRange {
  week,
  month,
  all;

  /// 标签走翻译（枚举值本身必须是常量，所以只能在这里算）。
  String get label => switch (this) {
        StatsRange.week => tr('7 天'),
        StatsRange.month => tr('30 天'),
        StatsRange.all => tr('全部'),
      };

  /// 这个区间往前看多少天。
  ///
  /// 「全部」跟桌面端一样看最近 90 天：再往前的完成记录已经太久远，画在图上
  /// 只会把近三个月的形状压扁。
  int get days => switch (this) {
        StatsRange.week => 7,
        StatsRange.month => 30,
        StatsRange.all => 90,
      };

  /// 「全部」时，区间不设下限。
  bool get unlimited => this == StatsRange.all;
}

/// 统计哪一个动作：做完多少，还是新建多少。
enum StatsMetric {
  completed,
  created;

  String get label => switch (this) {
        StatsMetric.completed => tr('完成'),
        StatsMetric.created => tr('新建'),
      };
}

/// 一条统计结论。
class StatsFact {
  const StatsFact(this.label, this.value, {this.hint});
  final String label;
  final String value;

  /// 一行小字，说明这个数字怎么来的。
  final String? hint;
}

/// 从任务列表算出来的统计。
///
/// 所有数字都从内存里的任务算出来：统计页面要能立刻打开，也要在离线时给出
/// 同样的答案。
class TaskStats {
  TaskStats({
    required this.tasks,
    required this.range,
    required this.metric,
    DateTime? now,
  }) : now = now ?? DateTime.now() {
    _compute();
  }

  final List<TaskItem> tasks;
  final StatsRange range;
  final StatsMetric metric;
  final DateTime now;

  /// 区间里完成的任务。
  late final List<TaskItem> completed;

  /// 区间里新建的任务。
  late final List<TaskItem> created;

  /// 还没做完的任务（不算区间，全都是开口的）。
  late final List<TaskItem> open;

  /// 逾期未完成。
  late final List<TaskItem> overdue;

  /// 趋势：每一天的数量，从久到近。
  late final List<({DateTime day, int count})> trend;

  /// 按星期几完成的数量（周一在前）。
  late final List<int> byWeekday;

  /// 按标签：名字、数量、完成率。
  late final List<({String tag, int count, double rate})> byTag;

  /// 按优先级的完成数量。
  late final Map<Priority, int> byPriority;

  /// 一天里每个钟点完成了多少件。
  late final List<int> byHour;

  /// 热力图：每一天完成的量，最后一天是今天。
  late final List<({DateTime day, int count})> heatmap;

  /// 完成日历：这个月每一天完成的量。
  late final List<({DateTime day, int count})> calendar;

  /// 状态分布：完成 / 未完成 / 逾期。
  late final Map<String, int> status;

  DateTime get _cutoff => now.subtract(Duration(days: range.days));

  bool _inRange(DateTime? at) {
    if (at == null) return false;
    if (range.unlimited) return true;
    return !at.isBefore(_cutoff);
  }

  void _compute() {
    // 完成记录有两个来源：
    //  · 一次性任务看 done / completedAt；
    //  · 重复任务的每一次完成存在 completedDays 里（done 仍是 false），
    //    这里按天展开成一条「已完成」，统计才不会漏掉每天完成的事。
    completed = [
      for (final task in tasks)
        if (task.done && _inRange(task.completedAt)) task,
      for (final task in tasks)
        if (task.repeat != RepeatRule.none)
          for (final stamp in task.completedDays)
            if (_inRange(timeOfStamp(stamp)))
              task.copyWith(done: true, completedAt: timeOfStamp(stamp)),
    ];
    created = [
      for (final task in tasks)
        if (_inRange(task.createdAt)) task,
    ];
    open = [
      for (final task in tasks)
        if (!task.done) task
    ];
    overdue = [
      for (final task in open)
        if (task.isOverdue) task
    ];

    status = {
      tr('已完成'): completed.length,
      tr('未完成'): open.length,
      tr('已逾期'): overdue.length,
    };

    // 趋势：区间里的每一天。全部模式看最近 30 天。
    final days = range.days;
    final buckets = <DateTime, int>{};
    for (var i = days - 1; i >= 0; i--) {
      final day =
          DateTime(now.year, now.month, now.day).subtract(Duration(days: i));
      buckets[day] = 0;
    }
    for (final task in completed) {
      final at = task.completedAt;
      if (at == null) continue;
      final day = DateTime(at.year, at.month, at.day);
      if (buckets.containsKey(day)) buckets[day] = buckets[day]! + 1;
    }
    trend = [
      for (final entry in buckets.entries) (day: entry.key, count: entry.value),
    ];

    // 星期分布。
    byWeekday = List<int>.filled(7, 0);
    for (final task in completed) {
      final at = task.completedAt;
      if (at == null) continue;
      byWeekday[at.weekday - 1] += 1;
    }

    // 标签分布与完成率。
    final tagTotal = <String, int>{};
    final tagDone = <String, int>{};
    for (final task in tasks) {
      for (final tag in task.tags) {
        tagTotal[tag] = (tagTotal[tag] ?? 0) + 1;
        if (task.done) tagDone[tag] = (tagDone[tag] ?? 0) + 1;
      }
    }
    final tagEntries = tagTotal.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    byTag = [
      for (final entry in tagEntries)
        (
          tag: entry.key,
          count: entry.value,
          rate: (tagDone[entry.key] ?? 0) / entry.value,
        ),
    ];

    // 优先级分布：跟桌面端一样，看的是还没做的任务按优先级各有多少。
    byPriority = {
      for (final priority in Priority.values)
        priority: open.where((task) => task.priority == priority).length,
    };

    // 完成时段：一天里哪个钟点最容易把事情做完。
    byHour = List<int>.filled(24, 0);
    for (final task in completed) {
      final at = task.completedAt;
      if (at == null) continue;
      byHour[at.hour] += 1;
    }

    // 热力图：最近 12 周。
    final today = DateTime(now.year, now.month, now.day);
    final heatCounts = <DateTime, int>{};
    for (var i = 83; i >= 0; i--) {
      heatCounts[today.subtract(Duration(days: i))] = 0;
    }
    for (final task in completed) {
      final at = task.completedAt;
      if (at == null) continue;
      final day = DateTime(at.year, at.month, at.day);
      if (heatCounts.containsKey(day)) heatCounts[day] = heatCounts[day]! + 1;
    }
    heatmap = [
      for (final entry in heatCounts.entries)
        (day: entry.key, count: entry.value),
    ];

    // 完成日历：这个月。
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    final monthCounts = <int, int>{
      for (var i = 0; i < daysInMonth; i++) i: 0,
    };
    for (final task in completed) {
      final at = task.completedAt;
      if (at == null) continue;
      if (at.year != now.year || at.month != now.month) continue;
      monthCounts[at.day] = (monthCounts[at.day] ?? 0) + 1;
    }
    calendar = [
      for (var i = 1; i <= daysInMonth; i++)
        (day: DateTime(now.year, now.month, i), count: monthCounts[i] ?? 0),
    ];
  }

  /// 当前口径下的数量：完成数或者新建数。
  int get counted =>
      metric == StatsMetric.completed ? completed.length : created.length;

  /// 完成率。
  ///
  /// 分母跟桌面端一致：只算「定了截止时间」的任务——没有截止时间的任务本来
  /// 就无从逾期，除以它等于拿没有deadline的事稀释完成率。
  /// 分子是全部已完成的任务（不限区间：完成率看的是整体的兑现情况）。
  double get completionRate {
    final finished = completed.length;
    final withDue = tasks.where((task) {
      if (task.done) return task.dueAt != null;
      final due = task.dueAt;
      return due != null && due.isBefore(now);
    }).length;
    if (withDue > 0) {
      return (finished / (withDue > finished ? withDue : finished)).clamp(0, 1);
    }
    return finished > 0 ? 1 : 0;
  }

  /// 完成率下面那行小字：「完成了多少 / 该完成多少」。
  ({int done, int due}) get completionRateParts {
    // 用展开后的 completed（含重复任务的每次完成），否则「每天」的任务
    // 完成一个月也只算 1 次，完成率被压得极低。
    final finished = completed.length;
    final withDue = tasks.where((task) {
      if (task.done) return task.dueAt != null;
      final due = task.dueAt;
      return due != null && due.isBefore(now);
    }).length;
    return (done: finished, due: withDue > finished ? withDue : finished);
  }

  /// 今天完成了几件。
  int get completedToday {
    final today = DateTime(now.year, now.month, now.day);
    return completed.where((task) {
      final at = task.completedAt;
      if (at == null) return false;
      return at.year == today.year &&
          at.month == today.month &&
          at.day == today.day;
    }).length;
  }

  /// 连续完成了多少天。
  ///
  /// 今天还没完成不算断：从昨天往前数；昨天也没完成才真的断了。
  int get streak {
    final today = DateTime(now.year, now.month, now.day);
    final days = {for (final task in completed) _day(task.completedAt)};
    var count = 0;
    var cursor =
        days.contains(today) ? today : today.subtract(const Duration(days: 1));
    while (days.contains(cursor)) {
      count += 1;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return count;
  }

  /// 平均提前多久完成（分钟）。没有截止时间的任务不参与。
  Duration? get averageLead {
    final leads = <int>[];
    for (final task in completed) {
      final due = task.dueAt;
      final at = task.completedAt;
      if (due == null || at == null) continue;
      leads.add(due.difference(at).inMinutes);
    }
    if (leads.isEmpty) return null;
    final sum = leads.fold<int>(0, (a, b) => a + b);
    return Duration(minutes: (sum / leads.length).round());
  }

  static DateTime _day(DateTime? at) =>
      at == null ? DateTime(0) : DateTime(at.year, at.month, at.day);

  /// 口径下的那一个数字叫什么。
  String get metricLabel => metric == StatsMetric.completed ? tr('完成') : tr('新建');
}

/// 统计页用的零件。
class StatsSection extends StatelessWidget {
  const StatsSection(
      {super.key, required this.title, required this.child, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: AppText.bodyStrong),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle!,
                style: TextStyle(fontSize: 12.5, color: AppColors.inkTertiary)),
          ],
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// 区间与口径的切换。
class StatsSwitcher extends StatelessWidget {
  const StatsSwitcher({
    super.key,
    required this.range,
    required this.metric,
    required this.onRange,
    required this.onMetric,
  });

  final StatsRange range;
  final StatsMetric metric;
  final ValueChanged<StatsRange> onRange;
  final ValueChanged<StatsMetric> onMetric;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Segmented<StatsRange>(
          values: StatsRange.values,
          current: range,
          labelOf: (value) => value.label,
          onChanged: onRange,
        ),
        const SizedBox(height: 8),
        _Segmented<StatsMetric>(
          values: StatsMetric.values,
          current: metric,
          labelOf: (value) => value.label,
          onChanged: onMetric,
        ),
      ],
    );
  }
}

class _Segmented<T> extends StatelessWidget {
  const _Segmented({
    required this.values,
    required this.current,
    required this.labelOf,
    required this.onChanged,
  });

  final List<T> values;
  final T current;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.control,
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Row(
        children: [
          for (final value in values)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(value),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color:
                        value == current ? AppColors.ink : Colors.transparent,
                    borderRadius: AppRadius.card,
                  ),
                  child: Center(
                    child: Text(
                      labelOf(value),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: value == current
                            ? AppColors.page
                            : AppColors.inkSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 六个数字，摆成两列三行。
class StatsFacts extends StatelessWidget {
  const StatsFacts({super.key, required this.facts});

  final List<StatsFact> facts;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var row = 0; row * 2 < facts.length; row++) ...[
          if (row > 0) const SizedBox(height: 10),
          // IntrinsicHeight 让两张卡片一样高：高度不定时 stretch 会报错。
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _FactTile(fact: facts[row * 2])),
                const SizedBox(width: 10),
                Expanded(
                  child: facts.length > row * 2 + 1
                      ? _FactTile(fact: facts[row * 2 + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _FactTile extends StatelessWidget {
  const _FactTile({required this.fact});

  final StatsFact fact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.onInk,
        borderRadius: AppRadius.card,
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(fact.label,
              style: TextStyle(fontSize: 12.5, color: AppColors.inkSecondary)),
          const SizedBox(height: 4),
          Text(
            fact.value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          if (fact.hint != null) ...[
            const SizedBox(height: 2),
            Text(
              fact.hint!,
              style: TextStyle(fontSize: 11.5, color: AppColors.inkTertiary),
            ),
          ],
        ],
      ),
    );
  }
}

/// 状态分布的环形图。
class StatsDonut extends StatelessWidget {
  const StatsDonut({super.key, required this.status});

  final Map<String, int> status;

  @override
  Widget build(BuildContext context) {
    final total = status.values.fold<int>(0, (a, b) => a + b);
    return SizedBox(
      height: 132,
      child: Row(
        children: [
          SizedBox(
            width: 132,
            height: 132,
            child: CustomPaint(
              painter: _DonutPainter(
                values: status.values.toList(),
                colors: [
                  AppColors.priorityLow,
                  AppColors.inkSecondary,
                  AppColors.overdueMark,
                ],
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$total',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    Text(
                      tr('条任务'),
                      style: TextStyle(
                          fontSize: 11.5, color: AppColors.inkTertiary),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < status.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: [
                              AppColors.priorityLow,
                              AppColors.inkSecondary,
                              AppColors.overdueMark,
                            ][i],
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            status.keys.elementAt(i),
                            style: TextStyle(
                                fontSize: 13, color: AppColors.inkSecondary),
                          ),
                        ),
                        Text(
                          '${status.values.elementAt(i)}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter({required this.values, required this.colors});

  final List<int> values;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<int>(0, (a, b) => a + b);
    final rect = Rect.fromLTWH(
      0,
      0,
      size.width,
      size.height,
    ).deflate(size.width * 0.14);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.13
      ..strokeCap = StrokeCap.butt;

    if (total == 0) {
      paint.color = AppColors.divider;
      canvas.drawArc(rect, 0, math.pi * 2, false, paint);
      return;
    }

    var start = -math.pi / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * math.pi * 2;
      paint.color = colors[i % colors.length];
      canvas.drawArc(rect, start, sweep, false, paint);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.colors != colors;
}

/// 一排竖着的柱子：趋势与星期分布都用它。
class StatsBars extends StatelessWidget {
  const StatsBars({
    super.key,
    required this.counts,
    required this.labels,
    this.height = 96,
    this.color,
  });

  final List<int> counts;
  final List<String> labels;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final max = counts.fold<int>(1, (a, b) => a > b ? a : b);
    // 柱子最高只能占剩下的高度：上面是数字，下面是日期，两边都得留地方。
    final barMax = math.max(3.0, height - 30);
    return SizedBox(
      height: height + 26,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < counts.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      '${counts[i]}',
                      style: TextStyle(fontSize: 9.5, color: AppColors.inkMeta),
                    ),
                    const SizedBox(height: 3),
                    Container(
                      height: math.max(3.0, barMax * counts[i] / max),
                      decoration: BoxDecoration(
                        color: counts[i] == 0
                            ? AppColors.divider
                            : (color ?? AppColors.ink),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      labels[i],
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style:
                          TextStyle(fontSize: 9, color: AppColors.inkTertiary),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 一行分布：名字、条、数值。
class StatsBarRow extends StatelessWidget {
  const StatsBarRow({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    required this.color,
    this.trailing,
  });

  final String label;
  final int value;
  final int max;
  final Color color;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          SizedBox(
            width: 62,
            child: Text(label,
                style: TextStyle(fontSize: 13, color: AppColors.ink)),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: max == 0 ? 0 : value / max,
                minHeight: 6,
                backgroundColor: AppColors.divider,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 46,
            child: Text(
              trailing ?? '$value',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12.5, color: AppColors.inkSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

/// 热力图：最近 12 周，每天的完成量。
class StatsHeatmap extends StatelessWidget {
  const StatsHeatmap({super.key, required this.days});

  final List<({DateTime day, int count})> days;

  @override
  Widget build(BuildContext context) {
    final max = days.fold<int>(1, (a, b) => b.count > a ? b.count : a);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var row = 0; row * 7 < days.length; row++) ...[
          if (row > 0) const SizedBox(height: 3),
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: Container(
                    height: 13,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: BoxDecoration(
                      color: _color(days[row * 7 + col].count, max),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            Text(tr('少'),
                style: TextStyle(fontSize: 10.5, color: AppColors.inkTertiary)),
            const SizedBox(width: 6),
            for (final step in [0.0, 0.25, 0.5, 0.75, 1.0])
              Container(
                width: 13,
                height: 13,
                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                decoration: BoxDecoration(
                  color: _color((step * max).round(), max),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            const SizedBox(width: 6),
            Text(tr('多'),
                style: TextStyle(fontSize: 10.5, color: AppColors.inkTertiary)),
            const Spacer(),
            Text(
              tr('最近 12 周'),
              style: TextStyle(fontSize: 10.5, color: AppColors.inkTertiary),
            ),
          ],
        ),
      ],
    );
  }

  Color _color(int count, int max) {
    if (count == 0) return AppColors.divider;
    final ratio = (count / max).clamp(0.15, 1.0);
    return Color.lerp(
      AppColors.priorityLow.withValues(alpha: 0.35),
      AppColors.priorityLow,
      ratio,
    )!;
  }
}

/// 完成日历：这个月的每一天。
class StatsCalendar extends StatelessWidget {
  const StatsCalendar({super.key, required this.days, required this.month});

  final List<({DateTime day, int count})> days;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final max = days.fold<int>(1, (a, b) => b.count > a ? b.count : a);
    // 这个月的第一天是星期几：周一开头，前面空出来。
    final leading = month.weekday - 1;
    return Column(
      children: [
        Row(
          children: [
            for (final label in [tr('一'), tr('二'), tr('三'), tr('四'), tr('五'), tr('六'), tr('日')])
              Expanded(
                child: Center(
                  child: Text(
                    label,
                    style:
                        TextStyle(fontSize: 11, color: AppColors.inkTertiary),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        for (var row = 0; row * 7 < leading + days.length; row++) ...[
          if (row > 0) const SizedBox(height: 4),
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final index = row * 7 + col - leading;
                      if (index < 0 || index >= days.length) {
                        return const SizedBox(height: 34);
                      }
                      final entry = days[index];
                      final isToday = entry.day.year == DateTime.now().year &&
                          entry.day.month == DateTime.now().month &&
                          entry.day.day == DateTime.now().day;
                      return Container(
                        height: 34,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: entry.count == 0
                              ? AppColors.page
                              : Color.lerp(
                                  AppColors.priorityLow.withValues(alpha: 0.3),
                                  AppColors.priorityLow,
                                  (entry.count / max).clamp(0.2, 1.0),
                                ),
                          borderRadius: AppRadius.card,
                          border: isToday
                              ? Border.all(color: AppColors.ink, width: 1.2)
                              : null,
                        ),
                        child: Center(
                          child: Text(
                            '${entry.day.day}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight:
                                  isToday ? FontWeight.w700 : FontWeight.w400,
                              color: entry.count == 0
                                  ? AppColors.inkSecondary
                                  : AppColors.page,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'calendar_timeline.dart';
import 'haptics.dart';
import 'theme.dart';

/// 首页的时间轴形态：顶部是本周日期条，下面按天左右滑动；每一天按 24 小时
/// 纵轴排列任务。手势、拖动和编辑都交给 [CalendarTimelineView]。
class HomeTimeline extends StatefulWidget {
  const HomeTimeline({
    super.key,
    required this.tasks,
    required this.selectedDay,
    required this.onDayChanged,
    required this.onEdit,
    required this.onTaskTimeChanged,
  });

  final List<TaskItem> tasks;
  final DateTime selectedDay;
  final ValueChanged<DateTime> onDayChanged;
  final ValueChanged<TaskItem> onEdit;
  final ValueChanged<TaskItem> onTaskTimeChanged;

  @override
  State<HomeTimeline> createState() => _HomeTimelineState();
}

class _HomeTimelineState extends State<HomeTimeline> {
  static const int _basePage = 10000;

  late final DateTime _anchor;
  late final PageController _controller;
  late DateTime _day;

  static DateTime _dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  static bool _sameDate(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  void initState() {
    super.initState();
    _anchor = _dateOnly(widget.selectedDay);
    _day = _anchor;
    _controller = PageController(
      initialPage:
          _basePage + _dateOnly(widget.selectedDay).difference(_anchor).inDays,
    );
  }

  @override
  void didUpdateWidget(covariant HomeTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = _dateOnly(widget.selectedDay);
    if (!_sameDate(incoming, _day)) {
      _day = incoming;
      final page = _basePage + incoming.difference(_anchor).inDays;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients) return;
        _controller.animateToPage(
          page,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goToDay(DateTime day) {
    Haptics.select();
    final target = _dateOnly(day);
    if (_sameDate(target, _day)) return;
    widget.onDayChanged(target);
    setState(() => _day = target);
    final page = _basePage + target.difference(_anchor).inDays;
    if (_controller.hasClients) {
      _controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  TaskItem _occurrence(TaskItem task, DateTime day) {
    if (task.repeat == RepeatRule.none) return task;
    final due = task.dueAt;
    final at = due == null
        ? null
        : DateTime(day.year, day.month, day.day, due.hour, due.minute);
    final done = isCompletedOn(task, day);
    return task.copyWith(
      dueAt: at,
      done: done,
      completedAt: done ? at : null,
      clearCompletedAt: !done,
    );
  }

  List<CalendarTimelineTask> _entries(DateTime day) {
    final entries = <CalendarTimelineTask>[];
    for (final original in widget.tasks) {
      if (!occursOn(original, day)) continue;
      final occurrence = _occurrence(original, day);
      final start = occurrence.dueAt;
      final originalDuration = original.dueAt != null &&
              original.dueEnd != null &&
              original.dueEnd!.isAfter(original.dueAt!)
          ? original.dueEnd!.difference(original.dueAt!)
          : const Duration(hours: 1);
      final end = start == null ? null : start.add(originalDuration);
      final display = occurrence.copyWith(dueAt: start, dueEnd: end);
      entries.add(CalendarTimelineTask(
        task: display,
        done: original.done ||
            (original.repeat != RepeatRule.none &&
                isCompletedOn(original, day)),
        onTap: () => widget.onEdit(original),
        onTimeChanged: (range) {
          if (original.repeat == RepeatRule.none || original.dueAt == null) {
            widget.onTaskTimeChanged(
              original.copyWith(dueAt: range.start, dueEnd: range.end),
            );
            return;
          }
          final base = original.dueAt!;
          DateTime adjust(DateTime value) => DateTime(
                base.year,
                base.month,
                base.day,
                value.hour,
                value.minute,
              );
          widget.onTaskTimeChanged(
            original.copyWith(
              dueAt: adjust(range.start),
              dueEnd: adjust(range.end),
            ),
          );
        },
      ));
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final weekStart = _day.subtract(Duration(days: _day.weekday - 1));
    final today = _dateOnly(DateTime.now());
    final weekdayLabels = [
      tr('一'),
      tr('二'),
      tr('三'),
      tr('四'),
      tr('五'),
      tr('六'),
      tr('日'),
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          child: Row(
            children: [
              Text(
                tr('本周'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const Spacer(),
              Text(
                '${weekStart.month}.${weekStart.day} - '
                '${weekStart.add(const Duration(days: 6)).month}.${weekStart.add(const Duration(days: 6)).day}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkTertiary,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: _WeekdayCell(
                    key: ValueKey(
                        'home_day_${weekStart.add(Duration(days: i)).toIso8601String()}'),
                    day: weekStart.add(Duration(days: i)),
                    weekdayLabel: weekdayLabels[i],
                    selected: _sameDate(weekStart.add(Duration(days: i)), _day),
                    today: _sameDate(weekStart.add(Duration(days: i)), today),
                    onTap: () {
                      _goToDay(weekStart.add(Duration(days: i)));
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: PageView.builder(
            controller: _controller,
            physics: const PageScrollPhysics(),
            onPageChanged: (page) {
              final day = _anchor.add(Duration(days: page - _basePage));
              if (_sameDate(day, _day)) return;
              setState(() => _day = day);
              widget.onDayChanged(day);
            },
            itemBuilder: (context, page) {
              final day = _anchor.add(Duration(days: page - _basePage));
              final entries = _entries(day);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: CalendarTimelineView(
                  day: day,
                  tasks: entries,
                  bottomPadding: contentBottomPadding(context),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _WeekdayCell extends StatelessWidget {
  const _WeekdayCell({
    super.key,
    required this.day,
    required this.weekdayLabel,
    required this.selected,
    required this.today,
    required this.onTap,
  });

  final DateTime day;
  final String weekdayLabel;
  final bool selected;
  final bool today;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.priorityLow;
    final ink = selected
        ? AppColors.onInk
        : today
            ? accent
            : AppColors.ink;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 58,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.ink
              : today
                  ? accent.withValues(alpha: AppColors.isDark ? 0.22 : 0.12)
                  : Colors.transparent,
          borderRadius: AppRadius.control,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              weekdayLabel,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: ink.withValues(alpha: 0.75),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${day.day}',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
            const SizedBox(height: 2),
            if (today)
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: selected ? AppColors.onInk : accent,
                  shape: BoxShape.circle,
                ),
              )
            else
              const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

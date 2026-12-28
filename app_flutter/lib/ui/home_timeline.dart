import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'background.dart';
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
    this.focusTaskId,
    this.focusTaskEpoch = 0,
  });

  final List<TaskItem> tasks;
  final DateTime selectedDay;
  final ValueChanged<DateTime> onDayChanged;
  final ValueChanged<TaskItem> onEdit;
  final ValueChanged<TaskItem> onTaskTimeChanged;

  /// 从逾期提醒跳进来时，要滚到并闪一下的那张卡。
  final String? focusTaskId;
  final int focusTaskEpoch;

  @override
  State<HomeTimeline> createState() => _HomeTimelineState();
}

class _HomeTimelineState extends State<HomeTimeline> {
  static const int _basePage = 10000;
  static const double _headerHeight = 80;

  late final DateTime _anchor;
  late final PageController _controller;
  late DateTime _day;
  bool _interactionActive = false;
  int _resetToken = 0;
  int _focusEpoch = 0;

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
      if (_sameDate(incoming, _dateOnly(DateTime.now()))) {
        _focusEpoch++;
      }
      _resetToken++;
      _interactionActive = false;
      final page = _basePage + incoming.difference(_anchor).inDays;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients) return;
        _controller.jumpToPage(page);
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _cancelInteraction() {
    if (!_interactionActive) return;
    setState(() {
      _interactionActive = false;
      _resetToken++;
    });
  }

  void _onInteractionChanged(bool active) {
    if (_interactionActive == active) return;
    setState(() => _interactionActive = active);
  }

  void _goToDay(DateTime day) {
    Haptics.select();
    final target = _dateOnly(day);
    if (_sameDate(target, _day)) return;
    final today = _sameDate(target, _dateOnly(DateTime.now()));
    setState(() {
      _day = target;
      _resetToken++;
      _interactionActive = false;
      if (today) _focusEpoch++;
    });
    widget.onDayChanged(target);
    final page = _basePage + target.difference(_anchor).inDays;
    if (_controller.hasClients) {
      // 点哪天就立刻到哪天，不穿过中间几天。
      _controller.jumpToPage(page);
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

  /// 周条上每天的圆点：最多三颗，按未完成优先、优先级高到低，
  /// 已完成的用灰点保留「这天做过事」的痕迹。
  List<Color> _dotColors(DateTime day) {
    final open = <TaskItem>[];
    final done = <TaskItem>[];
    for (final task in widget.tasks) {
      if (!occursOn(task, day)) continue;
      final finished = task.done ||
          (task.repeat != RepeatRule.none && isCompletedOn(task, day));
      (finished ? done : open).add(task);
    }
    open.sort((a, b) => a.priority.index.compareTo(b.priority.index));
    final colors = <Color>[];
    for (final task in open) {
      if (colors.length >= 3) break;
      colors.add(_priorityColor(task.priority));
    }
    for (var i = 0; i < done.length && colors.length < 3; i++) {
      colors.add(AppColors.inkMeta);
    }
    return colors;
  }

  static Color _priorityColor(Priority priority) => switch (priority) {
        Priority.high => AppColors.priorityHigh,
        Priority.medium => AppColors.priorityMedium,
        Priority.low => AppColors.priorityLow,
        Priority.none => AppColors.priorityNone,
      };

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

    final header = SizedBox(
      height: _headerHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: TopScrollEdge(headerHeight: _headerHeight),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: _WeekdayCell(
                      key: ValueKey(
                          'home_day_${weekStart.add(Duration(days: i)).toIso8601String()}'),
                      day: weekStart.add(Duration(days: i)),
                      weekdayLabel: weekdayLabels[i],
                      selected:
                          _sameDate(weekStart.add(Duration(days: i)), _day),
                      today: _sameDate(weekStart.add(Duration(days: i)), today),
                      dotColors: _dotColors(weekStart.add(Duration(days: i))),
                      onTap: () {
                        _goToDay(weekStart.add(Duration(days: i)));
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    return PopScope(
      canPop: !_interactionActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancelInteraction();
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: PageView.builder(
              controller: _controller,
              physics: _interactionActive
                  ? const NeverScrollableScrollPhysics()
                  : const _DeliberatePageScrollPhysics(),
              onPageChanged: (page) {
                final day = _anchor.add(Duration(days: page - _basePage));
                if (_sameDate(day, _day)) return;
                setState(() {
                  _resetToken++;
                  _interactionActive = false;
                  _day = day;
                  if (_sameDate(day, _dateOnly(DateTime.now()))) {
                    _focusEpoch++;
                  }
                });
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
                    topPadding: _headerHeight + 12,
                    bottomPadding: contentBottomPadding(context),
                    focusOnNow: _sameDate(day, today),
                    focusEpoch: _focusEpoch,
                    resetToken: _resetToken,
                    onInteractionChanged: _onInteractionChanged,
                    focusTaskId: _sameDate(day, widget.selectedDay)
                        ? widget.focusTaskId
                        : null,
                    focusTaskEpoch: _sameDate(day, widget.selectedDay)
                        ? widget.focusTaskEpoch
                        : 0,
                  ),
                );
              },
            ),
          ),
          Positioned(top: 0, left: 0, right: 0, child: header),
        ],
      ),
    );
  }
}

/// 左右切换要足够明显：先横向移动一段、再甩动才翻页，降低上下滚动时的误触。
class _DeliberatePageScrollPhysics extends PageScrollPhysics {
  const _DeliberatePageScrollPhysics({super.parent});

  @override
  double get dragStartDistanceMotionThreshold => 36;

  @override
  double get minFlingVelocity => 450;

  @override
  _DeliberatePageScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _DeliberatePageScrollPhysics(parent: buildParent(ancestor));
  }
}

class _WeekdayCell extends StatelessWidget {
  const _WeekdayCell({
    super.key,
    required this.day,
    required this.weekdayLabel,
    required this.selected,
    required this.today,
    required this.dotColors,
    required this.onTap,
  });

  final DateTime day;
  final String weekdayLabel;
  final bool selected;
  final bool today;
  final List<Color> dotColors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? AppColors.onInk : AppColors.ink;
    final todayBackground =
        AppColors.inkTertiary.withValues(alpha: AppColors.isDark ? 0.24 : 0.14);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 58,
        margin: EdgeInsets.zero,
        decoration: BoxDecoration(
          color: selected
              ? AppColors.ink
              : today
                  ? todayBackground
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
            const SizedBox(height: 3),
            SizedBox(
              height: 6,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < dotColors.length && i < 3; i++)
                    Container(
                      key: ValueKey('home_dot_${day.toIso8601String()}_$i'),
                      width: 4,
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppColors.onInk.withValues(alpha: 0.82)
                            : dotColors[i],
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

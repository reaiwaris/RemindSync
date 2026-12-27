import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'theme.dart';

/// 时间轴上的一条任务：标题、时刻、颜色和点击动作。
class CalendarTimelineTask {
  const CalendarTimelineTask({
    required this.task,
    required this.done,
    required this.onTap,
  });

  final TaskItem task;
  final bool done;
  final VoidCallback onTap;
}

/// 日历的时间轴视图：24 小时纵向时间线，任务按时刻落成卡片；
/// 同一时间段的任务自动并排，不互相盖住。
class CalendarTimelineView extends StatelessWidget {
  const CalendarTimelineView({
    super.key,
    required this.day,
    required this.tasks,
    this.bottomPadding = 24,
  });

  final DateTime day;
  final List<CalendarTimelineTask> tasks;
  final double bottomPadding;

  static const double _hourHeight = 64;
  static const double _labelWidth = 56;
  static const double _dayHeight = 24 * _hourHeight;

  static int _minutesOf(DateTime time) => time.hour * 60 + time.minute;

  static Color _priorityColor(Priority priority) => switch (priority) {
        Priority.high => AppColors.priorityHigh,
        Priority.medium => AppColors.priorityMedium,
        Priority.low => AppColors.priorityLow,
        Priority.none => AppColors.priorityNone,
      };

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    final allDay = <CalendarTimelineTask>[];
    final timed = <_TimelineBlock>[];
    for (final item in tasks) {
      final due = item.task.dueAt;
      if (due == null || item.task.isAllDay) {
        allDay.add(item);
        continue;
      }
      final start = _minutesOf(due);
      // 任务模型没有结束时间，按一小时展示；重叠任务会并排。
      timed.add(_TimelineBlock(item: item, start: start, end: start + 60));
    }
    timed.sort((a, b) => a.start.compareTo(b.start));
    _packColumns(timed);

    final now = DateTime.now();
    final isToday = _sameDay(day, now);
    final nowTop = isToday ? _minutesOf(now) / 60 * _hourHeight : null;
    final accent = AppColors.priorityLow;

    return ListView(
      padding: EdgeInsets.only(top: 4, bottom: bottomPadding),
      physics: const ClampingScrollPhysics(),
      children: [
        if (allDay.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('全天'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkTertiary,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in allDay) _TimelineChip(item: item),
                  ],
                ),
              ],
            ),
          ),
        SizedBox(
          height: _dayHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final areaWidth =
                  math.max(0.0, constraints.maxWidth - _labelWidth - 12);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  for (var hour = 0; hour < 24; hour++)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: hour * _hourHeight,
                      height: _hourHeight,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: _labelWidth,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                '${hour.toString().padLeft(2, '0')}:00',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.inkTertiary,
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Container(
                              height: 1,
                              color: AppColors.divider,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (nowTop != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: nowTop,
                      child: Row(
                        children: [
                          Container(
                            width: _labelWidth,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 2),
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: AppRadius.control,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.onInk,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Container(height: 2, color: accent),
                          ),
                        ],
                      ),
                    ),
                  for (final block in timed)
                    Positioned(
                      top: block.start / 60 * _hourHeight + 2,
                      left: _labelWidth +
                          block.column * (areaWidth / block.columns) +
                          4,
                      width: math.max(
                        0.0,
                        (areaWidth / block.columns) - 8,
                      ),
                      height: math.max(
                        38.0,
                        (block.end - block.start) / 60 * _hourHeight - 4,
                      ),
                      child: _TimelineBlockCard(block: block),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// 把互相重叠的任务分到不同列，形成 ColorOS 那种并排时间块。
  static void _packColumns(List<_TimelineBlock> blocks) {
    var i = 0;
    while (i < blocks.length) {
      var clusterEnd = blocks[i].end;
      var j = i + 1;
      while (j < blocks.length && blocks[j].start < clusterEnd) {
        clusterEnd = math.max(clusterEnd, blocks[j].end);
        j++;
      }
      final cluster = blocks.sublist(i, j);
      final columnEnds = <int>[];
      for (final block in cluster) {
        var column = columnEnds.indexWhere((end) => end <= block.start);
        if (column < 0) {
          column = columnEnds.length;
          columnEnds.add(block.end);
        } else {
          columnEnds[column] = block.end;
        }
        block.column = column;
      }
      for (final block in cluster) {
        block.columns = columnEnds.length;
      }
      i = j;
    }
  }
}

class _TimelineBlock {
  _TimelineBlock({
    required this.item,
    required this.start,
    required this.end,
  });

  final CalendarTimelineTask item;
  final int start;
  final int end;
  int column = 0;
  int columns = 1;
}

class _TimelineBlockCard extends StatelessWidget {
  const _TimelineBlockCard({required this.block});

  final _TimelineBlock block;

  @override
  Widget build(BuildContext context) {
    final item = block.item;
    final task = item.task;
    final color = CalendarTimelineView._priorityColor(task.priority);
    final start = task.dueAt!;
    final end = start.add(const Duration(hours: 1));
    String two(int n) => n.toString().padLeft(2, '0');
    final time =
        '${two(start.hour)}:${two(start.minute)} - ${two(end.hour)}:${two(end.minute)}';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: item.onTap,
      child: Opacity(
        opacity: item.done ? 0.55 : 1,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: AppRadius.control,
            border: Border(left: BorderSide(color: color, width: 3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                task.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  decoration: item.done ? TextDecoration.lineThrough : null,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                time,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.inkSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimelineChip extends StatelessWidget {
  const _TimelineChip({required this.item});

  final CalendarTimelineTask item;

  @override
  Widget build(BuildContext context) {
    final task = item.task;
    final color = CalendarTimelineView._priorityColor(task.priority);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: item.onTap,
      child: Opacity(
        opacity: item.done ? 0.55 : 1,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: AppRadius.control,
            border: Border(left: BorderSide(color: color, width: 3)),
          ),
          child: Text(
            task.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              decoration: item.done ? TextDecoration.lineThrough : null,
              color: AppColors.ink,
            ),
          ),
        ),
      ),
    );
  }
}

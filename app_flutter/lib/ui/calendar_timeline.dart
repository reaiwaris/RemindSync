import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/license.dart';
import '../data/platform_caps.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'app_icons.dart';
import 'haptics.dart';
import 'theme.dart';

/// 时间轴上的一条任务：标题、时刻、颜色和交互。
class CalendarTimelineTask {
  const CalendarTimelineTask({
    required this.task,
    required this.done,
    required this.onTap,
    this.onTimeChanged,
  });

  final TaskItem task;
  final bool done;
  final VoidCallback onTap;

  /// 拖动/拉长结束后的新起止时刻（已按 15 分钟对齐）。
  final ValueChanged<({DateTime start, DateTime end})>? onTimeChanged;
}

enum _DragMode { move, top, bottom }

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
  List<_TimelineSegment> segments = const [];
}

/// 一块任务卡片在某个时间段里的列位置。宽卡在没人重叠时会变回整行；
/// 被别的任务挤到边上的时间段才会变窄。同一任务可以有多段，视觉上连成一张卡。
class _TimelineSegment {
  _TimelineSegment({
    required this.block,
    required this.index,
    required this.start,
    required this.end,
    required this.column,
    required this.columns,
  });

  final _TimelineBlock block;
  final int index;
  final int start;
  final int end;
  int column;
  int columns;
  bool isFirst = false;
  bool isLast = false;
  bool showContent = false;
}

/// 日历/首页的时间轴日视图：24 小时纵向时间线，任务按时刻落成卡片；
/// 同一时间段的任务自动并排。
class CalendarTimelineView extends StatefulWidget {
  const CalendarTimelineView({
    super.key,
    required this.day,
    required this.tasks,
    this.bottomPadding = 24,
    this.topPadding = 4,
    this.focusOnNow = false,
    this.focusEpoch = 0,
    this.resetToken = 0,
    this.onInteractionChanged,
  });

  final DateTime day;
  final List<CalendarTimelineTask> tasks;
  final double bottomPadding;

  /// 时间轴内容顶部留白（首页的周条会盖在上面）。
  final double topPadding;

  /// 选中的是今天时，把当前时间线滚到视野里。
  final bool focusOnNow;
  final int focusEpoch;

  /// 外部（返回键/点其他天）要求退出拖动状态时递增。
  final int resetToken;

  /// 拖动/拉长开始时告诉首页：这段时间不要横向切天。
  final ValueChanged<bool>? onInteractionChanged;

  @override
  State<CalendarTimelineView> createState() => _CalendarTimelineViewState();
}

class _CalendarTimelineViewState extends State<CalendarTimelineView> {
  static const double _hourHeight = 72;
  static const double _labelWidth = 48;
  static const double _dayHeight = 24 * _hourHeight;
  static const double _snapMinutes = 15;

  final ScrollController _scroll = ScrollController();
  bool _dragging = false;
  String? _selectedId;
  String? _dragId;
  _DragMode? _dragMode;
  double _dragStartY = 0;
  int _dragStartStart = 0;
  int _dragStartEnd = 0;
  int? _previewStart;
  int? _previewEnd;

  @override
  void initState() {
    super.initState();
    if (widget.focusOnNow) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNow());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CalendarTimelineView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetToken != widget.resetToken) {
      _cancelInteraction();
    }
    if (widget.focusOnNow &&
        (!oldWidget.focusOnNow || oldWidget.focusEpoch != widget.focusEpoch)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNow());
    }
    if (_selectedId != null &&
        !widget.tasks.any((item) => item.task.id == _selectedId)) {
      _selectedId = null;
    }
    if (_dragId != null &&
        !widget.tasks.any((item) => item.task.id == _dragId)) {
      _dragId = null;
      _previewStart = null;
      _previewEnd = null;
    }
  }

  static int _minutesOf(DateTime time) => time.hour * 60 + time.minute;

  static Color _priorityColor(Priority priority) => switch (priority) {
        Priority.high => AppColors.priorityHigh,
        Priority.medium => AppColors.priorityMedium,
        Priority.low => AppColors.priorityLow,
        Priority.none => AppColors.priorityNone,
      };

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  void _scrollToNow() {
    if (!mounted || !_scroll.hasClients) return;
    final now = DateTime.now();
    final minutes = now.hour * 60 + now.minute;
    final top = widget.topPadding + minutes / 60 * _hourHeight;
    final viewport = _scroll.position.viewportDimension;
    final target = (top - viewport * 0.35)
        .clamp(0.0, _scroll.position.maxScrollExtent)
        .toDouble();
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _cancelInteraction() {
    if (_selectedId == null && _dragId == null) return;
    final wasDragging = _dragging;
    if (mounted) {
      setState(() {
        _selectedId = null;
        _dragId = null;
        _dragMode = null;
        _previewStart = null;
        _previewEnd = null;
      });
    }
    if (wasDragging) {
      _dragging = false;
      widget.onInteractionChanged?.call(false);
    }
  }

  int _startOf(CalendarTimelineTask item) {
    final due = item.task.dueAt;
    if (due == null) return 0;
    return _minutesOf(due);
  }

  int _endOf(CalendarTimelineTask item) {
    final start = _startOf(item);
    final due = item.task.dueAt!;
    final end = item.task.dueEnd;
    if (end == null || !end.isAfter(due)) {
      return math.min(24 * 60, start + 60);
    }
    final midnight = DateTime(due.year, due.month, due.day);
    final minutes = end.difference(midnight).inMinutes;
    return minutes > start
        ? minutes.clamp(0, 24 * 60).toInt()
        : math.min(24 * 60, start + 60);
  }

  void _select(String id) {
    setState(() => _selectedId = id);
  }

  void _beginDrag(String id, _DragMode mode, double globalY) {
    final item = widget.tasks.firstWhere((entry) => entry.task.id == id);
    Haptics.medium();
    if (!_dragging) {
      _dragging = true;
      widget.onInteractionChanged?.call(true);
    }
    setState(() {
      _selectedId = id;
      _dragId = id;
      _dragMode = mode;
      _dragStartY = globalY;
      _dragStartStart = _startOf(item);
      _dragStartEnd = _endOf(item);
      _previewStart = _dragStartStart;
      _previewEnd = _dragStartEnd;
    });
  }

  void _updateDrag(double globalY) {
    if (_dragId == null || _dragMode == null) return;
    final mode = _dragMode!;
    final rawDelta = (globalY - _dragStartY) / _hourHeight * 60;
    final delta = (rawDelta / _snapMinutes).round() * _snapMinutes.toInt();
    final duration = _dragStartEnd - _dragStartStart;
    var start = _dragStartStart;
    var end = _dragStartEnd;
    switch (mode) {
      case _DragMode.move:
        start = (_dragStartStart + delta).clamp(0, 24 * 60 - duration).toInt();
        end = start + duration;
      case _DragMode.top:
        start = (_dragStartStart + delta)
            .clamp(0, math.max(0, _dragStartEnd - _snapMinutes.toInt()))
            .toInt();
        end = _dragStartEnd;
      case _DragMode.bottom:
        start = _dragStartStart;
        end = (_dragStartEnd + delta)
            .clamp(
              math.min(24 * 60, _dragStartStart + _snapMinutes.toInt()),
              24 * 60,
            )
            .toInt();
    }
    if (start == _previewStart && end == _previewEnd) return;
    Haptics.light();
    setState(() {
      _previewStart = start;
      _previewEnd = end;
    });
  }

  void _finishDrag() {
    final id = _dragId;
    if (id == null) return;
    final item = widget.tasks.firstWhere((entry) => entry.task.id == id);
    final start = _previewStart;
    final end = _previewEnd;
    final changed = start != null &&
        end != null &&
        (start != _dragStartStart || end != _dragStartEnd);
    Haptics.medium();
    if (_dragging) {
      _dragging = false;
      widget.onInteractionChanged?.call(false);
    }
    setState(() {
      _dragId = null;
      _dragMode = null;
      _previewStart = null;
      _previewEnd = null;
    });
    if (!changed) return;
    final base = DateTime(widget.day.year, widget.day.month, widget.day.day);
    item.onTimeChanged?.call((
      start: base.add(Duration(minutes: start!)),
      end: base.add(Duration(minutes: end!)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final allDay = <CalendarTimelineTask>[];
    final timed = <_TimelineBlock>[];
    for (final item in widget.tasks) {
      final due = item.task.dueAt;
      if (due == null || item.task.isAllDay) {
        allDay.add(item);
      } else {
        var start = _startOf(item);
        var end = _endOf(item);
        if (_dragId == item.task.id &&
            _previewStart != null &&
            _previewEnd != null) {
          start = _previewStart!;
          end = _previewEnd!;
        }
        timed.add(_TimelineBlock(item: item, start: start, end: end));
      }
    }
    timed.sort((a, b) => a.start.compareTo(b.start));
    _packColumns(timed);
    _splitSegments(timed);

    final now = DateTime.now();
    final isToday = _sameDay(widget.day, now);
    final nowTop = isToday ? _minutesOf(now) / 60 * _hourHeight + 2 : null;
    final accent = AppColors.overdueMark;

    return ListView(
      padding: EdgeInsets.only(
        top: widget.topPadding,
        bottom: widget.bottomPadding,
      ),
      controller: _scroll,
      physics: _dragId == null
          ? const ClampingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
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
                    for (final item in allDay) _TimelineChip(item: item)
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
                  math.max(0.0, constraints.maxWidth - _labelWidth);
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _cancelInteraction,
                child: Stack(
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
                                  key: ValueKey('timeline_hour_$hour'),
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
                              key: const ValueKey('timeline_now_label'),
                              width: _labelWidth,
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
                                key: const ValueKey('timeline_now_text'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.onInk,
                                ),
                              ),
                            ),
                            Expanded(
                                child: Container(height: 2, color: accent)),
                          ],
                        ),
                      ),
                    for (final block in timed)
                      for (final segment in block.segments)
                        AnimatedPositioned(
                          key: segment.showContent
                              ? ValueKey('timeline_block_${block.item.task.id}')
                              : ValueKey(
                                  'timeline_segment_${block.item.task.id}_${segment.index}'),
                          duration: const Duration(milliseconds: 140),
                          curve: Curves.easeOutCubic,
                          top: segment.start / 60 * _hourHeight + 2,
                          left: _labelWidth +
                              segment.column *
                                  (((areaWidth - 8 * (segment.columns - 1)) /
                                          segment.columns) +
                                      8),
                          width: math.max(
                            0.0,
                            (areaWidth - 8 * (segment.columns - 1)) /
                                segment.columns,
                          ),
                          height: math.max(
                            segment.isFirst && segment.isLast ? 48.0 : 4.0,
                            (segment.end - segment.start) / 60 * _hourHeight -
                                (segment.isLast ? 4 : 0),
                          ),
                          child: _TimelineBlockCard(
                            block: block,
                            selected: _selectedId == block.item.task.id &&
                                block.item.onTimeChanged != null,
                            showContent: segment.showContent,
                            showTopHandle: segment.isFirst,
                            showBottomHandle: segment.isLast,
                            isFirst: segment.isFirst,
                            isLast: segment.isLast,
                            onTap: () {
                              if (_selectedId == block.item.task.id) {
                                block.item.onTap();
                              } else {
                                _select(block.item.task.id);
                              }
                            },
                            onLongPressStart: (y) => _beginDrag(
                                block.item.task.id, _DragMode.move, y),
                            onLongPressMove: _updateDrag,
                            onLongPressEnd: _finishDrag,
                            onTopStart: (y) => _beginDrag(
                                block.item.task.id, _DragMode.top, y),
                            onTopMove: _updateDrag,
                            onTopEnd: _finishDrag,
                            onBottomStart: (y) => _beginDrag(
                                block.item.task.id, _DragMode.bottom, y),
                            onBottomMove: _updateDrag,
                            onBottomEnd: _finishDrag,
                          ),
                        ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// 按实际同时重叠的任务数切分卡片：只有一个任务的时间段占满整行，
  /// 两个任务重叠的时间段各占一半。任务横跨一整段时每段分别计算。
  void _splitSegments(List<_TimelineBlock> blocks) {
    if (blocks.isEmpty) return;
    final bounds = <int>{
      for (final block in blocks) ...[block.start, block.end],
    }.toList()
      ..sort();
    final lists = <_TimelineBlock, List<_TimelineSegment>>{};
    for (final block in blocks) {
      lists[block] = [];
    }
    for (var i = 0; i + 1 < bounds.length; i++) {
      final start = bounds[i];
      final end = bounds[i + 1];
      if (end <= start) continue;
      final active = blocks
          .where((block) => block.start <= start && block.end >= end)
          .toList()
        ..sort((a, b) {
          final byColumn = a.column.compareTo(b.column);
          if (byColumn != 0) return byColumn;
          final byStart = a.start.compareTo(b.start);
          if (byStart != 0) return byStart;
          return a.item.task.id.compareTo(b.item.task.id);
        });
      if (active.isEmpty) continue;
      for (var c = 0; c < active.length; c++) {
        final block = active[c];
        final list = lists[block]!;
        final last = list.isEmpty ? null : list.last;
        if (last != null &&
            last.end == start &&
            last.column == c &&
            last.columns == active.length) {
          // 相邻时间段列数和列位置都没变：合并，少画一截。
          list[list.length - 1] = _TimelineSegment(
            block: block,
            index: last.index,
            start: last.start,
            end: end,
            column: c,
            columns: active.length,
          );
        } else {
          list.add(_TimelineSegment(
            block: block,
            index: list.length,
            start: start,
            end: end,
            column: c,
            columns: active.length,
          ));
        }
      }
    }
    for (final block in blocks) {
      final list = lists[block] ?? const <_TimelineSegment>[];
      for (var i = 0; i < list.length; i++) {
        list[i].isFirst = i == 0;
        list[i].isLast = i == list.length - 1;
      }
      if (list.isNotEmpty) {
        _TimelineSegment? chosen;
        for (final segment in list) {
          final height = (segment.end - segment.start) / 60 * _hourHeight - 4;
          if (height >= 48) {
            chosen = segment;
            break;
          }
        }
        chosen ??= list
            .reduce((a, b) => (b.end - b.start) > (a.end - a.start) ? b : a);
        chosen.showContent = true;
      }
      block.segments = list;
    }
  }

  /// 把互相重叠的任务分到不同列，形成并排时间块。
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

class _TimelineBlockCard extends StatelessWidget {
  const _TimelineBlockCard({
    required this.block,
    required this.selected,
    required this.onTap,
    this.showContent = true,
    this.showTopHandle = true,
    this.showBottomHandle = true,
    this.isFirst = true,
    this.isLast = true,
    required this.onLongPressStart,
    required this.onLongPressMove,
    required this.onLongPressEnd,
    required this.onTopStart,
    required this.onTopMove,
    required this.onTopEnd,
    required this.onBottomStart,
    required this.onBottomMove,
    required this.onBottomEnd,
  });

  final _TimelineBlock block;
  final bool selected;
  final VoidCallback onTap;
  final bool showContent;
  final bool showTopHandle;
  final bool showBottomHandle;
  final bool isFirst;
  final bool isLast;
  final ValueChanged<double> onLongPressStart;
  final ValueChanged<double> onLongPressMove;
  final VoidCallback onLongPressEnd;
  final ValueChanged<double> onTopStart;
  final ValueChanged<double> onTopMove;
  final VoidCallback onTopEnd;
  final ValueChanged<double> onBottomStart;
  final ValueChanged<double> onBottomMove;
  final VoidCallback onBottomEnd;

  String _hm(int minutes) {
    final hour = minutes ~/ 60;
    final minute = minutes % 60;
    return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final item = block.item;
    final task = item.task;
    final color = _CalendarTimelineViewState._priorityColor(task.priority);
    final baseAlpha = AppColors.isDark ? 0.22 : 0.10;
    final fillAlpha = selected ? (AppColors.isDark ? 0.40 : 0.22) : baseAlpha;
    final strong = task.strongReminder &&
        strongReminderAllowed &&
        PlatformCaps.supportsStrongReminder;
    final time = '${_hm(block.start)} - ${_hm(block.end)}';

    final side = BorderSide(
      color: selected ? color : color.withValues(alpha: 0.82),
      width: selected ? 1.6 : 1.1,
    );
    final radius = BorderRadius.only(
      topLeft: isFirst ? AppRadius.control.topLeft : Radius.zero,
      topRight: isFirst ? AppRadius.control.topRight : Radius.zero,
      bottomLeft: isLast ? AppRadius.control.bottomLeft : Radius.zero,
      bottomRight: isLast ? AppRadius.control.bottomRight : Radius.zero,
    );
    final decoration = BoxDecoration(
      color: color.withValues(alpha: fillAlpha),
      borderRadius: radius,
      border: Border(
        top: isFirst ? side : BorderSide.none,
        bottom: isLast ? side : BorderSide.none,
        left: side,
        right: side,
      ),
    );
    final content = Container(
      key: showContent
          ? ValueKey('timeline_card_body_${block.item.task.id}')
          : null,
      clipBehavior: Clip.antiAlias,
      decoration: decoration,
      child: showContent
          ? Padding(
              padding: const EdgeInsets.fromLTRB(9, 7, 7, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      decoration: item.done ? TextDecoration.lineThrough : null,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 5,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        time,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                      if (task.reminderCount > 0 || strong)
                        AppIcon(
                          AppIcons.bell,
                          size: 12,
                          color: strong
                              ? AppColors.priorityHigh
                              : AppColors.inkSecondary,
                        ),
                      if (task.repeat != RepeatRule.none)
                        AppIcon(AppIcons.repeat,
                            size: 12, color: AppColors.inkSecondary),
                      if (task.tags.isNotEmpty) ...[
                        AppIcon(AppIcons.tag,
                            size: 12, color: AppColors.inkSecondary),
                        Text(
                          '${task.tags.length}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            )
          : const SizedBox.expand(),
    );

    final card = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPressStart: (details) {
        onLongPressStart(details.globalPosition.dy);
      },
      onLongPressMoveUpdate: (details) {
        onLongPressMove(details.globalPosition.dy);
      },
      onLongPressEnd: (_) => onLongPressEnd(),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          content,
          if (selected && (showTopHandle || showBottomHandle)) ...[
            if (showTopHandle)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 30,
                child: Listener(
                  key: const ValueKey('timeline_resize_top'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) => onTopStart(event.position.dy),
                  onPointerMove: (event) => onTopMove(event.position.dy),
                  onPointerUp: (_) => onTopEnd(),
                  onPointerCancel: (_) => onTopEnd(),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Transform.translate(
                      offset: const Offset(0, -2.5),
                      child: Container(
                        width: 32,
                        height: 5,
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(2.5),
                          border: Border.all(color: AppColors.page, width: 1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (showBottomHandle)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                height: 30,
                child: Listener(
                  key: const ValueKey('timeline_resize_bottom'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) => onBottomStart(event.position.dy),
                  onPointerMove: (event) => onBottomMove(event.position.dy),
                  onPointerUp: (_) => onBottomEnd(),
                  onPointerCancel: (_) => onBottomEnd(),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Transform.translate(
                      offset: const Offset(0, 2.5),
                      child: Container(
                        width: 32,
                        height: 5,
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(2.5),
                          border: Border.all(color: AppColors.page, width: 1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );

    return Opacity(opacity: item.done ? 0.55 : 1, child: card);
  }
}

class _TimelineChip extends StatelessWidget {
  const _TimelineChip({required this.item});

  final CalendarTimelineTask item;

  @override
  Widget build(BuildContext context) {
    final task = item.task;
    final color = _CalendarTimelineViewState._priorityColor(task.priority);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: item.onTap,
      child: Opacity(
        opacity: item.done ? 0.55 : 1,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: AppColors.isDark ? 0.22 : 0.10),
            borderRadius: AppRadius.control,
            border: Border.all(color: color, width: 1.1),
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

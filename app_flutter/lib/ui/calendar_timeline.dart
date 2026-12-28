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
}

/// 日历/首页的时间轴日视图：24 小时纵向时间线，任务按时刻落成卡片；
/// 同一时间段的任务自动并排。
class CalendarTimelineView extends StatefulWidget {
  const CalendarTimelineView({
    super.key,
    required this.day,
    required this.tasks,
    this.bottomPadding = 24,
    this.topPadding = 12,
    this.focusOnNow = false,
    this.focusEpoch = 0,
    this.focusTaskId,
    this.focusTaskEpoch = 0,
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

  /// 逾期提醒跳转：滚到并闪一下这个任务。
  final String? focusTaskId;
  final int focusTaskEpoch;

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
  static const double _hourLabelHeight = 16;
  static const double _nowLabelHeight = 18;
  static const double _dayHeight = 24 * _hourHeight;
  static const double _snapMinutes = 15;

  final ScrollController _scroll = ScrollController();
  bool _dragging = false;
  String? _selectedId;
  String? _flashId;
  int _flashNonce = 0;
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
    if (widget.focusTaskId != null) {
      final id = widget.focusTaskId!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusTaskOn(id);
      });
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
    if (widget.focusTaskId != null &&
        (oldWidget.focusTaskId != widget.focusTaskId ||
            oldWidget.focusTaskEpoch != widget.focusTaskEpoch)) {
      final id = widget.focusTaskId!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusTaskOn(id);
      });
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

  static String _clockOf(DateTime time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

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

  void _focusTaskOn(String id) {
    CalendarTimelineTask? item;
    for (final entry in widget.tasks) {
      if (entry.task.id == id) {
        item = entry;
        break;
      }
    }
    if (item == null) return;
    final due = item.task.dueAt;
    final allDay = item.task.isAllDay || due == null;
    setState(() {
      _flashId = id;
      _flashNonce++;
    });
    if (!_scroll.hasClients) return;
    final viewport = _scroll.position.viewportDimension;
    final top =
        allDay ? 0.0 : widget.topPadding + _startOf(item) / 60 * _hourHeight;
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

    final now = DateTime.now();
    final isToday = _sameDay(widget.day, now);
    final nowTop = isToday ? _minutesOf(now) / 60 * _hourHeight : null;
    final accent = AppColors.overdueMark;

    return ListView(
      // 不裁切视口：当前时间标签的左侧阴影可以落到外面的留白里，
      // 标签本体和卡片宽度都不用因此缩进去。
      clipBehavior: Clip.none,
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
                    for (final item in allDay)
                      _TimelineChip(
                        key: ValueKey('timeline_chip_${item.task.id}'),
                        item: item,
                        flashNonce: _flashId == item.task.id ? _flashNonce : 0,
                      )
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
                        left: _labelWidth,
                        right: 0,
                        top: hour * _hourHeight,
                        child: Container(
                          key: ValueKey('timeline_hour_line_$hour'),
                          height: 1,
                          color: AppColors.divider,
                        ),
                      ),
                    for (var hour = 0; hour < 24; hour++)
                      Positioned(
                        left: 0,
                        width: _labelWidth,
                        top: hour * _hourHeight - _hourLabelHeight / 2,
                        height: _hourLabelHeight,
                        child: Align(
                          alignment: Alignment.centerLeft,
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
                    if (nowTop != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: nowTop - _nowLabelHeight / 2,
                        height: _nowLabelHeight,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _NowTimeTag(label: _clockOf(now), color: accent),
                            Expanded(
                              child: Container(
                                key: const ValueKey('timeline_now_line'),
                                height: 2,
                                color: accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    for (final block in timed)
                      AnimatedPositioned(
                        key: ValueKey('timeline_block_${block.item.task.id}'),
                        duration: const Duration(milliseconds: 140),
                        curve: Curves.easeOutCubic,
                        top: block.start / 60 * _hourHeight,
                        left: _labelWidth +
                            block.column *
                                (((areaWidth - 8 * (block.columns - 1)) /
                                        block.columns) +
                                    8),
                        width: math.max(
                          0.0,
                          (areaWidth - 8 * (block.columns - 1)) / block.columns,
                        ),
                        height: math.max(
                          48.0,
                          (block.end - block.start) / 60 * _hourHeight - 4,
                        ),
                        child: _TimelineBlockCard(
                          block: block,
                          selected: _selectedId == block.item.task.id &&
                              block.item.onTimeChanged != null,
                          flashNonce:
                              _flashId == block.item.task.id ? _flashNonce : 0,
                          onTap: () {
                            if (_selectedId == block.item.task.id) {
                              block.item.onTap();
                            } else {
                              _select(block.item.task.id);
                            }
                          },
                          onLongPressStart: (y) =>
                              _beginDrag(block.item.task.id, _DragMode.move, y),
                          onLongPressMove: _updateDrag,
                          onLongPressEnd: _finishDrag,
                          onTopStart: (y) =>
                              _beginDrag(block.item.task.id, _DragMode.top, y),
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

class _NowTimeTag extends StatelessWidget {
  const _NowTimeTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const ValueKey('timeline_now_label'),
      width: 40,
      height: 18,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            // 背景向左多伸 6px，给文字留出左侧底色；超出时间轴内容一点也没关系。
            left: -6,
            top: 0,
            child: Container(
              key: const ValueKey('timeline_now_label_body'),
              width: 42,
              height: 18,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(6),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 3,
                    offset: Offset(0, 1.5),
                  ),
                ],
              ),
            ),
          ),
          // 向右的小尖角：把标签和当前时间线接成一体，像参考图那样。
          Positioned(
            left: 35,
            top: 4,
            child: CustomPaint(
              // 尖角多伸出 2px，压在时间线起点的下面一点，视觉上完全接住。
              size: const Size(7, 10),
              painter: _TagTailPainter(color),
            ),
          ),
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                key: const ValueKey('timeline_now_text'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.onInk,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TagTailPainter extends CustomPainter {
  const _TagTailPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, size.height / 2)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _TagTailPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _FlashOverlay extends StatelessWidget {
  const _FlashOverlay({required this.nonce, this.radius});

  final int nonce;
  final BorderRadius? radius;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        key: ValueKey('timeline_flash_$nonce'),
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1000),
        builder: (context, value, _) {
          final pulse =
              value <= 0 || value >= 1 ? 0.0 : math.sin(value * math.pi).abs();
          return DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.overdueMark.withValues(alpha: pulse * 0.18),
              borderRadius: radius ?? AppRadius.control,
              border: Border.all(
                color: AppColors.overdueMark.withValues(alpha: pulse),
                width: 2,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TimelineBlockCard extends StatelessWidget {
  const _TimelineBlockCard({
    required this.block,
    required this.selected,
    required this.onTap,
    this.flashNonce = 0,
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
  final int flashNonce;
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
    final baseAlpha = AppColors.isDark ? 0.27 : 0.15;
    final fillAlpha = selected ? (AppColors.isDark ? 0.45 : 0.27) : baseAlpha;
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
          if (flashNonce > 0)
            Positioned.fill(child: _FlashOverlay(nonce: flashNonce)),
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
  const _TimelineChip({super.key, required this.item, this.flashNonce = 0});

  final CalendarTimelineTask item;
  final int flashNonce;

  @override
  Widget build(BuildContext context) {
    final task = item.task;
    final color = _CalendarTimelineViewState._priorityColor(task.priority);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: item.onTap,
      child: Opacity(
        opacity: item.done ? 0.55 : 1,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
              decoration: BoxDecoration(
                color: color.withValues(alpha: AppColors.isDark ? 0.27 : 0.15),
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
            if (flashNonce > 0)
              Positioned.fill(child: _FlashOverlay(nonce: flashNonce)),
          ],
        ),
      ),
    );
  }
}

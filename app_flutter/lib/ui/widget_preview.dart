import 'package:flutter/material.dart';

import '../data/lock_card.dart';
import '../data/widget_bridge.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'theme.dart';

/// 桌面小组件的模拟显示。
///
/// 这块不读原生 RemoteViews，而是在设置页里用同样的圆角 / 底色 / 行高 / 文字
/// 重新画一遍：原生小组件只在桌面上出现，设置页里如果没有预览，用户只能盲调。
/// 1×4 保持原来的独立小卡；2×2 / 4×2 / 4×4 是 1.86.68 起统一的圆角大卡。
class HomeWidgetPreview extends StatelessWidget {
  const HomeWidgetPreview({
    super.key,
    required this.tasks,
    required this.background,
    required this.frost,
    required this.showPriority,
    required this.size,
    required this.radius,
  });

  final List<TaskItem> tasks;
  final String background;
  final int frost;
  final bool showPriority;
  final String size;
  final int radius;

  @override
  Widget build(BuildContext context) {
    final data = _PreviewData.of(tasks);
    final systemDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final dark = switch (background) {
      'light' => false,
      'dark' => true,
      _ => systemDark,
    };
    final ink = Color(dark ? 0xFFF2F2F2 : 0xFF0A0A0A);
    final inkDim = Color(dark ? 0xFF9A9A9A : 0xFF8A8A8A);
    final whiteRoot = Color(0xFFFFFFFF);
    final darkRoot = Color(0xFF141414);
    final whiteCard = Color(0xFFF7F7F5);
    final darkCard = Color(0xFF1F1F1F);
    final border = Color(dark ? 0xFF2A323D : 0xFFE3E7EE);
    final alpha = (frost.clamp(10, 90) / 100.0);

    final rootColor = switch (background) {
      'glass' => (dark ? darkCard : whiteRoot).withValues(alpha: alpha),
      'light' => whiteRoot,
      'dark' => darkRoot,
      _ => dark ? darkRoot : whiteRoot,
    };
    final cardColor = switch (background) {
      'glass' => (dark ? darkCard : whiteCard).withValues(alpha: alpha),
      'light' => whiteCard,
      'dark' => darkCard,
      _ => dark ? darkCard : whiteCard,
    };

    final ratio = switch (size) {
      '1x4' => 250 / 54,
      '2x2' => 1.0,
      '4x2' => 250 / 110,
      _ => 1.0,
    };

    return _PreviewStage(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.clamp(0.0, 236.0).toDouble();
          return Center(
            child: SizedBox(
              width: width,
              child: AspectRatio(
                aspectRatio: ratio,
                child: size == '1x4'
                    ? _ClassicWidgetCard(
                        data: data,
                        color: cardColor,
                        ink: ink,
                        inkDim: inkDim,
                        border: border,
                        showPriority: showPriority,
                      )
                    : _UnifiedWidgetCard(
                        data: data,
                        color: rootColor,
                        ink: ink,
                        inkDim: inkDim,
                        border: border,
                        showPriority: showPriority,
                        size: size,
                        radius: radius,
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ClassicWidgetCard extends StatelessWidget {
  const _ClassicWidgetCard({
    required this.data,
    required this.color,
    required this.ink,
    required this.inkDim,
    required this.border,
    required this.showPriority,
  });

  final _PreviewData data;
  final Color color;
  final Color ink;
  final Color inkDim;
  final Color border;
  final bool showPriority;

  @override
  Widget build(BuildContext context) {
    final hero = data.hero;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          if (showPriority && hero != null)
            _PriorityDots(color: hero.priorityColor),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hero?.title ?? tr('今天没有待办'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                if (hero != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    hero.meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: inkDim),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _UnifiedWidgetCard extends StatelessWidget {
  const _UnifiedWidgetCard({
    required this.data,
    required this.color,
    required this.ink,
    required this.inkDim,
    required this.border,
    required this.showPriority,
    required this.size,
    required this.radius,
  });

  final _PreviewData data;
  final Color color;
  final Color ink;
  final Color inkDim;
  final Color border;
  final bool showPriority;
  final String size;
  final int radius;

  @override
  Widget build(BuildContext context) {
    if (data.hero == null && size != '2x2') {
      return Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(radius.toDouble()),
          border: Border.all(color: border),
        ),
        child: Text(
          tr('今天没有待办'),
          style: TextStyle(fontSize: 12, color: inkDim),
        ),
      );
    }
    if (size == '2x2') {
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(radius.toDouble()),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _UnifiedRow(
              row: data.hero,
              ink: ink,
              inkDim: inkDim,
              showPriority: showPriority,
              compact: false,
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: _Stat(
                    value: '${data.overdueCount}',
                    label: tr('逾期'),
                    ink: ink,
                    inkDim: inkDim,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Stat(
                    value: '${data.todayPendingCount}',
                    label: tr('待完成'),
                    ink: ink,
                    inkDim: inkDim,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final rows = switch (size) {
      '4x2' => <_PreviewRow?>[data.hero, data.rows.isEmpty ? null : data.rows[0]],
      _ => <_PreviewRow?>[
          data.hero,
          data.rows.isEmpty ? null : data.rows[0],
          data.rows.length < 2 ? null : data.rows[1],
          data.rows.length < 3 ? null : data.rows[2],
        ],
    };

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius.toDouble()),
        border: Border.all(color: border),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (final row in rows)
            Expanded(
              child: _UnifiedRow(
                row: row,
                ink: ink,
                inkDim: inkDim,
                showPriority: showPriority,
                compact: true,
              ),
            ),
        ],
      ),
    );
  }
}

class _UnifiedRow extends StatelessWidget {
  const _UnifiedRow({
    required this.row,
    required this.ink,
    required this.inkDim,
    required this.showPriority,
    required this.compact,
  });

  final _PreviewRow? row;
  final Color ink;
  final Color inkDim;
  final bool showPriority;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (row == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Text(
          tr('今天没有待办'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: compact ? 10 : 12,
            color: inkDim,
          ),
        ),
      );
    }
    return Row(
      children: [
        if (showPriority) _PriorityDots(color: row!.priorityColor),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                row!.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 12 : 15,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              Text(
                row!.meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 9.5 : 11,
                  color: inkDim,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.value,
    required this.label,
    required this.ink,
    required this.inkDim,
  });

  final String value;
  final String label;
  final Color ink;
  final Color inkDim;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 22,
            height: 1.0,
            fontWeight: FontWeight.w800,
            color: ink,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10, color: inkDim),
        ),
      ],
    );
  }
}

class _PriorityDots extends StatelessWidget {
  const _PriorityDots({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 5,
      height: 28,
      margin: const EdgeInsets.only(right: 8),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
      ),
    );
  }
}

/// 锁屏清单的模拟显示：真实的手机比例 + 锁屏背景 + 可调位置的卡片。
class LockScreenPreview extends StatelessWidget {
  const LockScreenPreview({
    super.key,
    required this.tasks,
    required this.background,
    required this.radius,
    required this.opacity,
    required this.offset,
  });

  final List<TaskItem> tasks;
  final LockCardBackground background;
  final int radius;
  final int opacity;
  final int offset;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final content = _lockContent(tasks, now);
    final appDark = AppColors.isDark;
    final dark = switch (background) {
      LockCardBackground.light => false,
      LockCardBackground.dark => true,
      _ => appDark,
    };
    final ink = Color(dark ? 0xFFF2F2F2 : 0xFF151515);
    final inkDim = Color(dark ? 0xFFB6B6B6 : 0xFF5C5C5C);
    final baseColor = switch (background) {
      LockCardBackground.light => const Color(0xFFF7F7F5),
      LockCardBackground.dark => const Color(0xFF1F1F1F),
      LockCardBackground.none => Colors.transparent,
      LockCardBackground.glass => Color(dark ? 0xFF1A1A1A : 0xFFFFFFFF),
      LockCardBackground.follow =>
        Color(dark ? 0xFF1F1F1F : 0xFFF7F7F5),
    };
    final opacityFactor = (opacity.clamp(0, 100) / 100) *
        (background == LockCardBackground.glass ? 0.65 : 1.0);
    final cardColor = background == LockCardBackground.none
        ? Colors.transparent
        : baseColor.withValues(alpha: opacityFactor);
    final border = switch (background) {
      LockCardBackground.none => Colors.transparent,
      _ => dark ? const Color(0xFF3A3A3A) : const Color(0xFFE2E2E2),
    };

    Widget sectionLabel(String text) => Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 1),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: inkDim,
            ),
          ),
        );

    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Text(
          tr('锁屏清单'),
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: inkDim,
          ),
        ),
      ),
    ];
    if (content.overdue.isNotEmpty) {
      children.add(sectionLabel(tr('最近逾期')));
      for (final row in content.overdue) {
        children.add(_LockRow(row: row, ink: ink, inkDim: inkDim));
      }
    }
    if (content.today.isNotEmpty) {
      children.add(sectionLabel(tr('今天还剩')));
      for (final row in content.today) {
        children.add(_LockRow(row: row, ink: ink, inkDim: inkDim));
      }
    }
    if (content.overdue.isEmpty && content.today.isEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 7),
        child: Text(
          tr('今天没有待办'),
          style: TextStyle(fontSize: 11, color: inkDim),
        ),
      ));
    }

    final card = Container(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(radius.toDouble()),
        border: Border.all(color: border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );

    final vertical = -1 + 2 * (offset.clamp(0, 100) / 100);

    return _PreviewStage(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.clamp(0.0, 210.0).toDouble();
          return Center(
            child: SizedBox(
              width: width,
              height: 380,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF3A4A70),
                      Color(0xFF172033),
                      Color(0xFF080C14),
                    ],
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x44000000),
                      blurRadius: 18,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    Positioned(
                      top: 44,
                      left: 0,
                      right: 0,
                      child: Column(
                        children: [
                          const Icon(
                            Icons.lock_outline_rounded,
                            size: 16,
                            color: Colors.white70,
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            '09:41',
                            style: TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w300,
                              color: Colors.white,
                              height: 1.05,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tr('{month}月{day}日', args: {
                              'month': '${now.month}',
                              'day': '${now.day}',
                            }),
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned.fill(
                      top: 108,
                      bottom: 14,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Align(
                          alignment: Alignment(0, vertical),
                          child: card,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 与原生一致：最近逾期的两条（今天以前的），下面今天还剩的待办；
  /// 总共最多五条，不按提前小时数筛。
  ({List<_PreviewRow> overdue, List<_PreviewRow> today}) _lockContent(
    List<TaskItem> tasks,
    DateTime now,
  ) {
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final far = now.add(const Duration(days: 60));
    final pending = <TaskItem>[
      for (final task in tasks)
        if (!task.done && task.dueAt != null)
          for (final occurrence in WidgetBridge.projectOccurrence(task, now))
            if (!occurrence.dueAt!.isAfter(far)) occurrence,
    ];

    _PreviewRow rowOf(TaskItem task) {
      final map = WidgetBridge.rowFor(task, now);
      return _PreviewRow(
        title: (map['title'] as String?) ?? tr('未命名任务'),
        meta: (map['meta'] as String?) ?? '',
        priorityColor: _PreviewData._hex(map['priorityColor'] as String?),
      );
    }

    final overdueTasks = pending
        .where((task) => task.dueAt!.isBefore(today))
        .toList()
      ..sort((a, b) => b.dueAt!.compareTo(a.dueAt!));
    final overdue = overdueTasks.take(2).map(rowOf).toList();

    final todayTasks = pending
        .where((task) =>
            !task.dueAt!.isBefore(today) && task.dueAt!.isBefore(tomorrow))
        .toList()
      ..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    final todayRows = todayTasks
        .take((5 - overdue.length).clamp(0, 5))
        .map(rowOf)
        .toList();

    return (overdue: overdue, today: todayRows);
  }
}

class _LockRow extends StatelessWidget {
  const _LockRow({
    required this.row,
    required this.ink,
    required this.inkDim,
  });

  final _PreviewRow? row;
  final Color ink;
  final Color inkDim;

  @override
  Widget build(BuildContext context) {
    if (row == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          tr('今天没有待办'),
          style: TextStyle(fontSize: 11, color: inkDim),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 24,
            margin: const EdgeInsets.only(right: 9),
            decoration: BoxDecoration(
              color: row!.priorityColor,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          Expanded(
            child: Text(
              row!.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: ink,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            row!.meta,
            maxLines: 1,
            style: TextStyle(fontSize: 10, color: inkDim),
          ),
        ],
      ),
    );
  }
}

class _PreviewStage extends StatelessWidget {
  const _PreviewStage({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 180),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2A3245), Color(0xFF111622)],
        ),
      ),
      child: child,
    );
  }
}

class _PreviewRow {
  const _PreviewRow({
    required this.title,
    required this.meta,
    required this.priorityColor,
  });

  final String title;
  final String meta;
  final Color priorityColor;
}

class _PreviewData {
  const _PreviewData({
    required this.hero,
    required this.rows,
    required this.overdueCount,
    required this.todayPendingCount,
  });

  final _PreviewRow? hero;
  final List<_PreviewRow> rows;
  final int overdueCount;
  final int todayPendingCount;

  factory _PreviewData.of(List<TaskItem> tasks) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));

    final pending = <TaskItem>[
      for (final task in tasks)
        if (!task.done && task.dueAt != null) ...WidgetBridge.projectOccurrence(task, now),
    ]..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    final todayAll = pending
        .where((task) =>
            !task.dueAt!.isBefore(today) && task.dueAt!.isBefore(tomorrow))
        .toList();
    final overdue = todayAll.where((task) => task.dueAt!.isBefore(now)).toList();
    final upcoming = todayAll.where((task) => !task.dueAt!.isBefore(now)).toList();

    final heroTask = upcoming.isNotEmpty
        ? upcoming.first
        : overdue.isNotEmpty
            ? overdue.last
            : pending.isNotEmpty
                ? pending.first
                : null;
    final rest = [
      for (final task in todayAll)
        if (!identical(task, heroTask)) task,
    ];

    _PreviewRow row(TaskItem task) {
      final map = WidgetBridge.rowFor(task, now);
      return _PreviewRow(
        title: (map['title'] as String?) ?? tr('未命名任务'),
        meta: (map['meta'] as String?) ?? '',
        priorityColor: _hex(map['priorityColor'] as String?),
      );
    }

    return _PreviewData(
      hero: heroTask == null ? null : row(heroTask),
      rows: [for (final task in rest.take(3)) row(task)],
      overdueCount: overdue.length,
      todayPendingCount: todayAll.length,
    );
  }

  static Color _hex(String? raw) {
    if (raw == null || !raw.startsWith('#') || raw.length != 7) {
      return const Color(0xFF9A9A9A);
    }
    final value = int.tryParse(raw.substring(1), radix: 16);
    return value == null ? const Color(0xFF9A9A9A) : Color(0xFF000000 | value);
  }
}

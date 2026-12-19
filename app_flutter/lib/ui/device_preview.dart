import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'adaptive.dart';
import 'app_icons.dart';
import 'home_shell.dart' show TabBarRail, TabBarFloating;
import 'task_card.dart';
import 'theme.dart';

/// 设备预览：在同一台手机上看到「平板竖屏 / 平板横屏」的排版。
///
/// 没有平板也能验：这里按 [AppLayout] 的同一套断点，把三种形态并排渲染出来，
/// 用的是真实组件（卡片、右侧导航、底部栏），所以看到的就是真机上的样子。
/// 入口在设置 → 关于。
class DevicePreviewPage extends StatelessWidget {
  const DevicePreviewPage({super.key});

  static const List<({String label, Size size})> _presets = [
    (label: '手机 390×844', size: Size(390, 844)),
    (label: '平板竖屏 800×1280', size: Size(800, 1280)),
    (label: '平板横屏 1280×800', size: Size(1280, 800)),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.page,
      appBar: AppBar(
        backgroundColor: AppColors.page,
        surfaceTintColor: Colors.transparent,
        title: Text(tr('设备预览'),
            style: TextStyle(fontSize: 17, color: AppColors.ink)),
        iconTheme: IconThemeData(color: AppColors.ink),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          Text(
            tr('每种形态都用真实的卡片和导航渲染，断点与真机一致。'),
            style: TextStyle(fontSize: 12.5, color: AppColors.inkTertiary),
          ),
          const SizedBox(height: 14),
          for (final preset in _presets) ...[
            Text(preset.label,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink)),
            const SizedBox(height: 8),
            _Frame(size: preset.size),
            const SizedBox(height: 20),
          ],
        ],
      ),
    );
  }
}

/// 一个尺寸的预览盒：等比缩放到可用宽度，内部用该尺寸的 MediaQuery。
class _Frame extends StatelessWidget {
  const _Frame({required this.size});

  final Size size;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = (constraints.maxWidth / size.width).clamp(0.1, 1.0);
        return Container(
          decoration: BoxDecoration(
            color: AppColors.page,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.surfaceBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: size.width * scale,
            height: size.height * scale,
            child: FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: MediaQuery(
                  data: MediaQueryData(size: size, devicePixelRatio: 2),
                  child: const _PreviewScreen(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 预览用的一屏：标题、分组任务、以及该形态下应有的导航。
class _PreviewScreen extends StatelessWidget {
  const _PreviewScreen();

  TaskItem _task(String id, String title, {bool strong = false, int hour = 9}) {
    final now = DateTime.now();
    return TaskItem(
      id: id,
      title: title,
      dueAt: DateTime(now.year, now.month, now.day, hour),
      createdAt: now,
      reminderCount: 1,
      reminderOffsets: const [5],
      strongReminder: strong,
      tags: const ['工作'],
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = AppLayout.of(context);
    final groups = <String, List<TaskItem>>{
      '逾期': [_task('a', '继续优化应用', strong: true, hour: 8)],
      '今日': [
        _task('b', '报名截止时间', hour: 12),
        _task('c', '写方案', hour: 15),
      ],
      '近三日': [
        _task('d', '起床', hour: 7),
        _task('e', '缴费', hour: 23),
      ],
      '近七日': [_task('f', '完善应用', hour: 10)],
    };

    Widget block(String label, List<TaskItem> tasks) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(label,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
                const SizedBox(width: 6),
                Text('${tasks.length}',
                    style: TextStyle(
                        fontSize: 12, color: AppColors.inkTertiary)),
              ],
            ),
          ),
          for (final task in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TaskCard(
                task: task,
                onComplete: (_) {},
                onDelete: () {},
                onEdit: () {},
                showCompleteBox: false,
              ),
            ),
        ],
      );
    }

    final entries = groups.entries.toList();
    final rows = <Widget>[];
    if (layout.twoPane) {
      for (var i = 0; i < entries.length; i += 2) {
        if (i + 1 >= entries.length) {
          rows.add(block(entries[i].key, entries[i].value));
          continue;
        }
        rows.add(Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: block(entries[i].key, entries[i].value)),
            const SizedBox(width: 12),
            Expanded(child: block(entries[i + 1].key, entries[i + 1].value)),
          ],
        ));
      }
    } else {
      for (final entry in entries) {
        rows.add(block(entry.key, entry.value));
      }
    }

    final content = Column(
      children: [
        _PreviewHeader(compact: layout.useRail),
        Divider(height: 1, thickness: 1, color: AppColors.divider),
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: layout.contentMaxWidth),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rows,
                ),
              ),
            ),
          ),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: AppColors.page,
      body: layout.useRail
          ? Row(
              children: [
                Expanded(child: content),
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Center(
                    child: TabBarRail(
                      index: 0,
                      onSelect: (_) {},
                      onAdd: () {},
                    ),
                  ),
                ),
              ],
            )
          : Column(
              children: [
                Expanded(child: content),
                TabBarFloating(
                  index: 0,
                  onSelect: (_) {},
                  onAdd: () {},
                ),
              ],
            ),
    );
  }
}

class _PreviewHeader extends StatelessWidget {
  const _PreviewHeader({required this.compact});

  final bool compact;

  static TextStyle get _titleStyle => TextStyle(
      fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink);

  static TextStyle get _subtitleStyle =>
      TextStyle(fontSize: 13, color: AppColors.inkTertiary);

  @override
  Widget build(BuildContext context) {
    const title = '今日';
    const subtitle = '2026年10月28日 周三';
    return Padding(
      padding: EdgeInsets.fromLTRB(20, compact ? 6 : 14, 12, compact ? 6 : 12),
      child: Row(
        crossAxisAlignment:
            compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Expanded(
            child: compact
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(title, style: _titleStyle),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _subtitleStyle),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: _titleStyle),
                      const SizedBox(height: 2),
                      Text(subtitle, style: _subtitleStyle),
                    ],
                  ),
          ),
          AppIcon(AppIcons.cloudSync, size: 24, color: AppColors.inkSecondary),
          const SizedBox(width: 14),
          AppIcon(AppIcons.hexagon, size: 24, color: AppColors.inkSecondary),
          const SizedBox(width: 8),
        ],
      ),
    );
  }
}

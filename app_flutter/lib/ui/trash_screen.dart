import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'app_icons.dart';
import 'empty_state.dart';
import 'haptics.dart';
import 'toast_overlay.dart';
import 'task_card.dart';
import 'task_detail_sheet.dart';
import 'theme.dart';

/// 「最近删除」：删掉的任务在这里留一天，随时能捞回来。
///
/// 为什么要有：删除是最容易误触、也最伤人的操作。以前删掉就是 DELETE，
/// 点错一下那一条就永远没了。现在删除只是打个时间戳，这里能看到还剩多久，
/// 一天之内随时恢复；过期由启动时的清理真正删掉，不占地方。
class TrashScreen extends StatefulWidget {
  const TrashScreen({
    super.key,
    required this.tasks,
    required this.onRestore,
    required this.onPurgeAll,
  });

  /// 已经在回收站里的任务（最近的在前）。
  final List<TaskItem> tasks;

  /// 恢复一条。
  final void Function(TaskItem task) onRestore;

  /// 立刻清空（等同「等一天过去」）。
  final Future<void> Function() onPurgeAll;

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  late List<TaskItem> _tasks = List.of(widget.tasks);

  /// 这条还能留多久（不到一小时显示分钟）。
  String _left(TaskItem task) {
    final at = task.deletedAt;
    if (at == null) return '';
    final left = at.add(const Duration(days: 1)).difference(DateTime.now());
    if (left.isNegative) return tr('即将清除');
    if (left.inHours >= 1) return tr('还剩 {n} 小时', args: {'n': '${left.inHours}'});
    return tr('还剩 {n} 分钟', args: {'n': '${left.inMinutes.clamp(1, 59)}'});
  }

  /// 右滑：看看这条任务原本的样子。
  void _open(TaskItem task) {
    Haptics.select();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => TaskDetailSheet(
        task: task,
        lists: const [],
      ),
    );
  }

  Future<void> _restore(TaskItem task) async {
    Haptics.medium();
    setState(() => _tasks.removeWhere((item) => item.id == task.id));
    widget.onRestore(task);
    if (!mounted) return;
    showToast(context, tr('{title} 已恢复', args: {'title': task.title}));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        // 顶部也要避开状态栏：这一页是整页（不是从底部弹上来的），
        // 顶部留白交给 SafeArea。
        top: true,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: Row(
                children: [
                  _BackButton(onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('最近删除'), style: AppText.pageTitle),
                        const SizedBox(height: 2),
                        Text(
                          tr('删掉的任务留一天，随时可以要回来'),
                          style: TextStyle(fontSize: 13, color: AppColors.inkSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (_tasks.isNotEmpty)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        Haptics.medium();
                        // 清空是不可撤销的：先问一句，避免误触。
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            backgroundColor: AppColors.sheetCard,
                            title: Text(tr('清空最近删除？')),
                            content: Text(tr('这 {n} 条会被彻底删除，无法恢复。',
                                args: {'n': '${_tasks.length}'})),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(false),
                                child: Text(tr('取消')),
                              ),
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(true),
                                child: Text(tr('清空'),
                                    style: TextStyle(color: AppColors.overdueMark)),
                              ),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        await widget.onPurgeAll();
                        if (!mounted) return;
                        setState(() => _tasks = const []);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                        child: Text(
                          tr('清空'),
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppColors.overdueMark,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: _tasks.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(top: 40),
                      child: EmptyState(
                        title: tr('最近删除是空的'),
                        hint: tr('删掉的任务会在这里留一天。'),
                        icon: AppIcons.archiveBox,
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                          16, 4, 16, bottomInset(context) + 20),
                      itemCount: _tasks.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final task = _tasks[index];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(left: 10, bottom: 4),
                              child: Text(
                                _left(task),
                                style: TextStyle(
                                    fontSize: 12, color: AppColors.inkTertiary),
                              ),
                            ),
                            TaskCard(
                          task: task,
                          // 左滑恢复：这是这一页唯一真正要做的事。
                          leftActionIcon: AppIcons.undo,
                          leftActionLabel: tr('恢复'),
                          onLeftAction: () => _restore(task),
                          rightActionIcon: AppIcons.eye,
                          rightActionLabel: tr('查看'),
                          onRightAction: () => _open(task),
                          onComplete: (_) {},
                          onDelete: () {},
                          onEdit: () {},
                            ),
                          ],
                        );
                      },
                    ),
            ),
            if (_tasks.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset(context) + 8),
                child: Text(
                  tr('超过一天会自动清除，不留占用空间。'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: AppColors.inkTertiary),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 左上角返回键：和「统计」页那颗一样。
class _BackButton extends StatelessWidget {
  const _BackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Haptics.select();
        onTap();
      },
      child: Container(
        width: 42,
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surface,
          shape: BoxShape.circle,
        ),
        child: AppIcon(AppIcons.chevronLeft, size: 20, color: AppColors.ink),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import '../model/trash.dart';
import 'app_icons.dart';
import 'empty_state.dart';
import 'haptics.dart';
import 'toast_overlay.dart';
import 'task_card.dart';
import 'task_detail_sheet.dart';
import 'theme.dart';

/// 「最近删除」：删掉的任务和清单在这里留一天，随时能捞回来。
///
/// 为什么要有：删除是最容易误触、也最伤人的操作。以前删掉就是 DELETE，
/// 点错一下那一条就永远没了。现在删除只是打个时间戳，这里能看到还剩多久，
/// 一天之内随时恢复；过期由启动时的清理真正删掉，不占地方。
class TrashScreen extends StatefulWidget {
  const TrashScreen({
    super.key,
    required this.entries,
    required this.onRestore,
    required this.onRestoreList,
    required this.onPurgeAll,
  });

  /// 已经在回收站里的条目（任务和清单混在一起，最近的在前）。
  final List<TrashEntry> entries;

  /// 恢复一条任务。
  final void Function(TaskItem task) onRestore;

  /// 恢复一张清单。
  final void Function(String name) onRestoreList;

  /// 立刻清空（等同「等一天过去」）。
  final Future<void> Function() onPurgeAll;

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  late List<TrashEntry> _entries = List.of(widget.entries);

  /// 这条还能留多久（不到一小时显示分钟）。
  String _left(DateTime deletedAt) {
    final left = deletedAt.add(const Duration(days: 1)).difference(DateTime.now());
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

  Future<void> _restore(TrashEntry entry) async {
    Haptics.medium();
    setState(() => _entries.removeWhere((item) => identical(item, entry)));
    final task = entry.task;
    if (task != null) {
      widget.onRestore(task);
    } else if (entry.listName != null) {
      widget.onRestoreList(entry.listName!);
    }
    if (!mounted) return;
    showToast(
      context,
      tr('{title} 已恢复',
          args: {'title': entry.isList ? entry.listName! : (task?.title ?? '')}),
    );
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
                          tr('删掉的任务和清单留一天，随时可以要回来'),
                          style: TextStyle(fontSize: 13, color: AppColors.inkSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (_entries.isNotEmpty)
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
                                args: {'n': '${_entries.length}'})),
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
                        setState(() => _entries = const []);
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
              child: _entries.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(top: 40),
                      child: EmptyState(
                        title: tr('最近删除是空的'),
                        hint: tr('删掉的任务和清单会在这里留一天。'),
                        icon: AppIcons.archiveBox,
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                          16, 4, 16, bottomInset(context) + 20),
                      itemCount: _entries.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final entry = _entries[index];
                        final task = entry.task;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(left: 10, bottom: 4),
                              child: Text(
                                // 先标类型，再标还能留多久：任务和清单混在一起，
                                // 一眼要能看出这条是什么、什么时候会消失。
                                '${entry.isList ? tr('清单') : tr('任务')} · ${_left(entry.deletedAt)}',
                                style: TextStyle(
                                    fontSize: 12, color: AppColors.inkTertiary),
                              ),
                            ),
                            if (entry.isList)
                              _ListTrashCard(
                                name: entry.listName ?? '',
                                onRestore: () => _restore(entry),
                              )
                            else if (task != null)
                              TaskCard(
                                task: task,
                                // 左滑恢复：这是这一页唯一真正要做的事。
                                leftActionIcon: AppIcons.undo,
                                leftActionLabel: tr('恢复'),
                                onLeftAction: () => _restore(entry),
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
            if (_entries.isNotEmpty)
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

/// 回收站里的一张清单：没有任务卡那么长的字段，只显示名字和「恢复」。
class _ListTrashCard extends StatelessWidget {
  const _ListTrashCard({required this.name, required this.onRestore});

  final String name;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceRaised,
        borderRadius: AppRadius.card,
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Row(
        children: [
          AppIcon(AppIcons.cards, size: 20, color: AppColors.inkSecondary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.cardTitle.copyWith(fontSize: 16),
            ),
          ),
          TextButton(
            onPressed: onRestore,
            child: Text(tr('恢复')),
          ),
        ],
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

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
        // 这一页是整页（不是从底部弹上来的）：顶部留白和「近期完成」一样，
        // 由 topInset 让开状态栏；底部交给固定按钮那一条自己留安全区。
        top: false,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 头部和「近期完成」逐行对齐：返回键单独一行，标题在它**下面**，
            // 副标题再下面。以前标题和返回键挤在同一行，两个页面看起来不像
            // 一套东西。
            Padding(
              padding: EdgeInsets.fromLTRB(20, topInset(context) + 6, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _BackButton(
                    key: const ValueKey('trash_back'),
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(height: 16),
                  Text(tr('最近删除'), style: AppText.pageTitle),
                  const SizedBox(height: 3),
                  Text(
                    tr('删掉的任务和清单留一天，随时可以要回来'),
                    style: AppText.pageSubtitle,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: _entries.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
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
                                // 最近删除里的卡只能恢复 / 查看，点一下不能
                                // 触发完成（这里的任务本来就不该被改状态）。
                                tapToComplete: false,
                              ),
                          ],
                        );
                      },
                    ),
            ),
            // 清空固定在页面最底部（在滚动区域之外）：列表再长，它也在原位。
            // 一条都没有时整块不出现——一个点不动的按钮比没有按钮更让人困惑。
            if (_entries.isNotEmpty) _bottomActions(context),
          ],
        ),
      ),
    );
  }

  /// 底部固定的一条：一句说明 + 「清空」。
  Widget _bottomActions(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, bottomInset(context) + 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('超过一天会自动清除，不留占用空间。'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppColors.inkTertiary),
          ),
          const SizedBox(height: 8),
          Material(
            // 危险动作但不需要喊：淡红底 + 红字，确认框才是真正拦人的那道门。
            color: AppColors.priorityHigh.withValues(alpha: 0.14),
            // 圆角走项目 token，和卡片、底栏一致，不另写数值。
            borderRadius: AppRadius.card,
            child: InkWell(
              key: const ValueKey('trash_clear'),
              borderRadius: AppRadius.card,
              onTap: _confirmClear,
              child: SizedBox(
                height: 48,
                width: double.infinity,
                child: Center(
                  child: Text(
                    tr('清空'),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.priorityHigh,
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

  /// 清空是不可撤销的：先问一句，避免误触。
  Future<void> _confirmClear() async {
    if (_entries.isEmpty) return;
    Haptics.medium();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.sheetCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.card),
        title: Text(tr('清空最近删除？'),
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.ink)),
        content: Text(tr('这 {n} 条会被彻底删除，无法恢复。',
            args: {'n': '${_entries.length}'}),
            style: TextStyle(
                fontSize: 15, height: 1.5, color: AppColors.inkSecondary)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('清空'),
                style: TextStyle(color: AppColors.overdueMark)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await widget.onPurgeAll();
    if (!mounted) return;
    setState(() => _entries = const []);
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
  const _BackButton({super.key, required this.onTap});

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

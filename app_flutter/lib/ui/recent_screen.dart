import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'app_icons.dart';
import 'empty_state.dart';
import 'task_card.dart';
import 'theme.dart';
import 'toast_overlay.dart';
import 'settings_page_header.dart';

/// 「近期完成」：单独一页，最近七天做完的事。
///
/// 做完的事最容易忘，所以把最近完成的东西摆在一起，随时能捡回来。
///
/// 每一行都记着它是什么时候做完的（完成时间就写在卡片第二行）。手势是反过来的：
///
/// * **左滑** 改回未完成 —— 露出来的是那支往回拐的箭头，也就是「返回」。
/// * **右滑** 打开这条任务的详情 —— 只是看，不改完成状态。
class RecentScreen extends StatefulWidget {
  const RecentScreen({
    super.key,
    required this.tasks,
    required this.onReopen,
    required this.onOpen,
  });

  /// 已经完成、并且是最近七天完成的任务。
  final List<TaskItem> tasks;

  /// 把一条已完成的任务改回未完成。
  final ValueChanged<TaskItem> onReopen;

  /// 打开一条任务的详情。
  final ValueChanged<TaskItem> onOpen;

  /// 最近七天内完成的任务，按完成时间从新到旧排。
  static List<TaskItem> recentCompleted(List<TaskItem> tasks,
      {Duration window = const Duration(days: 7)}) {
    final now = DateTime.now();
    final cutoff = now.subtract(window);
    final done = <TaskItem>[];
    for (final task in tasks) {
      // 重复任务的完成记录是「某一天完成了」，不在 done 上：每一条记录都
      // 单独算一条已完成，这样「今天把每天的任务做掉」也能在这里看到。
      if (task.repeat != RepeatRule.none) {
        for (final stamp in task.completedDays) {
          // 完成记录带时刻（yyyy-mm-ddTHH:mm）；旧数据只有日期也能解析。
          final at = timeOfStamp(stamp);
          if (at == null || at.isBefore(cutoff)) continue;
          done.add(task.copyWith(done: true, completedAt: at));
        }
        continue;
      }
      if (!task.done) continue;
      final completedAt = task.completedAt;
      // 没有完成时间的（老数据）不看：宁可少列一条，也不要把很久以前的事
      // 摆到「最近」里。
      if (completedAt == null || completedAt.isBefore(cutoff)) continue;
      if (completedAt.isAfter(now.add(const Duration(minutes: 1)))) continue;
      done.add(task);
    }
    done.sort((a, b) {
      final left = a.completedAt ?? DateTime(0);
      final right = b.completedAt ?? DateTime(0);
      return right.compareTo(left);
    });
    return done;
  }

  @override
  State<RecentScreen> createState() => _RecentScreenState();
}

class _RecentScreenState extends State<RecentScreen> {
  /// 这一页自己的副本：改回未完成的一条立刻从列表里走掉，不用等首页重排。
  late final List<TaskItem> _tasks = List.of(widget.tasks);

  void _reopen(TaskItem task) {
    Haptics.medium();
    setState(() => _tasks.removeWhere((item) => item.id == task.id));
    widget.onReopen(task);
    showToast(context, tr('{title} 已改回未完成', args: {'title': task.title}));
  }

  void _open(TaskItem task) {
    Haptics.select();
    widget.onOpen(task);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _tasks.isEmpty
                        ? Padding(
                            padding: EdgeInsets.fromLTRB(
                                20, settingsContentTop(context) + 24, 20, 32),
                            child: EmptyState(
                              title: tr('这七天还没有完成的任务'),
                              hint: tr('做完一件事，它就会出现在这里。'),
                              icon: AppIcons.archive,
                            ),
                          )
                        : _list(),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SettingsHeaderOverlay(
                        child: SettingsPageHeader(
                      backKey: const ValueKey('recent_back'),
                      title: tr('近期完成'),
                      subtitle: tr('最近七天完成的任务'),
                    )),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list() {
    return ListView.separated(
      // 16dp 的左右留白跟其他列表一致；底部给系统手势条留出位置。
      padding: EdgeInsets.fromLTRB(
          16, settingsContentTop(context), 16, bottomInset(context) + 20),
      itemCount: _tasks.length,
      separatorBuilder: (_, __) => SizedBox(height: AppMetrics.listGap),
      itemBuilder: (context, index) {
        final task = _tasks[index];
        return TaskCard(
          // 列表会随完成时间变化；key 让卡片按任务 id 匹配，删除 / 重排时
          // 不会把上一张卡的内部状态（位移、退场动画）带到下一条。
          key: ValueKey(task.id),
          task: task,
          // 左滑：改回未完成。图标是那支往回拐的箭头。
          leftActionIcon: AppIcons.undo,
          leftActionLabel: tr('改为未完成'),
          onLeftAction: () => _reopen(task),
          // 右滑：看看这条任务的详情。
          rightActionIcon: AppIcons.eye,
          rightActionLabel: tr('查看详情'),
          onRightAction: () => _open(task),
          onComplete: (_) {},
          onDelete: () {},
          onEdit: () => _open(task),
          // 这张页面里的「已完成」不该被点一下又变回未完成：点它应该什么也
          // 不发生，右滑才是查看详情。
          showCompleteBox: false,
        );
      },
    );
  }
}

/// 左上角的返回键：一枚圆底箭头，跟「统计」页那颗一样。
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
        decoration: BoxDecoration(
            color: AppColors.surface, borderRadius: AppRadius.control),
        child: Icon(Icons.arrow_back_ios_new_rounded,
            size: 17, color: AppColors.ink),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/search.dart';
import '../model/task.dart';
import 'app_icons.dart';
import 'empty_state.dart';
import 'task_card.dart';
import 'theme.dart';

/// 顶栏搜索按钮打开的那一页。
///
/// ## 为什么是整页，不是清单页里的一个输入框
///
/// 以前搜索框长在清单页顶部，而清单页和今日页几乎一模一样——于是「搜索」
/// 看起来像清单页的一部分，用户得先想到「切到清单页」才找得到它。
///
/// 现在搜索是**顶栏里的一枚图标**：任何时候点一下就是搜索，整页都是搜索。
/// 搜的是**所有任务**（跨标签），包括做完的——用户搜的是「我做过的事」，
/// 不只是「还欠着的事」。
class TaskSearchScreen extends StatefulWidget {
  const TaskSearchScreen({
    super.key,
    required this.tasks,
    required this.onComplete,
    required this.onDelete,
    required this.onEdit,
  });

  final List<TaskItem> tasks;
  final void Function(TaskItem, bool) onComplete;
  final void Function(TaskItem) onDelete;
  final void Function(TaskItem) onEdit;

  @override
  State<TaskSearchScreen> createState() => _TaskSearchScreenState();
}

class _TaskSearchScreenState extends State<TaskSearchScreen> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 搜出来的那些：没做完的在前（按提醒时间），做完的在后（最近做完的在前）。
  List<TaskItem> _results(String raw) {
    if (raw.isEmpty) return const [];
    final plan = SearchPlan.parse(raw);
    final hits = <TaskItem>[];
    for (final task in widget.tasks) {
      if (!plan.matches(task)) continue;
      // 重复任务投影到当前这一次：不然一条「每天 07:00」会显示成它当初的
      // 起始日（3 月 6 日），看着像一条很久以前就逾期的旧任务。
      hits.add(currentOccurrence(task));
    }
    hits.sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      if (a.done) {
        final aAt = a.completedAt;
        final bAt = b.completedAt;
        if (aAt != null && bAt != null) {
          final byDone = bAt.compareTo(aAt);
          if (byDone != 0) return byDone;
        } else if (aAt != null) {
          return -1;
        } else if (bAt != null) {
          return 1;
        }
      }
      return compareTasksByDue(a, b);
    });
    return hits;
  }

  /// 搜索框里的提示词：从现有标签里挑一个，用户一眼知道「可以按标签搜」。
  String _hint() {
    final tags = <String>[
      for (final task in widget.tasks)
        for (final tag in task.tags)
          if (tag.trim().isNotEmpty) tag.trim(),
    ];
    if (tags.isEmpty) return tr('请输入搜索内容');
    final picked = tags[widget.tasks.length % tags.length];
    return tr('搜索“{tag}”，或搜逾期、今天、已完成', args: {'tag': picked});
  }

  @override
  Widget build(BuildContext context) {
    final raw = _query.text.trim();
    final results = _results(raw);
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _topBar(context),
            Expanded(
              child: results.isEmpty
                  ? _empty(raw)
                  : ListView(
                      padding: EdgeInsets.fromLTRB(
                          16, 8, 16, contentBottomPadding(context)),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 4, bottom: 10),
                          child: Text(
                            tr('找到 {n} 条', args: {'n': '${results.length}'}),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.inkTertiary,
                            ),
                          ),
                        ),
                        for (final task in results)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: TaskCard(
                              key: ValueKey(task.id),
                              task: task,
                              onComplete: (done) => widget.onComplete(task, done),
                              onDelete: () => widget.onDelete(task),
                              onEdit: () => widget.onEdit(task),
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

  /// 顶上那一行：返回 + 输入框 + 取消。
  Widget _topBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(Icons.arrow_back_rounded,
                size: 22, color: AppColors.inkSecondary),
            tooltip: tr('返回'),
          ),
          Expanded(
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: AppRadius.card,
                border: Border.all(color: AppColors.surfaceBorder),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 20, color: AppColors.inkMeta),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('search_field'),
                      controller: _query,
                      focusNode: _focus,
                      autofocus: true,
                      textInputAction: TextInputAction.search,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => setState(() {}),
                      style: TextStyle(fontSize: 15, color: AppColors.ink),
                      decoration: InputDecoration(
                        hintText: _hint(),
                        hintStyle: TextStyle(
                            color: AppColors.inkMeta, fontSize: 14.5),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (_query.text.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        _query.clear();
                        setState(() {});
                        _focus.requestFocus();
                      },
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Icon(Icons.close_rounded,
                            size: 18, color: AppColors.inkMeta),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: Text(
              tr('取消'),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 没输入 / 没命中时的样子。
  ///
  /// 没输入时给三颗「快捷词」（逾期 / 今天 / 已完成）：点一下就把词填进
  /// 输入框，不用先想「搜索能搜什么」。
  Widget _empty(String raw) {
    if (raw.isEmpty) {
      // 填进去的是**翻译后的那个词**：搜索的意图词表认得每种语言的写法
      // （见 [SearchPlan]），所以在英文/日文界面里点下去也真的搜得出东西。
      final shortcuts = [tr('逾期'), tr('今天'), tr('已完成')];
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('可以搜这些'),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.inkTertiary,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final word in shortcuts)
                  GestureDetector(
                    onTap: () {
                      _query.text = word;
                      setState(() {});
                      _focus.requestFocus();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppColors.surfaceBorder),
                      ),
                      child: Text(
                        word,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    }
    return EmptyState(
      title: tr('还没有该关键词的任务'),
      hint: tr('换个词试试，或者搜「逾期」「今天」。'),
      icon: AppIcons.folderCheck,
    );
  }
}

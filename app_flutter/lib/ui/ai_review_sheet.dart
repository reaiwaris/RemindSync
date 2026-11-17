import 'package:flutter/material.dart';

import '../data/ai_client.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'haptics.dart';
import 'spring_sheet.dart';
import 'theme.dart';

/// AI 拆完之后的那张「验收页」。
///
/// **AI 不直接写进清单。** 每一条都要用户看过、勾过、改过，才算数：
/// 识别错一条、拆成三条、把备注当标题——这些都很常见，自动化到落库那一步
/// 就没有退路了。
///
/// 这一页只负责「改和勾」，落库由上层做：它拿到的是一份确认过的草稿。
///
/// ## 为什么这么高
///
/// 以前这张纸里，内容全挤在**顶部**：标题、两条任务、按钮，然后底下是一大片
/// 空白。拆出十条就更挤了——每条下面还有时间、优先级、标签。
///
/// 现在它占满整张纸：从顶部安全区下面一直到屏幕底部，中间是列表（超出就
/// 滚动），「添加 N 条」按钮固定在最下面。纸的高度被限制在**屏幕的一半**
/// 到**顶部安全区下方**之间：不会矮到只剩一条任务，也不会顶到状态栏上。
class AiReviewSheet extends StatefulWidget {
  const AiReviewSheet({
    super.key,
    required this.drafts,
  });

  /// AI 拆出来的草稿。
  final List<AiTaskDraft> drafts;

  @override
  State<AiReviewSheet> createState() => _AiReviewSheetState();
}

class _AiReviewSheetState extends State<AiReviewSheet> {
  late final List<AiTaskDraft> _drafts = List.of(widget.drafts);

  /// 每一条勾没勾。默认全勾：绝大多数时候 AI 拆得对，用户想的是「少一条」，
  /// 不是「多勾一条」。
  late final List<bool> _checked = List.filled(widget.drafts.length, true);

  int get _selectedCount => _checked.where((value) => value).length;

  void _toggle(int index, bool value) {
    Haptics.select();
    setState(() => _checked[index] = value);
  }

  void _toggleAll(bool value) {
    Haptics.select();
    setState(() {
      for (var i = 0; i < _checked.length; i++) {
        _checked[i] = value;
      }
    });
  }

  Future<void> _pickTime(int index) async {
    Haptics.select();
    final draft = _drafts[index];
    final initial = draft.dueAt ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (!mounted) return;
    final due = DateTime(
      date.year,
      date.month,
      date.day,
      time?.hour ?? initial.hour,
      time?.minute ?? initial.minute,
    );
    setState(() {
      _drafts[index] = draft.copyWith(dueAt: due);
    });
  }

  Future<void> _pickPriority(int index) async {
    Haptics.select();
    final draft = _drafts[index];
    final choice = await showModalBottomSheet<Priority>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Material(
        color: AppColors.surfaceRaised,
        borderRadius: AppRadius.sheet,
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in Priority.values.reversed)
                ListTile(
                  title: Text(
                    tr(_priorityLabel(option)),
                    style: const TextStyle(fontSize: 15),
                  ),
                  trailing: option == draft.priority
                      ? Icon(Icons.check_rounded, color: AppColors.ink)
                      : null,
                  onTap: () => Navigator.of(context).pop(option),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _drafts[index] = draft.copyWith(priority: choice);
    });
  }

  /// 切换一条的强提醒（全屏通知）。
  ///
  /// AI 会按事情的关键程度自己判，但**全屏通知很打扰**——用滥了就等于没有。
  /// 所以这里把它摆出来让人一眼看见，点一下就能改。
  void _toggleStrong(int index) {
    Haptics.select();
    final draft = _drafts[index];
    setState(() {
      _drafts[index] = draft.copyWith(strongReminder: !draft.strongReminder);
    });
  }

  /// 优先级对应的词条 key（中文原值当 key，显示时逐条 tr）。
  String _priorityLabel(Priority priority) {
    switch (priority) {
      case Priority.high:
        return '高';
      case Priority.medium:
        return '中';
      case Priority.low:
        return '低';
      case Priority.none:
        return '不';
    }
  }

  @override
  Widget build(BuildContext context) {
    final allChecked = _selectedCount == _drafts.length;
    final media = MediaQuery.of(context);
    // 下限：屏幕的一半。上限：顶到安全区下面为止。
    final minHeight = media.size.height * 0.5;
    final maxHeight = media.size.height - media.padding.top;
    return Material(
      color: AppColors.page,
      borderRadius: AppRadius.sheet,
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: minHeight,
            maxHeight: maxHeight,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: AppGap.gapMd),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('AI 识别出 {n} 条', args: {'n': '${_drafts.length}'}),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => _toggleAll(!allChecked),
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: Text(
                          allChecked ? tr('全不选') : tr('全选'),
                          style: TextStyle(
                            fontSize: 13.5,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppGap.gapSm),
                Text(
                  tr('确认后才会加入清单，改错了直接在这里改。'),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.inkSecondary,
                  ),
                ),
                const SizedBox(height: AppGap.gapMd),
                Expanded(
                  child: ListView.separated(
                    itemCount: _drafts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: AppGap.gapSm),
                    itemBuilder: (context, index) => _row(index),
                  ),
                ),
                const SizedBox(height: AppGap.gapLg),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: _selectedCount == 0
                        ? null
                        : () {
                            Haptics.select();
                            final chosen = <AiTaskDraft>[];
                            for (var i = 0; i < _drafts.length; i++) {
                              if (_checked[i]) chosen.add(_drafts[i]);
                            }
                            Navigator.of(context).pop(chosen);
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.ink,
                      foregroundColor: AppColors.onInk,
                      shape: RoundedRectangleBorder(
                        borderRadius: AppRadius.control,
                      ),
                    ),
                    child: Text(
                      tr('添加 {n} 条', args: {'n': '$_selectedCount'}),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(int index) {
    final draft = _drafts[index];
    final checked = _checked[index];
    return Material(
      color: AppColors.surface,
      borderRadius: AppRadius.card,
      child: InkWell(
        borderRadius: AppRadius.card,
        onTap: () => _toggle(index, !checked),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  checked
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                  color: checked ? AppColors.ink : AppColors.inkTertiary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      initialValue: draft.title,
                      maxLines: 2,
                      minLines: 1,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.35,
                        color: AppColors.ink,
                      ),
                      decoration: const InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                      onChanged: (value) {
                        _drafts[index] = _drafts[index].copyWith(title: value);
                      },
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _metaButton(
                          icon: Icons.schedule_rounded,
                          label: draft.dueAt == null
                              ? tr('没有时间')
                              : _formatDue(draft),
                          onTap: () => _pickTime(index),
                        ),
                        _metaButton(
                          icon: Icons.flag_rounded,
                          label: tr(_priorityLabel(draft.priority)),
                          onTap: () => _pickPriority(index),
                        ),
                        _metaButton(
                          icon: Icons.notifications_none_rounded,
                          label: _leadLabel(draft.remindMinutes),
                          onTap: null,
                        ),
                        _strongButton(index),
                        for (final tag in draft.tags)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.chipFill,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              tag,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppColors.inkMeta,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (draft.notes != null && draft.notes!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        draft.notes!,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          color: AppColors.inkMeta,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metaButton({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.chipFill,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: AppColors.inkMeta),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: AppColors.inkMeta),
            ),
          ],
        ),
      ),
    );
  }

  /// 强提醒的开关胶囊：开着的时候反白，一眼能看出来。
  Widget _strongButton(int index) {
    final on = _drafts[index].strongReminder;
    return GestureDetector(
      onTap: () => _toggleStrong(index),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: on ? AppColors.ink : AppColors.chipFill,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              on ? Icons.alarm_on_rounded : Icons.alarm_off_rounded,
              size: 13,
              color: on ? AppColors.onInk : AppColors.inkMeta,
            ),
            const SizedBox(width: 4),
            Text(
              tr('强提醒'),
              style: TextStyle(
                fontSize: 12,
                color: on ? AppColors.onInk : AppColors.inkMeta,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 提前多少分钟提醒，说成人话。
  String _leadLabel(int minutes) {
    if (minutes <= 0) return tr('到点提醒');
    if (minutes < 60) {
      return tr('提前 {n} 分钟', args: {'n': '$minutes'});
    }
    if (minutes < 60 * 24) {
      return tr('提前 {n} 小时', args: {'n': '${minutes ~/ 60}'});
    }
    return tr('提前 {n} 天', args: {'n': '${minutes ~/ (60 * 24)}'});
  }

  /// 时间显示成「11-17 09:30」这种。跨一整段时间的后面再补一段结束时间。
  String _formatDue(AiTaskDraft draft) {
    final due = draft.dueAt!;
    final now = DateTime.now();
    final month = due.month.toString().padLeft(2, '0');
    final day = due.day.toString().padLeft(2, '0');
    final hour = due.hour.toString().padLeft(2, '0');
    final minute = due.minute.toString().padLeft(2, '0');
    final end = draft.dueEnd == null ? '' : ' → ${_clock(draft.dueEnd!)}';
    if (due.year == now.year) {
      return '$month-$day $hour:$minute$end';
    }
    return '${due.year}-$month-$day $hour:$minute$end';
  }

  /// 「09:30」
  String _clock(DateTime time) {
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

/// 打开验收页。返回用户确认后的草稿（取消返回 null）。
Future<List<AiTaskDraft>?> showAiReviewSheet(
  BuildContext context, {
  required List<AiTaskDraft> drafts,
}) {
  Haptics.select();
  return showSpringSheet<List<AiTaskDraft>>(
    context,
    builder: (context) => AiReviewSheet(drafts: drafts),
  );
}

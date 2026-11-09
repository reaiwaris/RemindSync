import 'package:flutter/material.dart';

import '../model/task.dart';
import 'composer_sheet.dart';

/// 任务详情面板。
///
/// 这里**直接复用「新建任务」那张纸**（[ComposerSheet]），不再另画一套：
/// 两套手写布局曾经反复走样（高度、标签、底色、顶栏位置都不一样），复用之后
/// 「加任务」和「改任务」在结构上不可能不一致。
///
/// 这张纸上没有顶栏、没有「取消 / 保存」：标题就是标题，备注有就显示、
/// 没有就只剩标题；底下那一排是时间 / 提醒 / 优先级 / 重复 / 标签，右下角
/// 一颗对勾。改完直接关掉也会存下来（[ComposerSheet] 在退出时判断有没有改动）。
///
/// 唯一多出来的是「删除任务」，只在编辑已有任务时出现。
class TaskEditorSheet extends StatelessWidget {
  const TaskEditorSheet({
    super.key,
    required this.task,
    required this.lists,
    this.onSave,
    this.onDelete,
  });

  final TaskItem task;
  final List<String> lists;
  final ValueChanged<TaskItem>? onSave;

  /// 编辑已有任务时传进来：会出现「删除任务」。新建任务时为 null。
  final ValueChanged<DeleteScope>? onDelete;

  @override
  Widget build(BuildContext context) {
    return ComposerSheet(
      key: ValueKey<String>('edit-${task.id}'),
      task: task,
      lists: lists,
      onSave: onSave,
      onDelete: onDelete,
      // 备注有就摆出来，没有就只剩标题；要加备注就在标题里按一次换行。
      notesAlwaysVisible: false,
      showTagChips: true,
    );
  }
}

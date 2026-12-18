import 'package:flutter/material.dart';

import '../model/task.dart';
import 'task_editor.dart';

/// 任务详情面板。
///
/// 这里**直接复用「新建任务」那个弹窗**（[TaskEditorSheet]），不再另画一套：
/// 两套手写布局曾经反复走样（高度、标签、底色、顶栏位置都不一样），复用之后
/// 「加任务」和「改任务」在结构上不可能不一致。
///
/// 唯一多出来的是底部那个「删除任务」，只在编辑已有任务时出现。
class TaskDetailSheet extends StatelessWidget {
  const TaskDetailSheet({
    super.key,
    required this.task,
    required this.lists,
    this.folderIcons = const <String, String>{},
    this.onDelete,
    this.onSave,
  });

  final TaskItem task;
  final List<String> lists;

  /// 文件夹名 → 手动选的图标 id（文件夹选择器里画图标用）。
  final Map<String, String> folderIcons;
  final ValueChanged<DeleteScope>? onDelete;
  final ValueChanged<TaskItem>? onSave;

  @override
  Widget build(BuildContext context) {
    return TaskEditorSheet(
      key: ValueKey<String>('edit-${task.id}'),
      task: task,
      lists: lists,
      folderIcons: folderIcons,
      onSave: onSave,
      onDelete: onDelete,
    );
  }
}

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
    this.folderIcons = const <String, String>{},
    this.onSave,
    this.onDelete,
  });

  final TaskItem task;
  final List<String> lists;

  /// 文件夹名 → 手动选的图标 id（文件夹选择器里画图标用）。
  final Map<String, String> folderIcons;
  final ValueChanged<TaskItem>? onSave;

  /// 编辑已有任务时传进来：会出现「删除任务」。新建任务时为 null。
  final ValueChanged<DeleteScope>? onDelete;

  @override
  Widget build(BuildContext context) {
    return ComposerSheet(
      key: ValueKey<String>('edit-${task.id}'),
      task: task,
      lists: lists,
      folderIcons: folderIcons,
      onSave: onSave,
      onDelete: onDelete,
      // 备注一直摆着：这张纸现在有固定高度了，空出来的那一截正好是备注
      // 的位置——要写备注不用再在标题里按一次换行「召唤」它。
      notesAlwaysVisible: true,
      showTagChips: true,
      // 标题右边那两枚图标（AI 识别 / ⋮）**不画**：它们是「采集」用的入口
      // （把一句话、一张照片拆成任务），改一条已经存在的任务用不上，
      // 挂在那里只会让人以为编辑也能被 AI 重写。
      showCaptureActions: false,
      // 这张纸留一块呼吸的高度：编辑时内容本来就短，不撑高就贴着屏幕
      // 最底下像一块补丁。随手记一条那张不加（键盘已经占着位置了）。
      roomy: true,
    );
  }
}

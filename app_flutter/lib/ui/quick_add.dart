import 'package:flutter/material.dart';

import '../model/task.dart';
import 'composer_sheet.dart';
import 'haptics.dart';

/// 打开「快捷添加」：一句话建一条任务。
///
/// 用户点「+」时先拿到的就是这一张纸，而不是一整个表单：随手记一件事的时候，
/// 键盘已经弹出来、光标已经在闪，用户只需要打一句「明天九点开会 #工作」。
/// 标题里认出来的时间会画成灰底圆角，明说它不算进标题；存下来的标题是「开会」。
///
/// 需要细调（提醒、优先级、重复、备注）就用底部那一排按钮，不用换页面。
Future<void> showQuickAdd(
  BuildContext context, {
  required TaskItem draft,
  required List<String> lists,
  required ValueChanged<TaskItem> onSave,
}) {
  Haptics.select();
  // 不用弹簧弹窗：那个会把背后的页面缩小，用户只是想加一条，
  // 页面不该「被推下去」。要的是和「清单详情」一样的那张纸。
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.28),
    builder: (context) => ComposerSheet(
      task: draft,
      lists: lists,
      onSave: onSave,
      autofocus: true,
    ),
  );
}

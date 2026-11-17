import 'package:flutter/material.dart';

import '../data/ai_client.dart';
import '../model/task.dart';
import 'adaptive.dart';
import 'composer_sheet.dart';
import 'haptics.dart';
import 'spring_sheet.dart';

/// 打开「快捷添加」：一句话建一条任务。
///
/// 用户点「+」时先拿到的就是这一张纸，而不是一整个表单：随手记一件事的时候，
/// 键盘已经弹出来、光标已经在闪，用户只需要打一句「明天九点开会 #工作」。
/// 标题里认出来的时间会画成灰底圆角，明说它不算进标题；存下来的标题是「开会」。
///
/// 需要细调（提醒、优先级、重复、备注）就用底部那一排按钮，不用换页面。
///
/// 手机上和「清单详情」走**同一个**入口（[showSpringSheet]）：同一套动画、
/// 同一层遮罩、点空白关掉、抓住把手往下滑也关掉。两个入口以前各写各的，
/// 行为对不上，用户按「新增」和按「编辑」得到两套不同的弹窗。
Future<void> showQuickAdd(
  BuildContext context, {
  required TaskItem draft,
  required List<String> lists,
  required ValueChanged<TaskItem> onSave,
  Future<void> Function(List<AiTaskDraft> drafts)? onAiDrafts,
}) {
  Haptics.select();
  Widget builder(BuildContext context) => ComposerSheet(
        task: draft,
        lists: lists,
        onSave: onSave,
        onAiDrafts: onAiDrafts,
        // 快捷添加里带语音条：「先说一句，再改两个字」比纯打字快。
        // 编辑已有任务那张纸不带——改一件东西不需要重说一遍。
        showVoice: true,
        // 键盘照旧自动弹：这张纸的本职是「打一句话」，语音是它多出来的一只手。
        autofocus: true,
      );
  // 平板上仍然是底部面板：快捷添加是「随手记一句」，从屏幕中间弹出来
  // 反而离手指远。
  if (AppLayout.of(context).isTablet) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x47000000),
      builder: builder,
    );
  }
  return showSpringSheet<void>(context, builder: builder);
}

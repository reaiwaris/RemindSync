import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'app_icons.dart';
import 'haptics.dart';
import 'reminder_picker.dart';
import 'theme.dart';

/// 剪贴板 / 无障碍识别到任务后的快捷添加条。
///
/// 跟设计稿一致：**一条扁胶囊**，左边两行（标题、日期时间 + 铃铛数量），
/// 右边一颗「添加」。不遮挡内容，也不跳编辑页——用户只是想收下这句话。
class ClipboardOfferCard extends StatefulWidget {
  const ClipboardOfferCard({
    super.key,
    required this.text,
    required this.title,
    required this.dueAt,
    required this.reminders,
    required this.onAdd,
    required this.onDismiss,
  });

  /// 剪贴板原文（只做兜底，不展示）。
  final String text;

  /// 解析出来的标题。
  final String title;

  /// 解析出来的提醒时刻。
  final DateTime dueAt;

  /// 提前多少分钟（0 = 准点）。
  final List<int> reminders;

  /// 点「添加」：带着最终标题、时间、提醒去建任务。
  final void Function(String title, DateTime dueAt, List<int> reminders) onAdd;

  final VoidCallback onDismiss;

  @override
  State<ClipboardOfferCard> createState() => _ClipboardOfferCardState();
}

class _ClipboardOfferCardState extends State<ClipboardOfferCard> {
  late DateTime _due = widget.dueAt;
  late List<int> _reminders = [...widget.reminders];

  /// 5 秒没人理就自己消失：这是一条「顺手的建议」，不该一直占着屏幕。
  Timer? _away;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _away = Timer(const Duration(seconds: 5), _leave);
  }

  void _leave() {
    if (!mounted || _gone) return;
    _gone = true;
    widget.onDismiss();
  }

  @override
  void dispose() {
    _away?.cancel();
    super.dispose();
  }

  String _timeLabel() {
    final hm = '${_due.hour.toString().padLeft(2, '0')}:'
        '${_due.minute.toString().padLeft(2, '0')}';
    return tr('{month}月{day}日 {hm}', args: {
      'month': '${_due.month}',
      'day': '${_due.day}',
      'hm': hm,
    });
  }

  /// 设计稿里铃铛旁边只有一个数字：有几个提醒。
  String _bellCount() => '${_reminders.isEmpty ? 0 : _reminders.length}';

  Future<void> _pickTime() async {
    Haptics.select();
    final date = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_due),
    );
    if (time == null || !mounted) return;
    setState(() {
      _due = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  Future<void> _pickReminders() async {
    Haptics.select();
    final picked = await showReminderPicker(
      context,
      selected: Set.of(_reminders),
      strong: false,
    );
    if (picked == null || !mounted) return;
    setState(() => _reminders = picked.offsets.toList()..sort());
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      // 弹性曲线：卡片是「弹」出来的，不是突然冒出来的。
      duration: const Duration(milliseconds: 520),
      curve: Curves.elasticOut,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.scale(
          scale: 0.86 + 0.14 * t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * 18),
            child: child,
          ),
        ),
      ),
      // 上、下、左、右都能划掉：一个 Dismissible 只吃一个方向，
      // 所以两层套起来——外层管上下，内层管左右。
      child: Dismissible(
        key: const ValueKey('clipboard_offer_vertical'),
        direction: DismissDirection.vertical,
        onDismissed: (_) => widget.onDismiss(),
        child: Dismissible(
          key: const ValueKey('clipboard_offer'),
          direction: DismissDirection.horizontal,
          onDismissed: (_) => widget.onDismiss(),
          child: Container(
          // 设计稿：整卡 100% × 58dp，无阴影，颜色跟随深浅色主题。
          height: 58,
          padding: const EdgeInsets.fromLTRB(16, 0, 9, 0),
          decoration: BoxDecoration(
            color: AppColors.surface,
            // 圆角跟随用户设置（和卡片、弹窗一个来源），且不加描边：
            // 悬浮卡是压在页面上的，多一条边就显得像另一套控件。
            borderRadius: BorderRadius.circular(AppRadius.base),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 20,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        // 点时间就地改，不用打开编辑页。
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _pickTime,
                          child: Text(
                            _timeLabel(),
                            style: TextStyle(
                              fontSize: 16,
                              color: AppColors.inkSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _pickReminders,
                          child: Row(
                            children: [
                              AppIcon(AppIcons.bell,
                                  size: 16, color: AppColors.inkSecondary),
                              const SizedBox(width: 6),
                              Text(
                                _bellCount(),
                                style: TextStyle(
                                  fontSize: 16,
                                  color: AppColors.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  final title = widget.title.trim();
                  if (title.isEmpty) return;
                  Haptics.medium();
                  widget.onAdd(title, _due, List.of(_reminders));
                },
                child: Container(
                  width: 70,
                  // 平板上这颗「添加」也要够 44dp——它是这张浮卡上唯一的动作，
                  // 卡片本身 58 高，放得下。手机保持 40。
                  height: AppLayout.of(context).isTablet ? 44 : 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.ink,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    tr('添加'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.page,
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
}

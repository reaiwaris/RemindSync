import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'app_icons.dart';
import 'haptics.dart';
import 'reminder_picker.dart';
import 'theme.dart';

/// 识别卡离屏幕顶端的距离：**安全区下方再 5dp**。
///
/// 手机（单列）和平板（三栏）都用这一个函数算，避免两边一个贴顶、一个贴底。
/// 卡片是浮在页面上的临时建议，压在最上面比压在底部栏上更不容易挡住正在看
/// 的清单，也不会被底部栏的手势区吃掉。
double clipOfferTop(BuildContext context) =>
    MediaQuery.paddingOf(context).top + AppMetrics.clipOfferTopGap;

/// 复制 / 无障碍识别到任务后的快捷添加卡。
///
/// 设计上与清单卡片是同一套东西：
///
///  * 圆角 **5px**（[AppMetrics.clipOfferRadius]，不跟随全局圆角）；
///  * 标题 [AppText.cardTitle]（17/w600）、时间与铃铛 [AppText.cardMeta]（13）
///    ——和清单卡片同一支样式，不是另写一套；
///  * 铃铛图标 [AppMetrics.cardMetaIcon]（14），行内间距
///    [AppMetrics.cardMetaGap]（5）；
///  * 右边一颗「添加」，圆角 **4px**（[AppMetrics.clipOfferButtonRadius]）。
///
/// 出现时 200ms 淡入 + 轻微下移（由外层的 `AnimatedSwitcher` 负责，见
/// `HomeShell._clipboardOverlay`）；这里只保留「点时间改时间 / 点铃铛改提前量 /
/// 滑动忽略 / 5 秒自动收起」。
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
    // 上、下、左、右都能划掉：一个 Dismissible 只吃一个方向，
    // 所以两层套起来——外层管上下，内层管左右。
    return Dismissible(
      key: const ValueKey('clipboard_offer_vertical'),
      direction: DismissDirection.vertical,
      onDismissed: (_) => widget.onDismiss(),
      child: Dismissible(
        key: const ValueKey('clipboard_offer'),
        direction: DismissDirection.horizontal,
        onDismissed: (_) => widget.onDismiss(),
        child: Container(
          key: const ValueKey('clip_offer_surface'),
          // 设计稿：整卡 100% × 58dp，无阴影，颜色跟随深浅色主题。
          height: 58,
          padding: const EdgeInsets.fromLTRB(16, 0, 9, 0),
          decoration: BoxDecoration(
            color: AppColors.surface,
            // 5px 圆角是这张卡的设计值，和清单卡片一样都**不加描边**：
            // 它是压在页面上的临时建议，多一条边就显得像另一个控件。
            borderRadius:
                BorderRadius.circular(AppMetrics.clipOfferRadius),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 标题与清单卡片同一支样式（17/w600）。
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.cardTitle,
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        // 点时间就地改，不用打开编辑页。
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _pickTime,
                          child: Text(_timeLabel(), style: AppText.cardMeta),
                        ),
                        // 与清单卡片第二行同样的间距。
                        const SizedBox(width: AppMetrics.cardMetaGap),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _pickReminders,
                          child: Row(
                            children: [
                              AppIcon(
                                AppIcons.bell,
                                size: AppMetrics.cardMetaIcon,
                                color: AppColors.inkMeta,
                              ),
                              const SizedBox(width: AppMetrics.cardMetaGap),
                              Text(_bellCount(), style: AppText.cardMeta),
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
                  key: const ValueKey('clip_offer_add'),
                  width: 70,
                  // 平板上这颗「添加」也要够 44dp——它是这张浮卡上唯一的动作，
                  // 卡片本身 58 高，放得下。手机保持 40。
                  height: AppLayout.of(context).isTablet ? 44 : 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.ink,
                    // 按钮圆角 4px（设计稿），不跟卡片一起变。
                    borderRadius: BorderRadius.circular(
                      AppMetrics.clipOfferButtonRadius,
                    ),
                  ),
                  child: Text(
                    tr('添加'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      // 压在 ink 色块上：必须用 onInk，canvas 在玻璃模式下是透明的。
                      color: AppColors.onInk,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 出现/消失的动画时长：200ms。
const Duration clipOfferAnimation = Duration(milliseconds: 200);

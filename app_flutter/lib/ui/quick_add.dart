import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';

import '../data/license.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import '../voice/quick_parse.dart';
import 'app_icons.dart';
import 'background.dart';
import 'adaptive.dart';
import 'reminder_picker.dart';
import 'task_editor.dart';
import 'theme.dart';

/// 新任务默认提前多久提醒（分钟），和全屏编辑器保持一致。
const int _defaultLeadMinutes = 5;

/// 打开「快捷添加」：一条浮在键盘上方的圆角输入栏。
///
/// 用户点「+」时先拿到的是这一条，而不是一整个编辑表单：随手记一件事的时候，
/// 键盘已经弹出来、光标已经在闪，用户只需要打一句「明天 18 点交方案」。
/// 需要细调（优先级、备注、父任务……）再点右下角那个展开按钮，它会长成完整的
/// 编辑页——两个形态是同一张纸的大小变化，不是两个页面。
Future<void> showQuickAdd(
  BuildContext context, {
  required TaskItem draft,
  required List<String> lists,
  required ValueChanged<TaskItem> onSave,
}) {
  Haptics.select();
  // 不用弹簧弹窗：那个会把背后的页面缩小，用户只是想加一条，
  // 页面不该「被推下去」。要的是和「同步」面板一样的原地展开。
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.28),
    builder: (context) =>
        QuickAddSheet(draft: draft, lists: lists, onSave: onSave),
  );
}

/// 快捷添加栏本身：一个输入框、一行图标按钮，右下角展开 + 添加。
class QuickAddSheet extends StatefulWidget {
  const QuickAddSheet({
    super.key,
    required this.draft,
    required this.lists,
    required this.onSave,
  });

  /// 草稿：带着默认时间、默认清单进来，展开成完整编辑页时也是从它起步。
  final TaskItem draft;
  final List<String> lists;
  final ValueChanged<TaskItem> onSave;

  @override
  State<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<QuickAddSheet>
    with SingleTickerProviderStateMixin {
  /// 展开进度：0 = 一条输入栏，1 = 完整的编辑页。
  ///
  /// 高度由 [AnimatedSize] 负责（同一个时长、同一条曲线），这里只管两层的
  /// 交叉淡入淡出，两边同步才不会出现「先长高、后换内容」的割裂感。
  late final AnimationController _expand = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    reverseDuration: const Duration(milliseconds: 240),
  );

  late final Animation<double> _fadeOut =
      CurvedAnimation(parent: _expand, curve: Curves.easeOutCubic);
  late final Animation<double> _fadeIn = CurvedAnimation(
    parent: _expand,
    curve: const Interval(0.15, 1, curve: Curves.easeOutCubic),
  );

  /// 输入框里的文字。草稿带着标题进来时（从剪贴板创建），预填在这里。
  late final TextEditingController _text =
      TextEditingController(text: widget.draft.title);
  final FocusNode _focus = FocusNode();

  late String _list = widget.draft.listName ??
      (widget.lists.isNotEmpty ? widget.lists.first : tr('收件箱'));
  late String _repeat = widget.draft.repeat.label;
  late Set<int> _reminders = {
    ...(widget.draft.reminderOffsets.isEmpty
        ? const <int>[_defaultLeadMinutes]
        : widget.draft.reminderOffsets),
  };
  late bool _strong = widget.draft.strongReminder;
  late DateTime? _due = widget.draft.dueAt;
  late bool _allDay = widget.draft.isAllDay;

  /// 用户自己在大喇叭里点过提醒。点过之后，就以他选的那几个为准——
  /// 句子里那句「提醒我」不该把「5 分钟前」改回准点。
  bool _remindersPicked = false;

  /// 输入框里那句话说到的时间——边打边认，显示在左边那颗时间按钮上。
  DateTime? _spokenDue;
  bool _spokenAllDay = false;

  /// 用户自己点开时间选择器挑的。挑过之后以它为准，打字不再盖掉它。
  DateTime? _pickedDue;
  bool _pickedAllDay = false;

  bool _expanded = false;

  // 词条 key 表（不是展示文案）：显示时逐条走 tr()。
  static const List<String> _repeats = ['不重复', '每天', '周一至周五', '每周', '每月', '每年']; // l10n-key

  @override
  void initState() {
    super.initState();
    // 草稿里已经有字（从剪贴板带过来的、或别处传进来的）：先认一遍时间，
    // 左边那颗时间按钮一打开就是对的。
    final initial = _text.text.trim();
    if (initial.isNotEmpty) {
      final parsed = QuickParse.parse(initial);
      _spokenDue = parsed.dueAt;
      _spokenAllDay = parsed.isAllDay;
    }
  }

  @override
  void dispose() {
    _expand.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /* ---------------------------------------------------------------- */
  /* 从一句话到一条任务                                                */
  /* ---------------------------------------------------------------- */

  /// 这一栏现在认下来的时间：手选 > 话里的 > 草稿带来的。
  DateTime? get _effectiveDue => _pickedDue ?? _spokenDue ?? _due;

  bool get _effectiveAllDay {
    if (_pickedDue != null) return _pickedAllDay;
    if (_spokenDue != null) return _spokenAllDay;
    return _allDay;
  }

  /// 边打边认时间：打完「明天 18 点」，左边那颗按钮就变成「明天 18:00」。
  void _onTextChanged(String value) {
    final raw = value.trim();
    if (raw.isEmpty) {
      if (_spokenDue != null) {
        setState(() {
          _spokenDue = null;
          _spokenAllDay = false;
        });
      }
      return;
    }
    final parsed = QuickParse.parse(raw);
    if (parsed.dueAt == _spokenDue && parsed.isAllDay == _spokenAllDay) return;
    setState(() {
      _spokenDue = parsed.dueAt;
      _spokenAllDay = parsed.isAllDay;
    });
  }

  /// 把输入框里那句话读懂：标题、时间、优先级，以及「提前 10 分钟」这种提醒。
  ///
  /// 看不懂的部分留在标题里，不猜——猜错一个截止时间，比没有时间更糟。
  TaskItem _compose() {
    final raw = _text.text.trim();
    final parsed = raw.isEmpty ? null : QuickParse.parse(raw);

    final title = parsed == null
        ? widget.draft.title
        : (parsed.title.trim().isEmpty ? raw : parsed.title.trim());

    final due = _pickedDue ?? parsed?.dueAt ?? _due;
    final allDay = _pickedDue != null
        ? _pickedAllDay
        : (parsed?.dueAt != null ? parsed!.isAllDay : _allDay);

    // 提醒：用户在大喇叭里点过就以他选的为准；没点过才听句子的。
    //
    // 只认「提前 10 分钟」这种**明确提前量**。句子里光有「提醒我」只是一句
    // 口头语，解析器会给它 0（准点）——照那样用的话，「开会提醒我」就会把已经
    // 选好的「5 分钟前」悄悄改成准点，然后准点又响一次，看起来就是「提醒了两遍」。
    var offsets = <int>{..._reminders};
    final said = parsed?.reminderOffsetSecs;
    if (!_remindersPicked && said != null && said > 0) {
      offsets = <int>{(said / 60).round()};
    }
    final sorted = offsets.toList()..sort();

    final priority = parsed == null
        ? widget.draft.priority
        : _priorityOf(parsed.priority, widget.draft.priority);

    return TaskItem(
      id: widget.draft.id,
      title: title,
      listName: _list,
      dueAt: due,
      isAllDay: allDay,
      priority: priority,
      reminderCount: sorted.length,
      reminderOffsets: sorted,
      strongReminder: _strong,
      repeat: RepeatRuleInfo.fromLabel(_repeat),
      createdAt: widget.draft.createdAt ?? DateTime.now(),
    );
  }

  static Priority _priorityOf(String name, Priority fallback) {
    switch (name) {
      case 'high':
        return Priority.high;
      case 'medium':
        return Priority.medium;
      case 'low':
        return Priority.low;
      default:
        return fallback;
    }
  }

  /// 添加按钮：读懂这句话，存下来，收起。
  void _submit() {
    if (_text.text.trim().isEmpty) return;
    Haptics.medium();
    widget.onSave(_compose());
    Navigator.of(context).pop();
  }

  /* ---------------------------------------------------------------- */
  /* 展开 / 缩放                                                       */
  /* ---------------------------------------------------------------- */

  /// 右下角那个按钮：一条输入栏长成完整的编辑页。
  void _openFull() {
    Haptics.select();
    // 键盘先收回去：编辑页自己会重新安排焦点，留着键盘只会让动画抖两下。
    _focus.unfocus();
    setState(() => _expanded = true);
    _expand.forward();
  }

  /* ---------------------------------------------------------------- */
  /* 工具栏上的几个选择                                                */
  /* ---------------------------------------------------------------- */

  Future<void> _pickTime() async {
    Haptics.select();
    final base = _effectiveDue ?? DateTime.now().add(const Duration(hours: 1));
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: base.isBefore(now) ? now : base,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 8),
      helpText: tr('选日期'),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(base),
      helpText: tr('选时间'),
    );
    if (!mounted) return;
    setState(() {
      _pickedDue = DateTime(
        date.year,
        date.month,
        date.day,
        time?.hour ?? base.hour,
        time?.minute ?? base.minute,
      );
      _pickedAllDay = false;
    });
  }



  Future<void> _pickRepeat() async {
    final picked = await _pick(
      title: tr('重复'),
      // 选项和当前值都翻译成当前语言；状态里仍存中文 key。
      options: [for (final raw in _repeats) tr(raw)],
      current: tr(_repeat),
    );
    if (picked == null || !mounted) return;
    // 面板回传的是翻译后的文本，按翻译值反查中文 key。
    final raw = _repeats.firstWhere((r) => tr(r) == picked,
        orElse: () => _repeats.first);
    setState(() => _repeat = raw);
  }

  Future<void> _pickReminders() async {
    final picked = await showReminderPicker(
      context,
      selected: Set.of(_reminders),
      strong: _strong,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _reminders = <int>{...picked.offsets};
      _strong = picked.strong;
      _remindersPicked = true;
    });
  }

  /// 一列可选项，选中的那个右边带一个勾。
  Future<String?> _pick({
    required String title,
    required List<String> options,
    required String current,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      // 透明底 + 里面铺玻璃面：和「重复/优先级」弹窗一致，
      // 不能再出现「开背景时这个面板是一块透明板」的情况。
      backgroundColor: Colors.transparent,
      builder: (context) => GlassSurface(
        radius: 24,
        color: AppColors.sheetCard,
        topOnly: true,
        child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Text(
                      tr('关闭'),
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink),
                    ),
                  ),
                ],
              ),
            ),
            for (final option in options)
              InkWell(
                onTap: () {
                  Haptics.select();
                  Navigator.of(context).pop(option);
                },
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          option,
                          style: TextStyle(fontSize: 16, color: AppColors.ink),
                        ),
                      ),
                      if (option == current)
                        AppIcon(AppIcons.listCheck,
                            size: 18, color: AppColors.ink),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 10),
          ],
        ),
        ),
      ),
    );
  }

  /* ---------------------------------------------------------------- */
  /* 画                                                                */
  /* ---------------------------------------------------------------- */

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewInsetsOf(context);
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    final screenHeight = MediaQuery.sizeOf(context).height;
    // 平板上这条输入栏不再横跨 1280：收成 600 宽的一条，居中贴在键盘上。
    // 展开后的完整编辑页跟着一起收——一张 1280 宽的表单，眼睛要从左边扫到
    // 右边才看得完一行。
    final isTablet = AppLayout.of(context).isTablet;

    Widget content = LayoutBuilder(
      builder: (context, constraints) {
        // 展开后占多高：能用的都给它，最多九成屏。
        final fullHeight = math.min(
          screenHeight * 0.9,
          constraints.maxHeight - bottomPad,
        );
        return AnimatedSize(
          duration: const Duration(milliseconds: 420),
          reverseDuration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: _expanded ? math.max(fullHeight, 320) : null,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                // 完整编辑页：展开时在上面淡入。
                if (_expanded)
                  Positioned.fill(
                    child: FadeTransition(
                      opacity: _fadeIn,
                      child: _fullEditor(),
                    ),
                  ),
                // 那条输入栏：展开过程中淡出，之后连手指也不接。
                if (!_expanded || _expand.value < 1)
                  Padding(
                    padding: EdgeInsets.only(bottom: bottomPad),
                    child: IgnorePointer(
                      ignoring: _expanded,
                      child: FadeTransition(
                        opacity: ReverseAnimation(_fadeOut),
                        child: _bar(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );

    content = Padding(
      padding: EdgeInsets.only(bottom: insets.bottom),
      child: content,
    );
    if (!isTablet) return content;
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: content,
      ),
    );
  }

  /// 完整编辑页：从当前草稿起步，所以已经打进去的字、选的清单都还在。
  Widget _fullEditor() {
    return TaskEditorSheet(
      task: _compose(),
      lists: widget.lists,
      onSave: widget.onSave,
    );
  }

  /// 那条圆角输入栏本身。
  Widget _bar() {
    // 平板上按钮按 44dp 的触摸目标做（手指点在 10 寸屏上，30dp 太小）；
    // 手机上仍是 30dp 的小图标，一点没变。
    final touch = AppLayout.of(context).isTablet ? 44.0 : 30.0;
    // 有背景时这张卡片也是玻璃面：压着照片时不至于像一块实心板。
    // 只保留这一层：上面左右按用户设置的圆角，底部左右是直角（贴着键盘）。
    // 不画边框 —— 边框和清单卡片不一致，看起来像两个控件。
    // 圆角读 AppRadius.base（外观的生效值），不直接读存储值。
    final double r = AppRadius.base;
    final card = Container(
      key: const Key('quick_add_bar'),
      padding: const EdgeInsets.fromLTRB(21, 21, 21, 14),
      decoration: BoxDecoration(
        color: AppBackground.instance.effectiveEnabled
            ? AppColors.surfaceRaised
            : AppColors.canvas,
        borderRadius: BorderRadius.vertical(top: Radius.circular(r)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 18,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 输入框占满整条栏的宽度。
          SizedBox(
            width: double.infinity,
            child: TextField(
              key: const Key('quick_add_field'),
              controller: _text,
              focusNode: _focus,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onChanged: _onTextChanged,
              onSubmitted: (_) => _submit(),
              style: TextStyle(fontSize: 16, color: AppColors.ink),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: tr('明天 18 点交方案'),
                hintStyle:
                    TextStyle(fontSize: 16, color: AppColors.inkTertiary),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              // 时间放在最左边，认到就说出来，点开可以自己选。
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _TimeChip(
                    label: _dueLabel,
                    active: _pickedDue != null,
                    onTap: _pickTime,
                    height: touch,
                  ),
                ),
              ),
              // 清单已经移除：这里原本有一个「选清单」的文件夹按钮。
              const SizedBox(width: 4),
              _IconTool(
                key: const Key('quick_add_reminder'),
                icon: AppIcons.bell,
                tooltip:
                    tr('提醒：{label}', args: {'label': _reminderLabel}),
                active: _reminders.isNotEmpty,
                onTap: _pickReminders,
                size: touch,
              ),
              const SizedBox(width: 4),
              _IconTool(
                key: const Key('quick_add_repeat'),
                icon: AppIcons.repeat,
                tooltip: tr('重复：{repeat}', args: {'repeat': tr(_repeat)}),
                active: _repeat != '不重复',
                onTap: _pickRepeat,
                size: touch,
              ),
              const SizedBox(width: 6),
              _IconTool(
                key: const Key('quick_add_expand'),
                icon: AppIcons.expand,
                tooltip: tr('展开成完整编辑'),
                onTap: _openFull,
                size: touch,
              ),
              const SizedBox(width: 6),
              // 添加：比其他按钮长一截的矩形，一眼就知道是「就这样，存下」。
              _SaveButton(onTap: _submit, height: touch),
            ],
          ),
        ],
      ),
    );
    if (!AppBackground.instance.enabled) return card;
    return GlassSurface(
      radius: AppRadius.base,
      topOnly: true,
      child: card,
    );
  }

  /// 时间按钮上的字：今天 18:00 / 明天 18:00 / 10月24日 18:00 / 设时间。
  String get _dueLabel {
    final due = _effectiveDue;
    if (due == null) return tr('设时间');
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(due.year, due.month, due.day);
    final gap = day.difference(today).inDays;
    final dayText = switch (gap) {
      0 => tr('今天'),
      1 => tr('明天'),
      2 => tr('后天'),
      _ => tr('{month}月{day}日', args: {
          'month': '${due.month}',
          'day': '${due.day}',
        }),
    };
    if (_effectiveAllDay) return dayText;
    final hour = due.hour.toString().padLeft(2, '0');
    final minute = due.minute.toString().padLeft(2, '0');
    return '$dayText $hour:$minute';
  }

  // 降级后不显示「强提醒」标记：它实际会按普通通知发。
  String get _reminderLabel =>
      reminderLabel(_reminders, strong: _strong && strongReminderAllowed);
}

/// 左边缘那颗时间按钮：认到的时间 + 日历小图标。
class _TimeChip extends StatelessWidget {
  const _TimeChip({
    required this.label,
    required this.onTap,
    this.active = false,
    this.height = 30,
  });

  final String label;
  final VoidCallback onTap;

  /// 时间是用户自己挑的（不是从话里认出来的）。
  final bool active;

  /// 高度：手机上 30（贴着键盘的一条细栏），平板上 44（触摸目标）。
  final double height;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const Key('quick_add_time'),
      onTap: onTap,
      borderRadius: AppRadius.control,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: active ? AppColors.surfaceRaised : AppColors.surface,
          borderRadius: AppRadius.control,
          border: Border.all(
            color: active ? AppColors.ink : Colors.transparent,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(AppIcons.calendar,
                size: 14, color: AppColors.inkSecondary),
            const SizedBox(width: 5),
            // 窄屏上让它自己缩，而不是把这一行撑破。
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 工具栏上的一个图标按钮：只有图标，点了自己弹面板让用户选。
class _IconTool extends StatelessWidget {
  const _IconTool({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.size = 30,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onTap;

  /// 这一项已经有值了：底色加深、描一圈黑边，一眼看出设过没有。
  final bool active;

  /// 方形按钮的边长：手机上 30，平板上 44（触摸目标 ≥ 44dp）。
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.control,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: active ? AppColors.surfaceRaised : AppColors.surface,
              borderRadius: AppRadius.control,
              border: Border.all(
                color: active ? AppColors.ink : Colors.transparent,
                width: 1,
              ),
            ),
            child: Center(
              child: AppIcon(icon,
                  size: size >= 44 ? 20 : 15,
                  color: active ? AppColors.ink : AppColors.inkSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

/// 最右边那颗「就这样，存下」：一个比其他按钮长一截的矩形。
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.onTap, this.height = 30});

  final VoidCallback onTap;

  /// 和旁边的图标按钮同高：手机上 30，平板上 44。
  final double height;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tr('添加任务'),
      child: InkWell(
        key: const Key('quick_add_save'),
        onTap: onTap,
        borderRadius: AppRadius.control,
        child: Container(
          width: 56,
          height: height,
          decoration: BoxDecoration(
            color: AppColors.ink,
            borderRadius: AppRadius.control,
          ),
          child: Center(
            child: Icon(Icons.check_rounded,
                size: height >= 44 ? 24 : 20, color: AppColors.onInk),
          ),
        ),
      ),
    );
  }
}

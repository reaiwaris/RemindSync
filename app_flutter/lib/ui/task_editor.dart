import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';
import '../data/license.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import '../voice/quick_parse.dart';
import 'reminder_picker.dart';
import 'background.dart';
import 'theme.dart';

/// The add/edit sheet, built to the design's measured detail.
///
/// Layout from the mockup, top to bottom: title field, time row (picker + all-day),
/// a three-up row of repeat / priority / list, a two-up row of reminder / custom
/// minutes, a parent-task picker, and notes. A fixed bar at the bottom holds the
/// quick-add sentence field, a mic button and close.
///
/// The sheet is light grey with white controls; an earlier version used a near-black
/// sheet, which the design does not call for and which made the fields look like
/// holes rather than inputs.
class TaskEditorSheet extends StatefulWidget {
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

  /// 编辑已有任务时传进来：底部会出现「删除任务」。新建任务时为 null。
  final ValueChanged<DeleteScope>? onDelete;

  @override
  State<TaskEditorSheet> createState() => _TaskEditorSheetState();
}

class _TaskEditorSheetState extends State<TaskEditorSheet> {
  late final TextEditingController _title =
      TextEditingController(text: widget.task.title);
  late final TextEditingController _notes =
      TextEditingController(text: widget.task.notes ?? '');
  late final TextEditingController _customMinutes = TextEditingController();
  final TextEditingController _quick = TextEditingController();
  late final TextEditingController _newTag = TextEditingController();

  /// 这条任务的标签。标签是纯文本、跟着任务同步，所以同名不会分裂。
  late final Set<String> _tags = {...widget.task.tags};

  /// Fill the form from one sentence. Anything the parser did not recognise stays
  /// in the title, so the user can see what was understood and correct it before
  /// saving — silently dropping half a sentence would be worse than not parsing it.
  void _applyQuickSentence(String text) {
    if (text.trim().isEmpty) return;
    final parsed = QuickParse.parse(text.trim());
    Haptics.select();
    setState(() {
      _title.text = parsed.title;
      _priority = switch (parsed.priority) {
        'high' => Priority.high,
        'medium' => Priority.medium,
        'low' => Priority.low,
        _ => _priority,
      };
      if (parsed.dueAt != null) {
        _due = parsed.dueAt!;
        _allDay = parsed.isAllDay;
      }
    });
    _quick.clear();
  }

  late DateTime _due = widget.task.dueAt ?? DateTime.now();
  late bool _allDay = widget.task.isAllDay;
  late Priority _priority = widget.task.priority;
  late String _list = widget.task.listName ??
      (widget.lists.isNotEmpty ? widget.lists.first : tr('收件箱'));

  /// 编辑已有任务时从任务自己的规则起步，而不是每次都回到「不重复」。
  /// 中文原值：`RepeatRule.label` 现在会翻译，状态里必须存不变的 key，
  /// 否则英文下保存时 firstWhere 找不到对应规则，重复就丢了。
  static String _rawRepeatLabel(RepeatRule rule) {
    switch (rule) {
      case RepeatRule.none:
        return '不重复';
      case RepeatRule.daily:
        return '每天';
      case RepeatRule.weekdays:
        return '周一至周五';
      case RepeatRule.weekly:
        return '每周';
      case RepeatRule.monthly:
        return '每月';
      case RepeatRule.yearly:
        return '每年';
    }
  }

  late String _repeat = _rawRepeatLabel(widget.task.repeat);

  /// 提前多少分钟提醒（0 = 准点）。可以同时选几个。
  ///
  /// 新任务默认提前 5 分钟——这是大多数提醒工具的默认，也比「准点」更少错过。
  late final Set<int> _reminders = {
    ...(widget.task.reminderOffsets.isEmpty
        ? const <int>[defaultReminderOffsetMinutes]
        : widget.task.reminderOffsets),
  };

  /// 强提醒：到点全屏亮屏。
  late bool _strongReminder = widget.task.strongReminder;

  // 词条 key 表（不是展示文案）：显示时逐条走 tr()。
  static const _repeats = ['不重复', '每天', '周一至周五', '每周', '每月', '每年']; // l10n-key

  /// 新任务默认提前多久提醒（分钟）。
  static const int defaultReminderOffsetMinutes = 5;
  /// 当前优先级的**中文 key**（`_priorities` 的键，用于取值与翻译）。
  String get _priorityKey => _priorities.entries
      .firstWhere((entry) => entry.value == _priority)
      .key;

  // 词条 key 表（不是展示文案）：显示时逐条走 tr()。
  static const _priorities = {
    '不': Priority.none,
    '低': Priority.low,
    '中': Priority.medium,
    '高': Priority.high,
  }; // l10n-key

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _customMinutes.dispose();
    _quick.dispose();
    _newTag.dispose();
    super.dispose();
  }

  String get _dueLabel {
    final d = _due;
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _pickDateTime() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_due),
    );
    if (!mounted) return;
    setState(() {
      _due = DateTime(
        date.year,
        date.month,
        date.day,
        time?.hour ?? _due.hour,
        time?.minute ?? _due.minute,
      );
    });
  }

  /// 提醒的显示文案：没选就是「不提醒」，选一个就是它自己，选多个就说几个。
  ///
  /// 强提醒标记只在它真会按强提醒发时才显示；降级后任务上的开关值仍然保留。
  String get _reminderLabel =>
      reminderLabel(_reminders, strong: _strongReminder && strongReminderAllowed);

  /// 打开提醒的多选面板。
  Future<void> _pickReminders() async {
    final picked = await showReminderPicker(
      context,
      selected: Set.of(_reminders),
      strong: _strongReminder,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _reminders
        ..clear()
        ..addAll(picked.offsets);
      _strongReminder = picked.strong;
    });
  }

  /// 换了重复规则，任务就归到同名清单里去。
  ///
  /// 「每天」的任务放进「每天」清单，重复的事才有个地方可看；这个清单在保存时
  /// 才真正建出来（清单是独立的数据，不该在用户还没保存时就多一个空壳）。
  void _onRepeatChanged(String value) {
    setState(() {
      // 下拉里显示的是翻译后的文本，状态里存中文原值，保存时才能对上。
      _repeat = _repeats.firstWhere((raw) => tr(raw) == value,
          orElse: () => _repeats.first);
      if (_repeat != '不重复') { // l10n-key
        _list = _repeat;
      }
    });
  }

  void _save() {
    Haptics.medium();
    // 自定义的分钟数也算一次提醒。
    final offsets = <int>{..._reminders};
    final custom = int.tryParse(_customMinutes.text.trim());
    if (custom != null && custom > 0) {
      offsets.add(custom);
    }
    final notes = _notes.text.trim();
    widget.onSave?.call(TaskItem(
      id: widget.task.id,
      title: _title.text.trim().isEmpty ? tr('未命名任务') : _title.text.trim(),
      listName: _list,
      dueAt: _allDay ? DateTime(_due.year, _due.month, _due.day, 9) : _due,
      isAllDay: _allDay,
      priority: _priority,
      reminderCount: offsets.length,
      reminderOffsets: (offsets.toList()..sort()),
      strongReminder: _strongReminder,
      tags: _tags.toList(),
      repeat: RepeatRuleInfo.fromLabel(_repeat),
      // 编辑一条重复任务时，完成/跳过记录必须原样带走：
      // 以前这里重建 TaskItem 会顺手清空 completedDays，看起来就像
      // 「编辑一下，今天的打卡没了」。
      completedDays: widget.task.completedDays,
      skippedDays: widget.task.skippedDays,
      dueEnd: widget.task.dueEnd,
      done: widget.task.done,
      completedAt: widget.task.completedAt,
      notes: notes.isEmpty ? null : notes,
      // 新任务记下创建时间；编辑旧任务时保留原来的时间，不然「新建数」统计
      // 会把每一条被编辑过的任务都算成刚建的。
      createdAt: widget.task.createdAt ?? DateTime.now(),
    ));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    // 和底部栏同一套：大卡片底色 + 磨砂 8，再看「大卡片不透明度」透出背景。
    return GlassSurface(
      radius: 26,
      color: AppColors.sheetCard,
      topOnly: true,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Grab handle.
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              decoration: BoxDecoration(
                color: AppColors.inkTertiary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 顶栏：取消 / 新建任务 / 保存。
                    // 和任务详情面板完全一致：动作在两侧、标题居中，
                    // 标题输入框紧跟在下面。
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(tr('取消')),
                        ),
                        Expanded(
                          child: Text(
                            widget.onDelete == null ? tr('新建任务') : tr('清单详情'),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.cardTitle,
                          ),
                        ),
                        TextButton(
                          onPressed: _save,
                          child: Text(tr('保存'),
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _field(
                      child: TextField(
                        controller: _title,
                        style: TextStyle(fontSize: 17, color: AppColors.ink),
                        decoration: _bare(tr('请输入标题')),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _Label(tr('时间')),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: _tappable(
                            onTap: _pickDateTime,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _dueLabel,
                                    style: TextStyle(
                                        fontSize: 16,
                                        color: AppColors.inkSecondary),
                                  ),
                                ),
                                Icon(Icons.keyboard_arrow_down,
                                    color: AppColors.inkSecondary),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _tappable(
                            // 打开全天 = 这条任务不需要按分钟提醒，
                            // 顺手把提醒清掉（"全天"本身就是一整天）。
                            onTap: () => setState(() {
                              _allDay = !_allDay;
                              if (_allDay) _reminders.clear();
                            }),
                            filled: _allDay,
                            child: Center(
                              child: Text(
                                tr('全天'),
                                style: TextStyle(
                                  fontSize: 16,
                                  // 选中时底色是墨色，字必须反过来，否则看不见。
                                  color: _allDay
                                      ? AppColors.page
                                      : AppColors.inkSecondary,
                                  fontWeight: _allDay
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // 重复和优先级并排（都是"这条任务怎么安排"），清单单独一行
                    // （它是个更大的归属选择，挤在三分之一宽里名字会被截断）。
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _dropdownBlock(
                            tr('重复'),
                            tr(_repeat),
                            [for (final r in _repeats) tr(r)],
                            _onRepeatChanged,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _dropdownBlock(
                            tr('优先级'),
                            tr(_priorityKey),
                            [for (final k in _priorities.keys) tr(k)],
                            (v) => setState(() {
                              // 下拉回传的是翻译后的文本，按翻译值反查中文 key。
                              final key = _priorities.keys.firstWhere(
                                (k) => tr(k) == v,
                                orElse: () => _priorities.keys.first,
                              );
                              _priority = _priorities[key]!;
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _Label(tr('提醒')),
                              const SizedBox(height: 6),
                              _tappable(
                                onTap: _pickReminders,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        _reminderLabel,
                                        style: TextStyle(
                                            fontSize: 16, color: AppColors.ink),
                                      ),
                                    ),
                                    Icon(Icons.keyboard_arrow_down,
                                        color: AppColors.inkSecondary),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _Label(tr('自定义')),
                              const SizedBox(height: 6),
                              _field(
                                height: 56,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: _customMinutes,
                                        keyboardType: TextInputType.number,
                                        style: TextStyle(
                                            fontSize: 16, color: AppColors.ink),
                                        decoration: _bare(tr('请输入')),
                                      ),
                                    ),
                                    Text(tr('分钟前'),
                                        style: TextStyle(
                                            fontSize: 15,
                                            color: AppColors.inkSecondary)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _Label(tr('标签')),
                    const SizedBox(height: 6),
                    // 先输入、再加；加好的标签排在下面（先动作后结果）。
                    Row(
                      children: [
                        Expanded(
                          child: _field(
                            height: 46,
                            child: TextField(
                              controller: _newTag,
                              style:
                                  TextStyle(fontSize: 15, color: AppColors.ink),
                              decoration: _bare(tr('添加标签')),
                              onSubmitted: (_) => _addTag(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: _addTag,
                          child: Container(
                            height: 46,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 18),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: AppColors.ink,
                              borderRadius: AppRadius.card,
                            ),
                            child: Text(tr('添加'),
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.onInk)),
                          ),
                        ),
                      ],
                    ),
                    if (_tags.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final tag in _tags)
                            GestureDetector(
                              onTap: () =>
                                  setState(() => _tags.remove(tag)),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceRaised,
                                  borderRadius: AppRadius.card,
                                  border: Border.all(
                                      color: AppColors.surfaceBorder),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(tag,
                                        style: TextStyle(
                                            fontSize: 13,
                                            color: AppColors.ink)),
                                    const SizedBox(width: 6),
                                    Icon(Icons.close_rounded,
                                        size: 14,
                                        color: AppColors.inkSecondary),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    _Label(tr('备注')),
                    const SizedBox(height: 6),
                    _field(
                      height: 110,
                      alignTop: true,
                      child: TextField(
                        controller: _notes,
                        maxLines: null,
                        style: TextStyle(fontSize: 16, color: AppColors.ink),
                        decoration: _bare(tr('输入备注内容')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // 底部：新建任务时是「快捷描述」输入栏，编辑已有任务时换成
            // 删除按钮——详情页底部不该出现再建一条的入口。
            if (widget.onDelete == null)
              Container(
                decoration: BoxDecoration(
                  border:
                      Border(top: BorderSide(color: AppColors.surfaceBorder)),
                ),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceRaised,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.centerLeft,
                        // 一个真的输入框：输入「明天下午三点交方案」回车就填好了
                        // 上面的表单。自然语言在这类场景比日期选择器快得多。
                        child: TextField(
                          controller: _quick,
                          style:
                              TextStyle(fontSize: 15, color: AppColors.ink),
                          decoration: InputDecoration(
                            hintText: tr('请输入您的描述快捷添加'),
                            hintStyle: TextStyle(
                                fontSize: 15, color: AppColors.inkTertiary),
                            border: InputBorder.none,
                            isDense: true,
                          ),
                          onSubmitted: _applyQuickSentence,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close_rounded,
                          size: 26, color: AppColors.ink),
                      tooltip: tr('关闭'),
                    ),
                  ],
                ),
              )
            else
              Container(
                // 不要那条上边线：它把弹窗切成两半，看起来像另一个区域。
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: TextButton(
                  onPressed: _confirmDelete,
                  child: Text(tr('删除任务'),
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppColors.priorityHigh)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  InputDecoration _bare(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: AppColors.inkTertiary),
        border: InputBorder.none,
        isDense: true,
        contentPadding: EdgeInsets.zero,
      );

  Future<void> _confirmDelete() async {
    final repeating = widget.task.repeat != RepeatRule.none;
    final scope = await showDialog<DeleteScope>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.sheetCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.card),
        title: Text(repeating ? tr('删除重复任务') : tr('删除任务'),
            style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.ink)),
        content: Text(
          repeating ? tr('只删这一次，还是把这串重复全部删掉？') : tr('删除后无法恢复。'),
          style: TextStyle(
              fontSize: 15, height: 1.5, color: AppColors.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('取消')),
          ),
          if (repeating)
            TextButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(DeleteScope.thisOne),
              child: Text(tr('只删这次')),
            ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext)
                .pop(repeating ? DeleteScope.series : DeleteScope.thisOne),
            child: Text(tr('删除'),
                style: TextStyle(color: AppColors.priorityHigh)),
          ),
        ],
      ),
    );
    if (scope == null || !mounted) return;
    widget.onDelete?.call(scope);
    Navigator.of(context).pop();
  }

  void _addTag() {
    final name = _newTag.text.trim();
    if (name.isEmpty) return;
    setState(() => _tags.add(name));
    _newTag.clear();
  }

  Widget _field(
      {required Widget child, double height = 56, bool alignTop = false}) {
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
          // 和「时间/重复」这些小块同一色，避免标题、备注看起来是另一种控件。
          color: AppColors.insetCard,
          borderRadius: AppRadius.card,
          // 浅色主题下弹窗本身很白，不给边界就看不出哪里是输入区。
          border: AppColors.isDark
              ? null
              : Border.all(color: AppColors.surfaceBorder)),
      alignment: alignTop ? Alignment.topLeft : Alignment.centerLeft,
      child: child,
    );
  }

  Widget _tappable(
      {required VoidCallback onTap,
      required Widget child,
      bool filled = false,
      double height = 56}) {
    return GestureDetector(
      onTap: () {
        Haptics.select();
        onTap();
      },
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: filled ? AppColors.ink : AppColors.fieldFill,
          borderRadius: AppRadius.card,
          // 和 _field 用同一个描边规则：浅色主题里弹窗很白，
          // 没有边界就看不出哪块能点（时间、全天、重复、优先级、提醒）。
          border: AppColors.isDark || filled
              ? null
              : Border.all(color: AppColors.surfaceBorder),
        ),
        child: child,
      ),
    );
  }

  Widget _dropdownBlock(
    String label,
    String value,
    List<String> options,
    ValueChanged<String> onChanged, {
    Widget? leading,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Label(label),
        const SizedBox(height: 6),
        _tappable(
          onTap: () async {
            final picked = await showModalBottomSheet<String>(
              context: context,
              // 透明底 + 自己在里面铺玻璃面：不然这个面板在开背景时是一块
              // 透明/纯色的板子，和「提醒」那个完全不像。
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
                            Text(
                              label,
                              style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink),
                            ),
                          ],
                        ),
                      ),
                      for (final option in options)
                        ListTile(
                          title: Text(
                            option,
                            style: TextStyle(
                              fontSize: 16,
                              color: option == value
                                  ? AppColors.ink
                                  : AppColors.inkSecondary,
                              fontWeight: option == value
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                          trailing: option == value
                              ? Icon(Icons.check_rounded,
                                  size: 18, color: AppColors.ink)
                              : null,
                          onTap: () => Navigator.of(context).pop(option),
                        ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            );
            if (picked != null) onChanged(picked);
          },
          child: Row(
            children: [
              if (leading != null) ...[leading, const SizedBox(width: 6)],
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, color: AppColors.ink),
                ),
              ),
              Icon(Icons.keyboard_arrow_down, color: AppColors.inkSecondary),
            ],
          ),
        ),
      ],
    );
  }
}

/// The small grey caption above each control.
class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: TextStyle(
            fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink),
      );
}

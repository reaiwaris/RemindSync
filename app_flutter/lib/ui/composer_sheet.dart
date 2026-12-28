import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/ai_client.dart';
import '../data/ai_config.dart';
import '../data/file_bridge.dart';
import '../data/license.dart';
import '../data/platform_caps.dart';
import '../data/preferences.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import '../voice/quick_parse.dart';
import 'adaptive.dart';
import 'background.dart';
import 'haptics.dart';
import 'reminder_picker.dart';
import 'ai_review_sheet.dart';
import 'ai_skeleton.dart';
import 'smart_composer.dart';
import 'theme.dart';

/// 「一句话建一条任务」的那张纸。
///
/// 快捷添加和清单详情用的是**同一张纸**：上面是标题（认出来的时间/标签画成
/// 灰底圆角，说明它们不算进标题）和备注，下面一排是时间 / 提醒 / 优先级 /
/// 重复 / 标签，右下角一颗对勾。
///
/// 两个入口的差别只有起点：快捷添加给一张空白的纸（键盘已经弹出来），详情页
/// 给一张写好的纸（标题、备注、提醒都在里面）。
class ComposerSheet extends StatefulWidget {
  const ComposerSheet({
    super.key,
    required this.task,
    this.onSave,
    this.onDelete,
    this.autofocus = false,
    this.notesAlwaysVisible = false,
    this.showTagChips = false,
    this.showCaptureActions = true,
    this.roomy = false,
    this.onAiDrafts,
  });

  /// 初始任务。新建时标题是空的，详情页里是任务本身。
  final TaskItem task;

  /// 保存。传进来的就是准备落库的那一条。
  final ValueChanged<TaskItem>? onSave;

  /// 删除：只有编辑已有任务时才有。
  final ValueChanged<DeleteScope>? onDelete;

  /// 打开就聚焦标题。
  final bool autofocus;

  /// 备注一直显示（详情页：有备注就展示出来）。
  final bool notesAlwaysVisible;

  /// 把标签列成一排可删除的小片（详情页）。
  ///
  /// 快捷添加里不列：标签就在标题里（带灰底），再列一遍是重复。
  final bool showTagChips;

  /// 标题右边那两枚图标（**AI 识别** 和 **⋯**）要不要露出来。
  ///
  /// 只有「随手记一条」这个入口需要：AI 识别是把内容拆成任务，**⋯** 是从
  /// 照片 / 文件里认。这两件事都是**采集**，不是**编辑**——右滑一张卡片改它
  /// 的时候，标题旁边挂着一枚「AI 识别」既没意义（改的是已有的一条）又占
  /// 位置。所以编辑已有任务时整排图标都不画。
  final bool showCaptureActions;

  /// 这张纸要不要留出一块「呼吸」的最低高度。
  ///
  /// **随手记一条不用**：键盘已经弹着，纸本来就占满键盘上沿，再撑高只会把
  /// 输入区顶离手指（「新增弹窗已经很好了」，别去动它）。
  ///
  /// **编辑已有任务要用**：那条纸里只有标题、备注和一排按钮，不撑高就贴着
  /// 屏幕最底下薄薄一条，上面大半张屏空着，像一块补丁。
  final bool roomy;

  /// 「⋯」里图片/文件被 AI 拆成多条时，交给上层去落库。
  ///
  /// 只拆出一条时不走这里：直接填进这张纸，用户还能改。
  final Future<void> Function(List<AiTaskDraft> drafts)? onAiDrafts;

  @override
  State<ComposerSheet> createState() => _ComposerSheetState();
}

class _ComposerSheetState extends State<ComposerSheet> {
  final SmartComposerController _composer = SmartComposerController();

  /// 用户自己挑的时间：挑过之后，打字不再盖掉它。
  DateTime? _pickedDue;
  DateTime? _pickedDueEnd;
  bool _pickedAllDay = false;

  /// 话里认出来的时间。
  DateTime? _spokenDue;
  bool _spokenAllDay = false;

  /// 用户自己挑的优先级 / 重复。
  Priority? _pickedPriority;
  String? _pickedRepeat;

  /// 话里认出来的优先级 / 重复。
  Priority? _spokenPriority;
  String? _spokenRepeat;

  late Set<int> _reminders = {
    ...(widget.task.reminderOffsets.isEmpty
        ? <int>[AppPrefs.defaultReminderMinutes]
        : widget.task.reminderOffsets),
  };
  late bool _strong = widget.task.strongReminder;

  /// 认完之后剩下的标题、备注。
  String _title = '';
  String _notes = '';

  /// 语音/图片这一路报的错。
  String? _aiError;

  /// 「⋯」里正在等 AI 拆图。
  bool _aiBusy = false;

  /// 现在生效的标签。
  List<String> _tags = [];

  /// 用户删掉的标签：再解析一次也不能把它加回来。
  final Set<String> _removedTags = {};

  @override
  void initState() {
    super.initState();
    _title = widget.task.title;
    _notes = widget.task.notes ?? '';
    _tags = [...widget.task.tags];
    final initial = widget.task.title.trim();
    if (initial.isNotEmpty) {
      // 标题里本来就带着时间的话，先认一遍，时间按钮一打开就是对的。
      final parsed = QuickParse.parse(initial);
      _spokenDue = parsed.dueAt;
      _spokenAllDay = parsed.isAllDay;
      _spokenPriority = _priorityOf(parsed.priority);
      _spokenRepeat = parsed.repeat;
      _tags = _merge(_tags, parsed.tags);
    }
  }

  static List<String> _merge(List<String> a, List<String> b) {
    final out = <String>[...a];
    for (final tag in b) {
      if (!out.contains(tag)) out.add(tag);
    }
    return out;
  }

  static Priority? _priorityOf(String name) {
    switch (name) {
      case 'high':
        return Priority.high;
      case 'medium':
        return Priority.medium;
      case 'low':
        return Priority.low;
      default:
        return null;
    }
  }

  /* ---------------------------------------------------------------- */
  /* 这一栏现在认下来的东西                                              */
  /* ---------------------------------------------------------------- */

  /// 时间：手选 > 话里认的 > 任务原本带的。
  DateTime? get _due => _pickedDue ?? _spokenDue ?? widget.task.dueAt;

  /// 结束时间：手选 > 原任务时长 > 开始时间 + 1 小时。
  DateTime? get _dueEnd {
    final due = _due;
    if (due == null || _allDay) return null;
    if (_pickedDueEnd != null) return _pickedDueEnd;
    final originalStart = widget.task.dueAt;
    final originalEnd = widget.task.dueEnd;
    if (originalStart != null &&
        originalEnd != null &&
        originalEnd.isAfter(originalStart)) {
      return due.add(originalEnd.difference(originalStart));
    }
    return due.add(const Duration(hours: 1));
  }

  bool get _allDay {
    if (_pickedDue != null) return _pickedAllDay;
    if (_spokenDue != null) return _spokenAllDay;
    return widget.task.isAllDay;
  }

  /// 优先级：手选 > 话里认的 > 任务原本带的。
  Priority get _priority =>
      _pickedPriority ?? _spokenPriority ?? widget.task.priority;

  /// 重复：手选 > 话里认的 > 任务原本带的。
  String get _repeat {
    final picked = _pickedRepeat;
    if (picked != null) return picked;
    final spoken = _spokenRepeat;
    if (spoken != null) return spoken;
    return widget.task.repeat.rawLabel;
  }

  /* ---------------------------------------------------------------- */
  /* 输入                                                                */
  /* ---------------------------------------------------------------- */

  void _onComposerChanged(ComposerValue value) {
    final parsed = value.parsed;
    setState(() {
      _title = value.title;
      _notes = value.notes;
      _spokenDue = parsed.dueAt;
      _spokenAllDay = parsed.isAllDay;
      _spokenPriority = _priorityOf(parsed.priority);
      _spokenRepeat = parsed.repeat;
      // 详情页里，标签原本是单独存的（标题里没有井号）；快捷添加里，标签就
      // 是标题里那几个井号。两边都要留着：原有的 + 刚认出来的。
      final fromTitle = parsed.tags.where((t) => !_removedTags.contains(t));
      _tags = _merge(widget.task.tags, fromTitle.toList());
    });
  }

  /// 删掉一颗标签：标题里那一份也去掉，免得下次解析又冒出来。
  void _removeTag(String tag) {
    Haptics.select();
    setState(() {
      _removedTags.add(tag);
      _tags = _tags.where((t) => t != tag).toList();
    });
    _composer.removeTag(tag);
  }

  /* ---------------------------------------------------------------- */
  /* 工具栏上的几件事                                                    */
  /* ---------------------------------------------------------------- */

  Future<void> _pickTime() async {
    final base = _due ?? DateTime.now().add(const Duration(hours: 1));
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
    final newDue = DateTime(
      date.year,
      date.month,
      date.day,
      time?.hour ?? base.hour,
      time?.minute ?? base.minute,
    );
    final oldDue = _due;
    final oldEnd = _dueEnd;
    final duration = oldDue != null && oldEnd != null && oldEnd.isAfter(oldDue)
        ? oldEnd.difference(oldDue)
        : const Duration(hours: 1);
    setState(() {
      _pickedDue = newDue;
      _pickedDueEnd = newDue.add(duration);
      _pickedAllDay = false;
    });
  }

  /// 选截止时间：默认跟着开始时间 + 1 小时，改成更晚/更早都行。
  Future<void> _pickEndTime() async {
    final due = _due;
    if (due == null) {
      await _pickTime();
      if (_due != null && _pickedDueEnd == null) {
        setState(() => _pickedDueEnd = _due!.add(const Duration(hours: 1)));
      }
      return;
    }
    final base = _dueEnd ?? due.add(const Duration(hours: 1));
    final now = DateTime.now();
    final first = DateTime(due.year, due.month, due.day);
    final date = await showDatePicker(
      context: context,
      initialDate: base.isBefore(first) ? first : base,
      firstDate: first,
      lastDate: DateTime(now.year + 8),
      helpText: tr('选截止日期'),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(base),
      helpText: tr('选截止时间'),
    );
    if (!mounted) return;
    var end = DateTime(
      date.year,
      date.month,
      date.day,
      time?.hour ?? base.hour,
      time?.minute ?? base.minute,
    );
    if (!end.isAfter(due)) end = due.add(const Duration(hours: 1));
    setState(() => _pickedDueEnd = end);
  }

  Future<void> _pickReminder() async {
    final picked = await showReminderPicker(
      context,
      selected: Set.of(_reminders),
      strong: _strong,
      // 选一项就立刻写回当前编辑稿：点空白、拖走、按返回关闭都等于保存。
      onChanged: (value) {
        if (!mounted) return;
        setState(() {
          _reminders = <int>{...value.offsets};
          _strong = value.strong;
        });
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      _reminders = <int>{...picked.offsets};
      _strong = picked.strong;
    });
  }

  void _toggleStrongReminder() {
    if (!strongReminderAllowed || !PlatformCaps.supportsStrongReminder) return;
    Haptics.select();
    setState(() => _strong = !_strong);
  }

  Color get _priorityColor => switch (_priority) {
        Priority.high => AppColors.priorityHigh,
        Priority.medium => AppColors.priorityMedium,
        Priority.low => AppColors.priorityLow,
        Priority.none => AppColors.priorityNone,
      };

  Future<void> _pickPriority() async {
    final picked = await showChoiceSheet(
      context,
      title: tr('优先级'),
      options: [for (final key in kPriorityLabels.keys) tr(key)],
      current: tr(_priorityKeyOf(_priority)),
    );
    if (picked == null || !mounted) return;
    final key = kPriorityLabels.keys.firstWhere(
      (k) => tr(k) == picked,
      orElse: () => kPriorityLabels.keys.first,
    );
    setState(() => _pickedPriority = kPriorityLabels[key]);
  }

  Future<void> _pickRepeat() async {
    final picked = await showChoiceSheet(
      context,
      title: tr('重复'),
      options: [for (final raw in kRepeatLabels) tr(raw)],
      current: tr(_repeat),
    );
    if (picked == null || !mounted) return;
    final raw = kRepeatLabels.firstWhere((r) => tr(r) == picked,
        orElse: () => kRepeatLabels.first);
    setState(() => _pickedRepeat = raw);
  }

  static String _priorityKeyOf(Priority priority) =>
      kPriorityLabels.entries.firstWhere((e) => e.value == priority).key;

  /* ------------------------------------------------------------------ */
  /* 存下来                                                              */
  /* ------------------------------------------------------------------ */

  /// 现在的样子：准备落库的那一条。
  TaskItem _compose() {
    final title = _title.trim();
    final notes = _notes.trim();
    final offsets = _reminders.toList()..sort();
    return TaskItem(
      id: widget.task.id,
      title: title.isEmpty ? tr('未命名任务') : title,
      listName: widget.task.listName,
      dueAt: _due,
      isAllDay: _allDay,
      priority: _priority,
      reminderCount: offsets.length,
      reminderOffsets: offsets,
      strongReminder: _strong,
      tags: _tags,
      repeat: RepeatRuleInfo.fromLabel(_repeat),
      // 编辑一条重复任务时，完成/跳过记录必须原样带走：
      // 以前这里重建 TaskItem 会顺手清空 completedDays，看起来就像
      // 「编辑一下，今天的打卡没了」。
      completedDays: widget.task.completedDays,
      skippedDays: widget.task.skippedDays,
      dueEnd: _dueEnd,
      done: widget.task.done,
      completedAt: widget.task.completedAt,
      notes: notes.isEmpty ? null : notes,
      // 新任务记下创建时间；编辑旧任务时保留原来的时间，不然「新建数」统计
      // 会把每一条被编辑过的任务都算成刚建的。
      createdAt: widget.task.createdAt ?? DateTime.now(),
    );
  }

  /// 存下来并收起这张纸。
  void _saveAndClose() {
    _saved = true;
    widget.onSave?.call(_compose());
    Navigator.of(context).pop();
  }

  /// 已经存过了：别再走「退出即保存」那一条路。
  bool _saved = false;

  /// 退出（返回键、点外面、往下划）时把改动存下来。
  ///
  /// 改过才存：没动过就退出不该在「最近编辑」里留一条，也不该白白写一次库。
  void _saveOnExit() {
    if (_saved) return;
    if (_title.trim().isEmpty) return;
    final after = _compose();
    if (!_differsFrom(after)) return;
    widget.onSave?.call(after);
  }

  /// 现在这条和打开时那条差在哪。
  ///
  /// 比的是**生效值**，不是原始字段：一条没设清单、没设提醒的任务，打开时
  /// 界面上显示的是「收件箱」和「提前 5 分钟」，这两条默认值不该算「改过」。
  bool _differsFrom(TaskItem after) {
    final before = widget.task;
    final originalOffsets = before.reminderOffsets.isEmpty
        ? <int>[AppPrefs.defaultReminderMinutes]
        : before.reminderOffsets;
    return before.title != after.title ||
        before.notes != after.notes ||
        before.dueAt != after.dueAt ||
        before.dueEnd != after.dueEnd ||
        before.isAllDay != after.isAllDay ||
        before.priority != after.priority ||
        before.repeat != after.repeat ||
        before.strongReminder != after.strongReminder ||
        !_sameOffsets(originalOffsets, after.reminderOffsets) ||
        !_sameTags(before.tags, after.tags);
  }

  static bool _sameOffsets(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameTags(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _confirmDelete() async {
    final repeating = widget.task.repeat != RepeatRule.none;
    final scope = await showDialog<DeleteScope>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.sheetCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.sheet),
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
            child:
                Text(tr('删除'), style: TextStyle(color: AppColors.priorityHigh)),
          ),
        ],
      ),
    );
    if (scope == null || !mounted) return;
    widget.onDelete?.call(scope);
    Navigator.of(context).pop();
  }

  /* ---------------------------------------------------------------- */
  /* 画                                                                  */
  /* ---------------------------------------------------------------- */

  @override
  Widget build(BuildContext context) {
    // 键盘顶上来的时候，内容整体抬到键盘上沿：标题还在，工具栏也还在。
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final isTablet = AppLayout.of(context).isTablet;
    final touch = isTablet ? 44.0 : 34.0;

    // 这张纸的最低高度（只有编辑已有任务时才要，见 [roomy]）。
    //
    // 以前它有多高就多高：编辑一条已有任务时（标题 + 一排按钮）本来就短，
    // 整张纸只有屏幕最底下薄薄一条，上面大半张屏空着，看上去像一块补丁。
    //
    // 现在给一个下限：按**还能用的高度**（屏幕减去键盘）取一小截。键盘弹着
    // 时自然矮下去（「随手记一句」就该矮），键盘没弹时给足呼吸。
    //
    // 比例别取太大：多出来的高度是落在「写」和「按」之间的空当，取大了
    // 那块空当就变成一个洞（用户看到的是「中间空了一大块」）。
    final screen = MediaQuery.sizeOf(context).height;
    final usable = (screen - keyboard).clamp(180.0, double.infinity);
    final minHeight = widget.roomy ? usable * 0.55 : 0.0;

    // 下限高度 + spaceBetween：纸矮的时候上下两块自然贴在一起；纸高的时候
    // 多出来的那一截落在「写」和「按」之间，上面是内容，下面是操作，
    // 中间透一口气——不再是一张挤在屏幕底边的补丁。
    //
    // 不给下限时（随手记一条）这里和以前一模一样：高度就是内容的高度。
    final content = ConstrainedBox(
      key: const Key('composer_sheet_body'),
      constraints: BoxConstraints(minHeight: minHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── 上半：写的地方 ───────────────────────────────────────────
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶上只有那条把手：告诉用户这张纸可以往下划走。
              const SheetHandle(),
              if (_aiError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          size: 14, color: Color(0xFFE5484D)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _aiError!,
                          style: const TextStyle(
                              fontSize: 12, color: Color(0xFFE5484D)),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 12, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SmartComposer(
                      controller: _composer,
                      initialTitle: widget.task.title,
                      initialNotes: widget.task.notes ?? '',
                      autofocus: widget.autofocus,
                      notesAlwaysVisible: widget.notesAlwaysVisible,
                      onChanged: _onComposerChanged,
                      // 两枚图标直接交给标题那一行，垂直对齐由它负责，
                      // 不再在外面套一层 Row 靠 padding 凑。
                      //
                      // 编辑已有任务时整排都不画：那是「采集」用的入口，改一条
                      // 已经存在的任务用不上它们（详见 [showCaptureActions]）。
                      trailing: (widget.showCaptureActions &&
                              AiConfig.current.isConfigured)
                          ? _inputActions()
                          : null,
                    ),
                    if (widget.showTagChips) _tagChips(),
                    if (_aiBusy) ...[
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 0, 2, 8),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              tr('AI 正在识别细节…'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const AiTaskSkeletonList(count: 1),
                    ],
                  ],
                ),
              ),
              // 「写的」和「按的」之间留一道缝：随手记一条时它就是以前那
              // 12px 的间距，一分不多；编辑时多出来的高度接在它后面。
              const SizedBox(height: 12),
            ],
          ),

          // ── 下半：按的地方 ───────────────────────────────────────────
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.roomy)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: _timeRangeEditor(),
                ),
              // 一条细线把「写的」和「按的」分开：上面是内容，下面是操作。
              // 以前两部分混在一块，标题、备注、按钮糊成一片。
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child:
                    Divider(height: 1, thickness: 1, color: AppColors.divider),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                child: ComposerToolbar(
                  showTime: !widget.roomy,
                  saveWide: widget.roomy,
                  timeLabel: _dueLabel,
                  onTime: _pickTime,
                  onReminder: _pickReminder,
                  onReminderLongPress: _toggleStrongReminder,
                  onPriority: _pickPriority,
                  onRepeat: _pickRepeat,
                  onTag: _composer.insertTag,
                  onSave: _saveAndClose,
                  // 删除也在底下这一排：它和别的按钮是同一族，不用跑到别处去。
                  leading: widget.onDelete == null
                      ? null
                      : _DeleteIconButton(onTap: _confirmDelete, size: touch),
                  reminderActive: _reminders.isNotEmpty,
                  reminderStrong: _strong &&
                      strongReminderAllowed &&
                      PlatformCaps.supportsStrongReminder,
                  priorityActive: _priority != Priority.none,
                  priorityColor: _priorityColor,
                  repeatActive: _repeat != '不重复', // l10n-key
                  tagActive: _tags.isNotEmpty,
                  saveEnabled: _title.trim().isNotEmpty,
                  // 新建时那颗对勾是「加进去」，编辑时是「存下来」。
                  saveLabel: widget.onDelete == null ? tr('添加任务') : tr('保存'),
                  height: touch,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    // 退出（返回键 / 点外面 / 往下划）时把改动存下来。
    final body = PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) _saveOnExit();
      },
      // 「⋯」和 AI 识别现在长在标题输入框右侧（见上面那一段），这里不再
      // 需要浮层。
      child: content,
    );

    final sheet = GlassSurface(
      radius: AppRadius.sheetRadius,
      color: AppColors.sheetCard,
      topOnly: true,
      // 一点柔和的投影：弹窗是浮在页面上的一张纸，不是一块贴上去的色块。
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: keyboard),
          child: body,
        ),
      ),
    );

    if (!isTablet) return sheet;
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: sheet,
      ),
    );
  }

  /// 标题右侧那两枚图标：**AI 识别** 和 **⋯**，横排。
  ///
  /// 高度 34，和标题那一行的行高基本齐平；不带底色，只有图标本身——
  /// 它们是标题的附属动作，不是工具栏里的按钮。
  Widget _inputActions() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _tinyAction(
          icon: Icons.auto_awesome_rounded,
          tooltip: tr('AI 识别'),
          onTap: _aiBusy ? null : _recognizeText,
        ),
        const SizedBox(width: 2),
        _tinyMenuAction(),
      ],
    );
  }

  /// 输入框右侧的小图标按钮：没有底色，只有图标本身。
  Widget _tinyAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.control,
        child: SizedBox(
          width: 36,
          height: 34,
          child: _aiBusy
              ? const Center(
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : Center(
                  child: Icon(icon, size: 20, color: AppColors.inkSecondary),
                ),
        ),
      ),
    );
  }

  Widget _tinyMenuAction() {
    return PopupMenuButton<String>(
      tooltip: tr('更多方式'),
      enabled: !_aiBusy,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 34),
      icon: Icon(Icons.more_vert_rounded,
          size: 20, color: AppColors.inkSecondary),
      color: AppColors.surfaceRaised,
      shape: RoundedRectangleBorder(borderRadius: AppRadius.card),
      onSelected: (value) {
        Haptics.select();
        switch (value) {
          case 'photo':
            _readImage(fromCamera: false);
          case 'camera':
            _readImage(fromCamera: true);
          case 'file':
            _readFile();
        }
      },
      itemBuilder: (context) => [
        _aiMenuItem('photo', Icons.image_rounded, tr('照片识别')),
        // 浏览器里 image_picker 只支持相册选图；任意文件选择走的是原生桥。
        if (PlatformCaps.supportsCamera)
          _aiMenuItem('camera', Icons.photo_camera_rounded, tr('拍照识别')),
        if (PlatformCaps.supportsFilePicker)
          _aiMenuItem('file', Icons.attach_file_rounded, tr('文件识别')),
      ],
    );
  }

  /// 把当前标题 + 备注交给 AI 拆一遍（文字这条路）。
  ///
  /// **用原文，不用解析后的标题**：`_title` 已经被 QuickParse 摘掉了
  /// 「明天早上八点半」这种时间片段（它们在界面上画成灰底），发那个等于把
  /// 模型最需要的信息先丢掉——之前三条任务全是「没有时间」就是这么来的。
  Future<void> _recognizeText() async {
    final raw = _composer.rawText.trim();
    final text = raw.isEmpty ? _title.trim() : raw;
    if (text.isEmpty) {
      setState(() => _aiError = tr('先说点什么，或者输入一句'));
      return;
    }
    if (!AiConfig.current.isConfigured) {
      setState(() => _aiError = tr('AI 接口还没配置'));
      return;
    }
    Haptics.select();
    setState(() {
      _aiBusy = true;
      _aiError = null;
    });
    try {
      final drafts = await AiClient.extractTasks(
        config: AiConfig.current,
        text: text,
        locale: resolveLocale(appLocale.value).name,
      );
      if (!mounted) return;
      await _handleDrafts(drafts);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _aiError = tr('识别失败：{msg}', args: {'msg': '$error'}));
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  PopupMenuItem<String> _aiMenuItem(String value, IconData icon, String label) {
    return PopupMenuItem<String>(
      value: value,
      height: 44,
      child: Row(
        children: [
          Icon(icon, size: 19, color: AppColors.inkSecondary),
          const SizedBox(width: 10),
          Text(label, style: const TextStyle(fontSize: 14)),
        ],
      ),
    );
  }

  /// 走 AI 读一张图（相册或相机）。
  Future<void> _readImage({required bool fromCamera}) async {
    Haptics.select();
    setState(() => _aiBusy = true);
    try {
      final picked = await ImagePicker().pickImage(
        source: fromCamera ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 2160,
        maxHeight: 2160,
        imageQuality: 88,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      await _runAi([
        AiAttachment(bytes: bytes, mime: picked.mimeType ?? 'image/jpeg'),
      ]);
    } on Object catch (error) {
      if (mounted) setState(() => _aiError = '$error');
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  /// 走 AI 读一个文件（图片当图，文本并进标题）。
  Future<void> _readFile() async {
    Haptics.select();
    setState(() => _aiBusy = true);
    try {
      final file = await FileBridge.pick();
      if (file == null) return;
      if (file.isImage) {
        await _runAi([AiAttachment(bytes: file.bytes, mime: file.mime)]);
        return;
      }
      if (file.isText) {
        final content = file.asText.trim();
        if (content.isEmpty) {
          if (mounted) setState(() => _aiError = tr('这个文件是空的'));
          return;
        }
        _composer.insertText(content);
        return;
      }
      if (mounted) setState(() => _aiError = tr('只支持图片和文本文件'));
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  /// 把附件交给 AI，再按条数决定怎么收场。
  Future<void> _runAi(List<AiAttachment> attachments) async {
    if (!AiConfig.current.isConfigured) {
      if (mounted) setState(() => _aiError = tr('AI 接口还没配置'));
      return;
    }
    try {
      final drafts = await AiClient.extractTasks(
        config: AiConfig.current,
        text: _title,
        attachments: attachments,
        locale: resolveLocale(appLocale.value).name,
      );
      if (!mounted) return;
      await _handleDrafts(drafts);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _aiError = tr('识别失败：{msg}', args: {'msg': '$error'}));
      }
    }
  }

  /// AI 返回之后怎么收场：一条填进来，多条弹验收。
  ///
  /// 文字识别和图片识别共用这一段——两边只差「交给 AI 的是什么」。
  Future<void> _handleDrafts(List<AiTaskDraft> drafts) async {
    if (drafts.isEmpty) {
      setState(() => _aiError = tr('没有识别出任务'));
      return;
    }
    if (drafts.length == 1) {
      // 一条：直接填进这张纸，用户还能改时间、改标题。不弹验收。
      _applyDraft(drafts.single);
      setState(() => _aiError = null);
      return;
    }
    // 多条：这张纸放不下，先让用户逐条过一遍，确认了再交上层落库。
    final onAiDrafts = widget.onAiDrafts;
    if (onAiDrafts == null) {
      _applyDraft(drafts.first);
      return;
    }
    final confirmed = await showAiReviewSheet(context, drafts: drafts);
    if (confirmed == null || confirmed.isEmpty) return;
    if (!mounted) return;
    Navigator.of(context).maybePop();
    await onAiDrafts(confirmed);
  }

  /// 把一条 AI 草稿填进当前这张纸。
  void _applyDraft(AiTaskDraft draft) {
    if (draft.title.trim().isNotEmpty) {
      _composer.setTitle(draft.title.trim());
      _title = draft.title.trim();
    }
    _notes = draft.notes ?? '';
    _composer.setNotes(_notes);
    setState(() {
      if (draft.dueAt != null) {
        _pickedDue = draft.dueAt;
        _pickedDueEnd =
            draft.dueEnd ?? draft.dueAt!.add(const Duration(hours: 1));
        _pickedAllDay = false;
      }
      if (draft.priority != Priority.none) _pickedPriority = draft.priority;
      if (draft.repeat != RepeatRule.none)
        _pickedRepeat = draft.repeat.rawLabel;
      if (draft.remindMinutes < 0) {
        _reminders = <int>{};
      } else if (draft.dueAt != null) {
        _reminders = {draft.remindMinutes};
      }
      _strong = draft.strongReminder;
      if (draft.tags.isNotEmpty) {
        _tags = [
          ...{..._tags, ...draft.tags}
        ];
        _composer.setTitle(
          [draft.title.trim(), ..._tags.map((t) => '#$t')].join(' '),
        );
      }
    });
  }

  /// 标签排成一排小片，点一下就删掉。
  Widget _tagChips() {
    if (_tags.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final tag in _tags)
            GestureDetector(
              key: Key('composer_tag_chip_$tag'),
              onTap: () => _removeTag(tag),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceRaised,
                  borderRadius: AppRadius.card,
                  border: Border.all(color: AppColors.surfaceBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(tag,
                        style: TextStyle(fontSize: 13, color: AppColors.ink)),
                    const SizedBox(width: 6),
                    Icon(Icons.close_rounded,
                        size: 14, color: AppColors.inkSecondary),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _timeRangeEditor() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            tr('时间范围'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.inkTertiary,
            ),
          ),
        ),
        const SizedBox(height: 6),
        if (_allDay)
          _timeField(
            key: const ValueKey('composer_start_time'),
            label: tr('日期'),
            value: _dueLabel,
            icon: Icons.calendar_today_rounded,
            onTap: _pickTime,
          )
        else
          Row(
            children: [
              Expanded(
                child: _timeField(
                  key: const ValueKey('composer_start_time'),
                  label: tr('开始'),
                  value: _dueLabel,
                  icon: Icons.schedule_rounded,
                  onTap: _pickTime,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _timeField(
                  key: const ValueKey('composer_end_time'),
                  label: tr('截止'),
                  value: _endLabel,
                  icon: Icons.timelapse_rounded,
                  onTap: _pickEndTime,
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _timeField({
    Key? key,
    required String label,
    required String value,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.card,
          border: Border.all(color: AppColors.surfaceBorder),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 15, color: AppColors.inkSecondary),
                      const SizedBox(width: 5),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkTertiary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(Icons.chevron_right_rounded,
                  size: 15, color: AppColors.inkTertiary),
            ),
          ],
        ),
      ),
    );
  }

  /// 截止时间按钮上的字。
  String get _endLabel {
    final end = _dueEnd;
    if (end == null) return tr('设截止');
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(end.year, end.month, end.day);
    final gap = day.difference(today).inDays;
    final dayText = switch (gap) {
      0 => tr('今天'),
      1 => tr('明天'),
      2 => tr('后天'),
      _ => tr('{month}月{day}日', args: {
          'month': '${end.month}',
          'day': '${end.day}',
        }),
    };
    final hour = end.hour.toString().padLeft(2, '0');
    final minute = end.minute.toString().padLeft(2, '0');
    return '$dayText $hour:$minute';
  }

  /// 时间按钮上的字：今天 18:00 / 明天 18:00 / 10月24日 18:00 / 设时间。
  String get _dueLabel {
    final due = _due;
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
    if (_allDay) return dayText;
    final hour = due.hour.toString().padLeft(2, '0');
    final minute = due.minute.toString().padLeft(2, '0');
    return '$dayText $hour:$minute';
  }
}

/// 删除：底部那一排最左边的一颗灰色小图标。
///
/// 以前是工具栏上面一整行**红字**，又大又红，用户第一眼看到的是「删除」
/// 而不是「写完存下」。现在缩成一颗小图标，排在底下那排按钮的最左边：
/// 和别的按钮是同一族（同样的灰底、同样的方角），要用的时候找得到，
/// 不用的时候不会盯着它看。真正按下之后，确认弹窗里再红也不迟。
///
/// 用的是 Material 那只细线垃圾桶，不是图标集里那只实心的——实心的和
/// 旁边一排描边图标放在一起，明显不是一路。
class _DeleteIconButton extends StatelessWidget {
  const _DeleteIconButton({required this.onTap, required this.size});

  final VoidCallback onTap;

  /// 和那一排按钮一样大（手机上 34，平板上 44）。
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tr('删除任务'),
      child: Semantics(
        button: true,
        label: tr('删除任务'),
        child: InkWell(
          key: const Key('composer_delete'),
          onTap: () {
            Haptics.medium();
            onTap();
          },
          borderRadius: AppRadius.control,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: AppRadius.control,
            ),
            child: Center(
              child: Icon(Icons.delete_outline,
                  size: size >= 44 ? 22 : 18, color: AppColors.inkSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

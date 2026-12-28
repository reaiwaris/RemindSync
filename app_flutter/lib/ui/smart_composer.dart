import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import '../voice/quick_parse.dart';
import 'app_icons.dart';
import 'background.dart';
import 'haptics.dart';
import 'theme.dart';

/// 一次输入的结果。
///
/// 界面上要显示的「标题」是**认完时间/标签之后剩下的那部分**；用户敲的原文
/// 另存在 [rawTitle] 里——省掉的是标题，不是用户写的东西。
class ComposerValue {
  const ComposerValue({
    required this.rawTitle,
    required this.title,
    required this.notes,
    required this.parsed,
  });

  /// 用户敲的原文（标题那一行）。
  final String rawTitle;

  /// 认完之后真正会存成标题的文字。
  final String title;

  /// 备注：按了换行之后写的那几行。
  final String notes;

  /// 解析结果：时间、优先级、标签、重复都在这里。
  final ParsedTask parsed;

  List<String> get tags => parsed.tags;
}

/// 让外面（工具栏上那颗「标签」按钮）指挥输入框。
///
/// 输入框在 [SmartComposer] 里面，工具栏在它外面；没有这个东西，按钮就得
/// 靠一层层回调把「在光标处插一个 #」传下去。
class SmartComposerController {
  _SmartComposerState? _state;

  void _attach(_SmartComposerState state) => _state = state;

  void _detach(_SmartComposerState state) {
    if (identical(_state, state)) _state = null;
  }

  /// 在标题里插一个 '#'：用户接着打的就是标签名。
  ///
  /// 前面已经有别的字时先补一个空格，标签才不会粘在标题上；井号之间的空格
  /// 就是分隔——几个井号就是几个标签。
  void insertTag() => _state?._insertTag();

  /// 把一段文字接到标题光标处（语音识别出来的话走这里）。
  void insertText(String text) => _state?._insertText(text);

  /// 整条替换标题（AI 把图片读成一条任务时用）。
  void setTitle(String text) => _state?._setTitle(text);

  /// 整条替换备注（AI 把图片读成一条任务时用）。
  void setNotes(String text) => _state?._setNotes(text);

  /// 用户**原样打出来**的全文：标题 + 备注，没做任何剥离。
  ///
  /// 交给 AI 的必须是这个，而不是解析后的 `title`：解析会把「明天早上八点半」
  /// 那一段从标题里摘掉、画成灰底，摘掉的正是模型最需要的时间信息。之前发
  /// 的是剥离后的标题，AI 只能从剩下几个字里瞎猜，于是三条任务全是「没有时间」。
  String get rawText => _state?._rawText ?? '';

  /// 把光标放回标题：用户点完标签按钮还想接着改标题时用。
  void focusTitle() => _state?._titleFocus.requestFocus();

  /// 从标题里去掉一个标签（"工作" → 去掉 "#工作"）。
  ///
  /// 详情页里标签是单独存的、标题里没有井号，这时这一步什么也不做。
  void removeTag(String tag) => _state?._removeTag(tag);
}

/// 一个输入面：标题（一行话）+ 备注（按换行之后写的那几行）。
///
/// **一句话就能建好一条任务**：用户打「明天九点开会 #工作」，标题框里
/// 「明天九点」会被画上一层灰底圆角——明说这段是时间、不算进标题；
/// 存下来的标题是「开会」，标签是「工作」。
///
/// 换行 = 接着写备注。第一行永远是标题。
class SmartComposer extends StatefulWidget {
  const SmartComposer({
    super.key,
    required this.controller,
    this.initialTitle = '',
    this.initialNotes = '',
    this.autofocus = false,
    this.notesAlwaysVisible = false,
    this.onChanged,
    this.trailing,
  });

  /// 外面那排按钮要用的把手。
  final SmartComposerController controller;

  /// 标题的初始内容（详情页：任务原本的标题）。
  final String initialTitle;

  /// 备注的初始内容（详情页：任务原本的备注）。
  final String initialNotes;

  /// 打开就聚焦标题（快捷添加：键盘已经弹出来了）。
  final bool autofocus;

  /// 备注一直显示（详情页：有备注就展示出来）。
  ///
  /// 快捷添加里是 false：备注只在用户按了换行之后才冒出来。
  final bool notesAlwaysVisible;

  /// 每改一个字就报一次：标题、备注、解析结果。
  final ValueChanged<ComposerValue>? onChanged;

  /// 紧贴标题右侧的一块（AI 识别 / 更多方式那两枚图标）。
  ///
  /// 放在**标题这一行**里而不是外面套一层 Row：这样它的垂直中心天然和标题
  /// 对齐，不用靠手调 padding 去凑（凑出来的总差一两个像素）。
  final Widget? trailing;

  @override
  State<SmartComposer> createState() => _SmartComposerState();
}

class _SmartComposerState extends State<SmartComposer> {
  late final TextEditingController _title =
      TextEditingController(text: widget.initialTitle);
  late final TextEditingController _notes =
      TextEditingController(text: widget.initialNotes);
  final FocusNode _titleFocus = FocusNode();
  final FocusNode _notesFocus = FocusNode();

  late ParsedTask _parsed = _parse(widget.initialTitle);
  late bool _notesVisible =
      widget.notesAlwaysVisible || widget.initialNotes.trim().isNotEmpty;

  /// 正在自己改标题的文本：这时收到的 onChanged 是回声，不能再拆一次。
  bool _syncing = false;

  static ParsedTask _parse(String text) => text.trim().isEmpty
      ? const ParsedTask(title: '')
      : QuickParse.parse(text);

  @override
  void initState() {
    super.initState();
    widget.controller._attach(this);
    _title.addListener(_onTitleChanged);
    _notes.addListener(_onNotesChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _report());
  }

  @override
  void dispose() {
    widget.controller._detach(this);
    _title.removeListener(_onTitleChanged);
    _notes.removeListener(_onNotesChanged);
    _title.dispose();
    _notes.dispose();
    _titleFocus.dispose();
    _notesFocus.dispose();
    super.dispose();
  }

  /// 标题那一行变了。
  ///
  /// 用户按了键盘上的**换行**时，换行之前是标题，之后是备注：把换行后面的
  /// 挪进备注框，光标跟过去继续写。
  void _onTitleChanged() {
    if (_syncing) return;
    final text = _title.text;
    final newline = text.indexOf('\n');
    if (newline >= 0) {
      final head = text.substring(0, newline);
      final tail = text.substring(newline + 1);
      _syncing = true;
      _title.value = TextEditingValue(
        text: head,
        selection: TextSelection.collapsed(offset: head.length),
      );
      if (tail.trim().isNotEmpty) {
        _notes.text = _notes.text.isEmpty ? tail : '${_notes.text}\n$tail';
      }
      _syncing = false;
      if (!_notesVisible) {
        setState(() => _notesVisible = true);
      }
      _notesFocus.requestFocus();
      _reparse();
      return;
    }
    _reparse();
  }

  void _onNotesChanged() => _report();

  void _reparse() {
    final parsed = _parse(_title.text);
    setState(() => _parsed = parsed);
    _report();
  }

  void _report() {
    widget.onChanged?.call(ComposerValue(
      rawTitle: _title.text,
      title: _parsed.title,
      notes: _notes.text.trim(),
      parsed: _parsed,
    ));
  }

  /// 在光标处插一个井号。
  void _insertTag() {
    Haptics.select();
    final text = _title.text;
    final selection = _title.selection;
    final offset = selection.isValid ? selection.start : text.length;
    final before = text.substring(0, offset);
    final after = text.substring(offset);

    // 前面不是行首/空白就先补一个空格：标签不能粘在标题最后一个字上。
    final needsSpace = before.isNotEmpty && !before.endsWith(' ');
    final insert = needsSpace ? ' #' : '#';
    final next = '$before$insert$after';
    _syncing = true;
    _title.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: before.length + insert.length),
    );
    _syncing = false;
    _titleFocus.requestFocus();
    _reparse();
  }

  /// 把一段文字（语音识别结果）接到光标处。
  ///
  /// 和插入井号同一个路子：先按光标切开，拼上，再把光标放到新文字后面。
  /// 不聚焦标题——用户可能还在说话，弹键盘会把这张纸顶得老高。
  void _insertText(String value) {
    final insert = value.trim();
    if (insert.isEmpty) return;
    final text = _title.text;
    final selection = _title.selection;
    final offset = selection.isValid ? selection.start : text.length;
    final before = text.substring(0, offset);
    final after = text.substring(offset);
    final needsSpace = before.isNotEmpty && !before.endsWith(' ');
    final piece = needsSpace ? ' $insert' : insert;
    final next = '$before$piece$after';
    _syncing = true;
    _title.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: before.length + piece.length),
    );
    _syncing = false;
    _reparse();
  }

  /// 标题 + 备注的原文，不做任何剥离。
  String get _rawText {
    final title = _title.text.trim();
    final notes = _notes.text.trim();
    if (notes.isEmpty) return title;
    return '$title\n$notes';
  }

  void _setNotes(String value) {
    _notes.text = value;
    if (value.trim().isNotEmpty && !_notesVisible) {
      setState(() => _notesVisible = true);
    }
    _report();
  }

  /// 整条替换标题，光标放到末尾。
  void _setTitle(String value) {
    _syncing = true;
    _title.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    _syncing = false;
    _reparse();
  }

  /// 从标题里去掉一个标签。
  void _removeTag(String tag) {
    final text = _title.text;
    // 注意：这里不能用 `\b?` —— Dart 的正则引擎不接受给零宽断言加量词，
    // 会直接抛「Nothing to repeat」。
    final pattern = RegExp('#${RegExp.escape(tag)}');
    final match = pattern.firstMatch(text);
    if (match == null) return;
    final next = text.replaceRange(match.start, match.end, '');
    _syncing = true;
    _title.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: match.start),
    );
    _syncing = false;
    _reparse();
  }

  @override
  Widget build(BuildContext context) {
    final titleStyle = TextStyle(
      fontSize: 19,
      height: 1.35,
      fontWeight: FontWeight.w500,
      color: AppColors.ink,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 标题：认出来的那几段在文字背后画一层灰底圆角。
        //
        // 外面这层 Row 只为了把 [trailing]（那两枚图标）放进来：它和标题
        // 处在同一行，垂直居中由 Row 自己算，不靠手调 padding。
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: RecognisedUnderlay(
                        text: _title.text,
                        style: titleStyle,
                        segments: _parsed.segments,
                        textScaler: MediaQuery.textScalerOf(context),
                        fill: AppColors.chipFill,
                        textDirection: Directionality.of(context),
                      ),
                    ),
                  ),
                  TextField(
                    key: const Key('composer_title'),
                    controller: _title,
                    focusNode: _titleFocus,
                    autofocus: widget.autofocus,
                    maxLines: null,
                    minLines: 1,
                    // 换行键留给「接着写备注」，所以这里必须是 newline 而不是 done。
                    textInputAction: TextInputAction.newline,
                    textAlignVertical: TextAlignVertical.top,
                    style: titleStyle,
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: tr('请输入标题'),
                      hintStyle:
                          titleStyle.copyWith(color: AppColors.inkTertiary),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: 6),
              widget.trailing!,
            ],
          ],
        ),
        // 备注：按了换行才冒出来，长出来的时候别一下子跳出来。
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: _notesVisible
              ? Padding(
                  padding: const EdgeInsets.only(top: 10),
                  // 备注自己滚，不把下面那排按钮顶下去。
                  //
                  // `maxLines: 5` 是**让 TextField 自己在框内滚动**的那个开关：
                  // 给 null 它会一直长高（按钮就被推到屏幕外），外面再套一层
                  // 限高只会把字裁掉。框内滚动不带滚动条，这一块本来也没有边框。
                  child: TextField(
                    key: const Key('composer_notes'),
                    controller: _notes,
                    focusNode: _notesFocus,
                    maxLines: 5,
                    minLines: 1,
                    scrollPhysics: const ClampingScrollPhysics(),
                    textAlignVertical: TextAlignVertical.top,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.4,
                      color: AppColors.inkSecondary,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: tr('输入备注内容'),
                      hintStyle: TextStyle(
                        fontSize: 15,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// 画在标题文字**背后**的那层灰底。
///
/// 为什么不用 `WidgetSpan`：可编辑文本框里的 `WidgetSpan` 会把一段文字压成
/// 一个字符，光标和选区就跟原文对不上了（删一个字会删错地方）。所以这里改成
/// 自己在文字背后画：原文一个字符都不动，光标永远和文字对齐，只有底色是画上去的。
class RecognisedUnderlay extends CustomPainter {
  RecognisedUnderlay({
    required this.text,
    required this.style,
    required this.segments,
    required this.textScaler,
    required this.fill,
    this.textDirection = TextDirection.ltr,
  });

  final String text;
  final TextStyle style;
  final List<ParsedSegment> segments;
  final TextScaler textScaler;
  final Color fill;

  /// 文字从哪边开始排：跟输入框保持一致，量出来的位置才对得上。
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (segments.isEmpty || text.isEmpty) return;

    // 用和输入框一样的样式把文字排一遍，量出每段落在哪里。
    // 宽度必须和输入框一致，否则换行点对不上，底色会画歪。
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout(maxWidth: size.width);

    final paint = Paint()..color = fill;
    for (final segment in segments) {
      if (segment.start < 0 ||
          segment.end > text.length ||
          segment.start >= segment.end) {
        continue;
      }
      final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: segment.start, extentOffset: segment.end),
      );
      for (final box in boxes) {
        final rect = Rect.fromLTRB(
          box.left - 4,
          box.top,
          box.right + 4,
          box.bottom,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(7)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(RecognisedUnderlay old) =>
      old.text != text ||
      old.style != style ||
      old.fill != fill ||
      old.textScaler != textScaler ||
      !_sameSegments(old.segments, segments);

  static bool _sameSegments(List<ParsedSegment> a, List<ParsedSegment> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].start != b[i].start ||
          a[i].end != b[i].end ||
          a[i].kind != b[i].kind) {
        return false;
      }
    }
    return true;
  }
}

/// 底部那一排：时间 / 提醒 / 优先级 / 重复 / 标签，右边一颗对勾。
///
/// 快捷添加和清单详情用的是**同一排**——两处长得一样，用户才不用重新认一遍
/// 哪个按钮是干什么的。
class ComposerToolbar extends StatelessWidget {
  const ComposerToolbar({
    super.key,
    this.showTime = true,
    this.saveWide = false,
    required this.timeLabel,
    required this.onTime,
    required this.onReminder,
    required this.onPriority,
    required this.onRepeat,
    required this.onTag,
    required this.onSave,
    this.leading,
    this.onReminderLongPress,
    this.reminderActive = false,
    this.reminderStrong = false,
    this.priorityActive = false,
    this.priorityColor,
    this.repeatActive = false,
    this.tagActive = false,
    this.saveEnabled = true,
    this.saveLabel,
    this.height = 34,
  });

  /// 是否在工具栏里画时间按钮。编辑页把开始/截止放在底部横线上方了，这里就不重复。
  final bool showTime;

  /// 编辑页把右下角对勾拉成两倍宽，好按。
  final bool saveWide;

  /// 时间按钮上的字：今天 18:00 / 明天 18:00 / 10月24日 18:00 / 设时间。
  final String timeLabel;

  final VoidCallback onTime;
  final VoidCallback onReminder;
  final VoidCallback? onReminderLongPress;
  final VoidCallback onPriority;
  final VoidCallback onRepeat;

  /// 标签：在标题里插一个井号。
  final VoidCallback onTag;

  /// 保存：右下角那颗对勾。
  final VoidCallback onSave;

  /// 排在最左边的那颗（编辑已有任务时的「删除」）。
  ///
  /// 它和后面那几颗是同一排按钮，视觉上属于同一族；但它不跟时间挤在一起，
  /// 免得「删掉一条任务」变成一次手滑。
  final Widget? leading;

  final bool reminderActive;

  /// 强提醒已开：铃铛直接染红，和弹出面板、清单卡片保持同一种提示。
  final bool reminderStrong;
  final bool priorityActive;

  /// 优先级旗子的颜色：用户选了哪一档就是哪一档，没选则用默认色。
  final Color? priorityColor;
  final bool repeatActive;
  final bool tagActive;
  final bool saveEnabled;

  /// 对勾那颗按钮念给读屏软件听的话（默认「保存」）。
  final String? saveLabel;

  /// 按钮边长：手机上 34，平板上 44（触摸目标 ≥ 44dp）。
  final double height;

  @override
  Widget build(BuildContext context) {
    final touch = height;
    return Row(
      children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: showTime
                ? ComposerTimeChip(
                    label: timeLabel,
                    onTap: onTime,
                    height: touch,
                  )
                : const SizedBox.shrink(),
          ),
        ),
        if (showTime) const SizedBox(width: 4),
        ComposerIconTool(
          key: const Key('composer_reminder'),
          icon: AppIcons.bell,
          tooltip: tr('提醒'),
          active: reminderActive,
          iconColor: reminderStrong ? AppColors.priorityHigh : null,
          onTap: onReminder,
          onLongPress: onReminderLongPress,
          size: touch,
        ),
        const SizedBox(width: 4),
        ComposerIconTool(
          key: const Key('composer_priority'),
          icon: AppIcons.flag,
          tooltip: tr('优先级'),
          active: priorityActive,
          iconColor: priorityColor,
          onTap: onPriority,
          size: touch,
        ),
        const SizedBox(width: 4),
        ComposerIconTool(
          key: const Key('composer_repeat'),
          icon: AppIcons.repeat,
          tooltip: tr('重复'),
          active: repeatActive,
          onTap: onRepeat,
          size: touch,
        ),
        const SizedBox(width: 4),
        ComposerIconTool(
          key: const Key('composer_tag'),
          icon: AppIcons.tag,
          tooltip: tr('标签'),
          active: tagActive,
          onTap: onTag,
          size: touch,
        ),
        const SizedBox(width: 8),
        ComposerSaveButton(
          key: const Key('composer_save'),
          onTap: onSave,
          wide: saveWide,
          enabled: saveEnabled,
          label: saveLabel,
          height: touch,
        ),
      ],
    );
  }
}

/// 左边缘那颗时间按钮：日历小图标 + 认到的时间。
class ComposerTimeChip extends StatelessWidget {
  const ComposerTimeChip({
    super.key,
    required this.label,
    required this.onTap,
    this.height = 34,
  });

  final String label;
  final VoidCallback onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const Key('composer_time'),
      onTap: () {
        Haptics.select();
        onTap();
      },
      borderRadius: AppRadius.control,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.control,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(AppIcons.calendar, size: 14, color: AppColors.inkSecondary),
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
class ComposerIconTool extends StatelessWidget {
  const ComposerIconTool({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.onLongPress,
    this.active = false,
    this.iconColor,
    this.size = 34,
  });

  final String icon;
  final String tooltip;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// 这一项已经有值了：底色加深，一眼看出设过没有。
  final bool active;

  /// 只给图标单独上色时用（优先级旗子、强提醒铃铛）。
  final Color? iconColor;

  /// 方形按钮的边长。
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      triggerMode: onLongPress == null
          ? TooltipTriggerMode.longPress
          : TooltipTriggerMode.manual,
      child: Semantics(
        button: true,
        label: tooltip,
        child: InkWell(
          onTap: () {
            Haptics.select();
            onTap();
          },
          onLongPress: onLongPress == null
              ? null
              : () {
                  Haptics.select();
                  onLongPress!();
                },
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
                  size: size >= 44 ? 20 : 16,
                  color: iconColor ??
                      (active ? AppColors.ink : AppColors.inkSecondary)),
            ),
          ),
        ),
      ),
    );
  }
}

/// 最右边那颗对勾。
///
/// **和其它按钮是同一块灰**：以前这里是黑底 + 白勾，一整排浅灰按钮中间突然
/// 嵌一个黑块，像另一个控件。用户要的是「一排按钮」，那就一排都是灰的；
/// 谁是主操作靠**位置**（最右下）和**图标**（对勾）说明，不靠颜色。
class ComposerSaveButton extends StatelessWidget {
  const ComposerSaveButton({
    super.key,
    required this.onTap,
    this.enabled = true,
    this.label,
    this.height = 34,
    this.wide = false,
  });

  final VoidCallback onTap;
  final bool enabled;

  /// 念给读屏软件听的话；不给就用「保存」。
  final String? label;

  final double height;

  /// 编辑页里拉成两倍宽；新建页保持方形。
  final bool wide;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label ?? tr('保存'),
      child: InkWell(
        onTap: enabled
            ? () {
                Haptics.medium();
                onTap();
              }
            : null,
        borderRadius: AppRadius.control,
        child: Container(
          // 和旁边那几颗一样是正方形，这一排看起来才是一排。
          width: height * (wide ? 2 : 1),
          height: height,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadius.control,
          ),
          child: Center(
            child: Icon(Icons.check_rounded,
                size: height >= 44 ? 24 : 20,
                color: enabled ? AppColors.ink : AppColors.inkTertiary),
          ),
        ),
      ),
    );
  }
}

/// 弹窗顶上那条小把手：告诉用户这张纸可以往下划走。
///
/// 全应用所有底部面板共用这一条：新增任务、选优先级、选提醒、选重复……
/// 长得一样，用户就知道「这是同一类东西，往下划可以关掉」。
class SheetHandle extends StatelessWidget {
  const SheetHandle({
    super.key,
    this.margin = const EdgeInsets.only(top: 10, bottom: 6),
    this.onTap,
  });

  /// 把手四周的留白。放进已有的一行里时传 `EdgeInsets.zero`。
  final EdgeInsets margin;

  /// 点一下把手也能关（有的 ROM 上从把手起步的拖拽会被内层滚动吃掉）。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Center(
        child: GestureDetector(
          // 这一块要**吃住**手指：把手本身是一根装饰的小条，它自己不会命中测试，
          // 手指落在上面时事件会一路穿到遮罩，弹窗「点一下自己就关了」。
          // 同时它也是拖拽的抓手——事件被它吃住，上层那道手势才认得到。
          behavior: HitTestBehavior.opaque,
          onTap: onTap == null
              ? null
              : () {
                  Haptics.select();
                  onTap!();
                },
          child: Padding(
            // 手势区比那根小条大一圈：手指头没那么细。
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.inkTertiary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 一列可选项，选中的那个右边带一个勾。
///
/// 优先级、重复都用它：两个面板长得一模一样，用户不会以为点错了地方。
Future<String?> showChoiceSheet(
  BuildContext context, {
  required String title,
  required List<String> options,
  required String current,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => GlassSurface(
      radius: AppRadius.sheetRadius,
      color: AppColors.sheetCard,
      topOnly: true,
      // 和「一张纸」同款的柔和投影：这几个面板是同一家人，看上去就该一样。
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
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

/// 重复规则的 key 表（中文原值，显示时逐条走 tr）。
///
/// 存的是中文原值，和 `RepeatRuleInfo.rawLabel` 对得上；显示时才翻译。
const List<String> kRepeatLabels = [
  '不重复',
  '每天',
  '周一至周五',
  '每周',
  '每月',
  '每年'
]; // l10n-key

/// 优先级的 key 表（中文原值 → 级别）。
const Map<String, Priority> kPriorityLabels = {
  '不': Priority.none,
  '低': Priority.low,
  '中': Priority.medium,
  '高': Priority.high,
}; // l10n-key

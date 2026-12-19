import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/folders.dart';
import '../model/task.dart';
import 'app_icons.dart';
import 'background.dart';
import 'folder_picker.dart';
import 'haptics.dart';
import 'smart_composer.dart';
import 'task_card.dart';
import 'theme.dart';
import 'toast_overlay.dart';

/// 展开/收起/新增/删除的时长：220ms，在需求给的 200–260 区间里。
const Duration kFolderAnim = Duration(milliseconds: 220);

/// 文件夹页：列出所有文件夹，点一下原地展开里面的任务。
///
/// 数据都从外面给：
///  * [folders] 是文件夹名（不含界面上的「全部」），[icons] 只含**手动选过**
///    的图标；没手选的按名字自动识别（见 [FolderIcons]）。
///  * 任务按 `listName` 归组。`listName` 为空、或指向一个已经不存在的文件夹
///    的任务，统一显示在「默认文件夹」里——只做展示归类，不改库里的数据。
///
/// 页面自己只记「哪个文件夹展开着」；增删改都通过回调交回 [HomeShell]，
/// 改完重新读库，界面和库不会各说各的。
class FolderScreen extends StatefulWidget {
  const FolderScreen({
    super.key,
    required this.tasks,
    required this.folders,
    this.icons = const <String, String>{},
    required this.onAddFolder,
    required this.onRenameFolder,
    required this.onSetFolderIcon,
    required this.onDeleteFolder,
    required this.onAddTask,
    required this.onComplete,
    required this.onDeleteTask,
    required this.onEditTask,
    this.onRefresh,
  });

  final List<TaskItem> tasks;

  /// 文件夹名（按用户顺序；默认文件夹可以由外面不给，页面会自己补在最前）。
  final List<String> folders;

  /// 文件夹名 → 手动选的图标 id。没有的手动图标 = 自动识别。
  final Map<String, String> icons;

  /// 新建文件夹。第二个参数是用户手选的图标（null = 自动识别）。
  /// 返回 false 表示名字重复/为空，没建出来。
  final Future<bool> Function(String name, String? iconId) onAddFolder;

  final Future<void> Function(String from, String to) onRenameFolder;

  /// 换图标。iconId 为 null 表示回到自动识别。
  final Future<void> Function(String name, String? iconId) onSetFolderIcon;

  final Future<void> Function(String name) onDeleteFolder;

  /// 在这个文件夹里新建任务（新建弹层会带上这个文件夹）。
  final void Function(String folderName) onAddTask;

  final void Function(TaskItem task, bool done) onComplete;
  final void Function(TaskItem task) onDeleteTask;
  final void Function(TaskItem task) onEditTask;

  /// 下拉刷新（可选）。
  final Future<void> Function()? onRefresh;

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  /// 当前展开的文件夹。允许多个同时展开：用户在两个文件夹之间对照任务时，
  /// 不该被迫反复收起 / 展开。文件夹被删除或改名时同步清理。
  final Set<String> _expanded = <String>{};

  /// 正在播「删掉」收拢动画的文件夹：先从列表里收成 0 高，动画完再真删。
  final Set<String> _removing = <String>{};

  /// 文件夹名（默认文件夹永远在最前）。
  List<String> _names() {
    final names = <String>[
      if (!widget.folders.contains(kDefaultFolderName)) kDefaultFolderName,
      for (final name in widget.folders)
        if (name.trim().isNotEmpty) name,
    ];
    // 去重：外面万一传重了，界面上只画一次。
    final seen = <String>{};
    return [
      for (final name in names)
        if (seen.add(name)) name,
    ];
  }

  /// 按文件夹分组，并排好序：没做完的在前、有日期的在前。
  Map<String, List<TaskItem>> _group(List<String> names) {
    final out = <String, List<TaskItem>>{
      for (final name in names) name: <TaskItem>[],
    };
    for (final task in widget.tasks) {
      final key = FolderIcons.folderForTask(task.listName, names);
      out[key]!.add(task);
    }
    for (final list in out.values) {
      list.sort((a, b) {
        if (a.done != b.done) return a.done ? 1 : -1;
        final ad = a.dueAt;
        final bd = b.dueAt;
        if (ad == null && bd == null) return a.title.compareTo(b.title);
        if (ad == null) return 1;
        if (bd == null) return -1;
        return ad.compareTo(bd);
      });
    }
    return out;
  }

  @override
  void didUpdateWidget(covariant FolderScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 展开着的文件夹被删掉了（或改名了）：收起状态，别留一个指向旧名字的洞。
    final names = _names();
    _expanded.removeWhere((name) => !names.contains(name));
  }

  /* ------------------------------------------------------------------ */
  /* 动作                                                                */
  /* ------------------------------------------------------------------ */

  Future<void> _newFolder() async {
    Haptics.select();
    final draft = await showModalBottomSheet<FolderDraft>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FolderEditorSheet(
        isNew: true,
        takenNames: _names(),
      ),
    );
    if (draft == null || !mounted) return;
    final added = await widget.onAddFolder(draft.name, draft.iconId);
    if (!added && mounted) {
      showToast(context, tr('已经有同名文件夹'));
    }
  }

  Future<void> _renameFolder(String from) async {
    Haptics.select();
    final draft = await showModalBottomSheet<FolderDraft>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => FolderEditorSheet(
        initialName: from,
        initialIcon: widget.icons[from],
        takenNames: _names().where((name) => name != from).toList(),
      ),
    );
    if (draft == null || !mounted) return;
    if (draft.name != from) {
      await widget.onRenameFolder(from, draft.name);
    }
    // 用户这次动了图标才写；没动就保持原样（没手选过的会按新名字重新识别）。
    if (draft.iconChanged) {
      await widget.onSetFolderIcon(draft.name, draft.iconId);
    }
    if (mounted && draft.name != from) {
      setState(() {
        if (_expanded.remove(from)) _expanded.add(draft.name);
      });
    }
  }

  Future<void> _changeIcon(String name) async {
    Haptics.select();
    final stored = widget.icons[name];
    final effective = FolderIcons.resolveIcon(name, stored);
    final picked = await showFolderIconPicker(
      context,
      selected: effective,
    );
    if (picked == null || !mounted) return;
    await widget.onSetFolderIcon(name, picked.id);
  }

  Future<void> _deleteFolder(String name) async {
    Haptics.medium();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.sheetCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.sheet),
        title: Text(
          tr('删除文件夹'),
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
        content: Text(
          tr('删除文件夹「{name}」？里面的任务会显示在默认文件夹，之后可在「最近删除」恢复。',
              args: {'name': name}),
          style: TextStyle(
            fontSize: 15,
            height: 1.5,
            color: AppColors.inkSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              tr('删除'),
              style: TextStyle(color: AppColors.priorityHigh),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // 先收成 0 高（AnimatedSize 播 220ms），收完再删：列表不会「啪」地跳一下。
    setState(() {
      _expanded.remove(name);
      _removing.add(name);
    });
    await Future<void>.delayed(kFolderAnim);
    if (!mounted) return;
    await widget.onDeleteFolder(name);
    if (mounted) setState(() => _removing.remove(name));
  }

  void _toggle(String name) {
    Haptics.select();
    setState(() {
      if (!_expanded.add(name)) _expanded.remove(name);
    });
  }

  /* ------------------------------------------------------------------ */
  /* 画                                                                  */
  /* ------------------------------------------------------------------ */

  @override
  Widget build(BuildContext context) {
    final names = _names();
    final groups = _group(names);
    final list = ListView(
      key: const PageStorageKey<String>('folder_list'),
      padding: EdgeInsets.fromLTRB(
        AppGap.gapLg,
        AppGap.gapSm,
        AppGap.gapLg,
        contentBottomPadding(context),
      ),
      children: [
        _folderToolbar(),
        const SizedBox(height: AppGap.gapMd),
        for (final name in names) _folderSlot(name, groups[name] ?? const []),
      ],
    );
    final refresh = widget.onRefresh;
    if (refresh == null) return list;
    return RefreshIndicator(onRefresh: refresh, child: list);
  }

  Widget _newFolderButton() {
    return Material(
        color: Colors.transparent,
        borderRadius: AppRadius.control,
        child: InkWell(
          key: const Key('folder_new_button'),
          borderRadius: AppRadius.control,
          onTap: _newFolder,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: AppRadius.control,
              border: AppColors.showCardBorder
                  ? Border.all(
                      color: AppColors.surfaceBorder,
                      width: AppColors.cardBorderWidth,
                    )
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(AppIcons.plus, size: 16, color: AppColors.ink),
                const SizedBox(width: AppGap.gapXs),
                Text(
                  tr('新建文件夹'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
    );
  }

  /// 顶部工具条：有文件夹打开时出现「全部收起」，右侧始终是新建按钮。
  Widget _folderToolbar() {
    return Row(
      children: [
        if (_expanded.isNotEmpty) ...[
          InkWell(
            key: const Key('folder_collapse_all'),
            borderRadius: AppRadius.control,
            onTap: () {
              Haptics.select();
              setState(_expanded.clear);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Text(
                tr('全部收起'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkSecondary,
                ),
              ),
            ),
          ),
        ],
        const Spacer(),
        _newFolderButton(),
      ],
    );
  }

  /// 一个文件夹：一张完整的卡片，展开时标题和任务在内部分层显示。
  ///
  /// 以前标题卡和展开后的任务卡是两截独立的面：展开后看起来像「标题下面又多
  /// 了几个盒子」。现在展开的内容长在同一张卡片里，中间只有一条细线；收起时
  /// 只剩标题。外层 AnimatedSize 负责删除时的收拢，clipBehavior 设为 none，
  /// 卡片投影和横向滑动的卡片不会被这个盒子裁掉。
  Widget _folderSlot(String name, List<TaskItem> tasks) {
    final hidden = _removing.contains(name);
    final expanded = _expanded.contains(name);
    return AnimatedSize(
      key: ValueKey<String>('folder_size_$name'),
      duration: kFolderAnim,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      clipBehavior: Clip.none,
      child: hidden
          ? const SizedBox(width: double.infinity, height: 0)
          : Padding(
              padding: const EdgeInsets.only(bottom: AppMetrics.rowGap),
              child: _FolderReveal(
                key: ValueKey<String>('folder_reveal_$name'),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: AppRadius.card,
                    border: AppColors.showCardBorder
                        ? Border.all(
                            color: AppColors.surfaceBorder,
                            width: AppColors.cardBorderWidth,
                          )
                        : null,
                    boxShadow: AppColors.cardShadow,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _folderHeader(name, tasks, expanded),
                      AnimatedSize(
                        key: ValueKey<String>('folder_body_size_$name'),
                        duration: kFolderAnim,
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        clipBehavior: Clip.none,
                        child: expanded
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Divider(
                                    height: 1,
                                    thickness: 1,
                                    color: AppColors.divider,
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        12, 10, 12, 12),
                                    child: _folderBody(name, tasks),
                                  ),
                                ],
                              )
                            : const SizedBox(width: double.infinity, height: 0),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _folderHeader(String name, List<TaskItem> tasks, bool expanded) {
    final isDefault = name == kDefaultFolderName;
    final display = isDefault ? tr(kDefaultFolderName) : name;
    final iconId = FolderIcons.resolveIcon(name, widget.icons[name]);
    final open = tasks.where((task) => !task.done).length;
    final overdue = tasks.where((task) => task.isOverdue).length;
    return _PressableFolder(
      child: Material(
      color: Colors.transparent,
      borderRadius: AppRadius.card,
      child: InkWell(
        key: Key('folder_header_$name'),
        borderRadius: AppRadius.card,
        onTap: () => _toggle(name),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
              children: [
                // 点图标单独换图标，点这一行其余地方是展开/收起。
                Material(
                  color: AppColors.controlFill,
                  borderRadius: AppRadius.control,
                  child: InkWell(
                    key: Key('folder_icon_$name'),
                    borderRadius: AppRadius.control,
                    onTap: () => _changeIcon(name),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Icon(
                          FolderIcons.iconFor(iconId),
                          size: 22,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppGap.gapMd),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        display,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.cardTitle,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            tr('{count} 项', args: {'count': '$open'}),
                            style: AppText.cardMeta,
                          ),
                          if (overdue > 0) ...[
                            const SizedBox(width: AppGap.gapSm),
                            Text(
                              tr('逾期 {n}', args: {'n': '$overdue'}),
                              style: AppText.cardMeta.copyWith(
                                color: AppColors.priorityHigh,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppGap.gapSm),
                AnimatedRotation(
                  key: Key('folder_arrow_$name'),
                  turns: expanded ? 0.25 : 0,
                  duration: kFolderAnim,
                  curve: Curves.easeOutCubic,
                  child: AppIcon(
                    AppIcons.chevronRight,
                    size: 16,
                    color: AppColors.inkTertiary,
                  ),
                ),
                if (!isDefault)
                  PopupMenuButton<String>(
                    key: Key('folder_menu_$name'),
                    tooltip: '',
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 20,
                      color: AppColors.inkTertiary,
                    ),
                    color: AppColors.surfaceRaised,
                    shape: RoundedRectangleBorder(borderRadius: AppRadius.card),
                    constraints:
                        const BoxConstraints(minWidth: 36, minHeight: 36),
                    onSelected: (value) {
                      if (value == 'rename') {
                        _renameFolder(name);
                      } else if (value == 'delete') {
                        _deleteFolder(name);
                      }
                    },
                    itemBuilder: (menuContext) => [
                      PopupMenuItem<String>(
                        value: 'rename',
                        height: 42,
                        child: Text(
                          tr('重命名'),
                          style: TextStyle(fontSize: 14, color: AppColors.ink),
                        ),
                      ),
                      PopupMenuItem<String>(
                        value: 'delete',
                        height: 42,
                        child: Text(
                          tr('删除文件夹'),
                          style: TextStyle(
                            fontSize: 14,
                            color: AppColors.priorityHigh,
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  // 默认文件夹没有菜单：占住同样的位置，标题不会因为有没有菜单而跳动。
                  const SizedBox(width: 36, height: 36),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _folderBody(String name, List<TaskItem> tasks) {
    return Column(
      key: Key('folder_body_$name'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tasks.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 18),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: AppRadius.card,
              border: AppColors.showCardBorder
                  ? Border.all(
                      color: AppColors.surfaceBorder,
                      width: AppColors.cardBorderWidth,
                    )
                  : null,
            ),
            child: Center(
              child: Text(
                tr('这里还没有任务'),
                style: TextStyle(fontSize: 13, color: AppColors.inkTertiary),
              ),
            ),
          )
        else
          for (final task in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: AppMetrics.rowGap),
              child: TaskCard(
                key: ValueKey<String>('folder_task_${task.id}'),
                task: task,
                onComplete: (done) => widget.onComplete(task, done),
                onDelete: () => widget.onDeleteTask(task),
                onEdit: () => widget.onEditTask(task),
              ),
            ),
        const SizedBox(height: 2),
        InkWell(
          key: Key('folder_add_task_$name'),
          borderRadius: AppRadius.control,
          onTap: () {
            Haptics.select();
            widget.onAddTask(name);
          },
          child: Container(
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.surfaceRaised,
              borderRadius: AppRadius.control,
              border: AppColors.showCardBorder
                  ? Border.all(
                      color: AppColors.surfaceBorder,
                      width: AppColors.cardBorderWidth,
                    )
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppIcon(AppIcons.plus, size: 14, color: AppColors.inkSecondary),
                const SizedBox(width: AppGap.gapXs),
                Text(
                  tr('添加'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 新出现的文件夹淡入 + 轻微上移：只有第一次挂载时播一次（220ms）。
class _FolderReveal extends StatelessWidget {
  const _FolderReveal({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: kFolderAnim,
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * 8),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// 文件夹编辑表单的结果。
class FolderDraft {
  const FolderDraft({
    required this.name,
    required this.iconId,
    required this.iconChanged,
  });

  final String name;

  /// 选中的图标 id；null = 自动识别。
  final String? iconId;

  /// 用户这次有没有动过图标（新建时没动过 = 自动识别）。
  final bool iconChanged;
}

/// 新建 / 编辑文件夹的弹层：输入名称时实时自动识别图标，也可以点「换一个」手选。
///
/// 它是公开的，测试可以直接推出来验「输入超市 → 购物类图标」「重命名没手改
/// 图标会重新识别」这些规则。
class FolderEditorSheet extends StatefulWidget {
  const FolderEditorSheet({
    super.key,
    this.initialName = '',
    this.initialIcon,
    this.initialIconChanged = false,
    this.isNew = false,
    this.takenNames = const <String>[],
  });

  final String initialName;

  /// 当前手选的图标（数据库里的值）；null = 自动识别。
  final String? initialIcon;

  /// 新建时如果调用方已经替用户选好图标，就当成「动过」。
  final bool initialIconChanged;

  final bool isNew;

  /// 不能重名：其它已存在的文件夹名（含默认文件夹）。
  final List<String> takenNames;

  @override
  State<FolderEditorSheet> createState() => _FolderEditorSheetState();
}

class _FolderEditorSheetState extends State<FolderEditorSheet> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialName);
  late String _name = widget.initialName;
  late String? _chosen = widget.initialIcon;
  late bool _iconChanged = widget.initialIconChanged;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickIcon() async {
    Haptics.select();
    final effective = _chosen ?? FolderIcons.recognize(_name);
    final picked = await showFolderIconPicker(
      context,
      selected: effective,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _chosen = picked.id;
      _iconChanged = true;
    });
  }

  void _submit() {
    final name = _name.trim();
    if (name.isEmpty) return;
    if (widget.takenNames.contains(name)) {
      Haptics.medium();
      setState(() => _error = tr('已经有同名文件夹'));
      return;
    }
    Navigator.of(context).pop(
      FolderDraft(name: name, iconId: _chosen, iconChanged: _iconChanged),
    );
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    // 预览图标：手选过就用手选的，否则按当前输入的名字实时识别。
    final effectiveIcon = _chosen ?? FolderIcons.recognize(_name);
    final auto = _chosen == null || _chosen!.trim().isEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: GlassSurface(
        radius: AppRadius.sheetRadius,
        color: AppColors.sheetCard,
        topOnly: true,
        elevation: 12,
        shadowColor: Colors.black.withValues(alpha: 0.10),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                Text(
                  widget.isNew ? tr('新建文件夹') : tr('编辑文件夹'),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: AppGap.gapMd),
                TextField(
                  key: const Key('folder_name_field'),
                  controller: _controller,
                  autofocus: widget.isNew,
                  textInputAction: TextInputAction.done,
                  style: TextStyle(fontSize: 15, color: AppColors.ink),
                  decoration: InputDecoration(
                    hintText: tr('文件夹名称'),
                    hintStyle: TextStyle(color: AppColors.inkTertiary),
                    filled: true,
                    fillColor: AppColors.controlFill,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: AppRadius.control,
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: AppRadius.control,
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: AppRadius.control,
                      borderSide: BorderSide(color: AppColors.ink, width: 1.2),
                    ),
                  ),
                  onChanged: (value) => setState(() {
                    _name = value;
                    _error = null;
                  }),
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: AppGap.gapMd),
                Row(
                  children: [
                    Container(
                      key: Key('folder_icon_preview_$effectiveIcon'),
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.controlFill,
                        borderRadius: AppRadius.control,
                        border: Border.all(color: AppColors.surfaceBorder),
                      ),
                      child: Center(
                        child: Icon(
                          FolderIcons.iconFor(effectiveIcon),
                          size: 22,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppGap.gapMd),
                    Expanded(
                      child: Text(
                        auto ? tr('自动识别') : tr('图标'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                    ),
                    TextButton(
                      key: const Key('folder_change_icon'),
                      onPressed: _pickIcon,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.ink,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        tr('换一个'),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppGap.gapSm),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.priorityHigh,
                      ),
                    ),
                  ),
                const SizedBox(height: AppGap.gapLg),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const Key('folder_cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        tr('取消'),
                        style: TextStyle(
                          fontSize: 15,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppGap.gapSm),
                    _PrimaryButton(
                      key: const Key('folder_save'),
                      label: tr('保存'),
                      enabled: _name.trim().isNotEmpty,
                      onTap: _submit,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 黑底白字的主按钮（和设置页那一族一致）。
class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: enabled ? AppColors.ink : AppColors.inkTertiary,
      borderRadius: AppRadius.control,
      child: InkWell(
        borderRadius: AppRadius.control,
        onTap: enabled
            ? () {
                Haptics.medium();
                onTap();
              }
            : null,
        child: Container(
          height: 42,
          constraints: const BoxConstraints(minWidth: 84),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.onInk,
            ),
          ),
        ),
      ),
    );
  }
}


/// 文件夹标题的按压反馈。
///
/// 全局主题把 `splashFactory` 设为 [NoSplash]（扁平风格不要水波），但没有水波
/// 时按住文件夹标题会像「点不动」。这里用轻微的缩放 + 透明度给一个即时反馈。
class _PressableFolder extends StatefulWidget {
  const _PressableFolder({required this.child});

  final Widget child;

  @override
  State<_PressableFolder> createState() => _PressableFolderState();
}

class _PressableFolderState extends State<_PressableFolder> {
  bool _down = false;

  void _set(bool value) {
    if (_down == value || !mounted) return;
    setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? 0.985 : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

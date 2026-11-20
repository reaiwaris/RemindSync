import 'dart:async';

import 'package:flutter/material.dart';

import '../data/preferences.dart';
import '../l10n/app_locale.dart';
import '../model/search.dart';
import '../model/task.dart';
import 'app_icons.dart';
import 'empty_state.dart';
import 'haptics.dart';
import 'task_card.dart';
import 'theme.dart';

/// 顶栏搜索按钮打开的那一页。
///
/// ## 为什么是整页，不是清单页里的一个输入框
///
/// 以前搜索框长在清单页顶部，而清单页和今日页几乎一模一样——于是「搜索」
/// 看起来像清单页的一部分，用户得先想到「切到清单页」才找得到它。
///
/// 现在搜索是**顶栏里的一枚图标**：任何时候点一下就是搜索，整页都是搜索。
/// 搜的是**所有任务**（跨标签），包括做完的——用户搜的是「我做过的事」，
/// 不只是「还欠着的事」。
///
/// ## 这一版的布局
///
/// ```
/// [←]                    ← 一行返回，系统那种箭头，不带圆圈
/// [🔍 搜索框           ]  ← 独占一行，够宽够好点
/// 历史搜索        清空    ← 没输入时才是历史
/// [#工作] [逾期] [买菜]
/// ```
///
/// 返回键单独一行、搜索框在它下面：以前两者挤在同一行，输入框被压到只剩
/// 一半宽度，中文长词一眼看不全。取消按钮也去掉了——左上角那颗返回键做的是
/// 同一件事，留着它只是多一个要读的字。
class TaskSearchScreen extends StatefulWidget {
  const TaskSearchScreen({
    super.key,
    required this.tasks,
    required this.onComplete,
    required this.onDelete,
    required this.onEdit,
    this.onCreate,
  });

  final List<TaskItem> tasks;
  final void Function(TaskItem, bool) onComplete;
  final void Function(TaskItem) onDelete;
  final void Function(TaskItem) onEdit;

  /// 搜不到时「就用这个词新建一条」。
  ///
  /// 搜索的一个常见结局是「原来我还没记这件事」——这时候最顺手的动作是就地
  /// 建一条，而不是退出去、点加号、再把刚才打的字重打一遍。
  final void Function(String title)? onCreate;

  @override
  State<TaskSearchScreen> createState() => _TaskSearchScreenState();
}

class _TaskSearchScreenState extends State<TaskSearchScreen> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// 搜过的词，最近的在前。
  ///
  /// 存在本机偏好里（不进网盘、不参与同步）：这是一台设备上「我刚才找过什么」，
  /// 换设备时不该跟着搬过去。
  List<String> _history = const [];

  /// 输入停下来之后记一条历史。
  ///
  /// 以前只有**按回车**才记。可绝大多数人是边打边看结果、看到就点了，根本不
  /// 会去按回车——于是「历史搜索」一直是空的。现在边打边等：手停 800ms 就
  /// 把当前输入记下来（仍然保留回车那一次，那是主动确认）。
  Timer? _rememberTimer;

  /// 历史的存盘键。
  static const String _historyKey = 'search_history';

  /// 最多留几条。
  ///
  /// 8 条：一屏之内能看全，再多就变成另一份列表要滑了。
  static const int _historyMax = 8;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _rememberTimer?.cancel();
    // 关掉这一页时把最后那句话补记一次：用户打完词、点开一条结果就退出去，
    // 这也算「搜过」。
    _rememberOnExit(_query.text);
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final raw = await PrefsBackend.read(_historyKey);
    if (!mounted) return;
    final items = (raw ?? '')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (items.isEmpty) return;
    setState(() => _history = items.take(_historyMax).toList());
  }

  /// 记一条历史：已经有的挪到最前面，不重复堆。
  ///
  /// **先更新界面，再落盘**：历史是给人看的小事，不该让界面等一次磁盘往返
  /// （写盘在慢设备上能到几十毫秒，那时用户已经点进去了）。
  void _remember(String raw) {
    final word = raw.trim();
    if (word.isEmpty) return;
    final next = <String>[
      word,
      for (final item in _history)
        if (item != word) item,
    ].take(_historyMax).toList();
    setState(() => _history = next);
    unawaited(_persist(next));
  }

  /// 只落盘、不 setState：给 [dispose] 与 [_remember] 用。
  Future<void> _persist(List<String> words) =>
      PrefsBackend.write(_historyKey, words.join('\n'));

  /// 关页面时补记最后那句话（打完词、点开一条结果就退出去，也算「搜过」）。
  void _rememberOnExit(String raw) {
    final word = raw.trim();
    if (word.isEmpty) return;
    final next = <String>[
      word,
      for (final item in _history)
        if (item != word) item,
    ].take(_historyMax).toList();
    unawaited(_persist(next));
  }

  /// 输入变了：重新起一次「停手 800ms 就记」的计时。
  ///
  /// 干等 800ms 而不是每敲一个字记一条：中途那些半截词（「买」「买菜」）
  /// 不该全进历史。
  void _onQueryChanged(String value) {
    setState(() {});
    _rememberTimer?.cancel();
    if (value.trim().isEmpty) return;
    _rememberTimer = Timer(const Duration(milliseconds: 800), () {
      if (!mounted) return;
      _remember(value);
    });
  }

  Future<void> _clearHistory() async {
    Haptics.select();
    setState(() => _history = const []);
    await PrefsBackend.write(_historyKey, '');
  }

  /// 点一下历史 / 快捷词：填进输入框并立刻搜。
  void _useWord(String word) {
    Haptics.select();
    _query.text = word;
    // 光标放到末尾，用户想接着改也顺手。
    _query.selection = TextSelection.collapsed(offset: word.length);
    setState(() {});
    _focus.requestFocus();
  }

  /// 搜出来的那些：没做完的在前（按提醒时间），做完的在后（最近做完的在前）。
  List<TaskItem> _results(String raw) {
    if (raw.isEmpty) return const [];
    final plan = SearchPlan.parse(raw);
    final hits = <TaskItem>[];
    for (final task in widget.tasks) {
      if (!plan.matches(task)) continue;
      // 重复任务投影到当前这一次：不然一条「每天 07:00」会显示成它当初的
      // 起始日（3 月 6 日），看着像一条很久以前就逾期的旧任务。
      hits.add(currentOccurrence(task));
    }
    hits.sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      if (a.done) {
        final aAt = a.completedAt;
        final bAt = b.completedAt;
        if (aAt != null && bAt != null) {
          final byDone = bAt.compareTo(aAt);
          if (byDone != 0) return byDone;
        } else if (aAt != null) {
          return -1;
        } else if (bAt != null) {
          return 1;
        }
      }
      return compareTasksByDue(a, b);
    });
    return hits;
  }

  /// 搜索框里的提示词：从现有标签里挑一个，用户一眼知道「可以按标签搜」。
  String _hint() {
    final tags = <String>[
      for (final task in widget.tasks)
        for (final tag in task.tags)
          if (tag.trim().isNotEmpty) tag.trim(),
    ];
    if (tags.isEmpty) return tr('请输入搜索内容');
    final picked = tags[widget.tasks.length % tags.length];
    return tr('搜索“{tag}”，或搜逾期、今天、已完成', args: {'tag': picked});
  }

  @override
  Widget build(BuildContext context) {
    final raw = _query.text.trim();
    final results = _results(raw);
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _backBar(),
            _searchField(),
            Expanded(child: results.isEmpty ? _empty(raw) : _resultList(results)),
          ],
        ),
      ),
    );
  }

  /// 顶上那一行：只有一颗系统样式的返回箭头。
  ///
  /// 不用 [RoundBackButton]（那是设置页那种带底色的圆钮）：搜索页是「临时
  /// 跳出来的一层」，和系统的搜索页一样，一个裸箭头就够了，别再加一个圆。
  Widget _backBar() {
    return SizedBox(
      height: 48,
      child: Align(
        alignment: Alignment.centerLeft,
        child: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          // arrow_back_rounded 就是 Android 系统返回键的那个形状：一根横线
          // 带一个三角，不是 iOS 的单尖括号。
          icon: Icon(Icons.arrow_back_rounded,
              size: 24, color: AppColors.ink),
          tooltip: tr('返回'),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        ),
      ),
    );
  }

  /// 搜索框：独占一行。
  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.control,
          border: Border.all(color: AppColors.surfaceBorder),
        ),
        child: Row(
          children: [
            Icon(Icons.search_rounded, size: 20, color: AppColors.inkMeta),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                key: const Key('search_field'),
                controller: _query,
                focusNode: _focus,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _onQueryChanged,
                // 敲下回车立刻记：用户主动确认过「我要找这个」，不用再等。
                onSubmitted: (value) {
                  _rememberTimer?.cancel();
                  _remember(value);
                },
                style: TextStyle(fontSize: 15, color: AppColors.ink),
                decoration: InputDecoration(
                  hintText: _hint(),
                  hintStyle:
                      TextStyle(color: AppColors.inkMeta, fontSize: 14.5),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            if (_query.text.isNotEmpty)
              GestureDetector(
                onTap: () {
                  _query.clear();
                  setState(() {});
                  _focus.requestFocus();
                },
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(Icons.close_rounded,
                      size: 18, color: AppColors.inkMeta),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 结果列表。
  Widget _resultList(List<TaskItem> results) {
    final doneCount = results.where((task) => task.done).length;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 4, 16, contentBottomPadding(context)),
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, right: 4, bottom: 10),
          child: Row(
            children: [
              Text(
                tr('找到 {n} 条', args: {'n': '${results.length}'}),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkTertiary,
                ),
              ),
              const Spacer(),
              // 做完的为什么排在后面：写一句话，比让用户自己猜好。
              if (doneCount > 0)
                Text(
                  tr('已完成的排在后面'),
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.inkTertiary,
                  ),
                ),
            ],
          ),
        ),
        for (final task in results)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TaskCard(
              key: ValueKey(task.id),
              task: task,
              onComplete: (done) => widget.onComplete(task, done),
              onDelete: () => widget.onDelete(task),
              onEdit: () => widget.onEdit(task),
            ),
          ),
      ],
    );
  }

  /// 没输入 / 没命中时的样子。
  ///
  /// 没输入时先给「历史搜索」，没有历史就退回三颗快捷词（逾期 / 今天 /
  /// 已完成）——两者都是「不用先想搜什么」的入口。
  Widget _empty(String raw) {
    if (raw.isNotEmpty) {
      return Column(
        children: [
          Expanded(
            child: EmptyState(
              title: tr('还没有该关键词的任务'),
              hint: tr('换个词试试，或者搜「逾期」「今天」。'),
              icon: AppIcons.folderCheck,
            ),
          ),
          // 搜不到最常见的意思是「这件事我还没记」。就地给一颗按钮，省掉
          // 「退出去 → 点加号 → 重新打字」这三步。
          if (widget.onCreate != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: TextButton.icon(
                onPressed: () {
                  Haptics.select();
                  widget.onCreate!(raw);
                },
                icon: Icon(Icons.add_rounded, size: 18, color: AppColors.ink),
                label: Text(
                  tr('新建「{title}」', args: {'title': raw}),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      children: [
        if (_history.isNotEmpty) ...[
          Row(
            children: [
              Text(
                tr('历史搜索'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkTertiary,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: _clearHistory,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: Text(
                    tr('清空'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkTertiary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final word in _history)
                _wordChip(
                  word,
                  onTap: () => _useWord(word),
                  trailing: Icons.history_rounded,
                ),
            ],
          ),
          const SizedBox(height: 22),
        ],
        Text(
          tr('可以搜这些'),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.inkTertiary,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            // 填进去的是**翻译后的那个词**：搜索的意图词表认得每种语言的写法
            // （见 [SearchPlan]），所以在英文/日文界面里点下去也真的搜得出东西。
            for (final word in [tr('逾期'), tr('今天'), tr('已完成')])
              _wordChip(word, onTap: () => _useWord(word)),
          ],
        ),
      ],
    );
  }

  /// 一颗可点的词片：历史项带一个时钟图标，快捷词不带。
  Widget _wordChip(String word,
      {required VoidCallback onTap, IconData? trailing}) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.surfaceBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (trailing != null) ...[
              Icon(trailing, size: 14, color: AppColors.inkMeta),
              const SizedBox(width: 5),
            ],
            Text(
              word,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppColors.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

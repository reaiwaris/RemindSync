import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';
import '../data/preferences.dart';
import '../l10n/app_locale.dart';
import '../model/search.dart';
import '../model/task.dart';
import 'adaptive.dart';
import 'background.dart';
import 'app_icons.dart';
import 'empty_state.dart';
import 'swipe_coordinator.dart';
import 'task_card.dart';
import 'theme.dart';

/// 某一天这条任务的「实例」：dueAt 换成当天（保留原来的时分），
/// 完成状态按那一天判定。
///
/// 以前日历直接拿原始的 dueAt 渲染，于是「每天」的任务在今天之后的所有实例
/// 都会被算成逾期——因为它们的 dueAt 是过去的时间。
TaskItem occurrenceOf(TaskItem task, DateTime day) {
  if (task.repeat == RepeatRule.none) return task;
  final due = task.dueAt;
  final at = due == null
      ? null
      : DateTime(day.year, day.month, day.day, due.hour, due.minute);
  final done = isCompletedOn(task, day);
  return task.copyWith(
    dueAt: at,
    done: done,
    completedAt: done ? at : null,
    clearCompletedAt: !done,
  );
}


/// The Lists screen.
///
/// Search field, a row of list chips, then the tasks of the selected list grouped
/// the same way the Today screen groups them. Search narrows the current list in
/// place rather than jumping to a separate screen — on a phone that is the
/// difference between refining what you are looking at and losing your place.
class ListsScreen extends StatefulWidget {
  const ListsScreen({
    super.key,
    required this.tasks,
    required this.lists,
    this.onComplete,
    this.onDelete,
    this.onEdit,
    this.heading,
    this.includeToday = false,
    this.columnMajor = false,
    this.showSearch = true,
    this.onRefresh,
  });

  final List<TaskItem> tasks;
  final List<String> lists;
  final void Function(TaskItem, bool)? onComplete;
  final void Function(TaskItem)? onDelete;
  /// 打开编辑页；第二个参数是「在日历里看的是哪一天」。
  final void Function(TaskItem)? onEdit;

  /// 平板三栏左栏的标题（「清单」）。
  ///
  /// 清单页自己不需要再写一遍标题，所以空着就不画——这个参数只给左栏那块
  /// 清单板块用，手机上的清单页一个像素都不变。
  final String? heading;

  /// 也把「今日」那一组列出来。
  ///
  /// 右栏已经是今日页时保持 false：同一张卡不该一屏出现两次（桌面端也是这么
  /// 分的）。日历 / 清单 tab 上右栏不是今日页，才把今日接回左栏。
  final bool includeToday;

  /// 两列分组按「先填满左列，再填右列」排。
  ///
  /// 左栏清单板块要的是「逾期 → 今日 → 近三日 | 近七日 → 近十五日」，
  /// 一列读下来是从近到远；清单页保持原来的「成对一行」，那边每组长短不一，
  /// 成对排更齐。
  final bool columnMajor;

  /// 画不画搜索框。
  ///
  /// 平板三栏里这块可能被放进右栏：屏幕上一旦出现两个搜索框，用户分不清
  /// 打进去的字会筛哪一边。所以右栏那份不画搜索，搜索只留在左栏。
  /// 手机 / 竖屏只有一份，默认 true，行为不变。
  final bool showSearch;

  /// 往下拉的时候去网盘上取一次数据。
  ///
  /// 定时轮询去掉之后，「另一台设备的改动」只能靠用户自己伸手要：下拉刷新是
  /// 唯一一个「现在就去拿」的动作。为空时不包下拉手势（平板三栏的副面板）。
  final Future<void> Function()? onRefresh;

  @override
  State<ListsScreen> createState() => _ListsScreenState();
}

class _ListsScreenState extends State<ListsScreen> {
  int _selected = 0;
  final TextEditingController _query = TextEditingController();

  @override
  void didUpdateWidget(covariant ListsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 删除最后一条带某标签的任务之后，标签筛选会少一项。停在被删掉的那一格
    // 就会越界（`widget.lists[_selected]` 抛 RangeError），回到「全部」。
    if (_selected >= widget.lists.length) _selected = 0;
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }


  /// 搜索框里的提示词：从现有标签里挑一个，用户一眼知道「可以按标签搜」。
  ///
  /// 用列表长度取模，保证同一屏里稳定，不会每帧跳来跳去。
  String _searchHint() {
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
    // 筛选维度现在是标签（清单已经移除）。第一个选项是「全部」。
    final tagName = widget.lists[_selected];
    final raw = _query.text.trim();

    // 搜索时跨全部标签：输入关键词就是想找那条任务，不该被当前标签挡住。
    final searching = raw.isNotEmpty;
    final plan = searching ? SearchPlan.parse(raw) : null;

    final List<TaskItem> visible;
    if (searching) {
      // 搜索有两件事和列表不一样：
      //  1. **已完成的也算数**——用户搜的是「我做过的事」，不是「还欠着的事」；
      //     卡片自己会画成划线的样式（和已完成清单一样）。
      //  2. 重复任务投影到当前这一次：不然一条「每天 07:00」会显示成它当初
      //     的起始日（3 月 6 日），看着像一条很久以前就逾期的旧任务。
      visible = <TaskItem>[];
      for (final task in widget.tasks) {
        if (!plan!.matches(task)) continue;
        visible.add(currentOccurrence(task));
      }
    } else {
      visible = widget.tasks.where((task) {
        if (task.done) return false;
        if (_selected > 0 && !task.tags.contains(tagName)) return false;
        return true;
      }).toList();
    }

    // 搜索时平铺：分组只覆盖「逾期 / 今日 / 近三日 / 近七日」，
    // 没有截止时间的命中项会因此消失——搜出来的结果必须全都看得见。
    final groups = searching
        // 搜出来的结果直接平铺：再顶一个「搜索结果」标题是多余的。
        // 未完成的在前（按提醒时间排），已完成的在后（最近做完的在前）。
        ? <TaskGroup>[TaskGroup('', _sortedSearchResults(visible))]
        // 清单页：逾期 → 近三日 → 近七日 → 近十五日（今天的事在今日页）。
        // 平板左栏把「今日」也接进来（includeToday），那几组是首页那一页的事。
        : groupTasks(visible, hideToday: !widget.includeToday);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.heading != null)
          Padding(
            // 和下面的搜索框对齐：左 20、上 16，标题行下面留 2dp 就够——
            // 搜索框自己还有一段上边距，两块加起来才是 16。
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 2),
            child: Text(widget.heading!, style: AppText.pageTitle),
          ),
        // 一整行搜索框，宽度全给它；边框取消，颜色/圆角和清单卡片一致。
        if (widget.showSearch)
          Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 46,
                padding: const EdgeInsets.only(left: 14, right: 4),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: AppRadius.card,
                  border: Border.all(color: AppColors.surfaceBorder),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _query,
                        textInputAction: TextInputAction.search,
                        // 键盘上的「完成/搜索」和右边图标都能立即搜。
                        onSubmitted: (_) => setState(() {}),
                        onChanged: (_) => setState(() {}),
                        style: TextStyle(fontSize: 15, color: AppColors.ink),
                        decoration: InputDecoration(
                          // 提示词用现有标签里的一个：用户一眼看到能搜什么。
                          hintText: _searchHint(),
                          hintStyle: TextStyle(
                              color: AppColors.inkMeta, fontSize: 15),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() {}),
                      icon: Icon(Icons.search_rounded,
                          size: 21, color: AppColors.inkMeta),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        Expanded(
          // Swipe left/right anywhere on the list to move to the next list, the same
          // gesture the calendar uses for months. A drag that starts on a card is
          // claimed by the card's own swipe (complete / delete) first.
          child: GestureDetector(
            onHorizontalDragEnd: _onSwipeList,
            child: SwipeResetOnScroll(
              child: _withRefresh(
                ListView(
                  // 有下拉刷新时必须保持「可滚动」，否则列表装得下内容时
                  // 手指拉不动，RefreshIndicator 永远收不到手势。
                  physics: widget.onRefresh == null
                      ? const ClampingScrollPhysics()
                      : const AlwaysScrollableScrollPhysics(
                          parent: ClampingScrollPhysics(),
                        ),
                  padding: EdgeInsets.fromLTRB(
                      16, 14, 16, contentBottomPadding(context)),
                  children: [
                    if (visible.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 40),
                        child: EmptyState(
                          // 搜索没命中时说的是「没有这条」，不是「这里还没有任务」。
                          title: searching
                              ? tr('还没有该关键词的任务')
                              : tr('这里还没有任务'),
                          hint: tr('轻触右下角的加号添加一条。'),
                          icon: AppIcons.folderCheck,
                        ),
                      ),
                    _groupBlocks(context, groups),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }


  /// 搜索结果的先后：没做完的在前（按提醒时间，早的在前），做完的在后
  /// （最近做完的在前）。
  ///
  /// 已完成的那条也要出现在结果里——用户搜的是「我做过的事」，卡片自己会
  /// 画成划线的样式。
  List<TaskItem> _sortedSearchResults(List<TaskItem> tasks) {
    final sorted = List<TaskItem>.of(tasks);
    sorted.sort((a, b) {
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
    return sorted;
  }

  /// 下拉刷新：只有外层给了 [onRefresh] 才包这一层。
  ///
  /// 用了和今日页一样的参数（黑指示器、画布底色），两处的手感一致。
  Widget _withRefresh(Widget list) {
    final refresh = widget.onRefresh;
    if (refresh == null) return list;
    return RefreshIndicator(
      onRefresh: refresh,
      color: AppColors.ink,
      backgroundColor: AppColors.canvas,
      displacement: 28,
      child: list,
    );
  }


  /// 分组排布：手机一条竖列；平板**这块面板真的够宽**时两列并排。
  ///
  /// 判据是这块列表自己的宽度，不是整屏宽：三栏的左栏约占 3/5（1024 屏上
  /// 只剩 545），右栏只有 2/5（1024 屏上 363）。用整屏宽判断会把卡片压到
  /// 二百出头，标题截断、元信息行溢出。
  Widget _groupBlocks(BuildContext context, List<TaskGroup> groups) {
    Widget block(TaskGroup group) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 「今日」也带标题：清单页本来就没有这一组（hideToday），
          // 只有平板左栏那块清单板块把今日接进来（includeToday），
          // 那时它和别的组一样需要一个标题。
          if (group.label.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 6, bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(group.label, style: AppText.groupHeader),
                  const SizedBox(width: 8),
                  Text(
                    '${group.tasks.length}',
                    style: AppText.groupHeader
                        .copyWith(color: AppColors.inkTertiary, fontSize: 14),
                  ),
                ],
              ),
            ),
          for (final task in group.tasks)
            Padding(
              // 行的 key 让「删掉中间一条」时后面的行按 id 重新配对，
              // 而不是按位置继承被删那张卡片的退场状态。
              key: ValueKey('task_row_${task.id}'),
              padding: const EdgeInsets.only(bottom: 10),
              child: TaskCard(
                // 稳定的 key：删除后列表重建，Flutter 按任务 id 匹配 State，
                // 不会把上一张卡「已删除 / 零高度」的状态套到下面那条上。
                key: ValueKey(task.id),
                task: task,
                onComplete: (done) => widget.onComplete?.call(task, done),
                onDelete: () => widget.onDelete?.call(task),
                onEdit: () => widget.onEdit?.call(task),
              ),
            ),
        ],
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      final twoColumns =
          AppLayout.of(context).twoColumnsIn(constraints.maxWidth);
      if (!twoColumns) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final group in groups) block(group)],
        );
      }

      // 左栏清单板块：先填满左列再填右列。逾期 / 今日 / 近三日 一列，
      // 近七日 / 近十五日 一列——从上往下读就是从近到远，不用在两列之间跳。
      if (widget.columnMajor) {
        final half = (groups.length + 1) ~/ 2;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final group in groups.take(half)) block(group)],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final group in groups.skip(half)) block(group)],
              ),
            ),
          ],
        );
      }

      final rows = <Widget>[];
      for (var i = 0; i < groups.length; i += 2) {
        if (i + 1 >= groups.length) {
          rows.add(block(groups[i]));
          continue;
        }
        rows.add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: block(groups[i])),
              const SizedBox(width: 14),
              Expanded(child: block(groups[i + 1])),
            ],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      );
    });
  }

  /// Move to the previous/next list. Stops at the ends rather than wrapping: a wrap
  /// makes it impossible to tell whether a swipe was ignored or wrapped.
  void _onSwipeList(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -200 && _selected < widget.lists.length - 1) {
      Haptics.select();
      setState(() => _selected++);
    } else if (velocity > 200 && _selected > 0) {
      Haptics.select();
      setState(() => _selected--);
    }
  }
}

/// 平板三栏里，左「月历」和右「当天清单」分别是两个 [CalendarScreen] 实例。
///
/// 两块面板各画一半，但「看的是哪个月、哪一天」必须是同一份：点左边哪天，
/// 右边立刻换成那天的清单。所以这份状态寄存在外面，两边都读写它。
///
/// 手机上是整页一个实例，用不着它——那时 [CalendarScreen.link] 为空，
/// 状态还在自己的 State 里，行为一点没变（现有测试也全走那条路）。
class CalendarLink extends ChangeNotifier {
  CalendarLink({DateTime? month, DateTime? selected})
      : _month =
            month ?? DateTime(DateTime.now().year, DateTime.now().month, 1),
        _selected = selected ?? DateTime.now();

  DateTime _month;
  DateTime _selected;

  DateTime get month => _month;
  DateTime get selected => _selected;

  /// 只有年月变了才通知：格子只关心是哪个月，改日不该让月历重画一遍。
  set month(DateTime value) {
    if (value.year == _month.year && value.month == _month.month) return;
    _month = value;
    notifyListeners();
  }

  set selected(DateTime value) {
    if (value.year == _selected.year &&
        value.month == _selected.month &&
        value.day == _selected.day) {
      return;
    }
    _selected = value;
    notifyListeners();
  }
}

/// 这个 [CalendarScreen] 画整页，还是只画三栏里的那一块。
enum CalendarPart {
  /// 手机 / 平板竖屏：月历 + 当天清单，一页里从上到下排。
  full,

  /// 三栏的左栏：月标题 + 月历。
  month,

  /// 三栏的右栏：当天头条 + 当天清单。
  day,
}

/// The Calendar screen: month navigation and a seven-column grid.
///
/// The design shows the header and leaves the grid to be filled; this is that grid.
/// Days with work carry dots, today is marked, and picking a day lists what is on
/// it underneath — the same interaction as the system calendar the user pointed at.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({
    super.key,
    required this.tasks,
    this.onComplete,
    this.onDelete,
    this.onEdit,
    this.onAddAt,
    this.onSaveEdit,
    this.part = CalendarPart.full,
    this.link,
  });

  final List<TaskItem> tasks;

  /// Completing from the day list, same as the other screens.
  ///
  /// 带一个可选 [day]：勾的是哪一天，完成记录就落在哪一天。
  final void Function(TaskItem, bool, {DateTime? day})? onComplete;

  /// Deleting from the day list — the card plays its dissolve before the task goes.
  final void Function(TaskItem)? onDelete;

  /// 打开编辑页；第二个参数是「在日历里看的是哪一天」。
  final void Function(TaskItem task, DateTime? day)? onEdit;

  /// 直接保存一条改过的任务（用于「只跳过重复里的某一天」）。
  final void Function(TaskItem)? onSaveEdit;
  final void Function(DateTime)? onAddAt;

  /// 画整页还是只画半块（平板三栏）。默认整页，手机上的行为不变。
  final CalendarPart part;

  /// 和另一块面板共享的「哪个月、哪一天」。为空时状态在自己身上。
  final CalendarLink? link;

  @override
  CalendarScreenState createState() => CalendarScreenState();
}

class CalendarScreenState extends State<CalendarScreen>
    with TickerProviderStateMixin {
  /// 没有共享状态时自己记的月和日（手机上的整页）。
  late DateTime _ownMonth =
      DateTime(DateTime.now().year, DateTime.now().month, 1);

  /// The day in focus: the week that is kept when the grid rolls up, and the day
  /// whose tasks are listed underneath it.
  late DateTime _ownSelected = DateTime.now();

  /// 三栏里左右两块面板共用的那份状态；为空表示自己记。
  CalendarLink? _link;

  /// 这块面板的宽度。
  ///
  /// 翻页时邻页的位移、网格里那颗选中圆，都得按**面板自己的宽度**算：
  /// 三栏的右栏只有整屏的 2/5，用整屏宽算的话邻页会被推到面板外面去。
  double _width = 0;

  DateTime get _month => _link?.month ?? _ownMonth;

  set _month(DateTime value) {
    final link = _link;
    if (link != null) {
      link.month = value;
    } else {
      _ownMonth = value;
    }
  }

  DateTime get _selected => _link?.selected ?? _ownSelected;

  set _selected(DateTime value) {
    final link = _link;
    if (link != null) {
      link.selected = value;
    } else {
      _ownSelected = value;
    }
  }

  /// How far the grid has opened or closed: 0 = the whole month, 1 = one week.
  ///
  /// This used to be the scroll offset of the whole page, which tied three things
  /// together that have nothing to do with each other: a day with three tasks
  /// rolled the month up as a side effect of being scrolled, a day with nothing
  /// on it could still be scrolled, and the month/week switch was a side effect
  /// of looking at the list. Now the grid is a box between the two bars that
  /// opens and closes under the finger, and the list below scrolls by itself —
  /// or does not scroll at all when it is short.
  late final AnimationController _collapseAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );

  /// How open the grid was when the vertical drag started, so the grid can
  /// follow the finger from wherever it was.
  double _collapseDragStart = 0;

  /// How far the finger has travelled during that drag.
  double _collapseDragDy = 0;

  /// 当天的清单够不够长，长到需要自己滚动。
  ///
  /// 只是「有没有溢出」这一个事实。要不要把竖向手势交给清单，还得看月份：
  /// 月份展开着的时候整页的竖拉都属于折叠，清单只有折成一周之后才自己滚。
  bool _dayListScrolls = false;

  /// 手指正从清单顶端往下拉——这一次拉是要把月份拉回来。
  ///
  /// 拉到一半就算数：继续拉也不会更开，松手就落在月视图上。
  bool _dayPulling = false;

  /// The horizontal page slide of the grid: a month in the month view, a week in
  /// the week view.
  double _slideDx = 0;
  int _slideStep = 0;

  /// The period the grid is sliding to when the slide is not a plain swipe.
  ///
  /// Changing the day can move the grid into another month, and then the
  /// neighbour that slides in is the month of that day — not "the month after
  /// this one".
  DateTime? _slideTarget;

  late final AnimationController _slideAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<double>? _slideAnimation;

  /// The horizontal slide of the day's list: it moves one day at a time, and the
  /// grid above follows the day that comes in.
  double _dayDx = 0;
  int _dayStep = 0;
  late final AnimationController _dayAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<double>? _dayAnimation;

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    _link?.addListener(_onLinkChanged);
    _slideAnim.addListener(() {
      final animation = _slideAnimation;
      if (animation != null && mounted) {
        setState(() => _slideDx = animation.value);
      }
    });
    _dayAnim.addListener(() {
      final animation = _dayAnimation;
      if (animation != null && mounted) {
        setState(() => _dayDx = animation.value);
      }
    });
    _collapseAnim.addListener(_onCollapseTick);
  }

  @override
  void didUpdateWidget(CalendarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.link != widget.link) {
      oldWidget.link?.removeListener(_onLinkChanged);
      _link = widget.link;
      _link?.addListener(_onLinkChanged);
    }
  }

  /// 另一块面板换了月或日：这边跟着重画（两边共用同一份 [CalendarLink]）。
  void _onLinkChanged() {
    if (!mounted) return;
    setState(() {});
  }

  /// 折叠动画越过一半的那一刻，页面的「竖向手势归谁」就换了人。
  ///
  /// 网格自己是用 AnimatedBuilder 跟着动画走的，清单不是：它只关心一个开关——
  /// 月份展开时它不滚，折成一周之后它才滚。不过半的时候不用重建，过一半的那一
  /// 帧重建一次就够。
  bool _wasWeekMode = false;

  void _onCollapseTick() {
    final week = _weekMode;
    if (week == _wasWeekMode || !mounted) return;
    _wasWeekMode = week;
    setState(() {});
  }

  /// 中文星期（用作稳定的顺序表）；显示时走 [tr]。
  static const _weekdayLabels = ['一', '二', '三', '四', '五', '六', '日'];

  /// 星期几是一周的第一天。设置里可以改成周日开头。
  static int get _weekStartDay =>
      AppPrefs.weekStartsOnMonday ? DateTime.monday : DateTime.sunday;

  /// 星期标签按当前的首日重新排一遍，并翻译成当前语言。
  static List<String> get _orderedWeekdayLabels {
    final offset = _weekStartDay - DateTime.monday;
    return [
      for (var i = 0; i < 7; i++) tr(_weekdayLabels[(i + offset) % 7]),
    ];
  }

  // The grid is a plain box between the two bars: it opens to the whole month and
  // closes to a single week, and the height it takes is the height it is given.
  static const double _weekdayRow = 25;
  static const double _phoneRowHeight = 61;

  /// 单元格高度：平板上给得高一点（宽屏里 61dp 的格子显得扁），
  /// 手机保持原样——所有以 61 为基准的间距都是照着手机屏调的。
  double get _rowHeight =>
      AppLayout.of(context).isTablet ? 74 : _phoneRowHeight;

  /// 整月（6 周）展开时网格的高度。手机上沿用原来调好的 400。
  double get _expandedExtent =>
      AppLayout.of(context).isTablet ? _weekdayRow + 6 * 74 : 400;

  /// 折到一周时的高度：星期行 + 一周。手机上沿用原来的 92。
  double get _collapsedExtent =>
      AppLayout.of(context).isTablet ? _weekdayRow + 74 + 6 : 92;

  /// The height of the month title above the grid.
  static const double _titleExtent = 56;

  /// How much the grid has to shrink to become a single week.
  double get _collapseDistance => _expandedExtent - _collapsedExtent;

  /// The height of the day headline: the divider plus the row that names the
  /// day and holds the add button.
  static const double _headlineExtent = 44;

  @override
  void dispose() {
    _link?.removeListener(_onLinkChanged);
    _collapseAnim.dispose();
    _slideAnim.dispose();
    _dayAnim.dispose();
    super.dispose();
  }

  /// How far the grid has rolled up: 0 = the whole month, 1 = a single week.
  double get _collapseT => _collapseAnim.value;

  /// Once the grid has rolled up into a week the screen shows a week rather than a
  /// month, so a swipe changes the week instead of the month.
  bool get _weekMode => _collapseT > 0.5;

  /// 当天清单要不要自己滚。
  ///
  /// 整页时只有把月份折成一周之后才滚（那一下竖拉先属于折叠）；三栏里单独
  /// 画当天清单时（part = day）没有月历可折，清单直接自己滚。
  bool get _dayScrolls =>
      widget.part == CalendarPart.day || _weekMode && _dayListScrolls;

  /// The 42 cells of a month grid: six weeks starting on the Monday on or before
  /// the first, so the height of the grid does not jump between months.
  List<DateTime> _monthCells(DateTime month) {
    final leading = (month.weekday - _weekStartDay) % 7;
    final start = month.subtract(Duration(days: leading));
    return List.generate(
        42, (i) => DateTime(start.year, start.month, start.day + i));
  }

  /// The first day of the week a day belongs to.
  DateTime _weekStart(DateTime day) =>
      day.subtract(Duration(days: (day.weekday - _weekStartDay) % 7));

  /// Which of the six week rows holds the week of [day]; the collapsed header shifts
  /// the grid up by this many rows so the week you are looking at is the one kept.
  /// The row is counted in the grid of [gridMonth], which is the grid on screen.
  int _weekRow(DateTime day, [DateTime? gridMonth]) {
    final month = gridMonth ?? DateTime(day.year, day.month, 1);
    final cells = _monthCells(month);
    final index = cells.indexWhere((cell) => _isSameDay(cell, _weekStart(day)));
    return index < 0 ? 0 : index ~/ 7;
  }

  /// The day one month away, keeping the day of the month where the month allows it.
  DateTime _shiftedByMonth(DateTime day, int step, DateTime from) {
    final target = DateTime(from.year, from.month + step, 1);
    final lastDay = DateTime(target.year, target.month + 1, 0).day;
    return DateTime(
        target.year, target.month, day.day > lastDay ? lastDay : day.day);
  }

  /// The day one period away: a week when the screen shows a week, a month when it
  /// shows a month. In the month view the month on screen is the one that moves, so
  /// a swipe always leaves the grid on the neighbouring month.
  DateTime _shiftedDay(DateTime day, int step) {
    if (_weekMode) return day.add(Duration(days: 7 * step));
    return _shiftedByMonth(day, step, _month);
  }

  /// 某一天要显示的清单卡片。
  ///
  /// 用 [occursOn]（会展开重复规则）而不是直接比 dueAt：日历上的小圆点一直
  /// 是按 occursOn 算的，卡片却只认原定那一天，于是「每天」的任务有圆点、
  /// 点进去却没有卡片——两处用的必须是同一套判断。
  /// 这一天要显示的清单：**未完成的在前，已完成的在后**。
  ///
  /// 已完成的那一条不会从日历里消失（那是用户的历史），只是排在后面并画成
  /// 灰色划线。重复任务的「完成」按天记录，所以这里用 isCompletedOn 判断。
  ///
  /// 每一段内部按提醒时间排（没设时间的最后，同一时刻按标题）——排序只改
  /// 段内先后，不能把已完成的那条混进未完成中间。
  List<TaskItem> _tasksOn(DateTime day) => sortCalendarDayTasks(
        widget.tasks.where((task) => occursOn(task, day)),
        day,
      );

  /// 删除某一天的条目。
  ///
  /// 重复任务只删「那一天」：以前这里直接调 onDelete，把整条任务删了，
  /// 于是所有重复一起消失——用户明确报过这个问题。
  Future<void> _deleteOn(DateTime day, TaskItem task) async {
    if (task.repeat == RepeatRule.none) {
      widget.onDelete?.call(task);
      return;
    }
    final key =
        '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    if (task.skippedDays.contains(key)) return;
    final skipped = [...task.skippedDays, key];
    widget.onSaveEdit?.call(task.copyWith(skippedDays: skipped));
  }

  /// The vertical drag on the grid switches between the month and the week.
  ///
  /// The grid has two states, not a continuum: the whole month, or one week.
  /// Whatever happens in between is only what the finger sees while it moves — so
  /// the grid leans into the drag and then settles into the other state. There is
  /// no half-open grid to get stuck in.
  void _onCollapseStart(DragStartDetails details) {
    _collapseAnim.stop();
    _collapseDragStart = _collapseT;
    _collapseDragDy = 0;
  }

  void _onCollapseUpdate(DragUpdateDetails details) {
    _collapseDragDy += details.delta.dy;
    // The grid leans into the drag, but only a little: the switch itself happens
    // when the finger leaves the glass.
    //
    // 方向说了算：往下拉是把月份拉回来，往上推是把它折起来。
    final lean = (-_collapseDragDy / _collapseDistance).clamp(-0.2, 0.2);
    final next = (_collapseDragStart + lean).clamp(0.0, 1.0);
    if ((next - _collapseT).abs() < 0.001) return;
    setState(() => _collapseAnim.value = next);
  }

  void _onCollapseEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final decided = _collapseDragDy.abs() > 40 || velocity.abs() > 400;
    if (!decided) {
      // Too small to read as a decision: the grid goes back to where it was.
      _collapseAnim.animateTo(_collapseDragStart,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic);
      return;
    }
    // 方向说了算，不是「反着来」：往下拉展开成月视图，往上推折起来。
    // 已经那样了就什么都不做——折起来之后再往上推，不该又弹回月视图；
    // 月视图已经开着的时候再往下拉，也不该动。
    final direction = _collapseDragDy != 0 ? _collapseDragDy : velocity;
    final target = direction > 0 ? 0.0 : 1.0;
    if ((target - _collapseDragStart).abs() < 0.01) {
      _collapseAnim.animateTo(_collapseDragStart,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic);
      return;
    }
    Haptics.select();
    _collapseAnim.animateTo(target,
        duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    // 三栏里一块面板的宽度不是整屏宽：翻页动画的位移、网格里那颗选中圆，
    // 都要按面板自己的宽度算，否则邻页会被推出面板、圆也会偏到格子外面。
    return LayoutBuilder(builder: (context, constraints) {
      _width = constraints.maxWidth;
      return _buildPane(context);
    });
  }

  Widget _buildPane(BuildContext context) {
    // 三栏：一块面板塞不下整页，所以左栏只画月历、右栏只画当天清单。
    // 两边共用 [CalendarLink]，点左边的日子，右边的清单立刻跟着换。
    if (widget.part == CalendarPart.month) {
      // 月标题 + 整月网格。外面套一层可滚动：600dp 高的平板上「标题 + 六周」
      // 可能比面板还高，不套的话最后一行会被裁掉、调试时还会报溢出。
      // 能装下的时候它一动不动，滚动条也不会出现。
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _monthTitle(),
            _gridRegion(),
          ],
        ),
      );
    }
    if (widget.part == CalendarPart.day) {
      // 单画当天这一块：没有月历可折叠，竖向手势全部归清单自己。
      return Column(
        children: [
          _dayHeadline(),
          Expanded(child: _dayRegion()),
        ],
      );
    }
    // The calendar is three bands and a list: the month title, the grid between
    // the two bars, the day's headline, and the day's list. Nothing scrolls the
    // page as a whole any more — the grid opens and closes under the finger, and
    // the list below scrolls by itself, and only when it has more to show than
    // the screen can hold.
    //
    // 折叠的手势挂在整页上，不是只挂在网格那一条：手指落在标题、网格、头条、
    // 列表下面的空白处，上下拉都能把月份折起来。
    final layout = AppLayout.of(context);
    if (layout.calendarTwoPane) {
      // 平板：左月历、右当天清单并排。这样一屏能同时看到「这个月」和
      // 「这一天要做什么」，不用来回切换，也把宽屏用满了。
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 5,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragStart: _onCollapseStart,
              onVerticalDragUpdate: _onCollapseUpdate,
              onVerticalDragEnd: _onCollapseEnd,
              child: Column(
                children: [
                  _monthTitle(),
                  _gridRegion(),
                  const Spacer(),
                ],
              ),
            ),
          ),
          Container(width: 1, color: AppColors.divider),
          Expanded(
            flex: 4,
            child: Column(
              children: [
                _dayHeadline(),
                Expanded(child: _dayRegion()),
              ],
            ),
          ),
        ],
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _onCollapseStart,
      onVerticalDragUpdate: _onCollapseUpdate,
      onVerticalDragEnd: _onCollapseEnd,
      child: Column(
        children: [
          _monthTitle(),
          _gridRegion(),
          _dayHeadline(),
          Expanded(child: _dayRegion()),
        ],
      ),
    );
  }

  /// The month grid: the band between the two bars.
  ///
  /// Its height is the height it is given — the whole month, or a single week —
  /// and the finger decides which one it is. Horizontally it is still a page
  /// slide: a swipe moves to the neighbouring month, or to the neighbouring week
  /// when the grid is closed.
  Widget _gridRegion() {
    final neighbour = _neighbourPeriod();
    return AnimatedBuilder(
      animation: _collapseAnim,
      builder: (context, _) {
        final t = _collapseT;
        final height = _expandedExtent - _collapseDistance * t;
        return SizedBox(
          key: const Key('calendar_grid'),
          height: height,
          child: ClipRect(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              // 左右：换月（周视图里换周）。上下交给整页那颗手势去折叠。
              onHorizontalDragStart: _onSlideStart,
              onHorizontalDragUpdate: _onSlideUpdate,
              onHorizontalDragEnd: _onSlideEnd,
              child: _MonthGrid(
                month: _month,
                selected: _selected,
                cells: _monthCells(_month),
                selectedRow: _weekRow(_selected, _month),
                weekMode: _weekMode,
                collapseT: t,
                slideDx: _slideDx,
                slideStep: _slideStep,
                neighbour: neighbour,
                neighbourSelection: _slideTarget,
                weekdayLabels: _orderedWeekdayLabels,
                tasks: widget.tasks,
                rowHeight: _rowHeight,
                weekdayRow: _weekdayRow,
                width: _width,
                onSelect: (day) => setState(() => _selected = day),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The day's list: a scrolling area of its own.
  ///
  /// A day with three tasks has nothing to scroll, so the screen stays exactly
  /// where it is; a day with thirty tasks scrolls without touching the grid
  /// above. Swiping left or right moves one day at a time, and the grid above
  /// follows the day that comes in.
  ///
  /// 左右切换挂在整个下半块上——包括列表下面的那段留白——所以只要手指落在日历
  /// 下面的任何地方，横着划都能换天。
  Widget _dayRegion() {
    // 翻页位移只用**这块面板**的宽度：三栏右栏只有整屏的 2/5，
    // 拿整屏宽当步长会把邻页推到面板外面去。
    final width = _width;
    final neighbour = _dayStep == 0
        ? null
        : _selected.add(Duration(days: _dayStep));
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onDayDragStart,
      onHorizontalDragUpdate: _onDayDragUpdate,
      onHorizontalDragEnd: _onDayDragEnd,
      child: ClipRect(
        // 底下那一截留白不算在清单的视野里：清单要用满整个下半块，
        // 否则月份展开的时候清单只剩一条缝，得先折叠才看得见东西。
        // 底部栏那一条由清单自己垫在末尾——跟别的列表一个做法。
        child: Transform.translate(
          offset: Offset(_dayDx, 0),
          child: Stack(
            key: const Key('calendar_day_region'),
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: _dayPage(_selected)),
              if (neighbour != null)
                Positioned(
                  left: _dayStep * width,
                  top: 0,
                  width: width,
                  bottom: 0,
                  child: _dayPage(neighbour),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The headline of the day: the date, how many tasks it holds and the add button.
  /// It is pinned, so it survives the collapse of the month above it.
  Widget _dayHeadline() {
    final width = _width;
    // The headline names the day, so it follows whichever slide is running: the
    // grid sliding over to the next month, or the list sliding to the next day.
    final slideStep = _slideStep != 0 ? _slideStep : _dayStep;
    final slideDx = _slideStep != 0 ? _slideDx : _dayDx;
    final neighbourDay = _slideStep != 0
        ? _shiftedDay(_selected, _slideStep)
        : (_dayStep != 0 ? _selected.add(Duration(days: _dayStep)) : null);
    return Container(
      // The height matches the sliver exactly: a pinned header that paints less than
      // it claims is a layout error.
      height: _headlineExtent,
      color: AppColors.canvas,
      child: GestureDetector(
        // The headline belongs to the day's block: swiping it moves the day just
        // like swiping the list under it does.
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _onDayDragStart,
        onHorizontalDragUpdate: _onDayDragUpdate,
        onHorizontalDragEnd: _onDayDragEnd,
        child: Transform.translate(
          offset: Offset(slideDx, 0),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              _headlineRow(_selected),
              if (neighbourDay != null)
                Positioned(
                  left: slideStep * width,
                  top: 0,
                  width: width,
                  child: _headlineRow(neighbourDay),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// One headline: the day it belongs to, how much is on it and the add button.
  Widget _headlineRow(DateTime day) {
    final tasks = _tasksOn(day);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 有背景时只把线「透明化」，高度照留：删掉它会让下面的列表整体
        // 上移一点，看起来像 padding 莫名变大了。
        Divider(
          height: 20,
          thickness: 1,
          color: AppBackground.instance.enabled
              ? Colors.transparent
              : AppColors.divider,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Text(
                tr(tr('{month}月{day}日', args: {'month': '${day.month}', 'day': '${day.day}'})),
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink),
              ),
              const SizedBox(width: 10),
              Text(
                tr(tr('{count} 项', args: {'count': '${tasks.length}'})),
                style: TextStyle(fontSize: 14, color: AppColors.inkTertiary),
              ),
              Spacer(),
              GestureDetector(
                onTap: () => widget.onAddAt?.call(day),
                child: Row(
                  children: [
                    Icon(Icons.add, size: 18, color: AppColors.inkSecondary),
                    SizedBox(width: 4),
                    Text(tr('添加'),
                        style: TextStyle(
                            fontSize: 15, color: AppColors.inkSecondary)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Back to today: the day in focus, the month it belongs to, and the grid opened
  /// up again.
  void goToToday() {
    final now = DateTime.now();
    Haptics.select();
    _slideAnim.stop();
    _dayAnim.stop();
    setState(() {
      _selected = now;
      _month = DateTime(now.year, now.month, 1);
      _slideDx = 0;
      _slideStep = 0;
      _slideTarget = null;
      _slideAnimation = null;
      _dayDx = 0;
      _dayStep = 0;
      _dayAnimation = null;
    });
    _collapseAnim.animateTo(0,
        duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
  }

  /// The month's headline with an arrow on either side.
  ///
  /// The month name sits exactly in the middle between the two arrows — not
  /// pushed to the left of the space between them — so the header reads as one
  /// balanced row instead of a label with a button next to it.
  Widget _monthTitle() {
    return SizedBox(
      height: _titleExtent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // The name is centred; the arrows sit on the two ends of the row.
            Center(
              child: Text(
                tr(tr('{year}年{month}月', args: {'year': '${_month.year}', 'month': '${_month.month}'})),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: _ArrowButton(
                icon: Icons.chevron_left_rounded,
                tooltip: tr('上个月'),
                onTap: () => _shiftMonth(-1),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: _ArrowButton(
                icon: Icons.chevron_right_rounded,
                tooltip: tr('下个月'),
                onTap: () => _shiftMonth(1),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The arrows move the month, and the selection with it, so the list below always
  /// shows the same day of the month that is on screen.
  void _shiftMonth(int step) {
    Haptics.select();
    final target = DateTime(_month.year, _month.month + step, 1);
    final lastDay = DateTime(target.year, target.month + 1, 0).day;
    setState(() {
      _month = target;
      _selected = DateTime(
        target.year,
        target.month,
        _selected.day > lastDay ? lastDay : _selected.day,
      );
    });
  }

  /// One page of the day's list: the tasks of that day.
  ///
  /// It is a list of its own, but it only takes the vertical gesture once the
  /// month above has been folded into a week. While the month is open a vertical
  /// drag anywhere on the page means one thing — fold it — so the user never has
  /// to guess whether this drag scrolls the list or moves the month.
  Widget _dayPage(DateTime day) {
    final tasks = _tasksOn(day);
    // 底部栏画在页面上面，末尾留出它的高度：卡片停在栏的上边。
    // 平板横屏没有底部栏（导航在右侧），再留那 72dp 就是白扔一截面板。
    final endInset = AppLayout.of(context).useRail
        ? 28.0
        : bottomBarHeight(context) + 28;
    if (tasks.isEmpty) {
      return SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.only(top: 40, bottom: endInset),
        child: EmptyState(
          title: tr('这天没有安排'),
          hint: tr('轻触右下角的加号，给这天添一条。'),
          icon: AppIcons.calendar,
        ),
      );
    }
    return SwipeResetOnScroll(
      child: NotificationListener<ScrollMetricsNotification>(
        // 清单够长到需要滚动的那一刻，手势就交给它自己；不够长的时候清单不抢，
        // 那一竖拉还是折叠的手势。
        onNotification: (notification) {
          final metrics = notification.metrics;
          final scrolls = metrics.maxScrollExtent > metrics.minScrollExtent + 0.5;
          if (scrolls != _dayListScrolls) {
            setState(() => _dayListScrolls = scrolls);
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _onDayScroll,
          child: ListView.builder(
          // 底部栏那一条垫在清单的末尾：清单本身用满整个下半块，月份展开的时候
          // 也能看见当天的安排。
          padding: EdgeInsets.only(bottom: endInset),
          // 月份展开着的时候清单不抢竖向手势：那一下竖拉是「把月份折起来」，
          // 不是「在清单里滚」——要滚清单，先把月份折成一周。这样整页只有一个
          // 竖向含义，不用先猜手指落在哪儿。折起来之后清单才自己滚。
          physics: _dayScrolls
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          itemCount: tasks.length,
          itemBuilder: (context, index) {
            final task = tasks[index];
            return Padding(
              // 日历这一页是 ListView.builder：行按位置复用。没有 key 时删掉
              // 一条，下面那条会继承被删卡片的零高度退场状态（看起来一起没了）。
              key: ValueKey('calendar_task_row_${task.id}'),
              // The cards sit 10dp apart, the same gap the other lists use.
              padding: EdgeInsets.fromLTRB(16, index == 0 ? 14 : 0, 16, 10),
              child: TaskCard(
                key: ValueKey(task.id),
                // 这张卡就是「这一天」的实例：完成与否只看这一天。
                day: day,
                // 重复任务：这一天完成过就按「已完成」渲染，但卡片仍然留在这天。
                // 重复任务在这一天：把 dueAt 挪到当天同一时刻，逾期与否就按
                // 「这一天」判断。以前直接用原始的 dueAt，于是今天之后的所有
                // 实例都被算成逾期。
                task: occurrenceOf(task, day),
                // 传**原始任务**和「那一天」：只改 completedDays，不动 dueAt。
                // 之前传的是那天的实例（dueAt 已被改到那天），保存后整串重复
                // 的起点都被挪走，其它日历日期因此全空。
                onComplete: (done) => widget.onComplete?.call(task, done, day: day),
                // 重复任务只删「这一天」，不是整条任务——以前这里直接
                // onDelete，把整串重复全删了。
                onDelete: () => _deleteOn(day, task),
                onEdit: () => widget.onEdit?.call(task, day),
              ),
            );
          },
          ),
        ),
      ),
    );
  }

  /// 列表已经拉到头、手指还在往下拉：这一截下拉拿来把月份展开回来。
  ///
  /// 不然手指落在列表上往下划只会撞在边界上，什么都不发生——而折叠的手势本该
  /// 整页都能用。
  bool _onDayScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification) {
      // 新的一次触摸：上一次拉到一半的月份重新开始算。
      _dayPulling = false;
      return false;
    }
    if (notification is OverscrollNotification) {
      final metrics = notification.metrics;
      // 只有顶端这一处算数：手指在清单顶端还往下拉，这一截下拉把月份拉回来。
      // 底端再往上推是清单自己的事，不该动月份。
      final atTop = metrics.pixels <= metrics.minScrollExtent + 0.5;
      if (atTop && !_dayPulling) {
        final pull = notification.overscroll.abs();
        if (pull > 12) {
          _dayPulling = true;
          final next = (1 - pull / 80).clamp(0.0, 1.0);
          if ((next - _collapseT).abs() > 0.002) {
            setState(() => _collapseAnim.value = next);
          }
          // 这一次拉本来就是「把月份拉回来」，所以落在月视图上，不停在半路。
          _collapseAnim.animateTo(0.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic);
        }
      }
    }
    return false;
  }

  /// The period that is sliding in: the neighbouring month in the month view, the
  /// neighbouring week in the week view.
  ///
  /// When the slide comes from a change of day, the period is the one the new day
  /// belongs to — that is not necessarily the month next to this one.
  _GridPeriod? _neighbourPeriod() {
    if (_slideStep == 0) return null;
    final day = _slideTarget ?? _shiftedDay(_selected, _slideStep);
    final month = DateTime(day.year, day.month, 1);
    if (_weekMode) {
      final start = _weekStart(day);
      return _GridPeriod(
        month: month,
        cells: List.generate(7, (i) => start.add(Duration(days: i))),
        rows: 1,
        row: 0,
      );
    }
    return _GridPeriod(
      month: month,
      cells: _monthCells(month),
      rows: 6,
      row: _weekRow(day, month),
    );
  }

  /// The horizontal slide of the day's list: one day at a time.
  void _onDayDragStart(DragStartDetails details) {
    _dayAnim.stop();
    _dayAnimation = null;
    if (_dayDx == 0 && _dayStep == 0) return;
    setState(() {
      _dayDx = 0;
      _dayStep = 0;
    });
  }

  void _onDayDragUpdate(DragUpdateDetails details) {
    setState(() {
      _dayDx += details.delta.dx;
      if (_dayStep == 0 && _dayDx.abs() > 8) {
        // 往右滑是前一天，往左滑是后一天。
        _dayStep = _dayDx > 0 ? -1 : 1;
      }
    });
  }

  void _onDayDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final width = _width;
    // A flick commits in the direction it was thrown; otherwise the page has to be
    // pulled past a fifth of the screen.
    final threshold = width * 0.22;
    final commit = velocity.abs() > 500
        ? (velocity < 0 ? _dayStep == 1 : _dayStep == -1)
        : (_dayStep == 1
            ? _dayDx < -threshold
            : (_dayStep == -1 ? _dayDx > threshold : false));
    if (commit && _dayStep != 0) {
      _commitDaySlide(_dayStep);
    } else {
      setState(() {
        _dayDx = 0;
        _dayStep = 0;
      });
    }
  }

  /// The day that comes in slides away and the new day takes its place.
  ///
  /// The slide is carried to its end first and the state only moves on afterwards,
  /// so the day that is coming in is already in place when the finger lifts.
  void _commitDaySlide(int step) {
    final previous = _selected;
    final next = previous.add(Duration(days: step));
    final width = _width;
    Haptics.select();
    _dayAnimation =
        Tween<double>(begin: _dayDx, end: -step * width).animate(
      CurvedAnimation(parent: _dayAnim, curve: Curves.easeOutCubic),
    );
    _dayAnim.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted) return;
      setState(() {
        _selected = next;
        _dayDx = 0;
        _dayStep = 0;
        _dayAnimation = null;
      });
      _followGridTo(previous, next);
    });
  }

  /// The grid above follows the day that is now in focus.
  ///
  /// Inside the same month the selection simply moves to the new cell; a change
  /// of month — or of week, in the week view — slides the whole grid over, in
  /// the direction the finger was going, so the two read as one movement.
  void _followGridTo(DateTime previous, DateTime next) {
    final sameMonth = next.year == _month.year && next.month == _month.month;
    if (!sameMonth) {
      _slideGridTo(next, next.isAfter(previous) ? 1 : -1);
      return;
    }
    if (_weekMode && _weekStart(previous) != _weekStart(next)) {
      _slideGridTo(next, next.isAfter(previous) ? 1 : -1);
    }
  }

  /// Slides the grid over to the period [target] belongs to.
  void _slideGridTo(DateTime target, int step) {
    final width = _width;
    setState(() {
      _slideStep = step;
      _slideTarget = target;
    });
    _slideAnimation =
        Tween<double>(begin: _slideDx, end: -step * width).animate(
      CurvedAnimation(parent: _slideAnim, curve: Curves.easeOutCubic),
    );
    _slideAnim.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted) return;
      setState(() {
        _selected = target;
        _month = DateTime(target.year, target.month, 1);
        _slideDx = 0;
        _slideStep = 0;
        _slideTarget = null;
        _slideAnimation = null;
      });
    });
  }

  void _onSlideStart(DragStartDetails details) {
    _slideAnim.stop();
    _slideAnimation = null;
    if (_slideDx == 0 && _slideStep == 0) return;
    setState(() {
      _slideDx = 0;
      _slideStep = 0;
      _slideTarget = null;
    });
  }

  void _onSlideUpdate(DragUpdateDetails details) {
    setState(() {
      _slideDx += details.delta.dx;
      if (_slideStep == 0 && _slideDx.abs() > 8) {
        _slideStep = _slideDx > 0 ? -1 : 1;
      }
    });
  }

  void _onSlideEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final width = _width;
    // A flick commits in the direction it was thrown; otherwise the page has to be
    // pulled past a fifth of the screen.
    final threshold = width * 0.22;
    final commit = velocity.abs() > 500
        ? (velocity < 0 ? _slideStep == 1 : _slideStep == -1)
        : (_slideStep == 1 ? _slideDx < -threshold : _slideDx > threshold);
    if (commit && _slideStep != 0) {
      _commitSlide(_slideStep);
    } else {
      setState(() {
        _slideDx = 0;
        _slideStep = 0;
      });
    }
  }

  /// The slide is carried to its end first and the state only moves on afterwards,
  /// so the period that is coming in is already in place when the finger lifts: the
  /// content is replaced in real time, without a jump at the end of the gesture.
  void _commitSlide(int step) {
    final next = _shiftedDay(_selected, step);
    final width = _width;
    Haptics.select();
    _slideAnimation =
        Tween<double>(begin: _slideDx, end: -step * width).animate(
      CurvedAnimation(parent: _slideAnim, curve: Curves.easeOutCubic),
    );
    _slideAnim.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted) return;
      setState(() {
        _selected = next;
        // The grid follows the period that is now on screen: in the month view that
        // is the neighbouring month, in the week view the month the new week sits in.
        _month = DateTime(next.year, next.month, 1);
        _slideDx = 0;
        _slideStep = 0;
        _slideAnimation = null;
      });
    });
  }

  static bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

/// A small round tap target for the month arrows.
class _ArrowButton extends StatelessWidget {
  const _ArrowButton(
      {required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 手机上 40 是照着标题行 56 的高度调的；平板上手指落点更散，按 44dp 的
    // 最小触摸目标给。标题行本身是固定 56 高，44 放得下。
    final side = AppLayout.of(context).isTablet ? 44.0 : 40.0;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: side,
            height: side,
            child: Icon(icon, size: 30, color: AppColors.ink),
          ),
        ),
      ),
    );
  }
}

/// A stretch of days the grid can show: a whole month (six rows) or a single week
/// (one row). It is what slides in next to the grid while a swipe is running.
class _GridPeriod {
  const _GridPeriod({
    required this.month,
    required this.cells,
    required this.rows,
    required this.row,
  });

  final DateTime month;
  final List<DateTime> cells;
  final int rows;
  final int row;
}

/// The month grid: the band between the two bars.
///
/// It is a plain widget now, not a sliver header: the height is decided by the
/// screen, not by a scroll offset, and the finger opens and closes it. As it
/// closes the six week rows are translated up so that the row holding the
/// selected day is the one left visible, instead of always showing the first
/// week of the month.


/// 当天每颗圆点的颜色：按任务优先级排序，最多四个。
///
/// 已完成的也画点，但统一用灰色——用户要能一眼看出「这天有完成记录」，
/// 又不该再用红色/黄色去抢「还没做」的注意力。
List<Color> _dotColorsOf(List<TaskItem> dayTasks, {DateTime? day}) {
  final at = day ?? DateTime.now();
  final done = <TaskItem>[];
  final open = <TaskItem>[];
  for (final task in dayTasks) {
    final finished = task.done ||
        (task.repeat != RepeatRule.none && isCompletedOn(task, at));
    (finished ? done : open).add(task);
  }
  open.sort((a, b) => a.priority.index.compareTo(b.priority.index));
  // 一天最多 4 颗点。只要那天有已完成的，就**留一颗灰点给它**——
  // 以前 4 颗全给未完成，做完的任务在日历上就彻底看不见了。
  final openShown = done.isEmpty ? (open.length > 4 ? 4 : open.length) : (open.length > 3 ? 3 : open.length);
  final greyShown = 4 - openShown;
  return [
    for (final task in open.take(openShown)) _priorityColor(task.priority),
    for (var i = 0; i < greyShown && i < done.length; i++) AppColors.inkMeta,
  ];
}

/// 优先级 → 颜色（用户可以在外观里改这四个颜色）。
Color _priorityColor(Priority priority) => switch (priority) {
      Priority.high => AppColors.priorityHigh,
      Priority.medium => AppColors.priorityMedium,
      Priority.low => AppColors.priorityLow,
      Priority.none => AppColors.priorityNone,
    };

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.selected,
    required this.cells,
    required this.selectedRow,
    required this.weekMode,
    required this.collapseT,
    required this.slideDx,
    required this.slideStep,
    required this.neighbour,
    required this.neighbourSelection,
    required this.weekdayLabels,
    required this.tasks,
    required this.rowHeight,
    required this.weekdayRow,
    required this.width,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime selected;
  final List<DateTime> cells;
  final int selectedRow;

  /// True once the grid has rolled up into a week: the swipe then moves to the
  /// neighbouring week instead of the neighbouring month.
  final bool weekMode;

  /// How far the grid has closed: 0 = the whole month, 1 = a single week.
  final double collapseT;

  /// The horizontal page slide, in pixels, and the direction of the period that is
  /// coming in (-1 previous, 1 next, 0 none).
  final double slideDx;
  final int slideStep;
  final _GridPeriod? neighbour;

  /// The day that is highlighted in the period that is coming in, when the slide
  /// comes from a change of day rather than from a swipe of the grid.
  final DateTime? neighbourSelection;

  final List<String> weekdayLabels;
  final List<TaskItem> tasks;
  final double rowHeight;
  final double weekdayRow;

  /// 网格实际有多宽。三栏里就是那块面板的宽度，不是整屏宽——选中圆要落在
  /// 它自己那一格里，邻页也得正好接在本页旁边。
  final double width;
  final ValueChanged<DateTime> onSelect;

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  @override
  Widget build(BuildContext context) {
    // How far the grid has rolled up: the row holding the selected day is the one
    // left visible once the collapse is complete.
    final roll = collapseT * selectedRow * rowHeight;

    return Container(
      color: AppColors.canvas,
      child: Column(
        children: [
          SizedBox(
            height: weekdayRow,
            child: Row(
              children: [
                for (final label in weekdayLabels)
                  Expanded(
                    child: Center(
                      child: Text(
                        label,
                        style: TextStyle(
                            fontSize: 13, color: AppColors.inkTertiary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Transform.translate(
              offset: Offset(slideDx, 0),
              child: Stack(
                // The neighbouring period slides in from the side, so nothing may
                // clip it away.
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: _grid(context, cells, 6, month, roll, selected, width),
                  ),
                  if (neighbour != null)
                    Positioned(
                      left: slideStep * width,
                      top: 0,
                      bottom: 0,
                      width: width,
                      child: _grid(
                        context,
                        neighbour!.cells,
                        neighbour!.rows,
                        neighbour!.month,
                        // In the week view the neighbour is a single row of days
                        // and has to land exactly where the week on screen sits.
                        weekMode
                            ? -selectedRow * (1 - collapseT) * rowHeight
                            : collapseT * neighbour!.row * rowHeight,
                        neighbourSelection,
                        width,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// One page of the grid: [rows] rows of seven days, translated up by [roll].
  ///
  /// The day in focus is marked by a circle that is drawn over the cells rather
  /// than inside the selected one, so that it can travel from one day to the
  /// next instead of jumping.
  Widget _grid(
    BuildContext context,
    List<DateTime> pageCells,
    int rows,
    DateTime pageMonth,
    double roll,
    DateTime? highlight,
    double width,
  ) {
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topCenter,
        // Both bounds are set explicitly. Leaving minHeight to be inherited
        // makes it equal the parent's tight height, which is larger than
        // maxHeight while the grid is open — an invalid constraint that throws
        // during layout.
        minHeight: 0,
        maxHeight: rowHeight * rows,
        child: Transform.translate(
          offset: Offset(0, -roll),
          child: Stack(
            children: [
              // The disc goes behind the cells, not over them: the day number is
              // painted on top of it, so the selected day reads as a white number
              // inside a solid ink circle.
              if (highlight != null)
                _selectionDot(pageCells, highlight, width),
              Column(
                children: [
                  for (var row = 0; row < rows; row++)
                    SizedBox(
                      height: rowHeight,
                      child: Row(
                        children: [
                          for (var col = 0; col < 7; col++)
                            Expanded(
                              child: _cell(
                                  context, pageCells[row * 7 + col], pageMonth),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The circle that marks the day in focus.
  ///
  /// It is drawn over the grid rather than inside the day it marks, so that
  /// changing the day moves it there instead of replacing it.
  Widget _selectionDot(List<DateTime> pageCells, DateTime day, double width) {
    final index = pageCells.indexWhere((cell) =>
        cell.year == day.year && cell.month == day.month && cell.day == day.day);
    if (index < 0) return const SizedBox.shrink();
    // The size of the circle that marks the day, and how far it sits below the
    // top of its row — the number sits above the dots, so the circle is not
    // centred in the row but a little above it.
    const size = 38.0;
    const offset = 7.5;
    final cellWidth = width / 7;
    final row = index ~/ 7;
    final col = index % 7;
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      left: col * cellWidth + (cellWidth - size) / 2,
      top: row * rowHeight + offset,
      width: size,
      height: size,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.ink,
          shape: BoxShape.circle,
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, DateTime day, DateTime pageMonth) {
    // 用 occursOn 而不是直接比 dueAt：设了「每天」的任务要在每一天都出现，
    // 否则日历上只有第一天有它，看起来像没生效。
    final dayTasks = tasks.where((task) => occursOn(task, day)).toList();
    return _DayCell(
      day: day,
      inMonth: day.month == pageMonth.month,
      isToday: _sameDay(day, DateTime.now()),
      isSelected: _sameDay(day, selected),
      markers: dayTasks.where((t) => !t.done).length,
      hasUrgent: dayTasks.any((t) => !t.done && t.priority == Priority.high),
      dotColors: _dotColorsOf(dayTasks, day: day),
      onTap: () {
        Haptics.select();
        onSelect(day);
      },
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.isSelected,
    required this.markers,
    required this.hasUrgent,
    required this.dotColors,
    required this.onTap,
  });

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final bool isSelected;
  final int markers;
  final bool hasUrgent;

  /// 每颗圆点的颜色：按当天未完成任务各自的优先级，最多四个。
  final List<Color> dotColors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 选中的那一天：实心墨色圆加上反过来的字色（浅色主题就是白字，深色主题自动
    // 跟着换成深字）。圆是画在这一层下面的，所以数字不会被盖住。
    final numberColor = isSelected
        ? AppColors.page
        : inMonth
            ? AppColors.ink
            : AppColors.inkTertiary;

    return GestureDetector(
      // opaque + 铺满整个格子：以前可点区域只有数字和圆点那一小块，
      // 格子之间的空白是全死的，用户点到缝里完全没反应。
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox.expand(
        child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                // The circle that marks the day in focus is drawn over the grid, so
                // that it can travel from one day to the next. The cell only keeps
                // the ring around today — and not even that once today is the
                // selected day, where the ink disc is already behind the number.
                color: isToday && !isSelected
                    ? AppColors.surface
                    : Colors.transparent,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Text(
                '${day.day}',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight:
                      isToday || isSelected ? FontWeight.w700 : FontWeight.w400,
                  color: numberColor,
                ),
              ),
            ),
            const SizedBox(height: 2),
            // Dots: one per unfinished task, up to three. Urgent days get a red dot
            // so the month can be scanned without opening every day.
            SizedBox(
              height: 6,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < markers.clamp(0, 4); i++)
                    Container(
                      width: 4,
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      decoration: BoxDecoration(
                        // 每颗圆点代表当天的一条任务，颜色就是那条任务的
                        // 优先级色——四条任务四种颜色，一眼看出哪条更急。
                        color: i < dotColors.length
                            ? dotColors[i]
                            : AppColors.inkSecondary,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

/// The floating button that goes back to today.
///
/// It is painted by the shell, on the top edge of the bottom bar, because the bar
/// is the only layer that can sit lower than the bar's own edge without the bar
/// covering it.
class TodayButton extends StatelessWidget {
  const TodayButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tr('今天'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // The app is black on white, so the floating button is the one piece of
            // solid ink on the page: it has to read as a button, not as a label.
            color: AppColors.ink,
            borderRadius: AppRadius.card,
            boxShadow: const [
              BoxShadow(
                color: Color(0x1F000000),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Text(
            tr('今'),
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.onInk),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';

import '../data/app_theme_style.dart';
import '../data/appearance_access.dart';
import '../data/license.dart';
import '../data/platform_caps.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'background.dart';
import 'app_icons.dart';
import 'completion_box.dart';
import 'particle_burst.dart';
import 'swipe_coordinator.dart';
import 'theme.dart';

/// A task row that carries the app's two card gestures.
///
/// **Swipe right** to change the completion state. The row follows the finger
/// with a little elastic resistance; past **60 % of the card width** the release
/// commits, the mark under it pops, and the phone gives one medium-impact buzz.
/// Below 60 % the row springs back to rest.
///
/// The mark under the row says what the swipe will do: a tick for a task that is
/// still open — the swipe finishes it — and a curling arrow for a task that is
/// already done, because there the swipe **puts it back** into the open list. A
/// tick on a finished task would say the opposite of what happens.
///
/// **Swipe left** to open the task. An edit icon slides in from the right as the
/// row travels; past **40 % of the card width** the release opens the same
/// detail sheet a tap used to open. The row always returns to its place — a
/// left swipe never leaves a card hanging open.
///
/// Completing by tap happens only on the theme-specific completion box, never by
/// tapping the card body. When the user turns on 「设置 → 外观 → 点击完成框完成」,
/// the card shows that box on the left (and no color bar); the box first plays a
/// short check animation, then the same collapse + fade + particle exit as a
/// swipe. With the setting off the box is hidden again and the left color bar
/// returns. Tapping the card body never completes the task.
///
/// Only one card can be swiped at a time — a drag claims [SwipeCoordinator], and
/// whatever held it before closes itself. Scrolling the list or switching tabs
/// also puts every card back.

/// 背景图开启时，让任务卡本身也做磨砂；关闭背景时原样返回，保持旧观感。
class _TaskCardGlass extends StatelessWidget {
  const _TaskCardGlass({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!AppBackground.instance.effectiveEnabled ||
        AppColors.themeStyle == AppThemeStyle.retro) {
      return child;
    }
    return ClipRRect(
      borderRadius: AppRadius.card,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: child,
      ),
    );
  }
}

class TaskCard extends StatefulWidget {
  const TaskCard({
    super.key,
    required this.task,
    required this.onComplete,
    required this.onDelete,
    required this.onEdit,
    this.day,
    this.leftActionIcon,
    this.leftActionLabel,
    this.onLeftAction,
    this.rightActionIcon,
    this.rightActionLabel,
    this.onRightAction,
    this.showCompleteBox = true,
  });

  final TaskItem task;

  /// 这张卡代表的是哪一天。
  ///
  /// 重复任务每一天是一次独立的实例：日历里看「明天」时，不能因为今天已经
  /// 勾掉就把明天的卡也画成已完成（那样右滑就变成「标记未完成」了）。
  /// 不给就取任务自己的 dueAt。
  final DateTime? day;

  /// 实际渲染用的任务：只按「这张卡显示的那一天」判断是否完成。
  TaskItem get effective {
    final task = this.task;
    if (task.repeat == RepeatRule.none) return task;
    final target = day ?? task.dueAt;
    if (target == null) return task;
    if (!isCompletedOn(task, target)) return task;
    return task.copyWith(done: true, completedAt: target);
  }

  final ValueChanged<bool> onComplete;
  final VoidCallback onDelete;
  final VoidCallback onEdit;

  /// 左滑时露出的图标。默认是编辑的图标。
  ///
  /// 「近三天已完成」那张列表里，左滑是「改为未完成」：把已经做完的事重新
  /// 捡起来，滑一下就行，不用打开详情再改。
  final String? leftActionIcon;

  /// 左滑图标的提示文字。
  final String? leftActionLabel;

  /// 左滑滑够了要做的动作。默认是打开编辑。
  final VoidCallback? onLeftAction;

  /// 右滑时露出的图标。给了 [onRightAction] 才有用。
  ///
  /// 「近期完成」那张页面里，右滑是「查看详情」：已经做完的事，右滑把它打开看看，
  /// 不再改完成状态。
  final String? rightActionIcon;

  /// 右滑图标的提示文字。
  final String? rightActionLabel;

  /// 右滑滑够了要做的动作。不给就还是改完成状态（未完成 → 完成，已完成 → 捡回来）。
  final VoidCallback? onRightAction;

  /// 是否显示左侧的完成框。
  ///
  /// 默认显示；「最近完成」「最近删除」这类页面有自己的动作，传 false 就把框藏掉，
  /// 避免在这些页面上误触完成 / 取消完成。
  final bool showCompleteBox;

  @override
  State<TaskCard> createState() => _TaskCardState();
}

/// Lets a delete confirmed inside the detail sheet play the same dissolve the
/// card used to play, instead of the row simply vanishing.
///
/// Deleting is destructive, so it stays behind a confirmation inside the sheet —
/// the swipe itself only offers *edit*. When the sheet confirms, it asks the card
/// to dissolve; if the task is not on screen, the caller removes it directly.
class TaskCardFx {
  TaskCardFx._();

  static final Map<String, _TaskCardState> _cards = {};

  /// 每张卡片最后一次出现的位置。
  ///
  /// 卡片被删掉之后，撤回时还要知道粒子该飞回哪里，所以这里不随卡片一起清掉。
  /// 位置只在**用户动作发生时**记（删除/完成前，或者删之前由首页显式取一次），
  /// 不在卡片 build/布局期间取——见 [_TaskCardState._captureRect] 的说明。
  static final Map<String, Rect> _lastRects = {};

  /// Dissolve the card showing [taskId]. Returns false when that card is not on
  /// screen, in which case the caller has to remove the task itself.
  static bool requestDelete(String taskId) {
    final card = _cards[taskId];
    if (card == null) return false;
    card._deleteWithParticles();
    return true;
  }

  /// 卡片最后出现过的位置；从来没出现在屏幕上时是 null。
  static Rect? lastRectOf(String taskId) => _lastRects[taskId];

  /// 删之前把卡片当前的位置记下来（撤回粒子用）。
  ///
  /// 只在用户动作里调用，绝不能在 build/布局回调里调：卡片可能正处在页面
  /// 转场里，祖先的 Transform 这一趟还没 layout，`localToGlobal` 会去读
  /// 它还没算出来的 size 并抛错。卡片自己在删除/完成前也会记位置；这里给
  /// 「整串删除」这类不播消散动画的路径补上。
  static void rememberRect(String taskId) {
    final card = _cards[taskId];
    if (card == null || !card.mounted) return;
    card._captureRect();
  }
}

class _TaskCardState extends State<TaskCard> with TickerProviderStateMixin {
  /// Horizontal translation of the card, in logical pixels. Driven by a spring on
  /// release, which is what makes the row feel elastic instead of robotic.
  late final AnimationController _pos;
  late final AnimationController _exit;
  late final AnimationController _pop;

  late final Animation<double> _exitFactor;
  late final Animation<double> _exitOpacity;

  /// Width reserved for the revealed edit icon: 8 + 48 + 8.
  static const double _actionsWidth = 64;

  /// Share of the card width a right swipe must cover to commit — it completes
  /// the task.
  static const double _commitFraction = 0.60;

  /// Share of the card width a left swipe must cover to open the editor.
  ///
  /// 左滑是"去编辑"，滑过四成就够了：编辑本身不是破坏性操作，值得更快到达；
  /// 右滑是"完成"，滑过六成才算，省得误触。
  static const double _openFraction = 0.40;

  double _width = 0;
  bool _busy = false;

  /// 完成框是否正在播放勾选动画（卡片开始收拢前先让勾出现）。
  bool _boxCheckedFlash = false;

  /// 把卡片此刻的位置记进 [TaskCardFx._lastRects]，撤回粒子要用。
  ///
  /// **只能在用户动作里调用**（删除/完成前、首页删之前），不能在 [build] 或
  /// LayoutBuilder 的 builder 里调用。后者跑在 layout 当中：如果卡片正处在
  /// 页面转场里（Android 的预测式返回会把上一页包在 Transform /
  /// FractionalTranslation 里），这些祖先这一趟还没 layout，`localToGlobal`
  /// 读它们的 size 会抛 “RenderBox was not laid out”，让整个卡片变成错误框
  /// （release 下就是一张空盒子）。
  ///
  /// 正在播消失/完成动画的卡片不覆盖已经记好的位置——那才是粒子该飞回的
  /// 地方；首页那边随后调用 [TaskCardFx.rememberRect] 时也一样会跳过。
  void _captureRect() {
    if (_busy) return;
    try {
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize && box.attached) {
        TaskCardFx._lastRects[widget.task.id] =
            box.localToGlobal(Offset.zero) & box.size;
      }
    } on Object {
      // 位置只用来放撤回粒子；某个祖先这一趟还没 layout（例如正好在转场里）
      // 时取不到就算了，绝不能让一次删除被这个副作用打断。
    }
  }

  Color get _barColor => priorityBarColor(widget.task);

  bool get _isMine => SwipeCoordinator.active.value == widget.task.id;

  @override
  void initState() {
    super.initState();

    _pos = AnimationController.unbounded(vsync: this, value: 0);
    _exit = AnimationController(
      vsync: this,
      // 收缩 + 淡出约 240ms：和滑走完成 / 删除共用同一个退场节奏。
      duration: const Duration(milliseconds: 240),
    );
    _pop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );

    // A cubic Bézier rather than a linear tween: the collapse starts slowly and
    // lands without a snap, which is what reads as "the others take its place".
    const curve = Cubic(0.32, 0.0, 0.24, 1.0);
    _exitFactor = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(parent: _exit, curve: curve),
    );
    _exitOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(
          parent: _exit, curve: const Interval(0.15, 1, curve: Curves.easeIn)),
    );

    SwipeCoordinator.active.addListener(_onActiveChanged);
    TaskCardFx._cards[widget.task.id] = this;
  }

  @override
  void dispose() {
    SwipeCoordinator.active.removeListener(_onActiveChanged);
    if (TaskCardFx._cards[widget.task.id] == this) {
      TaskCardFx._cards.remove(widget.task.id);
    }
    if (_isMine) SwipeCoordinator.release(widget.task.id);
    _pos.dispose();
    _exit.dispose();
    _pop.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TaskCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.id == widget.task.id) return;
    // 没有 key 的列表在删除 / 重排后会按位置复用 State。被复用的这个 State
    // 可能正停在上一条任务的退场动画终点（0 高度、全透明）：直接拿来渲染
    // 新任务，界面看起来就是「删一条，下面一条也没了」。
    //
    // 现在列表都带了 ValueKey(task.id)，正常不会走到这里；这里只是兜底：
    // 一旦真的换了任务，把上一张卡留下的位移和退场进度全部复位。
    _pos.stop();
    _exit.value = 0;
    _pop.value = 0;
    _pos.value = 0;
    _busy = false;
    if (TaskCardFx._cards[oldWidget.task.id] == this) {
      TaskCardFx._cards.remove(oldWidget.task.id);
    }
    TaskCardFx._cards[widget.task.id] = this;
  }

  /// Another card claimed the swipe: close this one without a buzz.
  void _onActiveChanged() {
    if (!mounted || _busy) return;
    if (_isMine || _pos.value == 0) return;
    _settleTo(0, releaseSlot: false);
  }

  /* ------------------------------------------------------------------ */
  /* Gestures                                                            */
  /* ------------------------------------------------------------------ */

  void _onDragStart(DragStartDetails details) {
    if (_busy) return;
    SwipeCoordinator.claim(widget.task.id);
    _pos.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_busy) return;
    final openAt = _width <= 0 ? 160.0 : _width * _openFraction;
    final limitRight = _width <= 0 ? 240.0 : _width * 0.92;
    // Far enough left to reach the commit point and a little past it, so the
    // rubber band can be felt at the end of the travel.
    final limitLeft = -openAt * 1.08;

    var next = _pos.value + details.delta.dx;

    // Rubber band past the ends instead of a hard wall: the row keeps moving, just
    // less and less. Feels like tension, not like a locked joint.
    if (next > limitRight) {
      next = limitRight + (next - limitRight) * 0.25;
    } else if (next < limitLeft) {
      next = limitLeft + (next - limitLeft) * 0.25;
    }
    _pos.value = next;
  }

  void _onDragEnd(DragEndDetails details) {
    if (_busy) return;

    final commitAt = _width <= 0 ? 200.0 : _width * _commitFraction;
    final openAt = _width <= 0 ? 160.0 : _width * _openFraction;
    final velocity = details.velocity.pixelsPerSecond.dx;

    if (_pos.value >= commitAt) {
      if (widget.onRightAction != null) {
        _commitRightAction();
      } else {
        _commitRightSwipe();
      }
      return;
    }
    if (_pos.value <= -openAt) {
      _openTask();
      return;
    }
    // Anything shorter puts the row back where it was.
    _settleTo(0, velocity: velocity);
  }

  /// Swiped far enough to the left: open the task, the same sheet a tap used to
  /// open, and let the row settle back while the sheet comes up.
  void _openTask() {
    if (_busy) return;
    _busy = true;
    Haptics.medium();
    SwipeCoordinator.release(widget.task.id);
    // The row goes home first so it is never left hanging open behind the sheet.
    unawaited(_settleTo(0, releaseSlot: false));
    final action = widget.onLeftAction;
    if (action != null) {
      action();
    } else {
      widget.onEdit();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _busy = false);
    });
  }

  /// Swiped far enough to the right on a card that has its own right action: let
  /// the row go home and run that action.
  ///
  /// 「近期完成」那张页面用它：右滑去看这条任务的详情，而不是改完成状态。
  void _commitRightAction() {
    if (_busy) return;
    _busy = true;
    Haptics.medium();
    SwipeCoordinator.release(widget.task.id);
    // The mark slides away under the row, so the row is never left hanging open.
    unawaited(_settleTo(0, releaseSlot: false));
    widget.onRightAction!();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _busy = false);
    });
  }

  /// Spring back (or into) [target].
  ///
  /// [elastic] is used for the release-to-rest move: a lightly damped spring gives
  /// the small overshoot that reads as weight. The other transitions use a Bézier
  /// so the reveal lands cleanly.
  Future<void> _settleTo(
    double target, {
    bool elastic = true,
    bool releaseSlot = true,
    double velocity = 0,
  }) async {
    if (releaseSlot) SwipeCoordinator.release(widget.task.id);

    if (elastic && (target - _pos.value).abs() > 0.5) {
      final simulation = SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 360, damping: 30),
        _pos.value,
        target,
        // Carrying the fling velocity keeps a fast flick feeling fast — but a
        // wild flick is capped, otherwise the row would fly past its target and
        // come back with a visible wobble.
        velocity.clamp(-2200.0, 2200.0),
      );
      await _pos.animateWith(simulation).orCancel.catchError((_) {});
    } else {
      await _pos
          .animateTo(
            target,
            duration: const Duration(milliseconds: 240),
            curve: const Cubic(0.22, 0.9, 0.28, 1.0),
          )
          .orCancel
          .catchError((_) {});
    }
    if (mounted) setState(() {});
  }

  /* ------------------------------------------------------------------ */
  /* Committing                                                          */
  /* ------------------------------------------------------------------ */

  /// Swiped far enough to the right: the completion state flips.
  ///
  /// An open task becomes done (the mark under the row is a tick), a done task
  /// goes back into the open list (the mark is a curling arrow).
  Future<void> _commitRightSwipe() async {
    if (_busy) return;
    _busy = true;
    // The one buzz for this gesture: on the commit, not while dragging.
    Haptics.medium();
    SwipeCoordinator.release(widget.task.id);

    // 完成和删除共用同一套粒子，只是方向不同：完成是往上喷，删除是往外炸。
    // 把做完的任务捡回来时不用绿色——那件事没有「完成」那么高兴。
    final completingId = widget.task.id;
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      // 用户动作里取位置是安全的（不在 layout/build 中）；顺手记下来。
      TaskCardFx._lastRects[completingId] = rect;
      showCompletionBurst(
        context,
        rect,
        color:
            widget.effective.done ? AppColors.inkMeta : AppColors.priorityLow,
      );
    }

    // Fly a little further right while fading, so the gesture reads as "done".
    unawaited(_pos.animateTo(
      (_width <= 0 ? 240 : _width) * 0.55,
      duration: const Duration(milliseconds: 220),
      curve: const Cubic(0.3, 0.0, 0.2, 1.0),
    ));
    unawaited(_pop.forward(from: 0));

    await _exit.forward(from: 0).orCancel.catchError((_) {});
    // 动画期间卡片可能被重建到另一条任务上（列表重排）：那一下不能把
    // 完成状态写到新任务头上。
    if (!mounted || widget.task.id != completingId) return;

    widget.onComplete(!widget.effective.done);

    // A repeating task is not removed from the list — it moves to its next
    // occurrence. If we are still mounted next frame, the row stayed, so unfold it
    // again instead of leaving a zero-height ghost.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pos.stop();
      _exit.value = 0;
      _pop.value = 0;
      _pos.value = 0;
      _busy = false;
      setState(() {});
    });
  }

  /// 点整张卡片只负责「把滑出去的卡收回来」，绝不完成任务。
  ///
  /// 用户明确要求完成只发生在左边的方框上；点标题、空白处都可能会误触，
  /// 尤其是卡片在列表里滚动、手指刚离开的时候。
  void _onCardTap() {
    if (_busy) return;
    if (_pos.value.abs() > 0.5) {
      unawaited(_settleTo(0));
    }
  }

  /// 点完成框：和右滑完成走同一套退场（粒子 + 收缩 + 淡出），但没有横向飞出
  /// 的动作——手指只是点了一下，卡片应该「收起来」，而不是「被甩出去」。
  ///
  /// 动画结束后仍由 [TaskCard.onComplete] 把状态交回外层：非重复任务会被列表
  /// 移除，重复任务留在原地、下一帧展开回来。
  Future<void> _completeByBox() async {
    if (_busy) return;
    _busy = true;
    Haptics.medium();
    SwipeCoordinator.release(widget.task.id);

    final completingId = widget.task.id;
    final willComplete = !widget.effective.done;
    // 先让完成框里的勾出现并弹一下，再开始收拢卡片。用户反馈「怎么直接
    // 消除卡片」——这一步就是把「完成了」这个状态清楚地演出来。
    if (willComplete) {
      setState(() => _boxCheckedFlash = true);
      await Future<void>.delayed(const Duration(milliseconds: 260));
      if (!mounted || widget.task.id != completingId) return;
    }

    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      TaskCardFx._lastRects[completingId] = rect;
      showCompletionBurst(
        context,
        rect,
        color:
            widget.effective.done ? AppColors.inkMeta : AppColors.priorityLow,
      );
    }
    unawaited(_pop.forward(from: 0));

    await _exit.forward(from: 0).orCancel.catchError((_) {});
    if (!mounted || widget.task.id != completingId) return;
    widget.onComplete(willComplete);

    // 列表若仍留着这张卡（重复任务 / 外层没移除），下一帧把它展开回来。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pos.stop();
      _exit.value = 0;
      _pop.value = 0;
      _pos.value = 0;
      _busy = false;
      setState(() => _boxCheckedFlash = false);
    });
  }

  Future<void> _deleteWithParticles() async {
    if (_busy) return;
    _busy = true;
    final deletingId = widget.task.id;
    // No buzz here: the confirmation dialog in the sheet already gave one.
    SwipeCoordinator.release(widget.task.id);

    // The row slides home while it dissolves, so the dust falls where the card
    // stood rather than where it was flicked to.
    unawaited(_pos.animateTo(
      0,
      duration: const Duration(milliseconds: 200),
      curve: const Cubic(0.22, 0.9, 0.28, 1.0),
    ));

    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final rect = box.localToGlobal(Offset.zero) & box.size;
      // 撤回时粒子要从这张卡原来的位置飞回来；在动画开始前记，别等卡片
      // 已经缩没了再记。
      TaskCardFx._lastRects[deletingId] = rect;
      showParticleBurst(context, rect, color: AppColors.inkMeta);
    }

    await _exit.forward(from: 0).orCancel.catchError((_) {});
    if (!mounted || widget.task.id != deletingId) return;
    widget.onDelete();
  }

  /* ------------------------------------------------------------------ */
  /* Look                                                                */
  /* ------------------------------------------------------------------ */

  @override
  Widget build(BuildContext context) {
    // 卡片本身不再叠 BackdropFilter：一张一个图层，长列表会掉帧。
    // 背景已经整体糊过一次，卡片只要半透明，看起来就是磨砂玻璃。
    return _buildCardFrame(context);
  }

  Widget _buildCardFrame(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth;

        // 这里不要再取卡片位置。LayoutBuilder 的 builder 跑在 layout 里，
        // 而转场中的卡片祖先 Transform 可能还没 layout；读它的 size 会抛
        // “RenderBox was not laid out”，把整张卡换成错误框（空盒子）。
        // 位置改在用户动作时记，见 [_captureRect] / [TaskCardFx.rememberRect]。
        // 平时不要 SizeTransition：它内部永远是 ClipRect，会把卡片的投影
        // 和侧滑下露出的操作图标裁掉（用户看到的「盒子超出部分被隐藏」）。
        // 只有删除 / 完成时的收拢动画期间才需要它，动画结束立即还原成不裁切
        // 的普通卡片；不能把 clipBehavior 关掉，它没有这个参数。
        final body = FadeTransition(
          opacity: _exitOpacity,
          child: AnimatedBuilder(
            animation: Listenable.merge([_pos, _pop]),
            builder: (context, _) => _buildCard(context),
          ),
        );
        return AnimatedBuilder(
          animation: _exitFactor,
          builder: (context, _) {
            if (_exitFactor.value >= 0.999) return body;
            return SizeTransition(
              sizeFactor: _exitFactor,
              axisAlignment: -1,
              child: body,
            );
          },
        );
      },
    );
  }

  Widget _buildCard(BuildContext context) {
    final task = widget.task;
    final offset = _pos.value;
    final pull = (offset / (_width <= 0 ? 240 : _width)).clamp(0.0, 1.0);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // ── Underneath: the tick or the curling arrow (right swipe) ───────
        if (offset > 4)
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 22),
                child: _rightMark(pull),
              ),
            ),
          ),

        // ── Underneath: the edit icon (left swipe) ───────────────────────
        if (offset < -4)
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            width: _actionsWidth,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  _ActionBlock(
                    key: const ValueKey('task_action_edit'),
                    svg: widget.leftActionIcon ?? AppIcons.edit,
                    tooltip: widget.leftActionLabel ?? tr('编辑'),
                    onTap: _openTask,
                  ),
                ],
              ),
            ),
          ),

        // ── The card ───────────────────────────────────────────────────────
        Transform.translate(
          key: ValueKey('task_card_offset_${task.id}'),
          offset: Offset(offset, 0),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: _onDragStart,
            onHorizontalDragUpdate: _onDragUpdate,
            onHorizontalDragEnd: _onDragEnd,
            onHorizontalDragCancel: () {
              if (_busy) return;
              _settleTo(0);
            },
            // 点整张卡片不做完成动作；完成只走下面那颗完成框。
            onTap: _onCardTap,
            child: _TaskCardGlass(
              child: Container(
                decoration: BoxDecoration(
                  // 复古清单不要「一张张卡片」：透明底、无描边、无圆角，只在
                  // 每条下面画一条 100% 宽的横线；卡片之间的缝由 AppMetrics.listGap
                  // 同步收成 0。
                  color: AppColors.themeStyle == AppThemeStyle.retro
                      ? Colors.transparent
                      : AppColors.surface,
                  borderRadius: AppColors.themeStyle == AppThemeStyle.retro
                      ? BorderRadius.zero
                      : AppRadius.card,
                  border: AppColors.themeStyle != AppThemeStyle.retro &&
                          AppColors.showCardBorder
                      ? Border.all(
                          color: AppColors.surfaceBorder,
                          width: AppColors.cardBorderWidth,
                        )
                      : null,
                  boxShadow: AppColors.themeStyle == AppThemeStyle.retro
                      ? const <BoxShadow>[]
                      : AppColors.cardShadow,
                ),
                foregroundDecoration: switch (AppColors.themeStyle) {
                  AppThemeStyle.retro => BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: AppColors.surfaceBorder,
                          width: 1,
                        ),
                      ),
                    ),
                  AppThemeStyle.pixel => BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: AppColors.inkTertiary.withValues(alpha: 0.55),
                          width: 2,
                        ),
                      ),
                    ),
                  _ => null,
                },
                child: Stack(
                  children: [
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 只有「点击完成框完成」模式才出现完成框；关闭时回到原来的
                          // 卡片样式——左侧只有色条，不出现方框，完成后仍然可以右滑。
                          if (widget.showCompleteBox &&
                              AppearanceAccess.tapToComplete)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: CompletionBox(
                                checked: task.done || _boxCheckedFlash,
                                onTap: _busy
                                    ? null
                                    : () => unawaited(_completeByBox()),
                              ),
                            ),
                          // 关闭「点击完成框完成」时保留原来的优先级色条；打开后去掉
                          // 色条，复选框和文字之间留出更从容的呼吸。
                          if (!AppearanceAccess.tapToComplete)
                            PriorityBar(color: _barColor),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                  AppearanceAccess.tapToComplete ? 4 : 10,
                                  AppearanceAccess.compact
                                      ? 7
                                      : AppColors.taskCardVerticalPadding,
                                  14,
                                  AppearanceAccess.compact
                                      ? 7
                                      : AppColors.taskCardVerticalPadding),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    task.title,
                                    style: task.done
                                        ? AppText.cardTitle.copyWith(
                                            color: AppColors.inkSecondary,
                                            decoration:
                                                TextDecoration.lineThrough,
                                            decorationColor:
                                                AppColors.inkTertiary,
                                          )
                                        : AppText.cardTitle,
                                    // 长标题最多两行；一行时还是原来的紧凑卡片。
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  _MetaRow(task: task),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// What the right swipe will do, drawn under the row.
  ///
  /// Three cases, in this order: a card that brought its own right action shows
  /// that action's icon; an open task shows a tick (the swipe finishes it); a
  /// finished task shows the curling arrow (the swipe puts it back).
  Widget _rightMark(double pull) {
    final action = widget.onRightAction;
    if (action != null) {
      return _mark(
        key: const ValueKey('task_action_right'),
        base: AppColors.ink,
        pull: pull,
        child: AppIcon(widget.rightActionIcon ?? AppIcons.edit,
            size: 21, color: Colors.white),
      );
    }
    if (widget.effective.done) {
      return _mark(
        key: const ValueKey('task_action_undo'),
        base: AppColors.ink,
        pull: pull,
        child: AppIcon(AppIcons.undo, size: 21, color: Colors.white),
      );
    }
    return _mark(
      key: const ValueKey('task_action_complete'),
      base: AppColors.priorityLow,
      pull: pull,
      child: const Icon(Icons.check_rounded, size: 22, color: Colors.white),
    );
  }

  /// The 34dp disc under a right swipe: faint while the row is barely moved,
  /// solid by the time the gesture is about to commit.
  Widget _mark({
    required Key key,
    required Color base,
    required double pull,
    required Widget child,
  }) {
    return Container(
      key: key,
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: Color.lerp(base.withValues(alpha: 0.35), base, pull),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: child,
    );
  }
}

/// 卡片左侧色条的颜色：跟着任务的优先级走。
///
/// 首页顶部那条置顶横幅也用这个函数——横幅画的就是**这条任务本身**，它下面
/// 还会再出现一次（在自己的分组里）。同一个任务在两处必须是同一根杠：一个
/// 红一个灰看着就像两件事。
Color priorityBarColor(TaskItem task) {
  switch (task.priority) {
    case Priority.high:
      return AppColors.priorityHigh;
    case Priority.medium:
      return AppColors.priorityMedium;
    case Priority.low:
      return AppColors.priorityLow;
    case Priority.none:
      return AppColors.priorityNone;
  }
}

/// 卡片最左边那条优先级色条。
///
/// ## 清单卡片和置顶横幅共用这一颗
///
/// 以前横幅自己画了一根：4dp 宽、34 高、直角、贴在左边。用户报的是「置顶那条
/// 要做卡片样式优化，左边的一条杠也要跟清单卡片中的一致」——横幅就是那条任务
/// 本身，两处的杠必须长得一模一样，所以这里提成了公共组件。
///
/// ## 为什么它不是一个写死的 Container
///
/// 以前这里是 `margin: top 10 / bottom 10` 的固定值，圆角也是写死的 5。用户把
/// 「设置 → 圆角」调大之后，卡片左侧的圆弧向内收得越来越多，色条的上下两端
/// 就戳在弧线外面——看着像贴了一张纸条，而不是卡片自己的一部分。
///
/// 现在色条的上下缩进按**卡片圆角**算：取色条左边缘所在的那条竖直线上，
/// 圆角弧线离卡片顶边有多远，色条就从那里开始。
///
/// 几何：圆角半径 r，圆心在 (r, r)。色条左边缘距卡片左边 7dp，也就是 x = 7。
/// 圆弧在这一点的纵坐标 y 满足 (7 − r)² + (y − r)² = r²，解出来
/// y = r − √(r² − (r − 7)²)。r = 8 时 y ≈ 0.06，r = 32 时 y ≈ 12.0。
///
/// 直接拿这个 y 当缩进会把 r = 8 的色条顶到卡片边线上（贴死），所以取
/// 「y + 一点余量」，并且不低于原来的 10dp、不超过 18dp（太高色条就短得
/// 看不见了）。
class PriorityBar extends StatelessWidget {
  const PriorityBar({super.key, required this.color});

  final Color color;

  /// 色条自身的宽度，以及它距卡片左边的距离。
  static const double _width = 9;
  static const double _leftGap = 7;

  /// 卡片圆角在色条左边缘处的纵向偏移。
  static double _arcInset(double radius) {
    if (radius <= _leftGap) return 0;
    // 色条左边缘那个点落在圆角弧上的高度（见类注释里的推导）。
    final dx = radius - _leftGap;
    final under = radius * radius - dx * dx;
    if (under <= 0) return radius;
    return radius - math.sqrt(under);
  }

  @override
  Widget build(BuildContext context) {
    // 读生效值：用户拖圆角滑块 / 换主题风格时色条跟着收放，卡片和色条始终
    // 是「一体」的。
    final radius = AppRadius.radius;
    final inset = (_arcInset(radius) + 6).clamp(10.0, 18.0);
    return Container(
      width: _width,
      margin: EdgeInsets.only(left: _leftGap, top: inset, bottom: inset),
      decoration: BoxDecoration(
        color: color,
        // 「半宽」的圆头：色条是细长的，圆角等于半宽时两端正好是半圆，
        // 无论卡片圆角多大都成立。
        borderRadius: BorderRadius.circular(_width / 2),
      ),
    );
  }
}

/// The action that slides in under a card: just the icon, no button box.
class _ActionBlock extends StatelessWidget {
  const _ActionBlock({
    super.key,
    required this.svg,
    required this.tooltip,
    required this.onTap,
  });

  final String svg;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          // Just the icon — no button box behind it. The swipe itself already
          // says what the gesture means; a filled block would only add noise.
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(child: AppIcon(svg, size: 24, color: AppColors.ink)),
          ),
        ),
      ),
    );
  }
}

/// The second line: warning, time, reminder bell, list name.
///
/// The pieces sit 5dp apart — close enough to read as one line, far enough that
/// the bell does not look like it belongs to the time.
class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.task});

  final TaskItem task;

  /// The gap between two pieces of information.
  ///
  /// 和识别卡共用同一个常量（[AppMetrics.cardMetaGap]）：那边也画「时间 + 铃铛」，
  /// 间距不一样，两张卡放在同一屏里就能看出是两套东西。
  static const double _gap = AppMetrics.cardMetaGap;

  String _time() {
    final due = task.dueAt;
    if (due == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(due.year, due.month, due.day);
    final hm =
        '${due.hour.toString().padLeft(2, '0')}:${due.minute.toString().padLeft(2, '0')}';
    final end = task.dueEnd;
    final range = end == null
        ? ''
        : ' ~ ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';

    if (day == today) return '$hm$range';
    if (day == today.subtract(const Duration(days: 1)))
      return tr('昨天 {hm}', args: {'hm': hm});
    if (day == today.add(const Duration(days: 1)))
      return tr('明天 {hm}', args: {'hm': hm});
    return tr('{month}月{day}日 {hm}{range}', args: {
      'month': '${due.month}',
      'day': '${due.day}',
      'hm': hm,
      'range': range,
    });
  }

  @override
  Widget build(BuildContext context) {
    final pieces = <Widget>[];

    // 点击完成框完成模式下没有色条，优先级收成一颗小圆点，放在元信息最前面；
    // 普通模式（关闭点击完成框完成）已经有左侧色条，不再重复。
    if (AppearanceAccess.tapToComplete && task.priority != Priority.none) {
      pieces.add(Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: priorityBarColor(task),
          shape: BoxShape.circle,
        ),
      ));
    }

    // 已经做完的任务：这一行说的是它什么时候做完的，而不是它原本什么时候到期。
    final completedAt = task.completedAt;
    if (task.done && completedAt != null) {
      pieces.add(Icon(Icons.check_circle_rounded,
          size: AppMetrics.cardMetaIcon, color: AppColors.priorityLow));
      pieces.add(_text(_completedLabel(completedAt), AppText.cardMeta));
      if (task.repeat != RepeatRule.none) {
        pieces.add(AppIcon(AppIcons.repeat,
            size: AppMetrics.cardMetaIcon, color: AppColors.inkMeta));
      }
      if (task.tags.isNotEmpty) {
        pieces.add(AppIcon(AppIcons.tag,
            size: AppMetrics.cardMetaIcon, color: AppColors.inkMeta));
        pieces.add(_text('${task.tags.length}', AppText.cardMeta));
      }
      return _row(pieces);
    }

    // 逾期：图标、文字、**时间**都用同一支红笔。
    // 只把「逾期」两个字染红时，扫一眼还是看不出时间已经过了。
    final overdue = task.isOverdue;
    final metaStyle = overdue
        ? AppText.cardMeta.copyWith(color: AppColors.overdueMark)
        : AppText.cardMeta;

    if (overdue) {
      pieces.add(Icon(Icons.warning_amber_rounded,
          size: AppMetrics.cardMetaIcon, color: AppColors.overdueMark));
      pieces.add(_text(tr('逾期'), metaStyle));
    }

    final time = _time();
    if (time.isNotEmpty) {
      pieces.add(_text(time, metaStyle));
    }

    // The bell sits right after the date: the reminder belongs to that moment.
    //
    // 强提醒不再额外画一个闪电：直接把这颗铃铛画成红色就够了。
    // 一颗红铃比「铃铛 + 闪电」两个图标更干净，也和桌面小组件保持一致。
    final strongForBell = task.strongReminder &&
        strongReminderAllowed &&
        PlatformCaps.supportsStrongReminder;
    if (task.reminderCount > 0 || strongForBell) {
      // 试用到期后强提醒按普通通知发：铃铛就不再标红，免得看起来会亮屏。
      // iOS 上没有全屏强提醒这回事（见 `platform_caps.dart`），同样不标红——
      // 否则一条从安卓同步过来的任务会在 iOS 上显示一颗「会亮屏」的红铃，
      // 结果永远只是普通通知。
      final strong = strongForBell;
      pieces.add(
        AppIcon(
          AppIcons.bell,
          size: AppMetrics.cardMetaIcon,
          color: strong ? AppColors.priorityHigh : AppColors.inkMeta,
        ),
      );
    }

    // 优先级旗子一直显示：没选优先级也给它默认色，和编辑器里的按钮一致。
    pieces.add(AppIcon(AppIcons.flag,
        size: AppMetrics.cardMetaIcon, color: priorityBarColor(task)));

    if (task.repeat != RepeatRule.none) {
      pieces.add(AppIcon(AppIcons.repeat,
          size: AppMetrics.cardMetaIcon, color: AppColors.inkMeta));
    }

    if (task.tags.isNotEmpty) {
      // 清单已经移除：这一行显示标签图标和标签数量。
      pieces.add(AppIcon(AppIcons.tag,
          size: AppMetrics.cardMetaIcon, color: AppColors.inkMeta));
      pieces.add(_text('${task.tags.length}', AppText.cardMeta));
    }

    if (pieces.isEmpty) return const SizedBox.shrink();

    return _row(pieces);
  }

  /// 元信息里的一段文字：一行，放不下就省略号。
  ///
  /// 卡片在平板三栏的右栏里可能只有二百多宽，一行要放「逾期 + 时间 + 铃铛
  /// + 标签」；不限制行数的话它会折行，把卡片顶高，或者在 Row 里直接报溢出。
  Widget _text(String value, TextStyle style) =>
      Text(value, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);

  /// 把几块信息摆成一行，每块之间留 5dp。
  ///
  /// **最后一段文字**套一层 Flexible：窄卡片里先缩它（显示省略号），
  /// 而不是让整行 RenderFlex overflow。图标和数字都是固定宽度，不参与缩。
  Widget _row(List<Widget> pieces) {
    final lastText = pieces.lastIndexWhere((piece) => piece is Text);
    return Row(
      children: [
        for (var i = 0; i < pieces.length; i++) ...[
          if (i > 0) const SizedBox(width: _gap),
          if (i == lastText) Flexible(child: pieces[i]) else pieces[i],
        ],
      ],
    );
  }

  /// 完成的说法：今天/昨天/更早 + 时刻。
  String _completedLabel(DateTime at) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    final hm =
        '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    if (day == today) return tr('{hm} 完成', args: {'hm': hm});
    if (day == today.subtract(const Duration(days: 1)))
      return tr('昨天 {hm} 完成', args: {'hm': hm});
    return tr('{month}月{day}日 {hm} 完成', args: {
      'month': '${at.month}',
      'day': '${at.day}',
      'hm': hm,
    });
  }
}

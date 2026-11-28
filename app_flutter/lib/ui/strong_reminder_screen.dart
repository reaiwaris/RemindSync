import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../data/appearance_access.dart';
import '../data/preferences.dart';
import '../data/strong_vibration.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'haptics.dart';
import 'theme.dart';

/// 这一页的配色。
///
/// 同一张页面有两个入口：应用内弹出的全屏页，以及锁屏上那个**独立引擎**渲染的
/// 页面。两边的颜色都从 [of] 来——按 `Theme.of(context).brightness` 取一套，
/// 所以用户切了浅色主题，锁屏提醒页也是浅色，不再是「永远是黑的那一页」。
///
/// 以前这里写死过一套 `lockScreen` 深色：用户反馈「切浅色主题后提醒页还是全黑」，
/// 根因就是它——那一页根本不去看当前主题。
class StrongReminderPalette {
  const StrongReminderPalette({
    required this.brightness,
    required this.background,
    required this.card,
    required this.ink,
    required this.secondary,
    this.dense = false,
  });

  /// 这套颜色对应的明暗。优先级条也按它取色。
  final Brightness brightness;

  /// 页面底色。
  final Color background;

  /// 卡片（轨道 / 圆钮）底色。
  final Color card;

  /// 正文：标题、箭头。
  final Color ink;

  /// 次要信息：时间、手势提示。
  final Color secondary;

  /// 紧凑密度（设置 → 外观 → 信息密度）。只收按钮/轨道的尺寸，不换颜色。
  final bool dense;

  /// 按明暗取一套。浅色那套是白底 + 深字，白底上的次要文字对比度 6.5:1。
  static StrongReminderPalette of(Brightness brightness,
          {bool dense = false}) =>
      brightness == Brightness.dark
          ? StrongReminderPalette(
              brightness: Brightness.dark,
              background: const Color(0xFF0B0B0A),
              card: const Color(0xFF151513),
              ink: const Color(0xFFF4F4F1),
              secondary: const Color(0xFFA6A6A1),
              dense: dense,
            )
          : StrongReminderPalette(
              brightness: Brightness.light,
              background: const Color(0xFFFFFFFF),
              card: const Color(0xFFF7F7F5),
              ink: const Color(0xFF0A0A0A),
              secondary: const Color(0xFF5E5E5E),
              dense: dense,
            );
}

/// 强提醒的全屏页面。
///
/// 设计意图：用户正在做别的事，甚至锁着屏，这一页要**占满屏幕**把他拉到任务上。
/// 它没有顶栏、没有返回键，出口是：**右滑完成**、**上滑关闭**、稍后 5 分钟。
///
/// 锁屏上弹的也是这一页：原生独立入口 `lib/strong_reminder_main.dart` 直接复用它，
/// 所以锁屏页和主应用里的提醒页是同一套视觉与手势。
///
/// 它是「借」应用的一个页面，不是一个独立页面：关掉之后要让用户回到他原本在用的
/// 东西（见 [_leaveApp]），而不是把他丢进 RemindSync 的首页。
///
/// ## 这一页自己会关（重要）
///
/// 强提醒本来就是**打扰**：亮屏、震动、占满整个屏幕。但打扰必须有上限——用户
/// 反馈「弹出来就一直亮着、一直在震，耗电」。所以这一页最多停留
/// [StrongReminderScreen.autoCloseAfter]（默认 5 分钟），到点**自己收回去**。
///
/// 自动关闭**只关页面**：不标记完成，也不排下一次提醒。任务还在列表里，
/// 和「上滑关闭」是同一件事。
///
/// 原生侧还有一道看门狗（`StrongReminderFlutterActivity` 里的兜底），万一 Dart
/// 这一侧卡住、引擎没起来，锁屏上那一页也一定会被收掉，屏幕不会一直亮着。
class StrongReminderScreen extends StatefulWidget {
  const StrongReminderScreen({
    super.key,
    required this.task,
    required this.onComplete,
    required this.onSnooze,
    this.snoozeMinutes = defaultSnoozeMinutes,
    this.priorityColor,
    this.autoCloseAfter = defaultAutoCloseAfter,
  });

  final TaskItem task;

  /// 标记完成（由调用方写库并撤掉提醒）。
  final Future<void> Function() onComplete;

  /// 稍后提醒：调用方把下一次提醒排到 [minutes] 分钟之后。
  ///
  /// 返回 **true 表示真的排上了**。锁屏那一页拿这个结果决定要不要给用户看
  /// 「已稍后 N 分钟」——排不上却报成功，比不提示更糟。
  final Future<bool> Function(int minutes) onSnooze;

  /// 稍后多少分钟。默认 5，调用方可以改（分钟数只在这里定义一次）。
  final int snoozeMinutes;

  /// 标题上方那条优先级色条的颜色。
  ///
  /// 不给就按 [TaskItem.priority] 自己算（主应用里那一页走的就是这条）。
  /// 锁屏上那个**独立引擎**给不了这一档颜色：它在另一个进程里，读不到用户
  /// 在外观里改过的优先级配色（那些值在主应用的内存里）。所以那里把颜色
  /// 本身带过来（十六进制），提醒页直接用——不然锁屏上的那条线永远是一档灰。
  final Color? priorityColor;

  /// 这一页最多停留多久：到点自动关闭。
  ///
  /// 只是一个上限，不是一个「响铃时长」：到点时页面自己收回去，震动也停。
  /// 传 [Duration.zero] 表示不自动关（测试用）。
  final Duration autoCloseAfter;

  /// 默认上限：5 分钟。
  ///
  /// 5 分钟是「人真的没看见」和「页面一直亮着耗电」之间的折中：够一个人从
  /// 口袋里掏出手机处理完，又不至于让屏幕和马达一直烧电。
  static const Duration defaultAutoCloseAfter = Duration(minutes: 5);

  /// 「稍后」的默认分钟数。
  static const int defaultSnoozeMinutes = 5;

  /// 右滑完成的阈值：滑过页面宽度的 30% 就算数。
  static const double completeFraction = 0.30;

  /// 上滑关闭的阈值：滑过页面高度的 30% 就算数。
  ///
  /// 以前阈值是 60%、拖动的上限还被写死在 -260，两个数一撞就永远划不掉——
  /// 「上滑关闭」坏了整整一版。现在上限跟着屏幕高度走，阈值也降到 30%。
  static const double closeFraction = 0.30;

  /// 快速一甩（fling）也算数：速度门槛（px/s）。
  static const double flingVelocity = 800;

  /// 一甩至少要移动这么多，避免误触。
  static const double flingDistance = 48;

  @override
  State<StrongReminderScreen> createState() => _StrongReminderScreenState();
}

class _StrongReminderScreenState extends State<StrongReminderScreen> {
  static const MethodChannel _native = MethodChannel('app.remindsync/reminder');

  /// 上滑的位移（<= 0）。
  double _dragUp = 0;

  /// 右滑的位移（>= 0）。
  double _swipeRight = 0;

  /// 滑动完成那条轨道可用的宽度，按它算手柄走到哪。
  double _trackWidth = 1;

  /// 正在收尾：淡出，之后不再接受手势。
  bool _closing = false;

  /// 已经触发过一个动作，别让第二个手势 / 点击再触发一遍。
  bool _handled = false;

  /// 页面上那句轻提示（「已稍后 5 分钟」/ 失败）。为空就不画。
  String? _notice;

  /// 自动关闭还剩多久。
  ///
  /// 用 [ValueNotifier] 是为了让倒计时那一小块自己更新，不必把整页重建一遍
  /// ——拖动的时候整页每帧重建，本身就是卡顿的一个来源。
  final ValueNotifier<Duration> _remaining = ValueNotifier(Duration.zero);

  /// 每秒走一格。走到头就自动关页。
  Timer? _ticker;

  /// 屏幕尺寸。拖动的每一帧都要拿它算阈值，缓存起来，别每帧去问 MediaQuery。
  Size _screenSize = Size.zero;

  @override
  void initState() {
    super.initState();
    // 强震动一直循环，直到用户处理掉这一页。
    //
    // 节奏用的是用户在「外观」里选的那一档（`StrongVibrationPreference.selected`
    // 在应用启动 / 锁屏引擎启动前就读好了），随参数一起交给原生：原生只照着
    // 播，不自己再写一份节奏。
    _native
        .invokeMethod<void>(
          'vibrateStrong',
          StrongVibrationPreference.selected.toChannelArguments(),
        )
        .catchError((_) {});
    _startAutoClose();
  }

  /// 起自动关闭的计时器。
  ///
  /// 一秒一格既是倒计时的来源，也是到点的开关——只有这一个计时器，不会出现
  /// 「倒计时显示还有 3 秒但页面已经关了」这种两套时间打架的情况。
  void _startAutoClose() {
    final total = widget.autoCloseAfter;
    if (total <= Duration.zero) return;
    _remaining.value = total;
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      final left = _remaining.value - const Duration(seconds: 1);
      if (left <= Duration.zero) {
        timer.cancel();
        _remaining.value = Duration.zero;
        _autoClose();
      } else {
        _remaining.value = left;
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 屏幕尺寸缓存一次就够：拖动的每一帧都要用它算阈值。
    _screenSize = MediaQuery.sizeOf(context);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _ticker = null;
    _remaining.dispose();
    _native.invokeMethod<void>('stopVibration').catchError((_) {});
    super.dispose();
  }

  /// 到点自动关闭：只把页面收掉，不动任务。
  void _autoClose() {
    if (_handled || _closing) return;
    _handled = true;
    unawaited(_leaveApp());
  }

  /// 轨道上的文案：最长 10 个字，超出打省略号。
  String get _slideLabel {
    final text = tr('滑动标记已完成');
    if (text.runes.length <= 10) return text;
    return '${String.fromCharCodes(text.runes.take(9))}…';
  }

  /* ------------------------------------------------------------ 手势 */

  void _onHorizontalUpdate(DragUpdateDetails details) {
    if (_handled) return;
    final delta = details.primaryDelta ?? 0;
    setState(() {
      // 往右才跟手；往左按 20% 跟一点（阻尼），给「方向不对」一点反馈。
      _swipeRight = (_swipeRight + (delta > 0 ? delta : delta * 0.2))
          .clamp(0.0, double.infinity);
    });
  }

  void _onHorizontalEnd(DragEndDetails details) {
    if (_handled) return;
    final width = _screenSize.width;
    final velocity = details.velocity.pixelsPerSecond.dx;
    // 位移够远，或者在位移够的前提下甩得够快。
    final far = _swipeRight >= width * StrongReminderScreen.completeFraction;
    final flung = velocity >= StrongReminderScreen.flingVelocity &&
        _swipeRight >= StrongReminderScreen.flingDistance;
    if (far || flung) {
      _complete();
    } else {
      setState(() => _swipeRight = 0);
    }
  }

  void _onHorizontalCancel() {
    if (_swipeRight != 0) setState(() => _swipeRight = 0);
  }

  void _onVerticalUpdate(DragUpdateDetails details) {
    if (_handled) return;
    final delta = details.primaryDelta ?? 0;
    setState(() {
      // 往上滑才有效；往下按 20% 跟手（阻尼）。上限跟着屏幕高度走：以前写死
      // -260，而关闭需要滑过屏幕的 60%，于是永远达不到——「上滑划不掉」的根因。
      final limit = -_screenSize.height;
      _dragUp =
          (_dragUp + (delta < 0 ? delta : delta * 0.2)).clamp(limit, 40.0);
    });
  }

  void _onVerticalEnd(DragEndDetails details) {
    if (_handled) return;
    final height = _screenSize.height;
    final velocity = details.velocity.pixelsPerSecond.dy;
    final far = _dragUp <= -height * StrongReminderScreen.closeFraction;
    final flung = velocity <= -StrongReminderScreen.flingVelocity &&
        _dragUp <= -StrongReminderScreen.flingDistance;
    if (far || flung) {
      _leaveApp();
    } else {
      setState(() => _dragUp = 0);
    }
  }

  /* ------------------------------------------------------------ 动作 */

  /// 右滑 / 点轨道：标记完成。
  ///
  /// **先关页面，再落库。**
  ///
  /// 以前是反过来的：写库、撤提醒、重载列表全做完，页面才关。而「撤提醒」
  /// 这一步要把 8 条普通提醒 + 10 个强提醒 key 一条条撤回去（19 次平台通道
  /// 往返），数据库再慢一点，用户划完就看到页面还杵在原地——**按了没反应**，
  /// 视觉上完全对不上反馈。
  ///
  /// 现在页面立刻退场，落库在后面自己跑完。落库失败也只能记日志：页面已经
  /// 关了，但任务还在列表里，用户下次打开还看得见（没被误标成完成）。
  Future<void> _complete() async {
    if (_handled) return;
    _handled = true;
    Haptics.medium();
    // 动作**并行**做：Dart 路由不等它，原生那一侧（锁屏页要 finish 掉那个
    // Activity）才需要等它落库，见 [_leaveApp]。
    final action = _runComplete();
    await _leaveApp(waitFor: action);
  }

  /// 真正的落库动作。页面已经关了就只能记日志。
  Future<void> _runComplete() async {
    try {
      await widget.onComplete();
    } catch (error) {
      debugPrint('strong reminder complete failed: $error');
    }
  }

  /// 点「稍后 N 分钟」。
  ///
  /// 调用方负责把闹钟**真的排到** N 分钟之后（锁屏那一页是在原生侧排的，见
  /// `StrongReminderFlutterActivity.snooze`）。这里只在排上之后给一句轻提示再
  /// 关页面：用户点了按钮，得看见「它确实记下了」。
  Future<void> _snooze() async {
    if (_handled) return;
    _handled = true;
    Haptics.select();
    final minutes = widget.snoozeMinutes;
    var scheduled = false;
    try {
      // 最多等 5 秒：排下一次提醒不该把用户按在这儿。真卡死了就当没排上，
      // 留在页面上让用户再点一次，或者直接右滑完成。
      scheduled = await widget
          .onSnooze(minutes)
          .timeout(const Duration(seconds: 5));
    } catch (error) {
      debugPrint('strong reminder snooze failed: $error');
    }
    if (!mounted) return;
    if (!scheduled) {
      // 没排上就别假装成功：留在页面上，用户还能再点一次，或者直接右滑完成。
      setState(() {
        _handled = false;
        _notice = tr('没能安排稍后提醒，请再试一次');
      });
      return;
    }
    setState(() => _notice = tr('已稍后 {n} 分钟', args: {'n': '$minutes'}));
    // 让提示看得清再走：默认 220ms 的收尾动画一闪而过，用户根本不知道
    // 刚才那一下点到了什么。
    await Future<void>.delayed(const Duration(milliseconds: 700));
    await _leaveApp();
  }

  /// 关闭这一页，并把用户送回他刚才在用的应用。
  ///
  /// 先缩一点、淡出，再离开：别让页面「啪」一下没了。
  ///
  /// [waitFor]：需要**先**落库再退场的动作。锁屏那一页的「完成 / 稍后」是
  /// 写进原生队列的，Activity 一 finish 通道就断了，所以原生那一侧要等它。
  /// 但**页面不等**：Dart 路由立刻退场（用户马上看到反馈），只有原生收尾
  /// 在后面排队。
  Future<void> _leaveApp({Future<void>? waitFor}) async {
    if (_closing) return;
    _closing = true;
    // 导航器提前取好：等收尾动画走完，这个 context 就不能用了。
    final navigator = Navigator.of(context);
    if (mounted) setState(() {});
    // 平台通道的通知**不等**：它在平台主线程上跑，可能正被震动循环占着，
    // 等它回来再关页面，用户看到的就是「按了没反应」。
    unawaited(_native.invokeMethod<void>('stopVibration').catchError((_) {}));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    navigator.maybePop();
    if (waitFor != null) {
      try {
        await waitFor.timeout(const Duration(seconds: 3));
      } on Object {
        // 等不到就照样走：页面不能因为一个慢动作卡在这儿。
      }
    }
    // 把整个任务栈压到后台：用户看到的就回到他原来的界面。
    // 锁屏那一页的通道处理是 finish()，效果一样。
    unawaited(_native.invokeMethod<void>('leaveApp').catchError((_) {}));
  }

  /* ------------------------------------------------------------ 界面 */

  @override
  Widget build(BuildContext context) {
    // 跟着当前主题走：锁屏那个独立引擎也用它自己的 Theme 解析出明暗
    // （见 lib/strong_reminder_main.dart），所以这一页不再有「锁屏固定深色」。
    final palette = StrongReminderPalette.of(
      Theme.of(context).brightness,
      dense: AppPrefs.compact,
    );
    final task = widget.task;
    final due = task.dueAt;
    // 紧凑密度只收控件尺寸：圆钮 / 轨道从 72 收到 56，其余排版不动。
    final control = palette.dense ? 56.0 : 72.0;
    final clock = due == null
        ? ''
        : '${due.hour.toString().padLeft(2, '0')}:'
            '${due.minute.toString().padLeft(2, '0')}';
    final tablet = MediaQuery.sizeOf(context).shortestSide >= 600;

    return Scaffold(
      backgroundColor: palette.background,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 横竖各一个拖动识别器：Flutter 的手势竞技场按手指真正移动的方向挑一个，
        // 所以「右滑完成」和「上滑关闭」不会互相抢，不需要自己比主轴位移。
        onHorizontalDragUpdate: _onHorizontalUpdate,
        onHorizontalDragEnd: _onHorizontalEnd,
        onHorizontalDragCancel: _onHorizontalCancel,
        onVerticalDragUpdate: _onVerticalUpdate,
        onVerticalDragEnd: _onVerticalEnd,
        // 关闭前淡出 + 轻微缩小：给用户一个「它被收走了」的收尾。
        child: AnimatedOpacity(
          opacity: _closing ? 0 : 1,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          child: AnimatedScale(
            scale: _closing ? 0.94 : 1,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: Column(
                  children: [
                    const Spacer(flex: 3),
                    Container(
                      key: const ValueKey('strong-reminder-priority-bar'),
                      height: 10,
                      decoration: BoxDecoration(
                        color: widget.priorityColor ??
                            _priorityColor(task.priority, palette.brightness),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      task.title.trim().isEmpty
                          ? tr('未命名任务')
                          : task.title.trim(),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        // 平板屏幕大，34sp 会显得小气；按设备放大一档。
                        fontSize: tablet ? 46 : 34,
                        height: 1.2,
                        fontWeight: FontWeight.w900,
                        color: palette.ink,
                      ),
                    ),
                    if (clock.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        clock,
                        style: TextStyle(
                          fontSize: tablet ? 34 : 26,
                          fontWeight: FontWeight.w700,
                          color: palette.secondary,
                        ),
                      ),
                    ],
                    const Spacer(flex: 4),
                    // 上滑关闭：箭头也可以直接点。
                    GestureDetector(
                      onTap: _leaveApp,
                      child: Opacity(
                        opacity: 0.55,
                        child: SvgPicture.string(
                          _iconUp,
                          width: 64,
                          height: 64,
                          colorFilter:
                              ColorFilter.mode(palette.ink, BlendMode.srcIn),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // 上滑时只让这块（箭头 + 文字）跟着手指走，页面别的内容不动。
                    Transform.translate(
                      offset: Offset(0, _dragUp),
                      child: Text(
                        tr('上滑关闭页面'),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: palette.secondary,
                        ),
                      ),
                    ),
                    const Spacer(flex: 2),
                    // 轻提示（「已稍后 5 分钟」）和自动关闭的倒计时**共用页面底部
                    // 的一个位置**：都在「滑动完成」那条轨道的正上方、左右居中。
                    //
                    //  * 倒计时放这儿，是因为它是「这一页的说明」，不是「任务的内容」。
                    //    放在标题下面时它会跟时间和标题抢注意力，用户先看到的是
                    //    一行倒计时，而不是他该做的事；
                    //  * 提示优先——那时页面马上就要关了，倒计时已经没意义。
                    if (_notice != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        key: const ValueKey('strong-reminder-notice'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: palette.card,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _notice!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: palette.ink,
                          ),
                        ),
                      ),
                    ] else if (widget.autoCloseAfter > Duration.zero) ...[
                      const SizedBox(height: 16),
                      // 「还有多久自动关闭」：用户一眼就知道这一页不会赖着不走。
                      // 放在底部就不用跟标题抢注意力了。
                      _AutoCloseCountdown(
                        remaining: _remaining,
                        // 「动画效果」关掉时不走秒：界面变成纯静态。
                        ticking: AppearanceAccess.motionEnabled,
                        color: palette.secondary,
                      ),
                    ],
                    const SizedBox(height: 18),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        // 两个按钮并排：左边一个圆钮，右边占满剩下的，中间 14 的空隙。
                        _trackWidth = (constraints.maxWidth - control - 14 - 16)
                            .clamp(1.0, double.infinity);
                        return Row(
                          children: [
                            // 稍后 N 分钟（备选入口，手势仍是主入口）。
                            GestureDetector(
                              key: const ValueKey('strong-reminder-snooze'),
                              onTap: _snooze,
                              child: Container(
                                width: control,
                                height: control,
                                decoration: BoxDecoration(
                                  color: palette.card,
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: SvgPicture.string(
                                    _iconTimer5,
                                    width: 30,
                                    height: 30,
                                    colorFilter: ColorFilter.mode(
                                        palette.ink, BlendMode.srcIn),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            // 滑动完成那条轨道。手势在整页那一层识别，这里只管画：
                            // 手柄跟着右滑走，走到轨道尽头为止；点一下也算完成。
                            Expanded(
                              child: GestureDetector(
                                onTap: _complete,
                                child: Container(
                                  height: control,
                                  decoration: BoxDecoration(
                                    color: palette.card,
                                    // 胶囊：两端全圆头（取高度的一半），而不是固定圆角。
                                    borderRadius:
                                        BorderRadius.circular(control / 2),
                                  ),
                                  child: Row(
                                    children: [
                                      const SizedBox(width: 8),
                                      Transform.translate(
                                        offset: Offset(
                                          _swipeRight.clamp(0.0, _trackWidth),
                                          0,
                                        ),
                                        child: SvgPicture.string(
                                          _iconArrowRight,
                                          width: 56,
                                          height: 56,
                                          colorFilter: ColorFilter.mode(
                                              palette.ink, BlendMode.srcIn),
                                        ),
                                      ),
                                      // 手柄和文字之间只留 8px。
                                      const SizedBox(width: 8),
                                      // 字号与「上滑关闭页面」一致（15）。
                                      Flexible(
                                        child: Text(
                                          _slideLabel,
                                          maxLines: 1,
                                          softWrap: false,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: palette.ink,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 优先级条的颜色按**这一页实际解析出来的明暗**取。
  ///
  /// 以前读的是 `AppColors.priorityX`，也就是全局 `_dark`：锁屏那个独立引擎从来
  /// 没调过 `applyBrightness`，于是深色页面上画的是浅色那一档的灰，`none` 档
  /// （#C9C9C9）几乎看不见。现在明暗由 palette 带进来，两边一致。
  Color _priorityColor(Priority priority, Brightness brightness) =>
      switch (priority) {
        Priority.high => AppColors.priorityHighFor(brightness),
        Priority.medium => AppColors.priorityMediumFor(brightness),
        Priority.low => AppColors.priorityLowFor(brightness),
        Priority.none => AppColors.priorityNoneFor(brightness),
      };
}

/// 「还有多久自动关闭」的倒计时。
///
/// 单独一个 widget：它只监听 [_remaining]，每秒只重建自己这一小块，
/// 不会把整页（以及正在拖动的部分）一起重建。
///
/// [ticking] 为 false 时（用户在外观里关掉了「动画效果」）显示固定的
/// 起始值，不再一秒一秒跳——界面变成纯静态，这是那个开关的意思。
class _AutoCloseCountdown extends StatelessWidget {
  const _AutoCloseCountdown({
    required this.remaining,
    required this.ticking,
    required this.color,
  });

  final ValueListenable<Duration> remaining;

  /// 是否走秒。
  final bool ticking;

  /// 次要文字的颜色。
  final Color color;

  /// 剩余时间写成「分:秒」。
  static String _clock(Duration value) {
    final total = value.isNegative ? 0 : value.inSeconds;
    final minutes = total ~/ 60;
    final seconds = total % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: remaining,
      builder: (context, left, _) {
        // 不走秒的时候显示起始值（5:00），别让用户以为倒计时坏了。
        final shown = ticking ? left : const Duration(minutes: 5);
        // 它是页脚一样的一行说明，不是一颗胶囊：胶囊在底部太抢眼，
        // 反而把「滑动完成」那条轨道压住了。
        return Container(
          key: const ValueKey('strong-reminder-autoclose'),
          alignment: Alignment.center,
          child: Text(
            tr('这一页将在 {t} 后自动关闭', args: {'t': _clock(shown)}),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        );
      },
    );
  }
}

/// 「稍后 5 分钟」：带数字 5 的计时器（Material Symbols Light）。
const String _iconTimer5 =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="currentColor" d="M13.308 16.635q.42 0 .71-.3t.29-.72V13.5q0-.402-.3-.701q-.298-.299-.7-.299h-2.616v-2.134h3.116q.213 0 .357-.144q.143-.143.143-.356q0-.214-.143-.357t-.357-.143H10.5q-.348 0-.578.23q-.23.229-.23.577v2.52q0 .348.23.577q.23.23.578.23h2.808v2.135h-3.116q-.213 0-.356.143q-.144.143-.144.357q0 .213.144.356t.356.144zM9.885 2.5q-.214 0-.357-.143q-.144-.144-.144-.357t.144-.357t.357-.143h4.23q.214 0 .357.143q.144.144.144.357t-.144.357q-.143.143-.356.143zm-.997 17.874q-1.455-.626-2.546-1.716t-1.716-2.545T4 13t.626-3.113t1.716-2.545t2.546-1.716T12 5q1.454 0 2.812.52t2.492 1.469l.738-.739q.14-.14.345-.15t.363.15t.16.354t-.16.354l-.738.738q.95 1.135 1.469 2.493T20 13q0 1.658-.626 3.113t-1.716 2.545t-2.546 1.716T12 21t-3.113-.626"/></svg>';

/// 上滑关闭：圆形里的上箭头（Mage Icons）。
const String _iconUp =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="currentColor" d="M12 1.75A10.25 10.25 0 1 0 22.25 12A10.26 10.26 0 0 0 12 1.75m5.24 12.63a1 1 0 0 1-1.41 0l-3.87-3.82l-3.77 3.81a1.004 1.004 0 0 1-1.44-1.4l3.69-3.77a2.1 2.1 0 0 1 .7-.48a2.2 2.2 0 0 1 1.63 0c.263.108.5.268.7.47l3.77 3.77a1 1 0 0 1 0 1.42"/></svg>';

/// 滑动完成的手柄：圆形里的右箭头（Mage Icons）。
const String _iconArrowRight =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="currentColor" d="M12 1.75A10.25 10.25 0 1 0 22.25 12A10.26 10.26 0 0 0 12 1.75m3.28 11a2.1 2.1 0 0 1-.46.69l-3.78 3.78a1 1 0 0 1-1.41-1.42l3.82-3.87l-3.81-3.77a1.004 1.004 0 1 1 1.4-1.44l3.77 3.69c.204.2.367.438.48.7c.104.261.158.54.16.82a2.1 2.1 0 0 1-.17.85z"/></svg>';

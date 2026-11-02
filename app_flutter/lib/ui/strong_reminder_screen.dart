import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'theme.dart';

/// 强提醒的全屏页面。
///
/// 设计意图：用户正在做别的事，甚至锁着屏，这一页要**占满屏幕**把他拉到任务上。
/// 它没有顶栏、没有返回键，只有三个出口：上滑关掉、稍后 5 分钟、滑动标记完成。
///
/// 它是「借」应用的一个页面，不是一个独立页面：关掉之后要让用户回到他原本在用的
/// 东西（见 [_leaveApp]），而不是把他丢进 RemindSync 的首页。
class StrongReminderScreen extends StatefulWidget {
  const StrongReminderScreen({
    super.key,
    required this.task,
    required this.onComplete,
    required this.onSnooze,
  });

  final TaskItem task;

  /// 标记完成（由调用方写库并撤掉提醒）。
  final Future<void> Function() onComplete;

  /// 稍后提醒（分钟数由页面决定）。
  final Future<void> Function(int minutes) onSnooze;

  @override
  State<StrongReminderScreen> createState() => _StrongReminderScreenState();
}

class _StrongReminderScreenState extends State<StrongReminderScreen> {
  static const MethodChannel _native = MethodChannel('app.remindsync/reminder');

  double _dragUp = 0;
  double _slide = 0;

  /// 滑动完成那条轨道可用的宽度，按它算百分比。
  double _trackWidth = 1;

  @override
  void initState() {
    super.initState();
    // 强震动一直循环，直到用户处理掉这一页。
    _native.invokeMethod<void>('vibrateStrong').catchError((_) {});
  }

  @override
  void dispose() {
    _native.invokeMethod<void>('stopVibration').catchError((_) {});
    super.dispose();
  }

  /// 关闭这一页，并把用户送回他刚才在用的应用。
  /// 关闭动画：先缩一点、淡出，再离开。
  bool _closing = false;

  /// 轨道上的文案：最长 10 个字，超出打省略号。
  String get _slideLabel {
    final text = tr('滑动标记已完成');
    if (text.runes.length <= 10) return text;
    return '${String.fromCharCodes(text.runes.take(9))}…';
  }

  Future<void> _leaveApp() async {
    if (_closing) return;
    if (mounted) {
      setState(() => _closing = true);
      // 220ms 的收尾，别让页面「啪」一下没了。
      await Future<void>.delayed(const Duration(milliseconds: 220));
    }
    await _native.invokeMethod<void>('stopVibration').catchError((_) {});
    if (mounted) Navigator.of(context).maybePop();
    // 把整个任务栈压到后台：用户看到的就回到他原来的界面。
    await _native.invokeMethod<void>('leaveApp').catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final due = task.dueAt;
    final clock = due == null
        ? ''
        : '${due.hour.toString().padLeft(2, '0')}:${due.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (_) {},
        onVerticalDragUpdate: (details) {
          final delta = details.primaryDelta ?? 0;
          setState(() {
            // 往上滑才有效；往下按 20% 跟手（阻尼）。
            // 上限跟着屏幕高度走：以前写死 -260，而关闭需要滑过屏幕的 60%，
            // 于是永远达不到——这也是「上滑划不掉」的根因。
            final limit = -MediaQuery.of(context).size.height;
            _dragUp =
                (_dragUp + (delta < 0 ? delta : delta * 0.2)).clamp(limit, 40.0);
          });
        },
        onVerticalDragEnd: (details) {
          // 要滑过屏幕高度的 60% 才算数：短促一划不该误关。
          final height = MediaQuery.of(context).size.height;
          if (_dragUp < -height * 0.6) {
            _leaveApp();
          } else {
            setState(() => _dragUp = 0);
          }
        },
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
                    height: 10,
                    decoration: BoxDecoration(
                      color: _priorityColor(task.priority),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    task.title.trim().isEmpty ? tr('未命名任务') : task.title.trim(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      // 平板屏幕大，34sp 会显得小气；按设备放大一档。
                      fontSize:
                          MediaQuery.sizeOf(context).shortestSide >= 600 ? 46 : 34,
                      height: 1.2,
                      fontWeight: FontWeight.w900,
                      color: AppColors.ink,
                    ),
                  ),
                  if (clock.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      clock,
                      style: TextStyle(
                        fontSize: MediaQuery.sizeOf(context).shortestSide >= 600
                            ? 34
                            : 26,
                        fontWeight: FontWeight.w700,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                  ],
                  const Spacer(flex: 4),
                  // 上滑时只让这块（箭头 + 文字）跟着手指走，页面别的内容不动。
                  Transform.translate(
                    offset: Offset(0, _dragUp),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                  GestureDetector(
                    onTap: _leaveApp,
                    child: Opacity(
                      opacity: 0.55,
                      child: SvgPicture.string(
                        _iconUp,
                        width: 64,
                        height: 64,
                        colorFilter:
                            ColorFilter.mode(AppColors.ink, BlendMode.srcIn),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    tr('上滑关闭页面'),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkTertiary,
                    ),
                  ),
                      ],
                    ),
                  ),
                  const Spacer(flex: 2),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      // 两个按钮并排：左边 72 的圆，右边占满剩下的，中间 14 的空隙。
                      _trackWidth = constraints.maxWidth - 72 - 14 - 16;
                      return Row(
                        children: [
                          // 稍后 5 分钟。
                          GestureDetector(
                            onTap: () async {
                              Haptics.select();
                              await widget.onSnooze(5);
                              await _leaveApp();
                            },
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: SvgPicture.string(
                                  _iconTimer5,
                                  width: 30,
                                  height: 30,
                                  colorFilter: ColorFilter.mode(
                                      AppColors.ink, BlendMode.srcIn),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: GestureDetector(
                              onHorizontalDragUpdate: (details) {
                                setState(() {
                                  _slide =
                                      (_slide + (details.primaryDelta ?? 0))
                                          .clamp(0.0, _trackWidth);
                                });
                              },
                              onHorizontalDragEnd: (_) async {
                                // 滑过轨道的 60% 才算标记完成。
                                if (_slide > _trackWidth * 0.6) {
                                  Haptics.medium();
                                  await widget.onComplete();
                                  await _leaveApp();
                                } else {
                                  setState(() => _slide = 0);
                                }
                              },
                              child: Container(
                                height: 72,
                                decoration: BoxDecoration(
                                  color: AppColors.surface,
                                  borderRadius: BorderRadius.circular(36),
                                ),
                                child: Row(
                                  children: [
                                    const SizedBox(width: 8),
                                    Transform.translate(
                                      offset: Offset(_slide, 0),
                                      child: SvgPicture.string(
                                        _iconArrowRight,
                                        width: 56,
                                        height: 56,
                                        colorFilter: ColorFilter.mode(
                                            AppColors.ink, BlendMode.srcIn),
                                      ),
                                    ),
                                    // 手柄和文字之间只留 8px。
                                    const SizedBox(width: 8),
                                    // 字号与「上滑关闭页面」一致（15），
                                    // 不再为了塞进轨道把字缩成一小撮。
                                    Flexible(
                                      child: Text(
                                        // 超过 10 个字就打省略号：轨道放不下那么长的话。
                                        _slideLabel,
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.ink,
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

  Color _priorityColor(Priority priority) => switch (priority) {
        Priority.high => AppColors.priorityHigh,
        Priority.medium => AppColors.priorityMedium,
        Priority.low => AppColors.priorityLow,
        Priority.none => AppColors.priorityNone,
      };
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

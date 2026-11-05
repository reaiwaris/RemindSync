import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/onboarding.dart';
import '../l10n/app_locale.dart';
import 'theme.dart';

/// 引导里的一步：高亮某个真实控件，旁边放一段解释。
///
/// [target] 是一个挂在真实控件上的 [GlobalKey]。取不到它的 RenderBox 时这一步
/// 会被**跳过**（不是崩，也不是画一块空的遮罩）：布局换过、控件被藏起来，引导
/// 都还应该走得下去。
class SpotlightStep {
  const SpotlightStep({
    required this.title,
    required this.body,
    required this.target,
    this.holePadding = 10,
    this.borderRadius = 20,
    this.circle = false,
  });

  /// 气泡标题（一句话）。
  final String title;

  /// 气泡正文（一句话）。
  final String body;

  /// 要高亮的控件。
  final GlobalKey target;

  /// 镂空比控件本身大出多少：描边要留一点余量，不然贴着图标画很难看。
  final double holePadding;

  /// 镂空的圆角。控件本身是圆的（比如加号按钮）时用 [circle]。
  final double borderRadius;

  /// 镂空画成正圆（半径 = 短边的一半）。
  final bool circle;
}

/// 现在该不该自动弹引导：只在「新用户第一次启动」时弹。
///
/// 两个条件缺一不可：
///   · [OnboardingGuide.loaded]：本地状态已经读过。没读过就弹，会在真正读出
///     「已经看过」之后再弹一次（老用户每次冷启动都被挡一下）。
///   · [OnboardingGuide.seen] 为 false：跳过或走完过的人不再看。
bool get shouldShowOnboarding =>
    OnboardingGuide.loaded && !OnboardingGuide.seen;

/// 播一遍引导；走完或者点「跳过」都把「看过了」落盘。
Future<void> runOnboarding(
  BuildContext context, {
  required List<SpotlightStep> steps,
  VoidCallback? onFinished,
}) {
  return showSpotlightTour(
    context,
    steps: steps,
    onFinished: () {
      // 先落盘再回调：回调里常常要重建首页，别让它抢在前面。
      unawaited(OnboardingGuide.markSeen());
      onFinished?.call();
    },
  );
}

/// 弹出聚光灯引导。
///
/// 用 [showGeneralDialog] 而不是在首页里垫一层 Stack：首页的底部栏是
/// `Scaffold.bottomNavigationBar`，画在 body 之上，挂在 body 里的遮罩盖不住它，
/// 也挡不住点它。弹到路由层就什么都盖得住——底部栏、顶栏，连以后可能加的浮层。
///
/// 进出只做 200ms 的 fade（这一层）；气泡自己再做一个 200ms 的 scale。
Future<void> showSpotlightTour(
  BuildContext context, {
  required List<SpotlightStep> steps,
  VoidCallback? onFinished,
}) {
  return showGeneralDialog<void>(
    context: context,
    // 点遮罩不关：手滑一下就把引导关了，用户就再也见不到它了。
    barrierDismissible: false,
    barrierLabel: tr('新手引导'),
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, animation, secondaryAnimation) =>
        SpotlightTour(steps: steps, onFinished: onFinished),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      );
    },
  );
}

/// 半透明遮罩 + 圆角镂空 + 说明气泡。
class SpotlightTour extends StatefulWidget {
  const SpotlightTour({super.key, required this.steps, this.onFinished});

  final List<SpotlightStep> steps;

  /// 走完或者跳过之后调一次（在路由 pop 之后）。
  final VoidCallback? onFinished;

  @override
  State<SpotlightTour> createState() => _SpotlightTourState();
}

class _SpotlightTourState extends State<SpotlightTour> {
  /// 这一层的根。所有坐标都换算到它里面：路由是全屏的，但别假设「全屏」等于
  /// 「和屏幕原点重合」。
  final GlobalKey _rootKey = GlobalKey(debugLabel: 'spotlight-root');

  /// 定位之后留下的步骤；null = 还没定位。
  List<SpotlightStep>? _steps;
  int _index = 0;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    // 第一帧之后才知道每个目标在哪儿。
    WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
  }

  /// 只留下「现在真的找得到控件」的步骤。
  void _locate() {
    if (!mounted || _steps != null) return;
    final found = <SpotlightStep>[
      for (final step in widget.steps)
        if (_rectOf(step) != null) step,
    ];
    if (found.isEmpty) {
      // 一个都定位不到：安静地收场，别留一块挡住整个应用的遮罩。
      _finish();
      return;
    }
    setState(() => _steps = found);
  }

  /// 控件在遮罩层坐标系里的矩形；取不到（还没挂上 / 没有布局 / 尺寸为零）返回 null。
  Rect? _rectOf(SpotlightStep step) {
    final element = step.target.currentContext;
    if (element == null) return null;
    final box = element.findRenderObject();
    final root = _rootKey.currentContext?.findRenderObject();
    if (box is! RenderBox || root is! RenderBox) return null;
    if (!box.hasSize || box.size.isEmpty) return null;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: root);
    return topLeft & box.size;
  }

  void _next() {
    final steps = _steps;
    if (steps == null) return;
    var next = _index + 1;
    // 中间某一步的控件刚好没了：跳过它，别停在一块没有高亮的遮罩上。
    while (next < steps.length && _rectOf(steps[next]) == null) {
      next += 1;
    }
    if (next >= steps.length) {
      _finish();
      return;
    }
    setState(() => _index = next);
  }

  void _skip() => _finish();

  void _finish() {
    if (_closing) return;
    _closing = true;
    final navigator = Navigator.of(context);
    final finished = widget.onFinished;
    navigator.pop();
    finished?.call();
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    if (steps == null) {
      // 定位之前不画东西：路由的进出动画本来就是从透明开始的，这一帧看不见。
      return SizedBox.expand(key: _rootKey);
    }

    final root = _rootKey.currentContext?.findRenderObject();
    final size = root is RenderBox && root.hasSize
        ? root.size
        : MediaQuery.sizeOf(context);
    final step = steps[_index.clamp(0, steps.length - 1)];
    final targetRect = _rectOf(step);
    // 走到这一步时控件刚好没了：这一帧不画镂空，下一帧直接往前跳。
    if (targetRect == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _next();
      });
    }

    final bounds = Offset.zero & size;
    var hole = targetRect == null
        ? Rect.zero
        : targetRect.inflate(step.holePadding).intersect(bounds);
    if (hole.isEmpty) hole = targetRect ?? Rect.zero;
    final radius = step.circle ? hole.shortestSide / 2 : step.borderRadius;

    final bubbleWidth = math.min(330.0, math.max(200.0, size.width - 32));
    final maxLeft = math.max(16.0, size.width - bubbleWidth - 16);
    final left = (hole.center.dx - bubbleWidth / 2).clamp(16.0, maxLeft);
    // 目标在上半屏就把气泡放到下面，反之放上面：气泡尽量别压住被高亮的东西。
    final showBelow = hole.center.dy < size.height * 0.5;
    const gap = 14.0;

    return SizedBox.expand(
      key: _rootKey,
      child: Stack(
        children: [
          // 遮罩本身吞掉点击——这是预期的：引导进行中不该点到底下的按钮。
          // 「跳过」和「下一步」在气泡里，画在它上面，随时点得到。
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: CustomPaint(
                painter: _SpotlightPainter(hole: hole, radius: radius),
              ),
            ),
          ),
          Positioned(
            left: left,
            width: bubbleWidth,
            top: showBelow ? hole.bottom + gap : null,
            bottom: showBelow ? null : size.height - hole.top + gap,
            child: _bubble(step, steps.length),
          ),
        ],
      ),
    );
  }

  /// 说明气泡：标题 + 一句话 + 「跳过 / 下一步」。
  Widget _bubble(SpotlightStep step, int total) {
    return TweenAnimationBuilder<double>(
      // 每换一步都重新缩放一次，看起来像「跟上」了新的位置。
      key: ValueKey<int>(_index),
      tween: Tween<double>(begin: 0.94, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      builder: (context, value, child) => Transform.scale(
        scale: value,
        alignment: Alignment.center,
        child: Opacity(
          opacity: ((value - 0.94) / 0.06).clamp(0.0, 1.0),
          child: child,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 14, 10),
          decoration: BoxDecoration(
            color: AppColors.surfaceRaised,
            borderRadius: AppRadius.card,
            border: Border.all(color: AppColors.surfaceBorder),
            boxShadow: const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 24,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('{n}/{total} · {title}', args: {
                  'n': '${_index + 1}',
                  'total': '$total',
                  'title': step.title,
                }),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.inkTertiary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                step.body,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const ValueKey('guide_skip'),
                    onPressed: _skip,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.inkSecondary,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: Text(tr('跳过')),
                  ),
                  const SizedBox(width: 4),
                  TextButton(
                    key: const ValueKey('guide_next'),
                    onPressed: _next,
                    style: TextButton.styleFrom(
                      backgroundColor: AppColors.ink,
                      foregroundColor: AppColors.onInk,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(tr('下一步')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 整块屏幕压暗，只把目标位置挖空，并在镂空边缘描一圈白线。
///
/// 镂空用 [Path.combine] 的 difference 做：外圈整块矩形减去内圈圆角矩形，
/// 剩下的就是要涂黑的部分。用 BlendMode.clear 也能挖洞，但那要开图层，
/// 而且会把底下真实的内容一起擦掉。
class _SpotlightPainter extends CustomPainter {
  _SpotlightPainter({required this.hole, required this.radius});

  final Rect hole;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(hole, Radius.circular(radius));
    final overlay = Path()..addRect(Offset.zero & size);
    if (hole.isEmpty) {
      canvas.drawPath(overlay, Paint()..color = _scrim);
      return;
    }
    final cut = Path()..addRRect(rrect);
    final scrim = Path.combine(PathOperation.difference, overlay, cut);
    canvas.drawPath(scrim, Paint()..color = _scrim);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xE6FFFFFF),
    );
  }

  static const Color _scrim = Color(0xB3000000);

  @override
  bool shouldRepaint(_SpotlightPainter oldDelegate) =>
      oldDelegate.hole != hole || oldDelegate.radius != radius;
}

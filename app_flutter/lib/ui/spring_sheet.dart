import 'package:flutter/material.dart';

import 'adaptive.dart';
import 'theme.dart';



/// 底部弹窗的弹出进度：0 = 收起，1 = 完全展开。
///
/// 它同时驱动两件事：弹窗从底部升起、背后页面后退（缩小 + 圆角 + 压暗）。
/// 用全局 notifier 而不是 route 内部状态，是因为「背后页面」在 Navigator 外面，
/// 拿不到 route 的动画值。
final ValueNotifier<double> sheetProgress = ValueNotifier<double>(0);

/// 把整个应用包一层：有弹窗时缩小、加圆角、压暗。
class SpringBackground extends StatelessWidget {
  const SpringBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: sheetProgress,
      builder: (context, t, inner) {
        final scale = 1 - 0.08 * t;
        return Stack(
          children: [
            // 背后压暗：越接近完全展开越暗。
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Color.fromRGBO(0, 0, 0, 0.35 * t),
                ),
              ),
            ),
            Transform.scale(
              scale: scale,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24 * t),
                child: inner,
              ),
            ),
          ],
        );
      },
      child: child,
    );
  }
}

/// 打开一个弹簧式底部弹窗。
///
/// 平板上改成从**右侧**滑出的面板：手机那套「底部抽屉」在 10 寸屏上会把
/// 中间的内容全盖住，而侧栏可以和左边的列表同时看见（Material 3 的
/// supporting pane 模式）。
Future<T?> showSpringSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  if (AppLayout.of(context).isTablet) {
    return Navigator.of(context).push<T>(_SidePanelRoute<T>(builder: builder));
  }
  return Navigator.of(context).push<T>(_SpringSheetRoute<T>(builder: builder));
}

/// 平板上的右侧面板：宽 420（或屏宽 40%），从右滑入。
class _SidePanelRoute<T> extends PopupRoute<T> {
  _SidePanelRoute({required this.builder});

  final WidgetBuilder builder;

  @override
  Color? get barrierColor => const Color(0x14000000);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 280);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final panelWidth = (width * 0.42).clamp(360.0, 480.0);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(animation.value);
        return Transform.translate(
          offset: Offset((1 - t) * panelWidth, 0),
          child: Opacity(opacity: t.clamp(0.0, 1.0), child: child),
        );
      },
      child: Align(
        alignment: Alignment.centerRight,
        child: _SidePanel(
          panelWidth: panelWidth,
          child: builder(context),
        ),
      ),
    );
  }
}

/// 平板右侧面板的外框：贴右边、避开安全区和键盘。
class _SidePanel extends StatelessWidget {
  const _SidePanel({required this.panelWidth, required this.child});

  final double panelWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // 弹窗里一按输入框，键盘会盖住屏幕下半截。手机上的底部面板本来就贴着
    // 键盘，`showModalBottomSheet` 会把它顶上去；这块是固定从顶到底的侧栏，
    // 不会自己让——不让的话「删除任务 / 保存」正好压在键盘底下，点不到。
    // 读 viewInsets 会建立依赖，键盘高度一变这里就重建。
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: keyboard),
      child: SafeArea(
        left: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
          child: SizedBox(
            width: panelWidth,
            height: double.infinity,
            child: Material(
              color: AppColors.page,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _SpringSheetRoute<T> extends PopupRoute<T> {
  _SpringSheetRoute({required this.builder});

  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 400);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    // 背景缩放跟着同一条曲线走，弹窗和页面才是同一个动作。
    animation.addListener(() {
      sheetProgress.value = Curves.easeOutCubic.transform(animation.value);
    });
    return _SpringSheetPage(animation: animation, child: builder(context));
  }
}

class _SpringSheetPage extends StatefulWidget {
  const _SpringSheetPage({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_SpringSheetPage> createState() => _SpringSheetPageState();
}

class _SpringSheetPageState extends State<_SpringSheetPage> {
  /// 手指往下的位移。往上拖时被压到很小的比例（阻力）。
  double _drag = 0;

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return LayoutBuilder(
      builder: (context, constraints) {
        final sheetHeight = constraints.maxHeight;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) {},
          onVerticalDragUpdate: (details) {
            final delta = details.primaryDelta ?? 0;
            setState(() {
              if (delta > 0) {
                // 往下拖：跟手。
                _drag += delta;
              } else {
                // 往上拖：只有 30% 的位移生效，形成阻力。
                _drag = (_drag + delta * 0.3).clamp(-48.0, height);
              }
            });
          },
          onVerticalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0;
            // 快速往下一甩，或者拖过三分之一，就关闭。
            final shouldClose = _drag > sheetHeight / 3 || velocity > 700;
            if (shouldClose) {
              Navigator.of(context).maybePop();
            } else {
              // 回弹到原位。
              setState(() => _drag = 0);
            }
          },
          child: AnimatedBuilder(
            animation: widget.animation,
            builder: (context, child) {
              final t = Curves.easeOutCubic.transform(widget.animation.value);
              // 弹窗从底部升起：起始位置在屏幕下方，随 t 归位。
              final slide = (1 - t) * height;
              return Transform.translate(
                offset: Offset(0, slide + _drag),
                child: child,
              );
            },
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: sheetHeight),
                child: Material(
                  // 路由这一层透明：弹窗上方那段留白要让背后的页面透出来。
                  // 弹窗内容自己带不透明底色（task_editor 里的 Material），
                  // 所以表单区域仍然是实的，不会出现字叠字。
                  color: Colors.transparent,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SafeArea(top: false, child: widget.child),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

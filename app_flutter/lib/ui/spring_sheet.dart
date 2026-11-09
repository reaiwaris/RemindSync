import 'package:flutter/material.dart';

import 'adaptive.dart';
import 'theme.dart';

/// 打开一个底部弹窗。
///
/// **背后的页面不动**：以前这里会把整个应用缩小、加圆角、压暗，看起来像
/// iOS 那种「卡片退到后面去」。用户抱怨这个弹窗「把页面推下去了」——弹窗是
/// 盖在页面上的，不该把页面挤走。所以背后只剩一层固定的压暗（[barrierColor]），
/// 页面自己一点都不动。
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
              borderRadius: AppRadius.sheet,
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

  /// 背后压一层固定的暗：弹窗和页面分得开，但页面本身**不动**。
  @override
  Color? get barrierColor => const Color(0x47000000);

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 400);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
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

  /// 这一下拖动算不算「划走弹窗」。
  ///
  /// 只有**从弹窗最上面那条把手**开始的拖动才算：从标题框里往外划是在选字，
  /// 从备注框里往外划是在滚字，这两种都不该把整张纸拽走。
  bool _fromHandle = false;

  /// 弹窗自己的尺寸：用来判断手指是不是按在把手上，也用来算「划多远算关」。
  final GlobalKey _sheetKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return LayoutBuilder(
      builder: (context, constraints) {
        final sheetHeight = constraints.maxHeight;
        return AnimatedBuilder(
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
                key: _sheetKey,
                // 路由这一层透明：弹窗上方那段留白要让背后的页面透出来。
                // 弹窗内容自己带不透明底色（ComposerSheet 里的 GlassSurface），
                // 所以表单区域仍然是实的，不会出现字叠字。
                color: Colors.transparent,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(AppRadius.sheetRadius),
                ),
                clipBehavior: Clip.antiAlias,
                child: SafeArea(
                  top: false,
                  // 拖拽只在**弹窗这一块**里认。
                  //
                  // 以前这里罩着一层 `HitTestBehavior.opaque` 的整屏手势：它把
                  // 弹窗上方的空白也吃掉了，于是「点空白关掉」永远点不动，
                  // 把手也拖不动（空白那一片根本不是弹窗）。现在手势只挂在
                  // 弹窗内容上——弹窗外面的空白透给遮罩，点一下就关；把手在
                  // 弹窗最上面那一行，往下一划就走。
                  child: GestureDetector(
                    behavior: HitTestBehavior.deferToChild,
                    onVerticalDragStart: (details) {
                      _fromHandle = _startsOnHandle(details.globalPosition.dy);
                    },
                    onVerticalDragUpdate: (details) {
                      if (!_fromHandle) return;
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
                      if (!_fromHandle) {
                        _fromHandle = false;
                        return;
                      }
                      _fromHandle = false;
                      final velocity = details.primaryVelocity ?? 0;
                      // 快速往下一甩，或者拖过一段，就关闭。
                      final shouldClose =
                          _drag > _closeDistance() || velocity > 700;
                      if (shouldClose) {
                        Navigator.of(context).maybePop();
                      } else {
                        // 回弹到原位。
                        setState(() => _drag = 0);
                      }
                    },
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 手指是不是按在弹窗最上面那条把手上。
  bool _startsOnHandle(double globalY) {
    final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return true;
    final top = box.localToGlobal(Offset.zero).dy;
    return globalY <= top + 44;
  }

  /// 往下滑多少才算「划走」。
  ///
  /// 按弹窗自己的高度算（大概三分之一），不再写死 120：写死的话，一张矮弹窗
  /// 要划很久才关得掉，一张高弹窗轻轻一碰就关，两头都不对。
  double _closeDistance() {
    final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
    final sheetHeight =
        (box != null && box.hasSize) ? box.size.height : 400.0;
    return (sheetHeight * 0.28).clamp(80.0, 240.0);
  }
}

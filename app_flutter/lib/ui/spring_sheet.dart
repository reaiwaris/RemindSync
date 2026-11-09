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
/// 手机上这里就是 Material 的底部面板，**和「快捷新增」用的是同一个**：
/// 同样的动画、同样的遮罩、点空白关掉、抓住顶上那条把手往下滑也关掉。
/// 两个入口以前各写各的一套路由，行为对不上（一个点空白关不掉、一个滑不动），
/// 现在只有一套代码。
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
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x47000000),
    builder: builder,
  );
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

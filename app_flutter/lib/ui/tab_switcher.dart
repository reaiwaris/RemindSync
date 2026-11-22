import 'package:flutter/material.dart';

/// tab 切换的过渡：新内容淡入 + 从下方 6dp 升上来。
///
/// ## 为什么不用 [AnimatedSwitcher]
///
/// `AnimatedSwitcher` 认的是「**child 这个 Widget 实例**变了没有」。而首页每次
/// 重建都会重新 `_body()` 一次，拿到的是一个**新实例**——`AnimatedSwitcher` 于是
/// 以为「换页了」，把旧内容踢掉，让新内容淡进来。
///
/// 后果是**整个 tab 子树被拆掉重建**：State 全丢（滚动位置、日历看的是哪天、
/// 卡片正在播的动画），GlobalKey 也要从旧元素转交给新元素。用户报的那条
/// 「从别的页面返回，列表区下面有时候会变成一大块灰色」就是这么来的——
/// 那块灰是 Flutter 在 release 模式下画的错误框（`RenderErrorBox`，无界高度下
/// 高 100000dp，直接把列表区撑爆），说明重建过程中有东西抛了异常。
///
/// 顺带还有第二个毛病：原来的写法在「动画效果」关掉时直接 `return child`，
/// 少了外层那个 `KeyedSubtree`，树的结构变了，State 一样丢。
///
/// ## 这里怎么做
///
/// 动画自己管：**只在 tab 真的换了（[tabId] 变了）时才播**。其余重建一律
/// 按位置复用 Element —— 树结构恒定，State 也就恒定。
class TabSwitcher extends StatefulWidget {
  const TabSwitcher({
    super.key,
    required this.tabId,
    required this.builder,
    this.animated = true,
  });

  /// 当前是第几个 tab。变了才播过渡。
  final int tabId;

  /// 内容。
  ///
  /// 用 builder 而不是现成的 widget：内容每次重建都拿新的实例，但只要 tab
  /// 没换，Element 仍然按位置复用，State 不丢。
  final WidgetBuilder builder;

  /// 「设置 → 动画效果」关掉时不播过渡，直接到终态。
  final bool animated;

  @override
  State<TabSwitcher> createState() => _TabSwitcherState();
}

class _TabSwitcherState extends State<TabSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.02),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

  @override
  void initState() {
    super.initState();
    // 第一次进来就该是「已经显示好了」，不是半透明的。
    _controller.value = 1;
  }

  @override
  void didUpdateWidget(covariant TabSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabId == widget.tabId) return;
    if (!widget.animated) {
      // 纯静态：直接到终态，一帧都不播。
      _controller.value = 1;
      return;
    }
    _controller.value = 0;
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: KeyedSubtree(
          // key 跟着 tab 走：换 tab 时内容一定换新（两个 tab 的内容本来就不是
          // 同一个东西）；tab 没换的时候 key 不变，Element 按位置复用，State
          // 留在原地。
          key: ValueKey<String>('tab_${widget.tabId}'),
          child: widget.builder(context),
        ),
      ),
    );
  }
}

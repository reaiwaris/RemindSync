import 'package:flutter/material.dart';

import 'adaptive.dart';

/// 平板上的「居中弹窗」外壳。
///
/// 手机上的底部面板（提醒选择器、云同步、快捷添加）在平板横屏里会从整块
/// 1280dp 宽的屏幕底边升起，离用户正在看的地方很远，也和「三栏」的语言
/// 不搭。平板上把它们收成一张居中、限宽的卡片：视线落点还在中间，
/// 高度也不至于顶到状态栏。
///
/// 只负责外壳（居中 + 限宽 + 限高），里面的内容还是原来那一套。
class PanelDialog extends StatelessWidget {
  const PanelDialog({
    super.key,
    required this.child,
    this.maxWidth = 440,
    this.maxHeight = 640,
  });

  final Widget child;

  /// 卡片最大宽度。三栏的右栏是 466（1280 屏），弹窗比它略窄一点。
  final double maxWidth;

  /// 卡片最大高度：桌面/手机上都不要顶到屏幕上下沿。
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // 可用高度先扣掉上下安全区，再扣掉 32dp 的上下留白：卡片的上边界
    // 永远不会进到状态栏/刘海底下。屏幕矮的时候（横屏只有 600 高）按实际
    // 可用高度收，别硬撑 640。
    final safeHeight =
        media.size.height - media.padding.top - media.padding.bottom;
    final available = safeHeight - 64;
    final limit = (available < maxHeight ? available : maxHeight)
        .clamp(0.0, double.infinity);
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: limit,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 把一个「面板」立到屏幕中间。
///
/// 只在平板上用；手机保留原来的 `showModalBottomSheet`，连圆角和底色都
/// 不许变——那是用户已经满意的那一版。
Future<T?> showPanelDialog<T>(
  BuildContext context, {
  required Widget child,
  double maxWidth = 440,
  double maxHeight = 640,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierColor: const Color(0x33000000),
    builder: (context) => PanelDialog(
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      child: child,
    ),
  );
}

/// 这个设备上，底部面板该不该改成居中弹窗。
///
/// 平板就是横屏（应用在平板上锁横屏），所以这里和 [AppLayout.threePane]
/// 是同一件事；单独起个名字，调用处读起来是在问「弹窗形态」，而不是
/// 在问「几栏」。
bool useCenterDialog(BuildContext context) => AppLayout.of(context).isTablet;

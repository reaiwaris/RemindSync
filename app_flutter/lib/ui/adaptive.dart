import 'package:flutter/material.dart';

/// 设备与窗口的形态。
///
/// 遵循 Material 3 的窗口尺寸类（window size class）：
///   · compact   < 600dp  → 手机：底部栏 + 单列内容
///   · medium    600–839  → 小平板竖屏：右侧竖排导航 + 单列内容
///   · expanded  >= 840   → 平板横屏：右侧竖排导航 + 双栏内容
///
/// 判据用 shortestSide（宽高较小的一边），所以横竖屏切换时「是不是平板」
/// 不会变——只有 [isLandscape] 变。这正是我们要的：设备形态不随旋转改变，
/// 布局按可用宽度重新排。
class AppLayout {
  const AppLayout({
    required this.shortestSide,
    required this.width,
    required this.height,
    required this.orientation,
  });

  final double shortestSide;
  final double width;
  final double height;
  final Orientation orientation;

  static AppLayout of(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size;
    return AppLayout(
      shortestSide: size.shortestSide,
      width: size.width,
      height: size.height,
      orientation: media.orientation,
    );
  }

  /// 手机
  bool get isCompact => shortestSide < 600;

  /// 平板
  bool get isTablet => shortestSide >= 600;

  /// 大平板 / 平板横屏
  bool get isExpanded => shortestSide >= 840 || width >= 1000;

  bool get isLandscape => orientation == Orientation.landscape;

  /// 三栏（左清单 / 右公共区域 / 最右导航）的条件：平板**且横屏**。
  ///
  /// 竖屏的平板宽度只有 600–840dp，右侧再切走一列会把列表挤扁；横屏时相反——
  /// 宽度富余、高度紧张，侧栏正好把高度还回来。手机横屏也不行：宽度不够分三块。
  bool get threePane => isTablet && isLandscape;

  /// 导航放右侧（也就意味着内容走三栏）的条件。
  ///
  /// 两个名字说的是同一件事：布局分支读「三栏 / 单列」，导航分支读「右侧栏 /
  /// 底部栏」，各读各的比都去猜 useRail 到底改了哪一块清楚。
  bool get useRail => threePane;

  /// 右侧导航栏的宽度。
  /// 右侧导航列宽度：和桌面端一致，固定 76dp。
  double get railWidth => 76;

  /// 正文最大宽度：平板上不把一行拉到 1200dp——那样读起来很累。
  /// 手机不限宽（本来就窄）。
  double get contentMaxWidth => isTablet ? 1180 : double.infinity;

  /// 分两列 / 并排编辑：**只有平板横屏**。
  ///
  /// 平板竖屏宽度只有 600–840dp，两列会把每张卡挤成一团；而且竖屏下
  /// 排版细节没法全部照顾到，所以竖屏统一退回手机那种单列。
  bool get twoPane => isTablet && isLandscape && width >= 720;

  /// 一块**面板**（不是整屏）够不够宽到并排两列。
  ///
  /// 三栏里右栏只有整屏的 2/5（1280 上是 466，1024 上只剩 363），拿整屏宽度
  /// 去判断「可以两列」会把每张卡压到 200 出头：标题被截成两三个字，卡片
  /// 第二行（逾期 / 时间 / 铃铛 / 标签）直接溢出。
  ///
  /// 所以两列的判据必须是**这块面板自己的宽度**（LayoutBuilder 的
  /// constraints.maxWidth），而不是 [width]。620 是这张卡还能好好放下
  /// 两列的下限：每列约 287，卡里的文字区还有 230 左右。
  ///
  /// 手机和竖屏一律单列：三栏之外调用它永远返回 false，那边的排版一点没变。
  bool twoColumnsIn(double paneWidth) =>
      threePane && paneWidth >= twoColumnMinPaneWidth;

  /// 两列时每一列的最小宽度（给文档和测试看的同一个数）。
  static const double twoColumnMinPaneWidth = 620;

  /// 日历的「月历 + 当天清单」并排更吃宽度，900dp 起才切（同样只横屏）。
  bool get calendarTwoPane => isTablet && isLandscape && width >= 900;

  /// 详情面板（平板侧栏）的宽度。
  double get sidePanelWidth => isTablet ? 420 : width;
}

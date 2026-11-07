/// 设置页所有「一行」的统一尺寸。
///
/// 用户截图里最刺眼的三件事——图标和文字基线不齐、每行高矮不一、右侧箭头
/// 忽左忽右——根子都是每一处各写各的数字（18/16/14、5/8/12、34/40/52）。
/// 现在只在这里定义一次，设置页、权限页、数据页的开关行都从这里取：
///
/// ```text
/// ┌──────────────────────────────────────────────────────────┐  ← 卡片圆角
/// │ 16 │ 22×22 图标 │ 12 │ 标题 ……………… 值 │ 8 │ 16×16 箭头 │ 16 │
/// └──────────────────────────────────────────────────────────┘  ← 行高 56
/// ```
///
/// * 图标固定 22×22，左内边距 16，图标与文字间距 12；
/// * 行高固定 56，标题与右侧的值/箭头垂直居中；
/// * 右侧箭头固定 16×16，距右内边距 16；
/// * 卡片之间间距固定 12，卡片圆角统一用 `AppRadius.card`（与清单卡片一致）；
/// * 展开后的内容左边缘 = 图标左边缘（16），不会缩到图标里面去。
///
/// 这些常量是公开的：布局测试直接断言它们，避免以后有人又在某个行里写死
/// 一个 18 或者 14。
class SettingsMetrics {
  SettingsMetrics._();

  /// 一行的高度（标题行、开关行、可点行都一样）。
  static const double rowHeight = 56;

  /// 左侧图标尺寸（正方形）。
  static const double iconSize = 22;

  /// 行内左右内边距。图标左边缘、右侧箭头右边缘都对齐这条线。
  static const double rowPadding = 16;

  /// 图标与标题之间的距离。
  static const double iconGap = 12;

  /// 右侧箭头（`arrow_forward_ios_rounded` / `expand_more_rounded`）的尺寸。
  static const double trailingIconSize = 16;

  /// 卡片与卡片之间的距离。
  static const double cardGap = 12;

  /// 展开内容的下内边距。
  static const double contentBottom = 16;

  /// 分组标题和上一张卡片之间的距离（分组靠这段留白区分）。
  static const double groupLabelTop = 20;

  /// 分组标题和它自己的卡片之间的距离。
  static const double groupLabelBottom = 8;
}

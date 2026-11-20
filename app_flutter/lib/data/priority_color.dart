import '../model/task.dart';
import '../ui/theme.dart';

/// 优先级颜色的十六进制写法（`#RRGGBB`）。
///
/// 原生侧画不了 Flutter 的 [Color]：桌面小组件要把它传过去给色条上色，
/// 强提醒的通知要拿它给通知图标染色，锁屏那个独立引擎也要靠它把提醒页
/// 标题上方那条线画成对的颜色。三处都只认字符串。
///
/// 取的是**用户在外观里改过之后**的那一档（[AppColors.priorityHigh] 这些
/// 都是运行时 getter），所以小组件、通知、提醒页上的颜色和应用里的卡片
/// 完全一致——用户改一次颜色，四个地方一起变。
String priorityColorHex(Priority priority) {
  final color = switch (priority) {
    Priority.high => AppColors.priorityHigh,
    Priority.medium => AppColors.priorityMedium,
    Priority.low => AppColors.priorityLow,
    Priority.none => AppColors.priorityNone,
  };
  return '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';
}

/// 十六进制颜色（`#RRGGBB`）转成 int：给原生侧用（通知的 `setColor`）。
///
/// 格式不对就返回 null——调用方自己决定「没有颜色」怎么办，不要在这里
/// 悄悄塞一个默认色。
int? priorityColorArgb(String hex) {
  final text = hex.trim();
  if (!text.startsWith('#') || text.length != 7) return null;
  final value = int.tryParse(text.substring(1), radix: 16);
  if (value == null) return null;
  return 0xFF000000 | value;
}

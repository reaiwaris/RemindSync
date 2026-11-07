/// 「复制之后要不要弹识别卡」的判定与取字，全部放在这里，好单独测。
///
/// ## 为什么要在 Dart 侧再读一次剪贴板
///
/// Android 10 起，**后台**应用读不到剪贴板（系统直接返回 null）。所以「在微信里
/// 复制 → 在别的应用里弹卡」这件事只剩两条路：
///
///  1. 无障碍服务从事件里取字（`android/.../ClipWatchService.kt`）。微信的聊天
///     内容大多是自绘控件，长按菜单点「复制」时**不一定**会发
///     `TYPE_VIEW_TEXT_SELECTION_CHANGED`，这条路只能算「有机会」；
///  2. 应用回到前台时读一次剪贴板 —— 前台读剪贴板是系统允许的。这是**可靠**的
///     那条路：[readClipboardWhenFocused] 就是它。
///
/// ## 为什么一次读不够
///
/// 系统要求读剪贴板的应用「有窗口焦点」。`AppLifecycleState.resumed` 是在
/// Activity resume 时发的，那一刻窗口可能还没拿到焦点，`Clipboard.getData`
/// 会返回 null —— 这就是「复制完切回应用还是什么都没弹」的真正原因：只读了一次，
/// 而那一次正好被系统拒了。这里隔 250ms 重试几次，等到窗口有焦点再读。
library;

import 'package:flutter/services.dart';

/// 读一次剪贴板；读不到（没权限 / 没焦点 / 平台不支持）返回 null。
typedef ClipReader = Future<String?> Function();

/// 等一会儿；测试里换成同步实现，免得真的等 250ms。
typedef ClipWait = Future<void> Function(Duration duration);

/// 读剪贴板，直到拿到非空文字或用完重试次数。
///
/// 默认 4 次 × 250ms ≈ 1 秒：足够覆盖「resume → 窗口拿到焦点」这段延迟，
/// 又不会在真的没有剪贴板内容时一直转。
Future<String?> readClipboardWhenFocused({
  ClipReader? read,
  ClipWait? wait,
  Duration interval = const Duration(milliseconds: 250),
  int attempts = 4,
}) async {
  final reader = read ?? readSystemClipboard;
  final pause = wait ?? Future<void>.delayed;
  for (var attempt = 0; attempt < attempts; attempt++) {
    if (attempt > 0) await pause(interval);
    final text = await reader();
    final trimmed = text?.trim() ?? '';
    if (trimmed.isNotEmpty) return trimmed;
  }
  return null;
}

/// 真正的系统剪贴板。读不到时不抛异常（后台被拒绝是正常情况）。
Future<String?> readSystemClipboard() async {
  try {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  } catch (_) {
    return null;
  }
}

/// 这段剪贴板文字值不值得弹卡。
///
/// [lastSeen] 是上一次看过的内容（含重启前），[dismissed] 是用户点过「忽略」的
/// 内容：两者都不再打扰。
bool isFreshClipText(
  String text, {
  required String lastSeen,
  required String dismissed,
}) {
  final value = text.trim();
  if (value.isEmpty) return false;
  if (value == lastSeen.trim()) return false;
  if (value == dismissed.trim()) return false;
  return true;
}

/// 这段文字像不像「要建任务的一句话」。
///
/// 网址、纯号码、太短或太长的一律不算：剪贴板里多数时候不是任务，别拿它打扰
/// 用户。和 `HomeShell._checkClipboard` 里原来的判断逐条一致。
bool looksLikeClipTask(String text) {
  final value = text.trim();
  if (value.length < 4 || value.length > 1000) return false;
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(value)) return false;
  if (RegExp(r'^[\d\s+\-()（）]+$').hasMatch(value)) return false;
  return true;
}

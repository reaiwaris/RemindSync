import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../data/preferences.dart';

/// 触觉反馈的唯一入口。
///
/// 以前各处直接调 `HapticFeedback.selectionClick()`，于是「设置里关掉震动」
/// 这件事根本做不到——散在十几个文件里。现在统一走这里，开关在 `AppPrefs`
/// 里，用户关掉之后全应用都不再震。
class Haptics {
  Haptics._();

  /// 轻触：切换选项、点胶囊、开合卡片。
  static void select() {
    if (kIsWeb) return;
    if (!AppPrefs.hapticsEnabled) return;
    HapticFeedback.selectionClick();
  }

  /// 中等力度：保存、删除、完成这类有后果的动作。
  static void medium() {
    if (kIsWeb) return;
    if (!AppPrefs.hapticsEnabled) return;
    HapticFeedback.mediumImpact();
  }

  /// 轻力度：滑动切换、拖拽经过阈值。
  static void light() {
    if (kIsWeb) return;
    if (!AppPrefs.hapticsEnabled) return;
    HapticFeedback.lightImpact();
  }
}

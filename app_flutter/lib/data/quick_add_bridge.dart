import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../model/task.dart';

/// 悬浮快捷添加的原生桥。
///
/// 无障碍服务在别的应用里识别到「像任务的那句话」时，会弹一张悬浮卡；用户点
/// 「添加」后，任务被写进应用的私有目录。这里负责把那份队列取回来、落库。
///
/// 为什么走文件而不是直接写数据库：原生侧不该知道 CRDT / SQLite 的细节，
/// 队列是唯一契约，Flutter 读完即删。
class QuickAddBridge {
  QuickAddBridge._();

  static const MethodChannel _channel =
      MethodChannel('app.remindsync/quickadd');

  /// 取回悬浮卡里添加的任务（并清空队列）。
  static Future<List<TaskItem>> popPending() async {
    if (kIsWeb) return const [];
    try {
      final raw = await _channel.invokeMethod<String>('popPending');
      if (raw == null || raw.trim().isEmpty || raw.trim() == '[]') {
        return const [];
      }
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      final now = DateTime.now();
      final tasks = <TaskItem>[];
      for (final entry in list) {
        if (entry is! Map) continue;
        final title = (entry['title'] as String?)?.trim() ?? '';
        if (title.isEmpty) continue;
        final note = (entry['note'] as String?)?.trim() ?? '';
        final at = (entry['dueAt'] as num?)?.toInt() ?? 0;
        final remind = (entry['remindMinutes'] as num?)?.toInt() ?? 5;
        tasks.add(TaskItem(
          id: 'qa${at}_${tasks.length}',
          title: title,
          notes: note.isEmpty ? null : note,
          dueAt: DateTime.fromMillisecondsSinceEpoch(at),
          createdAt: now,
          reminderCount: 1,
          reminderOffsets: [remind],
        ));
      }
      return tasks;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> Function()? _onReload;
  static bool _reloadInstalled = false;

  /// 独立快速添加页保存后，原生通知主界面重新读库并排同步。
  static void installReloadHandler(Future<void> Function() handler) {
    _onReload = handler;
    if (_reloadInstalled) return;
    _reloadInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'reload') {
        await _onReload?.call();
      }
      return null;
    });
  }

  /// 把「从剪贴板快速添加」开关同步给原生（悬浮卡据此决定要不要弹）。
  static Future<void> setEnabled(bool value) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<bool>('setEnabled', value);
    } catch (_) {}
  }

  /// 同步「根据用户复制来添加」这一个开关给原生。
  ///
  /// 以前这里是三个参数（`src_input` / `src_copy` / `src_screen`）。输入框和
  /// 屏幕那两条已经删掉——原生侧不再读那两个 key，这里也就不再传。
  static Future<void> setSources({required bool copy}) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<bool>('setSources', {
        'src_copy': copy,
      });
    } catch (_) {}
  }

  /// 把悬浮卡上的固定文案按当前语言推给原生（原生没有 i18n）。
  static Future<void> syncLabels(Map<String, String> labels) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<bool>('setLabels', labels);
    } catch (_) {}
  }

  /// 用一条示例任务弹出悬浮卡，验证权限链路（设置里有个「试一下」）。
  static Future<void> testOverlay() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<bool>('testOverlay');
    } catch (_) {}
  }

  /// 打开系统的无障碍设置页。
  static Future<void> openAccessibilitySettings() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<bool>('openAccessibility');
    } catch (_) {}
  }

  /// 无障碍服务是否已授权。
  static Future<bool> accessibilityEnabled() async {
    if (kIsWeb) return false;
    try {
      return await _channel.invokeMethod<bool>('accessibilityEnabled') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 有没有悬浮窗权限。
  static Future<bool> canOverlay() async {
    if (kIsWeb) return false;
    try {
      return await _channel.invokeMethod<bool>('canOverlay') ?? false;
    } catch (_) {
      return false;
    }
  }
}

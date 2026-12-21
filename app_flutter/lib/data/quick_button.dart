import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'preferences.dart';
import 'app_theme_style.dart';
import 'appearance_access.dart';
import '../ui/theme.dart';
import 'widget_bridge.dart';

/// 手机边缘悬浮快捷按钮的数据桥。
///
/// 按钮和弹窗都由 Android 原生浮层画（不用打开应用）；这里只负责把
/// 「今天」和「逾期」两份快照推过去。弹窗里的按钮颜色、标题和时间都来自
/// [WidgetBridge.rowFor]，和小组件、锁屏保持同一套数据。
class QuickButtonBridge {
  QuickButtonBridge._();

  static const MethodChannel _channel =
      MethodChannel('app.remindsync/quickbutton');

  static List<TaskItem> _lastTasks = const <TaskItem>[];

  static Future<void> sync(List<TaskItem> tasks) async {
    if (kIsWeb) return;
    _lastTasks = List<TaskItem>.of(tasks);
    if (!AppPrefs.quickButtonEnabled) {
      await cancel();
      return;
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final pending = <TaskItem>[
      for (final task in tasks)
        if (!task.done && task.dueAt != null)
          ...WidgetBridge.projectOccurrence(task, now),
    ];
    final overdue = pending.where((task) => task.dueAt!.isBefore(now)).toList()
      ..sort((a, b) => b.dueAt!.compareTo(a.dueAt!));
    final todayTasks = pending
        .where((task) =>
            !task.dueAt!.isBefore(now) && task.dueAt!.isBefore(tomorrow))
        .toList()
      ..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    List<Map<String, Object?>> rows(List<TaskItem> items) => [
          for (final task in items.take(40))
            <String, Object?>{
              ...WidgetBridge.rowFor(task, now),
              'id': task.id,
              'tags': task.tags.length,
              'reminders': task.reminderOffsets,
            },
        ];
    final payload = jsonEncode(<String, Object?>{
      'today': rows(todayTasks),
      'overdue': rows(overdue),
      'items': rows(pending),
      'strings': <String, String>{
        'next': tr('接下来'),
        'overdue': tr('逾期'),
        'empty': tr('无清单'),
        'allEmpty': tr('今天没有安排'),
        'done': tr('{title} 已标记完成'),
        'undo': tr('撤回'),
      },
      'dark': AppColors.isDark,
      'priorityButton': AppPrefs.quickButtonPriorityColor,
      'peekReminder': AppPrefs.quickButtonPeekEnabled,
      'theme': <String, Object?>{
        'sheet': _hex(AppColors.sheet),
        'sheetCard': _hex(AppColors.sheetCard),
        'glassEnabled': AppColors.glassEnabled,
        'surface': _hex(AppColors.surface),
        'surfaceBorder': _hex(AppColors.surfaceBorder),
        'ink': _hex(AppColors.ink),
        'inkSecondary': _hex(AppColors.inkSecondary),
        'inkTertiary': _hex(AppColors.inkTertiary),
        'inkMeta': _hex(AppColors.inkMeta),
        'onInk': _hex(AppColors.onInk),
        'page': _hex(AppColors.page),
        'overdueMark': _hex(AppColors.overdueMark),
        'priorityLow': _hex(AppColors.priorityLow),
        'priorityHigh': _hex(AppColors.priorityHigh),
        'chipFill': _hex(AppColors.chipFill),
        'radius': AppRadius.radius,
        'sheetRadius': AppRadius.sheetRadius,
        'borderWidth': AppColors.cardBorderWidth,
        'showBorder': AppColors.showCardBorder,
        'serif': AppColors.themeStyle == AppThemeStyle.retro ||
            AppColors.themeStyle == AppThemeStyle.paper,
        'pixel': AppColors.themeStyle == AppThemeStyle.pixel,
        'floatingTabBar': AppearanceAccess.floatingTabBar,
        'floatingBarRadius': AppearanceAccess.floatingBarRadius,
        'floatingBarHeight': AppMetrics.floatingBarHeight,
        'floatingBarIcon': AppMetrics.floatingBarIcon,
        'barGlass': _hex(AppColors.barGlass),
        'floatingBarBorder': _hex(AppColors.floatingBarBorder),
        'titleSize':
            AppColors.themeStyle == AppThemeStyle.classic ? 17.0 : 16.0,
        'metaSize': AppColors.themeStyle == AppThemeStyle.pixel ? 12.0 : 13.0,
      },
      'at': now.millisecondsSinceEpoch,
    });
    await _push('update', payload);
  }

  static Future<void> Function()? _onPending;
  static bool _handlerInstalled = false;

  /// 原生在弹窗里完成/添加后通知 Flutter 去消费队列。装一次就够了。
  static void installHandler(Future<void> Function() handler) {
    _onPending = handler;
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pending') {
        await _onPending?.call();
      }
      return null;
    });
  }

  /// 取回用户在悬浮弹窗里向右滑完成的任务 id（读完即清）。
  static Future<List<String>> popCompletions() async {
    if (kIsWeb) return const [];
    try {
      final raw = await _channel.invokeMethod<String>('popCompletions');
      if (raw == null || raw.trim().isEmpty || raw.trim() == '[]') {
        return const [];
      }
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return [
        for (final entry in list)
          if (entry is String && entry.isNotEmpty) entry,
      ];
    } catch (_) {
      return const [];
    }
  }

  static String _hex(Color color) =>
      '#${color.toARGB32().toRadixString(16).padLeft(8, '0')}';

  static Future<void> cancel() async {
    await _push('cancel', null);
  }

  static Future<void> resume() async {
    if (kIsWeb) return;
    if (!AppPrefs.quickButtonEnabled) return;
    if (_lastTasks.isNotEmpty) {
      await sync(_lastTasks);
      return;
    }
    await _push('resume', null);
  }

  static Future<void> _push(String method, String? payload) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>(method, payload);
    } on MissingPluginException {
      // 非 Android，或原生还没接上。
    } on PlatformException {
      // 浮层只是辅助入口；失败不拖垮任务页。
    }
  }
}

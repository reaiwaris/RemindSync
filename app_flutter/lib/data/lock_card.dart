/// 锁屏常驻的**待办卡片**。
///
/// ## 这块卡片是什么
///
/// 到了某件待办的**提前量**（默认 3 小时）之前，锁屏上会常驻一张卡片，写着
/// 接下来要做的待办——最多两条，样式和应用里的待办卡片一样（圆角卡 + 优先级色条
/// + 标题 + 时间行）。点一下进应用。
///
/// 提前量到了、窗口里没有待办，卡片自己撤掉——锁屏不该被一张空卡片占着。
///
/// ## 为什么是「通知」而不是「锁屏小组件」
///
/// 小组件要用户自己去锁屏上手动添加一次，而且加上了就没法「关掉」；通知是
/// 自动出现、自动撤掉，用户左右一划就能临时收起来，正好是「不用用户手动添加」。
///
/// ## 形状在哪一段算
///
/// 窗口 = `[现在, 现在 + 提前量]`。窗口里**已经逾期**的待办也算——它当然
/// 是「要做的」，只是晚了。
///
/// 真正决定「什么时候出现 / 什么时候消失」的时间点，原生那边自己算（见
/// `LockCardNotifier.kt`）：Dart 只负责把**候选任务**和**提前量**推过去。
/// 这样应用没在运行时，原生也能按时把卡片挂上 / 撤下。
library;

import 'dart:convert';

import 'package:flutter/services.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'appearance_access.dart';
import 'preferences.dart';
import 'widget_bridge.dart';

/// 锁屏卡片的两项设置：开不开、提前多久。
class LockCardPreference {
  LockCardPreference._();

  /// 偏好里的 key。
  static const String enabledKey = 'lock_card_enabled';
  static const String hoursKey = 'lock_card_hours';

  /// 默认：开，提前 3 小时。
  ///
  /// 默认开着而不是默认关着：这是一个用户专门来这个页面开的特性，而且它属于
  /// 激活后的能力（没激活时根本不会发通知），不会误伤免费用户。
  static const bool defaultEnabled = true;
  static const int defaultHours = 3;

  /// 提前量可选的几档（小时）。
  ///
  /// 只给几档而不是滑杆：这件事的量级就是「半小时 / 一小时 / 半天 / 一天」，
  /// 滑杆上拖出 2 小时 37 分这种数字对用户没有意义。
  static const List<int> hoursOptions = <int>[1, 2, 3, 6, 12];

  /// 当前生效值。
  static bool enabled = defaultEnabled;
  static int hours = defaultHours;

  /// 读当前设置。
  static Future<void> load() async {
    final rawEnabled = await PrefsBackend.read(enabledKey);
    enabled = rawEnabled == null ? defaultEnabled : rawEnabled == '1';
    final rawHours = await PrefsBackend.read(hoursKey);
    final parsed = int.tryParse(rawHours ?? '');
    hours = hoursOptions.contains(parsed) ? parsed! : defaultHours;
  }

  /// 存当前设置。
  static Future<void> save({bool? enabled, int? hours}) async {
    if (enabled != null) LockCardPreference.enabled = enabled;
    if (hours != null) LockCardPreference.hours = hours;
    await PrefsBackend.write(
      enabledKey,
      LockCardPreference.enabled ? '1' : '0',
    );
    await PrefsBackend.write(hoursKey, '${LockCardPreference.hours}');
  }
}

/// 锁屏卡片的 Dart 侧桥：把候选任务推给原生，让它自己在合适的时候挂上 / 撤下。
class LockCardBridge {
  LockCardBridge._();

  static const MethodChannel _channel =
      MethodChannel('app.remindsync/lockcard');

  /// 候选任务最多带多少条。
  ///
  /// 带的**不只是窗口里的那些**：窗口外（还没到提前量）的也得带上，原生那边
  /// 靠它们算「下一条什么时候进窗口」，然后排下一次闹钟。
  static const int _maxCandidates = 80;

  /// 往前看多少天。
  ///
  /// 六十天够把「今天做的那件事」和「下个月要做的那件事」都盖住；更远的先
  /// 不管，等应用下次同步时再说。
  static const int _horizonDays = 60;

  /// 把当前任务整理成原生要的形状，推过去。
  ///
  /// [tasks] 是应用里的全部任务；筛选在内部做。
  ///
  /// [resetDismissal] 传 true 表示「这是应用刚启动时推的」：把用户之前划掉
  /// 锁屏卡片的那笔账忘掉——他都打开应用了，应该是又想看这些待办。
  static Future<void> sync(
    List<TaskItem> tasks, {
    bool resetDismissal = false,
  }) async {
    if (!LockCardPreference.enabled || !AppearanceAccess.allowed) {
      await cancel();
      return;
    }
    final now = DateTime.now();
    final hours = LockCardPreference.hours;
    final far = now.add(const Duration(days: _horizonDays));

    final candidates = <TaskItem>[];
    for (final task in tasks) {
      if (task.done || task.dueAt == null) continue;
      for (final occurrence in WidgetBridge.projectOccurrence(task, now)) {
        final due = occurrence.dueAt!;
        // 逾期的也留着：它当然是要做的，只是晚了。
        if (due.isAfter(far)) continue;
        candidates.add(occurrence);
      }
    }
    candidates.sort((a, b) => a.dueAt!.compareTo(b.dueAt!));

    final payload = jsonEncode(<String, Object?>{
      'hours': hours,
      'reset': resetDismissal,
      'tasks': <Map<String, Object?>>[
        for (final task in candidates.take(_maxCandidates))
          WidgetBridge.rowFor(task, now),
      ],
      // 原生那边没有 i18n：时间行的格式串在这里翻好传过去。
      'strings': <String, String>{
        'overdue': tr('逾期 · {clock}'),
        'tomorrow': tr('明天 {clock}'),
        'date': tr('{month}月{day}日 {clock}'),
      },
    });
    await _push('update', payload);
  }

  /// 收起卡片（关了开关、没激活、或者任务都做完了）。
  static Future<void> cancel() async {
    await _push('cancel', null);
  }

  /// 只改了提前小时数：不用重推任务列表，原生那边改个数字自己重算。
  static Future<void> setHours(int hours) async {
    try {
      await _channel.invokeMethod<void>('setHours', hours);
    } on MissingPluginException {
      // 非 Android：没有锁屏卡片这回事。
    } on PlatformException {
      // 原生还没接上：忽略，不能因此把整页崩掉。
    }
  }

  /// 重新打开：原生那边按上一次推来的任务列表再算一次。
  static Future<void> resume() async {
    await _push('resume', null);
  }

  static Future<void> _push(String method, String? payload) async {
    try {
      await _channel.invokeMethod<void>(method, payload);
    } on MissingPluginException {
      // 非 Android：没有锁屏卡片这回事。
    } on PlatformException {
      // 原生还没接上：忽略，不能因此把整页崩掉。
    }
  }
}

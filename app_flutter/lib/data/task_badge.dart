import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../model/task.dart';
import 'preferences.dart';

/// 桌面图标角标：今天还有多少条逾期的任务。
///
/// 原生侧（Kotlin 的 `TaskBadge`）建一条**静默、低优先级**的通知渠道
/// `badge_only`，再用 `NotificationCompat.Builder.setNumber(count)` +
/// `setBadgeIconType(BADGE_ICON_SMALL)` 发一条常驻通知；桌面启动器支持的话，
/// 图标右下角就会出现这个数字。这是 ShortcutBadger 那一类的做法，不需要
/// 第三方库，也不需要启动器专属的 ContentProvider。
///
/// 这里只做两件事：算出数字、把数字交给原生。开关在「我的数据」页。
class TaskBadge {
  TaskBadge._();

  /// 与 Kotlin 侧 `TaskBadge.CHANNEL` 逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/badge');

  /// 「今日逾期」的条数：未完成、已经过点、并且不在最近删除里的任务。
  ///
  /// 和设置页「我的数据 → 逾期数量」用的是同一套判断（[TaskItem.isOverdue]）：
  /// 重复任务看今天这一次有没有做完，而不是拿很久以前的 `dueAt` 去比。
  static int countOverdue(Iterable<TaskItem> tasks) {
    var count = 0;
    for (final task in tasks) {
      if (task.isDeleted || task.done) continue;
      if (task.isOverdue) count++;
    }
    return count;
  }

  /// 按当前任务列表刷新角标。开关关着时等于清零（把通知撤掉）。
  ///
  /// 任务增删改、勾选完成、逾期计算（回到前台）之后调用一次即可；重复调用
  /// 没有副作用——数字没变时原生只是把同一条通知再发一遍。
  static Future<void> apply(Iterable<TaskItem> tasks) async {
    final count = AppPrefs.badgeOverdue ? countOverdue(tasks) : 0;
    await _push(count);
  }

  /// 改开关并立刻生效（关掉时把角标通知撤掉，不用等下一次任务变化）。
  static Future<void> setEnabled(
    bool enabled,
    Iterable<TaskItem> tasks,
  ) async {
    await AppPrefs.setBadgeOverdue(enabled);
    await apply(tasks);
  }

  /// 把数字推给原生；0 表示「撤掉这条角标通知」。
  ///
  /// 原生通道不存在时（测试 / 桌面）静默失败：角标是锦上添花，不能让它
  /// 影响任务本身的读写。
  static Future<void> _push(int count) async {
    try {
      if (count <= 0) {
        await channel.invokeMethod<bool>('cancel');
      } else {
        await channel.invokeMethod<bool>('set', count);
      }
    } on MissingPluginException {
      // 没有原生侧（测试 / 桌面）：什么也不做。
    } on PlatformException catch (error) {
      debugPrint('badge update failed: $error');
    } on Object catch (error) {
      debugPrint('badge update failed: $error');
    }
  }
}

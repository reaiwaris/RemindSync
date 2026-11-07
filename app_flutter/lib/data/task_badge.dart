import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../model/task.dart';
import 'preferences.dart';

/// 桌面图标角标：今天还有多少条逾期的任务。
///
/// 原生侧（Kotlin 的 `TaskBadge` + `ShortcutBadgerCompat`）**先写启动器自己的
/// 角标接口**（小米 / OPPO / vivo / 华为 / 三星等，ShortcutBadger 那一套，不需要
/// 第三方库）；写成功就不发通知，通知栏里什么都不会多出来。
///
/// 桌面不支持时才回退到标准通知角标：一条 `IMPORTANCE_MIN` 的静默通知 +
/// `setNumber(count)` + `setShowBadge(true)`，且发完几秒就撤掉，不常驻。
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

  /// 按当前任务列表刷新角标。开关关着时等于清零（清除角标）。
  ///
  /// 任务增删改、勾选完成、逾期计算（回到前台）之后调用一次即可；重复调用
  /// 没有副作用——数字没变时原生只是把同一个数字再写一遍。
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

  /// 把数字推给原生；0 表示「清除角标」（连同可能存在的回退通知）。
  ///
  /// 原生通道不存在时（测试 / 桌面）静默失败：角标是锦上添花，不能让它
  /// 影响任务本身的读写。
  static Future<void> _push(int count) async {
    try {
      if (count <= 0) {
        await channel.invokeMethod<bool>('clear');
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

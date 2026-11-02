import '../l10n/app_locale.dart';
import '../model/task.dart';

/// 首次安装引导需要的那几样存储能力。
///
/// 单独抽出来是为了能测：真库里要 sqflite 的原生实现，测试里用一个内存
/// 假实现就能验证「只建一次、删了不重建、两小时后到期」这些规则本身。
abstract class FirstRunSeedStore {
  Future<String?> getMetaString(String key);
  Future<void> setMetaString(String key, String value);
  Future<bool> addList(String name);
  Future<void> upsert(TaskItem task);
}

/// 清单名：第一次打开时唯一预置的东西。
const String firstRunGuideListName = '上手';

/// 写进 `app_meta` 的标记；写过一次就再也不建引导。
const String firstRunGuideFlagKey = 'firstRunGuideCreated';

/// 首次安装的引导：**一个清单 + 恰好一条任务**，两小时后到期。
///
/// 交付版本不预置任何测试数据。这条任务的唯一作用是让用户第一次打开时
/// 知道怎么用（左滑编辑、右滑完成）。标记写进 `app_meta`，所以：
///  * 第二次启动不会再建；
///  * 用户把它删掉之后也不会再回来；
///  * 用户首次启动就建了别的清单也不影响——引导清单照样建，只是如果已有
///    同名清单，任务会落进那一个，不会出现两个「上手」。
///
/// [now] 只给测试用；真实启动取设备本地时间，+2 小时跨天由 DateTime 自己
/// 处理（23:30 → 次日 01:30）。
Future<void> seedFirstRunGuide(FirstRunSeedStore store, {DateTime? now}) async {
  if (await store.getMetaString(firstRunGuideFlagKey) != null) return;
  final at = now ?? DateTime.now();
  final due = at.add(const Duration(hours: 2));
  await store.addList(firstRunGuideListName);
  await store.upsert(TaskItem(
    id: 'guide-${at.microsecondsSinceEpoch}',
    title: tr('试试左滑编辑、右滑完成这条任务'),
    listName: firstRunGuideListName,
    dueAt: due,
    createdAt: at,
    reminderCount: 1,
    reminderOffsets: const [5],
  ));
  await store.setMetaString(firstRunGuideFlagKey, at.toIso8601String());
}

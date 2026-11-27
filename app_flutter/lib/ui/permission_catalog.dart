import 'package:flutter/material.dart';

import '../data/permission_bridge.dart';
import '../l10n/app_locale.dart';
import 'theme.dart';

/// 权限分组。
///
/// 系统设置里的「特殊权限」是按类排的，用户在设置里一项一项对的时候，界面上
/// 也该按同样的类分组——否则十项平铺一列，用户得自己在脑子里归类。
enum PermissionGroup {
  /// 提醒能不能弹出来、弹得准不准、锁屏上能不能看见。
  alerting,

  /// 应用切到后台之后还能不能活着跑、到点还能不能被叫醒。
  background,

  /// 复制识别之类的辅助能力。
  assist,
}

/// 一项权限的界面描述。
///
/// 图标、名称、说明都在这里定，**权限页**和**新手引导的权限页**共用同一份：
/// 两处各写一份，改了一处忘了另一处，用户就会在两个界面看到不同的说法。
class PermissionDescriptor {
  const PermissionDescriptor({
    required this.key,
    required this.icon,
    required this.name,
    required this.description,
    required this.group,
    this.inOnboarding = true,
  });

  /// 与原生侧 `AppPermissions` 的 key 逐字一致。
  final String key;

  final IconData icon;

  /// 界面上显示的名字。
  ///
  /// 尽量和系统设置里那一项**同名**：用户在设置里看到「后台弹出界面」，在这
  /// 里看到「悬浮窗」就会以为不是同一件事。反过来，两项确实是不同的权限时，
  /// 就分成两行写，别把两边的别名塞进同一个括号里——小米 ROM 里「悬浮窗」和
  /// 「后台弹出界面」本来就是两个开关，塞在一起用户会以为开一个就够了。
  final String name;

  /// 一行灰字：这一项开了有什么用、没开会怎样。
  final String description;

  final PermissionGroup group;

  /// 新手引导的权限页要不要列这一项。
  ///
  /// 无障碍是 false：它和「让提醒更准」没关系（只管复制识别），而且它要读的
  /// 是用户复制的东西，引导页里突然要这个权限会让人警觉。
  final bool inOnboarding;
}

/// 权限的分组标题。
String permissionGroupTitle(PermissionGroup group) {
  switch (group) {
    case PermissionGroup.alerting:
      return tr('提醒与响铃');
    case PermissionGroup.background:
      return tr('后台运行');
    case PermissionGroup.assist:
      return tr('识别与辅助');
  }
}

/// 全部十三项权限。
///
/// 每次调用都重新生成：[tr()] 是在调用时读当前语言的，缓存成常量会导致切换
/// 语言后这一页还是旧文案。
List<PermissionDescriptor> permissionCatalog() => <PermissionDescriptor>[
      PermissionDescriptor(
        key: PermissionBridge.notifications,
        icon: Icons.notifications_none_rounded,
        name: tr('通知'),
        description: tr('提醒才能在到点时弹出'),
        group: PermissionGroup.alerting,
      ),
      PermissionDescriptor(
        key: PermissionBridge.exactAlarm,
        icon: Icons.alarm_rounded,
        name: tr('精确闹钟'),
        description: tr('提醒才能准点（Android 12+）'),
        group: PermissionGroup.alerting,
      ),
      PermissionDescriptor(
        key: PermissionBridge.fullScreen,
        icon: Icons.fullscreen_rounded,
        name: tr('发送全屏通知'),
        description: tr('允许全屏提醒：锁屏上才能全屏弹出强提醒（Android 14+）'),
        group: PermissionGroup.alerting,
      ),
      PermissionDescriptor(
        key: PermissionBridge.lockScreen,
        icon: Icons.lock_clock_rounded,
        name: tr('锁屏显示'),
        description: tr('锁屏上能看见提醒内容（系统里叫「锁屏通知」）'),
        group: PermissionGroup.alerting,
      ),
      PermissionDescriptor(
        key: PermissionBridge.reminderChannel,
        icon: Icons.notifications_active_rounded,
        name: tr('任务提醒'),
        description: tr('任务到点的铃声、锁屏通知、重要度都在这一页里改'),
        group: PermissionGroup.alerting,
        // 这不是一项「要放开的权限」，是一个改铃声的入口：引导页只列
        // 「不开就提醒不准」的那些，这一项不开也不影响准不准。
        inOnboarding: false,
      ),
      PermissionDescriptor(
        key: PermissionBridge.strongChannel,
        icon: Icons.priority_high_rounded,
        name: tr('强提醒'),
        description: tr('全屏亮屏提醒的铃声、锁屏通知、重要度都在这一页里改'),
        group: PermissionGroup.alerting,
        inOnboarding: false,
      ),
      PermissionDescriptor(
        key: PermissionBridge.overlay,
        icon: Icons.layers_rounded,
        name: tr('悬浮窗'),
        description: tr('应用能盖在别的应用上面（系统里叫「显示在其他应用上层」）'),
        group: PermissionGroup.background,
      ),
      PermissionDescriptor(
        key: PermissionBridge.backgroundPopup,
        icon: Icons.picture_in_picture_alt_rounded,
        name: tr('后台弹出界面'),
        description: tr(
          '应用切到后台时还能不能弹窗；小米 / OPPO 等 ROM 在「应用权限管理」里单独一档，和「悬浮窗」不是一回事',
        ),
        group: PermissionGroup.background,
      ),
      PermissionDescriptor(
        key: PermissionBridge.battery,
        icon: Icons.battery_saver_rounded,
        name: tr('忽略电池优化'),
        description: tr('系统才不会把后台同步冻结'),
        group: PermissionGroup.background,
      ),
      PermissionDescriptor(
        key: PermissionBridge.backgroundUnrestricted,
        icon: Icons.bolt_rounded,
        name: tr('完全后台行为'),
        description: tr('应用 → 电池 → 无限制；部分 ROM 才有这一档，查不到就手动确认'),
        group: PermissionGroup.background,
      ),
      PermissionDescriptor(
        key: PermissionBridge.backgroundLock,
        icon: Icons.lock_outline_rounded,
        name: tr('后台锁定'),
        description: tr('在任务列表里下拉这张卡片，点「锁定」；各 ROM 手势不同，查不到'),
        group: PermissionGroup.background,
      ),
      PermissionDescriptor(
        key: PermissionBridge.autostart,
        icon: Icons.restart_alt_rounded,
        name: tr('自启动（部分国产 ROM）'),
        description: tr('在系统设置 → 应用 → 自启动里打开；开机后能自动运行'),
        group: PermissionGroup.background,
      ),
      PermissionDescriptor(
        key: PermissionBridge.accessibility,
        icon: Icons.accessibility_new_rounded,
        name: tr('无障碍服务'),
        description:
            tr('用于读取你复制的文字，自动提取成任务；不会上传，不读取其它应用的输入框。'),
        group: PermissionGroup.assist,
        // 引导页不列无障碍：它跟「提醒更准」没关系，只管复制识别。
        inOnboarding: false,
      ),
    ];

/// 某一组里的权限。
///
/// **传入已经生成好的清单**：清单里每一项的名称和说明都要过一次 `tr()`，
/// 而 `tr()` 每次都会把四张英文表合并成一张新表。在分组循环里反复生成清单，
/// 等于每帧重建几千条词条——生成一次、过滤多次。
List<PermissionDescriptor> permissionsInGroup(
  List<PermissionDescriptor> catalog,
  PermissionGroup group,
) =>
    catalog.where((item) => item.group == group).toList();

/// 新手引导的权限页要列的那些。
///
/// 不含无障碍（只管复制识别），也不含两条通知分类（那是改铃声的入口，不是
/// 「不开就提醒不准」的开关）。
List<PermissionDescriptor> onboardingPermissions(
  List<PermissionDescriptor> catalog,
) =>
    catalog.where((item) => item.inOnboarding).toList();

/// 一项权限的状态文案。
///
/// 三种「不知道」要分清楚，不能都写成「未开启」：
///  * 还在问 → 一个省略号；
///  * 整次查询失败 → 「无法读取」；
///  * 这一项本来就没有系统接口（后台锁定、自启动）→ 「需手动确认」。
String permissionStatusLabel(
  bool? enabled, {
  required bool known,
  required bool failed,
}) {
  if (!known) return tr('…');
  if (failed) return tr('无法读取');
  if (enabled == null) return tr('需手动确认');
  return enabled ? tr('已开启') : tr('未开启');
}

/// 状态文字的颜色：开=绿、没开=红、不知道=灰。
Color permissionStatusColor(
  bool? enabled, {
  required bool known,
  required bool failed,
}) {
  if (!known || failed) return AppColors.inkTertiary;
  if (enabled == null) return AppColors.inkTertiary;
  return enabled ? AppColors.priorityLow : AppColors.priorityHigh;
}

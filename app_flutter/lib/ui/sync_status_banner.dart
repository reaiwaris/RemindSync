import 'package:flutter/material.dart';

import '../data/appearance_access.dart';
import '../l10n/app_locale.dart';
import 'app_icons.dart';
import 'theme.dart';

/// 底部导航栏上方那条**同步状态**。
///
/// ## 为什么从顶栏搬下来
///
/// 以前顶栏里有一朵云：同步中它会「呼吸」，失败时变成警告云。问题是
/// **正常状态下那朵云什么也不说**——用户看到一朵灰云，既不知道上次同步成不
/// 成功，也不知道点了会看到什么。而顶栏是页面上最贵的地方，一块常年不动、
/// 又只有「点开才知道」的图标占着，不如把它让给内容和设置。
///
/// 现在：顶栏只剩「搜索」和「设置」；同步这件事改成**底部栏上方一条会自己
/// 出现、自己消失的状态条**：
///
///  * 同步中：转一圈的云 +「正在同步…」，它一直挂着；
///  * 成功：对勾云 +「已同步 · 14:32」，停三秒自己滑走；
///  * 失败：警告云 +「上次同步没成功」，**一直挂着**，点一下进同步页看原因。
///
/// 三个状态共用同一块位置、同一套圆角和内边距，切换时高度不变——只在必要时
/// 换图标和颜色，不会「跳一下」。
class SyncStatusBanner extends StatelessWidget {
  const SyncStatusBanner({
    super.key,
    required this.state,
    required this.label,
    this.onTap,
  });

  final SyncBannerState state;

  /// 一句话说明当前状态。
  final String label;

  /// 点一下：进「同步」页。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // 高度和圆角固定：三个状态之间切换时，底部栏不会跟着上下跳。
    return AnimatedSwitcher(
      duration: AppearanceAccess.motionEnabled
          ? const Duration(milliseconds: 260)
          : Duration.zero,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        return SizeTransition(
          sizeFactor: animation,
          alignment: Alignment.topCenter,
          child: FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.35),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
        );
      },      child: state == SyncBannerState.hidden
          ? const SizedBox.shrink(key: ValueKey<String>('sync-banner-hidden'))
          : _bar(context),
    );
  }

  Widget _bar(BuildContext context) {
    final (icon, color) = switch (state) {
      SyncBannerState.syncing => (AppIcons.cloudSync, AppColors.inkSecondary),
      SyncBannerState.success => (AppIcons.cloudCheck, AppColors.priorityLow),
      _ => (AppIcons.cloudAlert, AppColors.priorityHigh),
    };
    return Padding(
      // 和底部栏同样的左右留白，看着是同一条竖线上的两块。
      key: ValueKey<String>('sync-banner-${state.name}'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Semantics(
        button: state == SyncBannerState.failed,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: state == SyncBannerState.failed ? onTap : null,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 9, 14, 9),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: AppRadius.control,
              border: Border.all(
                color: state == SyncBannerState.failed
                    ? AppColors.priorityHigh.withValues(alpha: 0.35)
                    : AppColors.surfaceBorder,
              ),
            ),
            child: Row(
              children: [
                if (state == SyncBannerState.syncing)
                  BusyAppIcon(icon, size: 18, color: color)
                else
                  AppIcon(icon, size: 18, color: color),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: state == SyncBannerState.failed
                          ? AppColors.priorityHigh
                          : AppColors.inkSecondary,
                    ),
                  ),
                ),
                if (state == SyncBannerState.failed) ...[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 12,
                    color: AppColors.priorityHigh,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 状态条现在要显示什么。
enum SyncBannerState {
  /// 不显示（没配网盘、试用到期、或者成功那条已经滑走了）。
  hidden,

  /// 正在同步：一直挂着。
  syncing,

  /// 刚刚同步成功：显示三秒就滑走。
  success,

  /// 上次同步失败：一直挂着，点一下进同步页。
  failed,
}

/// 同步状态条上那句话。
String syncBannerLabel({
  required SyncBannerState state,
  required bool configured,
  required bool rateLimited,
  required String? cooldownLabel,
  required String? lastSyncClock,
}) {
  switch (state) {
    case SyncBannerState.hidden:
      return '';
    case SyncBannerState.syncing:
      return tr('正在同步…');
    case SyncBannerState.success:
      return lastSyncClock == null
          ? tr('已同步')
          : tr('已同步 · {clock}', args: {'clock': lastSyncClock});
    case SyncBannerState.failed:
      if (rateLimited && cooldownLabel != null) return cooldownLabel;
      if (!configured) return tr('还没设置网盘，点这里去填');
      return tr('上次同步没成功，点这里看原因');
  }
}

import 'package:flutter/material.dart';

import '../data/permission_bridge.dart';
import '../l10n/app_locale.dart';
import 'haptics.dart';
import 'permission_catalog.dart';
import 'theme.dart';
import 'toast_overlay.dart';

/// 新手引导最后一页里的「权限配置」面板。
///
/// 这是用户第一次打开应用时唯一一次「系统主动提醒他去放权限」的机会：
/// 错过这一页，以后要自己走到「设置 → 权限」才知道缺了什么。所以这一页把
/// **除无障碍和两条通知分类以外的全部权限**列出来，每一行都写清楚「开了
/// 有什么用」，点一下直接跳到对应的系统设置页。
///
/// 状态是实时问系统的（[PermissionBridge]），不是写死的：从系统设置页回来时
/// 应用会 resume，这里跟着再问一次，用户刚开的开关立刻变成「已开启」。
class OnboardingPermissionsPanel extends StatefulWidget {
  const OnboardingPermissionsPanel({super.key});

  @override
  State<OnboardingPermissionsPanel> createState() =>
      _OnboardingPermissionsPanelState();
}

class _OnboardingPermissionsPanelState extends State<OnboardingPermissionsPanel>
    with WidgetsBindingObserver {
  /// 各权限的当前状态；`true` 已开启 / `false` 没开 / `null` 查不到。
  Map<String, bool?> _statuses = const <String, bool?>{};
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 用户在系统设置里改完开关回到应用：再问一次，把状态刷新过来。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  Future<void> _reload() async {
    final snapshot = await PermissionBridge.snapshot();
    if (!mounted) return;
    setState(() {
      _statuses = snapshot.statuses;
      _failed = snapshot.failed;
      _loading = false;
    });
  }

  /// 点一行：跳系统设置。跳不过去的那两项（自启动、后台锁定）没有统一的系统
  /// 页面，改成一句「在哪儿点」的提示——点了没反应比跳不过去更让人困惑。
  Future<void> _open(PermissionDescriptor item) async {
    Haptics.select();
    final opened = await PermissionBridge.open(item.key);
    if (!mounted) return;
    if (item.key == PermissionBridge.autostart) {
      context.showToast(tr('在「系统设置 → 应用 → 自启动」里打开'));
    } else if (item.key == PermissionBridge.backgroundLock) {
      context.showToast(tr('在任务列表里下拉这张卡片，点「锁定」'));
    } else if (item.key == PermissionBridge.backgroundPopup) {
      // 原生侧会先试小米 / OPPO 的权限编辑页，都不认才退回应用详情页。
      // 无论落到哪一页，都说一句这一档在哪儿，省得用户自己翻。
      context.showToast(tr('在「应用权限管理」里找到「后台弹出界面」并打开'));
    } else if (item.key == PermissionBridge.lockScreen) {
      // 「锁屏通知」是应用级的一档，就在这张通知设置页上；各家 ROM 叫法
      // 不一样，说清楚在哪儿点，用户不用自己翻。
      context.showToast(tr('在「通知」页里找到「锁屏通知」并打开'));
    } else if (!opened) {
      context.showToast(
        tr('没能打开系统设置，请到「系统设置 → 应用 → 提醒同步」里手动开启'),
      );
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    // 清单生成一次：每一项的名称和说明都要过一次 `tr()`，反复生成会拖慢整页。
    final catalog = permissionCatalog();
    final items = onboardingPermissions(catalog);
    // 已放开几项：只数「明确查到了并且是开着的」，查不到的不算开、也不算关。
    final granted = items
        .where((item) => _statuses[item.key] == true)
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summary(granted: granted, total: items.length),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadius.card,
          ),
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: AppColors.surfaceBorder,
                  ),
                _PermissionLine(
                  item: items[i],
                  enabled: _statuses[items[i].key],
                  known: !_loading,
                  failed: _failed,
                  onTap: () => _open(items[i]),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Text(
          tr('无障碍服务和通知分类不在这里：它们管的是「识别」和「铃声」，不影响提醒准不准。'),
          style: TextStyle(fontSize: 12, height: 1.45, color: AppColors.inkTertiary),
        ),
      ],
    );
  }

  /// 面板顶部那句汇总：开了几项、还差几项。
  Widget _summary({required int granted, required int total}) {
    if (_failed && !_loading) {
      return _summaryBox(
        title: tr('没能读取系统权限状态'),
        subtitle: tr('不影响任务的增删改；稍后在「设置 → 权限」里再核对一次。'),
      );
    }
    final missing = total - granted;
    return _summaryBox(
      title: tr('已放开 {granted} / {total} 项', args: {
        'granted': '$granted',
        'total': '$total',
      }),
      subtitle: missing > 0
          ? tr('还有 {n} 项没开。点一下就能跳到系统设置里放开，提醒会更准。',
              args: {'n': '$missing'})
          : tr('都开好了，提醒会按你设的时间准点响。'),
    );
  }

  Widget _summaryBox({required String title, required String subtitle}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: AppColors.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// 面板里的一行：图标 + 名称 + 一行灰字 + 状态 + 右箭头。
class _PermissionLine extends StatelessWidget {
  const _PermissionLine({
    required this.item,
    required this.enabled,
    required this.known,
    required this.failed,
    required this.onTap,
  });

  final PermissionDescriptor item;
  final bool? enabled;
  final bool known;
  final bool failed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: Icon(item.icon, size: 18, color: AppColors.inkSecondary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.name,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          permissionStatusLabel(
                            enabled,
                            known: known,
                            failed: failed,
                          ),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: permissionStatusColor(
                              enabled,
                              known: known,
                              failed: failed,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.description,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 13,
                color: AppColors.inkTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

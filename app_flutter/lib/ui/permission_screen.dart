import 'package:flutter/material.dart';

import '../data/permission_bridge.dart';
import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'haptics.dart';
import 'theme.dart';
import 'toast_overlay.dart';

/// 「权限」页：后台同步与提醒稳不稳，取决于这九项。
///
/// 每一行都是**实时问系统**得到的状态，不是一拍脑袋写死的 `true`：
///
///  1. 通知 —— 到点才有东西弹出来；
///  2. 精确闹钟 —— Android 12+ 没有它就是「大概那个时候」；
///  3. 全屏通知 —— Android 14+ 没有它强提醒只在通知栏里躺着；
///  4. 悬浮窗 —— 应用在后台时还能不能盖住屏幕；
///  5. 忽略电池优化 —— 系统会不会把后台同步冻住；
///  6. 完全后台行为 —— 部分 ROM（小米/OPPO/vivo 等）在「应用 → 电池」里
///     还有一档「无限制」，查不到就写「需手动确认」；
///  7. 后台锁定 —— 任务列表里下拉锁定，ROM 自己的手势，查不到；
///  8. 无障碍服务 —— 复制后自动识别任务靠它，能真的查到开没开；
///  9. 自启动（部分国产 ROM）—— 开机后能不能自己跑起来，查不到。
///
/// 状态和跳转都在原生侧（见 `data/permission_bridge.dart` 与 Kotlin 的
/// `AppPermissions`），这一页只负责画：图标 + 名称 + 状态 + 一行灰字 + 箭头。
///
/// 设置 → 通知 里**不再有任何权限入口**：全部集中到这里，用户只在一个地方
/// 核对「到底放开了没有」。
class PermissionScreen extends StatefulWidget {
  const PermissionScreen({super.key});

  @override
  State<PermissionScreen> createState() => _PermissionScreenState();
}

class _PermissionScreenState extends State<PermissionScreen>
    with WidgetsBindingObserver {
  /// 九项权限的当前状态；`true` 已开启 / `false` 没开 / `null` 查不到。
  ///
  /// null 值在加载完成前表示「还没问到」——这时不画「未开启」（会吓人），
  /// 画一个「…」。
  Map<String, bool?> _statuses = const <String, bool?>{};
  bool _loading = true;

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

  /// 从系统设置回来之后要重新问一次：用户刚在系统里点过开关。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  Future<void> _reload() async {
    final statuses = await PermissionBridge.statuses();
    if (!mounted) return;
    setState(() {
      _statuses = statuses;
      _loading = false;
    });
  }

  /// 点一行：跳系统设置；跳不过去就 toast 兜底。
  Future<void> _open(String key) async {
    Haptics.select();
    // 无障碍先说清楚「读什么、不读什么」，再让用户决定去开还是去关。
    if (key == PermissionBridge.accessibility) {
      await _explainAccessibility();
      return;
    }
    final opened = await PermissionBridge.open(key);
    if (!mounted) return;
    if (key == PermissionBridge.autostart) {
      // 自启动没有统一的系统页面：直接告诉用户去哪儿点。
      showToast(context, tr('在「系统设置 → 应用 → 自启动」里打开'));
    } else if (key == PermissionBridge.backgroundLock) {
      // 后台锁定也没有接口，只能告诉用户那个手势在哪儿。
      showToast(context, tr('在任务列表里下拉这张卡片，点「锁定」'));
    } else if (!opened) {
      showToast(
        context,
        tr('没能打开系统设置，请到「系统设置 → 应用 → 提醒同步」里手动开启'),
      );
    }
    // 用户可能已经在系统页里改过了（有的 ROM 返回时不重建页面）。
    await _reload();
  }

  /// 无障碍服务的说明 + 去开/去关。
  ///
  /// 这是唯一一项「能读到真实状态、又和复制识别直接相关」的权限：用户点它
  /// 通常是问「开了会不会偷看我的东西」。答案写在对话框里，不藏着。
  Future<void> _explainAccessibility() async {
    final enabled = _statuses[PermissionBridge.accessibility];
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.sheetCard,
        title: Text(tr('无障碍服务'), style: AppText.bodyStrong),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('用于读取你复制的文字，自动提取成任务；不会上传，不读取其它应用的输入框。'),
              style: TextStyle(
                  fontSize: 13.5, height: 1.5, color: AppColors.inkSecondary),
            ),
            const SizedBox(height: 8),
            Text(
              enabled == true
                  ? tr('关闭后将无法自动识别复制内容。')
                  : tr('开启后，在别的应用里复制文字就会自动识别。'),
              style: TextStyle(
                  fontSize: 13.5, height: 1.5, color: AppColors.inkTertiary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('知道了')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(enabled == true ? tr('去关闭') : tr('去开启')),
          ),
        ],
      ),
    );
    if (go == true) {
      await PermissionBridge.open(PermissionBridge.accessibility);
    }
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                  20, topInset(context) + 6, 20, bottomInset(context) + 28),
              children: [
                _header(),
                const SizedBox(height: 10),
                // 页首总说明：这一页存在的唯一理由。
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: AppRadius.card,
                  ),
                  child: Text(
                    tr('这些权限全部放开，后台同步与提醒才最稳。'),
                    style: TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink),
                  ),
                ),
                const SizedBox(height: 12),
                for (final key in PermissionBridge.all) ...[
                  _PermissionRow(
                    icon: _iconFor(key),
                    name: _nameFor(key),
                    description: _descriptionFor(key),
                    // 还在问状态时用「…」，不画「未开启」；问完了查不到（完全后台
                    // 行为 / 后台锁定 / 自启动，或者原生通道不可用）就写「需手动确认」。
                    enabled: _statuses[key],
                    known: !_loading,
                    onTap: () => _open(key),
                  ),
                  const SizedBox(height: 10),
                ],
                if (_loading)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      tr('正在读取系统权限…'),
                      style: TextStyle(
                          fontSize: 12.5, color: AppColors.inkTertiary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final backSide = AppLayout.of(context).isTablet ? 44.0 : 42.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          label: tr('返回'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).maybePop(),
            child: Container(
              width: backSide,
              height: backSide,
              decoration: BoxDecoration(
                color: AppColors.surface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 17,
                color: AppColors.ink,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(tr('权限'), style: AppText.pageTitle),
        const SizedBox(height: 3),
        Text(tr('点一行去系统设置里开启'), style: AppText.pageSubtitle),
      ],
    );
  }

  static IconData _iconFor(String key) {
    switch (key) {
      case PermissionBridge.notifications:
        return Icons.notifications_none_rounded;
      case PermissionBridge.exactAlarm:
        return Icons.alarm_rounded;
      case PermissionBridge.fullScreen:
        return Icons.fullscreen_rounded;
      case PermissionBridge.overlay:
        return Icons.layers_rounded;
      case PermissionBridge.battery:
        return Icons.battery_saver_rounded;
      case PermissionBridge.backgroundUnrestricted:
        return Icons.bolt_rounded;
      case PermissionBridge.backgroundLock:
        return Icons.lock_outline_rounded;
      case PermissionBridge.accessibility:
        return Icons.accessibility_new_rounded;
      case PermissionBridge.autostart:
        return Icons.restart_alt_rounded;
      default:
        return Icons.shield_outlined;
    }
  }

  static String _nameFor(String key) {
    switch (key) {
      case PermissionBridge.notifications:
        return tr('通知');
      case PermissionBridge.exactAlarm:
        return tr('精确闹钟');
      case PermissionBridge.fullScreen:
        return tr('全屏通知');
      case PermissionBridge.overlay:
        return tr('悬浮窗');
      case PermissionBridge.battery:
        return tr('忽略电池优化');
      case PermissionBridge.backgroundUnrestricted:
        return tr('完全后台行为');
      case PermissionBridge.backgroundLock:
        return tr('后台锁定');
      case PermissionBridge.accessibility:
        return tr('无障碍服务');
      case PermissionBridge.autostart:
        return tr('自启动（部分国产 ROM）');
      default:
        return key;
    }
  }

  static String _descriptionFor(String key) {
    switch (key) {
      case PermissionBridge.notifications:
        return tr('提醒才能在到点时弹出');
      case PermissionBridge.exactAlarm:
        return tr('提醒才能准点（Android 12+）');
      case PermissionBridge.fullScreen:
        return tr('允许全屏提醒：锁屏上才能全屏弹出强提醒（Android 14+）');
      case PermissionBridge.overlay:
        return tr('应用切到后台时仍能弹出提醒');
      case PermissionBridge.battery:
        return tr('系统才不会把后台同步冻结');
      case PermissionBridge.backgroundUnrestricted:
        return tr('应用 → 电池 → 无限制；部分 ROM 才有这一档，查不到就手动确认');
      case PermissionBridge.backgroundLock:
        return tr('在任务列表里下拉这张卡片，点「锁定」；各 ROM 手势不同，查不到');
      case PermissionBridge.accessibility:
        return tr('用于读取你复制的文字，自动提取成任务；不会上传，不读取其它应用的输入框。');
      case PermissionBridge.autostart:
        return tr('在系统设置 → 应用 → 自启动里打开；开机后能自动运行');
      default:
        return '';
    }
  }
}

/// 一行权限：图标 + 名称 + 状态 + 一行灰字说明 + 右箭头。
class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.name,
    required this.description,
    required this.enabled,
    required this.known,
    required this.onTap,
  });

  final IconData icon;
  final String name;
  final String description;

  /// true = 已开启，false = 未开启，null = 这一项查不到（自启动等）。
  final bool? enabled;

  /// 状态有没有读回来。没读回来之前不画「未开启」。
  final bool known;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadius.card,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(icon, size: 20, color: AppColors.inkSecondary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          !known ? tr('…') : _statusLabel(),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _statusColor(),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 13,
                  color: AppColors.inkTertiary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _statusLabel() {
    if (enabled == null) return tr('需手动确认');
    return enabled! ? tr('已开启') : tr('未开启');
  }

  Color _statusColor() {
    if (enabled == null) return AppColors.inkTertiary;
    return enabled! ? AppColors.priorityLow : AppColors.priorityHigh;
  }
}

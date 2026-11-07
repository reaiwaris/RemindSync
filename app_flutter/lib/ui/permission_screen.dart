import 'package:flutter/material.dart';

import '../data/permission_bridge.dart';
import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'haptics.dart';
import 'theme.dart';
import 'toast_overlay.dart';

/// 「权限」页：提醒到点到底会不会响，取决于这六项。
///
/// 每一行都是**实时问系统**得到的状态，不是一拍脑袋写死的 `true`：
///
///  * 通知 —— 到点才有东西弹出来；
///  * 精确闹钟 —— Android 12+ 没有它就是「大概那个时候」；
///  * 全屏通知 —— Android 14+ 没有它强提醒只在通知栏里躺着；
///  * 悬浮窗 —— 应用在后台时还能不能盖住屏幕；
///  * 忽略电池优化 —— 系统会不会把后台同步冻住；
///  * 自启动（部分国产 ROM）—— 开机后能不能自己跑起来，查不到，写「需手动确认」。
///
/// 状态和跳转都在原生侧（见 `data/permission_bridge.dart` 与 Kotlin 的
/// `AppPermissions`），这一页只负责画：图标 + 名称 + 状态 + 一行灰字 + 箭头。
class PermissionScreen extends StatefulWidget {
  const PermissionScreen({super.key});

  @override
  State<PermissionScreen> createState() => _PermissionScreenState();
}

class _PermissionScreenState extends State<PermissionScreen>
    with WidgetsBindingObserver {
  /// 六项权限的当前状态；`true` 已开启 / `false` 没开 / `null` 查不到。
  ///
  /// null 值在加载完成前表示「还没问到」——这时不画「未开启」（会吓人），
  /// 画一个「—」。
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
    final opened = await PermissionBridge.open(key);
    if (!mounted) return;
    if (key == PermissionBridge.autostart) {
      // 自启动没有统一的系统页面：直接告诉用户去哪儿点。
      showToast(context, tr('在「系统设置 → 应用 → 自启动」里打开'));
    } else if (!opened) {
      showToast(
        context,
        tr('没能打开系统设置，请到「系统设置 → 应用 → 提醒同步」里手动开启'),
      );
    }
    // 用户可能已经在系统页里改过了（有的 ROM 返回时不重建页面）。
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
                const SizedBox(height: 8),
                Text(
                  tr('这些是「提醒到点会不会响、后台会不会被冻结」的开关。点一行就能去系统设置里改，回来这里会重新读一次。'),
                  style: TextStyle(
                      fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
                ),
                const SizedBox(height: 16),
                for (final key in PermissionBridge.all) ...[
                  _PermissionRow(
                    icon: _iconFor(key),
                    name: _nameFor(key),
                    description: _descriptionFor(key),
                    // 还在问状态时用「—」，不画「未开启」；问完了查不到（自启动，
                    // 或者原生通道不可用）就写「需手动确认」。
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
      case PermissionBridge.autostart:
        return Icons.restart_alt_rounded;
      default:
        return Icons.shield_outlined;
    }
  }

  static String _nameFor(String key) {
    switch (key) {
      case PermissionBridge.notifications:
        return tr('通知权限');
      case PermissionBridge.exactAlarm:
        return tr('精确闹钟');
      case PermissionBridge.fullScreen:
        return tr('全屏通知');
      case PermissionBridge.overlay:
        return tr('悬浮窗');
      case PermissionBridge.battery:
        return tr('忽略电池优化');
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
        return tr('锁屏上才能全屏弹出强提醒（Android 14+）');
      case PermissionBridge.overlay:
        return tr('应用切到后台时仍能弹出提醒');
      case PermissionBridge.battery:
        return tr('系统才不会把后台同步冻结');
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

  /// true = 已开启，false = 未开启，null = 这一项查不到（自启动）。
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

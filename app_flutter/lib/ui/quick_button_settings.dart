import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/platform_caps.dart';
import '../data/preferences.dart';
import '../data/quick_button.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'haptics.dart';
import 'theme.dart';

/// 「设置 → 通知」里的悬浮快捷按钮开关。
///
/// 它和通知属于同一套「不打开应用也能看到提醒」的入口：允许显示在其他应用
/// 上层、拖到边缘常驻、便签提前伸出。以前放在「桌面小组件」页，用户找提醒
/// 设置时会绕路，现在跟通知放在一起。
class QuickButtonSettingsPanel extends StatefulWidget {
  const QuickButtonSettingsPanel({
    super.key,
    required this.tasks,
    this.showDivider = true,
  });

  final List<TaskItem> tasks;

  /// 作为独立卡片嵌入时不要再画一条顶部分隔线。
  final bool showDivider;

  @override
  State<QuickButtonSettingsPanel> createState() =>
      _QuickButtonSettingsPanelState();
}

class _QuickButtonSettingsPanelState extends State<QuickButtonSettingsPanel> {
  static const _permissionChannel = MethodChannel('app.remindsync/reminder');

  late bool _enabled = AppPrefs.quickButtonEnabled;
  late bool _priority = AppPrefs.quickButtonPriorityColor;
  late bool _peek = AppPrefs.quickButtonPeekEnabled;
  bool? _overlayAllowed;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle =
        AppLifecycleListener(onResume: () => unawaited(_refreshOverlay()));
    unawaited(_refreshOverlay());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _refreshOverlay() async {
    if (!PlatformCaps.supportsQuickButton) return;
    try {
      final allowed =
          await _permissionChannel.invokeMethod<bool>('canOverlay') ?? false;
      if (!mounted) return;
      setState(() => _overlayAllowed = allowed);
      if (allowed && _enabled) {
        unawaited(QuickButtonBridge.sync(widget.tasks));
      }
    } on Object {
      if (!mounted) return;
      setState(() => _overlayAllowed = false);
    }
  }

  Future<void> _requestOverlay() async {
    Haptics.select();
    if (!PlatformCaps.supportsQuickButton) return;
    try {
      await _permissionChannel.invokeMethod<void>('requestOverlay');
    } on Object {
      // 系统设置打不开时，页面仍会告诉用户该去哪里开。
    }
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await _refreshOverlay();
    if (_enabled) await QuickButtonBridge.sync(widget.tasks);
  }

  Future<void> _setEnabled(bool value) async {
    Haptics.select();
    setState(() => _enabled = value);
    await AppPrefs.setQuickButtonEnabled(value);
    if (value) {
      await QuickButtonBridge.sync(widget.tasks);
      if (_overlayAllowed != true) unawaited(_requestOverlay());
    } else {
      await QuickButtonBridge.cancel();
    }
  }

  Future<void> _setPriority(bool value) async {
    Haptics.select();
    setState(() => _priority = value);
    await AppPrefs.setQuickButtonPriorityColor(value);
    if (_enabled) await QuickButtonBridge.sync(widget.tasks);
  }

  Future<void> _setPeek(bool value) async {
    Haptics.select();
    setState(() => _peek = value);
    await AppPrefs.setQuickButtonPeekEnabled(value);
    if (_enabled) await QuickButtonBridge.sync(widget.tasks);
  }

  @override
  Widget build(BuildContext context) {
    if (!PlatformCaps.supportsQuickButton) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showDivider)
          Divider(
            height: 1,
            thickness: 1,
            color: AppColors.divider,
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                key: const ValueKey('quick_button_icon'),
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.ink,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.check, color: AppColors.onInk, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('悬浮快捷按钮'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('手机边缘常驻：点一下看逾期和接下来，拖动后吸附左右边缘；拖到底部 1/8 可关闭。'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('在弹窗里向右滑动任务可以完成，不能编辑。'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('打开应用时自动隐藏，应用内直接查看。'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                key: const ValueKey('quick_button_enabled_switch'),
                value: _enabled,
                activeThumbColor: AppColors.ink,
                onChanged: (value) => unawaited(_setEnabled(value)),
              ),
            ],
          ),
        ),
        if (_enabled) ...[
          _switchRow(
            key: const ValueKey('quick_button_priority_switch'),
            title: tr('按钮优先级配色'),
            description: tr('开启后按钮背景显示「接下来」中未来两小时里离现在最快任务的优先级颜色；没有时保持黑色。'),
            value: _priority,
            onChanged: (value) => unawaited(_setPriority(value)),
          ),
          const SizedBox(height: 8),
          _switchRow(
            key: const ValueKey('quick_button_peek_switch'),
            title: tr('便签自动伸出提醒'),
            description: tr('开启后，任务到期前 10 分钟便签自动伸出，显示任务标题和时间，90 秒后缩回；关闭后不再伸出。'),
            value: _peek,
            onChanged: (value) => unawaited(_setPeek(value)),
          ),
        ],
        if (_overlayAllowed == false && _enabled) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            decoration: BoxDecoration(
              color: AppColors.settingsSurfaceRaised,
              borderRadius: AppRadius.control,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('需要允许显示在其他应用上层，否则快捷按钮不会出现'),
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.4,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => unawaited(_requestOverlay()),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Text(
                      tr('去允许'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _switchRow({
    required Key key,
    required String title,
    required String description,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
            ),
            Switch(
              key: key,
              value: value,
              activeThumbColor: AppColors.ink,
              onChanged: onChanged,
            ),
          ],
        ),
        Text(
          description,
          style: TextStyle(
            fontSize: 12,
            height: 1.4,
            color: AppColors.inkTertiary,
          ),
        ),
      ],
    );
  }
}

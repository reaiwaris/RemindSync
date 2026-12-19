import 'dart:async';

import 'package:flutter/material.dart';

import '../data/appearance_access.dart';
import '../data/lock_card.dart';
import '../data/platform_caps.dart';
import '../data/preferences.dart';
import '../data/reminder_service.dart';
import '../data/widget_bridge.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import 'adaptive.dart';
import 'appearance_screen.dart';
import 'haptics.dart';
import 'theme.dart';
import 'widget_preview.dart';

/// 「设置 → 桌面小组件」：背景风格、磨砂程度、优先级色条。
///
/// 样式的读取方是 Android 原生 Provider：它从 SharedPreferences 里读这几项，
/// 所以这里改完只需要 [WidgetBridge.refresh]，不用把整个任务快照再推一遍。
class WidgetSettingsScreen extends StatefulWidget {
  const WidgetSettingsScreen({super.key, this.tasks = const <TaskItem>[]});

  /// 当前任务，用来在设置页里模拟显示小组件和锁屏清单。
  final List<TaskItem> tasks;

  @override
  State<WidgetSettingsScreen> createState() => _WidgetSettingsScreenState();
}

class _WidgetSettingsScreenState extends State<WidgetSettingsScreen> {
  static const _labels = <String, String>{
    'system': '跟随主题', // l10n-key // l10n-key
    'light': '浅色', // l10n-key // l10n-key
    'dark': '深色', // l10n-key // l10n-key
    'glass': '磨砂', // l10n-key // l10n-key
  };

  static const _sizeLabels = <String, String>{
    '1x4': '1×4',
    '2x2': '2×2',
    '4x2': '4×2',
    '4x4': '4×4',
  };

  late String _background;
  late int _frost;
  late bool _showPriority;
  late int _widgetRadius;
  String _previewSize = '4x2';
  late bool _lockEnabled;
  late int _lockHours;
  late LockCardBackground _lockBackground;
  late LockCardScope _lockScope;
  late int _lockRadius;
  bool? _notificationsAllowed;

  @override
  void initState() {
    super.initState();
    _background = AppPrefs.widgetBackground;
    _frost = AppPrefs.widgetFrost;
    _showPriority = AppPrefs.widgetShowPriority;
    _widgetRadius = AppPrefs.widgetRadius;
    _lockEnabled = LockCardPreference.enabled;
    _lockHours = LockCardPreference.hours;
    _lockBackground = LockCardPreference.background;
    _lockScope = LockCardPreference.scope;
    _lockRadius = LockCardPreference.radius;
    unawaited(_refreshNotificationsPermission());
  }

  Future<void> _refreshNotificationsPermission() async {
    final allowed = await ReminderService.notificationsEnabled();
    if (!mounted) return;
    setState(() => _notificationsAllowed = allowed);
  }

  Future<void> _requestLockNotifications() async {
    await ReminderService.requestNotifications();
    await _refreshNotificationsPermission();
    if (_lockEnabled) await LockCardBridge.sync(widget.tasks);
  }

  Future<void> _setLockEnabled(bool value) async {
    Haptics.select();
    setState(() => _lockEnabled = value);
    await LockCardPreference.save(enabled: value);
    if (value) {
      // 锁屏清单现在是系统通知，先把通知权限要到手（Android 13+ 可能弹一次）。
      await _requestLockNotifications();
    } else {
      await LockCardBridge.cancel();
    }
  }

  Future<void> _setLockHours(int hours) async {
    Haptics.select();
    setState(() => _lockHours = hours);
    await LockCardPreference.save(hours: hours);
    await LockCardBridge.setHours(hours);
  }

  Future<void> _setLockBackground(LockCardBackground value) async {
    Haptics.select();
    setState(() => _lockBackground = value);
    await LockCardPreference.save(background: value);
    await LockCardBridge.setStyle();
  }

  Future<void> _setLockRadius(int value) async {
    Haptics.select();
    setState(() => _lockRadius = value);
    await LockCardPreference.save(radius: value);
    await LockCardBridge.setStyle();
  }

  Future<void> _setLockScope(LockCardScope value) async {
    Haptics.select();
    setState(() => _lockScope = value);
    await LockCardPreference.save(scope: value);
    await LockCardBridge.setStyle();
  }

  Future<void> _refresh() async {
    await WidgetBridge.refresh();
  }

  Future<void> _setBackground(String value) async {
    Haptics.select();
    setState(() => _background = value);
    await AppPrefs.setWidgetBackground(value);
    unawaited(_refresh());
  }

  Future<void> _setFrost(int value) async {
    setState(() => _frost = value);
    await AppPrefs.setWidgetFrost(value);
  }

  Future<void> _setShowPriority(bool value) async {
    Haptics.select();
    setState(() => _showPriority = value);
    await AppPrefs.setWidgetShowPriority(value);
    unawaited(_refresh());
  }

  Future<void> _setWidgetRadius(int value) async {
    Haptics.select();
    setState(() => _widgetRadius = value);
    await AppPrefs.setWidgetRadius(value);
    unawaited(_refresh());
  }

  Widget _pills({
    required List<String> options,
    required String value,
    required ValueChanged<String> onChanged,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final option in options)
          Semantics(
            button: true,
            selected: option == value,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (option == value) return;
                Haptics.select();
                onChanged(option);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                decoration: BoxDecoration(
                  color: option == value
                      ? AppColors.ink
                      : AppColors.settingsSurfaceRaised,
                  borderRadius: AppRadius.control,
                ),
                child: Text(
                  option,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        option == value ? FontWeight.w600 : FontWeight.w400,
                    color: option == value
                        ? AppColors.onInk
                        : AppColors.inkSecondary,
                  ),
                ),
              ),
            ),
          ),
      ],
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
                borderRadius: AppRadius.control,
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
        Text(tr('桌面小组件'), style: AppText.pageTitle),
        const SizedBox(height: 3),
        Text(tr('调好背景、圆角和锁屏清单，预览会立刻更新'),
            style: AppText.pageSubtitle),
      ],
    );
  }

  Widget _card(List<Widget> children) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
        border: AppColors.showCardBorder
            ? Border.all(
                color: AppColors.surfaceBorder,
                width: AppColors.cardBorderWidth,
              )
            : null,
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _row({
    required String title,
    String? description,
    required Widget control,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
        if (description != null) ...[
          const SizedBox(height: 2),
          Text(
            description,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: AppColors.inkTertiary,
            ),
          ),
        ],
        const SizedBox(height: 8),
        control,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return KeyedSubtree(
      key: ValueKey('widget-settings-${brightness.name}'),
      child: Scaffold(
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
                  const SizedBox(height: 20),
                  _card([
                    _row(
                      title: tr('模拟显示'),
                      description: tr('按当前背景、圆角、磨砂和优先级设置画出来；数据来自你现在的待办'),
                      control: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _pills(
                            options: [
                              for (final label in _sizeLabels.values) label,
                            ],
                            value: _sizeLabels[_previewSize]!,
                            onChanged: (label) {
                              final id = _sizeLabels.entries
                                  .firstWhere((entry) => entry.value == label)
                                  .key;
                              setState(() => _previewSize = id);
                            },
                          ),
                          const SizedBox(height: 12),
                          HomeWidgetPreview(
                            tasks: widget.tasks,
                            background: _background,
                            frost: _frost,
                            showPriority: _showPriority,
                            size: _previewSize,
                            radius: _widgetRadius,
                          ),
                        ],
                      ),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  _card([
                    _row(
                      title: tr('背景'),
                      description: tr('跟随主题时，小组件和系统的浅色 / 深色一起变'),
                      control: AppearanceSegmented(
                        options: [
                          for (final value in _labels.values) tr(value),
                        ],
                        value: tr(_labels[_background]!),
                        onChanged: (label) {
                          final id = _labels.entries
                              .firstWhere((entry) => tr(entry.value) == label)
                              .key;
                          unawaited(_setBackground(id));
                        },
                      ),
                    ),
                    const SizedBox(height: 18),
                    _row(
                      title: tr('圆角'),
                      description: tr('只影响 2×2、4×2、4×4；1×4 保持原来的样式'),
                      control: _pills(
                        options: [
                          for (final r in AppPrefs.widgetRadiusOptions) '$r',
                        ],
                        value: '$_widgetRadius',
                        onChanged: (label) {
                          final value = int.tryParse(label);
                          if (value != null) unawaited(_setWidgetRadius(value));
                        },
                      ),
                    ),
                    const SizedBox(height: 18),
                    _row(
                      title: tr('磨砂程度'),
                      description: _background == 'glass'
                          ? tr('数值越大，卡片底色越不透明，透出的壁纸越少')
                          : tr('仅「磨砂」背景可用'),
                      control: Row(
                        children: [
                          Expanded(
                            child: Slider(
                              value: _frost.toDouble(),
                              min: 10,
                              max: 90,
                              divisions: 8,
                              activeColor: AppColors.ink,
                              onChanged: _background == 'glass'
                                  ? (value) {
                                      final next = value.round();
                                      if (next == _frost) return;
                                      setState(() => _frost = next);
                                    }
                                  : null,
                              onChangeEnd: _background == 'glass'
                                  ? (value) {
                                      unawaited(_setFrost(value.round()));
                                      unawaited(_refresh());
                                    }
                                  : null,
                            ),
                          ),
                          SizedBox(
                            width: 44,
                            child: Text(
                              '$_frost%',
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.inkSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('显示优先级色条'),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        Switch(
                          value: _showPriority,
                          activeThumbColor: AppColors.ink,
                          onChanged: (value) => unawaited(_setShowPriority(value)),
                        ),
                      ],
                    ),
                  ]),
                  if (PlatformCaps.supportsLockCard &&
                      AppearanceAccess.allowed) ...[
                    const SizedBox(height: 14),
                    _card([
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr('锁屏清单'),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.ink,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  tr('点亮锁屏时，把接下来最多五条待办一起列出来'),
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
                            value: _lockEnabled,
                            activeThumbColor: AppColors.ink,
                            onChanged: (value) =>
                                unawaited(_setLockEnabled(value)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      LockScreenPreview(
                        tasks: widget.tasks,
                        background: _lockBackground,
                        hours: _lockHours,
                        scope: _lockScope,
                        radius: _lockRadius,
                      ),
                      if (_notificationsAllowed == false) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                          decoration: BoxDecoration(
                            color: AppColors.settingsSurfaceRaised,
                            borderRadius: AppRadius.control,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.notifications_off_outlined,
                                size: 16,
                                color: AppColors.inkSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  tr('通知权限未开启，锁屏清单不会出现'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.4,
                                    color: AppColors.inkSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () =>
                                    unawaited(_requestLockNotifications()),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 4),
                                  child: Text(
                                    tr('去授权'),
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
                      const SizedBox(height: 14),
                      _row(
                        title: tr('显示范围'),
                        description: tr('「所有待办」显示接下来五条；「提前量内」只看快进入提醒窗口的'),
                        control: _pills(
                          options: [
                            for (final item in LockCardScope.values) item.label,
                          ],
                          value: _lockScope.label,
                          onChanged: (label) {
                            final picked = LockCardScope.values.firstWhere(
                              (item) => item.label == label,
                              orElse: () => _lockScope,
                            );
                            unawaited(_setLockScope(picked));
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                      _row(
                        title: tr('卡片底色'),
                        description: tr('锁屏卡片可以单独选底色，不会影响桌面小组件'),
                        control: _pills(
                          options: [
                            for (final b in LockCardBackground.values) b.label,
                          ],
                          value: _lockBackground.label,
                          onChanged: (label) {
                            final picked = LockCardBackground.values.firstWhere(
                              (b) => b.label == label,
                              orElse: () => _lockBackground,
                            );
                            unawaited(_setLockBackground(picked));
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                      _row(
                        title: tr('圆角'),
                        description: tr('锁屏通知卡片的圆角，单独生效'),
                        control: _pills(
                          options: [
                            for (final r in LockCardPreference.radiusOptions) '$r',
                          ],
                          value: '$_lockRadius',
                          onChanged: (label) {
                            final value = int.tryParse(label);
                            if (value != null) unawaited(_setLockRadius(value));
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                      _row(
                        title: tr('提前多久显示'),
                        description: tr('到点前这么久，卡片开始显示这一条'),
                        control: _pills(
                          options: [
                            for (final hours
                                in LockCardPreference.hoursOptions)
                              tr('{h} 小时', args: {'h': '$hours'}),
                          ],
                          value: tr('{h} 小时',
                              args: {'h': '$_lockHours'}),
                          onChanged: (label) {
                            final hours = LockCardPreference.hoursOptions
                                .firstWhere(
                              (h) => tr('{h} 小时', args: {'h': '$h'}) == label,
                              orElse: () => _lockHours,
                            );
                            unawaited(_setLockHours(hours));
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        tr('最多五条，显示在锁屏通知里；若看不到，请允许通知并在系统设置里开启锁屏通知。'),
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.5,
                          color: AppColors.inkTertiary,
                        ),
                      ),
                    ]),
                  ],
                  const SizedBox(height: 14),
                  _card([
                    Text(
                      tr('添加小组件'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('长按桌面空白处 → 小组件 → RemindSync，可选 1×4、2×2、4×2、4×4。'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/appearance_access.dart';
import '../data/lock_card.dart';
import '../data/platform_caps.dart';
import '../data/preferences.dart';
import '../data/quick_button.dart';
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
    '4x2': '4×2',
  };

  static const _permissionChannel = MethodChannel('app.remindsync/reminder');

  /// 锁屏清单暂时停用；保留整块界面代码，恢复时改回 true。
  static const bool _lockScreenFeatureEnabled = false;

  final Map<String, String> _backgrounds = <String, String>{};
  final Map<String, int> _frosts = <String, int>{};
  final Map<String, bool> _showPriorities = <String, bool>{};
  final Map<String, int> _radii = <String, int>{};
  String _previewSize = '4x2';
  late bool _lockEnabled;
  late bool _quickButtonEnabled;
  late bool _quickButtonPriority;
  late LockCardBackground _lockBackground;
  late int _lockRadius;
  late int _lockOpacity;
  late int _lockOffset;
  bool? _overlayAllowed;
  late final AppLifecycleListener _lifecycle;

  String get _background =>
      _backgrounds[_previewSize] ??
      (_previewSize == '4x2' ? 'dark' : AppPrefs.widgetBackground);
  int get _frost => _frosts[_previewSize] ?? AppPrefs.widgetFrost;
  bool get _showPriority =>
      _showPriorities[_previewSize] ?? AppPrefs.widgetShowPriority;
  int get _widgetRadius => _radii[_previewSize] ?? AppPrefs.widgetRadius;

  @override
  void initState() {
    super.initState();
    for (final size in _sizeLabels.keys) {
      _backgrounds[size] = size == '4x2' ? 'dark' : AppPrefs.widgetBackground;
      _frosts[size] = AppPrefs.widgetFrost;
      _showPriorities[size] = AppPrefs.widgetShowPriority;
      _radii[size] = AppPrefs.widgetRadius;
    }
    _lockEnabled = LockCardPreference.enabled;
    _quickButtonEnabled = AppPrefs.quickButtonEnabled;
    _quickButtonPriority = AppPrefs.quickButtonPriorityColor;
    _lockBackground = LockCardPreference.background;
    _lockRadius = LockCardPreference.radius;
    _lockOpacity = LockCardPreference.opacity;
    _lockOffset = LockCardPreference.offset;
    _lifecycle = AppLifecycleListener(
      onResume: () {
        unawaited(_refreshOverlay());
        if (_lockEnabled) unawaited(LockCardBridge.sync(widget.tasks));
        if (_quickButtonEnabled)
          unawaited(QuickButtonBridge.sync(widget.tasks));
      },
    );
    unawaited(_loadWidgetStyles());
    unawaited(_refreshOverlay());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// 每个尺寸单独一套背景 / 磨砂 / 圆角 / 优先级色条；旧版全局值作为默认。
  Future<void> _loadWidgetStyles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var changed = false;
      for (final size in _sizeLabels.keys) {
        final bg = prefs.getString('widget_${size}_background');
        if (bg == 'system' || bg == 'light' || bg == 'dark' || bg == 'glass') {
          _backgrounds[size] = bg!;
          changed = true;
        }
        final frost =
            int.tryParse(prefs.getString('widget_${size}_frost') ?? '');
        if (frost != null) {
          _frosts[size] = frost.clamp(10, 90);
          changed = true;
        }
        final priority = prefs.getString('widget_${size}_show_priority');
        if (priority != null) {
          _showPriorities[size] = priority != '0';
          changed = true;
        }
        final radius =
            int.tryParse(prefs.getString('widget_${size}_radius') ?? '');
        if (radius != null &&
            radius >= AppPrefs.widgetRadiusMin &&
            radius <= AppPrefs.widgetRadiusMax) {
          _radii[size] = radius;
          changed = true;
        }
      }
      if (!changed || !mounted) return;
      setState(() {});
    } catch (_) {
      // 测试环境没有原生 SharedPreferences 时保留全局默认值。
    }
  }

  Future<void> _saveWidgetPref(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('widget_${_previewSize}_$key', value);
    } catch (_) {
      // 页面里仍然立即生效；原生下次刷新会重新读取。
    }
  }

  Future<void> _refreshOverlay() async {
    if (!PlatformCaps.supportsLockCard) return;
    try {
      final allowed =
          await _permissionChannel.invokeMethod<bool>('canOverlay') ?? false;
      if (!mounted) return;
      setState(() => _overlayAllowed = allowed);
      if (allowed && _quickButtonEnabled) {
        unawaited(QuickButtonBridge.sync(widget.tasks));
      }
    } on Object {
      if (!mounted) return;
      setState(() => _overlayAllowed = false);
    }
  }

  Future<void> _requestOverlay() async {
    Haptics.select();
    if (!PlatformCaps.supportsLockCard) return;
    try {
      await _permissionChannel.invokeMethod<void>('requestOverlay');
    } on Object {
      // 系统设置打不开时，页面还写着该去哪儿开。
    }
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await _refreshOverlay();
    if (_lockEnabled) await LockCardBridge.sync(widget.tasks);
    if (_quickButtonEnabled) await QuickButtonBridge.sync(widget.tasks);
  }

  Future<void> _setQuickButtonEnabled(bool value) async {
    Haptics.select();
    setState(() => _quickButtonEnabled = value);
    await AppPrefs.setQuickButtonEnabled(value);
    if (value) {
      await QuickButtonBridge.sync(widget.tasks);
      if (_overlayAllowed != true) unawaited(_requestOverlay());
    } else {
      await QuickButtonBridge.cancel();
    }
  }

  Future<void> _setQuickButtonPriority(bool value) async {
    Haptics.select();
    setState(() => _quickButtonPriority = value);
    await AppPrefs.setQuickButtonPriorityColor(value);
    if (_quickButtonEnabled) await QuickButtonBridge.sync(widget.tasks);
  }

  Future<void> _setLockEnabled(bool value) async {
    Haptics.select();
    setState(() => _lockEnabled = value);
    await LockCardPreference.save(enabled: value);
    if (value) {
      await LockCardBridge.sync(widget.tasks);
      if (_overlayAllowed != true) unawaited(_requestOverlay());
    } else {
      await LockCardBridge.cancel();
    }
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

  Future<void> _setLockOpacity(int value) async {
    Haptics.select();
    setState(() => _lockOpacity = value);
    await LockCardPreference.save(opacity: value);
    await LockCardBridge.setStyle();
  }

  Future<void> _setLockOffset(int value) async {
    Haptics.select();
    setState(() => _lockOffset = value);
    await LockCardPreference.save(offset: value);
    await LockCardBridge.setStyle();
  }

  Future<void> _refresh() async {
    await WidgetBridge.refresh();
  }

  Future<void> _setBackground(String value) async {
    Haptics.select();
    setState(() => _backgrounds[_previewSize] = value);
    await _saveWidgetPref('background', value);
    unawaited(_refresh());
  }

  Future<void> _setFrost(int value) async {
    setState(() => _frosts[_previewSize] = value);
    await _saveWidgetPref('frost', '$value');
  }

  Future<void> _setShowPriority(bool value) async {
    Haptics.select();
    setState(() => _showPriorities[_previewSize] = value);
    await _saveWidgetPref('show_priority', value ? '1' : '0');
    unawaited(_refresh());
  }

  Future<void> _setWidgetRadius(int value) async {
    Haptics.select();
    setState(() => _radii[_previewSize] = value);
    await _saveWidgetPref('radius', '$value');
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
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
        Text(tr('调好背景、圆角和小组件尺寸，预览会立刻更新'), style: AppText.pageSubtitle),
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
                    const SizedBox(height: 18),
                    Divider(color: AppColors.surfaceBorder, height: 1),
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        tr('正在设置 {size} 小组件',
                            args: {'size': _sizeLabels[_previewSize]!}),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                    ),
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
                    if (_previewSize != '1x4') ...[
                      const SizedBox(height: 18),
                      _row(
                        title: tr('圆角'),
                        description: tr('4×2 可调 8–24px；1×4 保持原来的圆角'),
                        control: Row(
                          children: [
                            Expanded(
                              child: Slider(
                                value: _widgetRadius.toDouble(),
                                min: AppPrefs.widgetRadiusMin.toDouble(),
                                max: AppPrefs.widgetRadiusMax.toDouble(),
                                divisions: AppPrefs.widgetRadiusMax -
                                    AppPrefs.widgetRadiusMin,
                                activeColor: AppColors.ink,
                                onChanged: (value) {
                                  final next = value.round();
                                  if (next == _widgetRadius) return;
                                  setState(() => _radii[_previewSize] = next);
                                },
                                onChangeEnd: (value) {
                                  unawaited(_setWidgetRadius(value.round()));
                                  unawaited(_refresh());
                                },
                              ),
                            ),
                            SizedBox(
                              width: 38,
                              child: Text(
                                '$_widgetRadius',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.inkSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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
                                      setState(
                                          () => _frosts[_previewSize] = next);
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
                          onChanged: (value) =>
                              unawaited(_setShowPriority(value)),
                        ),
                      ],
                    ),
                  ]),
                  if (PlatformCaps.supportsQuickButton) ...[
                    const SizedBox(height: 14),
                    _card([
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 50,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: const Color(0xFF242422),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: const Icon(Icons.check,
                                color: Colors.white, size: 26),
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
                                  tr('手机边缘常驻：点一下看今天、最该关注和今日剩余，拖动后吸附左右边缘；拖到底部 1/8 可关闭。'),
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
                              ],
                            ),
                          ),
                          Switch(
                            value: _quickButtonEnabled,
                            activeThumbColor: AppColors.ink,
                            onChanged: (value) =>
                                unawaited(_setQuickButtonEnabled(value)),
                          ),
                        ],
                      ),
                      if (_quickButtonEnabled) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                tr('按钮优先级配色'),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink,
                                ),
                              ),
                            ),
                            Switch(
                              value: _quickButtonPriority,
                              activeThumbColor: AppColors.ink,
                              onChanged: (value) =>
                                  unawaited(_setQuickButtonPriority(value)),
                            ),
                          ],
                        ),
                        Text(
                          tr('开启后按钮背景显示「最该关注」里离现在最快任务的优先级颜色；没有可关注任务时保持黑色。'),
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.4,
                            color: AppColors.inkTertiary,
                          ),
                        ),
                      ],
                      if (_overlayAllowed == false && _quickButtonEnabled) ...[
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
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 2),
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
                    ]),
                  ],
                  if (_lockScreenFeatureEnabled &&
                      PlatformCaps.supportsLockCard &&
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
                                  tr('常驻显示最近逾期 2 条和今天剩余待办；关闭此开关才会收起'),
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
                        radius: _lockRadius,
                        opacity: _lockOpacity,
                        offset: _lockOffset,
                      ),
                      if (_overlayAllowed == false) ...[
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
                                Icons.window_outlined,
                                size: 16,
                                color: AppColors.inkSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  tr('需要允许显示在其他应用上层，否则锁屏清单不会出现'),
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
                                onTap: () => unawaited(_requestOverlay()),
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
                        title: tr('背景透明度'),
                        description: tr('0 完全透明，100 完全不透明；磨砂本身带半透明'),
                        control: Row(
                          children: [
                            Expanded(
                              child: Slider(
                                value: _lockOpacity.toDouble(),
                                min: 0,
                                max: 100,
                                divisions: 20,
                                activeColor: AppColors.ink,
                                onChanged: (value) {
                                  final next = value.round();
                                  if (next == _lockOpacity) return;
                                  setState(() => _lockOpacity = next);
                                },
                                onChangeEnd: (value) =>
                                    unawaited(_setLockOpacity(value.round())),
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              child: Text(
                                '$_lockOpacity%',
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
                      const SizedBox(height: 14),
                      _row(
                        title: tr('高低位置'),
                        description: tr('0 最靠上，100 最靠下；浮层不拦截锁屏触摸'),
                        control: Row(
                          children: [
                            Expanded(
                              child: Slider(
                                value: _lockOffset.toDouble(),
                                min: 0,
                                max: 100,
                                divisions: 20,
                                activeColor: AppColors.ink,
                                onChanged: (value) {
                                  final next = value.round();
                                  if (next == _lockOffset) return;
                                  setState(() => _lockOffset = next);
                                },
                                onChangeEnd: (value) =>
                                    unawaited(_setLockOffset(value.round())),
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              child: Text(
                                '$_lockOffset%',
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
                        description: tr('拖到合适的大小，预览会同步更新'),
                        control: Row(
                          children: [
                            Expanded(
                              child: Slider(
                                value: _lockRadius.toDouble(),
                                min: LockCardPreference.minRadius.toDouble(),
                                max: LockCardPreference.maxRadius.toDouble(),
                                divisions: LockCardPreference.maxRadius -
                                    LockCardPreference.minRadius,
                                activeColor: AppColors.ink,
                                onChanged: (value) {
                                  final next = value.round();
                                  if (next == _lockRadius) return;
                                  setState(() => _lockRadius = next);
                                },
                                onChangeEnd: (value) =>
                                    unawaited(_setLockRadius(value.round())),
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              child: Text(
                                '$_lockRadius',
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
                      const SizedBox(height: 10),
                      Text(
                        tr('常驻显示最近逾期 2 条和今天剩余待办，最多五条；需要允许「显示在其他应用上层」。只有关闭这个开关才会收起。'),
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.5,
                          color: AppColors.inkTertiary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              tr('锁屏仍不显示时，请在系统设置 → 应用 → RemindSync 中允许「锁屏显示」「后台弹出界面」「自启动」，并关闭电池优化。'),
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.5,
                                color: AppColors.inkTertiary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                unawaited(ReminderService.openAppDetails()),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 4, vertical: 2),
                              child: Text(
                                tr('系统设置'),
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
                      tr('长按桌面空白处 → 小组件 → RemindSync，可选 1×4、4×2。'),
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

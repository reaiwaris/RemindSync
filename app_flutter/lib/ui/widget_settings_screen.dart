import 'dart:async';

import 'package:flutter/material.dart';

import '../data/preferences.dart';
import '../data/widget_bridge.dart';
import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'appearance_screen.dart';
import 'haptics.dart';
import 'theme.dart';

/// 「设置 → 桌面小组件」：背景风格、磨砂程度、优先级色条。
///
/// 样式的读取方是 Android 原生 Provider：它从 SharedPreferences 里读这几项，
/// 所以这里改完只需要 [WidgetBridge.refresh]，不用把整个任务快照再推一遍。
class WidgetSettingsScreen extends StatefulWidget {
  const WidgetSettingsScreen({super.key});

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

  late String _background;
  late int _frost;
  late bool _showPriority;

  @override
  void initState() {
    super.initState();
    _background = AppPrefs.widgetBackground;
    _frost = AppPrefs.widgetFrost;
    _showPriority = AppPrefs.widgetShowPriority;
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
        Text(tr('调好背景和磨砂，桌面上的组件会立刻重画'),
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
                      title: tr('磨砂程度'),
                      description: _background == 'glass'
                          ? tr('数值越大，卡片越透，桌面壁纸的纹理越明显')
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

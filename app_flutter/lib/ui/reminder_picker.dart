import '../data/license.dart';
import '../data/preferences.dart';
import '../data/platform_caps.dart';
import 'background.dart';
import 'package:flutter/material.dart';
import '../../l10n/app_locale.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';
import 'panel_dialog.dart';
import 'smart_composer.dart';

import 'theme.dart';

/// 把分钟数变成人看的提醒文案。
///
/// 0 表示准点。设置里可以追加自定义种类（分钟 / 小时 / 天 / 周 / 月），
/// 这里只负责把存下来的分钟数按最合适的单位显示出来。
String reminderOffsetLabel(int minutes) {
  if (minutes <= 0) return tr('准点');
  if (minutes % 43200 == 0) {
    return tr('{n} 个月前', args: {'n': '${minutes ~/ 43200}'});
  }
  if (minutes % 10080 == 0) {
    return tr('{n} 周前', args: {'n': '${minutes ~/ 10080}'});
  }
  if (minutes % 1440 == 0) {
    return tr('{n} 天前', args: {'n': '${minutes ~/ 1440}'});
  }
  if (minutes % 60 == 0) {
    return tr('{n} 小时前', args: {'n': '${minutes ~/ 60}'});
  }
  return tr('{n} 分钟前', args: {'n': '$minutes'});
}

/// 可以直接勾选的提醒提前量（分钟）。
///
/// 0 表示准点。提前量是分钟数，模型里存的就是这个数；列表来自设置里的
/// 「提醒种类」，默认六个，用户追加后这里立刻跟着变。
Map<int, String> get kReminderOptions => <int, String>{
      for (final minutes in AppPrefs.reminderPresets)
        minutes: reminderOffsetLabel(minutes),
    };

/// 提醒的多选面板。
///
/// 一条任务可以同时设几个提醒（准点、提前 10 分钟、提前 1 小时……），所以这里
/// 是复选而不是单选：以前那个下拉框只能留一个，存下去还会丢。
class ReminderPickerSheet extends StatefulWidget {
  const ReminderPickerSheet({
    super.key,
    required this.options,
    required this.selected,
    this.strong = false,
    this.showHandle = false,
    this.topOnly = true,
    this.onChanged,
  });

  final Map<int, String> options;
  final Set<int> selected;

  /// 强提醒：到点全屏亮屏，而不是只往通知栏里放一条。
  final bool strong;

  /// 顶上那条小把手：只有贴着屏幕底边弹出来的面板才需要（居中弹窗不用）。
  final bool showHandle;

  /// 只有上面两个角是圆的：贴着屏幕底边的面板用；居中弹窗要四个角都圆。
  final bool topOnly;

  /// 勾选/切换时立即回传，关闭面板也保留这些改动。
  final ValueChanged<({Set<int> offsets, bool strong})>? onChanged;

  @override
  State<ReminderPickerSheet> createState() => _ReminderPickerSheetState();
}

class _ReminderPickerSheetState extends State<ReminderPickerSheet> {
  late final Set<int> _selected = Set.of(widget.selected);
  late bool _strong = widget.strong;

  /// 这次要显示的列表：当前种类 + 任务里已有的旧自定义值（保证不会在勾选面板里消失）。
  List<MapEntry<int, String>> get _entries {
    final all = <int, String>{...widget.options};
    for (final minutes in _selected) {
      all.putIfAbsent(minutes, () => reminderOffsetLabel(minutes));
    }
    return all.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
  }

  void _done() {
    Haptics.select();
    Navigator.of(context).pop(
      (offsets: Set<int>.of(_selected), strong: _strong),
    );
  }

  void _notify() {
    widget.onChanged?.call(
      (offsets: Set<int>.of(_selected), strong: _strong),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 高度最多半屏：列表在中部滚，强提醒固定底部，不再把整张纸拉高。
    final maxHeight = MediaQuery.sizeOf(context).height * 0.5;
    return GlassSurface(
      radius: AppRadius.sheetRadius,
      color: AppColors.sheetCard,
      topOnly: widget.topOnly,
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.showHandle) SheetHandle(onTap: _done),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('提醒'),
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink),
                      ),
                    ),
                    GestureDetector(
                      onTap: _done,
                      child: Text(
                        tr('完成'),
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                fit: FlexFit.loose,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final entry in _entries)
                        CheckboxListTile(
                          value: _selected.contains(entry.key),
                          activeColor: AppColors.ink,
                          checkColor: AppColors.page,
                          title: Text(entry.value,
                              style: TextStyle(
                                  fontSize: 16, color: AppColors.ink)),
                          controlAffinity: ListTileControlAffinity.leading,
                          onChanged: (checked) {
                            Haptics.select();
                            setState(() {
                              if (checked == true) {
                                _selected.add(entry.key);
                              } else {
                                _selected.remove(entry.key);
                              }
                            });
                            _notify();
                          },
                        ),
                    ],
                  ),
                ),
              ),
              // 强提醒常驻底部，不跟列表滚；全屏能力由现有权限和平台约束把关。
              if (strongReminderAllowed &&
                  PlatformCaps.supportsStrongReminder) ...[
                Divider(height: 1, color: AppColors.divider),
                SwitchListTile(
                  value: _strong,
                  activeColor: AppColors.ink,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: Text(tr('强提醒（全屏）'),
                      style: TextStyle(fontSize: 15.5, color: AppColors.ink)),
                  subtitle: Text(
                    tr('到点直接亮屏全屏提醒，锁屏时也会弹出来'),
                    style: TextStyle(
                        fontSize: 12.5, color: AppColors.inkSecondary),
                  ),
                  onChanged: (value) {
                    Haptics.select();
                    setState(() => _strong = value);
                    _notify();
                  },
                ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// 打开提醒的多选面板，返回选中的提前量与强提醒开关；用户取消时返回 null。
Future<({Set<int> offsets, bool strong})?> showReminderPicker(
  BuildContext context, {
  required Set<int> selected,
  bool strong = false,
  Map<int, String>? options,
  ValueChanged<({Set<int> offsets, bool strong})>? onChanged,
}) {
  Haptics.select();
  options ??= kReminderOptions;
  // 平板：从整块屏底边升起的面板改成屏幕中间的一张卡片。三栏里右栏只有
  // 整屏 2/5 宽，底部面板会横跨整个屏幕、把左栏也盖住，离手指和视线都远。
  if (useCenterDialog(context)) {
    return showPanelDialog<({Set<int> offsets, bool strong})>(
      context,
      maxWidth: 420,
      maxHeight: 560,
      child: ReminderPickerSheet(
        options: options,
        selected: selected,
        strong: strong,
        topOnly: false,
        onChanged: onChanged,
      ),
    );
  }
  return showModalBottomSheet<({Set<int> offsets, bool strong})>(
    context: context,
    // 放开高度：默认的底弹窗只有半屏高，强提醒那一行会被挤到屏幕外。
    isScrollControlled: true,
    // 底色交给面板自己（GlassSurface）：外面这层要是实的，两层底色在四个角
    // 上会错开一道台阶，深色下尤其明显。
    backgroundColor: Colors.transparent,
    builder: (context) => ReminderPickerSheet(
      options: options!,
      selected: selected,
      strong: strong,
      showHandle: true,
      onChanged: onChanged,
    ),
  );
}

/// 提醒的显示文案：没选就是「不提醒」，选一个就是它自己，选多个就说几个。
String reminderLabel(Set<int> offsets, {bool strong = false}) {
  final base = offsets.isEmpty
      ? tr('不提醒')
      : offsets.length == 1
          ? reminderOffsetLabel(offsets.first)
          : tr('{n} 个提醒', args: {'n': '${offsets.length}'});
  // 强提醒是加在提醒之上的，不是替代提醒：提醒的时间点照旧，只是到点
  // 的时候用全屏的方式喊醒你。
  return strong ? tr('{base} · 强提醒', args: {'base': base}) : base;
}

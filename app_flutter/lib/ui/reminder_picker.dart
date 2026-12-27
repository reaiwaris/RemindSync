import 'dart:async';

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
import 'spring_sheet.dart';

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
  });

  final Map<int, String> options;
  final Set<int> selected;

  /// 强提醒：到点全屏亮屏，而不是只往通知栏里放一条。
  final bool strong;

  /// 顶上那条小把手：只有贴着屏幕底边弹出来的面板才需要（居中弹窗不用）。
  final bool showHandle;

  /// 只有上面两个角是圆的：贴着屏幕底边的面板用；居中弹窗要四个角都圆。
  final bool topOnly;

  @override
  State<ReminderPickerSheet> createState() => _ReminderPickerSheetState();
}

class _ReminderPickerSheetState extends State<ReminderPickerSheet> {
  late final Set<int> _selected = Set.of(widget.selected);
  late bool _strong = widget.strong;

  /// 自定义提前量：面板上勾一个「45 分钟前」。
  final TextEditingController _custom = TextEditingController();
  int _customUnit = 1;
  String? _customError;

  Map<int, String> get _units => <int, String>{
        1: tr('分钟'),
        60: tr('小时'),
        1440: tr('天'),
        10080: tr('周'),
        43200: tr('月'),
      };

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  /// 把自定义的提前量加进「提醒种类」并立即选中。
  ///
  /// 单位由自定义下拉选择（分钟 / 小时 / 天 / 周 / 月），存进模型的始终是
  /// 分钟数；设置里只能删除用户后加的项，不能在这里之外偷偷改默认六项。
  Future<void> _addCustom() async {
    final amount = int.tryParse(_custom.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _customError = tr('请输入大于 0 的提醒时间'));
      return;
    }
    final minutes = amount * _customUnit;
    if (minutes <= 0 || minutes > 10 * 365 * 24 * 60) {
      setState(() => _customError = tr('提醒时间太长了'));
      return;
    }
    Haptics.select();
    setState(() {
      _selected.add(minutes);
      _custom.clear();
      _customError = null;
    });
    // 已选状态先落界面（用户立刻看到/点“完成”）；种类写入随后完成。
    if (!AppPrefs.reminderPresets.contains(minutes)) {
      await AppPrefs.setReminderPresets(<int>{
        ...AppPrefs.reminderPresets,
        minutes,
      });
    }
  }

  Future<void> _pickCustomUnit() async {
    final picked = await showSpringSheet<int>(
      context,
      builder: (_) => _ReminderUnitSheet(
        selected: _customUnit,
        units: _units,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _customUnit = picked);
  }

  /// 已经勾上的、但不在固定选项里的那些（自定义的）。
  List<int> get _customSelected =>
      _selected.where((m) => !widget.options.containsKey(m)).toList()..sort();

  @override
  Widget build(BuildContext context) {
    // 面板本身比半屏高，默认的底弹窗只给一半高度，强提醒那一行会被挤到
    // 屏幕外、藏在底部安全区下面。所以这里放开高度限制，内容超出就自己滚。
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    // 和「大卡片」同一套：底色 sheetCard + 磨砂 8。圆角走统一的 token，
    // 外面那层（`showModalBottomSheet` 的框）也是同一个半径，两个角对得上。
    return GlassSurface(
      radius: AppRadius.sheetRadius,
      color: AppColors.sheetCard,
      topOnly: widget.topOnly,
      // 和「一张纸」同款的柔和投影：这几个面板是同一家人，看上去就该一样。
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.showHandle) const SheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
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
                        onTap: () {
                          Haptics.select();
                          Navigator.of(context).pop(
                            (offsets: Set<int>.of(_selected), strong: _strong),
                          );
                        },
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
                for (final entry in widget.options.entries)
                  CheckboxListTile(
                    value: _selected.contains(entry.key),
                    activeColor: AppColors.ink,
                    checkColor: AppColors.page,
                    title: Text(entry.value,
                        style: TextStyle(fontSize: 16, color: AppColors.ink)),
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
                    },
                  ),
                // 自定义提前量：固定选项里没有的分钟数（比如 45 分钟前）。
                for (final minutes in _customSelected)
                  CheckboxListTile(
                    value: true,
                    activeColor: AppColors.ink,
                    checkColor: AppColors.page,
                    title: Text(
                      reminderOffsetLabel(minutes),
                      style: TextStyle(fontSize: 16, color: AppColors.ink),
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (checked) {
                      Haptics.select();
                      setState(() => _selected.remove(minutes));
                    },
                  ),
                // 自己加一种提醒：数量 + 单位（自定义下拉）+ 添加。
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('reminder_custom_minutes'),
                              controller: _custom,
                              keyboardType: TextInputType.number,
                              style: TextStyle(
                                  fontSize: 16, color: AppColors.ink),
                              decoration: InputDecoration(
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 12),
                                hintText: tr('数量'),
                                hintStyle: TextStyle(
                                    color: AppColors.inkTertiary),
                                border: OutlineInputBorder(
                                  borderRadius: AppRadius.control,
                                  borderSide: BorderSide(
                                      color: AppColors.surfaceBorder),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: AppRadius.control,
                                  borderSide: BorderSide(
                                      color: AppColors.surfaceBorder),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: AppRadius.control,
                                  borderSide: BorderSide(color: AppColors.ink),
                                ),
                              ),
                              onSubmitted: (_) => _addCustom(),
                            ),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            key: const Key('reminder_custom_unit'),
                            behavior: HitTestBehavior.opaque,
                            onTap: _pickCustomUnit,
                            child: Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: AppColors.settingsSurfaceRaised,
                                borderRadius: AppRadius.control,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _units[_customUnit] ?? tr('分钟'),
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    Icons.expand_more_rounded,
                                    size: 18,
                                    color: AppColors.inkTertiary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            key: const Key('reminder_custom_add'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => unawaited(_addCustom()),
                            child: Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: AppColors.ink,
                                borderRadius: AppRadius.control,
                              ),
                              child: Text(
                                tr('添加'),
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.onInk,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_customError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _customError!,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.overdueMark,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                // 强提醒是激活版功能：没激活就整行不出现——看得见点不了更伤。
                // iOS 上也没有全屏强提醒（见 `platform_caps.dart`），同样不出现。
                if (strongReminderAllowed &&
                    PlatformCaps.supportsStrongReminder) ...[
                  Divider(height: 20, color: AppColors.inkTertiary),
                  // 强提醒：锁屏或者应用在后台时直接亮屏提醒。
                  SwitchListTile(
                    value: _strong,
                    activeColor: AppColors.ink,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: Text(tr('强提醒（全屏）'),
                        style: TextStyle(fontSize: 16, color: AppColors.ink)),
                    subtitle: Text(
                      tr('到点直接亮屏全屏提醒，锁屏时也会弹出来'),
                      style: TextStyle(
                          fontSize: 13, color: AppColors.inkSecondary),
                    ),
                    onChanged: (value) {
                      Haptics.select();
                      setState(() => _strong = value);
                    },
                  ),
                ],
                const SizedBox(height: 8),
                // 底部安全区（手势条）之上再留 10px，强提醒那一行就不会被挡住。
                const SizedBox(height: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 自定义提醒的单位选择：和主面板同一套纸张/圆角，不弹系统下拉框。
class _ReminderUnitSheet extends StatelessWidget {
  const _ReminderUnitSheet({
    required this.selected,
    required this.units,
  });

  final int selected;
  final Map<int, String> units;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Material(
        color: AppColors.sheetCard,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.sheetRadius),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                tr('选择单位'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 10),
              for (final entry in units.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GestureDetector(
                    key: ValueKey('reminder_unit_${entry.key}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(entry.key),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                      decoration: BoxDecoration(
                        color: entry.key == selected
                            ? AppColors.settingsSurfaceRaised
                            : Colors.transparent,
                        borderRadius: AppRadius.control,
                        border: Border.all(
                          color: entry.key == selected
                              ? AppColors.ink
                              : AppColors.surfaceBorder,
                          width: entry.key == selected ? 1.4 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.value,
                              style: TextStyle(
                                  fontSize: 15, color: AppColors.ink),
                            ),
                          ),
                          if (entry.key == selected)
                            Icon(Icons.check_rounded,
                                size: 18, color: AppColors.ink),
                        ],
                      ),
                    ),
                  ),
                ),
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

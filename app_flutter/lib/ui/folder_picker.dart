import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import '../model/folders.dart';
import 'background.dart';
import 'haptics.dart';
import 'smart_composer.dart';
import 'theme.dart';

/// 图标选择的结果。`id == null` 表示「自动识别」。
///
/// 用一个包装类而不是直接 `String?`：`null` 还要留给「用户取消没选」那一种
/// 情况，两者不能混在一起。
class FolderIconChoice {
  const FolderIconChoice(this.id);

  final String? id;
}

/// 文件夹图标选择器：网格 + 当前项高亮。
///
/// [selected] 是**当前生效的图标 id**（自动识别时是识别出来的那一个）。
/// 「自动」那一格是动作（清掉手选、回到按名字识别），不参与高亮——当前
/// 生效的是哪颗图标，哪颗就亮。选中后把 [FolderIconChoice] 带回去。
Future<FolderIconChoice?> showFolderIconPicker(
  BuildContext context, {
  required String selected,
}) {
  return showModalBottomSheet<FolderIconChoice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final keyboard = MediaQuery.viewInsetsOf(sheetContext).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: GlassSurface(
          radius: AppRadius.sheetRadius,
          color: AppColors.sheetCard,
          topOnly: true,
          // 和「一张纸」同款投影：这些面板是同一家人。
          elevation: 12,
          shadowColor: Colors.black.withValues(alpha: 0.10),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                  child: Text(
                    tr('选择图标'),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _iconOption(
                          sheetContext,
                          id: null,
                          icon: Icons.auto_awesome_rounded,
                          selected: false,
                        ),
                        for (final spec in FolderIcons.all)
                          _iconOption(
                            sheetContext,
                            id: spec.id,
                            icon: spec.icon,
                            selected: spec.id == selected,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Widget _iconOption(
  BuildContext context, {
  required String? id,
  required IconData icon,
  required bool selected,
}) {
  return InkWell(
    key: Key('folder_icon_option_${id ?? 'auto'}'),
    borderRadius: AppRadius.control,
    onTap: () {
      Haptics.select();
      Navigator.of(context).pop(FolderIconChoice(id));
    },
    child: Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: selected ? AppColors.controlFill : Colors.transparent,
        borderRadius: AppRadius.control,
        border: Border.all(
          color: selected ? AppColors.ink : AppColors.surfaceBorder,
          width: selected ? 1.6 : 1,
        ),
      ),
      child: Center(
        child: Icon(
          icon,
          size: 24,
          color: selected ? AppColors.ink : AppColors.inkSecondary,
        ),
      ),
    ),
  );
}

/// 选文件夹：一列（图标 + 名字 + 当前项打勾），可选的「推荐」项带一颗小标。
Future<String?> showFolderPickerSheet(
  BuildContext context, {
  required List<String> folders,
  required String current,
  String? recommended,
  Map<String, String> icons = const {},
}) {
  final names = <String>[
    if (!folders.contains(kDefaultFolderName)) kDefaultFolderName,
    for (final name in folders)
      if (name.trim().isNotEmpty) name,
  ];
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final keyboard = MediaQuery.viewInsetsOf(sheetContext).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: GlassSurface(
          radius: AppRadius.sheetRadius,
          color: AppColors.sheetCard,
          topOnly: true,
          elevation: 12,
          shadowColor: Colors.black.withValues(alpha: 0.10),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
                  child: Text(
                    tr('选择文件夹'),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final name in names)
                          _folderOption(
                            sheetContext,
                            name: name,
                            current: current,
                            recommended: recommended,
                            icons: icons,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Widget _folderOption(
  BuildContext context, {
  required String name,
  required String current,
  String? recommended,
  required Map<String, String> icons,
}) {
  final isDefault = name == kDefaultFolderName;
  final display = isDefault ? tr(kDefaultFolderName) : name;
  final iconId = FolderIcons.resolveIcon(name, icons[name]);
  final active = current == name;
  final suggested = recommended == name;
  return InkWell(
    key: Key('folder_pick_$name'),
    onTap: () {
      Haptics.select();
      Navigator.of(context).pop(name);
    },
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppColors.controlFill,
              borderRadius: AppRadius.control,
            ),
            child: Center(
              child: Icon(FolderIcons.iconFor(iconId),
                  size: 18, color: AppColors.ink),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              display,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                color: AppColors.ink,
              ),
            ),
          ),
          if (suggested) ...[
            Container(
              key: Key('folder_pick_recommended_$name'),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.ink,
                borderRadius: AppRadius.pill,
              ),
              child: Text(
                tr('推荐'),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.onInk,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (active)
            Icon(Icons.check_rounded, size: 18, color: AppColors.ink),
        ],
      ),
    ),
  );
}

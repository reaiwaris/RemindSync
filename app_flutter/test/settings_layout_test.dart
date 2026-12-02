/// 设置页的行尺寸：图标 22、左内边距 16、图标间距 12、行高 56、
/// 右箭头 18 且距右 16、折叠箭头 13、卡片间距 10、展开内容和图标左边缘对齐。
///
/// 这些断言故意量「渲染出来的像素」，而不是只读常量：以前每个组件各写各的
/// 数字（18/16/14、5/8/12），常量对得上、界面对不上，用户一眼就看出参差。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/ui/settings_metrics.dart';
import 'package:remindsync/ui/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  SettingsScreen buildSettings() => SettingsScreen(
        onOpenData: () {},
        taskCount: 3,
        openCount: 2,
        overdueCount: 1,
        notificationsAllowed: true,
        exactAlarmAllowed: true,
      );

  Future<void> pumpAt(WidgetTester tester, Size logical) async {
    tester.view.physicalSize = logical;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: buildSettings())),
    );
    await tester.pumpAndSettle();
  }

  Finder rowOf(String title) => find
      .ancestor(of: find.text(title), matching: find.byType(SettingsRow))
      .first;

  /// 一行的「内容盒」：固定 56 高的那个 SizedBox（分隔线不占行高）。
  Finder contentBoxOf(Finder row) => find
      .descendant(
        of: row,
        matching: find.byWidgetPredicate(
            (widget) => widget is SizedBox && widget.height == SettingsMetrics.rowHeight),
      )
      .first;

  test('尺寸常量：22 / 16 / 12 / 56 / 10', () {
    expect(SettingsMetrics.iconSize, 22);
    expect(SettingsMetrics.rowPadding, 16);
    expect(SettingsMetrics.iconGap, 12);
    expect(SettingsMetrics.rowHeight, 56);
    expect(SettingsMetrics.trailingIconSize, 18);
    expect(SettingsMetrics.foldIconSize, 13);
    expect(SettingsMetrics.cardGap, 10);
  });

  testWidgets('每一行都是 56 高（收起状态）', (tester) async {
    await pumpAt(tester, const Size(390, 844));

    for (final title in [
      '主题',
      '语言',
      '外观',
      '通知',
      '权限',
      '备份与恢复',
      '许可证',
      '关于',
    ]) {
      final row = rowOf(title);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(contentBoxOf(row)).height,
        SettingsMetrics.rowHeight,
        reason: '「$title」这一行的内容高度不是 56',
      );
    }
  });

  testWidgets('图标 22、图标到标题 12、左内边距 16、卡片间距 10',
      (tester) async {
    await pumpAt(tester, const Size(390, 844));

    final row = rowOf('主题');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    final group =
        find.ancestor(of: row, matching: find.byType(SettingsGroup)).first;
    final groupRect = tester.getRect(group);

    final icon = find.descendant(of: row, matching: find.byType(AppIcon)).first;
    expect(tester.getSize(icon), const Size(22, 22));

    final iconRect = tester.getRect(icon);
    expect(iconRect.left - groupRect.left, closeTo(16, 0.01),
        reason: '图标距卡片左边缘应该是 16');

    final titleRect = tester
        .getRect(find.descendant(of: row, matching: find.text('主题')));
    expect(titleRect.left - iconRect.right, closeTo(12, 0.01),
        reason: '图标和标题之间应该是 12');

    // 卡片之间统一 10：每张卡片自己的下边距就是这个数。
    for (final group in tester.widgetList<SettingsGroup>(
      find.byType(SettingsGroup),
    )) {
      expect(group.margin.bottom, SettingsMetrics.cardGap);
    }
  });

  testWidgets('右箭头 18×18，折叠箭头 13×13，都距卡片右边缘 16',
      (tester) async {
    await pumpAt(tester, const Size(390, 844));

    // 「权限」是跳转行：右边是右箭头——入口，要看得见，所以 18。
    final navRow = rowOf('权限');
    await tester.ensureVisible(navRow);
    await tester.pumpAndSettle();
    final navGroup =
        find.ancestor(of: navRow, matching: find.byType(SettingsGroup)).first;
    final navChevron = find
        .descendant(
            of: navRow, matching: find.byIcon(Icons.arrow_forward_ios_rounded))
        .first;
    expect(tester.getSize(navChevron), const Size(18, 18));
    expect(
      tester.getRect(navGroup).right - tester.getRect(navChevron).right,
      closeTo(16, 0.01),
    );

    // 「通知」是展开行：右边是下箭头——只是提示，别抢戏，所以 13。
    final row = rowOf('通知');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    final group =
        find.ancestor(of: row, matching: find.byType(SettingsGroup)).first;
    final fold = find
        .descendant(of: row, matching: find.byIcon(Icons.expand_more_rounded))
        .first;
    expect(tester.getSize(fold), const Size(13, 13));
    expect(
      tester.getRect(group).right - tester.getRect(fold).right,
      closeTo(16, 0.01),
      reason: '箭头距卡片右边缘应该是 16',
    );
  });

  testWidgets('展开内容与图标左边缘对齐（不是比标题更靠左/更靠右）',
      (tester) async {
    await pumpAt(tester, const Size(390, 844));

    final row = rowOf('语言');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('语言'));
    await tester.pumpAndSettle();

    final icon = find.descendant(of: row, matching: find.byType(AppIcon)).first;
    final iconRect = tester.getRect(icon);

    // 「繁體中文」只在展开后的选项里出现（摘要显示的是当前语言「简体中文」）。
    final option = find.text('繁體中文');
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(option).left,
      closeTo(iconRect.left, 0.01),
      reason: '展开内容要和图标左边缘对齐（16），不要比标题更靠左',
    );
  });

  testWidgets('三种宽度都不溢出：手机 / 平板单栏 / 平板三栏', (tester) async {
    const sizes = <String, Size>{
      '手机 390×844': Size(390, 844),
      '平板单栏 800×1100': Size(800, 1100),
      '平板三栏 1280×800': Size(1280, 800),
    };
    addTearDown(tester.view.reset);

    for (final entry in sizes.entries) {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: buildSettings())),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: '${entry.key} 渲染溢出了');

      // 正文限宽 760 并居中：平板不会把一行拉到整个屏幕宽。
      final group = find.byType(SettingsGroup).first;
      expect(tester.getRect(group).width, lessThanOrEqualTo(760.0),
          reason: '${entry.key} 卡片宽度超过了 760');

      final row = rowOf('主题');
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(tester.getSize(row).height, SettingsMetrics.rowHeight,
          reason: '${entry.key} 行高不是 56');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('不再有分组标题，卡片之间只留统一 10px', (tester) async {
    await pumpAt(tester, const Size(390, 844));

    // 用户要求去掉「数据与同步 / 外观与语言 / 提醒与权限 / 备份与账户 / 其它」
    // 这些分类标题：卡片自己已经能分块，标题只增加了视觉噪音和上下留白。
    for (final label in [
      '数据与同步',
      '外观与语言',
      '提醒与权限',
      '备份与账户',
      '其它',
    ]) {
      expect(find.text(label), findsNothing, reason: '分组标题「$label」还在');
    }

    // 每张卡片的下边距就是卡片之间的距离，统一 10，不再用大留白分组。
    for (final group in tester.widgetList<SettingsGroup>(
      find.byType(SettingsGroup),
    )) {
      expect(group.margin.bottom, 10);
    }
  });
}

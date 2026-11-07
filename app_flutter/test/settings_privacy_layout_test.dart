/// 三处纯视觉调整的回归测试：
///  1. 「关于」里不再有「任务保存在这台设备本地…」，它挪到了隐私页第一段；
///  2. 「重新观看引导」和设置页其它行同规格（56 高 / 22 图标 / 16 内边距 / 12 间距）；
///  3. 「发现新版本」三个按钮纵向排列、统一 48 高、间距 10。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/app_update.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/ui/settings_metrics.dart';
import 'package:remindsync/ui/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appLocale.value = AppLocale.zhHans;
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  SettingsScreen buildScreen({
    VoidCallback? onReplayGuide,
    Future<UpdateCheckResult> Function()? onCheckUpdate,
  }) {
    return SettingsScreen(
      onOpenData: () {},
      taskCount: 3,
      openCount: 2,
      overdueCount: 1,
      notificationsAllowed: true,
      exactAlarmAllowed: true,
      onReplayGuide: onReplayGuide,
      onCheckUpdate: onCheckUpdate,
    );
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('关于页不再有本地存放说明，隐私页第一段就是它', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(home: buildScreen()));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('关于'));

    // 「本地」这类数据存放描述不再出现在「关于」里。
    expect(find.textContaining('任务保存在这台设备本地'), findsNothing);
    expect(find.textContaining('本地'), findsNothing);

    // 隐私页还在「关于」里，点进去第一段就是这句。
    await tapVisible(tester, find.text('隐私说明'));

    expect(find.textContaining('任务保存在这台设备本地'), findsOneWidget);
    final lead = tester.widget<Text>(
      find.text(
        '任务保存在这台设备本地，同步时用自己的网盘账号传一份加密文件；'
        '没有服务器替你保管任何东西。',
      ),
    );
    expect(lead.style?.fontSize, 14);
    // 正文（完整隐私说明）在它下面：第一段结束之后才是文档。
    expect(find.textContaining('RemindSync 隐私说明'), findsOneWidget);
  });

  testWidgets('重新观看引导行：56 高、22 图标、左内边距 16、图标文字间距 12',
      (tester) async {
    usePhoneViewport(tester);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(home: buildScreen(onReplayGuide: () => taps++)),
    );
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('关于'));
    final label = find.text('重新观看引导');
    await tester.ensureVisible(label);
    await tester.pumpAndSettle();

    // 这一行的「内容盒」：固定 56 高的 SizedBox。
    final row = find
        .ancestor(
          of: label,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is SizedBox && widget.height == SettingsMetrics.rowHeight,
          ),
        )
        .first;
    expect(tester.getSize(row).height, SettingsMetrics.rowHeight);

    final group =
        find.ancestor(of: row, matching: find.byType(SettingsGroup)).first;
    final icon = find.descendant(of: row, matching: find.byType(AppIcon)).first;
    expect(tester.getSize(icon), const Size(22, 22));
    expect(
      tester.getRect(icon).left - tester.getRect(group).left,
      closeTo(SettingsMetrics.rowPadding, 0.01),
      reason: '图标左边缘应和卡片左边缘相距 16',
    );
    expect(
      tester.getRect(label).left - tester.getRect(icon).right,
      closeTo(SettingsMetrics.iconGap, 0.01),
      reason: '图标和标题之间应是 12',
    );
    expect(
      find.descendant(
          of: row, matching: find.byIcon(Icons.arrow_forward_ios_rounded)),
      findsOneWidget,
      reason: '右侧要有统一的 16×16 箭头',
    );

    // 点击行为不变：重放聚光灯引导。
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('发现新版本：三个按钮纵向排列、统一 48 高、间距 10', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        onCheckUpdate: () async => const UpdateCheckResult.updateAvailable(
          currentVersion: '1.85.14',
          latestVersion: '1.85.15',
          downloadUrl:
              'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.85.15',
          apkUrl:
              'https://gitee.com/warisablimit/RemindSync/releases/download/v1.85.15/RemindSync-1.85.15.apk',
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('关于'));
    await tapVisible(tester, find.text('检查更新'));

    // 标题 / 正文 / 次要信息三档字号。
    final title = tester.widget<Text>(find.text('发现新版本'));
    expect(title.style?.fontSize, 17);
    expect(title.style?.fontWeight, FontWeight.w600);
    expect(
      tester.widget<Text>(find.text('当前 1.85.14 → 最新 1.85.15')).style?.fontSize,
      14,
    );
    expect(
      tester
          .widget<Text>(find.text('下载完成后会打开系统安装界面。'))
          .style
          ?.fontSize,
      12,
    );

    final primary = find.widgetWithText(FilledButton, '立即更新');
    final secondary = find.widgetWithText(OutlinedButton, '打开下载页');
    final later = find.widgetWithText(TextButton, '稍后');

    for (final button in [primary, secondary, later]) {
      expect(
        tester.getSize(button).height,
        48,
        reason: '三个按钮必须统一 48 高',
      );
    }

    final primaryRect = tester.getRect(primary);
    final secondaryRect = tester.getRect(secondary);
    final laterRect = tester.getRect(later);

    // 纵向排列：左边缘对齐，从上到下依次是 立即更新 → 打开下载页 → 稍后。
    expect(secondaryRect.left, closeTo(primaryRect.left, 0.01));
    expect(laterRect.left, closeTo(primaryRect.left, 0.01));
    expect(primaryRect.bottom, lessThan(secondaryRect.top));
    expect(secondaryRect.bottom, lessThan(laterRect.top));
    expect(secondaryRect.top - primaryRect.bottom, closeTo(10, 0.01));
    expect(laterRect.top - secondaryRect.bottom, closeTo(10, 0.01));

    // 内边距 20：按钮左边缘距弹窗左边缘 20。
    final panel = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Material),
        )
        .first;
    expect(
      primaryRect.left - tester.getRect(panel).left,
      closeTo(20, 0.01),
      reason: '弹窗内边距应为 20',
    );
  });

  testWidgets('下载进度框沿用同一套：标题 17、按钮 48 高、内边距 20', (tester) async {
    usePhoneViewport(tester);
    final progress = ValueNotifier<int>(43);
    addTearDown(progress.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: UpdateProgressDialog(progress: progress, onCancel: () {}),
      ),
    ));
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(find.text('正在下载 43%'));
    expect(title.style?.fontSize, 17);
    expect(title.style?.fontWeight, FontWeight.w600);

    final cancel = find.widgetWithText(TextButton, '取消');
    expect(tester.getSize(cancel).height, 48);

    final panel = find
        .descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Material),
        )
        .first;
    expect(
      tester.getRect(cancel).left - tester.getRect(panel).left,
      closeTo(20, 0.01),
    );
  });
}

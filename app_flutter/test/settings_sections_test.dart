import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/settings_screen.dart';

void main() {
  // 偏好要存到本地，测试里给它一块空地，不然 await 会一直等通道回话。
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  void usePhoneViewport(WidgetTester tester) {
    // 够高：外观页现在分三大区、七个子项（底栏 / 背景 / 界面 / 颜色 / 强提醒 /
    // 锁屏待办 / 日历），整页比一屏长，下面几项也要能一次找得到。
    tester.view.physicalSize = const Size(1200, 7200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  SettingsScreen buildScreen({
    Future<void> Function()? onClearTasks,
    String? lastCheckLabel,
    VoidCallback? onOpenPermissions,
  }) {
    return SettingsScreen(
      onOpenData: () {},
      taskCount: 3,
      openCount: 2,
      overdueCount: 1,
      notificationsAllowed: true,
      exactAlarmAllowed: true,
      onClearTasks: onClearTasks,
      lastCheckLabel: lastCheckLabel,
      onOpenPermissions: onOpenPermissions,
    );
  }

  /// 设置页很长，元素常常在屏幕之外：点之前先把它滚进来。
  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('the settings page carries the desktop sections', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(home: buildScreen()));
    await tester.pumpAndSettle();

    // 卡片本身只剩这些；「安全 / 设备名称 / 危险操作」已经并进「关于」。
    // 「同步自检」整张卡片已经移除：同步那块只留 保存 / 立即同步 两个按钮。
    for (final title in ['外观', '备份与恢复', '关于']) {
      expect(find.text(title), findsOneWidget, reason: '缺少「$title」这一节');
    }

    // 「关于」现在是一整页：点进去之后，设备名称 / 危险操作在里面；
    // 「安全」讲的是同步密钥，跟着搬到「同步」页去了。
    await tapVisible(tester, find.text('关于'));
    for (final title in ['设备名称', '危险操作']) {
      expect(find.text(title), findsOneWidget, reason: '「关于」页里缺少「$title」');
    }
    expect(find.text('安全'), findsNothing,
        reason: '「安全」应该只在「同步」页里，不该还在关于页');
  });

  testWidgets('the appearance card turns the motion off', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(home: buildScreen()));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('外观'));

    expect(find.text('动画效果'), findsOneWidget);
    expect(find.text('每周从哪天开始'), findsOneWidget);
    expect(find.text('信息密度'), findsOneWidget);

    // 关掉动画：全局标记跟着变，粒子就不会再放了。
    // 外观里有三个开关，第一个是「动画效果」。
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(AppPrefs.motionEnabled, isFalse);

    // 复原，免得影响别的测试。
    await AppPrefs.setMotionEnabled(true);
  });

  testWidgets('the device name can be renamed', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(home: buildScreen()));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('关于'));
    expect(find.text('这台设备的名字'), findsOneWidget);
    expect(find.text('保存设备名'), findsOneWidget);
  });

  testWidgets('the dangerous action asks before it clears the tasks',
      (tester) async {
    usePhoneViewport(tester);
    var cleared = false;
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(onClearTasks: () async => cleared = true),
    ));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('关于'));
    // 「危险操作」现在是折叠的：先点开这一行。
    await tapVisible(tester, find.text('危险操作'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('清空本机任务'));

    // 先问一句，不问不动手。
    expect(find.text('清空本机任务？'), findsOneWidget);
    expect(cleared, isFalse);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(cleared, isFalse);
  });

  testWidgets('同步卡片里没有「及时同步」开关：节奏固定，改成显示上次检查',
      (tester) async {
    usePhoneViewport(tester);
    // 同步卡片只在有授权时出现。
    LicenseStore.instance
        .debugSetAccess(entitlement: Entitlement.trial, loaded: true);
    addTearDown(LicenseStore.instance.debugClearAccess);

    await tester.pumpWidget(MaterialApp(
      home: buildScreen(
        lastCheckLabel: '上次检查：3 分钟前（无变化）',
      ),
    ));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('同步').first);

    // 局域网同步已经整体移除：界面上不能留下任何一处入口或字样。
    expect(find.text('优先局域网'), findsNothing);
    expect(find.text('配对局域网设备…'), findsNothing);
    expect(find.textContaining('局域网'), findsNothing);
    expect(find.textContaining('配对'), findsNothing);

    // 开关没了：用户再也没有办法把「8 分钟检查」关掉。
    expect(find.textContaining('及时同步'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);

    // 取而代之的是固定节奏 + 上一次真的检查过没有（诊断信息）。
    expect(
      find.text('每 8 分钟自动检查一次网盘索引（前台、后台和锁屏都查，关不掉）'),
      findsOneWidget,
    );
    expect(find.text('上次检查：3 分钟前（无变化）'), findsOneWidget);
  });

  testWidgets('从没检查过时显示「尚未检查」', (tester) async {
    usePhoneViewport(tester);
    LicenseStore.instance
        .debugSetAccess(entitlement: Entitlement.trial, loaded: true);
    addTearDown(LicenseStore.instance.debugClearAccess);

    await tester.pumpWidget(MaterialApp(home: buildScreen()));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('同步').first);

    expect(find.text('上次检查：尚未检查'), findsOneWidget);
  });

  testWidgets('「权限」入口在「关于」上面，点一下能进去', (tester) async {
    usePhoneViewport(tester);
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
      home: buildScreen(onOpenPermissions: () => opened += 1),
    ));
    await tester.pumpAndSettle();

    expect(find.text('权限'), findsOneWidget);
    // 两行都在首屏（卡片默认都是收起的）：权限在关于上面。
    expect(
      tester.getTopLeft(find.text('权限')).dy,
      lessThan(tester.getTopLeft(find.text('关于')).dy),
      reason: '权限页要放在「关于」上面',
    );

    await tapVisible(tester, find.text('权限'));
    expect(opened, 1);
  });

  testWidgets('locale switches the settings copy to English', (tester) async {
    usePhoneViewport(tester);
    appLocale.value = AppLocale.en;
    addTearDown(() => appLocale.value = AppLocale.zhHans);

    await tester.pumpWidget(MaterialApp(home: buildScreen()));
    await tester.pumpAndSettle();

    // 标题「设置」和卡片「关于」都走了词条表。
    expect(find.text('Settings'), findsWidgets);
    // 卡片标题也来自词条表：'关于' 在英文下是 About。
    expect(find.text('About'), findsWidgets);
  });
}

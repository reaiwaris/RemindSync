/// 设置 → 权限：点了一定能进去；通道挂了页面也还能画。
///
/// 这一组守的是用户报过的两个现象：「点了没反应」和「直接崩」。
///
///  * 「没反应」：以前那一行的 `onTap` 只调 `widget.onOpenPermissions?.call()`，
///    回调没接上时整行是个死按钮。现在 [SettingsScreen] 自己就能 push
///    [PermissionScreen]，不需要外部接线——这里故意**不传回调**来验证。
///  * 「崩」：权限状态是问原生要的，原生通道可能不存在（桌面 / 测试）、
///    也可能抛异常（个别 ROM 的系统 API）。失败时必须画「无法读取」，
///    而不是把未捕获异常扔出去。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/permission_bridge.dart';
import 'package:remindsync/ui/permission_screen.dart';
import 'package:remindsync/ui/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, null);
  });

  void useTallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  SettingsScreen buildSettings({VoidCallback? onOpenPermissions}) {
    return SettingsScreen(
      onOpenData: () {},
      taskCount: 3,
      openCount: 2,
      overdueCount: 1,
      notificationsAllowed: true,
      exactAlarmAllowed: true,
      onOpenPermissions: onOpenPermissions,
    );
  }

  testWidgets('不接任何回调，点「权限」也能 push 出 PermissionScreen', (tester) async {
    useTallViewport(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      if (call.method == 'statuses') {
        return <String, bool?>{for (final key in PermissionBridge.all) key: true};
      }
      return true;
    });

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: buildSettings())));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('权限'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('权限'));
    await tester.pumpAndSettle();

    expect(find.byType(PermissionScreen), findsOneWidget,
        reason: '这一行必须自己把权限页推出来，不能依赖外部回调');
    expect(find.text('这些权限全部放开，后台同步与提醒才最稳。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('外层给了回调时走外层：进去后还能做别的事', (tester) async {
    useTallViewport(tester);
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: buildSettings(onOpenPermissions: () => opened += 1),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('权限'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('权限'));
    await tester.pumpAndSettle();

    expect(opened, 1);
  });

  testWidgets('原生通道抛异常：页面照常渲染，十一项都写「无法读取」', (tester) async {
    useTallViewport(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      throw PlatformException(code: 'permissions_unavailable', message: 'boom');
    });

    await tester.pumpWidget(const MaterialApp(home: PermissionScreen()));
    await tester.pumpAndSettle();

    // 页面本身还在：标题、十一行权限、识别来源都在。
    expect(find.text('权限'), findsOneWidget);
    expect(find.text('通知'), findsOneWidget);
    expect(find.text('无障碍服务'), findsOneWidget);
    expect(find.text('识别来源'), findsOneWidget);

    // 状态不猜：十一行全写「无法读取」，不许写「未开启 / 需手动确认」。
    expect(find.text('无法读取'), findsNWidgets(11));
    expect(find.text('未开启'), findsNothing);
    expect(find.text('需手动确认'), findsNothing);

    // 顶部有解释和重试入口。
    expect(find.text('无法读取系统权限状态'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    // 没有任何未捕获异常。
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有原生侧（MissingPlugin）：同样画「无法读取」，不崩', (tester) async {
    useTallViewport(tester);
    // 原生侧不存在时，通道调用会抛 MissingPluginException。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      throw MissingPluginException('no native handler');
    });
    await tester.pumpWidget(const MaterialApp(home: PermissionScreen()));
    await tester.pumpAndSettle();

    expect(find.text('无法读取'), findsNWidgets(11));
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点十一行里的任意一行都不会把页面打崩', (tester) async {
    useTallViewport(tester);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      if (call.method == 'statuses') {
        return <String, bool?>{for (final key in PermissionBridge.all) key: true};
      }
      // 连 open 都失败：界面只该给一句 toast。
      throw PlatformException(code: 'cannot_open');
    });

    await tester.pumpWidget(const MaterialApp(home: PermissionScreen()));
    await tester.pumpAndSettle();

    for (final name in ['通知', '精确闹钟', '自启动（部分国产 ROM）']) {
      await tester.tap(find.text(name));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: '点「$name」不该抛异常');
    }
  });
}

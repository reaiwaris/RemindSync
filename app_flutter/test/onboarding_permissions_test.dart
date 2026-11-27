/// 引导页最后一页的「权限配置」面板。
///
/// 面板是这个面板存在的全部理由：用户第一次打开应用时，在这里就能看见
/// 「哪几项还没开、开了有什么用、点一下跳到哪」，而不是错过引导之后再也没人
/// 提醒他。被测的是三件事：
///
///  1. **除无障碍以外的权限全部列出**（无障碍跟「提醒更准」无关，只管复制识别）；
///  2. 每一行的状态是实时问系统的，不是写死的；
///  3. 点一行真的跳系统设置；没有统一系统页面的两项给一句「在哪儿点」。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/permission_bridge.dart';
import 'package:remindsync/ui/onboarding_permissions.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late Map<String, bool?> statuses;

  setUp(() {
    calls = <MethodCall>[];
    statuses = <String, bool?>{
      PermissionBridge.notifications: true,
      PermissionBridge.exactAlarm: false,
      PermissionBridge.fullScreen: true,
      PermissionBridge.lockScreen: false,
      PermissionBridge.overlay: false,
      // 后台弹出界面：各家 ROM 私有，查不到。
      PermissionBridge.backgroundPopup: null,
      PermissionBridge.battery: true,
      PermissionBridge.backgroundUnrestricted: true,
      PermissionBridge.backgroundLock: null,
      PermissionBridge.accessibility: false,
      PermissionBridge.autostart: null,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      calls.add(call);
      if (call.method == 'statuses') return statuses;
      if (call.method == 'open') {
        return call.arguments != PermissionBridge.autostart &&
            call.arguments != PermissionBridge.backgroundLock;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, null);
  });

  Future<void> pumpPanel(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 3, 1800 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: OnboardingPermissionsPanel())),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('除无障碍以外的权限全部列出', (tester) async {
    await pumpPanel(tester);

    const expected = [
      '通知',
      '精确闹钟',
      '发送全屏通知',
      '锁屏显示',
      '悬浮窗',
      '后台弹出界面',
      '忽略电池优化',
      '完全后台行为',
      '后台锁定',
      '自启动（部分国产 ROM）',
    ];
    for (final name in expected) {
      expect(find.text(name), findsOneWidget, reason: '面板里没有「$name」这一行');
    }

    // 无障碍不在这一页：它只用来识别复制的内容，和提醒准不准无关。
    expect(find.text('无障碍服务'), findsNothing);
    // 两条通知分类也不在这一页：那是改铃声的入口，不是「不开就提醒不准」的开关。
    expect(find.text('任务提醒'), findsNothing);
    expect(find.text('强提醒'), findsNothing);
    expect(
      find.text('无障碍服务和通知分类不在这里：它们管的是「识别」和「铃声」，不影响提醒准不准。'),
      findsOneWidget,
    );
  });

  testWidgets('顶部汇总写清「开了几项、还差几项」', (tester) async {
    await pumpPanel(tester);

    // 十项里开了四项（通知 / 全屏通知 / 电池优化 / 完全后台行为）。
    expect(find.text('已放开 4 / 10 项'), findsOneWidget);
    expect(
      find.text('还有 6 项没开。点一下就能跳到系统设置里放开，提醒会更准。'),
      findsOneWidget,
    );
  });

  testWidgets('每项都写清「开了有什么用」', (tester) async {
    await pumpPanel(tester);

    expect(find.text('提醒才能在到点时弹出'), findsOneWidget);
    expect(find.text('提醒才能准点（Android 12+）'), findsOneWidget);
    expect(
      find.text('允许全屏提醒：锁屏上才能全屏弹出强提醒（Android 14+）'),
      findsOneWidget,
    );
    expect(
      find.text('锁屏上能看见提醒内容（系统里叫「锁屏通知」）'),
      findsOneWidget,
    );
    expect(find.text('应用能盖在别的应用上面（系统里叫「显示在其他应用上层」）'), findsOneWidget);
    expect(
      find.text('应用切到后台时还能不能弹窗；小米 / OPPO 等 ROM 在「应用权限管理」里单独一档，和「悬浮窗」不是一回事'),
      findsOneWidget,
    );
  });

  testWidgets('状态是实时问出来的：开了 / 没开 / 查不到三种都分得清',
      (tester) async {
    await pumpPanel(tester);

    expect(find.text('已开启'), findsNWidgets(4));
    expect(find.text('未开启'), findsNWidgets(3));
    // 查不到的三项：后台弹出界面、后台锁定、自启动。
    expect(find.text('需手动确认'), findsNWidgets(3));
  });

  testWidgets('点一行：跳系统设置由原生做，Dart 只发 open(key)', (tester) async {
    await pumpPanel(tester);

    await tester.tap(find.text('锁屏显示'));
    await tester.pumpAndSettle();

    final openCalls = calls.where((call) => call.method == 'open').toList();
    expect(openCalls, hasLength(1));
    expect(openCalls.single.arguments, PermissionBridge.lockScreen);
    // 这行会弹一句「在哪儿点」的提示；把它自己的定时器跑完，别留在测试里。
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('没有统一系统页面的两项：给一句「在哪儿点」', (tester) async {
    await pumpPanel(tester);

    await tester.tap(find.text('自启动（部分国产 ROM）'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('在「系统设置 → 应用 → 自启动」里打开'), findsOneWidget);
    // toast 自己会消失：把它的定时器跑完，别留在测试里。
    await tester.pump(const Duration(seconds: 3));

    await tester.tap(find.text('后台锁定'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('在任务列表里下拉这张卡片，点「锁定」'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('从系统设置回来：状态重新问一次，刚开的立刻变成「已开启」',
      (tester) async {
    await pumpPanel(tester);
    expect(find.text('未开启'), findsNWidgets(3));

    // 用户在系统里把「精确闹钟」打开了。
    statuses = <String, bool?>{
      ...statuses,
      PermissionBridge.exactAlarm: true,
    };

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('已开启'), findsNWidgets(5));
    expect(find.text('未开启'), findsNWidgets(2));
    // 汇总也跟着变。
    expect(find.text('已放开 5 / 10 项'), findsOneWidget);
  });

  testWidgets('读不到状态时说「读不到」，不猜哪几项开了', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      calls.add(call);
      if (call.method == 'statuses') {
        throw PlatformException(code: 'boom');
      }
      return null;
    });

    await pumpPanel(tester);

    expect(find.text('没能读取系统权限状态'), findsOneWidget);
    expect(
      find.text('不影响任务的增删改；稍后在「设置 → 权限」里再核对一次。'),
      findsOneWidget,
    );
    // 不能把「不知道」画成「未开启」。
    expect(find.text('未开启'), findsNothing);
  });
}

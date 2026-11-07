/// 「权限」页：六项状态都问系统，每项都能跳到对应的系统设置页。
///
/// 状态和跳转都在原生侧，所以这里用 mock 的 MethodChannel 顶替 Kotlin：
/// 断言的是 Dart 侧真的调了 `statuses` / `open(key)`，以及六个 key 与界面
/// 上的六行一一对应。原生那段（`AppPermissions.kt`）由编译保证能跑起来。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/permission_bridge.dart';
import 'package:remindsync/ui/permission_screen.dart';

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
      PermissionBridge.overlay: false,
      PermissionBridge.battery: true,
      // 自启动查不到：原生返回 null，界面写「需手动确认」。
      PermissionBridge.autostart: null,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      calls.add(call);
      if (call.method == 'statuses') return statuses;
      if (call.method == 'open') {
        // 自启动没有统一的系统页面：原生返回 false，由 Dart 给提示。
        return call.arguments != PermissionBridge.autostart;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, null);
  });

  /// 六行 + 标题放在一屏里，省得每行都滚一次。
  void useTallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpPage(WidgetTester tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: PermissionScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('六项权限：名称、状态、灰色说明、右箭头齐全', (tester) async {
    await pumpPage(tester);

    const names = [
      '通知权限',
      '精确闹钟',
      '全屏通知',
      '悬浮窗',
      '忽略电池优化',
      '自启动（部分国产 ROM）',
    ];
    const descriptions = [
      '提醒才能在到点时弹出',
      '提醒才能准点（Android 12+）',
      '锁屏上才能全屏弹出强提醒（Android 14+）',
      '应用切到后台时仍能弹出提醒',
      '系统才不会把后台同步冻结',
      '在系统设置 → 应用 → 自启动里打开；开机后能自动运行',
    ];
    for (final name in names) {
      expect(find.text(name), findsOneWidget, reason: '缺少「$name」这一行');
    }
    for (final description in descriptions) {
      expect(find.text(description), findsOneWidget,
          reason: '「$description」这一行灰字没有写出来');
    }

    // 状态是实时问出来的：3 项开、2 项没开、1 项查不到。
    expect(find.text('已开启'), findsNWidgets(3));
    expect(find.text('未开启'), findsNWidgets(2));
    expect(find.text('需手动确认'), findsOneWidget);

    // 每行右侧一个箭头。
    expect(find.byIcon(Icons.arrow_forward_ios_rounded), findsNWidgets(6));
  });

  testWidgets('状态来自原生：问的是 statuses，不是自己猜', (tester) async {
    await pumpPage(tester);
    expect(
      calls.where((call) => call.method == 'statuses'),
      isNotEmpty,
      reason: '打开页面就要问一次系统',
    );

    // 原生说变就变：重开一次页面再问，界面跟着变。
    statuses = <String, bool?>{
      for (final key in PermissionBridge.all) key: true,
      // 自启动永远查不到（各 ROM 没有统一接口）。
      PermissionBridge.autostart: null,
    };
    await tester.pumpWidget(
      MaterialApp(home: PermissionScreen(key: UniqueKey())),
    );
    await tester.pumpAndSettle();
    expect(find.text('已开启'), findsNWidgets(5),
        reason: '自启动查不到，永远是「需手动确认」');
    expect(find.text('需手动确认'), findsOneWidget);
  });

  testWidgets('点一行：Dart 只发 open(key)，跳转由原生做', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('通知权限'));
    await tester.pumpAndSettle();
    final openCalls = calls.where((call) => call.method == 'open').toList();
    expect(openCalls, hasLength(1));
    expect(openCalls.single.arguments, PermissionBridge.notifications);

    await tester.tap(find.text('忽略电池优化'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'open').map((call) => call.arguments),
      contains(PermissionBridge.battery),
    );
  });

  testWidgets('跳不过去要有 toast 兜底；自启动给一句手动开启的提示', (tester) async {
    await pumpPage(tester);

    // 自启动：原生没有统一页面（返回 false），界面直接把话说明白。
    await tester.tap(find.text('自启动（部分国产 ROM）'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('在「系统设置 → 应用 → 自启动」里打开'), findsOneWidget);
    expect(
      calls.where((call) => call.method == 'open').single.arguments,
      PermissionBridge.autostart,
    );
  });

  test('六个 key 与原生侧逐字对应', () {
    expect(PermissionBridge.all, const <String>[
      'notifications',
      'exactAlarm',
      'fullScreenIntent',
      'overlay',
      'battery',
      'autostart',
    ]);
    expect(PermissionBridge.channel.name, 'app.remindsync/permissions');
  });
}

/// 「权限」页：十三项状态都问系统，每项都能跳到对应的系统设置页。
///
/// 状态和跳转都在原生侧，所以这里用 mock 的 MethodChannel 顶替 Kotlin：
/// 断言的是 Dart 侧真的调了 `statuses` / `open(key)`，以及十三个 key 与界面
/// 上的十三行一一对应。原生那段（`AppPermissions.kt`）由编译保证能跑起来。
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
      PermissionBridge.lockScreen: false,
      PermissionBridge.overlay: false,
      // 后台弹出界面：各家 ROM 私有，没有公开接口能读。
      PermissionBridge.backgroundPopup: null,
      PermissionBridge.battery: true,
      // 完全后台行为：在白名单里 → 已开启。
      PermissionBridge.backgroundUnrestricted: true,
      // 后台锁定与自启动查不到：原生返回 null，界面写「需手动确认」。
      PermissionBridge.backgroundLock: null,
      PermissionBridge.accessibility: false,
      PermissionBridge.autostart: null,
      // 两条通知分类：任务提醒还开着，强提醒被用户在系统里整个关掉了。
      PermissionBridge.reminderChannel: true,
      PermissionBridge.strongChannel: false,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      calls.add(call);
      if (call.method == 'statuses') return statuses;
      if (call.method == 'open') {
        // 后台锁定 / 自启动没有统一的系统页面：原生返回 false，由 Dart 给提示。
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

  /// 十一行 + 标题放在一屏里，省得每行都滚一次。
  void useTallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 5200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpPage(WidgetTester tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: PermissionScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('十三项权限：名称、状态、灰色说明、右箭头齐全', (tester) async {
    await pumpPage(tester);

    const names = [
      '通知',
      '精确闹钟',
      '发送全屏通知',
      '锁屏显示',
      '任务提醒',
      '强提醒',
      '悬浮窗',
      '后台弹出界面',
      '忽略电池优化',
      '完全后台行为',
      '后台锁定',
      '无障碍服务',
      '自启动（部分国产 ROM）',
    ];
    for (final name in names) {
      expect(find.text(name), findsOneWidget, reason: '缺少「$name」这一行');
    }

    const descriptions = [
      '提醒才能在到点时弹出',
      '提醒才能准点（Android 12+）',
      '允许全屏提醒：锁屏上才能全屏弹出强提醒（Android 14+）',
      '锁屏上能看见提醒内容（系统里叫「锁屏通知」）',
      '任务到点的铃声、锁屏通知、重要度都在这一页里改',
      '全屏亮屏提醒的铃声、锁屏通知、重要度都在这一页里改',
      '应用能盖在别的应用上面（系统里叫「显示在其他应用上层」）',
      '应用切到后台时还能不能弹窗；小米 / OPPO 等 ROM 在「应用权限管理」里单独一档，和「悬浮窗」不是一回事',
      '系统才不会把后台同步冻结',
      '应用 → 电池 → 无限制；部分 ROM 才有这一档，查不到就手动确认',
      '在任务列表里下拉这张卡片，点「锁定」；各 ROM 手势不同，查不到',
      '用于读取你复制的文字，自动提取成任务；不会上传，不读取其它应用的输入框。',
      '在系统设置 → 应用 → 自启动里打开；开机后能自动运行',
    ];
    for (final description in descriptions) {
      expect(find.text(description), findsOneWidget,
          reason: '「$description」这一行灰字没有写出来');
    }

    // 状态是实时问出来的：5 项开、5 项没开、3 项查不到。
    expect(find.text('已开启'), findsNWidgets(5));
    expect(find.text('未开启'), findsNWidgets(5));
    expect(find.text('需手动确认'), findsNWidgets(3));

    // 每行右侧一个箭头。
    expect(find.byIcon(Icons.arrow_forward_ios_rounded), findsNWidgets(13));
  });

  testWidgets('按「提醒与响铃 / 后台运行 / 识别与辅助」分组', (tester) async {
    await pumpPage(tester);

    for (final title in ['提醒与响铃', '后台运行', '识别与辅助']) {
      expect(find.text(title), findsOneWidget, reason: '缺少分组「$title」');
    }
  });

  testWidgets('分组标题的上下间距和页面上其它元素一致', (tester) async {
    await pumpPage(tester);

    // 引言卡（上方的一块）→ 分组标题 → 第一行权限，这三段是紧挨着的。
    final intro = find
        .ancestor(
          of: find.text('这些权限全部放开，后台同步与提醒才最稳。'),
          matching: find.byType(Container),
        )
        .first;
    final title = find.text('提醒与响铃');
    final row = find
        .ancestor(
          of: find.text('通知'),
          matching: find.byType(Container),
        )
        .first;

    // 标题上面那一段，和下面那一段，是同一个数。
    final gapAbove = tester.getTopLeft(title).dy - tester.getBottomLeft(intro).dy;
    final gapBelow = tester.getTopLeft(row).dy - tester.getBottomLeft(title).dy;

    expect(gapAbove, closeTo(gapBelow, 0.01));
    expect(gapAbove, closeTo(12, 0.01));
  });

  testWidgets('页首一句总说明', (tester) async {
    await pumpPage(tester);
    expect(find.text('这些权限全部放开，后台同步与提醒才最稳。'), findsOneWidget);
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
      // 这三项永远查不到（没有系统接口）。
      PermissionBridge.backgroundPopup: null,
      PermissionBridge.backgroundLock: null,
      PermissionBridge.autostart: null,
    };
    await tester.pumpWidget(
      MaterialApp(home: PermissionScreen(key: UniqueKey())),
    );
    await tester.pumpAndSettle();
    expect(find.text('已开启'), findsNWidgets(10));
    expect(find.text('需手动确认'), findsNWidgets(3));
  });

  testWidgets('点一行：Dart 只发 open(key)，跳转由原生做', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('通知'));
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

  testWidgets('锁屏显示：跳到应用的通知设置页，并说清楚开关在哪儿', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('锁屏显示'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      calls.where((call) => call.method == 'open').map((call) => call.arguments),
      contains(PermissionBridge.lockScreen),
    );
    // 「锁屏通知」是应用级的一档，就在通知页上——用户点完这一行，得知道
    // 该在那一页的哪儿找。
    expect(find.text('在「通知」页里找到「锁屏通知」并打开'), findsOneWidget);
  });

  testWidgets('两条通知分类：各自跳到那一条的设置页', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('任务提醒'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'open').map((call) => call.arguments),
      contains(PermissionBridge.reminderChannel),
    );

    await tester.tap(find.text('强提醒'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'open').map((call) => call.arguments),
      contains(PermissionBridge.strongChannel),
    );
  });

  testWidgets('跳不过去要有 toast 兜底；查不到的两项给手动提示', (tester) async {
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

  testWidgets('后台锁定：没有系统页面，告诉用户那个手势在哪儿', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('后台锁定'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('在任务列表里下拉这张卡片，点「锁定」'), findsOneWidget);
  });

  testWidgets('后台弹出界面：告诉用户这一档在哪儿', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('后台弹出界面'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('在「应用权限管理」里找到「后台弹出界面」并打开'), findsOneWidget);
    expect(
      calls.where((call) => call.method == 'open').single.arguments,
      PermissionBridge.backgroundPopup,
    );
  });

  testWidgets('无障碍：先说明「读什么、不读什么」，再决定去开还是去关', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('无障碍服务'));
    await tester.pumpAndSettle();

    // 用途说明必须在：用户是从这句话决定要不要给无障碍权限的。
    expect(
      find.text('用于读取你复制的文字，自动提取成任务；不会上传，不读取其它应用的输入框。'),
      findsWidgets,
    );
    // 当前没开：给的是「开启后会怎样」和「去开启」。
    expect(find.text('开启后，在别的应用里复制文字就会自动识别。'), findsOneWidget);
    expect(find.text('去开启'), findsOneWidget);

    await tester.tap(find.text('去开启'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'open').single.arguments,
      PermissionBridge.accessibility,
    );
  });

  testWidgets('无障碍已开启时：说明「关闭后将无法自动识别复制内容」', (tester) async {
    statuses = <String, bool?>{
      for (final key in PermissionBridge.all) key: true,
      PermissionBridge.backgroundPopup: null,
      PermissionBridge.backgroundLock: null,
      PermissionBridge.autostart: null,
    };
    await pumpPage(tester);

    await tester.tap(find.text('无障碍服务'));
    await tester.pumpAndSettle();

    expect(find.text('关闭后将无法自动识别复制内容。'), findsOneWidget);
    expect(find.text('去关闭'), findsOneWidget);
  });

  test('十三个 key 与原生侧逐字对应', () {
    expect(PermissionBridge.all, const <String>[
      'notifications',
      'exactAlarm',
      'fullScreenIntent',
      'lockScreen',
      'reminderChannel',
      'strongChannel',
      'overlay',
      'backgroundPopup',
      'battery',
      'backgroundUnrestricted',
      'backgroundLock',
      'accessibility',
      'autostart',
    ]);
    expect(PermissionBridge.channel.name, 'app.remindsync/permissions');
  });
}

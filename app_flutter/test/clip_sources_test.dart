/// 「识别来源」：只剩两个开关，而且已经搬到「设置 → 权限」里。
///
/// 用户要求删掉「识别输入框」「识别屏幕」——连同文案、代码分支、原生侧的
/// `src_input` / `src_screen` 一起；后来又要求把「识别来源」从设置主页移到
/// 权限页、紧挨在「无障碍服务」下面（它和无障碍是同一件事）。这组测试把
/// 「删干净了」「只剩两个」「位置对了」都钉住。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/permission_bridge.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/quick_add_bridge.dart';
import 'package:remindsync/ui/permission_screen.dart';
import 'package:remindsync/ui/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> quickAddCalls;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppPrefs.clipboardQuickAdd = true;
    AppPrefs.clipSourceCopy = true;
    quickAddCalls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('app.remindsync/quickadd'),
      (call) async {
        quickAddCalls.add(call);
        return true;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, (call) async {
      if (call.method == 'statuses') {
        return <String, bool?>{
          for (final key in PermissionBridge.all) key: true,
        };
      }
      return true;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('app.remindsync/quickadd'),
      null,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(PermissionBridge.channel, null);
  });

  void usePhoneViewport(WidgetTester tester) {
    // 权限页后面又多了两行（任务提醒 / 强提醒），「识别来源」那两个开关被挤
    // 到更下面去了：视口给足高度，开关得在屏幕里才点得着。
    tester.view.physicalSize = const Size(1200, 6200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Future<void> openPermissionPage(WidgetTester tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(
      const MaterialApp(home: PermissionScreen()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('识别来源只有两个开关，而且在权限页', (tester) async {
    await openPermissionPage(tester);

    expect(find.text('识别来源'), findsOneWidget);
    expect(find.text('从粘贴板快速添加'), findsOneWidget);
    expect(find.text('根据用户复制来添加'), findsOneWidget);
    // 整页里正好两个开关（十一项权限都是点一行跳系统设置，不是开关）。
    expect(find.byType(Switch), findsNWidgets(2));

    // 删掉的两条不许再出现（连文案一起）。
    for (final gone in [
      '识别输入框',
      '识别输入框里打的字',
      '识别屏幕',
      '识别屏幕上的文字（容易误报，默认关）',
      '识别选中的文字（选中后自动识别）',
    ]) {
      expect(find.textContaining(gone), findsNothing, reason: '「$gone」应该已经删掉');
    }
  });

  testWidgets('识别来源紧跟在「无障碍服务」下面', (tester) async {
    await openPermissionPage(tester);

    final accessibility = tester.getRect(find.text('无障碍服务'));
    final clipSection = tester.getRect(find.text('识别来源'));
    expect(
      clipSection.top,
      greaterThan(accessibility.bottom),
      reason: '「识别来源」要排在「无障碍服务」下面',
    );
    // 权限按组排之后，无障碍落在最后一组（「识别与辅助」），
    // 「自启动」归到「后台运行」，排在它前面。
    expect(
      accessibility.top,
      greaterThan(tester.getRect(find.text('自启动（部分国产 ROM）')).bottom),
      reason: '无障碍是最后一组权限，识别来源就贴在它下面',
    );
  });

  testWidgets('「根据用户复制来添加」推给原生时只带 src_copy', (tester) async {
    await openPermissionPage(tester);

    // 第二个开关是「根据用户复制来添加」。
    await tester.tap(find.byType(Switch).at(1));
    await tester.pumpAndSettle();

    expect(AppPrefs.clipSourceCopy, isFalse);
    final setSources = quickAddCalls
        .where((call) => call.method == 'setSources')
        .toList();
    expect(setSources, isNotEmpty);
    final arguments = setSources.last.arguments as Map<Object?, Object?>;
    expect(arguments.keys, ['src_copy']);
    expect(arguments['src_copy'], isFalse);
  });

  testWidgets('「从粘贴板快速添加」只同步开关本身', (tester) async {
    await openPermissionPage(tester);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    expect(AppPrefs.clipboardQuickAdd, isFalse);
    expect(
      quickAddCalls.where((call) => call.method == 'setEnabled').last.arguments,
      isFalse,
    );
  });

  testWidgets('设置主页不再有「识别来源」这张卡', (tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsScreen(
          onOpenData: () {},
          taskCount: 0,
          openCount: 0,
          overdueCount: 0,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('识别来源'), findsNothing);
    expect(find.text('从粘贴板快速添加'), findsNothing);
    expect(find.text('根据用户复制来添加'), findsNothing);
  });

  test('桥接层只传一个参数', () async {
    await QuickAddBridge.setSources(copy: false);
    final call = quickAddCalls.single;
    expect(call.method, 'setSources');
    expect((call.arguments as Map).keys, ['src_copy']);
  });
}

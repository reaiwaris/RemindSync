/// 设置 → 识别来源：只剩两个开关，原生侧只剩 `src_copy`。
///
/// 用户要求删掉「识别输入框」「识别屏幕」——连同文案、代码分支、原生侧的
/// `src_input` / `src_screen` 一起。这组测试把「删干净了」和「只剩两个」都钉住。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/quick_add_bridge.dart';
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
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('app.remindsync/quickadd'),
      null,
    );
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  SettingsScreen buildScreen() => SettingsScreen(
        onOpenData: () {},
        taskCount: 0,
        openCount: 0,
        overdueCount: 0,
        notificationsAllowed: true,
        exactAlarmAllowed: true,
      );

  Future<void> openClipCard(WidgetTester tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: buildScreen())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('识别来源'));
    await tester.pumpAndSettle();
  }

  testWidgets('识别来源只有两个开关', (tester) async {
    await openClipCard(tester);

    expect(find.text('从粘贴板快速添加'), findsOneWidget);
    expect(find.text('根据用户复制来添加'), findsOneWidget);
    // 整张卡片里正好两个开关。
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

  testWidgets('「根据用户复制来添加」推给原生时只带 src_copy', (tester) async {
    await openClipCard(tester);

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
    await openClipCard(tester);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    expect(AppPrefs.clipboardQuickAdd, isFalse);
    expect(
      quickAddCalls.where((call) => call.method == 'setEnabled').last.arguments,
      isFalse,
    );
  });

  test('桥接层只传一个参数', () async {
    await QuickAddBridge.setSources(copy: false);
    final call = quickAddCalls.single;
    expect(call.method, 'setSources');
    expect((call.arguments as Map).keys, ['src_copy']);
  });
}

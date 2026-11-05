/// 同步密钥的界面：什么时候能「重新生成」、恢复码怎么显示和复制。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/sync/sync_settings.dart';
import 'package:remindsync/ui/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 试用中：同步 UI 可见，但不是「已激活」的文案。
    LicenseStore.instance.debugSetAccess(entitlement: Entitlement.trial);
  });

  tearDown(() {
    LicenseStore.instance.debugClearAccess();
  });

  const configured = SyncSettings(
    url: 'https://dav.example.com/dav',
    username: 'me',
    password: 'app-password',
    credential: 'apple banana cherry date elder fig grape honey iris juniper kiwi lemon',
  );

  void useTallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 9000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  const generated = <String>[
    'apple', 'banana', 'cherry', 'date', 'elder', 'fig',
    'grape', 'honey', 'iris', 'juniper', 'kiwi', 'lemon',
  ];

  Widget buildScreen({
    required bool hasVault,
    required bool unlocked,
    SyncSettings settings = configured,
  }) =>
      MaterialApp(
        home: SettingsScreen(
          onOpenData: () {},
          taskCount: 0,
          openCount: 0,
          overdueCount: 0,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
          initialSettings: settings,
          syncHasVault: hasVault,
          syncUnlocked: unlocked,
          onRegenerateSyncKey: () async => generated,
        ),
      );

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openSecurity(WidgetTester tester) async {
    await tapVisible(tester, find.text('关于'));
    await tapVisible(tester, find.text('安全'));
  }

  testWidgets('网盘上还没有 vault：不显示重新生成，改显示第一次使用的说明',
      (tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(buildScreen(hasVault: false, unlocked: false));
    await tester.pumpAndSettle();

    await openSecurity(tester);

    expect(find.text('重新生成 12 词'), findsNothing,
        reason: '空网盘上「重新生成」必然失败，不该给一个点了就报错的按钮');
    expect(find.textContaining('第一次使用不需要生成'), findsOneWidget);
    expect(find.textContaining('第一次同步时会自动创建'), findsOneWidget);
  });

  testWidgets('有 vault 且已解锁：才出现「重新生成 12 词」', (tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(buildScreen(hasVault: true, unlocked: true));
    await tester.pumpAndSettle();

    await openSecurity(tester);

    expect(find.text('重新生成 12 词'), findsOneWidget);
    expect(find.textContaining('第一次使用不需要生成'), findsNothing);
  });

  testWidgets('恢复码默认打码，点「显示」才展开，复制的是完整明文',
      (tester) async {
    useTallViewport(tester);

    await tester.pumpWidget(buildScreen(hasVault: true, unlocked: true));
    await tester.pumpAndSettle();

    // 同步卡片是恢复码输入框所在的位置。
    await tapVisible(tester, find.text('同步').first);

    final recoveryField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          (widget.decoration?.hintText ?? '').startsWith('同步密钥（另一台设备'),
    );
    expect(recoveryField, findsOneWidget);
    expect(tester.widget<TextField>(recoveryField).obscureText, isTrue,
        reason: '默认必须打码，不能把整串密钥直接晾在屏幕上');

    // 点「显示」才展开。
    await tapVisible(tester, find.byTooltip('显示'));
    expect(tester.widget<TextField>(recoveryField).obscureText, isFalse);

    // 复制按钮拿到的必须是完整明文，而不是界面上的圆点。
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tapVisible(tester, find.byTooltip('复制'));
    expect(copied, configured.credential);
  });

  testWidgets('生成成功后的弹窗：默认打码，显示后才展开，复制完整明文',
      (tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(buildScreen(hasVault: true, unlocked: true));
    await tester.pumpAndSettle();
    await openSecurity(tester);

    await tapVisible(tester, find.text('重新生成 12 词'));
    await tapVisible(tester, find.text('生成'));

    expect(find.text('新的同步密钥'), findsOneWidget);
    expect(find.textContaining('apple ·'), findsOneWidget,
        reason: '默认只露第一个词，其余打码');
    expect(find.textContaining('apple banana cherry'), findsNothing,
        reason: '弹窗默认不能显示完整明文');

    final dialog = find.byType(AlertDialog);
    await tapVisible(
        tester, find.descendant(of: dialog, matching: find.byTooltip('显示')));
    expect(find.textContaining('apple banana cherry'), findsOneWidget);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tapVisible(
        tester, find.descendant(of: dialog, matching: find.byTooltip('复制')));
    expect(copied, configured.credential,
        reason: '复制的必须是完整明文，不能是打码串');
  });
}

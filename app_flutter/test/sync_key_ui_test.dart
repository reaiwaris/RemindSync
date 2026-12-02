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

  /// 打开设置之后先点进「同步」页：网盘表单、密钥、安全现在都搬到那一页了。
  Future<void> pumpSync(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(screen);
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步'));
    await tester.pumpAndSettle();
    // 「网盘设置」现在是可折叠的（已配置默认收起），字段要点开才在树上。
    await tester.tap(find.text('网盘设置'));
    await tester.pumpAndSettle();
  }
  const generated = <String>[
    'apple', 'banana', 'cherry', 'date', 'elder', 'fig',
    'grape', 'honey', 'iris', 'juniper', 'kiwi', 'lemon',
  ];

  Widget buildScreen({
    required bool hasVault,
    required bool unlocked,
    SyncSettings settings = configured,
    Future<bool> Function(SyncSettings)? onProbeVault,
    Future<List<String>> Function(SyncSettings, String)? onCreateVault,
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
          onProbeVault: onProbeVault,
          onCreateVault: onCreateVault,
        ),
      );

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// 「安全」现在是同步页里可折叠的一块：默认收起，要点开才看到里面的内容。
  Future<void> openSecurity(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('安全'));
  }

  testWidgets('「安全」整块都能点：点说明文字也一样展开', (tester) async {
    useTallViewport(tester);
    await tester.pumpWidget(buildScreen(hasVault: true, unlocked: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步'));
    await tester.pumpAndSettle();

    // 收起时标题下面那行说明在；展开后它就收起来了。
    expect(find.text('生成 12 词、设置主口令'), findsOneWidget);
    await tapVisible(tester, find.text('生成 12 词、设置主口令'));
    expect(find.text('生成 12 词、设置主口令'), findsNothing,
        reason: '点说明文字也应该把整块展开');
  });

  testWidgets('网盘上还没有 vault：不显示生成 12 词，改显示第一次使用的说明',
      (tester) async {
    useTallViewport(tester);
    await pumpSync(tester, buildScreen(hasVault: false, unlocked: false));
    await tester.pumpAndSettle();

    await openSecurity(tester);

    expect(find.text('生成 12 词'), findsNothing,
        reason: '空网盘上「生成 12 词」必然失败，不该给一个点了就报错的按钮');
    expect(find.textContaining('网盘上还没有同步数据'), findsOneWidget);
    expect(find.textContaining('先在「网盘设置」里配好网盘'), findsOneWidget,
        reason: '第一份要在「网盘设置」里配好网盘并同步一次，这里要说清楚');
  });

  testWidgets('有 vault 且已解锁：才出现「生成 12 词」', (tester) async {
    useTallViewport(tester);
    await pumpSync(tester, buildScreen(hasVault: true, unlocked: true));
    await tester.pumpAndSettle();

    await openSecurity(tester);

    expect(find.text('生成 12 词'), findsOneWidget);
    expect(find.textContaining('网盘上还没有同步数据'), findsNothing);
  });

  testWidgets('恢复码默认打码，点「显示」才展开，复制的是完整明文',
      (tester) async {
    useTallViewport(tester);

    await pumpSync(tester, buildScreen(hasVault: true, unlocked: true));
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
    await pumpSync(tester, buildScreen(hasVault: true, unlocked: true));
    await tester.pumpAndSettle();
    await openSecurity(tester);

    await tapVisible(tester, find.text('生成 12 词'));
    await tapVisible(tester, find.text('生成'));

    expect(find.text('新的同步密钥'), findsOneWidget);

    // 弹窗打开时，背景那一页也在树上（同步页里也有恢复码），所以这两条断言
    // 都限定在弹窗内部——不然会把背景里的文字当成本弹窗的内容。
    final dialog = find.byType(AlertDialog);
    expect(find.descendant(of: dialog, matching: find.textContaining('apple ·')),
        findsOneWidget,
        reason: '默认只露第一个词，其余打码');
    expect(
        find.descendant(
            of: dialog, matching: find.textContaining('apple banana cherry')),
        findsNothing,
        reason: '弹窗默认不能显示完整明文');
    await tapVisible(
        tester, find.descendant(of: dialog, matching: find.byTooltip('显示')));
    expect(find.textContaining('apple banana cherry'), findsWidgets);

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

  testWidgets('探测到空网盘：显示「创建第一份」和「已经有别的设备」两块',
      (tester) async {
    useTallViewport(tester);
    await pumpSync(tester, buildScreen(
      hasVault: false,
      unlocked: false,
      onProbeVault: (settings) async => false,
    ));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('同步').first);
    // 探测是异步 + 700ms 防抖；展开卡片会立刻探一次，这里把时间推过去。
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('网盘里还没有同步数据'), findsOneWidget);
    expect(find.text('创建同步密钥'), findsOneWidget);
    expect(find.text('已经有别的设备在用了？'), findsOneWidget);
    expect(find.text('连接'), findsOneWidget);
    // 连接那一块仍然有填 12 词的输入框。
    expect(
      find.byWidgetPredicate((widget) =>
          widget is TextField &&
          (widget.decoration?.hintText ?? '').startsWith('同步密钥（另一台设备')),
      findsOneWidget,
    );
  });

  testWidgets('探测到已有 vault：保持原来的「填 12 词」样子，不出现创建块',
      (tester) async {
    useTallViewport(tester);
    await pumpSync(tester, buildScreen(
      hasVault: true,
      unlocked: true,
      onProbeVault: (settings) async => true,
    ));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('同步').first);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('网盘里还没有同步数据'), findsNothing);
    expect(find.text('创建同步密钥'), findsNothing);
    expect(
      find.byWidgetPredicate((widget) =>
          widget is TextField &&
          (widget.decoration?.hintText ?? '').startsWith('同步密钥（另一台设备')),
      findsOneWidget,
    );
  });

  testWidgets('创建成功：弹出 12 词，提示已上传，并把词回填到同步密钥框',
      (tester) async {
    useTallViewport(tester);
    String? createdWith;
    SyncSettings? createdSettings;
    await pumpSync(tester, buildScreen(
      hasVault: false,
      unlocked: false,
      onProbeVault: (settings) async => false,
      onCreateVault: (settings, passphrase) async {
        createdWith = passphrase;
        createdSettings = settings;
        return generated;
      },
    ));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('同步').first);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('创建同步密钥'));

    // 创建对话框：口令 + 再输一次。
    final dialog = find.byType(AlertDialog);
    final inputs =
        find.descendant(of: dialog, matching: find.byType(TextField));
    expect(inputs, findsNWidgets(2));
    await tester.enterText(inputs.at(0), 'passphrase-1');
    await tester.enterText(inputs.at(1), 'passphrase-1');
    await tapVisible(
        tester, find.descendant(of: dialog, matching: find.text('创建')));

    expect(createdWith, 'passphrase-1');
    // 传出去的是表单里现在这一份设置：用户可能还没点「保存」。
    expect(createdSettings?.url, configured.url);
    expect(createdSettings?.username, configured.username);
    expect(createdSettings?.password, configured.password);
    expect(find.text('同步密钥已创建'), findsOneWidget);
    expect(find.textContaining('已上传，另一台设备用这 12 个词即可加入。'),
        findsOneWidget);
    expect(find.textContaining('apple ·'), findsOneWidget,
        reason: '12 词默认打码');
    // 弹窗里不能有明文；后面那个同步密钥输入框已经回填了这 12 个词（打码显示），
    // 所以只检查弹窗自己。
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('apple banana cherry'),
      ),
      findsNothing,
    );

    // 关掉弹窗之后，同步密钥输入框里就是这 12 个词（否则下一轮同步用不上）。
    await tapVisible(tester,
        find.descendant(of: find.byType(AlertDialog), matching: find.text('完成')));
    final recoveryField = find.byWidgetPredicate((widget) =>
        widget is TextField &&
        (widget.decoration?.hintText ?? '').startsWith('同步密钥（另一台设备'));
    expect(
      tester.widget<TextField>(recoveryField).controller?.text,
      generated.join(' '),
    );
  });

  testWidgets('两次口令不一样：不创建', (tester) async {
    useTallViewport(tester);
    var created = false;
    await pumpSync(tester, buildScreen(
      hasVault: false,
      unlocked: false,
      onProbeVault: (settings) async => false,
      onCreateVault: (settings, passphrase) async {
        created = true;
        return generated;
      },
    ));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('同步').first);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('创建同步密钥'));
    final dialog = find.byType(AlertDialog);
    final inputs =
        find.descendant(of: dialog, matching: find.byType(TextField));
    await tester.enterText(inputs.at(0), 'passphrase-1');
    await tester.enterText(inputs.at(1), 'passphrase-2');
    await tapVisible(
        tester, find.descendant(of: dialog, matching: find.text('创建')));

    expect(created, isFalse, reason: '打错一个字符就会建出一把谁都猜不到的口令');
    expect(find.text('同步密钥已创建'), findsNothing);
  });
}

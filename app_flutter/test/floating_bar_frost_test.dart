/// 底部栏的「遮布」：默认（没有背景图）有一层磨砂模糊，设了背景图之后
/// 去掉模糊、只留半透明底透出照片。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Map<String, String> memory;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    AppPrefs.floatingTabBar = false;
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
    AppColors.glassEnabled = false;
    AppRadius.base = AppPrefs.defaultRadius;
    tempDir = await Directory.systemTemp.createTemp('remindsync_frost_');
    await AppBackground.instance.clear();
  });

  tearDown(() async {
    LicenseStore.instance.debugClearAccess();
    await AppBackground.instance.clear();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    AppColors.glassEnabled = false;
    AppPrefs.floatingTabBar = false;
  });

  Future<void> enableBackground(WidgetTester tester) async {
    final image = File('${tempDir.path}/background.jpg')
      ..writeAsBytesSync(const [0x00, 0x01, 0x02, 0x03]);
    // `load()` 会真的去解一次图片（读平均亮度）；testWidgets 的假时钟里
    // 引擎回调等不到，必须放到 runAsync 里跑真实的异步。
    await tester.runAsync(() async {
      await PrefsBackend.write('background_path', image.path);
      await AppBackground.instance.load();
    });
    AppColors.glassEnabled = true;
    expect(AppBackground.instance.effectiveEnabled, isTrue);
  }

  Future<void> pumpBar(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.shrink(),
          bottomNavigationBar: TabBarFloating(
            index: 0,
            onSelect: (_) {},
            onAdd: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('默认（没有背景图）：底部栏后面有磨砂遮布', (tester) async {
    await pumpBar(tester);

    final bar = find.byType(TabBarFloating);
    expect(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
      findsWidgets,
      reason: '默认状态下底部栏要有遮布（BackdropFilter 模糊）',
    );
    final glass = tester.widget<GlassSurface>(
      find.descendant(of: bar, matching: find.byType(GlassSurface)).first,
    );
    expect(glass.frost, isTrue);
  });

  testWidgets('设了背景图：底部栏仍然有磨砂遮布，不会和卡片重叠成重影', (tester) async {
    await enableBackground(tester);
    await pumpBar(tester);

    final bar = find.byType(TabBarFloating);
    expect(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
      findsWidgets,
      reason: '有背景图时底栏也要磨砂，否则清单卡片会透过栏叠出重影',
    );
    final glass = tester.widget<GlassSurface>(
      find.descendant(of: bar, matching: find.byType(GlassSurface)).first,
    );
    // 表面底色仍然带透明度（由 AppColors.barGlass 负责），照片能从栏下面
    // 透出来，只是被虚化了。
    expect(glass.frost, isTrue);
    expect(glass.color?.a, lessThan(1.0));
  });

  testWidgets('悬浮胶囊同样：有没有背景图都保留遮布', (tester) async {
    AppPrefs.floatingTabBar = true;
    await pumpBar(tester);
    final bar = find.byType(TabBarFloating);
    expect(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
      findsWidgets,
    );

    await enableBackground(tester);
    await pumpBar(tester);
    expect(
      find.descendant(of: bar, matching: find.byType(BackdropFilter)),
      findsWidgets,
      reason: '悬浮胶囊有背景时也不能把后面的卡片直接透出来',
    );
  });
}

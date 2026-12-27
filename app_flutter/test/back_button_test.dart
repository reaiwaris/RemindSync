/// 设置页的返回钮必须和「我的数据」页是**同一颗**：
/// * 两个页面用的都是 [RoundBackButton]；
/// * 底色实心、**圆角矩形**（用户：不要圆形，跟系统设置里的按钮同步圆角），
///   没有描边、没有阴影。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/data_screen.dart';
import 'package:remindsync/ui/round_back_button.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppColors.applyBrightness(Brightness.light);
    AppColors.glassEnabled = false;
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  /// 返回键里那层圆的装饰。
  BoxDecoration decorationOf(WidgetTester tester, Key key) {
    final round = find.byKey(key);
    expect(round, findsOneWidget);
    final container = tester.widget<Container>(
      find.descendant(of: round, matching: find.byType(Container)).first,
    );
    return container.decoration! as BoxDecoration;
  }

  Widget settings() => MaterialApp(
        home: SettingsScreen(
          onOpenData: () {},
          taskCount: 0,
          openCount: 0,
          overdueCount: 0,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
        ),
      );

  testWidgets('设置页与「我的数据」页都是 RoundBackButton', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(settings());
    await tester.pumpAndSettle();
    expect(find.byType(RoundBackButton), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      home: DataScreen(
        tasks: [
          TaskItem(id: 'a', title: '任务', createdAt: DateTime(2026, 1, 1))
        ],
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(RoundBackButton), findsOneWidget);
  });

  testWidgets('设置页返回钮：实心圆角矩形、无描边、无阴影', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(settings());
    await tester.pumpAndSettle();

    final decoration = decorationOf(
      tester,
      const ValueKey('settings_back'),
    );
    // 用户要求「不要圆形，跟系统设置里那些按钮同步圆角」。
    expect(decoration.shape, BoxShape.rectangle);
    expect(decoration.borderRadius, AppRadius.control);
    expect(decoration.color, AppColors.surface);
    expect(decoration.border, isNull, reason: '返回钮不要加边缘/描边');
    expect(decoration.boxShadow, isNull, reason: '返回钮不要加阴影');
  });

  testWidgets('「我的数据」页返回钮也是同一套：实心圆角矩形、无描边、无阴影', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: DataScreen(
        tasks: [
          TaskItem(id: 'a', title: '任务', createdAt: DateTime(2026, 1, 1))
        ],
      ),
    ));
    await tester.pumpAndSettle();

    final decoration = decorationOf(tester, const ValueKey('data_back'));
    expect(decoration.shape, BoxShape.rectangle);
    expect(decoration.borderRadius, AppRadius.control);
    expect(decoration.color, AppColors.surface);
    expect(decoration.border, isNull);
    expect(decoration.boxShadow, isNull);
  });

  test('设置页源码里没有自己再画一颗返回钮', () {
    String read(String path) =>
        File(path).readAsStringSync().replaceAll('\r\n', '\n');

    final settingsSource = read('lib/ui/settings_screen.dart');
    final dataSource = read('lib/ui/data_screen.dart');
    final headerSource = read('lib/ui/settings_page_header.dart');
    final themeSource = read('lib/ui/theme.dart');

    // 标题条统一走共享外壳，共享外壳里才画那颗返回钮。
    expect(settingsSource, contains('SettingsPageHeader('));
    expect(dataSource, contains('SettingsPageHeader('));
    expect(headerSource, contains('RoundBackButton('));

    // 设置页不再自己写 Container + 描边 + 阴影，theme 里那两颗专用颜色/阴影
    // 也已经删掉——留着它们，下一个人很容易又接回去。
    expect(settingsSource, isNot(contains('settingsBackBorder')));
    expect(settingsSource, isNot(contains('settingsBackShadow')));
    expect(themeSource, isNot(contains('settingsBackBorder')));
    expect(themeSource, isNot(contains('settingsBackShadow')));
  });
}

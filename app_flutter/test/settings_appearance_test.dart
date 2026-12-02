/// 设置页跟随「背景透明度」：卡片底色半透明、有下限；返回钮和卡片不同层级。
///
/// 用户报过两件事：
///  1. 「设置里面不遵循设置背景后透明度调整」——设置卡片以前写死成不透明；
///  2. 「返回按钮背景跟大背景一样了」——返回钮和卡片同色，压在背景图上隐形。
///
/// 这里同时断言颜色（主题 getter）和真实渲染出来的那层 Container。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/ui/round_back_button.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppColors.applyBrightness(Brightness.light);
    AppColors.glassEnabled = false;
    AppColors.glassCardAlpha = 0.80;
    AppColors.glassLargeAlpha = 0.80;
  });

  tearDown(() {
    AppColors.applyBrightness(Brightness.light);
    AppColors.glassEnabled = false;
    AppColors.glassCardAlpha = 0.80;
    AppColors.glassLargeAlpha = 0.80;
  });

  test('设置卡片底色随背景透明度变化，且不低于 0.82', () {
    AppColors.glassEnabled = true;

    // 用户把透明度调得很高（数值很低）：卡片不能跟着透到读不清。
    AppColors.glassCardAlpha = 0.30;
    expect(AppColors.settingsSurface.a, closeTo(AppColors.settingsMinAlpha, 0.001),
        reason: '设置卡片的透明度下限是 0.82');

    // 正常范围内跟着设置走：这就是「设置页遵循背景透明度」。
    AppColors.glassCardAlpha = 0.95;
    expect(AppColors.settingsSurface.a, closeTo(0.95, 0.001));

    // 没有背景图时仍是实底。
    AppColors.glassEnabled = false;
    expect(AppColors.settingsSurface.a, 1.0);
  });

  testWidgets('渲染出来的设置卡片用的是按透明度算出来的底色', (tester) async {
    AppColors.glassEnabled = true;
    AppColors.glassCardAlpha = 0.30;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsScreen(
          onOpenData: () {},
          taskCount: 1,
          openCount: 1,
          overdueCount: 0,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final group = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(SettingsGroup).first,
            matching: find.byType(Container),
          )
          .first,
    );
    final fill = (group.decoration as BoxDecoration).color!;
    expect(fill.a, closeTo(AppColors.settingsMinAlpha, 0.001));
  });

  test('返回钮表面色和卡片色不同（深浅两套都检查）', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      AppColors.applyBrightness(brightness);
      expect(AppColors.settingsSurfaceRaised, isNot(AppColors.settingsSurface),
          reason: '$brightness 下返回钮和卡片不能是同一个颜色');
    }
  });

  testWidgets('返回钮和「我的数据」页一致：实心圆、无描边、无阴影',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SettingsScreen(
          onOpenData: () {},
          taskCount: 1,
          openCount: 1,
          overdueCount: 0,
          notificationsAllowed: true,
          exactAlarmAllowed: true,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // 设置页现在复用「我的数据」页那颗组件，不再自己画。
    expect(find.byType(RoundBackButton), findsOneWidget);
    final container = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(const ValueKey('settings_back')),
            matching: find.byType(Container),
          )
          .first,
    );
    final decoration = container.decoration! as BoxDecoration;

    expect(decoration.shape, BoxShape.rectangle);
    expect(decoration.borderRadius, AppRadius.control);
    expect(decoration.color, AppColors.surface);
    expect(decoration.border, isNull, reason: '用户要求不要加边缘/描边');
    expect(decoration.boxShadow, isNull, reason: '用户要求不要加阴影');
  });
}

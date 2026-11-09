/// 设置 → 关于里的「免责声明与授权」这一页。
///
/// 这是**保护作者权益**的一页：授权边界、许可证边界、数据边界、
/// 备案与责任边界、免责，都写在应用里，装了就能看到。
///
/// 这一组测试锁住两件事：
///   * 「关于」里能点到这一页（入口不能被改没了）；
///   * 页面里真的写着那几条关键内容（别只剩个标题）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:remindsync/ui/terms_screen.dart';
import 'package:remindsync/ui/text_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    appLocale.value = AppLocale.zhHans;
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget buildScreen() => SettingsScreen(
        onOpenData: () {},
        taskCount: 1,
        openCount: 1,
        overdueCount: 0,
        notificationsAllowed: true,
        exactAlarmAllowed: true,
      );

  testWidgets('「关于」里能点到「免责声明与授权」，页里有那几条关键内容',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(MaterialApp(home: buildScreen()));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('关于'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();

    expect(find.text('免责声明与授权'), findsOneWidget);

    await tester.ensureVisible(find.text('免责声明与授权'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('免责声明与授权'));
    await tester.pumpAndSettle();

    expect(find.byType(TermsScreen), findsOneWidget);
    expect(find.byType(TextPage), findsOneWidget);

    // 正文里必须真的写着这些内容（不能只剩一个标题）。
    expect(find.textContaining('AGPL-3.0'), findsOneWidget);
    expect(find.textContaining('ICP'), findsOneWidget);
    expect(find.textContaining('离线校验'), findsOneWidget);
    expect(find.textContaining('没有服务器'), findsOneWidget);
  });
}

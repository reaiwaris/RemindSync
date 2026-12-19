/// 小组件设置页：桌面小组件和锁屏清单都要有模拟显示。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/lock_card.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/widget_preview.dart';
import 'package:remindsync/ui/widget_settings_screen.dart';

TaskItem _task(String id, int hour, {String title = '一件事'}) => TaskItem(
      id: id,
      title: title,
      dueAt: DateTime(2026, 12, 19, hour),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    LockCardPreference.enabled = true;
    LockCardPreference.position = LockCardPreference.defaultPosition;
    LockCardPreference.scope = LockCardPreference.defaultScope;
    LockCardPreference.radius = LockCardPreference.defaultRadius;
  });

  tearDown(() {
    LicenseStore.instance.debugClearAccess();
  });

  testWidgets('桌面小组件和锁屏清单都有模拟显示，且不溢出', (tester) async {
    tester.view.physicalSize = const Size(1200, 7200);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: WidgetSettingsScreen(
          tasks: [
            _task('a', 18, title: '写周报'),
            _task('b', 20, title: '取快递'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('模拟显示'), findsOneWidget);
    expect(find.byType(HomeWidgetPreview), findsOneWidget);
    expect(find.byType(LockScreenPreview), findsOneWidget);
    expect(find.text('显示范围'), findsOneWidget);
    expect(find.text('圆角'), findsWidgets);
  });
}

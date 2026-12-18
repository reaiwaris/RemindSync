/// 「点击卡片完成」：默认关，开了以后点一下任务卡就完成，并且卡片是
/// 收缩 + 淡出 + 粒子收走的，不是直接消失。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/app_theme_style.dart';
import 'package:remindsync/data/appearance_access.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/task_card.dart';
import 'package:remindsync/ui/theme.dart';

TaskItem _task(String id) => TaskItem(
      id: id,
      title: '写周报',
      dueAt: DateTime(2026, 10, 20, 18),
    );

Widget _host({required List<Widget> cards}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 360,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: cards,
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    // 默认风格 / 默认圆角 / 点击完成默认关。
    AppPrefs.tapToComplete = AppPrefs.defaultTapToComplete;
    AppRadius.base = AppPrefs.defaultRadius;
    AppColors.applyThemeStyle(defaultAppThemeStyle);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    AppearanceAccess.apply();
  });

  tearDown(() {
    LicenseStore.instance.debugClearAccess();
    AppPrefs.tapToComplete = AppPrefs.defaultTapToComplete;
  });

  testWidgets('默认关：点一下卡片不会触发完成', (tester) async {
    bool? completed;
    await tester.pumpWidget(_host(
      cards: [
        TaskCard(
          task: _task('a'),
          onComplete: (v) => completed = v,
          onDelete: () {},
          onEdit: () {},
        ),
      ],
    ));
    await tester.pumpAndSettle();

    expect(AppearanceAccess.tapToComplete, isFalse);
    await tester.tap(find.byType(TaskCard));
    await tester.pumpAndSettle();

    expect(completed, isNull, reason: '默认状态下点击卡片不应完成');
  });

  testWidgets('打开后：点一下卡片就完成，且带动画（动画结束才回调）', (tester) async {
    AppPrefs.tapToComplete = true;
    bool? completed;
    await tester.pumpWidget(_host(
      cards: [
        TaskCard(
          task: _task('b'),
          onComplete: (v) => completed = v,
          onDelete: () {},
          onEdit: () {},
        ),
      ],
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(TaskCard));
    await tester.pump();
    // 退场动画进行中：卡片还在，回调还没到。
    await tester.pump(const Duration(milliseconds: 100));
    expect(completed, isNull);
    final fade = tester.widget<FadeTransition>(
      find.descendant(
        of: find.byType(TaskCard),
        matching: find.byType(FadeTransition),
      ).first,
    );
    expect(fade.opacity.value, lessThan(1.0),
        reason: '点击完成后卡片要淡出，而不是直接消失');
    final collapse = tester.widget<SizeTransition>(
      find.descendant(
        of: find.byType(TaskCard),
        matching: find.byType(SizeTransition),
      ).first,
    );
    expect(collapse.sizeFactor.value, lessThan(1.0),
        reason: '卡片要收缩着离开');

    await tester.pumpAndSettle();
    expect(completed, isTrue, reason: '未完成 → 完成');
  });

  testWidgets('页面不让点击完成时（tapToComplete: false）点了也不触发', (tester) async {
    AppPrefs.tapToComplete = true;
    bool? completed;
    await tester.pumpWidget(_host(
      cards: [
        TaskCard(
          task: _task('c'),
          tapToComplete: false,
          onComplete: (v) => completed = v,
          onDelete: () {},
          onEdit: () {},
        ),
      ],
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(TaskCard));
    await tester.pumpAndSettle();
    expect(completed, isNull);
  });

  test('点击完成有持久化开关，默认关', () async {
    expect(AppPrefs.defaultTapToComplete, isFalse);
    expect(AppPrefs.tapToComplete, isFalse);
    await AppPrefs.setTapToComplete(true);
    expect(await PrefsBackend.read('tap_to_complete'), '1');
    await AppPrefs.setTapToComplete(false);
    expect(await PrefsBackend.read('tap_to_complete'), '0');
  });
}

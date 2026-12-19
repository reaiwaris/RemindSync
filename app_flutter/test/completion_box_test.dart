/// 完成框：完成/取消完成只发生在卡片左侧那颗框上，点整张卡不算完成。
///
/// 四套主题的框形状、描边和投影各不相同；只有点框才触发退场动画并回调。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/app_theme_style.dart';
import 'package:remindsync/data/appearance_access.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/completion_box.dart';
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

  setUp(() {
    AppRadius.base = 16;
    AppColors.applyThemeStyle(defaultAppThemeStyle);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    AppPrefs.tapToComplete = false;
    AppearanceAccess.apply();
  });

  tearDown(() {
    AppPrefs.tapToComplete = false;
    LicenseStore.instance.debugClearAccess();
  });

  testWidgets('关闭点击卡片完成：不出现完成框，点卡片也不会完成', (tester) async {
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

    expect(find.byType(CompletionBox), findsNothing,
        reason: '关闭点击完成后卡片前面不要出现方框');
    await tester.tap(find.byType(TaskCard));
    await tester.pumpAndSettle();
    expect(completed, isNull, reason: '关闭时点整张卡片不算完成');
  });

  testWidgets('打开点击卡片完成：出现完成框，点框先显示勾再完成', (tester) async {
    AppPrefs.tapToComplete = true;
    bool? completed;
    await tester.pumpWidget(_host(
      cards: [
        TaskCard(
          task: _task('box'),
          onComplete: (v) => completed = v,
          onDelete: () {},
          onEdit: () {},
        ),
      ],
    ));
    await tester.pumpAndSettle();

    expect(find.byType(CompletionBox), findsOneWidget);
    await tester.tap(find.byType(CompletionBox));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // 先让勾出现，卡片这时不动；不然用户会觉得卡片是被直接抹掉的。
    expect(completed, isNull, reason: '勾选动画还没走完');
    expect(
      tester.widget<CompletionBox>(find.byType(CompletionBox)).checked,
      isTrue,
      reason: '点击后先看到勾，再退场',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 40));
    final fade = tester.widget<FadeTransition>(
      find
          .descendant(
            of: find.byType(TaskCard),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, lessThan(1.0));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
  });

  testWidgets('打开点击卡片完成后，点整卡先显示勾再完成', (tester) async {
    AppPrefs.tapToComplete = true;
    bool? completed;
    await tester.pumpWidget(_host(
      cards: [
        TaskCard(
          task: _task('tap'),
          onComplete: (v) => completed = v,
          onDelete: () {},
          onEdit: () {},
        ),
      ],
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(TaskCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(completed, isNull, reason: '先演勾选动画，不能点一下就消失');
    expect(
      tester.widget<CompletionBox>(find.byType(CompletionBox)).checked,
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
  });

  testWidgets('showCompleteBox: false 时卡片上没有完成框', (tester) async {
    AppPrefs.tapToComplete = true;
    await tester.pumpWidget(_host(
      cards: [
        TaskCard(
          task: _task('b'),
          showCompleteBox: false,
          onComplete: (_) {},
          onDelete: () {},
          onEdit: () {},
        ),
      ],
    ));
    await tester.pumpAndSettle();
    expect(find.byType(CompletionBox), findsNothing);
  });

  test('四套主题的完成框形状 / 描边 / 投影不一样', () {
    BoxDecoration decorationFor(AppThemeStyle style) {
      AppColors.applyThemeStyle(style);
      return completionBoxDecoration(style, checked: false);
    }

    final classic = decorationFor(AppThemeStyle.classic);
    final retro = decorationFor(AppThemeStyle.retro);
    final paper = decorationFor(AppThemeStyle.paper);
    final minimal = decorationFor(AppThemeStyle.minimal);

    expect(classic.borderRadius, BorderRadius.circular(7));
    expect(retro.borderRadius, BorderRadius.circular(3));
    expect(retro.boxShadow, isNotEmpty);
    expect(paper.shape, BoxShape.circle);
    expect(minimal.borderRadius, BorderRadius.circular(2));
    expect(classic.border, isNot(paper.border));
  });
}

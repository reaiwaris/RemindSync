/// 这一轮 UI 修复的三条：
///   1. 新建任务弹窗底部那条「请输入您的描述快捷添加」+ 关闭按钮已经删掉；
///   2. 深色模式下，弹窗里的输入框和「时间 / 重复 / 优先级」这些选择器同底色；
///   3. 「最近删除」的头部和「近期完成」一致（返回键在左上、标题在它下面），
///      「清空」固定在最底部，空的时候不出现。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/model/trash.dart';
import 'package:remindsync/ui/background.dart';
import 'package:remindsync/ui/recent_screen.dart';
import 'package:remindsync/ui/task_editor.dart';
import 'package:remindsync/ui/theme.dart';
import 'package:remindsync/ui/trash_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    // 外观是全局静态值：别的测试改过要复位，否则底色断言会读到深色/玻璃值。
    AppColors.applyBrightness(Brightness.light);
    AppColors.glassEnabled = false;
    AppPrefs.radius = AppPrefs.defaultRadius;
    AppRadius.base = AppPrefs.defaultRadius;
    await AppBackground.instance.clear();
  });

  tearDown(() async {
    AppColors.applyBrightness(Brightness.light);
    AppColors.glassEnabled = false;
    await AppBackground.instance.clear();
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(390 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget editor({ValueChanged<TaskItem>? onSave}) => MaterialApp(
        home: Scaffold(
          body: TaskEditorSheet(
            task: const TaskItem(id: 'e1', title: '买牛奶'),
            lists: const ['收件箱'],
            onSave: onSave,
          ),
        ),
      );

  /// 某个控件外面那层「控件底」的颜色（[_field] / [_tappable] 都是 Container）。
  Color? fillOf(WidgetTester tester, Finder inner) {
    final container = tester.widget<Container>(
      find.ancestor(of: inner, matching: find.byType(Container)).first,
    );
    final decoration = container.decoration;
    return decoration is BoxDecoration ? decoration.color : null;
  }

  group('新建任务弹窗', () {
    testWidgets('底部那块「描述快捷添加」输入框和关闭按钮整块没有了',
        (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(editor());
      await tester.pumpAndSettle();

      // 顶部的主操作还在：取消 / 保存。
      expect(find.text('取消'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);

      // 底部那一块不见了：输入框、提示语、关闭按钮都没有了。
      expect(find.text('请输入您的描述快捷添加'), findsNothing);
      expect(find.byIcon(Icons.close_rounded), findsNothing);

      // 也不留一条分隔线或空白占位：滚动区一直铺到弹窗底部，
      // 说明底下没有固定的第二条操作栏。
      final scroll = tester.getRect(find.byType(SingleChildScrollView));
      final sheet = tester.getRect(find.byType(TaskEditorSheet));
      expect(scroll.bottom, moreOrLessEquals(sheet.bottom, epsilon: 1),
          reason: '滚动内容之后不该再挂一块底部栏');
    });

    testWidgets('深色模式：输入框和选择器同一块底色', (tester) async {
      usePhoneViewport(tester);
      AppColors.applyBrightness(Brightness.dark);

      await tester.pumpWidget(editor());
      await tester.pumpAndSettle();

      expect(AppColors.isDark, isTrue);
      final expected = AppColors.controlFill;

      // 标题输入框、备注输入框 —— 都是 TextField。
      expect(fillOf(tester, find.widgetWithText(TextField, '请输入标题')), expected);
      expect(fillOf(tester, find.widgetWithText(TextField, '输入备注内容')), expected);
      // 时间选择、重复/优先级下拉、提醒 —— 都是带下拉箭头的可点块。
      final arrows = find.byIcon(Icons.keyboard_arrow_down);
      expect(arrows, findsWidgets);
      for (var i = 0; i < arrows.evaluate().length; i++) {
        expect(fillOf(tester, arrows.at(i)), expected,
            reason: '第 $i 个选择器的底色和输入框不一样');
      }
      // 「全天」是同一套可点块。
      expect(fillOf(tester, find.text('全天')), expected);
    });

    testWidgets('浅色模式：输入框还是原来那块浅灰', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(editor());
      await tester.pumpAndSettle();

      expect(AppColors.isDark, isFalse);
      const lightFill = Color(0xFFE4E4E4);
      expect(AppColors.controlFill, lightFill);
      expect(fillOf(tester, find.widgetWithText(TextField, '请输入标题')), lightFill);
      expect(fillOf(tester, find.text('全天')), lightFill);
    });
  });

  group('最近删除', () {
    TaskItem trashedTask(String id) => TaskItem(
          id: id,
          title: '任务 $id',
          deletedAt: DateTime.now().subtract(const Duration(hours: 1)),
        );

    Widget trash(List<TrashEntry> entries, {int purged = 0}) => MaterialApp(
          home: TrashScreen(
            entries: entries,
            onRestore: (_) {},
            onRestoreList: (_) {},
            onPurgeAll: () async {},
          ),
        );

    testWidgets('返回键在上、标题在返回键下方，和「近期完成」逐行对齐',
        (tester) async {
      usePhoneViewport(tester);

      await tester.pumpWidget(trash([TrashEntry.task(trashedTask('a'))]));
      await tester.pumpAndSettle();

      final trashBack = tester.getRect(find.byKey(const ValueKey('trash_back')));
      final trashTitle = tester.getRect(find.text('最近删除'));
      expect(trashTitle.top, greaterThan(trashBack.bottom),
          reason: '标题应该在返回键下面，而不是同一行');
      expect(trashTitle.left, moreOrLessEquals(trashBack.left, epsilon: 4));

      // 同一组内容，「近期完成」的间距是多少，这里就该是多少。
      await tester.pumpWidget(MaterialApp(
        home: RecentScreen(
          tasks: [
            TaskItem(
              id: 'done',
              title: '做完了',
              done: true,
              completedAt: DateTime.now().subtract(const Duration(hours: 2)),
            ),
          ],
          onReopen: (_) {},
          onOpen: (_) {},
        ),
      ));
      await tester.pumpAndSettle();

      final recentBack = tester.getRect(find.byKey(const ValueKey('recent_back')));
      final recentTitle = tester.getRect(find.text('近期完成'));

      expect(
        trashTitle.top - trashBack.bottom,
        moreOrLessEquals(recentTitle.top - recentBack.bottom, epsilon: 1),
        reason: '返回键到标题的距离应该和「近期完成」完全一致',
      );
      expect(trashBack.left,
          moreOrLessEquals(recentBack.left, epsilon: 1));
    });

    testWidgets('「清空」固定在列表下方的最底部，不跟着滚动', (tester) async {
      usePhoneViewport(tester);
      final entries = [
        for (var i = 0; i < 12; i++) TrashEntry.task(trashedTask('$i')),
      ];
      await tester.pumpWidget(trash(entries));
      await tester.pumpAndSettle();

      final clear = find.byKey(const ValueKey('trash_clear'));
      expect(clear, findsOneWidget);

      final listRect = tester.getRect(find.byType(ListView));
      final clearRect = tester.getRect(clear);
      expect(clearRect.top, greaterThanOrEqualTo(listRect.bottom - 1),
          reason: '清空按钮在滚动区域之外');

      // 滚到底再看一眼：按钮位置不变。
      await tester.fling(find.byType(ListView), const Offset(0, -600), 800);
      await tester.pumpAndSettle();
      expect(tester.getRect(clear), clearRect);

      // 圆角走项目 token。
      final material = tester.widget<Material>(
        find.ancestor(of: clear, matching: find.byType(Material)).first,
      );
      expect(material.borderRadius, AppRadius.card);
    });

    testWidgets('点「清空」先确认；取消就不清', (tester) async {
      usePhoneViewport(tester);
      var purged = 0;
      await tester.pumpWidget(MaterialApp(
        home: TrashScreen(
          entries: [TrashEntry.task(trashedTask('a'))],
          onRestore: (_) {},
          onRestoreList: (_) {},
          onPurgeAll: () async => purged++,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('trash_clear')));
      await tester.pumpAndSettle();
      expect(find.text('清空最近删除？'), findsOneWidget);
      expect(purged, 0);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(purged, 0);
    });

    testWidgets('空的时候底部没有「清空」按钮', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(trash(const []));
      await tester.pumpAndSettle();

      expect(find.text('最近删除是空的'), findsOneWidget);
      expect(find.byKey(const ValueKey('trash_clear')), findsNothing);
    });
  });
}

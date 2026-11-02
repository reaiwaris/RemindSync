/// 快捷添加：一条浮在键盘上方的输入栏，能听懂一句话。
///
/// 用户点「+」时先拿到的应该是这一条，而不是一整个编辑表单：随手记一件事的
/// 时候，键盘已经弹出来、光标已经在闪，只需要打一句「明天 18 点交方案」。
/// 需要细调再点右下角展开，它会同一张纸一样长成完整编辑页。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/quick_add.dart';
import 'package:remindsync/ui/task_editor.dart';

void main() {
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  /// 把一个「打开快捷添加」的按钮铺到屏幕上。
  Future<List<TaskItem>> open(
    WidgetTester tester, {
    List<String> lists = const ['工作'],
  }) async {
    final saved = <TaskItem>[];
    final due = DateTime.now().add(const Duration(days: 1));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showQuickAdd(
                context,
                draft: TaskItem(id: 'new-1', title: '', dueAt: due),
                lists: lists,
                onSave: saved.add,
              ),
              child: const Text('添加'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    return saved;
  }

  testWidgets('点添加先给一条输入栏，不是一整个表单', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    final field = find.byKey(const Key('quick_add_field'));
    expect(field, findsOneWidget);
    expect(find.text('明天 18 点交方案'), findsOneWidget);

    // 一进来就是能打字的状态：键盘已经弹出来，光标在闪。
    expect(tester.widget<TextField>(field).autofocus, isTrue);

    // 工具栏只有图标：清单 / 提醒 / 重复 / 展开 / 添加，加上左边的时间。
    for (final key in [
      'quick_add_time',
      'quick_add_reminder',
      'quick_add_repeat',
      'quick_add_expand',
      'quick_add_save',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: '缺少 $key');
    }

    // 图标按钮底下不再跟文字。
    expect(find.text('工作'), findsNothing);
    expect(find.text('5 分钟前'), findsNothing);
    expect(find.text('重复'), findsNothing);

    // 完整的编辑表单还没有出现在树里。
    expect(find.byType(TaskEditorSheet), findsNothing);
  });

  testWidgets('只有一层卡片：没有外边距、没有边框、底部直角', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    final bar = tester.widget<Container>(find.byKey(const Key('quick_add_bar')));
    expect(bar.margin, isNull, reason: '不再套第二层框，所以没有外边距');
    final decoration = bar.decoration! as BoxDecoration;
    expect(decoration.border, isNull, reason: '边框取消，跟清单卡片保持一致');
    final radius = decoration.borderRadius! as BorderRadius;
    expect(radius.topLeft.x, greaterThan(0));
    expect(radius.bottomLeft.x, 0, reason: '底部贴键盘，左右是直角');
  });

  testWidgets('左边那颗时间按钮显示草稿带来的时间', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final hh = tomorrow.hour.toString().padLeft(2, '0');
    final mm = tomorrow.minute.toString().padLeft(2, '0');
    expect(find.text('明天 $hh:$mm'), findsOneWidget);
  });

  testWidgets('边打边认时间：打完「明天18点」时间按钮就跟着变', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    await tester.enterText(
        find.byKey(const Key('quick_add_field')), '明天18点 交方案');
    await tester.pumpAndSettle();

    expect(find.text('明天 18:00'), findsOneWidget);
  });

  testWidgets('一句话就能存成任务：标题、时间都从话里读出来', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.enterText(
        find.byKey(const Key('quick_add_field')), '明天18点 交方案');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    final task = saved.single;
    expect(task.title, '交方案');
    final due = task.dueAt!;
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    expect(due.year, tomorrow.year);
    expect(due.month, tomorrow.month);
    expect(due.day, tomorrow.day);
    expect(due.hour, 18);
    expect(due.minute, 0);

    // 存完就收起。
    expect(find.byKey(const Key('quick_add_field')), findsNothing);
  });

  testWidgets('右边那颗长按钮也是「添加」', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.enterText(
        find.byKey(const Key('quick_add_field')), '买牛奶');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('quick_add_save')));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.title, '买牛奶');
  });

  testWidgets('添加按钮比其他按钮长一截', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    final save = tester.getSize(find.byKey(const Key('quick_add_save')));
    final expand = tester.getSize(find.byKey(const Key('quick_add_expand')));
    expect(save.height, expand.height);
    expect(save.width, greaterThan(expand.width));
  });

  testWidgets('带文字进来时预填，并先认一遍时间', (tester) async {
    usePhoneViewport(tester);
    final saved = <TaskItem>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              // 从剪贴板创建时就是这个形状：草稿带着原文进来。
              onPressed: () => showQuickAdd(
                context,
                draft: TaskItem(
                  id: 'new-2',
                  title: '明天18点 交方案',
                  dueAt: DateTime.now().add(const Duration(hours: 2)),
                ),
                lists: const ['工作'],
                onSave: saved.add,
              ),
              child: const Text('添加'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
        find.byKey(const Key('quick_add_field')));
    expect(field.controller?.text, '明天18点 交方案');
    // 打开就已经认得出来，不用等用户再敲一下。
    expect(find.text('明天 18:00'), findsOneWidget);
  });

  testWidgets('空输入不会存出一条空任务', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(saved, isEmpty);
    expect(find.byKey(const Key('quick_add_field')), findsOneWidget);
  });

  testWidgets('右下角的展开会把它长成完整的编辑页', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    await tester.tap(find.byKey(const Key('quick_add_expand')));
    await tester.pumpAndSettle();

    expect(find.byType(TaskEditorSheet), findsOneWidget);
  });
}

/// 快捷添加：一张纸，一句话建一条任务。
///
/// 用户点「+」时先拿到的应该是这一张纸，而不是一整个表单：随手记一件事的
/// 时候，键盘已经弹出来、光标已经在闪，只需要打一句「明天 18 点交方案」。
/// 标题里认出来的时间画成灰底圆角，明说它不算进标题。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/quick_add.dart';
import 'package:remindsync/ui/smart_composer.dart';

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
    TaskItem? draft,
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
                draft: draft ?? TaskItem(id: 'new-1', title: '', dueAt: due),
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

  testWidgets('rawText 保留被剥离的时间：发给 AI 的必须是原文', (tester) async {
    // 标题里认出来的「明天早上八点半」会被 QuickParse 摘掉、画成灰底。
    // 交给 AI 的若是剥离后的标题，模型就只能猜——之前三条任务全是
    // 「没有时间」就是这个原因。
    final controller = SmartComposerController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: SmartComposer(controller: controller),
        ),
      ),
    ));
    await tester.enterText(
      find.byKey(const Key('composer_title')),
      '明天早上八点半开会',
    );
    await tester.pump();
    expect(controller.rawText, contains('明天早上八点半'));
    expect(controller.rawText, isNot(isEmpty));
  });
  testWidgets('点添加先给一张纸：标题栏 + 一排工具', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    // 标题输入框已经在闪了。
    final field = find.byKey(const Key('composer_title'));
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).autofocus, isTrue);

    // 工具栏：时间 / 提醒 / 优先级 / 重复 / 标签，右下角一颗对勾。
    for (final key in [
      'composer_time',
      'composer_reminder',
      'composer_priority',
      'composer_repeat',
      'composer_tag',
      'composer_save',
    ]) {
      expect(find.byKey(Key(key)), findsOneWidget, reason: '缺少 $key');
    }

    // 旧的「放大成完整编辑页」没有了：这张纸本身就是完整的。
    expect(find.byKey(const Key('quick_add_expand')), findsNothing);
    expect(find.byKey(const Key('quick_add_bar')), findsNothing);

    // 底部没有「取消 / 保存」那套文字按钮：保存就是右下角那颗对勾。
    expect(find.text('取消'), findsNothing);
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
        find.byKey(const Key('composer_title')), '明天18点 交方案');
    await tester.pumpAndSettle();

    expect(find.text('明天 18:00'), findsOneWidget);
  });

  testWidgets('一句话就能存成任务：标题、时间都从话里读出来', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.enterText(
        find.byKey(const Key('composer_title')), '明天18点 交方案');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('composer_save')));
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
    expect(find.byKey(const Key('composer_title')), findsNothing);
  });

  testWidgets('认出来的时间在标题里画成灰底圆角：说明它不算进标题', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    await tester.enterText(find.byKey(const Key('composer_title')), '明天九点开会');
    await tester.pumpAndSettle();

    // 标题框底下那块「下衬」画笔带着识别出来的那一段。
    final painter = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<RecognisedUnderlay>()
        .toList();
    expect(painter, isNotEmpty, reason: '标题底下应该有画灰底的那一层');
    final segments = painter.first.segments;
    expect(segments, isNotEmpty);
    expect(
      segments.map((s) => s.textIn('明天九点开会')).join(),
      contains('九点'),
    );
  });

  testWidgets('标签按钮在标题里插一个井号，接着打的就是标签', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.tap(find.byKey(const Key('composer_tag')));
    await tester.pumpAndSettle();

    final field =
        tester.widget<TextField>(find.byKey(const Key('composer_title')));
    expect(field.controller?.text, '#');

    await tester.enterText(
        find.byKey(const Key('composer_title')), '买牛奶 #工作 #家庭');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('composer_save')));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.tags, ['工作', '家庭']);
    // 标签不算进标题。
    expect(saved.single.title, '买牛奶');
  });

  testWidgets('换行之后写的是备注：第一行是标题', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.enterText(
        find.byKey(const Key('composer_title')), '开会\n记得带 U 盘');
    await tester.pumpAndSettle();

    // 备注框出来了，内容是换行之后那半句。
    final notes =
        tester.widget<TextField>(find.byKey(const Key('composer_notes')));
    expect(notes.controller?.text, '记得带 U 盘');

    await tester.tap(find.byKey(const Key('composer_save')));
    await tester.pumpAndSettle();

    expect(saved.single.title, '开会');
    expect(saved.single.notes, '记得带 U 盘');
  });

  testWidgets('优先级按钮弹出一列选项，选中的那个存下来', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.tap(find.byKey(const Key('composer_priority')));
    await tester.pumpAndSettle();
    expect(find.text('高'), findsOneWidget);

    await tester.tap(find.text('高'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('composer_title')), '处理合同');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('composer_save')));
    await tester.pumpAndSettle();

    expect(saved.single.priority, Priority.high);
  });

  testWidgets('空输入不会存出一条空任务', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    // 保存按钮在标题为空时是灰的：点下去什么也不会发生。
    await tester.tap(find.byKey(const Key('composer_save')));
    await tester.pumpAndSettle();

    expect(saved, isEmpty);
    expect(find.byKey(const Key('composer_title')), findsOneWidget);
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

    final field =
        tester.widget<TextField>(find.byKey(const Key('composer_title')));
    expect(field.controller?.text, '明天18点 交方案');
    // 打开就已经认得出来，不用等用户再敲一下。
    expect(find.text('明天 18:00'), findsOneWidget);
  });
}

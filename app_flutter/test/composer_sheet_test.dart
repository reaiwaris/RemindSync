/// 清单详情：一张纸，改完直接走。
///
/// 详情页以前是「取消 / 标题 / 保存」那种旧式弹窗：三个按钮占掉一整行，
/// 标题被挤在中间，还得记着按保存。现在改成：
///  * 没有顶栏，只有标题（和备注）；
///  * 底下那一排是时间 / 提醒 / 优先级 / 重复 / 标签，右下角一颗对勾；
///  * **改完直接关掉也会存下来**——这是最容易忘的一步，用户不该为「忘了按保存」
///    丢一条任务。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/ai_config.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/composer_sheet.dart';
import 'package:remindsync/ui/reminder_picker.dart';
import 'package:remindsync/ui/task_editor.dart';

void main() {
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  /// 打开一张详情纸，返回存下来的任务列表。
  Future<List<TaskItem>> open(
    WidgetTester tester, {
    TaskItem? task,
    ValueChanged<DeleteScope>? onDelete,
    bool captureActions = false,
    bool asEditor = false,
  }) async {
    final saved = <TaskItem>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (context) => asEditor
                    ? TaskEditorSheet(
                        task: task ??
                            const TaskItem(
                                id: 'd1', title: '买牛奶', notes: '要低脂的'),
                        onSave: saved.add,
                        onDelete: onDelete,
                      )
                    : ComposerSheet(
                        task: task ??
                            const TaskItem(
                                id: 'd1', title: '买牛奶', notes: '要低脂的'),
                        onSave: saved.add,
                        onDelete: onDelete,
                        showTagChips: true,
                        showCaptureActions: captureActions,
                      ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    return saved;
  }

  testWidgets('没有顶栏：标题和备注直接摆在那儿', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    // 旧弹窗那三个东西都没了。
    expect(find.text('取消'), findsNothing);
    expect(find.text('保存'), findsNothing);
    expect(find.text('清单详情'), findsNothing);

    // 标题和备注都在。
    final title =
        tester.widget<TextField>(find.byKey(const Key('composer_title')));
    expect(title.controller?.text, '买牛奶');
    final notes =
        tester.widget<TextField>(find.byKey(const Key('composer_notes')));
    expect(notes.controller?.text, '要低脂的');

    // 底下那一排齐全，右下角是对勾。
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
  });

  testWidgets('新任务使用设置里的默认提前量', (tester) async {
    usePhoneViewport(tester);
    AppPrefs.defaultReminderMinutes = 10;
    addTearDown(() => AppPrefs.defaultReminderMinutes = 5);
    final saved = await open(tester);

    await tester.enterText(find.byKey(const Key('composer_title')), '写周报');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('composer_save')));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.reminderOffsets, [10]);
  });

  testWidgets('改完直接关掉：改动存下来了', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.enterText(find.byKey(const Key('composer_title')), '买低脂牛奶');
    await tester.pumpAndSettle();

    // 点弹窗外面（遮罩）把它关掉。
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.title, '买低脂牛奶');
  });

  testWidgets('什么都没改就关掉：不写库', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(saved, isEmpty);
  });

  testWidgets('右下角那颗对勾也是保存', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.enterText(find.byKey(const Key('composer_title')), '买低脂牛奶');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('composer_save')));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.title, '买低脂牛奶');
  });

  testWidgets('已有的标签排成一排小片，点一下就删掉', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(
      tester,
      task: const TaskItem(id: 'd2', title: '写周报', tags: ['已有']),
    );

    expect(find.text('已有'), findsOneWidget);

    await tester.tap(find.byKey(const Key('composer_tag_chip_已有')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('composer_save')));
    await tester.pumpAndSettle();

    expect(saved.single.tags, isEmpty);
  });

  testWidgets('删除是一颗灰色小图标，不是一行红字', (tester) async {
    usePhoneViewport(tester);
    await open(tester, onDelete: (scope) {});

    // 以前是一整行红色文字，压在工具栏上面，又大又扎眼。
    expect(find.text('删除任务'), findsNothing);
    expect(find.byKey(const Key('composer_delete')), findsOneWidget);
  });

  testWidgets('删除在底下那一排，和别的按钮并排', (tester) async {
    usePhoneViewport(tester);
    await open(tester, onDelete: (scope) {});

    final delete = tester.getRect(find.byKey(const Key('composer_delete')));
    final tag = tester.getRect(find.byKey(const Key('composer_tag')));
    final title = tester.getRect(find.byKey(const Key('composer_title')));

    // 和其它按钮同一排（同一行底部）。
    expect(delete.center.dy, closeTo(tag.center.dy, 1));
    // 在标题下面：删除是操作，不是内容。
    expect(delete.top, greaterThan(title.bottom));
  });

  testWidgets('点那颗删除图标：先问一句，点了才真删', (tester) async {
    usePhoneViewport(tester);
    final deleted = <DeleteScope>[];
    await open(tester, onDelete: deleted.add);

    await tester.tap(find.byKey(const Key('composer_delete')));
    await tester.pumpAndSettle();

    // 确认弹窗出来了，还没删。
    expect(find.text('删除任务'), findsOneWidget);
    expect(deleted, isEmpty);

    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    expect(deleted, hasLength(1));
  });

  group('采集入口那两枚图标', () {
    setUp(() {
      // AI 配好了才有那两枚图标；不配的话这条断言什么也证明不了。
      AiConfig.current = const AiConfig(
        enabled: true,
        apiKey: 'test-key',
      );
    });

    tearDown(() {
      AiConfig.current = const AiConfig();
    });

    testWidgets('随手记一条的时候：AI 识别和 ⋮ 都在', (tester) async {
      usePhoneViewport(tester);
      await open(tester, captureActions: true);

      expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget,
          reason: 'AI 识别的入口');
      expect(find.byIcon(Icons.more_vert_rounded), findsOneWidget,
          reason: '照片 / 拍照 / 文件的入口');
    });

    testWidgets('右滑编辑已有任务的时候：AI 识别和 ⋮ 都不在', (tester) async {
      usePhoneViewport(tester);
      await open(tester, asEditor: true);

      expect(find.byIcon(Icons.auto_awesome_rounded), findsNothing,
          reason: '改一条已经存在的任务不需要 AI 重新认一遍');
      expect(find.byIcon(Icons.more_vert_rounded), findsNothing,
          reason: '「⋯」是采集用的入口，编辑时不该挂在那儿');
    });
  });

  testWidgets('编辑弹窗占屏幕 1/2 到 2/3，而不是一薄条', (tester) async {
    usePhoneViewport(tester);
    await open(tester, asEditor: true);

    final screen =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    final body = tester.getRect(find.byKey(const Key('composer_sheet_body')));
    // 编辑已有任务时，开始/截止时间也要摆得下；高度落在半屏到三分之二屏。
    expect(body.height, greaterThanOrEqualTo(screen * 0.5 - 1));
    expect(body.height, lessThanOrEqualTo(screen * 2 / 3 + 1));
  });

  testWidgets('编辑时备注一直摆着，不用先按换行把它「召唤」出来', (tester) async {
    usePhoneViewport(tester);
    await open(
      tester,
      task: const TaskItem(id: 'd3', title: '写周报'),
      asEditor: true,
    );

    expect(find.byKey(const Key('composer_notes')), findsOneWidget);
  });
  testWidgets('编辑页时间范围在底部，对勾是两倍宽', (tester) async {
    usePhoneViewport(tester);
    await open(tester, asEditor: true);
    final save = tester.getRect(find.byKey(const Key('composer_save')));
    expect(save.width, closeTo(save.height * 2, 1));
    final start = tester.getRect(
      find.byKey(const ValueKey('composer_start_time')),
    );
    final body = tester.getRect(find.byKey(const Key('composer_sheet_body')));
    expect(start.center.dy, greaterThan(body.center.dy));
  });
  testWidgets('编辑页没有「时间范围」标题；键盘弹起时横线和工具栏上抬、时间范围不跟着跳', (tester) async {
    usePhoneViewport(tester);
    await open(tester, asEditor: true);
    expect(find.text('时间范围'), findsNothing);
    final startFinder = find.byKey(const ValueKey('composer_start_time'));
    final beforeStart = tester.getRect(startFinder);
    final beforeLine = tester.getRect(
      find.byKey(const Key('composer_footer_divider')),
    );
    final beforeSave = tester.getRect(find.byKey(const Key('composer_save')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final afterLine = tester.getRect(
      find.byKey(const Key('composer_footer_divider')),
    );
    final afterSave = tester.getRect(find.byKey(const Key('composer_save')));
    expect(afterLine.top, lessThan(beforeLine.top - 40));
    expect(afterSave.top, lessThan(beforeSave.top - 40));
    // 时间范围在输入时让位；收起键盘后回到原来的位置。
    expect(find.byKey(const ValueKey('composer_start_time')), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    final restoredStart = tester.getRect(
      find.byKey(const ValueKey('composer_start_time')),
    );
    expect(restoredStart.top, closeTo(beforeStart.top, 1));
  });
  testWidgets('编辑页提醒弹窗占整体屏幕的 2/3', (tester) async {
    usePhoneViewport(tester);
    await open(tester, asEditor: true);
    await tester.tap(find.byKey(const Key('composer_reminder')));
    await tester.pumpAndSettle();
    final size = tester.getSize(find.byType(ReminderPickerSheet));
    final screen =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(size.height, closeTo(screen * 2 / 3, 2));
  });
}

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
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/composer_sheet.dart';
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
    List<String> lists = const ['收件箱'],
    Map<String, String> folderIcons = const <String, String>{},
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
                            const TaskItem(id: 'd1', title: '买牛奶', notes: '要低脂的'),
                        lists: lists,
                        folderIcons: folderIcons,
                        onSave: saved.add,
                        onDelete: onDelete,
                      )
                    : ComposerSheet(
                        task: task ??
                            const TaskItem(id: 'd1', title: '买牛奶', notes: '要低脂的'),
                        lists: lists,
                        folderIcons: folderIcons,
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

  testWidgets('编辑弹窗不是一薄条：有一块能写字的高度', (tester) async {
    usePhoneViewport(tester);
    await open(tester, asEditor: true);

    final body = tester.getRect(find.byKey(const Key('composer_sheet_body')));
    // 1200×2600 / dpr 3 = 400×866 逻辑像素。纸至少要有一块能写字的高度，
    // 否则标题和备注挤在屏幕最底下的一小条里。
    expect(body.height, greaterThan(200));
    // 但也不能是一整屏：多出来的高度是落在「写」和「按」之间的空当，
    // 空当过大就成了一个洞。
    expect(body.height, lessThan(400));
  });

  testWidgets('编辑时备注一直摆着，不用先按换行把它「召唤」出来',
      (tester) async {
    usePhoneViewport(tester);
    await open(
      tester,
      task: const TaskItem(id: 'd3', title: '写周报'),
      asEditor: true,
    );

    expect(find.byKey(const Key('composer_notes')), findsOneWidget);
  });

  group('文件夹（清单）选择与智能推荐', () {
    const folders = ['默认文件夹', '工作', '购物', '健身'];

    testWidgets('新建任务没选文件夹：默认落到「默认文件夹」', (tester) async {
      usePhoneViewport(tester);
      final saved = await open(
        tester,
        task: const TaskItem(id: 'n1', title: ''),
        lists: folders,
      );

      final folder = find.byKey(const Key('composer_folder'));
      expect(folder, findsOneWidget);
      expect(
        find.descendant(of: folder, matching: find.text('默认文件夹')),
        findsOneWidget,
      );

      await tester.enterText(
          find.byKey(const Key('composer_title')), '写点东西');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();

      expect(saved.single.listName, '默认文件夹');
    });

    testWidgets('标题含「开会」：推荐并预选「工作」', (tester) async {
      usePhoneViewport(tester);
      final saved = await open(
        tester,
        task: const TaskItem(id: 'n2', title: ''),
        lists: folders,
      );

      await tester.enterText(
          find.byKey(const Key('composer_title')), '下午开会');
      await tester.pumpAndSettle();

      expect(find.text('建议文件夹：工作'), findsOneWidget);
      final folder = find.byKey(const Key('composer_folder'));
      expect(
        find.descendant(of: folder, matching: find.text('工作')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();
      expect(saved.single.listName, '工作');
    });

    testWidgets('标题认不出：不预选，还是默认文件夹', (tester) async {
      usePhoneViewport(tester);
      final saved = await open(
        tester,
        task: const TaskItem(id: 'n3', title: ''),
        lists: folders,
      );

      await tester.enterText(
          find.byKey(const Key('composer_title')), '随便一件事');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('composer_folder_hint')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('composer_folder')),
          matching: find.text('默认文件夹'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();
      expect(saved.single.listName, '默认文件夹');
    });

    testWidgets('打开文件夹选择器：推荐项带「推荐」标；手选后标题不再改它',
        (tester) async {
      usePhoneViewport(tester);
      final saved = await open(
        tester,
        task: const TaskItem(id: 'n4', title: ''),
        lists: folders,
        folderIcons: const {'购物': 'pet'},
      );

      await tester.enterText(
          find.byKey(const Key('composer_title')), '下午开会');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('composer_folder')));
      await tester.pumpAndSettle();

      expect(find.text('选择文件夹'), findsOneWidget);
      expect(find.byKey(const Key('folder_pick_recommended_工作')),
          findsOneWidget);

      await tester.tap(find.byKey(const Key('folder_pick_购物')));
      await tester.pumpAndSettle();

      // 用户自己选了「购物」：标题再怎么变都不替他换。
      await tester.enterText(
          find.byKey(const Key('composer_title')), '下午开会写报告');
      await tester.pumpAndSettle();
      expect(find.text('建议文件夹：工作'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('composer_folder')),
          matching: find.text('购物'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();
      expect(saved.single.listName, '购物');
    });

    testWidgets('编辑已有任务：保留原来的文件夹，不按标题乱改', (tester) async {
      usePhoneViewport(tester);
      final saved = await open(
        tester,
        task: const TaskItem(id: 'e1', title: '下午开会', listName: '购物'),
        lists: folders,
      );

      expect(
        find.descendant(
          of: find.byKey(const Key('composer_folder')),
          matching: find.text('购物'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();
      expect(saved.single.listName, '购物');
    });
  });
}

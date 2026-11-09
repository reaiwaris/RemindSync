/// 清单详情那张纸（走 `showSpringSheet` 这一条路）的两个手势。
///
///  * **点弹窗外面（空白）能关掉**——以前关不掉：路由这一层罩着一整屏
///    `HitTestBehavior.opaque` 的手势，把遮罩上的点击全吃掉了，遮罩永远收不到。
///  * **抓住顶上那条指示条往下滑能关掉**——以前滑不动。
///
/// 这两条是同一个原因的两面：那层整屏手势必须消失，但「把手往下滑」这件事
/// 得在弹窗自己身上留住。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/composer_sheet.dart';
import 'package:remindsync/ui/smart_composer.dart';
import 'package:remindsync/ui/spring_sheet.dart';

void main() {
  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(390 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  /// 打开一张详情纸（和清单里点进去那条路一样），返回存下来的任务列表。
  Future<List<TaskItem>> open(WidgetTester tester) async {
    final saved = <TaskItem>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showSpringSheet<void>(
                context,
                builder: (context) => ComposerSheet(
                  task: const TaskItem(id: 'd1', title: '买牛奶'),
                  lists: const ['收件箱'],
                  onSave: saved.add,
                  showTagChips: true,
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

  testWidgets('点弹窗外面的空白：关掉了', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    expect(find.byKey(const Key('composer_title')), findsOneWidget);

    // 弹窗贴着底边，上面那一大片都是空白。
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('composer_title')), findsNothing);
  });

  testWidgets('点空白关掉：改过的内容照样存下来', (tester) async {
    usePhoneViewport(tester);
    final saved = await open(tester);

    await tester.enterText(find.byKey(const Key('composer_title')), '买低脂牛奶');
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(saved, hasLength(1));
    expect(saved.single.title, '买低脂牛奶');
  });

  testWidgets('抓住顶上那条指示条往下滑：关掉了', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    final handle = find.byType(SheetHandle);
    expect(handle, findsOneWidget);
    final box = tester.getRect(handle);

    // 从把手上往下拖。
    await tester.dragFrom(box.center, const Offset(0, 260));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('composer_title')), findsNothing);
  });

  testWidgets('在标题里往上划：是在选字，不是在拖弹窗', (tester) async {
    usePhoneViewport(tester);
    await open(tester);

    final title = find.byKey(const Key('composer_title'));
    await tester.dragFrom(tester.getCenter(title), const Offset(0, -120));
    await tester.pumpAndSettle();

    // 弹窗还在：标题里的划选不该把整张纸拽走。
    expect(find.byKey(const Key('composer_title')), findsOneWidget);
  });
}

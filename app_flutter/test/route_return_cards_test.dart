/// 返回首页后卡片变成空盒子的回归测试。
///
/// 真因不在数据、也不在 `setState`：`TaskCard` 的 `LayoutBuilder` 在 **layout**
/// 里取 `localToGlobal`（为了撤回粒子记卡片位置）。从设置/搜索页用 Android
/// 预测式返回手势退出时，上一页会被包在 `Transform`/`FractionalTranslation`
/// 里做共享元素转场；卡片 layout 的时候那个祖先还 `NEEDS-LAYOUT`，`localToGlobal`
/// 读它的 size 就抛 `RenderBox was not laid out`。`LayoutBuilder` 捕获异常后
/// 把整张卡换成 `ErrorWidget`，release 下就是 `BrokenCard` 那张空盒子：
/// 数量对、分组计数对、但卡片里什么都没有，而且比正常卡高一点。
///
/// 所以测试必须走**真实的预测式返回手势**（普通 `Navigator.pop` 不包那层
/// Transform，复现不了）。这里用最小的宿主复现：不让 HomeShell 去开 SQLite，
/// 但页面路由和主题都走应用自己的 [buildTheme]。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/lists_and_calendar.dart';
import 'package:remindsync/ui/task_card.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  Future<void> usePhoneViewport(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  List<TaskItem> tasks() {
    final now = DateTime.now();
    return [
      TaskItem(
        id: 'route-card-a',
        title: 'route card A',
        dueAt: DateTime(now.year, now.month, now.day, 23, 59),
      ),
      TaskItem(
        id: 'route-card-b',
        title: 'route card B',
        dueAt: DateTime(now.year, now.month, now.day, 12)
            .add(const Duration(days: 2)),
      ),
    ];
  }

  /// 发送系统预测式返回手势。和 Flutter 自己的预测式返回测试同一条通道。
  Future<void> predictiveBack(WidgetTester tester) async {
    Future<void> send(String method, [Map<String, dynamic>? args]) async {
      final message = const StandardMethodCodec()
          .encodeMethodCall(MethodCall(method, args));
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('flutter/backgesture', message, (_) {});
    }

    await send('startBackGesture', <String, dynamic>{
      'touchOffset': <double>[5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    await tester.pump();
    await send('updateBackGestureProgress', <String, dynamic>{
      'x': 100.0,
      'y': 300.0,
      'progress': 0.35,
      'swipeEdge': 0,
    });
    await tester.pump();
    await send('commitBackGesture');
    await tester.pumpAndSettle();
  }

  Future<void> pushThenPredictiveBack(
      WidgetTester tester, Widget homeContent) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: _Host(child: homeContent),
    ));
    await tester.pumpAndSettle();

    // 推一个和设置/搜索一样的普通 MaterialPageRoute 子页。
    await tester.tap(find.byKey(const ValueKey('open-child-page')));
    await tester.pumpAndSettle();
    expect(find.text('child page'), findsOneWidget);

    await predictiveBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('child page'), findsNothing);
  }

  testWidgets('首页：预测式返回后卡片文字仍然可见', (tester) async {
    await usePhoneViewport(tester);
    await pushThenPredictiveBack(
      tester,
      TodayList(
        tasks: tasks(),
        onComplete: (_, __) {},
        onDelete: (_) {},
        onEdit: (_) {},
      ),
    );

    // 修复前这里拿到的是一堆 RenderErrorBox/BrokenCard：文字找不到。
    expect(tester.takeException(), isNull);
    expect(find.byType(TaskCard), findsWidgets);
    expect(find.text('route card A'), findsWidgets);
    expect(find.text('route card B'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('日历当天清单：预测式返回后卡片文字仍然可见', (tester) async {
    await usePhoneViewport(tester);
    final now = DateTime.now();
    final link = CalendarLink(
      month: DateTime(now.year, now.month, 1),
      selected: DateTime(now.year, now.month, now.day, 23, 59),
    );
    addTearDown(link.dispose);
    await pushThenPredictiveBack(
      tester,
      CalendarScreen(
        part: CalendarPart.day,
        link: link,
        tasks: tasks(),
        onComplete: (_, __, {DateTime? day}) {},
        onDelete: (_) {},
        onEdit: (_, __) {},
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(TaskCard), findsWidgets);
    expect(find.text('route card A'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

/// 最小宿主：一个按钮把子页推上来，下面放要检验的列表。
///
/// 不引入 SQLite；返回时用的路由、主题和自己应用里的设置/搜索页完全一样。
class _Host extends StatelessWidget {
  const _Host({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('open-child-page'),
              onPressed: () {
                Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(
                    body: Center(child: Text('child page')),
                  ),
                ));
              },
              child: const Text('open child page'),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// 新手引导：六页、能翻页、能跳过、走完写入「已看过」，以及设置里的重看入口。
///
/// 真正的首页（HomeShell）要打开 SQLite，测试里起不来，所以这里用一个最小的
/// 宿主：它走和首页完全同一条启动判断 [shouldShowOnboarding] + [runOnboarding]。
/// 被测的是产品里那条路径，只有外壳是假的。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/onboarding.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/app_icons.dart';
import 'package:remindsync/ui/onboarding_guide.dart';
import 'package:remindsync/ui/onboarding_permissions.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    // 每次从「新装、没看过」开始。
    OnboardingGuide.seen = false;
    OnboardingGuide.loaded = false;
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Finder guideNext() => find.byKey(const ValueKey('guide_next'));
  Finder guideSkip() => find.byKey(const ValueKey('guide_skip'));

  Future<void> tapNext(WidgetTester tester) async {
    await tester.tap(guideNext());
    await tester.pumpAndSettle();
  }

  test('六页内容：每页一枚图标、一个标题、2–3 行具体说明', () {
    final pages = onboardingPages();
    expect(pages, hasLength(6));
    for (final page in pages) {
      expect(page.icon, isNotEmpty);
      expect(page.title.trim(), isNotEmpty);
      expect(page.lines.length, inInclusiveRange(2, 3),
          reason: '「${page.title}」的说明行数不在 2–3 行');
      for (final line in page.lines) {
        expect(line.trim(), isNotEmpty);
      }
    }
    // 六页讲的是六件不同的事，不是同一个标题重复六次。
    expect(pages.map((page) => page.title).toSet(), hasLength(6));
    // 内容覆盖用户点名要的六个主题。
    final titles = pages.map((page) => page.title).join('\n');
    expect(titles, contains('离线优先'));
    expect(titles, contains('一句话'));
    expect(titles, contains('逾期'));
    expect(titles, contains('复制'));
    expect(titles, contains('网盘'));
    expect(titles, contains('权限'));
  });

  testWidgets('视觉规格：标题 22、正文 14、主按钮 48 高、图标用卡片圆角',
      (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: OnboardingGuideScreen()));
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(find.text('离线优先的待办，数据在你自己手里'));
    expect(title.style?.fontSize, 22);

    final line = tester.widget<Text>(
      find.text('所有任务先存在这台设备上：没有网络也能新建、勾选和查看。'),
    );
    expect(line.style?.fontSize, 14);

    // 主按钮 48 高。
    expect(
      tester.getSize(find.byKey(const ValueKey('guide_next'))).height,
      48,
    );

    // 大图标 56，装在一块 AppRadius.card 的卡片底上。
    final icon = find.byType(AppIcon).first;
    expect(tester.getSize(icon), const Size(56, 56));
    final iconBox = tester.widget<Container>(
      find.ancestor(of: icon, matching: find.byType(Container)).first,
    );
    expect((iconBox.decoration! as BoxDecoration).borderRadius, AppRadius.card);
  });

  testWidgets('小屏幕（320×568）不溢出，按钮仍然点得到', (tester) async {
    tester.view.physicalSize = const Size(320 * 3, 568 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: OnboardingGuideScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('guide_next')), findsOneWidget);
    expect(find.byKey(const ValueKey('guide_skip')), findsOneWidget);

    // 内容可以滚，但按钮是固定的。
    await tester.tap(find.byKey(const ValueKey('guide_next')));
    await tester.pumpAndSettle();
    expect(find.text('第 2 页，共 6 页'), findsOneWidget);
  });

  testWidgets('新用户首次启动：引导自己出现，六页一步一步走到结束',
      (tester) async {
    usePhoneViewport(tester);
    // 启动路径读过本地状态（main.dart 在建首页之前做的同一件事）。
    await OnboardingGuide.load();
    expect(shouldShowOnboarding, isTrue);

    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();

    // 第一页，指示点也是六个。
    expect(guideNext(), findsOneWidget);
    expect(guideSkip(), findsOneWidget);
    expect(find.text('第 1 页，共 6 页'), findsOneWidget);
    expect(find.text('离线优先的待办，数据在你自己手里'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('guide_dots')),
        matching: find.byType(AnimatedContainer),
      ),
      findsNWidgets(6),
    );

    // 按钮从「下一步」逐步走到最后一页的「开始使用」。
    for (var page = 2; page <= 6; page++) {
      await tapNext(tester);
      expect(find.text('第 $page 页，共 6 页'), findsOneWidget,
          reason: '第 $page 页没有前进');
    }
    expect(find.text('开始使用'), findsOneWidget);
    expect(find.text('下一步'), findsNothing);
    expect(find.text('把权限开齐，提醒才不会被系统掐掉'), findsOneWidget);

    // 再点一次「开始使用」＝结束：引导收起，状态落盘。
    await tapNext(tester);
    expect(guideNext(), findsNothing);
    expect(OnboardingGuide.seen, isTrue);
    expect(await PrefsBackend.read(OnboardingGuide.storageKey), '1');

    // 「再启动一次」：换一棵新树，引导不该再出现。
    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();
    expect(guideNext(), findsNothing);
    expect(shouldShowOnboarding, isFalse);
  });

  testWidgets('最后一页挂的是权限配置面板：除无障碍外全部列出', (tester) async {
    usePhoneViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: OnboardingGuideScreen()));
    await tester.pumpAndSettle();

    // 翻到最后一页。
    for (var i = 0; i < 5; i++) {
      await tapNext(tester);
    }
    expect(find.text('开始使用'), findsOneWidget);
    expect(find.byType(OnboardingPermissionsPanel), findsOneWidget);

    // 面板里逐项列权限（无障碍不在其中）。
    expect(find.text('锁屏显示'), findsOneWidget);
    expect(find.text('悬浮窗'), findsOneWidget);
    expect(find.text('后台弹出界面'), findsOneWidget);
    expect(find.text('发送全屏通知'), findsOneWidget);
    expect(find.text('无障碍服务'), findsNothing);
  });

  testWidgets('左右滑动也能翻页（不只是按按钮）', (tester) async {
    usePhoneViewport(tester);
    await OnboardingGuide.load();

    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();
    expect(find.text('第 1 页，共 6 页'), findsOneWidget);

    // 往左滑 = 下一页。
    await tester.drag(
      find.byKey(const ValueKey('guide_pages')),
      const Offset(-320, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 2 页，共 6 页'), findsOneWidget);

    // 往右滑 = 上一页。
    await tester.drag(
      find.byKey(const ValueKey('guide_pages')),
      const Offset(320, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 1 页，共 6 页'), findsOneWidget);
  });

  testWidgets('点「跳过」：当时就关掉，之后再启动不再出现', (tester) async {
    usePhoneViewport(tester);
    await OnboardingGuide.load();

    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();
    expect(guideSkip(), findsOneWidget);

    await tester.tap(guideSkip());
    await tester.pumpAndSettle();

    expect(guideNext(), findsNothing);
    expect(OnboardingGuide.seen, isTrue);
    expect(await PrefsBackend.read(OnboardingGuide.storageKey), '1');

    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();
    expect(guideNext(), findsNothing);
  });

  testWidgets('设置里的「重新观看引导」会回调，重置之后引导再次出现',
      (tester) async {
    usePhoneViewport(tester);
    await OnboardingGuide.load();
    await OnboardingGuide.markSeen();

    // 已经看过：启动不弹。
    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();
    expect(guideNext(), findsNothing);

    // 设置页里的那一行：点它要真的调到外层（首页负责收页面 + 重播）。
    var replayTaps = 0;
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(
        onOpenData: () {},
        taskCount: 0,
        openCount: 0,
        overdueCount: 0,
        notificationsAllowed: true,
        exactAlarmAllowed: true,
        onReplayGuide: () => replayTaps++,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('关于'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('重新观看引导'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新观看引导'));
    await tester.pumpAndSettle();
    expect(replayTaps, 1);

    // 首页的 _replayGuide 做的就是这两步：清掉「看过」+ 再弹一遍。
    await OnboardingGuide.reset();
    expect(shouldShowOnboarding, isTrue);
    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();
    expect(guideNext(), findsOneWidget);
    expect(find.text('第 1 页，共 6 页'), findsOneWidget);
  });

  test('没读过本地状态时不要自动弹（否则老用户每次启动都会被挡一下）', () {
    OnboardingGuide.seen = false;
    OnboardingGuide.loaded = false;
    expect(shouldShowOnboarding, isFalse);
  });

  testWidgets('按系统返回键离开也算看过，下次启动不再出现', (tester) async {
    usePhoneViewport(tester);
    await OnboardingGuide.load();

    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();
    expect(guideNext(), findsOneWidget);

    final popped = await tester.binding.handlePopRoute();
    expect(popped, isTrue);
    await tester.pumpAndSettle();

    expect(guideNext(), findsNothing);
    expect(OnboardingGuide.seen, isTrue);
  });
}

/// 最小的「首页」：和 HomeShell._maybeStartGuide 同一套判断，同一个入口。
class _GuideHost extends StatefulWidget {
  const _GuideHost();

  @override
  State<_GuideHost> createState() => _GuideHostState();
}

class _GuideHostState extends State<_GuideHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !shouldShowOnboarding) return;
      unawaited(runOnboarding(context));
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: Text('首页')),
    );
  }
}

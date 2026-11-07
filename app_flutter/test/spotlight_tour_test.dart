/// 聚光灯引导：首次启动出现、跳过之后不再自动出现、设置里能重看，
/// 以及「五步、逐步前进到结束」。
///
/// 真正的首页（HomeShell）要打开 SQLite，测试里起不来，所以这里用一个最小的
/// 宿主：它挂的是**真的**底部栏（[TabBarFloating]）、真的齿轮按钮，并且走和首页
/// 完全同一条启动判断 [shouldShowOnboarding] + [runOnboarding]。也就是说，被
/// 测的是产品里那条路径，只有外壳是假的。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/onboarding.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/home_shell.dart';
import 'package:remindsync/ui/settings_screen.dart';
import 'package:remindsync/ui/spotlight_tour.dart';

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
    // 底部栏样式是全局静态值，别的测试改过会漏进来。
    AppPrefs.floatingTabBar = false;
    AppPrefs.floatingBarRadius = 24;
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  /// 已经启动过一次、而且看过引导。
  Future<void> previouslySeen() async {
    await OnboardingGuide.load();
    await OnboardingGuide.markSeen();
    expect(OnboardingGuide.seen, isTrue);
  }

  Finder guideNext() => find.byKey(const ValueKey('guide_next'));
  Finder guideSkip() => find.byKey(const ValueKey('guide_skip'));

  /// 一共推进到下一张卡片，返回这次之后的进度标签。
  Future<void> tapNext(WidgetTester tester) async {
    await tester.tap(guideNext());
    await tester.pumpAndSettle();
  }

  testWidgets('新用户首次启动：引导自己出现，五步一步一步走到结束',
      (tester) async {
    usePhoneViewport(tester);
    // 启动路径读过本地状态（main.dart 在建首页之前做的同一件事）。
    await OnboardingGuide.load();
    expect(shouldShowOnboarding, isTrue);

    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();

    // 第一步：今日。
    expect(guideNext(), findsOneWidget);
    expect(guideSkip(), findsOneWidget);
    expect(find.textContaining('1/5'), findsOneWidget);
    expect(find.textContaining('今日'), findsWidgets);

    // 逐步前进：2/5、3/5、4/5、5/5。
    for (var step = 2; step <= 5; step++) {
      await tapNext(tester);
      expect(find.textContaining('$step/5'), findsOneWidget,
          reason: '第 $step 步没有前进');
    }
    // 最后一步说的是「设置 → 同步」。
    expect(find.textContaining('设置 → 同步'), findsOneWidget);

    // 再点一次「下一步」＝结束：遮罩收起，状态落盘。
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

    await tester.pumpWidget(const MaterialApp(home: _GuideHost()));
    await tester.pumpAndSettle();
    expect(guideNext(), findsNothing);
  });

  testWidgets('设置里的「重新观看引导」会回调，重置之后引导再次出现',
      (tester) async {
    usePhoneViewport(tester);
    await previouslySeen();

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
    // 设置页比一屏长（「权限」「关于」都在下面），先把「关于」滚进来再点。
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
    expect(find.textContaining('1/5'), findsOneWidget);
  });

  testWidgets('定位不到的步骤会被跳过，不会崩也不会卡住', (tester) async {
    usePhoneViewport(tester);
    await OnboardingGuide.load();

    // 第 6 步挂在一颗从来没挂到树上的 key 上。
    final ghost = GlobalKey(debugLabel: 'ghost');
    await tester.pumpWidget(MaterialApp(home: _GuideHost(extra: ghost)));
    await tester.pumpAndSettle();

    // 总数还是 5：幽灵那一步在定位阶段就被丢掉了。
    expect(find.textContaining('1/5'), findsOneWidget);
    expect(find.textContaining('幽灵'), findsNothing);

    for (var step = 2; step <= 5; step++) {
      await tapNext(tester);
      expect(find.textContaining('$step/5'), findsOneWidget);
    }
    await tapNext(tester);
    expect(guideNext(), findsNothing);
  });

  test('没读过本地状态时不要自动弹（否则老用户每次启动都会被挡一下）', () {
    OnboardingGuide.seen = false;
    OnboardingGuide.loaded = false;
    expect(shouldShowOnboarding, isFalse);
  });
}

/// 最小的「首页」：真的底部栏、真的齿轮按钮，别的什么都没有。
class _GuideHost extends StatefulWidget {
  const _GuideHost({this.extra});

  /// 额外塞一个定位不到的步骤，用来验证「跳过缺失步骤」。
  final GlobalKey? extra;

  @override
  State<_GuideHost> createState() => _GuideHostState();
}

class _GuideHostState extends State<_GuideHost> {
  final GlobalKey _today = GlobalKey(debugLabel: 'host-today');
  final GlobalKey _add = GlobalKey(debugLabel: 'host-add');
  final GlobalKey _lists = GlobalKey(debugLabel: 'host-lists');
  final GlobalKey _calendar = GlobalKey(debugLabel: 'host-calendar');
  final GlobalKey _settings = GlobalKey(debugLabel: 'host-settings');

  @override
  void initState() {
    super.initState();
    // 和 HomeShell._maybeStartGuide 同一套判断，同一个入口。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !shouldShowOnboarding) return;
      unawaited(runOnboarding(context, steps: _steps()));
    });
  }

  List<SpotlightStep> _steps() => [
        SpotlightStep(title: '今日', body: '今天到期的任务。', target: _today),
        SpotlightStep(
          title: '快速添加',
          body: '点这里加任务。',
          target: _add,
          holePadding: 8,
          circle: true,
        ),
        SpotlightStep(title: '清单', body: '按标签分组。', target: _lists),
        SpotlightStep(title: '日历', body: '按月看安排。', target: _calendar),
        SpotlightStep(
          title: '设置 → 同步',
          body: '在设置里填网盘，就能多设备同步。',
          target: _settings,
        ),
        if (widget.extra != null)
          SpotlightStep(
            title: '幽灵',
            body: '这一步的目标根本不在树上。',
            target: widget.extra!,
          ),
      ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: IconButton(
            key: _settings,
            onPressed: () {},
            icon: const Icon(Icons.settings),
          ),
        ),
      ),
      bottomNavigationBar: TabBarFloating(
        index: 0,
        onSelect: (_) {},
        onAdd: () {},
        todayKey: _today,
        listsKey: _lists,
        calendarKey: _calendar,
        addKey: _add,
      ),
    );
  }
}

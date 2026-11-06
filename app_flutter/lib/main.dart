import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/appearance_access.dart';
import 'data/license.dart';
import 'data/onboarding.dart';
import 'data/preferences.dart';
import 'data/quick_add_bridge.dart';
import 'l10n/app_locale.dart';
import 'data/task_store.dart';
import 'model/task.dart';
import 'ui/boot_screen.dart';
import 'ui/background.dart';
import 'ui/home_shell.dart';
import 'ui/spring_sheet.dart';
import 'ui/theme.dart';
// 后台及时同步的独立入口。和下面 [strongReminderMain] 同理：这个 import 是
// 「让入口可达」的一部分，不是顺手引用。
import 'background_sync_main.dart';
import 'sync/background_sync_work.dart';
// 锁屏强提醒的独立入口。这里的 import 不是「顺便引一下」：Flutter 只把从本文件
// 可达的代码编进 kernel / AOT 快照，少了它，那个入口在包里根本不存在（见下面
// [strongReminderMain]）。
import 'strong_reminder_main.dart';

/// 后台及时同步的**独立 Dart 入口**。
///
/// Android 侧 `SyncCheckWorker`（WorkManager 每 15 分钟一次）起一个 headless
/// `FlutterEngine`，用 `DartExecutor.DartEntrypoint` 指定执行这个函数，而不是
/// `main()`。它只做一件事：读同步配置，发一个 `GET manifest.bin`，发现远端变了
/// 才跑一轮完整同步，然后把结果报回原生（见 `background_sync_main.dart`）。
///
/// ## 为什么这个函数必须写在这里
///
/// 和 [strongReminderMain] 同一个坑：引擎按 **root library**（`lib/main.dart`）
/// 去找入口名。函数挪去别的文件，debug 下可能还能跑，release 的 AOT 包里会直接
/// 找不到——真机表现就是后台永远不同步，而 `flutter analyze` / `flutter test` /
/// `flutter build apk` 全都不会报错。实现放在 `background_sync_main.dart`，这里
/// 只留名字，并且由本文件 import 进来保证可达。
///
/// `@pragma('vm:entry-point')` 不能删：它没有 Dart 调用者，没有这个标记会被 AOT
/// 当成死代码裁掉。名字必须与 `SyncCheckWorker.DART_ENTRYPOINT` 逐字一致。
@pragma('vm:entry-point')
void backgroundSyncMain() => unawaited(runBackgroundSync());

/// 锁屏强提醒的**独立 Dart 入口**。
///
/// 原生 `StrongReminderFlutterActivity` 用 `getDartEntrypointFunctionName()` 让引擎
/// 执行这个函数，而不是 `main()`：它只建提醒页那一棵 widget 树，不打开任务库、
/// 不注册首页路由，所以锁屏亮屏时不会露出主界面。
///
/// ## 为什么这个函数必须写在这里
///
/// 引擎是按 **root library**（也就是编译入口这个文件）去找入口函数名的；函数挪到
/// 别的文件里，debug 下可能还能跑，release 的 AOT 包里会直接找不到它——真机表现
/// 就是锁屏页一片黑，而 `flutter analyze` / `flutter test` / `flutter build apk`
/// 全都不会报错。实现放在 `strong_reminder_main.dart`，这里只留名字。
///
/// `@pragma('vm:entry-point')` 不能删：它没有任何 Dart 调用者，没有这个标记会被
/// AOT 当成死代码裁掉。
@pragma('vm:entry-point')
void strongReminderMain() => runStrongReminderApp();

/// RemindSync, the Flutter client.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
  ));

  // 第一帧先出来。
  //
  // 以前这里把要等的事情（打开数据库、初始化通知插件、申请权限）全都放在
  // runApp 之前做。系统会一直显示启动图（Android 12 之后就是那个放大的应用
  // 图标），直到有一步不回来为止——用户看到的就是「应用打不开、卡在启动
  // 页面」，既不知道卡在哪一步，也没有重试的机会。
  //
  // 现在由 [BootScreen] 接手：界面立刻出来，每一步都写在屏幕上，卡住了看得见，
  // 还能重试。权限一律等界面出来之后再问（见 HomeShell），通知插件的初始化
  // 放在后台。
  runApp(const _Bootstrap());
}

/// 启动的那一小段：先把 [BootScreen] 摆出来，数据库打开了再换成真正的应用。
class _Bootstrap extends StatefulWidget {
  const _Bootstrap();

  @override
  State<_Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<_Bootstrap> {
  TaskStore? _store;

  /// 主题与圆角，启动图还在屏幕上时就读好。
  ///
  /// 不在 runApp 之前 await：那会让白屏时间变长（启动图都出不来）。
  /// 但要在应用构建之前拿到值，否则第一帧用默认值、之后才纠正，用户看到
  /// 的是「主题没记住」。
  ThemeMode _themeMode = ThemeMode.system;
  double _radius = 8;

  /// 数据库打开后把偏好后端换过去，再读回主题与圆角。
  ///
  /// 为什么不只依赖 shared_preferences：某些 ROM 上它的原生插件会抛
  /// NoSuchMethodError（「关于 → 本地偏好」那行就是它），于是设置永远存不住。
  /// 数据库一直是可用的，用它兜底最稳。
  Future<void> _loadPrefs(TaskStore store) async {
    PrefsBackend.useDatabase(
      read: store.getMetaString,
      write: store.setMetaString,
    );
    // 激活码必须**在 useDatabase 之后**读：它存在应用的 meta 表里，
    // 提前读会落到 shared_preferences（那台机器上不可用），于是「激活过，
    // 杀掉应用又变回未激活」。
    //
    // 这里 await：授权状态决定首次构建的是「用户的外观」还是「降级后的默认
    // 外观」，也决定已排程的强提醒按哪种通知发。晚一步读出来，用户会先看到
    // 一帧自己的外观、再闪回默认，强提醒也会先按强提醒排一遍。
    await LicenseStore.instance.load();
    await AppBackground.instance.load();
    await PriorityColors.load();
    await loadLocale();
    // 聚光灯引导看没看过。必须在建首页之前读出来：晚一步，老用户会先被引导
    // 挡一下、再被收回去。
    await OnboardingGuide.load();
    // 底部栏样式：true = 悬浮。圆角数字也要一起读回来，否则「悬浮 + 调过
    // 圆角」重启后圆角又被默认 24 覆盖。
    AppPrefs.floatingTabBar =
        await PrefsBackend.read('floating_tab_bar') == '1';
    await AppPrefs.loadFloatingBarRadius();
    // 这几项以前只在设置页写、启动时不读，所以「信息密度 / 动画 / 震动」
    // 重启就回到默认值。这里统一读回来。
    AppPrefs.compact = await PrefsBackend.read('compact') == '1';
    AppPrefs.clipboardQuickAdd =
        (await PrefsBackend.read('clipboard_quick_add')) != '0';
    await QuickAddBridge.setEnabled(AppPrefs.clipboardQuickAdd);
    // 悬浮卡在原生侧绘制，文案要跟着应用语言走。
    AppPrefs.clipSourceInput =
        (await PrefsBackend.read('clip_src_input')) != '0';
    AppPrefs.clipSourceCopy = (await PrefsBackend.read('clip_src_copy')) != '0';
    AppPrefs.clipSourceScreen =
        (await PrefsBackend.read('clip_src_screen')) == '1';
    await QuickAddBridge.setSources(
      input: AppPrefs.clipSourceInput,
      copy: AppPrefs.clipSourceCopy,
      screen: AppPrefs.clipSourceScreen,
    );
    await QuickAddBridge.syncLabels({
      'add': tr('添加'),
      'title': tr('要加进清单吗'),
    });
    AppPrefs.motionEnabled =
        (await PrefsBackend.read('motion_enabled')) != '0';
    AppPrefs.hapticsEnabled =
        (await PrefsBackend.read('haptics_enabled')) != '0';
    // 「及时同步」：默认开（读不到就是开）。前台调度器读这个值决定要不要每 8 分钟
    // 看一眼网盘索引；后台那份 15 分钟的检查由 WorkManager 排。
    AppPrefs.timelySync = (await PrefsBackend.read('timely_sync')) != '0';
    // 把开关交给原生：后台周期任务在 `MainActivity.onCreate` 里按持久化的值排，
    // 这里再对齐一次，覆盖「用户上次是在设置里关掉、而原生侧还没收到」的情况。
    unawaited(BackgroundSyncWork.setEnabled(AppPrefs.timelySync));
    AppPrefs.weekStartsOnMonday =
        (await PrefsBackend.read('week_starts_monday')) != '0';
    final theme = await PrefsBackend.read('theme_mode');
    final radius = await PrefsBackend.read('radius');
    final mode = themeModeFromPrefs(theme);
    final value = double.tryParse(radius ?? '') ?? 8;
    // 存的是用户选的值；界面用哪个由授权状态决定（降级 → 默认 8）。
    AppPrefs.radius = value;
    // 关键：同时推给全局 notifier。
    //
    // 只写 _themeMode 是不够的——应用可能已经用默认值构建过了，
    // RemindSyncApp 的 initialThemeMode 不会再读第二次。notifier 是活的，
    // 推过去之后已在运行的界面会立刻跟上。
    appThemeMode.value = mode;
    AppearanceAccess.apply();
    final effectiveRadius = AppearanceAccess.radius;
    if (!mounted) return;
    setState(() {
      _themeMode = mode;
      _radius = effectiveRadius;
    });
  }

  /// 第几次尝试。换个 key 就等于重开一次启动流程。
  int _attempt = 0;

  @override
  Widget build(BuildContext context) {
    final store = _store;
    if (store == null) {
      return BootScreen(
        key: ValueKey(_attempt),
        onReady: (ready) async {
          // 先读完偏好再构建应用：先构建就要用默认值跑一次 initState，
          // 之后即便读到真值也不会被重新采用。
          await _loadPrefs(ready);
          if (!mounted) return;
          setState(() => _store = ready);
        },
        onRetry: () => setState(() => _attempt += 1),
      );
    }
    // 主题和圆角在**进入应用之前**就读好：不像以前那样等 initState 里的
    // 异步读取，避免了「第一帧是默认值、之后才纠正」的闪烁，也避免用户在
    // 设置里刚改的值被后来的加载覆盖。
    return RemindSyncApp(
      store: store,
      initialThemeMode: _themeMode,
      initialRadius: _radius,
    );
  }
}

class RemindSyncApp extends StatefulWidget {
  const RemindSyncApp({
    super.key,
    required this.store,
    required this.initialThemeMode,
    required this.initialRadius,
  });

  final TaskStore store;
  final ThemeMode initialThemeMode;
  final double initialRadius;

  @override
  State<RemindSyncApp> createState() => _RemindSyncAppState();
}

class _RemindSyncAppState extends State<RemindSyncApp>
    with WidgetsBindingObserver {
  // 主题以全局 notifier 为准：设置页改它就变，不需要经过任何回调链。
  ThemeMode _mode = appThemeMode.value;
  Locale _locale = const Locale('zh', 'CN');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Read the saved language *and* theme.
    //
    // 主题以前只存在内存里：切成深色、杀掉应用再打开，就又回到「跟随系统」。
    // 用户看到的现象就是「主题切换没保存」。
    AppRadius.base = widget.initialRadius;
    // 方向按设备来：
    //  · 手机：只竖屏（横屏排版这一版不做）
    //  · 平板：只横屏（竖屏两列会把卡片挤成一团，竖屏统一走手机那套）
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final logical = view.physicalSize / view.devicePixelRatio;
    final isTablet = logical.shortestSide >= 600;
    SystemChrome.setPreferredOrientations(
      isTablet
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [
              DeviceOrientation.portraitUp,
              DeviceOrientation.portraitDown,
            ],
    );
    appRadius.value = widget.initialRadius;
    _mode = widget.initialThemeMode;
    appThemeMode.value = widget.initialThemeMode;
    appThemeMode.addListener(_onThemeChanged);
    appRadius.addListener(_onRadiusChanged);
    // 激活 / 退出激活之后：外观的生效值要跟着换，整棵树重画一次。
    LicenseStore.instance.addListener(_onLicenseChanged);
    SharedPreferences.getInstance().then((prefs) {
      final lang = prefs.getString('locale_lang') ?? 'zh';
      if (!mounted) return;
      setState(() {
        _locale = lang == 'en' ? const Locale('en') : const Locale('zh', 'CN');
      });
    });

    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    _platformBrightness.value = dispatcher.platformBrightness;
    dispatcher.onPlatformBrightnessChanged = () {
      _platformBrightness.value = dispatcher.platformBrightness;
    };
  }

  @override
  void dispose() {
    appThemeMode.removeListener(_onThemeChanged);
    appRadius.removeListener(_onRadiusChanged);
    LicenseStore.instance.removeListener(_onLicenseChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 退到后台再落一次盘：切完主题立刻把应用划掉时，那一次异步写入可能还没完成。
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      // 退到后台时统一落一次盘：主题 + 圆角。
      _persistThemeMode(appThemeMode.value);
      _persistRadius(AppRadius.base);
    }
  }

  /// notifier 变了就重画；同一棵树全部用新颜色/新圆角重建。
  void _onThemeChanged() {
    if (!mounted) return;
    setState(() => _mode = appThemeMode.value);
    _persistThemeMode(appThemeMode.value);
  }

  void _onRadiusChanged() {
    if (!mounted) return;
    setState(() => AppRadius.base = appRadius.value);
  }

  /// 授权状态变了（读完了 / 激活了 / 退出了）：外观回到用户那一套，或退回默认。
  ///
  /// [AppearanceAccess.apply] 只改「生效值」：用户的圆角、密度、底部栏、
  /// 背景、优先级颜色在本地一个都没动，所以激活后不需要用户重新设置。
  void _onLicenseChanged() {
    AppearanceAccess.apply();
    AppBackground.instance.refresh();
    if (!mounted) return;
    setState(() {});
  }

  /// 把主题写进本地：下次启动读回来。
  Future<void> _persistThemeMode(ThemeMode mode) async {
    final label = _labelFor(mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('theme_mode', label);
    } catch (error) {
      debugPrint('save theme failed: $error');
    }
  }

  /// 圆角写进本地。
  Future<void> _persistRadius(double value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('radius', value);
    } catch (error) {
      debugPrint('save radius failed: $error');
    }
  }

  void _setThemeMode(ThemeMode mode) {
    if (mode == appThemeMode.value) {
      // 同一个模式再点一次：仍然写一次盘，避免用户点了但上一次写盘丢了。
      _persistThemeMode(mode);
      return;
    }
    appThemeMode.value = mode;
    final label = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    // 存下来：下次打开还是这一个。
    void_applyPreference(label);
  }

  String _labelFor(ThemeMode mode) => prefsValueForMode(mode);

  Future<void> void_applyPreference(String label) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('theme_mode', label);
    } catch (error) {
      debugPrint('save theme failed: $error');
    }
  }

  /// Save the chosen locale and restart the app so all widgets pick it up.
  Future<void> _setLocale(Locale l) async {
    if (l == _locale) return;
    setState(() => _locale = l);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('locale_lang', l.languageCode == 'zh' ? 'zh' : 'en');
  }

  @override
  Widget build(BuildContext context) {
    final effective = switch (_mode) {
      ThemeMode.dark => Brightness.dark,
      ThemeMode.light => Brightness.light,
      ThemeMode.system => _platformBrightness.value,
    };
    AppColors.applyBrightness(effective);

    return MaterialApp(
      title: 'RemindSync',
      // 根底色透明：真正画背景的是 BackgroundLayer，别让 MaterialApp 先铺一层。
      color: Colors.transparent,
      debugShowCheckedModeBanner: false,
      // 跟随 appLocale（「跟随系统」时是解析后的语言）：这样日期/时间选择器
      // 这些由 Flutter 提供的组件也会一起换语言，而不是固定中文。
      locale: resolveLocale(appLocale.value) == AppLocale.en
          ? const Locale('en')
          : const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: _mode,
      // builder 里垫一层背景：设置页、详情页也在同一张背景之上。
      builder: (context, child) => BackgroundLayer(
        child: Theme(
          // 所有 Scaffold 的底色改成透明：新页面压上来时不会先画一层黑/白
          // 再等背景图，切换看起来就是「直接就是背景」。
          data: Theme.of(context).copyWith(
            scaffoldBackgroundColor: Colors.transparent,
            canvasColor: Colors.transparent,
          ),
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      home: LocaleScope(
        child: SpringBackground(
        child: HomeShell(
        // key 绑在生效的明暗上：切换主题时整棵树重建一次，所有读 AppColors 的
        // 组件都会用新颜色重画。没有这一步，MaterialApp 变了、子树里那些静态
        // 取色的组件却可能不重建，看起来就是「点了没反应」。
        key: ValueKey(effective.name),
        store: widget.store,
        initialTasks: demoTasks,
        themeMode: _mode,
        onThemeMode: _setThemeMode,
          onLocaleChange: _setLocale,
        ),
        ),
      ),
    );
  }
}

final ValueNotifier<Brightness> _platformBrightness =
    ValueNotifier(Brightness.light);

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/preferences.dart';
import 'data/strong_vibration.dart';
import 'data/theme_preference.dart';
import 'l10n/app_locale.dart';
import 'model/task.dart';
import 'ui/strong_reminder_screen.dart';
import 'ui/theme.dart';

/// 锁屏强提醒的**独立 Flutter 入口**。
///
/// 由原生 [StrongReminderFlutterActivity]（`android/.../StrongReminderFlutterActivity.kt`）
/// 用 `getDartEntrypointFunctionName()` 指定执行，**不会**走 `main()`：
///
///  * 这里只构建提醒页这一棵 widget 树，不注册主界面路由，也不打开任务数据库；
///  * 所以锁屏亮屏时看到的就是应用原本那个强提醒页（同样的视觉、上滑关闭、
///    右滑完成、稍后几分钟），下面不会露出任务列表；
///  * 标题 / 时间 / 任务 id 由原生通过 [MethodChannel] 传进来。
///
/// ## 主题怎么进来
///
/// 这是一个**独立的 Flutter 引擎**：主应用里那些全局变量（`appThemeMode`、
/// `AppColors.applyBrightness`）在这里全是初值。所以不能「读主应用的内存」，
/// 只能读**存储**——[ThemePreference.load] 读的就是主应用每次改主题时写下的
/// 那一个 key（`theme_mode`），读到什么就把它交给 `MaterialApp.themeMode`。
/// 两边的唯一口径就是 [ThemePreference]；这里没有第二份状态。
///
/// 为什么不用 Intent extra 带过来：全屏 Intent 是**排闹钟的时候**就建好的
/// （见 `StrongAlarm.kt`），用户之后改了主题也不会重建它，等闹钟响时那个 extra
/// 已经是旧值。存储是响的那一刻读的，永远是最新的一档。
///
/// 函数名与 `StrongReminderFlutterActivity.DART_ENTRYPOINT` 必须保持一致。
///
/// **真正的入口函数在 `lib/main.dart`**（`strongReminderMain()`），由它转调这里：
/// 引擎是按 root library（编译入口 `main.dart`）去找入口函数名的，这个函数放在
/// 这里不要紧，因为它有静态调用者；但入口那个名字必须留在 `main.dart`。
Future<void> runStrongReminderApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  /// 语言也要在 `runApp` 之前读好。
  ///
  /// 这是**另一个 Flutter 引擎**：主应用里 `appLocale` 只是进程内存中的一个
  /// `ValueNotifier`，这里拿到的是它的初始值（简体中文）。于是锁屏强提醒页
  /// 不管用户在设置里选了哪门语言，页面上永远是中文——`tr()` 本身没坏，是
  /// 没人告诉它现在是哪门语言。和主题、震动节奏一样，语言也只从存储里读
  /// （同一个 `locale` key）。
  await loadLocale();
  // 主题必须在 runApp 之前读到：晚一步，第一帧就是默认的「跟随系统」，
  // 用户会先看到一帧别的明暗再跳回来。
  final themeMode = await ThemePreference.load();
  // 信息密度也是同一份偏好（紧凑模式在锁屏页上只是把圆钮 / 轨道收小一档）。
  AppPrefs.compact = await PrefsBackend.read('compact') == '1';
  // 震动节奏同样要在 runApp 之前读好：提醒页一出现就开始震，而那一页的
  // `initState` 是同步的，等不到一次异步读取。读的就是用户在「外观」里
  // 选的那一档（和主应用是同一份偏好）。
  await StrongVibrationPreference.load();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(StrongReminderLockApp(themeMode: themeMode));
}

/// 原生通道：取提醒内容（`getData`）、报动作（`complete` / `snooze`）。
const MethodChannel _pageChannel = MethodChannel('app.remindsync/strong');

/// 锁屏提醒页的外壳。抽成公开类是为了让 widget 测试能直接 pump 它。
class StrongReminderLockApp extends StatelessWidget {
  const StrongReminderLockApp({super.key, this.themeMode = ThemeMode.system});

  /// 从 [ThemePreference] 读到的那一档。测试可以显式传。
  final ThemeMode themeMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      // 浅色 / 深色两套都给，`themeMode` 决定用哪一套：「跟随系统」时由 Flutter
      // 自己按系统亮度选，和主应用规则一致。
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: themeMode,
      home: const _StrongReminderHost(),
    );
  }
}

class _StrongReminderHost extends StatefulWidget {
  const _StrongReminderHost();

  @override
  State<_StrongReminderHost> createState() => _StrongReminderHostState();
}

class _StrongReminderHostState extends State<_StrongReminderHost> {
  Map<String, dynamic>? _data;

  /// 原生带来的优先级名（'high' / 'medium' / 'low' / 'none'）。
  static Priority _priorityOf(Object? raw) {
    switch (raw) {
      case 'high':
        return Priority.high;
      case 'medium':
        return Priority.medium;
      case 'low':
        return Priority.low;
      default:
        return Priority.none;
    }
  }

  /// 原生带来的优先级颜色（`#RRGGBB`）。不是合法颜色就当没有。
  static Color? _colorOf(Object? raw) {
    if (raw is! String) return null;
    final text = raw.trim();
    if (!text.startsWith('#') || text.length != 7) return null;
    final value = int.tryParse(text.substring(1), radix: 16);
    if (value == null) return null;
    return Color(0xFF000000 | value);
  }

  @override
  void initState() {
    super.initState();
    _pageChannel.setMethodCallHandler(_handleNativeCall);
    _load();
  }

  @override
  void dispose() {
    _pageChannel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data =
          await _pageChannel.invokeMapMethod<String, dynamic>('getData');
      if (!mounted) return;
      setState(() => _data = data ?? <String, dynamic>{});
    } on Object {
      // 通道失败也要给用户一个能关掉的页面，别留一片黑屏。
      if (!mounted) return;
      setState(() => _data = <String, dynamic>{'title': tr('强提醒')});
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'update') {
      final arguments = call.arguments;
      if (arguments is Map && mounted) {
        setState(() => _data = Map<String, dynamic>.from(arguments));
      }
    }
    return null;
  }

  /// 这一页自己画到状态栏 / 手势区下面：图标明暗跟着页面明暗走。
  void _applySystemChrome(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      systemNavigationBarIconBrightness:
          dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    _applySystemChrome(brightness);
    final palette = StrongReminderPalette.of(
      brightness,
      dense: AppPrefs.compact,
    );
    final data = _data;
    if (data == null) {
      // 首帧就是这一页的底色（和原生窗口底色同一档），引擎起来前不会先闪一帧黑。
      return ColoredBox(color: palette.background);
    }
    final dueMillis = (data['dueAt'] as num?)?.toInt() ?? 0;
    final title = (data['title'] as String?)?.trim() ?? '';
    // 优先级：原生在排闹钟那一刻就带过来了（响的时候 Dart 不在了，问不到）。
    final priority = _priorityOf(data['priority']);
    // 颜色同理：这个独立引擎读不到用户在外观里改过的优先级配色，
    // 只能把颜色本身带过来——不然标题上方那条线永远是一档灰。
    final priorityColor = _colorOf(data['priorityColor']);
    final task = TaskItem(
      id: (data['taskId'] as String?) ?? '',
      title: title.isEmpty ? tr('强提醒') : title,
      dueAt:
          dueMillis > 0 ? DateTime.fromMillisecondsSinceEpoch(dueMillis) : null,
      priority: priority,
      strongReminder: true,
    );
    return StrongReminderScreen(
      // key 跟着「任务 + 这一轮的时刻」走：又响一次（原生那边 singleTop 会复用
      // 同一个页面）时换掉整个 State——自动关闭的倒计时重新从 5 分钟开始，
      // 用户不会被上一轮剩下的时间截断。
      key: ValueKey<String>('strong-${task.id}-$dueMillis'),
      task: task,
      priorityColor: priorityColor,
      onComplete: () async {
        await _pageChannel.invokeMethod<void>('complete').catchError((_) {});
      },
      onSnooze: (minutes) async {
        // 原生侧**立刻**把下一次闹钟排上，再回答 true/false；这里只把结果交给
        // 页面去显示「已稍后 5 分钟」。以前只入队、等主应用启动才重排，锁屏
        // 场景下用户不会打开应用，于是 5 分钟后什么都不会发生。
        try {
          final scheduled = await _pageChannel.invokeMethod<bool>(
            'snooze',
            {'minutes': minutes},
          );
          return scheduled ?? false;
        } on Object {
          return false;
        }
      },
    );
  }
}

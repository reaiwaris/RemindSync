import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
///    右滑完成、稍后 5 分钟），下面不会露出任务列表；
///  * 标题 / 时间 / 任务 id 由原生通过 [MethodChannel] 传进来，页面上的动作也由
///    原生写进 `strong_actions.json`，等应用下次启动 / 回到前台再执行。
///
/// 函数名与 `StrongReminderFlutterActivity.DART_ENTRYPOINT` 必须保持一致。
///
/// **真正的入口函数在 `lib/main.dart`**（`strongReminderMain()`），由它转调这里：
/// 引擎是按 root library（编译入口 `main.dart`）去找入口函数名的，这个函数放在
/// 这里不要紧，因为它有静态调用者；但入口那个名字必须留在 `main.dart`。
void runStrongReminderApp() {
  WidgetsFlutterBinding.ensureInitialized();
  // 这一页永远用应用深色主题的 token 画：锁屏上不该跟着系统浅色模式变白。
  AppColors.applyBrightness(Brightness.dark);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
    ),
  );
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const StrongReminderLockApp());
}

/// 原生通道：取提醒内容（`getData`）、报动作（`complete` / `snooze`）。
const MethodChannel _pageChannel = MethodChannel('app.remindsync/strong');

/// 锁屏提醒页的外壳。抽成公开类是为了让 widget 测试能直接 pump 它。
class StrongReminderLockApp extends StatelessWidget {
  const StrongReminderLockApp({super.key});

  @override
  Widget build(BuildContext context) {
    // 锁屏页固定深色：不读系统浅色模式，也不读用户的自定义背景（那会露出主界面
    // 背后的东西）。放在这里而不是只在入口函数里做，是为了让 widget 测试 pump
    // 这个 App 时也能拿到同一套颜色。
    AppColors.applyBrightness(Brightness.dark);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.dark),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: ThemeMode.dark,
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

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) {
      // 首帧就是锁屏页底色：引擎起来前不会先闪一帧白。
      return ColoredBox(
        color: StrongReminderPalette.lockScreen.background,
      );
    }
    final dueMillis = (data['dueAt'] as num?)?.toInt() ?? 0;
    final title = (data['title'] as String?)?.trim() ?? '';
    final task = TaskItem(
      id: (data['taskId'] as String?) ?? '',
      title: title.isEmpty ? tr('强提醒') : title,
      dueAt: dueMillis > 0
          ? DateTime.fromMillisecondsSinceEpoch(dueMillis)
          : null,
      strongReminder: true,
    );
    return StrongReminderScreen(
      task: task,
      // 锁屏固定用那一套深色 token，不跟系统浅色模式走。
      palette: StrongReminderPalette.lockScreen,
      onComplete: () async {
        await _pageChannel.invokeMethod<void>('complete').catchError((_) {});
      },
      onSnooze: (minutes) async {
        await _pageChannel
            .invokeMethod<void>('snooze', {'minutes': minutes})
            .catchError((_) {});
      },
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/ai_client.dart';
import 'data/ai_config.dart';
import 'data/app_theme_style.dart';
import 'data/appearance_access.dart';
import 'data/license.dart';
import 'data/preferences.dart';
import 'data/reminder_service.dart';
import 'data/task_store.dart';
import 'data/theme_preference.dart';
import 'l10n/app_locale.dart';
import 'model/task.dart';
import 'ui/background.dart';
import 'ui/quick_add.dart';
import 'ui/theme.dart';

/// 独立「快速添加」入口的 Flutter 启动代码。
///
/// 由 [QuickAddActivity] 以独立 entrypoint 启动：不建首页、不注册主界面路由，
/// 只把主应用同一张 [ComposerSheet] 弹出来。桌面快捷方式和悬浮弹窗的 + 都走
/// 这里，所以两边的添加界面、主题、圆角、语言、时间/提醒工具条完全一致。
const MethodChannel _quickAddChannel =
    MethodChannel('app.remindsync/quickaddactivity');

Future<void> runQuickAddApp() async {
  WidgetsFlutterBinding.ensureInitialized();

  final store = await TaskStore.open();
  PrefsBackend.useDatabase(
    read: store.getMetaString,
    write: store.setMetaString,
  );
  await LicenseStore.instance.load();
  await AppBackground.instance.load();
  await PriorityColors.load();
  await AppThemeStylePreference.load();
  await loadLocale();
  await AppPrefs.load();
  await AppPrefs.loadRadius();
  await AppPrefs.loadAddMode();
  await AiConfig.load();
  AppearanceAccess.apply();

  final mode = await ThemePreference.load();
  final platform =
      WidgetsBinding.instance.platformDispatcher.platformBrightness;
  final brightness = switch (mode) {
    ThemeMode.dark => Brightness.dark,
    ThemeMode.light => Brightness.light,
    ThemeMode.system => platform,
  };
  AppColors.applyBrightness(brightness);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    statusBarIconBrightness:
        brightness == Brightness.dark ? Brightness.light : Brightness.dark,
    systemNavigationBarIconBrightness:
        brightness == Brightness.dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: brightness,
  ));

  runApp(QuickAddHostApp(store: store, themeMode: mode));
}

class QuickAddHostApp extends StatelessWidget {
  const QuickAddHostApp({
    super.key,
    required this.store,
    required this.themeMode,
  });

  final TaskStore store;
  final ThemeMode themeMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RemindSync',
      color: Colors.transparent,
      debugShowCheckedModeBanner: false,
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
      themeMode: themeMode,
      home: QuickAddHost(store: store),
    );
  }
}

class QuickAddHost extends StatefulWidget {
  const QuickAddHost({super.key, required this.store});

  final TaskStore store;

  @override
  State<QuickAddHost> createState() => _QuickAddHostState();
}

class _QuickAddHostState extends State<QuickAddHost> {
  Future<void>? _saveFuture;
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _opened) return;
      _opened = true;
      _open();
    });
  }

  static DateTime _defaultDueAt() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, now.hour + 1);
  }

  Future<void> _open() async {
    final draft = TaskItem(
      id: 'new-${DateTime.now().microsecondsSinceEpoch}',
      title: '',
      dueAt: _defaultDueAt(),
    );
    final opening = showQuickAdd(
      context,
      draft: draft,
      onSave: (task) => _saveFuture = _save(task),
      onAiDrafts: _saveAiDrafts,
    );
    // The independent activity becomes touchable a moment after its first
    // frame. Ask the IME to rise as soon as the composer's field has focus, so
    // the shortcut opens straight into typing.
    Future<void>.delayed(
      const Duration(milliseconds: 160),
      () => _raiseKeyboard(),
    );
    Future<void>.delayed(
      const Duration(milliseconds: 380),
      () => _raiseKeyboard(),
    );
    await opening;
    final pending = _saveFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (error) {
        debugPrint('quick add save failed: $error');
      }
    }
    if (!mounted) return;
    await _close();
  }

  void _raiseKeyboard() {
    if (!mounted) return;
    SystemChannels.textInput
        .invokeMethod<void>('TextInput.show')
        .catchError((_) {});
  }

  Future<void> _save(TaskItem task) async {
    await widget.store.upsert(task);
    await ReminderService.schedule(task);
    await _quickAddChannel.invokeMethod<void>('saved').catchError((_) {});
  }

  Future<void> _saveAiDrafts(List<AiTaskDraft> drafts) async {
    final now = DateTime.now();
    var seq = 0;
    for (final draft in drafts) {
      final title = draft.title.trim();
      if (title.isEmpty) continue;
      final offsets =
          draft.remindMinutes > 0 ? <int>[draft.remindMinutes] : <int>[];
      await _save(TaskItem(
        id: 'ai-${now.microsecondsSinceEpoch}-${seq++}',
        title: title,
        dueAt: draft.dueAt,
        dueEnd: draft.dueEnd,
        priority: draft.priority,
        reminderCount: offsets.length,
        reminderOffsets: offsets,
        tags: draft.tags,
        repeat: draft.repeat,
        notes: draft.notes,
        strongReminder: draft.strongReminder,
        createdAt: now,
      ));
    }
  }

  Future<void> _close() async {
    try {
      await _quickAddChannel.invokeMethod<void>('finish');
    } catch (_) {
      if (!mounted) return;
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    // 根必须是透明的：QuickAddActivity 是透明窗口，下面应看到原来的应用或桌面。
    return const ColoredBox(color: Colors.transparent);
  }
}

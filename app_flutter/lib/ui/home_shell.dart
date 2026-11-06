import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';
import '../data/appearance_access.dart';
import '../data/backup.dart';
import '../data/license.dart';
import '../data/onboarding.dart';
import '../data/preferences.dart';
import '../data/quick_add_bridge.dart';
import '../l10n/app_locale.dart';
import 'clipboard_offer.dart';
import 'data_screen.dart';
import '../data/reminder_service.dart';
import '../data/task_store.dart';
import '../data/widget_bridge.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_engine.dart';
import '../sync/sync_scheduler.dart';
import '../sync/sync_settings.dart';
import '../sync/lan_sync.dart';
import '../model/task.dart';
import '../model/trash.dart';
import '../voice/quick_parse.dart';
import 'adaptive.dart';
import 'background.dart';
import 'app_icons.dart';
import 'empty_state.dart';
import 'lists_and_calendar.dart';
import 'particle_burst.dart';
import 'quick_add.dart';
import 'recent_screen.dart';
import 'settings_screen.dart';
import 'spotlight_tour.dart';
import 'strong_reminder_screen.dart';
import 'sync_status_dialog.dart';
import 'task_card.dart';
import 'task_detail_sheet.dart';
import 'spring_sheet.dart';
import 'theme.dart';
import 'swipe_coordinator.dart';
import 'toast_overlay.dart';
import 'trash_screen.dart';

/// The application shell: a header, one of three screens, and the floating tab bar.
///
/// The shell owns the task list, the selected tab and the persistence calls, so the
/// screens stay presentational and every mutation lands in SQLite and the OS
/// reminder schedule in exactly one place.
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.store,
    required this.initialTasks,
    this.themeMode = ThemeMode.system,
    this.onThemeMode,
    this.onThemeChanged,
    this.onLanguageChanged,
    this.onLocaleChange,
  });

  final TaskStore store;
  final List<TaskItem> initialTasks;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeMode;

  final Future Function(Locale)? onLocaleChange;

  /// Set the app theme mode ('light', 'dark', 'system').

  final ValueChanged<String>? onThemeChanged;

  /// Called when user picks a language ('简体中文' or 'English').

  final ValueChanged<String>? onLanguageChanged;

  /// Change the app locale (Chinese / English). Used by the Settings route.

  /// Change the app locale (Chinese / English). Used by the Settings route.

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell>
    with WidgetsBindingObserver {
  /// 冷启动那条「从通知/悬浮窗进来」的处理是否已经做过。
  ///
  /// 用 static：切主题会重建 State，实例字段会被重置，就又会弹一次。
  static bool _coldLaunchHandled = false;

  /// 清单从数据库读，用户可以在设置里增删改；「全部」是界面上固定的一档。
  ///
  /// 第一次启动库里只有「上手」一个清单，所以这里不能预先塞「收件箱/工作/
  /// 个人/订阅」——那会让用户看到四个从没建过的清单。
  List<String> _lists = [tr('全部')];

  late List<TaskItem> _tasks = List.of(widget.initialTasks);
  int _tab = 0;
  bool _loading = true;

  /// The controller is created once the persisted settings have been read, because it
  /// needs the device id stored alongside them. Keeping the instance alive across
  /// settings visits also means Argon2id is paid once, not on every sync.
  SyncController? _sync;
  SyncSettings _settings = const SyncSettings();
  bool _syncing = false;

  /// 同步闸门关着（未激活）：同步不启动，界面给一个去激活的入口。
  bool _syncLocked = false;
  String _lastSyncLabel = tr('未同步');

  /// 局域网同步：总开关、已配对设备、本机共享服务。
  LanSettings _lan = const LanSettings();
  LanSettingsStore? _lanStore;
  LanSyncServer? _lanServer;
  LanDiscovery? _lanDiscovery;
  String? _lanError;
  bool _lanVaultSeeded = false;

  /// 最近一轮走的是哪条路：`lan:<名字>` 或 `remote`。
  String _lastTransport = 'remote';

  /// When the last sync pass finished, and whether it worked.
  ///
  /// The header badge draws a different cloud for each of the three: never
  /// synced, synced, or the sync did not go through.
  DateTime? _lastSyncAt;
  bool _lastSyncFailed = false;

  /// How much the last pass moved, in both directions.
  int _lastPulled = 0;
  int _lastPushed = 0;

  /// 同步最近遇到的问题，新的在前。
  ///
  /// 每一轮失败都留下一句话，弹窗里实时显示它们——用户不用猜「为什么手机上的
  /// 东西没变」，那句话就写在弹窗里。留最近五条，再多的旧问题没有意义。
  final List<String> _syncProblems = [];

  /// 自动同步的节奏。
  ///
  /// 网盘（尤其坚果云）按请求数限流：以前每 15 分钟定时轮询，两台设备一天就
  /// 几百个请求，免费额度几天就刷爆。现在**没有定时器**：只有本机改过数据
  /// （30 秒防抖合并）、用户下拉刷新 / 点「立即同步」、以及回到前台且确实有
  /// 未推送的改动或距上次成功同步超过 30 分钟时，才发请求。
  /// 规则都在 [SyncScheduler] 里，这里只接线。
  late final SyncScheduler _cadence = SyncScheduler(
    onSync: _syncFromCadence,
    canSync: () => syncAllowed && _settings.canSync,
    coolingDown: () => _rateLimited,
  );

  /// 窗口现在是不是可见。不可见时一轮同步都不发。
  bool _foreground = true;

  /// Whether the OS actually allows notifications and exact alarms.
  ///
  /// These used to be passed to the settings screen as hard-coded `true`, so a user
  /// who had denied notifications still saw a green "已允许". They are queried from
  /// the platform, and refreshed whenever the settings screen is opened because the
  /// user may have changed them in system settings in between.
  bool _notificationsAllowed = false;
  bool _exactAlarmAllowed = false;

  /// Remembered language choice, until the i18n pass makes it change the UI.
  String _language = tr('简体中文');

  /// The calendar, so that the bar can ask it to go back to today.
  final GlobalKey<CalendarScreenState> _calendarKey =
      GlobalKey<CalendarScreenState>();

  /// 聚光灯引导要指的那几个真实控件。
  ///
  /// 每颗 key 只挂一个控件：手机上挂底部栏，平板横屏挂右侧导航，两种布局不会
  /// 同时存在。引导拿它找到控件的 [RenderBox]，算位置和尺寸；取不到就跳过那
  /// 一步（见 `SpotlightTour`）。
  final GlobalKey _guideTodayKey = GlobalKey(debugLabel: 'guide-today');
  final GlobalKey _guideAddKey = GlobalKey(debugLabel: 'guide-add');
  final GlobalKey _guideListsKey = GlobalKey(debugLabel: 'guide-lists');
  final GlobalKey _guideCalendarKey = GlobalKey(debugLabel: 'guide-calendar');
  final GlobalKey _guideSettingsKey = GlobalKey(debugLabel: 'guide-settings');

  /// 引导是不是正开着（别叠两层）。
  bool _guideOpen = false;

  /// 平板三栏里，左栏月历和右栏当天清单共用的「看的是哪个月、哪一天」。
  ///
  /// 两块面板是两个 widget 实例，状态得寄存在这一层；手机上用不到它
  /// （整页只有一个实例，状态在 CalendarScreen 自己身上）。
  final CalendarLink _calendarLink = CalendarLink();

  /// 从剪贴板抓到的、正在问用户要不要建成任务的那段文字。
  String? _clipboardText;

  /// 剪贴板那段文字解析出来的标题与时间，卡片上直接展示、可改。
  String _clipboardTitle = '';
  DateTime? _clipboardDue;
  List<int> _clipboardReminders = const [5];

  /// 从剪贴板卡片直接建任务：不进编辑页，建完提示一句。
  Future<void> _addFromClipboard(
      String title, DateTime due, List<int> reminders) async {
    final now = DateTime.now();
    final task = TaskItem(
      id: '${now.microsecondsSinceEpoch}',
      title: title,
      dueAt: due,
      createdAt: now,
      reminderCount: reminders.length,
      reminderOffsets: reminders,
    );
    setState(() {
      _clipboardText = null;
      _tasks = [..._tasks, task];
    });
    void_apply(_persist(task));
    showToast(context, tr('已创建'));
  }

  /// 收下悬浮卡里添加的任务（不用打开应用就能加，靠的就是这一步）。
  Future<void> _drainQuickAddQueue() async {
    final pending = await QuickAddBridge.popPending();
    if (pending.isEmpty || !mounted) return;
    setState(() => _tasks = [..._tasks, ...pending]);
    for (final task in pending) {
      void_apply(_persist(task));
    }
    _announce(tr('已添加 {n} 条', args: {'n': '${pending.length}'}));
  }

  /// 看一眼剪贴板，有值得问的东西就浮一张卡片出来。
  ///
  /// 只在「进应用」和「回到前台」时看，不在页面里反复读——剪贴板是别人的东西，
  /// 没事不该一直翻。太长的不问（多半是整篇文章），和上次忽略过的一样也不问。
  Future<void> _checkClipboard() async {
    if (!mounted) return;
    final String text;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = (data?.text ?? '').trim();
    } on Object catch (error) {
      debugPrint('clipboard read failed: $error');
      return;
    }
    if (!mounted) return;
    if (text.length < 2 || text.length > 300) return;
    // 只推荐「像一条任务」的：里面得有一个能认出来的时间。
    //
    // 以前只要有字就弹，复制一个手机号、一段网址、一句聊天记录都会问「要建任务吗」，
    // 那是骚扰。现在要求解析出一个具体的截止时间，才值得打断用户。
    final parsed = QuickParse.parse(text);
    if (!AppPrefs.clipboardQuickAdd) return;
    if (parsed.dueAt == null || parsed.title.trim().isEmpty) return;
    if (text == AppPrefs.dismissedClipboard) return;
    if (text == _clipboardText) return;
    // 已经有添加面板开着的时候不插队。
    if (ModalRoute.of(context)?.isCurrent != true) return;
    setState(() {
      _clipboardText = text;
      _clipboardTitle = parsed.title.trim();
      _clipboardDue = parsed.dueAt;
      _clipboardReminders = const [5];
    });
  }

  /// 「忽略」：把这段文字记下来，下次进应用不再问同一个。
  void _dismissClipboard() {
    final text = _clipboardText;
    setState(() => _clipboardText = null);
    if (text != null) unawaited(AppPrefs.setDismissedClipboard(text));
  }

  /// 「创建任务」：带着这段文字打开添加栏，时间、标题都由它自己认。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 授权状态决定同步入口显不显示（见 syncEntryVisible）：读出来 / 激活之后
    // 要让顶栏重画一次，否则「激活成功」之后那朵云要等下一次重建才出现。
    LicenseStore.instance.addListener(_onLicenseChanged);
    _startup();
    _refreshPermissions();
    _loadSettings();
    unawaited(_loadLanSettings());
    // 通知权限要等界面出来再问。
    //
    // 申请通知权限会弹系统的对话框，那个对话框要用户点一下才会消失。以前这个
    // 申请放在 runApp 之前，用户不点，界面就一直停在启动图上——看起来就是「应用
    // 打不开」。放到第一帧之后再问，就只是正常的首次使用提示。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_askForNotifications());
      // 剪贴板也要等第一帧之后再看：进应用时抓一次，看看有没有刚复制的东西。
      unawaited(_checkClipboard());
      unawaited(_drainQuickAddQueue());
    });
  }

  /// 第一次打开时问一句要不要允许通知。
  ///
  /// 已经允许过就直接跳过；用户拒绝过一次也不再反复问——设置页里有开关可以
  /// 自己去改。
  Future<void> _askForNotifications() async {
    try {
      final allowed = await ReminderService.notificationsEnabled();
      if (allowed) return;
      await ReminderService.requestNotifications();
    } catch (error) {
      debugPrint(tr('申请通知权限失败: $error'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LicenseStore.instance.removeListener(_onLicenseChanged);
    _cadence.stop();
    unawaited(_lanServer?.stop());
    unawaited(_lanDiscovery?.stop());
    _calendarLink.dispose();
    super.dispose();
  }

  /// 授权变了（读完了 / 激活了 / 退出激活）：重画一次，同步入口跟着出现或消失。
  void _onLicenseChanged() {
    if (!mounted) return;
    if (!syncAllowed) {
      // 后台停止同步：不再轮询、不再攒推送；已经发出去的那一轮让它自己结束。
      _stopBackgroundSync();
      if (_settings.canSync) _syncLocked = true;
      // 局域网共享也一起停掉（它同样是「把数据发出去」）。
      unawaited(_lanServer?.stop());
      unawaited(_lanDiscovery?.stop());
      _lanServer = null;
      _lanDiscovery = null;
    } else if (_settings.canSync && _syncLocked) {
      // 刚激活：把同步接回来，不用用户重开应用或重新保存设置。用户刚付过钱，
      // 这一轮立刻发出去（不看「30 分钟内同步过」的门槛）。
      _syncLocked = false;
      unawaited(_syncNow(reason: 'license'));
      if (_lan.enabled) unawaited(_startLanShare());
    }
    setState(() {});
    // 已经排进系统里的强提醒也要跟着降级 / 恢复：重排一遍，[schedule] 会先撤掉
    // 旧的，再按当前授权决定是「全屏 + 原生闹钟」还是「普通通知」。
    unawaited(_rearmReminders());
  }

  /// 停掉所有自动同步：防抖窗口、攒着的推送。
  ///
  /// 只停「应用自己发起的」；正在跑的那一轮不强行打断（没有取消接口，且它
  /// 多半已经发出请求了）。下一轮开始前 [syncAllowed] 会把它挡住。
  void _stopBackgroundSync() {
    _cadence.stop();
  }

  /// 回到前台时按需补一轮，切到后台就完全停下。
  ///
  /// 以前后台还在每十分钟轮询一次，是这次被坚果云限流的主因之一：用户把应用
  /// 切走之后，它仍然整夜地发请求。现在窗口不可见就一个同步请求都不发；回到
  /// 前台也**不无条件**补——没有攒下的改动、距上次成功又不到 30 分钟，就什么
  /// 都不做（见 [SyncScheduler.enterForeground]）。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      ReminderService.takeStrongTaskId().then((id) {
        if (id != null && mounted) _openStrongReminder(id);
      });
      unawaited(_cadence.enterForeground(reason: 'resume'));
      // 用户可能是从别的应用复制了东西再回来的，这时候再看一次剪贴板。
      unawaited(_checkClipboard());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _foreground = false;
      _cadence.enterBackground();
    }
  }

  /// 打开强提醒全屏页。
  ///
  /// 两条触发路径：应用在前台时点通知；以及被通知冷启动（launchPayload）。
  Future<void> _openStrongReminder(String taskId) async {
    // 冷启动时原生侧可能还留着一条「试用期内排的」强提醒闹钟。授权已经过期
    // 就不该再全屏盖住用户——这条提醒会由 _rearmReminders 重新按普通通知排。
    if (!strongReminderAllowed) return;
    final task = _tasks.firstWhere(
      (item) => item.id == taskId,
      orElse: () => TaskItem(id: '', title: ''),
    );
    if (task.id.isEmpty) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => StrongReminderScreen(
        task: task,
        onComplete: () async {
          await widget.store.upsert(
            task.copyWith(done: true, completedAt: DateTime.now()),
          );
          await ReminderService.cancel(task.id);
          await _reload();
          // 从强提醒页勾掉的也要同步出去（没有定时轮询兜底了）。
          _schedulePush();
        },
        onSnooze: (minutes) async {
          await ReminderService.snooze(task, minutes);
        },
      ),
    ));
  }


  /// 用户点了通知（或在通知里点开应用）时该去哪儿。
  ///
  /// 只有**强提醒**任务才进全屏页——普通提醒只是「提醒一下」，点开应该回到
  /// 应用首页看见今天的事，而不是被一页全屏挡住。
  void _openForReminder(String taskId) {
    final task = _tasks.where((item) => item.id == taskId).firstOrNull;
    if (task == null) return;
    // 试用到期后强提醒不可用：这种情况下也按普通提醒处理。
    if (task.strongReminder && strongReminderAllowed) {
      _openStrongReminder(taskId);
      return;
    }
    // 普通提醒：关掉可能还开着的全屏页，回到首页。
    Navigator.of(context).maybePop();
    setState(() => _tab = 0);
  }

  /// 开机第一件事：把任务读出来，再替它们排好提醒。
  ///
  /// 提醒以前只在「保存任务」的时候排过，所以数据库里早就存在的任务从没有人
  /// 替它们排过闹钟——任务有时间，到点却不响。现在启动时补上这一课。
  Future<void> _startup() async {
    // 先清掉超过一天的回收站条目：不占空间，也不让同步层反复搬它们。
    await widget.store.purgeTrash();
    await _reload();
    unawaited(WidgetBridge.sync(_tasks));
    if (!mounted) return;
    if (TaskStore.isEphemeral) {
      // 本地库没能打开，界面上的空清单不是用户自己清掉的。说明白，别让人以为
      // 任务丢了。
      showToast(context, tr('本地数据库打不开，这次没有历史任务'));
    }
    ReminderService.onReminderOpened = (taskId) {
      if (!mounted) return;
      _openForReminder(taskId);
    };
    // 这两件事**每个进程只能做一次**。
    //
    // 切主题、换语言、改圆角都会把整棵树重建一次，`_startup()` 会再跑一遍。
    // 原生侧那条「被强提醒拉起」的任务 id 如果没被消费掉，就会在每次重建时
    // 弹一次全屏页——这就是「切深色/跟随系统时突然全屏响铃」的来源。
    if (!_coldLaunchHandled) {
      _coldLaunchHandled = true;
      final coldPayload = await ReminderService.launchPayload();
      if (coldPayload != null && mounted) {
        _openForReminder(coldPayload);
      }
      // 悬浮窗通道：被强提醒闹钟直接拉起时，任务 id 在原生侧等着。
      final strongId = await ReminderService.takeStrongTaskId();
      if (strongId != null && mounted) {
        _openStrongReminder(strongId);
      }
    }
    await _rearmReminders();
    // 新用户第一次启动：等首页真的画出来（任务读完了、没有强提醒页盖着）再弹
    // 聚光灯引导。判断都在 [OnboardingGuide] 里，这里只负责「现在可以弹了」。
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      unawaited(_maybeStartGuide());
    }
  }

  /// 引导的五步：四个界面入口 + 设置里的同步。
  ///
  /// 每一条都指向**真实控件**（底部栏/侧栏上的图标、顶栏齿轮），不是贴图。
  List<SpotlightStep> _guideSteps() => [
        SpotlightStep(
          title: tr('今日'),
          body: tr('这里是「今日」：今天到期的任务都排在这一页，下拉可以立刻去网盘取一次。'),
          target: _guideTodayKey,
        ),
        SpotlightStep(
          title: tr('快速添加'),
          body: tr('点这个加号就能加任务。直接打「明天九点交房租」也行，时间和标题会被认出来。'),
          target: _guideAddKey,
          holePadding: 8,
          circle: true,
        ),
        SpotlightStep(
          title: tr('清单'),
          body: tr('「清单」按标签把任务分组：长期要做的事情放在这一页翻。'),
          target: _guideListsKey,
        ),
        SpotlightStep(
          title: tr('日历'),
          body: tr('「日历」按月看安排，点某一天就能看那天的任务。'),
          target: _guideCalendarKey,
        ),
        SpotlightStep(
          title: tr('设置 → 同步'),
          body: tr('想让手机和电脑共用一份清单？进设置填好网盘地址和应用密码，就能多设备同步。'),
          target: _guideSettingsKey,
        ),
      ];

  /// 第一次启动时自动弹；[OnboardingGuide.seen] 为 true 就什么也不做。
  ///
  /// 重看走 [_replayGuide]：它不看 seen，直接弹。
  Future<void> _maybeStartGuide() async {
    if (_guideOpen || !mounted) return;
    if (!shouldShowOnboarding) return;
    await _startGuide();
  }

  Future<void> _startGuide() async {
    if (_guideOpen || !mounted) return;
    _guideOpen = true;
    try {
      await runOnboarding(context, steps: _guideSteps());
    } finally {
      _guideOpen = false;
    }
  }

  /// 设置里点「重新观看引导」：先把设置页收掉，回到首页再弹。
  ///
  /// 等一小会儿是因为 pop 还有一段转场；引导是在路由层弹的，转场没结束就弹
  /// 会和设置页的退场动画叠在一起。
  Future<void> _replayGuide() async {
    if (!mounted) return;
    Navigator.of(context).maybePop();
    await Future<void>.delayed(const Duration(milliseconds: 260));
    if (!mounted) return;
    await OnboardingGuide.reset();
    await _startGuide();
  }

  /// 重新给所有还没到点的任务排提醒。
  ///
  /// 排不上的当场说清楚：默默不响，用户只会觉得「这应用不提醒人」。
  Future<void> _rearmReminders() async {
    final tasks = List<TaskItem>.of(_tasks);
    final result = await ReminderService.rescheduleAll(tasks);
    if (!mounted) return;
    if (result.failed > 0) {
      showToast(
        context,
        tr('有 {n} 条提醒没排上：{msg}', args: {'n': '${result.failed}', 'msg': result.error ?? tr('系统拒绝了排程')}),
      );
    }
  }

  /// Read the saved WebDAV settings, mint a device id on first run, and build the
  /// controller around them.
  Future<void> _loadSettings() async {
    try {
      final store = await SyncSettingsStore.open();
      var settings = await store.load();
      if (settings.deviceId.isEmpty) {
        settings = settings.copyWith(deviceId: SyncSettings.newDeviceId());
        await store.save(settings);
      }
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _sync =
            SyncController(store: widget.store, deviceId: settings.deviceId);
      });
      // 冷启动也算「回到前台」：先把上次成功同步的时间从本地读回来，再按
      // 同一套门槛决定要不要补一轮——刚同步过就不必再打一遍。
      await _loadLastSyncAt();
      if (_settings.canSync && !syncAllowed) {
        // 未激活：同步不启动，但本地一切照常。设置里会显示「去激活」。
        _syncLocked = true;
      } else if (_settings.canSync) {
        unawaited(_cadence.enterForeground(reason: 'startup'));
      }
      // 局域网设置可能比网盘设置先读完；这里再补一次，确保服务端拿到
      // 真正的 deviceId / deviceName。
      if (_lan.enabled) unawaited(_startLanShare());
    } catch (error) {
      debugPrint('sync settings unavailable: $error');
      if (!mounted) return;
      setState(() => _lastSyncLabel = tr('同步设置读取失败'));
    }
  }

  /// 读局域网设置；开了就把本机共享服务拉起来。
  Future<void> _loadLanSettings() async {
    try {
      final store = await LanSettingsStore.open();
      final lan = await store.load();
      if (!mounted) return;
      setState(() {
        _lanStore = store;
        _lan = lan;
      });
      if (lan.enabled) await _startLanShare();
    } catch (error) {
      debugPrint('lan settings unavailable: $error');
    }
  }

  Future<void> _startLanShare() async {
    // 未激活：局域网共享也是同步，不启动。
    if (!syncAllowed) return;
    if (_lanServer != null) return;
    // 设备名/设备 id 还没读出来：等 [_loadSettings] 回调里再启动。
    if (_settings.deviceId.isEmpty) return;
    try {
      final directory = await lanShareDirectory();
      final name = _settings.deviceName.trim().isEmpty
          ? tr('未命名')
          : _settings.deviceName.trim();
      final server = LanSyncServer(
        directory: directory,
        deviceId: _settings.deviceId,
        deviceName: name,
      );
      server.fingerprint = _sync?.fingerprint;
      await server.start();
      _lanServer = server;
      _lanVaultSeeded = false;
      await _seedLanVault();
      if (!_lanVaultSeeded) {
        _lanError = tr('共享目录还没有同步密钥：先成功同步一次网盘');
      }
      final discovery = LanDiscovery();
      await discovery.start(
        deviceId: _settings.deviceId,
        name: name,
        port: server.boundPort,
      );
      _lanDiscovery = discovery;
      if (mounted) setState(() => _lanError = null);
    } on Object catch (error) {
      _lanError = tr('共享服务没起来：{msg}', args: {'msg': '$error'});
      if (mounted) setState(() {});
    }
  }

  /// 把网盘上的 vault.bin 放进共享目录。
  ///
  /// 对端要先打开这份文件才能拿到同步密钥；它本身是用 12 词恢复码包起来
  /// 的密文，不泄露主密钥。
  Future<void> _seedLanVault() async {
    final server = _lanServer;
    final sync = _sync;
    if (server == null || sync == null || !_settings.isComplete) return;
    server.fingerprint = sync.fingerprint;
    if (server.fingerprint == null || server.fingerprint!.isEmpty) return;
    if (_lanVaultSeeded) return;
    final bytes = await sync.fetchVaultBytes(_settings);
    if (bytes != null) {
      await server.writeVault(bytes);
      _lanVaultSeeded = true;
      _lanError = null;
    }
  }

  Future<void> _stopLanShare() async {
    await _lanDiscovery?.stop();
    _lanDiscovery = null;
    await _lanServer?.stop();
    _lanServer = null;
  }

  Future<void> _setLanEnabled(bool enabled) async {
    setState(() => _lan = _lan.copyWith(enabled: enabled));
    await _lanStore?.save(_lan);
    if (enabled) {
      await _startLanShare();
    } else {
      await _stopLanShare();
    }
    if (mounted) setState(() {});
  }

  /// 手动填对方 IP + 6 位配对码。
  Future<void> _pairLanDevice() async {
    final localFingerprint = _sync?.fingerprint ?? '';
    if (localFingerprint.isEmpty) {
      showToast(context, tr('先让本机成功同步一次，拿到同步密钥后再配对'));
      return;
    }
    final address = TextEditingController();
    final code = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surfaceRaised,
        title: Text(tr('配对局域网设备')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr('在对方设备的「同步」设置里看它的 IP 和 6 位配对码，填在下面。'),
              style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.inkSecondary),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: address,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: tr('对方 IP（可带端口）'),
                hintText: '192.168.1.23:48620',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: code,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('6 位配对码')),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('配对')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final result = await LanPairing.pair(
      address: address.text,
      code: code.text,
      localDeviceId: _settings.deviceId,
      localName: _settings.deviceName,
      localFingerprint: localFingerprint,
    );
    if (!mounted) return;
    final peer = result.peer;
    if (peer == null) {
      showToast(context, result.error ?? tr('配对失败'));
      return;
    }
    final peers = [
      for (final existing in _lan.peers)
        if (existing.deviceId != peer.deviceId) existing,
      peer,
    ];
    setState(() => _lan = _lan.copyWith(peers: peers));
    await _lanStore?.save(_lan);
    if (!mounted) return;
    showToast(context, tr('已配对「{name}」', args: {'name': peer.name}));
  }

  /// 这一轮该走哪台局域网设备；没有可用设备就返回 null（走网盘）。
  LanPeer? _lanPeer() {
    if (!_lan.enabled) return null;
    final fingerprint = _sync?.fingerprint;
    if (fingerprint == null || fingerprint.isEmpty) return null;
    for (final peer in _lan.peers) {
      if (peer.keyFingerprint != fingerprint) continue;
      final discovered = _lanDiscovery?.peer(peer.deviceId);
      if (discovered != null) {
        return peer.copyWith(host: discovered.host, port: discovered.port);
      }
      return peer;
    }
    return null;
  }

  String get _lanStatus {
    if (!_lan.enabled) return tr('未开启');
    final peers = _lan.peers.isEmpty
        ? tr('还没有配对设备')
        : tr('已配对：{names}',
            args: {'names': _lan.peers.map((peer) => peer.name).join('、')});
    final code = _lanServer?.pairingCode;
    if (_lanError != null) return _lanError!;
    if (code == null) return peers;
    return tr('配对码 {code} · {peers}', args: {'code': code, 'peers': peers});
  }

  /// 「本次同步：局域网（客厅电脑）」/「本次同步：网盘」。
  String get _transportLabel {
    if (_lastTransport.startsWith('lan:')) {
      return tr('本次同步：局域网（{name}）',
          args: {'name': _lastTransport.substring(4)});
    }
    return tr('本次同步：网盘');
  }
  Future<void> _saveSettings(SyncSettings settings) async {
    try {
      final store = await SyncSettingsStore.open();
      await store.save(
        settings.copyWith(deviceId: _settings.deviceId),
      );
      if (!mounted) return;
      setState(() {
        _settings = settings.copyWith(deviceId: _settings.deviceId);
        // A different recovery code means different keys: drop the cached controller
        // so the next sync re-derives instead of reusing the old vault.
        _sync =
            SyncController(store: widget.store, deviceId: _settings.deviceId);
      });
      // 网盘信息刚填好或刚改过：用户就站在同步页上，立刻给他一轮结果，
      // 不等 30 秒防抖（那是给「改任务」用的）。
      if (_settings.canSync && !syncAllowed) {
        setState(() => _syncLocked = true);
      } else if (_settings.canSync) {
        setState(() => _syncLocked = false);
        unawaited(_syncNow(reason: 'settings'));
      }
    } on SyncSettingsError catch (error) {
      if (!mounted) return;
      showToast(context, error.message);
    }
  }

  /// Run one sync pass, guarding against a double tap while Argon2 and the network
  /// round trips are still in flight.
  Future<SyncOutcome?> _runSync({LanPeer? lanPeer, bool announce = true}) async {
    if (!syncAllowed) {
      if (mounted) {
        setState(() => _syncLocked = true);
        showToast(context, tr('未激活 · 同步不可用，可在 设置 → 许可证 里激活'));
      }
      return null;
    }
    final controller = _sync;
    if (controller == null) return null;
    if (_syncing) return null;
    setState(() {
      _syncing = true;
      if (announce) {
        _lastTransport = lanPeer == null ? 'remote' : 'lan:${lanPeer.name}';
      }
    });
    try {
      final outcome = await controller.sync(_settings, peer: lanPeer);
      if (mounted) {
        setState(() {
          _lastSyncAt = DateTime.now();
          _lastSyncFailed = !outcome.ok;
          _lastPulled = outcome.pulled;
          _lastPushed = outcome.pushed;
          if (!outcome.ok) _recordProblem(outcome.message);
        });
        if (outcome.ok) {
          _noteSyncSucceeded(DateTime.now());
          // 解锁之后才知道指纹；局域网共享服务和配对校验都靠它。
          _lanServer?.fingerprint = _sync?.fingerprint;
          unawaited(_seedLanVault());
        }
      }
      return outcome;
    } on Object catch (error) {
      final text = '$error';
      final throttled = text.contains('503') ||
          text.contains('429') ||
          text.contains('BlockedTemporarily') ||
          text.contains('Too many requests') ||
          text.contains('请求太频繁');
      if (throttled) {
        // 让 controller 进入同一段 30 分钟冷却；界面和定时器都读它。
        controller.noteRateLimited();
        if (mounted) setState(() {});
      }
      // 坚果云在请求过多时回一段 XML（BlockedTemporarily），原文对用户没有
      // 任何意义；统一翻译成一句能照做的提示。
      final message = throttled
          ? _cooldownLabel
          : tr('同步失败：{msg}', args: {'msg': text});
      if (mounted) {
        setState(() {
          _lastSyncAt = DateTime.now();
          _lastSyncFailed = true;
          _lastPulled = 0;
          _lastPushed = 0;
          _recordProblem(message);
        });
      }
      return SyncOutcome(pulled: 0, pushed: 0, message: message, ok: false);
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// 记下这一轮遇到的问题，带上时间。
  ///
  /// 只留最近五条：更早的旧问题留着只会把新的那一条挤到屏幕外面。
  void _recordProblem(String message) {
    final text = message.trim();
    if (text.isEmpty) return;
    final at = DateTime.now();
    _syncProblems.insert(
      0,
      '${_clockTime(at)} · $text',
    );
    if (_syncProblems.length > 5) {
      _syncProblems.removeRange(5, _syncProblems.length);
    }
  }

  /// 同步一轮，然后按结果把界面刷新到最新。
  ///
  /// 这一轮可能是应用自己发起的（启动、回到前台、本机改动、下拉刷新），也可能是
  /// 用户点的「立即同步」。只有用户按的那一下才需要弹回执；自动触发失败时那句话
  /// 写进「最近的问题」，弹窗里能看到。
  Future<SyncOutcome?> _syncNow({String reason = 'manual'}) async {
    if (!_settings.isComplete) return null;
    // 闸门关着（试用到期 / 还没读出授权）：一个请求都不发。
    if (!syncAllowed) return null;
    // 窗口不可见时自动同步一律不发；用户手动点的仍然放行（那时窗口必然可见）。
    if (!_foreground && reason != 'manual') return null;
    // 被限流期间别再去撞：自动触发的（回前台/本地改动）直接跳过，
    // 用户手动点的仍然放行——他可能刚刚在网盘上改过什么，值得试一次；
    // 真的还在冷却时 controller 会在发请求之前就返回「约 X 分钟后再试」。
    if (_rateLimited && reason != 'manual') return null;
    // 优先局域网：配对过、指纹一致、能连上，才走它；任何一步不成立就回退
    // 到原来的网盘。两条路不会同时跑（[_syncing] 做互斥，且这里是先后调用）。
    final lanPeer = _lanPeer();
    if (lanPeer != null) {
      // 对端会把它的改动推到本机的共享目录；先跑一轮「本机 → 本机共享目录」
      // 把它们拉回本地库，再跑「本机 ↔ 对端」。两轮各自只用一个通道，
      // 不会和网盘同时写同一个文件。
      final server = _lanServer;
      final self = server?.selfPeer;
      if (self != null &&
          self.secret.isNotEmpty &&
          self.keyFingerprint.isNotEmpty) {
        await _runSync(lanPeer: self, announce: false);
      }
      final blocked = await LanPairing.check(lanPeer);
      if (blocked == null) {
        final lanOutcome = await _runSync(lanPeer: lanPeer);
        if (lanOutcome != null && lanOutcome.ok) return lanOutcome;
        if (lanOutcome != null) {
          _recordProblem(tr('局域网同步失败，已改用网盘：{msg}',
              args: {'msg': lanOutcome.message}));
        }
      } else {
        _recordProblem(
            tr('局域网同步失败，已改用网盘：{msg}', args: {'msg': blocked}));
      }
      if (!mounted) return null;
      // 局域网这一下把网盘限流撞出来了就别再补一刀。
      if (_rateLimited) return null;
    }
    final outcome = await _runSync();
    if (outcome == null) return null;
    if (outcome.ok) {
      // 目录是这一轮自己找出来的（留空 → 先找 remindsync）：把它写回去，设置页
      // 和弹窗从此显示的就是真地址，用户不必再猜为什么两边不同步。
      final resolved = _sync?.resolvedRoot ?? '';
      if (resolved.isNotEmpty && resolved != _settings.root) {
        await _adoptRoot(resolved);
      }
      // 网盘上有东西在动：把拉回来的任务重新读一遍，界面马上跟上。
      await _reload(authoritative: true);
      // 从别的设备拉回来的任务，手机也得替它们排好提醒——不然它们到了点
      // 照样不响。
      await _rearmReminders();
    }
    return outcome;
  }

  /// 把自动找到的同步目录写回设置。
  ///
  /// 只改这一个字段，不重建 controller：这一轮已经用它同步成功了，重建会把
  /// 刚解出来的密钥丢掉，白白多算一次 Argon2id。
  Future<void> _adoptRoot(String root) async {
    final next = _settings.copyWith(root: root);
    try {
      final store = await SyncSettingsStore.open();
      await store.save(next);
    } catch (error) {
      debugPrint('could not save the sync folder: $error');
    }
    if (!mounted) return;
    setState(() => _settings = next);
  }

  /// [SyncScheduler] 决定「该同步了」之后调到这里。
  ///
  /// 只做一件事：把这次触发交给 [_syncNow]，由它做剩下的闸门（前台、授权、
  /// 冷却）和界面刷新。reason 只影响日志/排障，不影响行为。
  Future<void> _syncFromCadence(String reason) async {
    if (!mounted) return;
    unawaited(_syncNow(reason: reason));
  }

  /// 记下「这一轮真的成功了」：界面、回前台的补同步门槛都靠它。
  ///
  /// 时间同时写进本地库：进程被杀掉之后重开，仍然知道上次成功同步是什么时候，
  /// 不会因为冷启动就把「30 分钟内刚同步过」这件事忘掉、立刻再打一轮。
  void _noteSyncSucceeded(DateTime at) {
    _cadence.noteSuccess(at);
    unawaited(
      widget.store
          .writeState('lastSyncAt', at.toIso8601String())
          .catchError((Object error) {
        debugPrint('could not remember the last sync time: $error');
      }),
    );
  }

  /// 从本地读回上次成功同步的时间。
  Future<void> _loadLastSyncAt() async {
    try {
      final raw = await widget.store.readState('lastSyncAt');
      final at = raw == null ? null : DateTime.tryParse(raw);
      _lastSyncAt = at;
      _cadence.noteLastSuccessAt(at);
    } catch (error) {
      debugPrint('could not read the last sync time: $error');
    }
  }

  /// The cloud in the header says how the sync is doing.
  String get _syncIcon => syncIconFor(
        configured: _settings.isComplete,
        syncing: _syncing,
        failed: _lastSyncFailed,
        everSynced: _lastSyncAt != null,
      );

  /// The sentence under the dialog's title: what the sync is doing right now.
  String get _syncStatusLabel {
    if (!_settings.isComplete) return tr('还没设置网盘，先去设置里填上');
    if (_syncing) return tr('正在同步…');
    // 冷却期间直接说「还要等多久」，而不是让用户对着 503 原文猜。
    if (_rateLimited) return _cooldownLabel;
    if (_lastSyncFailed) return tr('上次同步没成功');
    if (_lastSyncAt == null) return tr('还没有同步过');
    return tr('已同步 · {clock}', args: {'clock': _clockTime(_lastSyncAt!)});
  }

  /// 网盘地址，弹窗里写成一行字：`dav.jianguoyun.com/dav`。
  ///
  /// 带上路径是有意的：`/dav` 这一段在不在，决定了手机和电脑是不是在看同一个
  /// 目录——排查「两边都说同步了却互相看不见」时，第一个要看的就是这一行。
  /// `14:32` 这样的短时间，用在「已同步 · 14:32」里。
  String _clockOf(DateTime at) =>
      '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

  /// 网盘限流后的冷却截止时间。
  ///
  /// 撞到 503「Too many requests」之后继续按原节奏轮询，只会一直被拒；停一段
  /// 时间再试才是对的，也顺便把注意力从「怎么又报错」上移开。
  ///
  /// 冷却的那一份状态只有 [SyncController] 持有（30 分钟）。这里以前另有一份
  /// 5 分钟的时间戳，和 controller 各算各的：503 被包成 StateError 时，这一份
  /// 根本不知道要冷静，下一轮轮询立刻又撞上去。
  bool get _rateLimited => _sync?.coolingDown ?? false;

  /// 「限流中，约 X 分钟后再试」：设置页和同步面板共用这一句。
  String get _cooldownLabel => tr('限流中，约 {n} 分钟后再试',
      args: {'n': '${_sync?.cooldownMinutes ?? 1}'});

  String get _syncServer {
    final raw = _settings.url.trim();
    if (raw.isEmpty) return '';
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) return raw;
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');
    return '${uri.host}$path';
  }

  /// 同步密钥在这台设备上的状态。
  ///
  /// 填了但还没解锁的时候说不出指纹，就只说「已填」——不编一个猜出来的。
  String get _syncKeyState {
    if (_settings.credential.trim().isEmpty) return '';
    final fingerprint = _sync?.fingerprint;
    return fingerprint == null
        ? tr('已填（还没解锁）')
        : tr('已解锁 · {fingerprint}', args: {'fingerprint': fingerprint});
  }

  /// The sync's state, read live by the dialog.
  ///
  /// 弹窗每隔不到一秒问一次，屏幕上写的就是应用此刻知道的——同步刚开始、刚失败、
  /// 刚拉回来一批任务，弹窗自己就变了，不用用户关掉重开。
  SyncStatus _readSyncStatus() => SyncStatus(
        label: _syncStatusLabel,
        detail: _lastSyncLabel == tr('未同步') ? null : _lastSyncLabel,
        syncing: _syncing,
        lastSyncAt: _lastSyncAt,
        pulled: _lastPulled,
        pushed: _lastPushed,
        problems: List.unmodifiable(_syncProblems),
        server: _syncServer,
        folder: _sync?.resolvedRoot.isNotEmpty == true
            ? _sync!.resolvedRoot
            : _settings.root.trim(),
        keyState: _syncKeyState,
        remoteOps: _remoteOpsLabel,
        listDocs: _listDocsLabel,
        cooldownMinutes: _sync?.cooldownMinutes,
        transport: _transportLabel,
      );

  /// 「本机 5 个 · 网盘 3 个」：清单文档在两端各有多少。
  String get _listDocsLabel {
    final engine = _sync?.lastEngine;
    if (_settings.credential.trim().isEmpty) return '';
    if (engine == null) return tr('还没读取');
    final stats = engine.listStats;
    return tr('本机 {local} 个 · 网盘 {remote} 个',
        args: {'local': '${stats.local}', 'remote': '${stats.remote}'});
  }

  /// 「网盘上一共 N 条操作，其中 M 条是本机写的」。
  ///
  /// 这一行是给排查用的：M 为 0 说明本机的东西一条都没推上去；
  /// N 为 0 说明这个目录里什么都没有（目录或钥匙不对）。
  String get _remoteOpsLabel {
    final engine = _sync?.lastEngine;
    if (_settings.credential.trim().isEmpty) return '';
    if (engine == null) return tr('还没读取');
    final stats = engine.indexStats;
    return tr('{total} 条 · 本机 {mine} 条',
        args: {'total': '${stats.total}', 'mine': '${stats.mine}'});
  }

  /// Open the sync dialog: this device, its state, and everybody else in the vault.
  Future<void> _openSyncStatus() async {
    Haptics.select();
    if (_syncLocked) {
      // 闸门关着：给一个说清楚的弹窗，而不是一句 toast——用户是来问
      // 「同步怎么没动」的，这里要回答「还没有许可证」。
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.surfaceRaised,
          title: Text(tr('同步状态')),
          content: Text(
            tr('还没有许可证 · 同步未启用。\n\n激活后可用：多设备同步、强提醒、外观自定义。'),
            style: TextStyle(fontSize: 13.5, height: 1.5, color: AppColors.inkSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('知道了')),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                _openSettings();
              },
              child: Text(tr('去设置')),
            ),
          ],
        ),
      );
      return;
    }
    final controller = _sync;
    final name = _sync?.deviceNameFor(_settings) ?? tr('这台设备');
    await showSyncStatusDialog(
      context,
      deviceName: name,
      readStatus: _readSyncStatus,
      loadDevices: () async {
        if (controller == null) return const [];
        return controller.listDevices(_settings);
      },
      onRemoveDevice: _settings.canSync ? _forgetDevice : null,
      onOpenSettings: _settings.isComplete ? null : _openSettings,
      onSyncNow: _settings.isComplete
          ? () {
              Haptics.select();
              _syncNow(reason: 'manual');
            }
          : null,
    );
  }

  /// 14:30 — the time of day, without the date.
  String _clockTime(DateTime at) =>
      '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

  /// Ask the platform for the two permission states the settings screen displays.
  Future<void> _refreshPermissions() async {
    final notifications = await ReminderService.notificationsEnabled();
    final exact = await ReminderService.canScheduleExact();
    if (!mounted) return;
    setState(() {
      _notificationsAllowed = notifications;
      _exactAlarmAllowed = exact;
    });
  }

  /// Load from the database, falling back to the sample list on a first run.
  ///
  /// [authoritative] says the database is the truth — which is the case right
  /// after a sync, where an empty table means "the other device deleted
  /// everything", not "this is a fresh install". Without it the old list would
  /// stay on screen and the user would never see the deletions.
  Future<void> _reload({bool authoritative = false}) async {
    try {
      final loaded = await widget.store.loadAll();
      // 按 id 去重：同步偶尔会把同一条落成两行（本地 + 远端各一份），
      // 界面就会显示两张一样的卡 —— 那时删掉一张，另一张跟着消失，
      // 看起来像「删一条丢两条」。库里只留第一条。
      final seen = <String>{};
      final stored = <TaskItem>[
        for (final task in loaded)
          if (seen.add(task.id)) task,
      ];
      final lists = await widget.store.loadLists();
      if (!mounted) return;
      setState(() {
        if (authoritative || stored.isNotEmpty) _tasks = stored;
        // 库里有几个清单就显示几个（外面加固定的一档「全部」）。空库时
        // 不能退回四个预置清单——交付版本首次安装只有「上手」这一条。
        _lists = [tr('全部'), ...lists];
        _loading = false;
      });
    } catch (error) {
      debugPrint('load failed: $error');
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 这一轮里有没有已经提醒过「精确闹钟没开」。只提示一次，别每次保存都弹。
  bool _warnedAboutExactAlarms = false;

  /// 本机刚改过东西：交给 [SyncScheduler] 合并成一到两轮。
  ///
  /// 以前是 1.5 秒——改标题、改时间、改标签各算一次，一次编辑能打出四五轮
  /// （每轮 6 个 HTTP 请求）。现在 30 秒把一次编辑里的所有字段合并成一轮；
  /// 后台期间攒下的改动留到回前台再推。
  void _schedulePush() {
    if (!_settings.canSync) return;
    // 未激活：本地改动只落本地库，不往网盘推。
    if (!syncAllowed) return;
    _cadence.noteLocalChange();
  }

  /// Persist and re-arm the reminder in one step.
  ///
  /// Saving and scheduling must not drift apart: a task whose date changed but
  /// whose alarm did not is precisely the failure this app exists to avoid.
  Future<void> _persist(TaskItem task) async {
    setState(() {
      final index = _tasks.indexWhere((item) => item.id == task.id);
      if (index >= 0) {
        _tasks[index] = task;
      } else {
        _tasks = [..._tasks, task];
      }
    });
    try {
      // 重复规则会让任务住进同名清单，保存时把清单补出来。
      await _ensureList(task.listName);
      await widget.store.upsert(task);
      await ReminderService.cancel(task.id);

      // 重复任务：提醒要排给**下一次**，不是最初那个 dueAt。
      // 以前直接拿 dueAt 去排，今天勾掉之后 dueAt 还是过去的时间，于是
      // 系统里那条到点照样响（用户看到的「已完成也响铃」）。
      var scheduled = task;
      if (task.repeat != RepeatRule.none && task.dueAt != null) {
        final next = nextFutureOccurrence(task, after: DateTime.now());
        if (next == null) return;
        scheduled = task.copyWith(dueAt: next);
      }

      if (!scheduled.done && scheduled.dueAt != null) {
        if (ReminderService.strongEnabledFor(scheduled.strongReminder)) {
          // 强提醒要亮屏，系统得给全屏通知的许可。已经给过就不会再弹窗；没给过
          // 就现在问一句——问的结果决定这条提醒到底弹不弹全屏，所以要排在
          // 排程之前。
          await ReminderService.requestFullScreenIntent();
        }
        final error = await ReminderService.schedule(scheduled);
        if (error != null && mounted) {
          // 排不上就说明白。默默不响，用户只会觉得「这应用不提醒人」。
          // 系统给的错误串又长又难懂，只提示结论；细节进日志。
          debugPrint('schedule failed: $error');
          showToast(context, tr('提醒没排上：检查系统的通知/精确闹钟权限'));
        } else if (scheduled.reminderCount > 0 && mounted) {
          await _makeSureNotificationsAreAllowed();
          // 没有精确闹钟权限时只能排非精确的：系统会把它们攒着发，晚几分钟是
          // 常态。这件事必须说一次，否则用户只会觉得「提醒不准」。
          if (ReminderService.usedInexactAlarms && !_warnedAboutExactAlarms) {
            _warnedAboutExactAlarms = true;
            showToast(context, tr('系统没开「精确闹钟」，提醒可能晚几分钟：设置 → 通知里可以开启'));
          }
        }
      }
    } catch (error) {
      debugPrint('persist failed: $error');
    }
    // 本地变了就尽快推上去，别等轮询。
    _schedulePush();
    // 桌面小组件跟着一起更新：它读的是这份快照。
    unawaited(WidgetBridge.sync(_tasks));
  }

  /// 提醒要响，系统得先允许通知。
  ///
  /// 没允许时当场问一句——用户拒绝了就告诉他提醒不会响，而不是让任务到点
  /// 静悄悄地过去。
  Future<void> _makeSureNotificationsAreAllowed() async {
    final allowed = await ReminderService.notificationsEnabled();
    if (allowed || !mounted) return;
    final granted = await ReminderService.requestNotifications();
    if (!granted && mounted) {
      showToast(context, tr('没有通知权限，这条任务的提醒不会响'));
    }
  }

  String get _title {
    switch (_tab) {
      case 1:
        return tr('tab.lists');
      case 2:
        return tr('tab.calendar');
      default:
        return tr('tab.today');
    }
  }

  String get _dateLabel {
    final now = DateTime.now();
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return tr('{year}年{month}月{day}日 周{weekday}', args: {
      'year': '${now.year}',
      'month': '${now.month}',
      'day': '${now.day}',
      'weekday': tr(weekdays[now.weekday - 1]),
    });
  }

  /// 勾选 / 取消勾选。
  ///
  /// [day] 是「在哪一天勾的」：日历里勾「明天」那一条，记录就落在明天。
  /// 传进来的永远是**原始任务**（不是那天的实例），否则会把 dueAt 改掉，
  /// 整串重复都会挪位置——这是之前「勾完只剩当天」的根因。
  /// 重复任务这一次的「那一天」。
  ///
  /// 列表里传进来的可能只是数据库里那条（dueAt 还是很久以前的起始日），
  /// 也可能只是分组后的展示副本。所以按语义推：
  ///  · 勾完成 → 今天还没做就是今天，否则是下一次；
  ///  · 改回未完成 → 最近一次打过卡的那一天。
  DateTime _occurrenceDayFor(TaskItem task, bool done) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (!done) {
      DateTime? latest;
      for (final stamp in task.completedDays) {
        // dayOfStamp 给的是 `yyyy-mm-dd` 字符串，转成日期再比。
        final at = DateTime.tryParse(dayOfStamp(stamp));
        if (at == null) continue;
        if (latest == null || at.isAfter(latest)) latest = at;
      }
      if (latest != null) return latest;
      return now;
    }
    if (occursOn(task, today) && !isCompletedOn(task, today)) return today;
    final next = nextFutureOccurrence(task, after: now);
    if (next != null) return DateTime(next.year, next.month, next.day);
    return today;
  }

  void _complete(TaskItem task, bool done, {DateTime? day}) {
    Haptics.medium();
    // 列表里传进来的常常是**展示副本**（分组时把 dueAt 换成了那一天，
    // 「近期完成」还会带上完成时刻）。写库必须落回原始那条，
    // 否则把副本的 dueAt 存回去 → 系列起始日被顶到未来 → 任务从列表和
    // 日历上一起消失（圆点也没了）。
    final base = _tasks.firstWhere(
      (item) => item.id == task.id,
      orElse: () => task,
    );
    // 重复任务在「今日」列表里勾掉时，勾的是**今天**这一次；
    // 日历里勾的是那一天（day 有值）。以前统一用 dueAt，于是逾期很久的
    // 每日任务勾完记录落在很久以前，今天依旧显示未完成。
    final at = day ??
        (base.repeat != RepeatRule.none
            ? _occurrenceDayFor(base, done)
            : (base.dueAt ?? DateTime.now()));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(at.year, at.month, at.day);
    // 完成记录要落在**被勾的那一天**：
    //  · 勾的是今天 → 记真实时刻（用户想知道几点做完的）；
    //  · 勾的是别的日子（日历里的明天/补昨天的）→ 记那一天的时刻，
    //    否则「明天的重复」永远勾不上。
    final key = done
        ? (target == today
            ? stampKey(now)
            : stampKey(DateTime(at.year, at.month, at.day, at.hour, at.minute)))
        : dayKey(at);
    final TaskItem next;
    if (base.repeat != RepeatRule.none) {
      final days = [...base.completedDays];
      if (done) {
        if (!days.any((stamp) => dayOfStamp(stamp) == dayKey(at))) days.add(key);
      } else {
        final target = dayKey(at);
        days.removeWhere((stamp) => dayOfStamp(stamp) == target);
      }
      // 只改 completedDays，dueAt / repeat 一律不动。
      next = base.copyWith(completedDays: days);
    } else {
      next = base.copyWith(
        done: done,
        completedAt: done ? DateTime.now() : null,
        clearCompletedAt: !done,
      );
    }
    void_apply(_persist(next));
    _announce(
      done
          ? tr('{title} 已标记完成', args: {'title': task.title})
          : tr('{title} 已改回未完成', args: {'title': task.title}),
      undo: done
          ? () {
              // 撤回：一次性任务改回未完成；重复任务只去掉这一天的记录，
              // 其他日子、dueAt、重复规则都不动。
              final back = base.repeat != RepeatRule.none
                  ? base.copyWith(completedDays: [...base.completedDays])
                  : base.copyWith(
                      done: false,
                      completedAt: null,
                      clearCompletedAt: true,
                    );
              void_apply(_persist(back));
            }
          : null,
    );
  }

  void _delete(TaskItem task, {bool wholeSeries = false}) {
    // 重复任务在列表里是「某一天的那一次」：从列表删掉时只跳过那一天，
    // 不要整串删光。整串删除走详情页的「删除所有」（wholeSeries = true）。
    if (!wholeSeries && task.repeat != RepeatRule.none && task.dueAt != null) {
      _deleteScoped(task, DeleteScope.thisOne, day: task.dueAt);
      return;
    }
    _softDeleteTask(task);
  }

  /// 把**这一条**任务移进「最近删除」。
  ///
  /// 只按 [TaskItem.id] 操作：绝不按标题、清单名或列表下标去找别的任务。
  /// 以前「删除所有重复」会拿 `listName` 去扫同清单的全部任务，连清单一起删，
  /// 结果删一条重复任务会带走一整张清单——用户看到的「删了别的清单」。
  void _softDeleteTask(TaskItem task) {
    // 删除走**和切页回来同一条**路径：先软删除落库，再从库里重新读一遍
    // （`_reload` 会重新去重、重新分组）。
    //
    // 以前这里只 `setState(() => _tasks = plan.remaining)` 做局部 remove：
    // 分组用的还是同一批旧对象，列表里各卡片的 State 也还是按位置匹配的
    // 旧树。被删那张卡的 SizeTransition 停在 0 高度，下一帧下面那条卡
    // 按位置复用了这个 State —— 用户看到的就是「删一条，下面一条也跟着没了」；
    // 切页再回来整棵树重建，它又回来了。局部 remove 是这个问题的一部分。
    void_apply(widget.store.moveToTrash(task.id).then((_) async {
      await ReminderService.cancel(task.id);
      // 删除也要同步出去：以前靠 15 分钟轮询兜底，现在没有定时器了，
      // 漏掉这一句就会「手机上删了，电脑上还在」。
      _schedulePush();
      if (!mounted) return;
      await _reload(authoritative: true);
    }));
    _announce(
      tr('{title} 已删除', args: {'title': task.title}),
      undo: () {
        // 撤回：先按 id 恢复那一行，再走同一条重新加载的路径。
        // 粒子在它原来的位置重新聚拢。
        void_apply(widget.store.restoreTask(task.id).then((_) async {
          _schedulePush();
          if (!mounted) return;
          await _reload(authoritative: true);
        }));
        _reformAt(task.id);
      },
    );
  }

  /// 完成和删除都走这一句提示，格式一样，带一个撤回按钮。
  void _announce(String message, {VoidCallback? undo}) {
    if (!mounted) return;
    showToast(
      context,
      message,
      action:
          undo == null ? null : SnackBarAction(label: tr('撤回'), onPressed: undo),
    );
  }

  /// 粒子在卡片最后出现的位置重新聚拢：任务回到清单时，是「聚回来」的，
  /// 不是「啪地一下出现」。
  void _reformAt(String taskId) {
    final rect = TaskCardFx.lastRectOf(taskId);
    if (rect == null || !mounted) return;
    showParticleReform(context, rect, color: AppColors.inkMeta);
  }

  /// 详情页当前对应的日期（从日历打开时才有值）。
  DateTime? _detailDay;

  /// 删除一条重复任务时，用户可以只删这一条，也可以把这个重复的整组都删掉。
  ///
  /// 「整组」在库里就是**这一行**：重复规则（[TaskItem.repeat]）描述整串，
  /// 不是每发生一次存一行。所以只软删除这一条的 id，绝不按清单名 / 标题 /
  /// 下标去扫其它任务，更不会删清单。
  void _deleteScoped(TaskItem task, DeleteScope scope, {DateTime? day}) {
    if (scope == DeleteScope.series) {
      _softDeleteTask(task);
      return;
    }
    // 「只删这次」：删掉的是**用户点的那个日子**，不是永远今天。
    // 以前这里写死 DateTime.now()，于是在日历里删未来某一天时，跳过的是
    // 今天——那一天的卡当然还在，看着就像「删不掉」。
    if (task.repeat != RepeatRule.none) {
      final target = day ?? DateTime.now();
      final key = '${target.year.toString().padLeft(4, '0')}-'
          '${target.month.toString().padLeft(2, '0')}-'
          '${target.day.toString().padLeft(2, '0')}';
      if (task.skippedDays.contains(key)) {
        // 已经跳过这一天了：别静默什么都不做，直接把界面也刷新一遍。
        setState(() {
          _tasks = [
            for (final item in _tasks) item.id == task.id ? task : item,
          ];
        });
        return;
      }
      final next = task.copyWith(skippedDays: [...task.skippedDays, key]);
      // 先改内存再落库：删完立刻从列表里消失，不等 IO。
      setState(() {
        _tasks = [
          for (final item in _tasks) item.id == task.id ? next : item,
        ];
      });
      void_apply(_persist(next));
      return;
    }
    _delete(task);
  }

  /// 清单页的筛选选项：全部 + 任务里出现过的标签（按名称排序，去重）。
  List<String> get _tagFilters {
    final tags = <String>{
      for (final task in _tasks) ...task.tags,
    }.toList()
      ..sort();
    return [tr('全部'), ...tags];
  }

  /// 确保清单存在；重复规则带来的同名清单在这里被建出来。
  Future<void> _ensureList(String? name) async {
    if (name == null || name.trim().isEmpty) return;
    if (_lists.contains(name)) return;
    try {
      final created = await widget.store.addList(name);
      if (!created || !mounted) return;
      setState(() => _lists = [tr('全部'), ..._lists.skip(1), name]);
    } catch (error) {
      debugPrint('create list failed: $error');
    }
  }

  /// Fire-and-forget a future without tripping the unawaited-future lint.
  void void_apply(Future<void> future) {
    future
        .catchError((Object error) => debugPrint('side effect failed: $error'));
  }

  /// Open the editor.
  ///
  /// A new task and an existing one are different jobs: the first is a capture
  /// form, the second is a detail view that can also delete. Two sheets rather than
  /// one with a flag, so each can be shaped for its purpose.
  ///
  /// [day] 是日历上正在看的那一天：从日历里点「添加」时，新任务的默认时间就是
  /// 那天上午 10 点，而不是「现在」。
  void _openEditor([TaskItem? task, DateTime? day]) {
    Haptics.select();
    final isNew = task == null;
    final target = task ??
        TaskItem(
          id: 'new-${DateTime.now().microsecondsSinceEpoch}',
          title: '',
          dueAt: _defaultDueAt(day),
        );
    // 新任务先给一条浮在键盘上的输入栏：随手记一句就能存，需要细调再展开成
    // 完整编辑页。编辑已有任务仍然直接进详情页——那不是「记一件事」，是「改一件」。
    if (isNew) {
      _openQuickAdd(target);
      return;
    }
    showSpringSheet<void>(
      context,
      builder: (context) => Padding(
        // 手机上这个 10% 的空隙是「弹窗贴着底边走」的呼吸位。平板上弹窗是
        // 从右侧滑出的整高面板，再让掉 10% 就是白扔 80dp 的表单高度。
        padding: AppLayout.of(context).isTablet
            ? EdgeInsets.zero
            : EdgeInsets.only(top: MediaQuery.of(context).size.height * 0.10),
        child: TaskDetailSheet(
          task: target,
          lists: _lists.skip(1).toList(),
          onSave: (saved) => void_apply(_persist(saved)),
          onDelete: (scope) {
            // The confirmation dialog already gave the buzz. Let the card
            // dissolve itself when it is on screen, so the row closes and the
            // rest of the list moves up; fall back to a plain removal when the
            // task is not visible. A whole group goes at once, so there the
            // list just drops them.
            if (scope == DeleteScope.thisOne &&
                TaskCardFx.requestDelete(target.id)) {
              return;
            }
            _deleteScoped(target, scope, day: _detailDay);
          },
        ),
      ),
    );
  }

  /// 打开快捷添加栏，带着一份草稿（默认时间、可选的预填文字）。
  void _openQuickAdd(TaskItem draft) {
    showQuickAdd(
      context,
      draft: draft,
      lists: _lists.skip(1).toList(),
      onSave: (saved) => void_apply(_persist(saved)),
    );
  }

  /// 新任务的默认时间：看的是哪一天就用哪一天的上午 10 点。
  ///
  /// 但时间不能落在过去：任务一建出来就是逾期的，提醒也永远排不上（排程
  /// 要求触发时间严格在未来），用户看到的现象就是「加了任务没有通知，直接
  /// 逾期」。所以时间已经过去时，往后挪到下一个整点。
  static DateTime _defaultDueAt(DateTime? day) {
    final now = DateTime.now();
    if (day == null) {
      // 今日页的添加按钮：随手记的事，落在这个小时剩下的时间里。
      return DateTime(now.year, now.month, now.day, now.hour + 1);
    }
    final target = DateTime(day.year, day.month, day.day, 10);
    if (target.isAfter(now)) return target;
    // 看的就是今天、而 10 点已经过去了：落在今天接下来的整点上。
    if (day.year == now.year && day.month == now.month && day.day == now.day) {
      return DateTime(now.year, now.month, now.day, now.hour + 1);
    }
    // 更早的日子：时间就在那一天，老老实实算逾期。
    return target;
  }

  /// 生成一份新的 12 词同步密钥，并把它存成本机以后用的那个。
  ///
  /// 主密钥不变（已经同步过的任务不用重传），变的只是打开它的钥匙。生成之后
  /// 给这份数据设一个主口令（网盘上的 vault.bin 会被重写）。
  Future<void> _setPassphrase(String passphrase) async {
    final controller = _sync;
    if (controller == null) {
      throw StateError(tr('同步还没准备好，稍后再试'));
    }
    if (!_settings.canSync) {
      throw StateError(tr('先在同步里填好网盘和同步密钥'));
    }
    await controller.setPassphrase(_settings, passphrase);
  }

  /// 立刻用新词解锁并同步一次，电脑端下一次就能读到新的 vault。
  Future<List<String>> _regenerateSyncKey() async {
    final controller = _sync;
    if (controller == null) {
      throw StateError(tr('同步还没准备好，稍后再试'));
    }
    if (!_settings.canSync) {
      throw StateError(tr('先在同步里填好网盘和同步密钥'));
    }
    await controller.unlock(_settings);
    final words = await controller.regenerateSyncKey(_settings);
    // 以后的同步都用新词。
    await _saveSettings(_settings.copyWith(credential: words.join(' ')));
    return words;
  }

  /// 网盘上还没有 vault 时，用这台设备创建第一份，返回 12 词恢复码。
  ///
  /// [settings] 是设置页表单里**现在**这一份（用户可能还没点保存），创建
  /// 用它；建完立刻把 12 词存成本机的同步密钥：它只在弹窗里出现一次，不存的话
  /// 下一轮同步又要用户手抄一遍。controller 不重建——它已经用新主密钥解锁了，
  /// 重建只会白算一次 Argon2id。
  Future<List<String>> _createVaultOnDrive(
      SyncSettings settings, String passphrase) async {
    final controller = _sync;
    if (controller == null) {
      throw StateError(tr('同步还没准备好，稍后再试'));
    }
    if (!settings.isComplete) {
      throw StateError(tr('先在同步里填好网盘地址、账号和应用密码'));
    }
    final words = await controller.createVaultOnDrive(settings, passphrase);
    final credential = words.join(' ');
    final resolved = controller.resolvedRoot.trim();
    // 目录也记下来：留空创建在 remindsync，设置页从此显示的是真地址。
    final next = settings.copyWith(
      credential: credential,
      root: resolved.isEmpty ? settings.root : resolved,
    );
    await _persistSettings(next);
    if (!mounted) return words;
    setState(() {
      _settings = next.copyWith(deviceId: _settings.deviceId);
      _lastSyncAt = DateTime.now();
      _lastSyncFailed = false;
      _lastPulled = 0;
      _lastPushed = 0;
      // 第一轮推送失败时 controller 会带出一句原因：vault 建好了、任务没上去，
      // 不能让用户以为整份数据已经在网盘上了。
      final warning = controller.lastCreateWarning;
      _lastSyncLabel = warning == null
          ? tr('已创建 · {clock}', args: {'clock': _clockOf(DateTime.now())})
          : tr('已创建，但任务还没上传：{msg}', args: {'msg': warning});
    });
    // 这一轮已经推过本机任务：记成功，好让「回前台要不要补一轮」从此刻算起。
    // 钥匙已经在 controller 手里，下一次自动同步不必再算一次 Argon2id。
    _noteSyncSucceeded(DateTime.now());
    unawaited(_seedLanVault());
    return words;
  }

  /// 探测网盘上有没有 vault.bin：设置页据此决定显示「创建」还是「连接」。
  Future<bool> _probeVault(SyncSettings settings) async {
    final controller = _sync;
    if (controller == null) {
      throw StateError(tr('同步还没准备好，稍后再试'));
    }
    // 未激活：一个请求都不发（同步整块都关着）。
    if (!syncAllowed) return controller.hasVault;
    return controller.probeVault(settings);
  }

  /// 把同步设置写回磁盘，**不**重建 controller、也不立刻跑一轮同步。
  ///
  /// [_saveSettings] 会重建 controller 并同步一次，那是给「用户改了表单」用的；
  /// 创建 vault 之后这两件事都已经做过（controller 刚建好并推完一轮），再做
  /// 一遍既浪费一次 Argon2id，也可能多撞一次限流。
  Future<void> _persistSettings(SyncSettings settings) async {
    try {
      final store = await SyncSettingsStore.open();
      await store.save(settings.copyWith(deviceId: _settings.deviceId));
    } on SyncSettingsError catch (error) {
      if (mounted) showToast(context, error.message);
    }
  }

  /// 把一台设备从同步列表里去掉（只删它在网盘上的在场记录）。
  Future<void> _forgetDevice(SyncDevice device) async {
    final controller = _sync;
    if (controller == null) return;
    await controller.forgetDevice(_settings, device);
  }

  /// 打开「近期完成」：单独一页，最近七天完成的任务。
  ///
  /// 那一页里左滑一条，就把它改回未完成——已经做完的事，偶尔还是需要重新捡起来；
  /// 右滑打开它的详情。
  Future<void> _openRecent() async {
    Haptics.select();
    final recent = RecentScreen.recentCompleted(_tasks);
    if (recent.isEmpty) {
      showToast(context, tr('最近七天还没有完成的任务'));
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => RecentScreen(
          tasks: recent,
          onReopen: _reopenFromRecent,
          onOpen: (task) => _openEditor(task),
        ),
      ),
    );
    // 回到首页重新读一次库：那一页里改过状态，以库为准，
    // 免得列表和日历各自拿着一份副本。
    if (mounted) await _reload();
  }

  /// 「近期完成」里左滑：把一条改回未完成。
  ///
  /// 一次性任务清 done/completedAt 就够；**重复任务的完成记录在 completedDays**，
  /// done 一直是 false —— 以前只清 done，于是提示「已改回未完成」但什么都没变。
  void _reopenFromRecent(TaskItem task) {
    if (task.repeat != RepeatRule.none) {
      // 「近期完成」里每一条对应**一次**打卡，时间就存在 completedAt 上。
      // 明确按那一天撤回：靠猜「最近一次」有可能撤到别的那一天上去。
      _complete(task, false, day: task.completedAt);
      return;
    }
    final back = task.copyWith(
      done: false,
      completedAt: null,
      clearCompletedAt: true,
    );
    void_apply(_persist(back));
  }

  /// 「最近删除」：删掉的任务和清单留一天，都能要回来。
  Future<void> _openTrash() async {
    Haptics.select();
    final tasks = await widget.store.loadTrash();
    final lists = await widget.store.loadTrashLists();
    if (!mounted) return;
    final entries = <TrashEntry>[
      for (final task in tasks) TrashEntry.task(task),
      for (final list in lists) TrashEntry.list(list.name, list.deletedAt),
    ]..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    if (entries.isEmpty) {
      showToast(context, tr('最近删除是空的'));
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => TrashScreen(
          entries: entries,
          onRestore: (task) {
            void_apply(widget.store.restoreTask(task.id));
            _schedulePush();
          },
          onRestoreList: (name) {
            void_apply(widget.store.restoreList(name));
            _schedulePush();
          },
          onPurgeAll: () async {
            // 立刻清空 = 把「等到过期」这一刻提前到现在。
            await widget.store.purgeTrash(keep: Duration.zero);
            _schedulePush();
          },
        ),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _openSettings() async {
    // 设置页里能改底部栏样式，回来要重建一次。
    Haptics.select();
    // Re-read the permissions first: the user may have toggled them in the system
    // settings since the app started.
    await _refreshPermissions();
    if (!mounted) return;
    final open = _tasks.where((task) => !task.done).length;
    final overdue = _tasks.where((task) => task.isOverdue).length;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          backgroundColor: AppColors.canvas,
          body: SettingsScreen(
            taskCount: _tasks.length,
            openCount: open,
            overdueCount: overdue,
            notificationsAllowed: _notificationsAllowed,
            exactAlarmAllowed: _exactAlarmAllowed,
            onOpenData: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => DataScreen(tasks: _tasks),
                ),
              );
            },
            onOpenTrash: _openTrash,
            onOpenRecent: _openRecent,
            onTestReminder: null,
            onTestNormal: () => ReminderService.showTestNormal(),
            onTestStrong: () => ReminderService.showTestStrong(),
            onRequestNotifications: () async {
              final allowed = await ReminderService.requestNotifications();
              if (!mounted) return allowed;
              setState(() => _notificationsAllowed = allowed);
              // 权限刚拿到时发一条确认通知：系统只有真的收到过通知，
              // 才会在通知设置里把分类列出来。
              if (allowed) {
                await ReminderService.showNow();
              }
              return allowed;
            },
            onShowTestNotification: () => ReminderService.showNow(),
            onOpenNotificationSettings: () {
              ReminderService.openNotificationSettings();
            },
            onRegenerateSyncKey: _regenerateSyncKey,
            onSetPassphrase: _setPassphrase,
            onCreateVault: _createVaultOnDrive,
            onProbeVault: _probeVault,
            onOpenExactAlarm: () async {
              await ReminderService.openExactAlarmSettings();
              // Coming back from the system page does not rebuild anything, so ask the
              // platform again rather than trusting the value we arrived with.
              final allowed = await ReminderService.canScheduleExact();
              if (mounted) setState(() => _exactAlarmAllowed = allowed);
              return allowed;
            },
            onSave: _saveSettings,
            onReplayGuide: _replayGuide,
            lists: _lists.skip(1).toList(),
            onAddList: (name) async {
              final added = await widget.store.addList(name);
              await _reload();
              // 清单也是要同步的东西：建完立刻推，别等下一轮轮询。
              _schedulePush();
              return added;
            },
            onRenameList: (from, to) async {
              await widget.store.renameList(from, to);
              await _reload();
              _schedulePush();
            },
            onDeleteList: (name) async {
              await widget.store.deleteList(name);
              await _reload();
              _schedulePush();
            },
            onSync: (settings) async {
              // The form may hold edits that were never saved; sync what the user is
              // looking at, then persist it so the two cannot disagree.
              await _saveSettings(settings);
              final outcome = await _runSync();
              if (outcome == null) return;
              if (!mounted) return;
              // 成功就说「已同步」+ 时间；只有真失败才保留失败原因。
              setState(() => _lastSyncLabel = outcome.ok
                  ? tr('已同步 · {clock}', args: {'clock': _clockOf(DateTime.now())})
                  : outcome.message);
              await _reload();
              // 电脑端带回来的任务也要有人替它们排提醒。
              await _rearmReminders();
              if (!context.mounted) return;
              showToast(context, outcome.message);
            },
            onThemeChanged: (label) =>
                widget.onThemeMode?.call(_themeModeFromLabel(label)),
            onLanguageChanged: (label) {
              if (widget.onLocaleChange != null) {
                final l = label == tr('简体中文')
                    ? const Locale('zh', 'CN')
                    : const Locale('en');
                widget.onLocaleChange!(l);
              }
            },
            onExport: () async => Backup.encode(_tasks),
            onImport: (json) async {
              final imported = Backup.decode(json);
              for (final task in imported) {
                await widget.store.upsert(task);
              }
              await _reload();
              // 导进来的是本机的新数据，得让网盘也看见。
              _schedulePush();
              return imported.length;
            },
            onClearTasks: () async {
              for (final task in _tasks) {
                await widget.store.delete(task.id);
                ReminderService.cancel(task.id);
              }
              // 清单也要一起清：只删任务会剩下一堆空清单，用户会觉得「清空了怎么还有东西」。
              for (final name in _lists.toList()) {
                if (name == tr('全部')) continue;
                await widget.store.deleteList(name);
              }
              await _reload();
              // 清空也要推：否则另一台设备下次同步又把它们带回来。
              _schedulePush();
            },
            lastSyncLabel: _lastSyncLabel,
            // 冷却期间把「约 X 分钟后再试」也带进设置页：用户是在这里点
            // 「立即同步」的，报 503 原文没有用。
            syncCooldownLabel: _rateLimited ? _cooldownLabel : null,
            lanEnabled: _lan.enabled,
            lanStatus: _lanStatus,
            onLanEnabledChanged: (enabled) {
              void_apply(_setLanEnabled(enabled));
            },
            onPairLan: _pairLanDevice,
            initialThemeLabel: _themeLabelFromMode(widget.themeMode),
            initialLanguage: _language,
            initialSettings: _settings,
            syncHasVault: _sync?.hasVault ?? false,
            syncUnlocked: _sync?.isUnlocked ?? false,
            upcomingTasks: _tasks,
          ),
        ),
      ),
    );
    // 设置页里能换底部栏样式，回到首页重建一次。
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // Colours are read from AppColors, which is not an InheritedWidget, so nothing
    // would otherwise mark this screen dirty when the mode changes. Reading the
    // theme here creates that dependency: a light/dark switch rebuilds the screen
    // and every card on it picks up the new palette.
    Theme.of(context);
    final layout = AppLayout.of(context);

    return Scaffold(
      // canvas：开背景时透明，关背景等同 page。
      backgroundColor: AppColors.canvas,
      body: layout.threePane
          // 平板横屏：三栏。安全区交给这一层，两块面板整体落在状态栏和手势条
          // 之内——面板是有圆角的盒子，不能再像手机那样把标题顶到刘海底下。
          ? SafeArea(child: _threePane(context, layout))
          : SafeArea(
              top: false,
              bottom: false,
              child: _singleColumn(context, layout),
            ),
      // The bar paints over the content on purpose: its rounded top corners only read
      // as corners if the list scrolls behind them. The lists reserve [bottomBarHeight]
      // at the end so the last card still clears it.
      extendBody: !layout.useRail,
      bottomNavigationBar: layout.useRail ? null : _bottomBar(),
    );
  }

  /// 手机 / 平板竖屏：原来的单列 + 底部栏。
  Widget _singleColumn(BuildContext context, AppLayout layout) {
    return Stack(
      children: [
        Column(
          children: [
            _Header(
              title: _title,
              subtitle: _dateLabel,
              onSettings: _openSettings,
              settingsKey: _guideSettingsKey,
              syncIcon: _syncIcon,
              syncing: _syncing,
              onSyncStatus: _openSyncStatus,
              showSync: syncEntryVisible(_settings),
            ),
            _headerDivider(),
            Expanded(
              child: _loading
                  ? const _Loading()
                  // 平板上把正文收在 980dp 里并居中：一行拉满 1400dp 会很难读。
                  : Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(maxWidth: layout.contentMaxWidth),
                        child: _body(),
                      ),
                    ),
            ),
          ],
        ),
        // 「今」浮在日历页的右下角，比底部栏高出 60dp。
        //
        // 它不能挂在底部栏里：底部栏是一块有边界的盒子，伸出去的那截按钮
        // 不参与命中测试，只有压进栏里的十几像素能点。放在页面这一层，整颗
        // 按钮都点得动。
        if (_tab == 2)
          Positioned(
            right: 16,
            bottom: contentBottomPadding(context),
            child:
                TodayButton(onTap: () => _calendarKey.currentState?.goToToday()),
          ),
        // 剪贴板里刚复制的那句话：问一句要不要建成任务，就浮在底部栏上方。
        if (_clipboardText != null)
          Positioned(
            left: 16,
            right: 16,
            bottom: layout.useRail ? 24 : bottomBarHeight(context) + 10,
            child: _clipboardCard(),
          ),
      ],
    );
  }

  /// 平板横屏的三栏：左「清单 / 月历」、右「公共区域」、最右竖排导航。
  ///
  /// 和桌面端同一套比例：两块面板 3 : 2，中间 10dp，外层 10dp，导航固定
  /// [AppLayout.railWidth]（76dp）。
  Widget _threePane(BuildContext context, AppLayout layout) {
    // 导航那一列占掉的横向空间：外层 10 + 导航 76 + 间距 10。
    // 浮在面板上的东西（「今」按钮、剪贴板卡片）都要避开它。
    final railEdge = 10 + layout.railWidth + 10;
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 3, child: _Panel(child: _listsPane())),
              const SizedBox(width: 10),
              Expanded(flex: 2, child: _Panel(child: _commonPane(context))),
              const SizedBox(width: 10),
              SizedBox(
                width: layout.railWidth,
                child: Center(
                  child: TabBarRail(
                    index: _tab,
                    onSelect: (index) {
                      Haptics.select();
                      setState(() => _tab = index);
                    },
                    onAdd: () => _openEditor(),
                    todayKey: _guideTodayKey,
                    listsKey: _guideListsKey,
                    calendarKey: _guideCalendarKey,
                    addKey: _guideAddKey,
                  ),
                ),
              ),
            ],
          ),
        ),
        // 「今」浮在右栏（当天清单）的右下角：换到别的月份之后一键回来。
        if (_tab == 2)
          Positioned(
            right: railEdge + 16,
            bottom: 26,
            child:
                TodayButton(onTap: () => _calendarKey.currentState?.goToToday()),
          ),
        if (_clipboardText != null)
          Positioned(
            left: 20,
            right: railEdge + 20,
            bottom: 24,
            child: _clipboardCard(),
          ),
      ],
    );
  }

  /// 左栏：清单板块。日历 tab 上换成月历（和桌面端一样，点日期看右边）。
  Widget _listsPane() {
    if (_loading) return const _Loading();
    if (_tab == 2) {
      // 只画月历：当天清单在右栏，两块面板共用一份「看的是哪一天」。
      return CalendarScreen(
        key: _calendarKey,
        part: CalendarPart.month,
        link: _calendarLink,
        tasks: _tasks,
        onComplete: _complete,
        onDelete: _delete,
        onEdit: (task, day) {
          _detailDay = day;
          _openEditor(task);
        },
        onAddAt: (day) => _openEditor(null, day),
        onSaveEdit: _saveFromCalendar,
      );
    }
    return ListsScreen(
      tasks: _tasks,
      // 清单已经移除：这里传的是「全部 + 任务上出现过的标签」。
      lists: _tagFilters,
      heading: tr('清单'),
      // 「今日」只在右栏不是今日页时才接进左栏：同一张卡一屏出现两次没有意义
      // （桌面端也是这么分的——今日页在公共区域里时，左边就不重复它）。
      includeToday: _tab != 0,
      // 左栏按「先填满左列再填右列」排：逾期 / 今日 / 近三日 一列，
      // 近七日 / 近十五日 一列。
      columnMajor: true,
      onComplete: _complete,
      onDelete: _delete,
      onEdit: (task) => _openEditor(task),
      onRefresh: _refreshFromDrive,
    );
  }

  /// 右栏（公共区域）：当前 tab 的整页内容。
  Widget _commonPane(BuildContext context) {
    return Column(
      children: [
        _Header(
          embedded: true,
          title: _title,
          // 日历的日期在下面那条头条里，这里说的是「怎么用」。
          subtitle: _tab == 2 ? tr('点一天看那天的安排') : _dateLabel,
          onSettings: _openSettings,
          settingsKey: _guideSettingsKey,
          syncIcon: _syncIcon,
          syncing: _syncing,
          onSyncStatus: _openSyncStatus,
          showSync: syncEntryVisible(_settings),
        ),
        _headerDivider(),
        Expanded(
          child: _loading
              ? const _Loading()
              : _tab == 2
                  // 日历 tab：右边只画当天那一块（左栏是月历）。
                  ? CalendarScreen(
                      part: CalendarPart.day,
                      link: _calendarLink,
                      tasks: _tasks,
                      onComplete: _complete,
                      onDelete: _delete,
                      onEdit: (task, day) {
                        _detailDay = day;
                        _openEditor(task);
                      },
                      onAddAt: (day) => _openEditor(null, day),
                      onSaveEdit: _saveFromCalendar,
                    )
                  : _body(embedded: true),
        ),
      ],
    );
  }

  /// 有背景时只把线透明化，高度照留（删掉会让内容整体上移）。
  Widget _headerDivider() => Divider(
        height: 1,
        thickness: 1,
        color: AppBackground.instance.enabled
            ? Colors.transparent
            : AppColors.divider,
      );

  /// 剪贴板那条卡片：问一句要不要把刚复制的文字建成任务。
  Widget _clipboardCard() {
    return Center(
      child: ConstrainedBox(
        // 平板上别让这条卡片横跨 1200dp：内容只有一行字。
        constraints: const BoxConstraints(maxWidth: 520),
        child: ClipboardOfferCard(
          text: _clipboardText!,
          title: _clipboardTitle,
          dueAt: _clipboardDue ?? DateTime.now(),
          reminders: _clipboardReminders,
          onAdd: (title, due, reminders) =>
              _addFromClipboard(title, due, reminders),
          onDismiss: _dismissClipboard,
        ),
      ),
    );
  }

  /// 底部栏（手机 / 平板竖屏）。
  Widget _bottomBar() {
    return TabBarFloating(
      index: _tab,
      onSelect: (index) {
        Haptics.select();
        setState(() => _tab = index);
      },
      onAdd: () => _openEditor(),
      todayKey: _guideTodayKey,
      listsKey: _guideListsKey,
      calendarKey: _guideCalendarKey,
      addKey: _guideAddKey,
    );
  }

  /// 日历里改过一条（「重复任务只跳过这一天」）：先更新内存，再落库。
  void _saveFromCalendar(TaskItem task) {
    setState(() {
      _tasks = [
        for (final item in _tasks) item.id == task.id ? task : item,
      ];
    });
    void_apply(_persist(task));
  }

  /// 当前 tab 的整页内容。
  ///
  /// [embedded] 为 true 表示这块内容被放进了三栏里的某一栏（不是整屏）：
  /// 清单页这时不再画第二个搜索框——搜索留在左栏那一份，屏幕上只该有一个
  /// 输入框，否则用户分不清打进去的字会筛哪一边。
  Widget _body({bool embedded = false}) {
    switch (_tab) {
      case 1:
        return ListsScreen(
          tasks: _tasks,
          // 清单已经移除：这里传的是「全部 + 任务上出现过的标签」。
          lists: _tagFilters,
          showSearch: !embedded,
          onComplete: _complete,
          onDelete: _delete,
          onEdit: (task) => _openEditor(task),
          onRefresh: _refreshFromDrive,
        );
      case 2:
        return CalendarScreen(
          key: _calendarKey,
          tasks: _tasks,
          onComplete: _complete,
          onDelete: _delete,
          // 记下「看的是哪一天」：详情页里「只删这一次」要删那一天。
          onEdit: (task, day) {
            _detailDay = day;
            _openEditor(task);
          },
          onAddAt: (day) => _openEditor(null, day),
          // 重复任务「只删这一次」：写库 + 刷新界面（否则看着像没生效）。
          onSaveEdit: _saveFromCalendar,
        );
      default:
        return TodayList(
          tasks: _tasks,
          onComplete: _complete,
          onDelete: _delete,
          onEdit: (task) => _openEditor(task),
          onRefresh: _refreshFromDrive,
        );
    }
  }

  /// 下拉刷新：去网盘上取一次，然后把结果读回界面。
  ///
  /// 用户自己伸手要的那一下，值得等：转圈结束之前不松手，直到数据真的换过。
  Future<void> _refreshFromDrive() async {
    if (!_settings.isComplete) {
      showToast(context, tr('还没设置网盘，先去设置里填上'));
      return;
    }
    if (!_settings.canSync) {
      showToast(context, tr('还没填同步密钥，去设置里填上才能读网盘上的数据'));
      return;
    }
    // 冷却期内一个请求都不发（这是把免费额度留给真正需要的时候），但要
    // 告诉用户为什么拉完什么都没变，而不是让转圈自转一圈就没了。
    if (_rateLimited) {
      showToast(context, _cooldownLabel);
      return;
    }
    await _syncNow(reason: 'pull');
  }
}

/// A quiet placeholder while the database opens; the list is usually one frame away.
class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
              strokeWidth: 2, color: AppColors.inkTertiary),
        ),
      );
}

/// 平板三栏里的一块面板：和桌面端同一个外壳——细边、大圆角、轻轻浮起。
///
/// 面板自己只负责「裁进圆角」；里面的内容各管各的滚动（左栏是一张列表，
/// 右栏是一整页），所以这里不能套 SingleChildScrollView——套了就没有高度可
/// 分了，里面的 Expanded 会直接报「无限高度」。
class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        // surfaceRaised 跟着主题和「自定义背景」一起变：浅色是白、深色是
        // 深灰、开背景时半透明。
        color: AppColors.surfaceRaised,
        borderRadius: AppRadius.sheet,
        border: Border.all(color: AppColors.surfaceBorder),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A0A0A0A),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
          BoxShadow(
            color: Color(0x0D0A0A0A),
            blurRadius: 28,
            offset: Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Large page title with the date under it and the settings hexagon on the right.
class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.subtitle,
    required this.onSettings,
    required this.syncIcon,
    required this.syncing,
    required this.onSyncStatus,
    required this.showSync,
    this.settingsKey,
    this.embedded = false,
  });

  final String title;
  final String subtitle;
  final VoidCallback onSettings;

  /// 聚光灯引导用来定位齿轮按钮的那颗 key（只有首页会传）。
  final Key? settingsKey;

  /// The cloud that says how the sync is doing.
  final String syncIcon;

  /// Whether a sync pass is running right now — the cloud breathes while it is.
  final bool syncing;

  /// 打开「同步状态」弹窗。
  final VoidCallback onSyncStatus;

  /// 顶栏画不画那朵云。
  ///
  /// 只有「试用期内或已激活」并且「保存过一份填全的网盘设置」时才画
  /// （[syncEntryVisible]）：没配网盘的人看到一朵点了也没内容的云只会困惑，
  /// 试用到期的人更不该看见同步入口。不画的时候整颗按钮都不在，
  /// 不留一个空位。
  final bool showSync;

  /// 这块标题在面板里（平板三栏的右栏）。
  ///
  /// 状态栏那一截由面板的外边距让开，这里只留面板自己的内边距——不然
  /// 刘海的高度会被算两遍，标题平白往下掉一大截。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    // 横屏平板纵向只有 700–800dp：标题与日期并成一行，把高度还给列表。
    final compact = AppLayout.of(context).useRail;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        embedded ? 16 : topInset(context) + (compact ? 4 : 10),
        10,
        embedded ? 8 : (compact ? 6 : 12),
      ),
      child: Row(
        crossAxisAlignment:
            compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Expanded(
            child: compact
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(title, style: AppText.pageTitle),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.pageSubtitle,
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: AppText.pageTitle),
                      const SizedBox(height: 2),
                      Text(subtitle, style: AppText.pageSubtitle),
                    ],
                  ),
          ),
          // 左边那朵云说同步的状态：点开就知道现在是谁在同步、同步得怎么样。
          //
          // 同步进行中它会轻轻起伏——图标本身不动，动的只是那口气，用户一眼
          // 就知道「它正在干活」，而不是「它卡住了」。
          //
          // 没配网盘 / 试用到期时这颗按钮整个不出现（见 [showSync]）。
          if (showSync)
            IconButton(
              onPressed: onSyncStatus,
              icon: syncing
                  ? BusyAppIcon(syncIcon,
                      size: 28, color: AppColors.inkSecondary)
                  : AppIcon(syncIcon, size: 28, color: AppColors.inkSecondary),
              tooltip: tr('同步状态'),
            ),
          // 「近期完成」不再放顶栏：它挪到 设置 → 我的数据 里，
          // 顶栏只留「同步」和「设置」两枚，顶部更安静。
          IconButton(
            key: settingsKey,
            onPressed: onSettings,
            icon: AppIcon(AppIcons.hexagon,
                size: 28, color: AppColors.inkSecondary),
            tooltip: tr('设置'),
          ),
        ],
      ),
    );
  }
}

/// The grouped task list used by the Today screen.
class TodayList extends StatelessWidget {
  const TodayList({
    super.key,
    required this.tasks,
    required this.onComplete,
    required this.onDelete,
    required this.onEdit,
    this.onRefresh,
  });

  final List<TaskItem> tasks;
  final void Function(TaskItem, bool) onComplete;
  final void Function(TaskItem) onDelete;
  final void Function(TaskItem) onEdit;

  /// 往下拉的时候去网盘上取一次数据。
  final Future<void> Function()? onRefresh;


  /// 分组排布：手机上一条竖列；平板**这块面板真的够宽**时两列并排。
  ///
  /// 分组标题跟着自己那一列走，所以「今日 3」和「近三日 4」各自成块，
  /// 不会出现标题在一列、卡片跑到另一列的情况。
  ///
  /// 判据是这块列表自己的宽度（[LayoutBuilder] 的 constraints.maxWidth），
  /// 不是整屏宽：三栏的右栏只有整屏 2/5，用整屏判断会排成两列，每张卡只剩
  /// 二百出头——标题被截断，第二行（逾期 / 时间 / 铃铛 / 标签）直接溢出。
  /// 手机上 threePane 为 false，永远是单列，和以前一模一样。
  Widget _groupBlocks(BuildContext context, List<TaskGroup> groups) {
    Widget block(TaskGroup group) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 10, top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(group.label, style: AppText.groupHeader),
                const SizedBox(width: 8),
                Text(
                  '${group.tasks.length}',
                  style: AppText.groupHeader
                      .copyWith(color: AppColors.inkTertiary, fontSize: 14),
                ),
              ],
            ),
          ),
          for (final task in group.tasks)
            Padding(
              // 同一位置换了任务时，让 Element 按 id 重新配对：
              // 没有 key 的话，删掉中间一条后下面那条会继承退场动画的零高度。
              key: ValueKey('task_row_${task.id}'),
              padding: const EdgeInsets.only(bottom: 10),
              child: TaskCard(
                // 稳定 key：删除后重建列表时按任务 id 复用 State，
                // 而不是按位置（「假消失」的根因）。
                key: ValueKey(task.id),
                // 卡片显示的是哪一天，就按那一天判断完成状态：
                // 重复任务明天那一次显然还没做，不该显示「已完成的返回箭头」。
                day: task.dueAt ?? DateTime.now(),
                task: task,
                // 重复任务勾的是**卡片显示的那一天**；以前只传 done，
                // _complete 就用 DateTime.now() 算，显示的若是明天就永远勾错日子。
                onComplete: (done) => onComplete(task, done),
                onDelete: () => onDelete(task),
                onEdit: () => onEdit(task),
              ),
            ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns =
            AppLayout.of(context).twoColumnsIn(constraints.maxWidth);
        if (!twoColumns) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final group in groups) block(group)],
          );
        }

        // 两列：成对的放一行，落单的那个占一整行。
        final rows = <Widget>[];
        for (var i = 0; i < groups.length; i += 2) {
          if (i + 1 >= groups.length) {
            rows.add(block(groups[i]));
            continue;
          }
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: block(groups[i])),
                const SizedBox(width: 14),
                Expanded(child: block(groups[i + 1])),
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = groupTasks(tasks, onlySoon: true);
    if (groups.isEmpty) {
      // 空列表也要能下拉刷新：那里套一层可滚动的空壳，好让「今天没有待办」
      // 的时候也拉得出网盘上的新任务。
      final empty = EmptyState(
        title: tr('今天没有待办'),
        hint: tr('轻触右下角的加号添一条，提醒会准时响。'),
        icon: AppIcons.listCheck,
      );
      if (onRefresh == null) return empty;
      return RefreshIndicator(
        onRefresh: onRefresh!,
        color: AppColors.ink,
        backgroundColor: AppColors.canvas,
        displacement: 28,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: empty,
            ),
          ),
        ),
      );
    }
    // 最该处理的那一条：贴在顶部，往下翻也一直在。
    final urgent = mostUrgent(tasks);
    final banner = urgent == null ? null : _UrgentBanner(task: urgent);
    final list = SwipeResetOnScroll(
      child: ListView(
        // 夹住边缘（内容装得下就拖不动），但仍然允许下拉刷新：
        // RefreshIndicator 需要「可滚动」才会响应手势。
        physics: const AlwaysScrollableScrollPhysics(
          parent: ClampingScrollPhysics(),
        ),
        padding: EdgeInsets.fromLTRB(16, 14, 16, contentBottomPadding(context)),
        children: [
          if (banner != null) ...[
            banner,
            const SizedBox(height: 12),
          ],
          _groupBlocks(context, groups),
        ],
      ),
    );
    if (onRefresh == null) return list;
    // 下拉刷新：指示器包在可滚动的部件外面，靠它收到的滚动通知判断用户是不是
    // 在往下拉。
    return RefreshIndicator(
      onRefresh: onRefresh!,
      color: AppColors.ink,
      backgroundColor: AppColors.canvas,
      displacement: 28,
      child: list,
    );
  }
}

/// The docked bottom bar.
///
/// Full width, 72dp of content plus the system's bottom inset (gesture pill or
/// navigation buttons), rounded 16dp on the two top corners, and four evenly spaced
/// glyphs: three destinations and the add button.
///
/// It is a `bottomNavigationBar` rather than a floating pill so it can paint into the
/// system area; the extra height comes from `MediaQuery.padding.bottom`, and the lists
/// above reserve [bottomBarHeight] so nothing ends up underneath it.

/// 平板上的竖排导航：右侧一枚浮起的胶囊，上下居中。
///
/// 和底部栏是同一组图标、同一套反馈，只是方向换了——平板的拇指落点在
/// 两侧，不在正下方；横屏时底部还会顶到手势条。
class TabBarRail extends StatelessWidget {
  const TabBarRail({
    super.key,
    required this.index,
    required this.onSelect,
    required this.onAdd,
    this.todayKey,
    this.listsKey,
    this.calendarKey,
    this.addKey,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  /// 聚光灯引导的定位点（见 `spotlight_tour.dart`）。不传就和以前一样。
  final Key? todayKey;
  final Key? listsKey;
  final Key? calendarKey;
  final Key? addKey;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: AppearanceAccess.floatingBarRadius,
      border: Border.all(color: AppColors.surfaceBorder),
      child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RailIcon(
            key: todayKey,
            svg: AppIcons.listCheck,
            active: index == 0,
            label: tr('tab.today'),
            onTap: () => onSelect(0),
          ),
          const SizedBox(height: 6),
          _RailIcon(
            key: listsKey,
            svg: AppIcons.cards,
            active: index == 1,
            label: tr('tab.lists'),
            onTap: () => onSelect(1),
          ),
          const SizedBox(height: 6),
          _RailIcon(
            key: calendarKey,
            svg: AppIcons.calendar,
            active: index == 2,
            label: tr('tab.calendar'),
            onTap: () => onSelect(2),
          ),
          const SizedBox(height: 12),
          // 加号和三个 tab 之间留一道缝：它是动作，不是导航。
          Container(
            width: 26,
            height: 1,
            color: AppColors.divider,
          ),
          const SizedBox(height: 12),
          Material(
            key: addKey,
            color: AppColors.ink,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () {
                Haptics.select();
                onAdd();
              },
              child: SizedBox(
                width: 52,
                height: 52,
                child: Icon(Icons.add_rounded, size: 28, color: AppColors.onInk),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _RailIcon extends StatelessWidget {
  const _RailIcon({
    super.key,
    required this.svg,
    required this.active,
    required this.label,
    required this.onTap,
  });

  final String svg;
  final bool active;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      selected: active,
      child: Tooltip(
        message: label,
        child: Material(
          color: active ? AppColors.surface : Colors.transparent,
          // 选中态的底色圆角也跟卡片/底栏走，不写死 24。
          borderRadius: AppRadius.control,
          child: InkWell(
            borderRadius: AppRadius.control,
            onTap: onTap,
            child: SizedBox(
              width: 56,
              height: 52,
              child: Center(
                child: AppIcon(
                  svg,
                  size: 28,
                  color: active ? AppColors.ink : AppColors.inkTertiary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TabBarFloating extends StatelessWidget {
  const TabBarFloating({
    super.key,
    required this.index,
    required this.onSelect,
    required this.onAdd,
    this.todayKey,
    this.listsKey,
    this.calendarKey,
    this.addKey,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  /// 聚光灯引导的定位点（见 `spotlight_tour.dart`）。不传就和以前一样。
  final Key? todayKey;
  final Key? listsKey;
  final Key? calendarKey;
  final Key? addKey;

  @override
  Widget build(BuildContext context) {
    final inset = bottomInset(context);
    final tabs = [
      _TabIcon(
          key: todayKey,
          svg: AppIcons.listCheck,
          active: index == 0,
          label: tr('tab.today'),
          onTap: () => onSelect(0)),
      _TabIcon(
          key: listsKey,
          svg: AppIcons.cards,
          active: index == 1,
          label: tr('tab.lists'),
          onTap: () => onSelect(1)),
      _TabIcon(
          key: calendarKey,
          svg: AppIcons.calendar,
          active: index == 2,
          label: tr('tab.calendar'),
          onTap: () => onSelect(2)),
    ];

    if (AppearanceAccess.floatingTabBar) {
      // 悬浮样式：三个图标装在一个胶囊里，加号是旁边独立的圆钮，
      // 中间留 12dp 的空隙，底下的内容能透出来。
      // 读生效值：试用到期后回到默认的通栏，激活后自动恢复悬浮。
      final radius = AppearanceAccess.floatingBarRadius;
      // 悬浮胶囊里的图标小一号。
      final compactTabs = [
        _TabIcon(
            key: todayKey,
            svg: AppIcons.listCheck,
            active: index == 0,
            label: tr('tab.today'),
            size: 26,
            onTap: () => onSelect(0)),
        _TabIcon(
            key: listsKey,
            svg: AppIcons.cards,
            active: index == 1,
            label: tr('tab.lists'),
            size: 26,
            onTap: () => onSelect(1)),
        _TabIcon(
            key: calendarKey,
            svg: AppIcons.calendar,
            active: index == 2,
            label: tr('tab.calendar'),
            size: 26,
            onTap: () => onSelect(2)),
      ];
      return Container(
        width: double.infinity,
        // 52dp 的胶囊：48 有点扁，52 里 26 的图标比例更舒服。
        height: 52 + 20 + inset,
        padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + inset),
        color: Colors.transparent,
        child: Row(
          children: [
            Expanded(
              // 悬浮胶囊也走玻璃面：调「卡片毛玻璃」时它和卡片一起变。
              child: GlassSurface(
                radius: radius,
                height: 52,
                color: AppColors.barGlass,
                border: Border.all(color: AppColors.surfaceBorder),
                child: Row(children: compactTabs),
              ),
            ),
            const SizedBox(width: 10),
            GlassSurface(
              key: addKey,
              radius: radius,
              height: 52,
              color: AppColors.barGlass,
              border: Border.all(color: AppColors.surfaceBorder),
              child: SizedBox(
                width: 52,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(radius),
                    onTap: onAdd,
                    child: Icon(Icons.add_rounded,
                        size: 26, color: AppColors.ink),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 默认样式：一条通栏，加号在右端。
    // 通栏也走同一块玻璃面：开背景时它和悬浮样式一样透出照片。
    return SizedBox(
      width: double.infinity,
      height: 72 + inset,
      child: GlassSurface(
        radius: 16,
        topOnly: true,
        // 栏比卡片再透一档：不然 0.8 的白几乎看不出磨砂。
        color: AppColors.barGlass,
        border: Border(top: BorderSide(color: AppColors.surfaceBorder)),
        child: Padding(
          padding: EdgeInsets.only(bottom: inset),
          child: Row(
            children: [
              ...tabs,
              _AddButton(key: addKey, onTap: onAdd),
            ],
          ),
        ),
      ),
    );
  }
}

/// One destination. The whole quarter of the bar is tappable, not just the glyph —
/// a 32dp icon is a small target on a 72dp bar.
class _TabIcon extends StatelessWidget {
  const _TabIcon(
      {super.key,
      required this.svg,
      required this.active,
      required this.label,
      required this.onTap,
      this.size = 32});

  final String svg;
  final bool active;
  final String label;
  final VoidCallback onTap;

  /// 图标尺寸：通栏 32，悬浮胶囊（48dp 高）用 26。
  final double size;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        label: label,
        button: true,
        selected: active,
        child: SizedBox.expand(
          child: InkResponse(
            onTap: onTap,
            radius: 40,
            child: Center(
              child: AppIcon(svg,
                  size: size,
                  color: active ? AppColors.ink : AppColors.inkTertiary),
            ),
          ),
        ),
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        button: true,
        label: tr('tab.add'),
        child: SizedBox.expand(
          child: InkResponse(
            onTap: onTap,
            radius: 40,
            child: const Center(child: _ThinPlus(size: 32)),
          ),
        ),
      ),
    );
  }
}

/// The add glyph: the design's thin plus, drawn from SVG on a 32×32 grid so it
/// renders at exactly the same box as the three tab icons (also 32dp).
class _ThinPlus extends StatelessWidget {
  const _ThinPlus({this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const ValueKey('plus_sizing'), // for tab_bar_test.dart
      width: size,
      height: size,
      child: AppIcon(AppIcons.plus, size: size, color: AppColors.inkSecondary),
    );
  }
}

/// Map the settings label to a mode. The settings screen speaks labels because it
/// renders Chinese strings; the app speaks ThemeMode.
ThemeMode _themeModeFromLabel(String label) {
  switch (label) {
    case '深色':
      return ThemeMode.dark;
    case '跟随系统':
      return ThemeMode.system;
    default:
      return ThemeMode.light;
  }
}

/// The inverse, so the settings screen opens showing the mode actually in effect.
String _themeLabelFromMode(ThemeMode mode) {
  switch (mode) {
    case ThemeMode.dark:
      return tr('深色');
    case ThemeMode.light:
      return tr('浅色');
    case ThemeMode.system:
      return tr('跟随系统');
  }
}

/// 最该处理的那一条：先看逾期（最早的最该处理），没有再取最近的未到点。
///
/// 重复任务要先投影到**当前这一次**：起点在五天前的「每天 07:00」，今天
/// 10 点该显示的是今天 07:00（逾期），今天做完之后是明天 07:00——不能拿
/// 原始的启动日去比，否则「刚做完」的任务还会被顶成最该处理。
TaskItem? mostUrgent(List<TaskItem> tasks) {
  final now = DateTime.now();
  final pending = <TaskItem>[];
  for (final task in tasks) {
    if (task.done || task.dueAt == null) continue;
    if (task.repeat == RepeatRule.none) {
      pending.add(task);
      continue;
    }
    final occurrence = nextPendingOccurrence(task, after: now);
    if (occurrence == null) continue;
    pending.add(task.copyWith(
      dueAt: occurrence,
      done: false,
      clearCompletedAt: true,
    ));
  }
  pending.sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
  if (pending.isEmpty) return null;
  final overdue = pending.where((task) => task.dueAt!.isBefore(now)).toList();
  if (overdue.isNotEmpty) return overdue.first;
  return pending.first;
}

/// 首页顶部那条「最该处理」提示。
///
/// 第一屏就该回答「现在最该做什么」，而不是让用户自己在几组里挑。
/// 逾期用红条、即将到期用灰条，和卡片上的优先级条同一套语言。
class _UrgentBanner extends StatelessWidget {
  const _UrgentBanner({required this.task});

  final TaskItem task;

  @override
  Widget build(BuildContext context) {
    final due = task.dueAt!;
    final now = DateTime.now();
    final overdue = due.isBefore(now) &&
        !(task.repeat != RepeatRule.none && isCompletedOn(task, due));
    final clock =
        '${due.hour.toString().padLeft(2, '0')}:${due.minute.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
      ),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 34,
            decoration: BoxDecoration(
              color: overdue ? AppColors.priorityHigh : AppColors.inkMeta,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  overdue ? tr('最该处理') : tr('接下来'),
                  style: TextStyle(fontSize: 11, color: AppColors.inkTertiary),
                ),
                Text(
                  task.title.trim().isEmpty ? tr('未命名任务') : task.title.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink),
                ),
              ],
            ),
          ),
          Text(
            overdue ? tr('逾期 · {clock}', args: {'clock': clock}) : clock,
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color:
                    overdue ? AppColors.priorityHigh : AppColors.inkSecondary),
          ),
        ],
      ),
    );
  }
}

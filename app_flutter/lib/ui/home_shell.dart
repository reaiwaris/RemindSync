import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';
import '../data/ai_client.dart';
import '../data/app_theme_style.dart';
import '../data/appearance_access.dart';
import '../data/backup.dart';
import '../data/clip_candidate.dart';
import '../data/ics.dart';
import '../data/clip_probe.dart';
import '../data/license.dart';
import '../data/license_nudge.dart';
import '../data/onboarding.dart';
import '../data/preferences.dart';
import '../data/quick_add_bridge.dart';
import '../data/quick_button.dart';
import '../l10n/app_locale.dart';
import 'clipboard_offer.dart';
import 'data_screen.dart';
import '../data/reminder_service.dart';
import '../data/task_store.dart';
import '../data/lock_card.dart';
import '../data/platform_caps.dart';
import '../data/update_badge.dart';
import '../data/widget_bridge.dart';
import '../sync/manifest_mark.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_engine.dart';
import '../sync/sync_scheduler.dart';
import '../sync/sync_settings.dart';
import '../model/task.dart';
import '../model/trash.dart';
import 'adaptive.dart';
import 'background.dart';
import 'app_icons.dart';
import 'empty_state.dart';
import 'group_header.dart';
import 'home_timeline.dart';
import 'lists_and_calendar.dart';
import 'license_nudge_button.dart';
import 'license_screen.dart';
import 'particle_burst.dart';
import 'permission_screen.dart';
import 'recent_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'onboarding_guide.dart';
import 'overdue_alert_button.dart';
import 'strong_reminder_screen.dart';
import 'sync_status_banner.dart';
import 'sync_status_dialog.dart';
import 'tab_switcher.dart';
import 'tag_filter_bar.dart';
import 'task_card.dart';
import 'task_detail_sheet.dart';
import 'spring_sheet.dart';
import 'quick_add.dart';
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
    this.themeMode = ThemeMode.system,
    this.onThemeMode,
    this.onThemeChanged,
    this.onLanguageChanged,
    this.onLocaleChange,
  });

  final TaskStore store;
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

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  /// 冷启动那条「从通知/悬浮窗进来」的处理是否已经做过。
  ///
  /// 用 static：切主题会重建 State，实例字段会被重置，就又会弹一次。
  static bool _coldLaunchHandled = false;

  /// 清单从数据库读，用户可以在设置里增删改；「全部」是界面上固定的一档。
  ///
  /// 第一次启动库里只有「上手」一个清单，所以这里不能预先塞「收件箱/工作/
  /// 个人/订阅」——那会让用户看到四个从没建过的清单。

  /// 文件夹（清单）手动选过的图标：名字 → 图标 id。没有的就按名字自动识别。
  ///
  /// 图标只存在本机，不参与同步；同步里还是只有文件夹名字。

  /// 界面上的任务一开始是空的：库里有什么就显示什么。
  ///
  /// 以前这里塞过一份「示例任务」（model/task.dart 里的 demoTasks）当首屏
  /// 占位——那份数据只在内存里，从来没进过库，于是「清空本机任务」根本清不掉
  /// 它们：库里查出来是空的，界面却还留着内存里那一份，用户看着像没生效。
  /// 交付版本也不该预置测试数据，首次安装看到的是引导页建的那一条。
  late List<TaskItem> _tasks = <TaskItem>[];

  /// 任务列表的对外广播。
  ///
  /// 搜索页是压在首页之上的一页：它自己拿不到首页的 [setState]，首页改了任务
  /// （勾完、删掉、刚同步回来）它得马上知道，否则搜出来的结果会停在旧状态。
  final ValueNotifier<List<TaskItem>> _tasksNotifier =
      ValueNotifier<List<TaskItem>>([]);

  /// 当前选中的标签（空串 = 全部）。
  ///
  /// 筛选状态住在这一层：手机上是今日页顶上那排筛选片，平板上是左栏那排，
  /// 两边共用一份——改了左栏，右栏的今日清单得跟着变。
  String _selectedTag = '';

  /// 现在在哪一页：0 = 今日，1 = 日历。
  ///
  /// 以前是三页（今日 / 清单 / 日历）。清单页和今日页长得一模一样，用户看着
  /// 像同一个功能写了两遍，于是合并成一页：今日页列出全部待办（逾期 → 今日
  /// → 近三日 → 近七日 → 近十五日），搜索挪到顶栏。
  int _tab = 0;

  /// 首页时间轴形态：由左下角清单按钮长按切换，默认关闭；状态会跨重启保留。
  bool _homeTimeline =
      AppPrefs.calendarTimelineEnabled && AppPrefs.homeTimelineActive;
  DateTime _homeTimelineDay = DateTime.now();
  String? _timelineFocusTaskId;
  int _timelineFocusTaskEpoch = 0;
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

  /// When the last sync pass finished, and whether it worked.
  ///
  /// 底部那条状态条（[SyncStatusBanner]）按这两项决定说什么：成功是一闪而过
  /// 的「已同步 · 14:32」，失败是一直挂着的警告。
  DateTime? _lastSyncAt;
  bool _lastSyncFailed = false;

  /// 「刚同步成功」那条要不要显示（三秒后自己收起）。
  ///
  /// 成功是一件**不需要用户处理**的事：看一眼「刚同步过」就够，不该一直占着
  /// 底部。
  bool _successBannerVisible = false;
  Timer? _successBannerTimer;

  /// 失败那条是不是还没到点。
  ///
  /// 失败以前是**一直挂着**的，理由是「要提醒用户去修」。实际用下来它只是在
  /// 底部常驻一行字，用户早就看见过了，却再也收不掉——一直占着屏幕下方最贵
  /// 的那条位置。现在改成最多 20 秒：够看见、够点进去看原因，之后自己让开。
  /// 真正的失败原因仍然完整留在「同步 → 最近遇到的问题」里，不会丢。
  bool _failureBannerVisible = false;
  Timer? _failureBannerTimer;

  /// 状态条现在该显示什么。
  SyncBannerState get _syncBannerState {
    // 没配网盘 / 同步没启用时不打扰：这条状态条只在「真的有同步这件事」时
    // 出现。失败中的例外由下面的分支兜住（失败说明他配过）。
    if (_syncing) return SyncBannerState.syncing;
    if ((_lastSyncFailed || _rateLimited) && _failureBannerVisible) {
      return SyncBannerState.failed;
    }
    if (_successBannerVisible) return SyncBannerState.success;
    return SyncBannerState.hidden;
  }

  /// 成功那条亮三秒，然后滑走。
  void _flashSuccessBanner() {
    _successBannerTimer?.cancel();
    if (!mounted) return;
    setState(() => _successBannerVisible = true);
    _successBannerTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _successBannerVisible = false);
    });
  }

  /// 失败那条亮最多 20 秒，然后让位。
  void _flashFailureBanner() {
    _failureBannerTimer?.cancel();
    if (!mounted) return;
    setState(() => _failureBannerVisible = true);
    _failureBannerTimer = Timer(const Duration(seconds: 20), () {
      if (!mounted) return;
      setState(() => _failureBannerVisible = false);
    });
  }

  /// 同步最近遇到的问题，新的在前。
  ///
  /// 每一轮失败都留下一句话，弹窗里实时显示它们——用户不用猜「为什么手机上的
  /// 东西没变」，那句话就写在弹窗里。留最近五条，再多的旧问题没有意义。
  final List<String> _syncProblems = [];

  /// 自动同步的节奏。
  ///
  /// 网盘（尤其坚果云）按请求数限流：以前每 15 分钟定时轮询，两台设备一天就
  /// 几百个请求，免费额度几天就刷爆。现在只在三种情况下发请求：本机改过数据
  /// （30 秒防抖合并）、用户下拉刷新 / 点「立即同步」、以及**每 8 分钟一个
  /// manifest 请求**（前后台都算）——索引变了才跑完整同步。
  /// 规则都在 [SyncScheduler] 里，这里只接线。
  late final SyncScheduler _cadence = SyncScheduler(
    onSync: _syncFromCadence,
    canSync: () => syncAllowed && _settings.canSync,
    // 这两个只用来把「为什么没检查」说清楚：未配置网盘 / 未激活。
    isConfigured: () => _settings.isComplete,
    isActivated: () => syncAllowed,
    coolingDown: () => _rateLimited,
    isSyncing: () => _syncing,
    checkRemote: _checkRemoteManifest,
    onCheck: _noteCheck,
  );

  /// 记录一次轻量检查：界面（同步面板）与本机偏好都要更新。
  ///
  /// 落盘是给「重启后仍然看得见」用的：用户问「检查到底跑没跑」，最有力的
  /// 回答就是「上次检查：8 分钟前（无变化）」。
  void _noteCheck(DateTime at, SyncCheckResult result) {
    unawaited(AppPrefs.noteCheck(at, result.name));
    if (!mounted) return;
    setState(() {});
  }

  /// 轻量检查：只发一个 `GET manifest.bin`。见 [SyncController.checkManifestMark]。
  Future<ManifestMark?> _checkRemoteManifest() async {
    final controller = _sync;
    if (controller == null) return null;
    return controller.checkManifestMark(_settings);
  }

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
  String _clipboardNote = '';
  DateTime? _clipboardDue;
  List<int> _clipboardReminders = [AppPrefs.defaultReminderMinutes];

  /// 从剪贴板卡片直接建任务：不进编辑页，建完提示一句。
  Future<void> _addFromClipboard(
      String title, DateTime due, List<int> reminders) async {
    final now = DateTime.now();
    final task = TaskItem(
      id: '${now.microsecondsSinceEpoch}',
      title: title,
      notes: _clipboardNote.isEmpty ? null : _clipboardNote,
      dueAt: due,
      createdAt: now,
      reminderCount: reminders.length,
      reminderOffsets: reminders,
    );
    setState(() {
      _clipboardText = null;
      _clipboardNote = '';
      _setTasks([..._tasks, task]);
    });
    void_apply(_persist(task));
    showToast(context, tr('已创建'));
  }

  /// 收下悬浮卡里添加的任务（不用打开应用就能加，靠的就是这一步）。
  Future<void> _drainQuickAddQueue() async {
    final pending = await QuickAddBridge.popPending();
    if (pending.isEmpty || !mounted) return;
    setState(() => _setTasks([..._tasks, ...pending]));
    for (final task in pending) {
      void_apply(_persist(task));
    }
    _announce(tr('已添加 {n} 条', args: {'n': '${pending.length}'}));
  }

  /// 悬浮按钮弹窗里的添加/滑动完成都先落原生队列；这里统一收口。
  Future<void> _drainQuickButtonEvents() async {
    await _drainQuickAddQueue();
    await _drainQuickCompletions();
  }

  Future<void> _drainQuickCompletions() async {
    final ids = await QuickButtonBridge.popCompletions();
    for (final id in ids) {
      final task = _tasks.where((item) => item.id == id).firstOrNull;
      if (task == null || task.done) continue;
      _complete(task, true);
    }
  }

  /// 独立快速添加页（桌面快捷方式 / 悬浮弹窗的 +）保存后：主界面重新读库并排同步。
  Future<void> _onQuickAddActivitySaved() async {
    if (!mounted) return;
    await _reload();
    _schedulePush();
    unawaited(WidgetBridge.sync(_tasks));
    unawaited(QuickButtonBridge.sync(_tasks));
    unawaited(LockCardBridge.sync(_tasks));
  }

  /// 看一眼剪贴板，有值得问的东西就浮一张卡片出来。
  ///
  /// 只在「进应用」和「回到前台」时看，不在页面里反复读——剪贴板是别人的东西，
  /// 没事不该一直翻。太长的不问（多半是整篇文章），和上次忽略过的一样也不问。
  ///
  /// **为什么不是读一次 `Clipboard.getData`**：Android 10+ 要求应用真的有窗口
  /// 焦点才给读剪贴板，而 `AppLifecycleState.resumed` 比窗口拿到焦点更早，第一次
  /// 读经常被系统直接拒绝（返回 null）。以前只读一次、读到 null 就 return，于是
  /// 「在微信里复制 → 切回应用」永远不会弹卡。现在交给
  /// [readClipboardWhenFocused] 重试到拿到为止（约 1 秒内）。
  Future<void> _checkClipboard() async {
    if (!mounted) return;
    // 网页版不启用剪贴板监听（浏览器要求用户手势才给读，硬读只会弹权限提示）。
    if (!PlatformCaps.supportsClipboardQuickAdd) return;
    if (!AppPrefs.clipboardQuickAdd) return;
    final text = await readClipboardWhenFocused();
    if (text == null || !mounted) return;
    final value = text.trim();
    // 「上次看过什么」要在记账之前取：同一条内容第二次读到时就不该再弹。
    final previous = AppPrefs.lastClipboardSeen;
    if (!isFreshClipText(
      value,
      lastSeen: previous,
      dismissed: AppPrefs.dismissedClipboard,
    )) {
      return;
    }
    // 网址和纯号码不是任务，太长的多半是整篇文章：记下来，别反复评估。
    if (!looksLikeClipTask(value)) {
      await AppPrefs.noteClipboardSeen(value);
      return;
    }
    // 复制来的文字经常是多行（微信聊天）：第一行当标题、其余当备注；
    // 里面有时间就抽走，没有时间也给一小时后的默认提醒（卡片上能改）。
    final candidates = parseClipCandidates(value);
    if (candidates.isEmpty) {
      await AppPrefs.noteClipboardSeen(value);
      return;
    }
    final candidate = candidates.first;
    if (candidate.title.trim().isEmpty) {
      await AppPrefs.noteClipboardSeen(value);
      return;
    }
    // 已经有别的页面压在上面（设置、编辑页）时先不弹：识别卡属于首页，
    // 弹在那个页面底下等于没弹。这时**不记账**，等回到首页那次检查再弹。
    if (ModalRoute.of(context)?.isCurrent != true) return;
    await AppPrefs.noteClipboardSeen(value);
    if (!mounted) return;
    setState(() {
      _clipboardText = value;
      _clipboardTitle = candidate.title;
      _clipboardNote = candidate.note;
      _clipboardDue = candidate.dueAt;
      _clipboardReminders = [AppPrefs.defaultReminderMinutes];
    });
  }

  /// 「忽略」：把这段文字记下来，下次进应用不再问同一个。
  ///
  /// [forText] 是发起这次忽略的那张卡对应的文字：卡片已经换成新内容时，
  /// 旧卡的 5 秒计时器不该把新卡也一起收掉。
  void _dismissClipboard([String? forText]) {
    final text = _clipboardText;
    if (text == null) return;
    if (forText != null && forText != text) return;
    setState(() {
      _clipboardText = null;
      _clipboardNote = '';
    });
    unawaited(AppPrefs.setDismissedClipboard(text));
  }

  /// 「创建任务」：带着这段文字打开添加栏，时间、标题都由它自己认。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 搜索页一开始就拿着这份列表：它比数据库先画出来。
    _tasksNotifier.value = _tasks;
    // 授权状态决定同步入口显不显示（见 syncEntryVisible）：读出来 / 激活之后
    // 要让顶栏重画一次，否则「激活成功」之后那朵云要等下一次重建才出现。
    LicenseStore.instance.addListener(_onLicenseChanged);
    // 背景图换了 / 清掉了：底部栏的遮布、渐变幕布、卡片透光度都要跟着变。
    // 不监听的话，用户在「外观」里设完背景回到首页，栏还是旧的那一层。
    AppBackground.instance.addListener(_onBackgroundChanged);
    // 有没有新版本：启动后查一次，有就在设置图标右上角点一颗小红点。
    // 用户点进设置（看到「关于」那一行）之后灭掉。
    hasNewVersion.addListener(_onNewVersionChanged);
    if (PlatformCaps.supportsInAppUpdate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(checkForNewVersion());
      });
    }
    QuickButtonBridge.installHandler(_drainQuickButtonEvents);
    QuickAddBridge.installReloadHandler(_onQuickAddActivitySaved);
    _startup();
    _refreshPermissions();
    _loadSettings();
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
      unawaited(_drainQuickButtonEvents());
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
    AppBackground.instance.removeListener(_onBackgroundChanged);
    _cadence.stop();
    _successBannerTimer?.cancel();
    _failureBannerTimer?.cancel();
    hasNewVersion.removeListener(_onNewVersionChanged);
    _calendarLink.dispose();
    _tasksNotifier.dispose();
    super.dispose();
  }

  /// 有没有新版本变了：重画一次，设置图标上的红点跟着出现 / 消失。
  ///
  /// 这个通知可能来自 build 期间：`SettingsScreen.initState` 里同步调
  /// `markNewVersionSeen()`，这里如果直接 `setState`，Flutter 会在 debug 下报
  /// 「setState() called during build」。所以延到当前帧结束后再重建。
  void _onNewVersionChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// 背景图 / 透明度变了：重画一次，底部栏遮布与卡片透光度跟着更新。
  void _onBackgroundChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onLicenseChanged() {
    if (!mounted) return;
    if (!syncAllowed) {
      // 后台停止同步：不再轮询、不再攒推送；已经发出去的那一轮让它自己结束。
      _stopBackgroundSync();
      if (_settings.canSync) _syncLocked = true;
    } else if (_settings.canSync && _syncLocked) {
      // 刚激活：把同步接回来，不用用户重开应用或重新保存设置。用户刚付过钱，
      // 这一轮立刻发出去（不看「30 分钟内同步过」的门槛）。
      _syncLocked = false;
      unawaited(_syncNow(reason: 'license'));
      // 刚激活：轻量检查的计时器之前被 stop() 掉了，这里重新起一遍，
      // 不然要等到下一次「同步成功」或「回到前台」才开始查。
      _cadence.noteSyncSettingsChanged();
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

  /// 回到前台（含冷启动）时：有本机改动或距上次成功同步超过 30 分钟就补
  /// 一整轮；否则距上次检查满 8 分钟才补一个 `GET manifest.bin`。
  ///
  /// **切到后台就停掉自动检查**（桌面版也是不可见时不轮询）。Android 上
  /// 自启动 / 后台不限制会让进程活很久，每 8 分钟一个请求累积起来正是
  /// 坚果云按请求数限流的来源之一。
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
      // 锁屏提醒页上按的「完成 / 稍后」，回到前台补执行。
      unawaited(_drainStrongActions());
      unawaited(QuickButtonBridge.resume());
      unawaited(_drainQuickButtonEvents());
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
          // 应用内这一页和数据库在同一个进程里，排上了才算成功。
          return true;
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
    unawaited(QuickButtonBridge.sync(_tasks));
    // 锁屏上那张待办卡片：应用刚启动，这一次推过去会把「用户划掉过」的
    // 那笔账忘掉——他都打开应用了，应该是又想看这些待办。
    unawaited(LockCardBridge.sync(_tasks, resetDismissal: true));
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
    // 上一次在锁屏提醒页上按的「完成 / 稍后」：那时候应用可能没开着，动作存在
    // 原生侧的文件里，这里补执行（顺带把改动同步出去）。
    unawaited(_drainStrongActions());
    // 新用户第一次启动：等首页真的画出来（任务读完了、没有强提醒页盖着）再弹
    // 新手引导。判断都在 [OnboardingGuide] 里，这里只负责「现在可以弹了」。
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      unawaited(_maybeStartGuide());
    }
  }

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
      await runOnboarding(context);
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
        tr('有 {n} 条提醒没排上：{msg}', args: {
          'n': '${result.failed}',
          'msg': result.error ?? tr('系统拒绝了排程')
        }),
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
        _sync = SyncController(
          store: widget.store,
          deviceId: settings.deviceId,
          onRateLimitChanged: () => unawaited(_persistCooldown()),
        );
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
      // 冷启动的最后一道保险：设置已经读完，只要「能同步 + 不在冷却」就幂等地
      // 把 8 分钟检查武装起来。以前这里只依赖上面那次 enterForeground：它内部
      // 的 `_push` 在闸门关着时会直接返回，`_scheduleCheck` 也会静默返回，于是
      // 某台设备可能**从来没有**排上过计时器——面板上只能写「尚未检查」。
      _cadence.ensureCheckScheduled();
      if (mounted) setState(() {});
    } catch (error) {
      debugPrint('sync settings unavailable: $error');
      if (!mounted) return;
      setState(() => _lastSyncLabel = tr('同步设置读取失败'));
    }
  }

  /// 执行锁屏提醒页上按过的「完成 / 稍后」。
  ///
  /// 那一页是原生 Activity，应用被杀掉时也可能弹出来；它把动作写进文件，
  /// 这里取走执行（改库、重排提醒、顺手同步出去）。
  Future<void> _drainStrongActions() async {
    final actions = await ReminderService.popStrongActions();
    if (actions.isEmpty || !mounted) return;
    for (final action in actions) {
      final task = _tasks.where((item) => item.id == action.taskId).firstOrNull;
      if (task == null) continue;
      if (action.isDone) {
        _complete(task, true);
      } else if (action.isSnooze) {
        // 原生侧在用户点「稍后」的那一刻就已经把下一次闹钟排上了
        // （StrongReminderFlutterActivity.snooze）。这里再排一次会把时间往后推，
        // 所以只补做「那时候还排不了」的旧版本动作。
        if (!action.rescheduled) {
          await ReminderService.snooze(task, action.minutes);
        }
      }
    }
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
      // 配置从「不能同步」变成「能同步」时，检查计时器在此之前一次都没排过
      // （闸门关着），这里按新状态重新起一遍。
      _cadence.noteSyncSettingsChanged();
    } on SyncSettingsError catch (error) {
      if (!mounted) return;
      showToast(context, error.message);
    }
  }

  /// Run one sync pass, guarding against a double tap while Argon2 and the network
  /// round trips are still in flight.
  Future<SyncOutcome?> _runSync() async {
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
    setState(() => _syncing = true);
    try {
      final outcome = await controller.sync(_settings);
      if (mounted) {
        setState(() {
          _lastSyncAt = DateTime.now();
          _lastSyncFailed = !outcome.ok;
          if (!outcome.ok) _recordProblem(outcome.message);
        });
        if (outcome.ok) {
          _noteSyncSucceeded(DateTime.now());
          _flashSuccessBanner();
        } else {
          _flashFailureBanner();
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
      final message =
          throttled ? _cooldownLabel : tr('同步失败：{msg}', args: {'msg': text});
      if (mounted) {
        setState(() {
          _lastSyncAt = DateTime.now();
          _lastSyncFailed = true;
          _recordProblem(message);
        });
        _flashFailureBanner();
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
  /// 这一轮可能是应用自己发起的（启动、回到前台、本机改动、下拉刷新、后台的
  /// 轻量检查），也可能是用户点的「立即同步」。只有用户按的那一下才需要弹
  /// 回执；自动触发失败时那句话写进「最近的问题」，弹窗里能看到。
  Future<SyncOutcome?> _syncNow({String reason = 'manual'}) async {
    if (!_settings.isComplete) return null;
    // 闸门关着（试用到期 / 还没读出授权）：一个请求都不发。
    if (!syncAllowed) return null;
    // 后台 / 锁屏时只有轻量检查发现的改动会触发完整同步，这是用户要的；
    // 本机改动和回前台的补同步仍然要窗口可见才发。
    if (!_foreground && reason != 'manual' && reason != 'poll') return null;
    // 被限流期间别再去撞：自动触发的（回前台/本地改动）直接跳过，
    // 用户手动点的仍然放行——他可能刚刚在网盘上改过什么，值得试一次；
    // 真的还在冷却时 controller 会在发请求之前就返回「约 X 分钟后再试」。
    if (_rateLimited && reason != 'manual') return null;
    // 同步只有一条路：WebDAV 网盘。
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
  /// 把这次触发交给 [_syncNow]，由它做剩下的闸门（前台、授权、冷却）和界面
  /// 刷新，并且**等它跑完**：轻量检查的计时器要从这一轮结束之后重新算，不能
  /// 在同步还在跑的时候就又起一个 8 分钟。reason 只影响排障，不影响行为。
  ///
  /// 返回这一轮成功与否：轻量检查据此区分「有变化，已同步」和「有变化，但同步
  /// 没成功」，同步面板上那句诊断才不会说谎。
  Future<bool> _syncFromCadence(String reason) async {
    if (!mounted) return false;
    final outcome = await _syncNow(reason: reason);
    return outcome?.ok ?? false;
  }

  /// 记下「这一轮真的成功了」：界面、回前台的补同步门槛都靠它。
  ///
  /// 时间同时写进本地库：进程被杀掉之后重开，仍然知道上次成功同步是什么时候，
  /// 不会因为冷启动就把「30 分钟内刚同步过」这件事忘掉、立刻再打一轮。
  ///
  /// 同时把这一轮写下去的 manifest 指纹交给 [SyncScheduler]：下一次轻量检查
  /// 读回同一个指纹就知道没人动过，不必再同步。
  void _noteSyncSucceeded(DateTime at) {
    final mark = _sync?.lastManifestMark;
    _cadence.noteSuccess(at, mark);
    // 指纹一起落盘：冷启动时灌回调度器，什么都没变的话第一次检查只发一个
    // GET 就结束，不必「不知道基线 → 当成变了」再跑一整轮。
    final digest = mark?.digest;
    if (digest != null) unawaited(AppPrefs.noteManifestMark(digest));
    unawaited(
      widget.store
          .writeState('lastSyncAt', at.toIso8601String())
          .catchError((Object error) {
        debugPrint('could not remember the last sync time: $error');
      }),
    );
  }

  /// 从本地读回上次成功同步的时间，以及上一次轻量检查的诊断信息。
  ///
  /// 三样都要灌给 [SyncScheduler]：
  ///  * 上次成功同步 → 决定回前台要不要补一整轮；
  ///  * 上次检查时间 → 决定「是不是早就该查了」（锁屏期间计时器被冻住，
  ///    不补这一下就要再等满 8 分钟）；
  ///  * 索引指纹 → 冷启动的第一轮检查可以只发一个 GET。
  Future<void> _loadLastSyncAt() async {
    try {
      final raw = await widget.store.readState('lastSyncAt');
      final at = raw == null ? null : DateTime.tryParse(raw);
      _lastSyncAt = at;
      _cadence.noteLastSuccessAt(at);
      await AppPrefs.loadCheckDiagnostics();
      // 把上次进程留下的限流冷却灌回去：应用被杀掉重开也不立刻再撞 503。
      final cooldownUntil = AppPrefs.syncCooldownUntil;
      final streak = AppPrefs.syncRateLimitStreak;
      if (cooldownUntil != null || streak > 0) {
        _sync?.restoreRateLimit(until: cooldownUntil, streak: streak);
      }
      _cadence.noteLastCheck(
        AppPrefs.lastCheckAt,
        parseSyncCheckResult(AppPrefs.lastCheckResult),
      );
      final digest = AppPrefs.lastManifestMark;
      if (digest.isNotEmpty) {
        _cadence.noteLastRemoteMark(ManifestMark(digest));
      }
    } catch (error) {
      debugPrint('could not read the last sync time: $error');
    }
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
  /// 把当前限流冷却写进偏好：进程被杀掉、应用重开之后仍然生效。
  Future<void> _persistCooldown() async {
    final controller = _sync;
    if (controller == null) return;
    try {
      await AppPrefs.saveSyncCooldown(
        controller.cooldownUntil,
        controller.rateLimitStreak,
      );
    } catch (_) {
      // 偏好写失败只影响「重开后是否继续等」，不影响当前这一轮。
    }
  }

  bool get _rateLimited => _sync?.coolingDown ?? false;

  /// 「限流中，约 X 分钟后再试」：设置页和同步面板共用这一句。
  String get _cooldownLabel =>
      tr('限流中，约 {n} 分钟后再试', args: {'n': '${_sync?.cooldownMinutes ?? 1}'});

  /// The sync's state, read live by the dialog.
  ///
  /// 弹窗每隔不到一秒问一次，屏幕上写的就是应用此刻知道的——同步刚开始、刚失败、
  /// 刚拉回来一批任务，弹窗自己就变了，不用用户关掉重开。
  /// 底部那条同步状态被点一下：直接推到「同步」页。
  ///
  /// 以前这里弹一个云同步弹窗；同步独立成页之后，弹窗里的东西（状态、设备、
  /// 问题）那一页全有，还能顺手改设置——所以直接推页，不再叠弹窗。
  Future<void> _openSyncPageFromHome() async {
    Haptics.select();
    await _openSettings(openSync: true);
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
      if (!mounted) return;
      setState(() {
        if (authoritative || stored.isNotEmpty) _setTasks(stored);
        _loading = false;
      });
    } catch (error) {
      debugPrint('load failed: $error');
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 这一轮里有没有已经提醒过「精确闹钟没开」。只提示一次，别每次保存都弹。
  bool _warnedAboutExactAlarms = false;

  /// 导入一批任务：落库、重排提醒、刷新界面、推给网盘。
  ///
  /// JSON 备份和 .ics 日历共用这一条；以前 JSON 导入只 upsert 不排提醒，
  /// 导进来的任务看起来有日期却不会响，这是不真实的导入。
  Future<int> _importTasks(List<TaskItem> imported) async {
    final now = DateTime.now();
    for (final task in imported) {
      await widget.store.upsert(task);
      await ReminderService.cancel(task.id);
      if (!task.done && task.dueAt != null) {
        var scheduled = task;
        if (task.repeat != RepeatRule.none) {
          final next = nextFutureOccurrence(task, after: now);
          if (next != null) scheduled = task.copyWith(dueAt: next);
        }
        await ReminderService.schedule(scheduled);
      }
    }
    await _reload();
    // 导进来的是本机的新数据，得让网盘也看见。
    _schedulePush();
    return imported.length;
  }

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
        _setTasks([
          for (final item in _tasks) item.id == task.id ? task : item,
        ]);
      } else {
        _setTasks([..._tasks, task]);
      }
    });
    try {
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
    unawaited(QuickButtonBridge.sync(_tasks));
    // 锁屏上那张待办卡片也跟着更新：窗口里有没有待办、是哪两条，都变了。
    unawaited(LockCardBridge.sync(_tasks));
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
    if (_tab == 1) return tr('tab.calendar');
    if (AppPrefs.calendarTimelineEnabled && _homeTimeline) {
      return tr('时间轴');
    }
    return tr('tab.today');
  }

  /// 标题下面那行：时间轴模式下跟着选中的日子走，其它页是今天。
  String get _headerSubtitle =>
      _tab == 0 && AppPrefs.calendarTimelineEnabled && _homeTimeline
          ? _dateLabelFor(_homeTimelineDay)
          : _dateLabel;

  /// 切页。
  void _selectTab(int index) {
    Haptics.select();
    setState(() => _tab = index);
  }

  bool get _homeTodayVisible =>
      _tab == 0 &&
      AppPrefs.calendarTimelineEnabled &&
      _homeTimeline &&
      !DateUtils.isSameDay(_homeTimelineDay, DateTime.now());

  void _toggleHomeTimeline() {
    if (!AppPrefs.calendarTimelineEnabled) return;
    Haptics.select();
    setState(() {
      final wasActive = _homeTimeline;
      _tab = 0;
      _homeTimeline = !wasActive;
      if (_homeTimeline) _homeTimelineDay = DateTime.now();
    });
    unawaited(AppPrefs.setHomeTimelineActive(_homeTimeline));
  }

  void _goHomeToday() {
    Haptics.select();
    setState(() => _homeTimelineDay = DateTime.now());
  }

  void _onHomeDayChanged(DateTime day) {
    setState(() => _homeTimelineDay = day);
  }

  /// 三天内、还没点过的逾期项。点了提醒钮就记下一条，红点减一。
  List<({TaskItem task, DateTime due, String key})> _recentOverdueEntries() =>
      recentOverdueTasks(
        _tasks,
        acknowledged: AppPrefs.overdueAcknowledged,
      );

  void _openOverdueEntry(
    List<({TaskItem task, DateTime due, String key})> entries,
  ) {
    if (entries.isEmpty) return;
    final entry = entries.first;
    Haptics.select();
    unawaited(AppPrefs.acknowledgeOverdue(entry.key));
    final epoch = _timelineFocusTaskEpoch + 1;
    setState(() {
      _tab = 0;
      _homeTimeline = true;
      _homeTimelineDay = startOfDayOf(entry.due);
      _timelineFocusTaskId = entry.task.id;
      _timelineFocusTaskEpoch = epoch;
    });
    final focusId = entry.task.id;
    Future<void>.delayed(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      if (_timelineFocusTaskId == focusId && _timelineFocusTaskEpoch == epoch) {
        setState(() => _timelineFocusTaskId = null);
      }
    });
  }

  void _updateTimelineTask(TaskItem task) {
    setState(() {
      _setTasks([
        for (final item in _tasks) item.id == task.id ? task : item,
      ]);
    });
    void_apply(_persist(task));
  }

  String get _dateLabel => _dateLabelFor(DateTime.now());

  String _dateLabelFor(DateTime now) {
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
        if (!days.any((stamp) => dayOfStamp(stamp) == dayKey(at))) {
          days.add(key);
        }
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
    // 撤回时粒子要飞回这张卡原来的位置。卡片自己播消散动画时会在动画开始前
    // 记；「删除整串」这类不播动画的路径在这里补记一次。此时不在 layout/build
    // 里，取位置是安全的（卡片正在播退场动画时会自己跳过，不覆盖原位）。
    TaskCardFx.rememberRect(task.id);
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
      action: undo == null
          ? null
          : SnackBarAction(label: tr('撤回'), onPressed: undo),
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
          _setTasks([
            for (final item in _tasks) item.id == task.id ? task : item,
          ]);
        });
        return;
      }
      final next = task.copyWith(skippedDays: [...task.skippedDays, key]);
      // 先改内存再落库：删完立刻从列表里消失，不等 IO。
      setState(() {
        _setTasks([
          for (final item in _tasks) item.id == task.id ? next : item,
        ]);
      });
      void_apply(_persist(next));
      return;
    }
    _delete(task);
  }

  /// 任务上出现过的标签（按名称排序，去重）。
  ///
  /// 「全部」那一档是筛选片自己加的（[TagFilterBar]），这里只给真正的标签。
  List<String> get _taskTags {
    final tags = <String>{
      for (final task in _tasks) ...task.tags,
    }.toList()
      ..sort();
    return tags;
  }

  /// 换标签筛选。
  ///
  /// 空串 = 全部。切标签是「看另一批事」，给一下触感：点得准、心里有数。
  void _selectTag(String tag) {
    if (_selectedTag == tag) return;
    Haptics.select();
    setState(() => _selectedTag = tag);
  }

  /// 换掉整份任务列表，顺手把广播也发出去。
  ///
  /// 搜索页压在首页之上，它自己收不到首页的 [setState]——靠这个通知器知道
  /// 任务变了。
  void _setTasks(List<TaskItem> next) {
    _tasks = next;
    _tasksNotifier.value = next;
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
    // 新任务都走**原来那张纸**（「一句话建一条」）：写一句、说一句，或者从
    // 右上「⋯」丢张图进来。语音在纸上自己开录，系统识别不行时自动用 AI 转写。
    if (isNew) {
      showQuickAdd(
        context,
        draft: target,
        onSave: (saved) => void_apply(_persist(saved)),
        onAiDrafts: _persistAiDrafts,
      );
      return;
    }
    showSpringSheet<void>(
      context,
      builder: (context) => TaskDetailSheet(
        task: target,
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
    );
  }

  /// 把验收过的草稿一条条落库，提醒也各自排上。返回真正写进去的那些。
  Future<List<TaskItem>> _persistAiDrafts(List<AiTaskDraft> drafts) async {
    final now = DateTime.now();
    final created = <TaskItem>[];
    var seq = 0;
    for (final draft in drafts) {
      final title = draft.title.trim();
      if (title.isEmpty) continue;
      // 提前量是 AI 按事情的关键程度定下来的：0 表示准点提醒。
      // 落库时补一个默认提前量都没有的提醒是不对的——用户没说准点提醒，
      // 但也没说不要提醒。真的一个偏移量都没有时就不排提醒，让用户自己定。
      final offsets = draft.remindMinutes >= 0 && draft.dueAt != null
          ? <int>[draft.remindMinutes]
          : <int>[];
      final task = TaskItem(
        id: 'ai-${now.microsecondsSinceEpoch}-${seq++}',
        title: title,
        dueAt: draft.dueAt,
        dueEnd: draft.dueEnd ??
            (draft.dueAt == null
                ? null
                : draft.dueAt!.add(const Duration(hours: 1))),
        priority: draft.priority,
        reminderCount: offsets.length,
        reminderOffsets: offsets,
        tags: draft.tags,
        repeat: draft.repeat,
        notes: draft.notes,
        // 强提醒=全屏通知：只有「错过了真会出事」的事才开。
        strongReminder: draft.strongReminder,
        createdAt: now,
      );
      await _persist(task);
      created.add(task);
    }
    return created;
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
    return words;
  }

  /// 「安全 → 重建网盘密钥文件」：换一把新钥匙并**覆盖**网盘上那份。
  ///
  /// 只在一种情况下用：网盘上的 `vault.bin` 已被别的设备换掉，本机这把钥匙再也
  /// 打不开它（每次同步都报「同步密钥不正确，或数据已损坏」）。那时两台设备各
  /// 拿一把互不相通的钥匙，靠填词走不出来，只能由一台重新立一把、另一台重连。
  ///
  /// 确认对话框在设置页那边，这里只管执行并把新 12 词带回去。
  Future<List<String>> _rebuildVaultOnDrive(
      SyncSettings settings, String passphrase) async {
    final controller = _sync;
    if (controller == null) {
      throw StateError(tr('同步还没准备好，稍后再试'));
    }
    if (!settings.isComplete) {
      throw StateError(tr('先在同步里填好网盘地址、账号和应用密码'));
    }
    final words = await controller.rebuildVaultOnDrive(settings, passphrase);
    final credential = words.join(' ');
    final resolved = controller.resolvedRoot.trim();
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
      final warning = controller.lastCreateWarning;
      _lastSyncLabel = warning == null
          ? tr('已重建 · {clock}', args: {'clock': _clockOf(DateTime.now())})
          : tr('已重建，但任务还没上传：{msg}', args: {'msg': warning});
    });
    _noteSyncSucceeded(DateTime.now());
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
    if (!mounted) return;
    final entries = <TrashEntry>[
      for (final task in tasks) TrashEntry.task(task),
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

  /// 「数据同步状态」那一行该显示什么——来自**实时状态**，不是上一次的文案缓存。
  SyncPageState get _syncPageState {
    if (_syncing) return SyncPageState.syncing;
    if (_lastSyncFailed) return SyncPageState.failed;
    if (_settings.canSync && _lastSyncAt != null) return SyncPageState.synced;
    return SyncPageState.idle;
  }

  /// 「上次检查：3 分钟前（无变化）」；从没查过就是「尚未检查」。
  ///
  /// 设置页的同步卡片和同步面板共用这一句：两处说法不一致，用户就不知道
  /// 该信哪一个。
  String get _lastCheckLabel =>
      syncCheckLine(_cadence.lastCheckAt, _cadence.lastCheckResult);

  /// 权限页：通知 / 精确闹钟 / 全屏通知 / 悬浮窗 / 电池优化 / 完全后台行为 /
  /// 后台锁定 / 无障碍服务 / 自启动——九项全在这里，别处不再有权限入口。
  ///
  /// 状态和跳转都在原生侧（`app.remindsync/permissions` 通道），这里只负责
  /// 把页面推出来——Dart 侧不猜「有没有权限」，问系统。
  Future<void> _openPermissions() async {
    Haptics.select();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const PermissionScreen()),
    );
    if (mounted) setState(() {});
    // 用户可能是在权限页里刚开好无障碍，然后从别的应用复制了东西回来。
    unawaited(_checkClipboard());
  }

  Future<void> _openSettings({bool openSync = false}) async {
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
            openSyncOnStart: openSync,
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
            onRebuildVault: (passphrase) =>
                _rebuildVaultOnDrive(_settings, passphrase),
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
            onSync: (settings) async {
              // The form may hold edits that were never saved; sync what the user is
              // looking at, then persist it so the two cannot disagree.
              await _saveSettings(settings);
              final outcome = await _runSync();
              if (outcome == null) return;
              if (!mounted) return;
              // 成功就说「已同步」+ 时间；只有真失败才保留失败原因。
              setState(() => _lastSyncLabel = outcome.ok
                  ? tr('已同步 · {clock}',
                      args: {'clock': _clockOf(DateTime.now())})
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
            onImport: (json) async => _importTasks(Backup.decode(json)),
            onExportIcs: () async => Ics.encode(_tasks),
            onImportIcs: (ics) async => _importTasks(Ics.decode(ics)),
            onClearTasks: () async {
              for (final task in _tasks) {
                await widget.store.delete(task.id);
                ReminderService.cancel(task.id);
              }
              // 清空完要让空结果**真的**盖掉界面上的列表。
              // 普通的 _reload 遇到「库里是空的」会留着当前列表不动（怕把界面
              // 误清空），于是点了清空、任务还在——用户看着像没生效。
              // 这里要的就是「库空 = 界面空」，所以用 authoritative。
              await _reload(authoritative: true);
              // 清空也要推：否则另一台设备下次同步又把它们带回来。
              _schedulePush();
            },
            lastSyncLabel: _lastSyncLabel,
            syncState: _syncPageState,
            lastSyncAt: _lastSyncAt,
            lastCheckAt: _cadence.lastCheckAt,
            lastCheckResult: _cadence.lastCheckResult,
            // 冷却期间把「约 X 分钟后再试」也带进设置页：用户是在这里点
            // 「立即同步」的，报 503 原文没有用。
            syncCooldownLabel: _rateLimited ? _cooldownLabel : null,
            lastCheckLabel: _lastCheckLabel,
            onOpenPermissions: _openPermissions,
            initialThemeLabel: _themeLabelFromMode(widget.themeMode),
            initialLanguage: _language,
            initialSettings: _settings,
            syncHasVault: _sync?.hasVault ?? false,
            syncUnlocked: _sync?.isUnlocked ?? false,
            // 同步页上要列出网盘上参与同步的设备（含这台）。
            loadDevices:
                _sync == null ? null : () => _sync!.listDevices(_settings),
            // 别的设备可以从列表里删掉（只删在场记录，不是吊销）。
            forgetDevice: _sync == null
                ? null
                : (device) => _sync!.forgetDevice(_settings, device),
            upcomingTasks: _tasks,
          ),
        ),
      ),
    );
    // 设置页里能换底部栏样式，回到首页重建一次。
    if (mounted) setState(() {});
    // 设置页压在上面时那次「回前台」检查没敢弹卡（卡片属于首页）。用户可能
    // 就是在这段时间里从别的应用复制了东西：回到首页再检查一次。
    unawaited(_checkClipboard());
  }

  @override
  Widget build(BuildContext context) {
    // Colours are read from AppColors, which is not an InheritedWidget, so nothing
    // would otherwise mark this screen dirty when the mode changes. Reading the
    // theme here creates that dependency: a light/dark switch rebuilds the screen
    // and every card on it picks up the new palette.
    Theme.of(context);
    // 设置里关掉功能、或文件里记录的激活状态被清掉时，内存里的旧页面
    // 形态也要跟着落下，免得下次长按需要按两下。
    if (!AppPrefs.calendarTimelineEnabled || !AppPrefs.homeTimelineActive) {
      _homeTimeline = false;
    }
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
      bottomNavigationBar: layout.useRail
          ? null
          // 状态条挂在底部栏**上方**：它和底部栏是一组（都在屏幕下沿），
          // 同步这件事就发生在用户眼皮底下，不用抬头找。
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SyncStatusBanner(
                  state: _syncBannerState,
                  label: syncBannerLabel(
                    state: _syncBannerState,
                    configured: _settings.isComplete,
                    rateLimited: _rateLimited,
                    cooldownLabel: _cooldownLabel,
                    lastSyncClock:
                        _lastSyncAt == null ? null : _clockOf(_lastSyncAt!),
                  ),
                  onTap: _openSyncPageFromHome,
                ),
                _bottomBar(),
              ],
            ),
    );
  }

  /// 手机 / 平板竖屏：原来的单列 + 底部栏。
  Widget _singleColumn(BuildContext context, AppLayout layout) {
    final overdue = _recentOverdueEntries();
    return Stack(
      children: [
        Column(
          children: [
            _Header(
              title: _title,
              subtitle: _headerSubtitle,
              onSettings: _openSettings,
              onSearch: _openSearch,
              hasNewVersion: hasNewVersion.value,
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
                        child: TabSwitcher(
                          // 只有 tab 真的换了才播过渡（见 [TabSwitcher]）：
                          // 首页每次重建都拿新的内容实例，用 AnimatedSwitcher
                          // 会被误判成「换页」，把整棵子树拆掉重建 —— 滚动位置、
                          // 日历看的那天全丢，重建时出错还会留下一大块灰。
                          tabId: _tab,
                          animated: AppearanceAccess.motionEnabled,
                          builder: (context) => _body(),
                        ),
                      ),
                    ),
            ),
          ],
        ),
        // 悬浮栏底下那道渐变幕布：内容滚到底时溶进去，不跟胶囊撞在
        // 一起（见 [BottomScrollEdge]）。通栏底部栏自带一条上边线，栏和列表
        // 本来就是分开的两块，不需要这一层。
        //
        // 用户设了自定义背景图之后这层幕布要撤掉：它会用页面底色把照片盖成
        // 一条渐变白纱，底部栏只要半透明底透出照片就够了（见 TabBarFloating
        // 的 frost 参数）。
        if (AppearanceAccess.floatingTabBar &&
            !AppBackground.instance.effectiveEnabled)
          BottomScrollEdge(barHeight: bottomBarHeight(context)),
        // 「今」浮在日历页的右下角，贴在底部栏的上方。
        //
        // 它不能挂在底部栏里：底部栏是一块有边界的盒子，伸出去的那截按钮
        // 不参与命中测试，只有压进栏里的十几像素能点。放在页面这一层，整颗
        // 按钮都点得动。
        //
        // **位置沿用原来的那一个**（右边 16、底边贴着列表底部留白，也就是浮在
        // 栏的上沿之上），只有**大小**改成跟悬浮栏那颗加号钮一样大——用户要
        // 的是「回到原来的位置，但和加号一样大」。
        if (_tab == 1)
          Positioned(
            right: _todayButtonRight,
            bottom: _todayButtonBottom(context),
            child: TodayButton(
                size: _todayButtonSize,
                radius: _todayButtonRadius,
                onTap: () => _calendarKey.currentState?.goToToday()),
          ),
        if (_homeTodayVisible)
          Positioned(
            right: _todayButtonRight,
            bottom: _todayButtonBottom(context),
            child: TodayButton(
              size: _todayButtonSize,
              radius: _todayButtonRadius,
              onTap: _goHomeToday,
            ),
          ),
        // 「买许可证」的悬浮按钮：浮在**今日页**底部栏那颗加号的上方。
        //
        // 位置、尺寸、圆角、底色、投影全照抄日历页的「今」按钮——两颗按钮在右手
        // 边排成一列，一上一下，视觉上是一对。
        //
        // 什么时候出现：还在试用期（= 首次安装之后的那几天）。试用期一到它自己
        // 就消失，用户不用去关（见 data/license_nudge.dart）。
        if (_tab == 0 && _showLicenseNudge && !_homeTodayVisible)
          Positioned(
            right: _licenseNudgeRight,
            bottom: _licenseNudgeBottom(context),
            child: LicenseNudgeButton(
              size: _licenseNudgeSize,
              radius: _licenseNudgeRadius,
              onTap: _openLicensePage,
            ),
          ),
        if (_tab == 0 &&
            AppPrefs.calendarTimelineEnabled &&
            _homeTimeline &&
            overdue.isNotEmpty)
          Positioned(
            right: _todayButtonRight,
            bottom: _overdueButtonBottom(context),
            child: OverdueAlertButton(
              count: overdue.length,
              size: _todayButtonSize,
              radius: _todayButtonRadius,
              onTap: () => _openOverdueEntry(overdue),
            ),
          ),
        // 剪贴板里刚复制的那句话：问一句要不要建成任务，浮在**顶部安全区下方**
        // 5dp（见 [clipOfferTop]），不挡底部栏，也不盖住正在看的列表。
        _clipboardOverlay(context),
      ],
    );
  }

  /// 「今」按钮离屏幕右边多远。
  ///
  /// 和悬浮栏那颗加号钮同一条右边线（都是 [floatingAddButtonRightGap]）：两颗
  /// 按钮在右手边排成一列，一上一下。
  double get _todayButtonRight => floatingAddButtonRightGap;

  /// 「今」按钮的底边离屏幕底。
  ///
  /// 贴着列表底部留白（[contentBottomPadding]）——也就是浮在底部栏的上沿之上
  /// 一小格。通栏和悬浮栏都用这一个数：栏本身有多高，contentBottomPadding 会
  /// 跟着算。
  double _todayButtonBottom(BuildContext context) =>
      contentBottomPadding(context);

  /// 「今」按钮的边长：跟悬浮栏那颗加号钮一样大（[floatingAddButtonSize]）。
  double get _todayButtonSize => floatingAddButtonSize;

  /// 「今」按钮的圆角：跟加号钮同一个（[AppearanceAccess.floatingBarRadius]）。
  double get _todayButtonRadius => AppearanceAccess.floatingBarRadius;

  /// 「买许可证」那颗悬浮按钮要不要画。
  ///
  /// 还在试用期才画（见 [LicenseNudge.shouldShow]）。已经买过的人不需要被提醒
  /// 去购买；试用结束它自己就消失了。
  bool get _showLicenseNudge => LicenseNudge.shouldShow(
        LicenseStore.instance.entitlement,
        loaded: LicenseStore.instance.loaded,
      );

  /// 它离屏幕右边多远。
  ///
  /// 和「今」按钮同一条右边线（[floatingAddButtonRightGap]）：两颗按钮在右手边
  /// 排成一列，一上一下。
  double get _licenseNudgeRight => floatingAddButtonRightGap;

  /// 它的底边离屏幕底。
  ///
  /// 和「今」按钮同一个数（[contentBottomPadding]）——两颗按钮在右手边排成一
  /// 列，一上一下，浮在底部栏那颗加号的上方。
  double _licenseNudgeBottom(BuildContext context) =>
      contentBottomPadding(context);

  /// 逾期提醒钮要躲开「今 / 买许可证」那一行；没有那一行时直接贴加号上方。
  double _overdueButtonBottom(BuildContext context) {
    final rowOccupied = _homeTodayVisible || (_tab == 0 && _showLicenseNudge);
    return contentBottomPadding(context) +
        (rowOccupied ? _todayButtonSize + 12 : 0);
  }

  /// 边长：跟「今」按钮、加号钮一样大（[floatingAddButtonSize]）。
  double get _licenseNudgeSize => floatingAddButtonSize;

  /// 圆角：跟「今」按钮同一个（[AppearanceAccess.floatingBarRadius]）。
  double get _licenseNudgeRadius => AppearanceAccess.floatingBarRadius;

  /// 点那颗按钮：去许可证页。
  Future<void> _openLicensePage() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const LicenseScreen()),
    );
    if (mounted) setState(() {});
  }

  /// 平板横屏的三栏：左「清单 / 月历」、右「公共区域」、最右竖排导航。
  ///
  /// 和桌面端同一套比例：两块面板 3 : 2，中间 10dp，外层 10dp，导航固定
  /// [AppLayout.railWidth]（76dp）。
  Widget _threePane(BuildContext context, AppLayout layout) {
    final overdue = _recentOverdueEntries();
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
                    onSelect: _selectTab,
                    onAdd: () => _openEditor(),
                  ),
                ),
              ),
            ],
          ),
        ),
        // 「今」浮在右栏（当天清单）的右下角：换到别的月份之后一键回来。
        //
        // 位置还是原来的那一个；大小跟单列布局共用同一档（[floatingAddButtonSize]
        //），平板上不能是另一颗尺寸的「今」。
        if (_tab == 1)
          Positioned(
            right: railEdge + 16,
            bottom: 26,
            child: TodayButton(
                size: _todayButtonSize,
                radius: _todayButtonRadius,
                onTap: () => _calendarKey.currentState?.goToToday()),
          ),
        if (_homeTodayVisible)
          Positioned(
            right: railEdge + 16,
            bottom: 26,
            child: TodayButton(
              size: _todayButtonSize,
              radius: _todayButtonRadius,
              onTap: _goHomeToday,
            ),
          ),
        // 「买许可证」的悬浮按钮：浮在**今日页**右栏的右下角。
        //
        // 手机上它在底部栏那颗加号的上方；平板没有底部栏（加号在竖排导航里），
        // 所以落在右栏的右下角——右边线和底边都跟「今」按钮齐平。两颗按钮不会
        // 同时出现（一个在 tab 0、一个在 tab 1），不会互相压。
        if (_tab == 0 && _showLicenseNudge && !_homeTodayVisible)
          Positioned(
            right: railEdge + 16,
            bottom: 26,
            child: LicenseNudgeButton(
              size: _licenseNudgeSize,
              radius: _licenseNudgeRadius,
              onTap: _openLicensePage,
            ),
          ),
        if (_tab == 0 &&
            AppPrefs.calendarTimelineEnabled &&
            _homeTimeline &&
            overdue.isNotEmpty)
          Positioned(
            right: railEdge + 16,
            bottom: 26 +
                ((_homeTodayVisible || (_tab == 0 && _showLicenseNudge))
                    ? _todayButtonSize + 12
                    : 0),
            child: OverdueAlertButton(
              count: overdue.length,
              size: _todayButtonSize,
              radius: _todayButtonRadius,
              onTap: () => _openOverdueEntry(overdue),
            ),
          ),
        // 识别卡：顶部安全区下方 5dp，左右与两栏内容的留白对齐
        // （外层 10 + 面板内边距 16；右边避开导航栏）。
        _clipboardOverlay(context, left: 26, right: railEdge + 16),
      ],
    );
  }

  /// 左栏：待办板块。日历 tab 上换成月历（和桌面端一样，点日期看右边）；
  /// 文件夹 tab 上换成文件夹页。
  Widget _listsPane() {
    if (_loading) return const _Loading();
    if (_tab == 1) {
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
      tags: _taskTags,
      heading: tr('全部'),
      // 「今日」在右栏（那块窄栏就是今天要做的事），左栏不重复它：
      // 同一张卡一屏出现两次没有意义（桌面端也是这么分的）。
      includeToday: false,
      // 左栏按「先填满左列再填右列」排：逾期 / 近三日 一列，
      // 近七日 / 近十五日 一列。
      columnMajor: true,
      // 筛选状态和右栏共用一份：左栏换一组标签，右栏的今日清单跟着变。
      selectedTag: _selectedTag,
      onTagSelected: _selectTag,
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
          subtitle: _tab == 1 ? tr('点一天看那天的安排') : _dateLabel,
          onSettings: _openSettings,
          onSearch: _openSearch,
          hasNewVersion: hasNewVersion.value,
        ),
        _headerDivider(),
        Expanded(
          child: _loading
              ? const _Loading()
              : _tab == 1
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
                  // 今日 tab：右栏是「今天要做的事」，其余各组在左栏。
                  : TodayList(
                      tasks: _tasks,
                      onlyToday: true,
                      onComplete: _complete,
                      onDelete: _delete,
                      onEdit: (task) => _openEditor(task),
                    ),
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
  ///
  /// 位置由 [clipOfferTop] 决定（安全区 + 5dp），出现/消失都是 200ms 的
  /// 淡入 + 轻微下移，左右留白和列表一致。
  Widget _clipboardOverlay(
    BuildContext context, {
    double left = 16,
    double right = 16,
  }) {
    return Positioned(
      left: left,
      right: right,
      top: clipOfferTop(context),
      child: AnimatedSwitcher(
        duration: clipOfferAnimation,
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, -0.08),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        // key 里带上文字：换了一条剪贴板内容就等于换了一张卡，旧卡的 5 秒
        // 自动收起计时器不会再把新卡一起收掉。
        child: _clipboardText == null
            ? const SizedBox.shrink(key: ValueKey('clip_offer_hidden'))
            : KeyedSubtree(
                key: ValueKey('clip_offer:$_clipboardText'),
                child: _clipboardCard(),
              ),
      ),
    );
  }

  /// 卡片本体。
  Widget _clipboardCard() {
    // 记下这张卡对应的是哪一段文字：换卡片之后旧卡片的回调（5 秒自动收起、
    // 滑动忽略）不能再把新卡片关掉。
    final text = _clipboardText!;
    return Center(
      child: ConstrainedBox(
        // 平板上别让这条卡片横跨 1200dp：内容只有一行字。
        constraints: const BoxConstraints(maxWidth: 520),
        child: ClipboardOfferCard(
          text: text,
          title: _clipboardTitle,
          dueAt: _clipboardDue ?? DateTime.now(),
          reminders: _clipboardReminders,
          onAdd: (title, due, reminders) {
            if (text != _clipboardText) return;
            _addFromClipboard(title, due, reminders);
          },
          onDismiss: () => _dismissClipboard(text),
        ),
      ),
    );
  }

  /// 底部栏（手机 / 平板竖屏）。
  Widget _bottomBar() {
    return TabBarFloating(
      index: _tab,
      onSelect: _selectTab,
      onAdd: () => _openEditor(),
      onListLongPress: _toggleHomeTimeline,
    );
  }

  /// 日历里改过一条（「重复任务只跳过这一次」）：先更新内存，再落库。
  void _saveFromCalendar(TaskItem task) {
    setState(() {
      _setTasks([
        for (final item in _tasks) item.id == task.id ? task : item,
      ]);
    });
    void_apply(_persist(task));
  }

  /// 当前 tab 的整页内容。
  ///
  /// 手机上有两页：今日（全部待办）、日历。
  Widget _body() {
    switch (_tab) {
      case 1:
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
        if (AppPrefs.calendarTimelineEnabled && _homeTimeline) {
          return HomeTimeline(
            tasks: _tasks,
            selectedDay: _homeTimelineDay,
            onDayChanged: _onHomeDayChanged,
            onEdit: (task) => _openEditor(task),
            onTaskTimeChanged: _updateTimelineTask,
            focusTaskId: _timelineFocusTaskId,
            focusTaskEpoch: _timelineFocusTaskEpoch,
          );
        }
        // 今日页现在列出**全部**待办：逾期 → 今日 → 近三日 → 近七日 → 近十五日。
        //
        // 以前今日页只到「近三日」，更远的都塞在清单页里；清单页去掉之后，
        // 那些任务就再没有地方能看到了——一屏之内看全，才是这一页该做的事。
        return TodayList(
          tasks: _tasks,
          onComplete: _complete,
          onDelete: _delete,
          onEdit: (task) => _openEditor(task),
          onRefresh: _refreshFromDrive,
        );
    }
  }

  /// 打开搜索页。
  ///
  /// 压在首页之上的一页：搜的是**所有任务**（跨标签、含已完成的）。
  ///
  /// 任务列表从 [_tasksNotifier] 拿：搜索页自己收不到首页的 setState，
  /// 首页勾掉或删掉一条，它得跟着变。
  void _openSearch() {
    Haptics.select();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeContext) => ValueListenableBuilder<List<TaskItem>>(
          valueListenable: _tasksNotifier,
          builder: (context, tasks, _) => TaskSearchScreen(
            tasks: tasks,
            onComplete: _complete,
            onDelete: _delete,
            // 编辑在搜索页之上弹出来：关掉它，回到搜索，搜的那一批还在原地。
            onEdit: (task) => _openEditor(task),
            // 搜不到就地新建：那句话已经在输入框里了，不用再打一遍。
            onCreate: (title) => _openEditorAt(title),
          ),
        ),
      ),
    );
  }

  /// 带着一个标题打开「随手记一条」那张纸。
  ///
  /// 只用于「搜索没搜到 → 就用这个词新建」：标题已经定了，光标落在末尾，
  /// 用户接着补时间和清单就行。
  void _openEditorAt(String title) {
    final draft = TaskItem(
      id: 'new-${DateTime.now().microsecondsSinceEpoch}',
      title: title.trim(),
      dueAt: _defaultDueAt(null),
    );
    showQuickAdd(
      context,
      draft: draft,
      onSave: (saved) => void_apply(_persist(saved)),
      onAiDrafts: _persistAiDrafts,
    );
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
    required this.onSearch,
    required this.hasNewVersion,
    this.embedded = false,
  });

  final String title;
  final String subtitle;
  final VoidCallback onSettings;

  /// 打开搜索页。
  ///
  /// 以前搜索框长在清单页顶上，而清单页和今日页几乎一模一样——「搜索」看起来
  /// 像清单页的一部分，用户得先想到「切到清单页」才找得到它。现在搜索是顶栏
  /// 里的一枚图标：任何时候点一下就是搜索。
  final VoidCallback onSearch;

  /// 设置图标右上角那颗小红点：发现新版本时亮，进去看过一次就灭。
  final bool hasNewVersion;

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
        // 标题/副标题整块与右侧的按钮垂直居中：以前顶部对齐，按钮顶端和标题
        // 顶端齐平，视觉上像按钮「掉」在标题旁边。
        crossAxisAlignment: CrossAxisAlignment.center,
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
          // 顶栏只留两枚：搜索、设置。
          //
          // 那朵「同步状态」的云搬到了底部栏上方（见 [SyncStatusBanner]）：
          // 它常年不变、又要点开才知道内容，占着顶栏最贵的位置不值；而且同步
          // 失败时它变个颜色，用户多半也看不出那是在报警。
          IconButton(
            onPressed: onSearch,
            icon: AppIcon(AppIcons.search,
                size: 28, color: AppColors.inkSecondary),
            tooltip: tr('搜索'),
          ),
          _SettingsButton(onTap: onSettings, showDot: hasNewVersion),
        ],
      ),
    );
  }
}

/// 顶栏那颗「设置」，右上角可以挂一颗小红点。
///
/// 红点用 [Stack] 叠在图标右上角：只改一点点像素，不挤压旁边的搜索按钮。
class _SettingsButton extends StatelessWidget {
  const _SettingsButton({required this.onTap, required this.showDot});

  final VoidCallback onTap;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tr('设置'),
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          AppIcon(AppIcons.hexagon, size: 28, color: AppColors.inkSecondary),
          if (showDot)
            Positioned(
              right: -1,
              top: -1,
              child: Container(
                key: const ValueKey('header_new_version_dot'),
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: const Color(0xFFE5484D),
                  shape: BoxShape.circle,
                  // 一圈和页面同色的描边：压在图标上也分得开。
                  border: Border.all(color: AppColors.page, width: 1.6),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The grouped task list used by the Today screen.
///
/// It now carries the whole backlog — overdue, today, the next three days, the
/// next week, the next fortnight — because the separate Lists page is gone.
class TodayList extends StatelessWidget {
  const TodayList({
    super.key,
    required this.tasks,
    required this.onComplete,
    required this.onDelete,
    required this.onEdit,
    this.onRefresh,
    this.onlyToday = false,
  });

  final List<TaskItem> tasks;
  final void Function(TaskItem, bool) onComplete;
  final void Function(TaskItem) onDelete;
  final void Function(TaskItem) onEdit;

  /// 往下拉的时候去网盘上取一次数据。
  final Future<void> Function()? onRefresh;

  /// 只列「今日」这一组。
  ///
  /// 平板三栏的右栏就是「今天要做的事」，其余各组在左栏——同一张卡一屏出现
  /// 两次，用户会以为点不动。
  final bool onlyToday;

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
          // 分组标题：名字加粗、件数做成胶囊、右边补一段日期范围
          // （「近三日」这种相对的说法要变成具体的日子才看得清）。
          TaskGroupHeader(group: group),
          for (final task in group.tasks)
            Padding(
              // 同一位置换了任务时，让 Element 按 id 重新配对：
              // 没有 key 的话，删掉中间一条后下面那条会继承退场动画的零高度。
              key: ValueKey('task_row_${task.id}'),
              padding: EdgeInsets.only(bottom: AppMetrics.listGap),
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
            children: [
              for (var i = 0; i < groups.length; i++) block(groups[i]),
            ],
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
    // 全部分组：逾期 → 今日 → 近三日 → 近七日 → 近十五日。
    //
    // 以前今日页只到「近七日」，更远的在清单页；清单页去掉之后，那些任务
    // 再没有地方能看到了。
    final groups = groupTasks(tasks, onlyToday: onlyToday);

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
        // 顶部留白 = 一格（见 AppMetrics.rowGap）：只有横向的内边距是 16。
        padding: EdgeInsets.fromLTRB(
          16,
          AppMetrics.rowGap,
          16,
          contentBottomPadding(context),
        ),
        children: [
          if (banner != null) ...[
            banner,
            // 横幅与下面第一组之间也是一格，和卡片之间一样。
            const SizedBox(height: AppMetrics.rowGap),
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
  });

  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: AppearanceAccess.floatingBarRadius,
      border: Border.all(color: AppColors.surfaceBorder),
      // 平板侧栏和底部栏一样：默认垫一层遮布，有背景图时去掉。
      frost: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _RailIcon(
              svg: AppIcons.listCheck,
              active: index == 0,
              label: tr('tab.today'),
              onTap: () => onSelect(0),
            ),
            const SizedBox(height: 6),
            _RailIcon(
              svg: AppIcons.calendar,
              active: index == 1,
              label: tr('tab.calendar'),
              onTap: () => onSelect(1),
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
                  child:
                      Icon(Icons.add_rounded, size: 28, color: AppColors.onInk),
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
    this.onListLongPress,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;
  final VoidCallback? onListLongPress;

  @override
  Widget build(BuildContext context) {
    final inset = bottomInset(context);
    // 通栏：每格等分整条，所以这里包 Expanded（[_TabIcon] 自己不带）。
    final tabs = [
      Expanded(
        child: _TabIcon(
            svg: AppIcons.listCheck,
            active: index == 0,
            label: tr('tab.today'),
            onTap: () => onSelect(0),
            onLongPress: onListLongPress),
      ),
      Expanded(
        child: _TabIcon(
            svg: AppIcons.calendar,
            active: index == 1,
            label: tr('tab.calendar'),
            onTap: () => onSelect(1)),
      ),
    ];

    if (AppearanceAccess.floatingTabBar) {
      // 悬浮样式：导航装在一个胶囊里，加号是右边独立的方钮，中间靠
      // spaceBetween 空开，底下的内容能透出来。
      //
      // **胶囊按内容宽度给，不拉满**：以前这里用 Expanded，两个 tab 的时候
      // 胶囊被撑到整屏宽（「悬浮状态有点长」）。
      //
      // **高度 60**（见 [AppMetrics.floatingBarHeight]）：52 那版在大屏手机上
      // 显得薄，摸起来也不够「一颗按钮」。图标跟着放到 28，上下各留 16 呼吸。
      // 读生效值：试用到期后回到默认的通栏，激活后自动恢复悬浮。
      final radius = AppearanceAccess.floatingBarRadius;
      const barH = AppMetrics.floatingBarHeight;
      const iconSize = AppMetrics.floatingBarIcon;
      // 悬浮胶囊里的图标跟着胶囊一起放大。
      final compactTabs = [
        _TabIcon(
            svg: AppIcons.listCheck,
            active: index == 0,
            label: tr('tab.today'),
            size: iconSize,
            onTap: () => onSelect(0),
            onLongPress: onListLongPress),
        _TabIcon(
            svg: AppIcons.calendar,
            active: index == 1,
            label: tr('tab.calendar'),
            size: iconSize,
            onTap: () => onSelect(1)),
      ];
      return Container(
        width: double.infinity,
        height: barH +
            AppMetrics.floatingBarTopGap +
            AppMetrics.floatingBarBottomGap +
            inset,
        padding: EdgeInsets.fromLTRB(
          16,
          AppMetrics.floatingBarTopGap,
          16,
          AppMetrics.floatingBarBottomGap + inset,
        ),
        color: Colors.transparent,
        child: Row(
          // 左边放导航、右边放加号，中间用 spaceBetween 撑开：
          // 两个动作分属两端，拇指往左够导航、往右够加号，不会点错。
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // 一颗 tab 占 72dp 的触摸格；两颗之间靠胶囊内的 spaceBetween 拉开。
            SizedBox(
              width: compactTabs.length * 72.0 + 14,
              // 悬浮胶囊也走玻璃面：调「卡片毛玻璃」时它和卡片一起变。
              child: _floatingShadow(
                radius,
                GlassSurface(
                  radius: radius,
                  height: barH,
                  color: AppColors.barGlass,
                  // 默认（没有背景图）在胶囊后面垫一层遮布；设了背景图就去掉。
                  frost: true,
                  // 描边比卡片那条更深一档：胶囊是纯白的，页面底色也是纯白，
                  // 只靠 `surfaceBorder` 那道浅线根本分不出边界。
                  border: Border.all(color: AppColors.floatingBarBorder),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final tab in compactTabs)
                          SizedBox(width: 58, child: tab),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _floatingShadow(
              radius,
              GlassSurface(
                radius: radius,
                height: barH,
                color: AppColors.barGlass,
                // 加号钮也是同一块玻璃面：同样默认遮布、有背景图时去掉。
                frost: true,
                border: Border.all(color: AppColors.floatingBarBorder),
                child: SizedBox(
                  // 加号钮跟胶囊一样高，宽度也放大到 60：60×60 是「一颗圆钮」
                  // 的比例，52×52 在高 60 的胶囊旁边会显得矮一截。
                  width: barH,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(radius),
                      onTap: onAdd,
                      child: Icon(Icons.add_rounded,
                          size: iconSize, color: AppColors.ink),
                    ),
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
        // 通栏也是「浮在内容上」的一层：默认用遮布把滚到栏下的内容糊掉。
        frost: true,
        // 栏比卡片再透一档：不然 0.8 的白几乎看不出磨砂。
        color: AppColors.barGlass,
        // 通栏**留边框，只去掉底边**：左右随手势滑、上边把栏和列表分开，
        // 底边贴着屏幕边缘，画出来只是屏幕最底下多一条线。
        border: Border(
          top: BorderSide(color: AppColors.surfaceBorder),
          left: BorderSide(color: AppColors.surfaceBorder),
          right: BorderSide(color: AppColors.surfaceBorder),
        ),
        child: Padding(
          padding: EdgeInsets.only(bottom: inset),
          child: Row(
            children: [
              ...tabs,
              _AddButton(onTap: onAdd),
            ],
          ),
        ),
      ),
    );
  }
}

/// 悬浮胶囊外面那圈投影：让它真的浮在内容上面，而不是一块贴上去的白板。
///
/// [GlassSurface] 自己那份投影画不出来：玻璃面外面套着 `ClipRRect`，Material
/// 的投影超出圆角的那一圈正好被它裁掉（见 `GlassSurface` 里 ClipRRect 的位置）。
///
/// 所以投影画在这一层：[DecoratedBox] 的装饰**先**画、玻璃面**后**画，阴影
/// 被玻璃面盖住中间、只从四周露出来——就是投影该有的样子。
Widget _floatingShadow(double radius, Widget child) {
  return DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      boxShadow: AppColors.floatingBarShadow,
    ),
    child: child,
  );
}

/// One destination. The whole quarter of the bar is tappable, not just the glyph —
/// a 32dp icon is a small target on a 72dp bar.
///
/// 它**自己不带 Expanded**：铺满整格（通栏）还是一个固定宽度（悬浮胶囊）由
/// 调用方决定。以前内部写死了 Expanded，悬浮样式就只剩「被 Expanded 撑满整屏」
/// 这一条路——两个 tab 时胶囊被拉成一整条，「太长」就是这么来的。
class _TabIcon extends StatelessWidget {
  const _TabIcon(
      {required this.svg,
      required this.active,
      required this.label,
      required this.onTap,
      this.onLongPress,
      this.size = 32});

  final String svg;
  final bool active;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// 图标尺寸：通栏 32，悬浮胶囊（52dp 高）用 26。
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      selected: active,
      child: SizedBox.expand(
        child: InkResponse(
          onTap: onTap,
          onLongPress: onLongPress,
          radius: 40,
          child: Center(
            child: AppIcon(svg,
                size: size,
                color: active ? AppColors.ink : AppColors.inkTertiary),
          ),
        ),
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({required this.onTap});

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
/// renders at exactly the same box as the tab icons (also 32dp).
///
/// 颜色跟「没被选中的 tab」用同一个 [AppColors.inkTertiary]：以前这里是
/// inkSecondary，比两边的 tab 更黑一档，加号看着像「已经选中」的那一个。
class _ThinPlus extends StatelessWidget {
  const _ThinPlus({this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const ValueKey('plus_sizing'), // for tab_bar_test.dart
      width: size,
      height: size,
      child: AppIcon(AppIcons.plus, size: size, color: AppColors.inkTertiary),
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

/// 最该处理的那一条：**最近的即将发生**，一条都没有了才看**刚刚逾期**的。
///
/// 用户报的是「最该处理怎么还提醒我三个月前的东西」：那条早就被放弃了，
/// 却因为逾期时间最早而一直占着置顶——置顶回答的应该是「现在做什么」，
/// 不是「哪条欠得最久」。规则改成：
///
///   * 先看还没到点的：按当前时间最近的那一条（今天马上就要做的）；
///   * 一条未到点的都没有，才看刚逾期的：逾期不超过 [urgentOverdueDays] 天，
///     取**最晚**的那一条（刚刚过点的那条，而不是搁了最久的）；
///   * 逾期超过 [urgentOverdueDays] 天的，用户多半已经放弃，不占这个位置。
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
  // 先找还没到点的：按时间升序里第一个就是最近的那个（马上要做的）。
  for (final task in pending) {
    if (!task.dueAt!.isBefore(now)) return task;
  }
  // 一条未到点的都没有了，才看刚逾期的：从最晚的那条往前找（刚过点的），
  // 搁得太久的（超过三天）直接跳过，不占这个位置。
  for (var i = pending.length - 1; i >= 0; i--) {
    final due = pending[i].dueAt!;
    if (daysOverdue(due, now) <= urgentOverdueDays) return pending[i];
  }
  return null;
}

/// 首页顶部那条「最该处理 / 接下来」提示。
///
/// 第一屏就该回答「现在最该做什么」，而不是让用户自己在几组里挑。
///
/// ## 它现在是一张**卡片**
///
/// 以前它是另一副样子：4dp 的直杠、11px 的小标签、55 高的一个扁盒子，孤零零
/// 搁在一排 60 高的卡片上面——高矮胖瘦都不是同一套，看着像贴上去的便利贴。
/// 用户报的是「置顶这条要做卡片样式优化，高度跟原卡片高度一致或者更高一点，
/// 左边的一条杠也要跟清单卡片中的一致」。
///
/// 现在它跟清单卡片是**同一副骨架**：同样的圆角、同样的描边、同样的内边距、
/// 同样的标题字号、同样的元信息行——所以**高度严丝合缝**（不是估出来的一个
/// 常数，是同一套尺寸算出来的），左边的杠也换成同一颗 [PriorityBar]。
///
/// 只留两处不一样，好让人一眼认出它是置顶的：
///   * 第二行左边写「最该处理」/「接下来」，右边写时间；
///   * 标题比卡片重一档（w700，尺寸一样）。
///
/// 颜色也跟着清单卡片走：色条取任务的优先级（[priorityBarColor]），时间在
/// 逾期时用卡片那支橙（[AppColors.overdueMark]）。横幅画的就是这条任务本身，
/// 它下面还会再出现一次——同一个任务在两处不能一个红一个灰。
class _UrgentBanner extends StatelessWidget {
  const _UrgentBanner({required this.task});

  final TaskItem task;

  @override
  Widget build(BuildContext context) {
    final due = task.dueAt!;
    final now = DateTime.now();
    final overdue = due.isBefore(now) &&
        !(task.repeat != RepeatRule.none && isCompletedOn(task, due));
    final hm =
        '${due.hour.toString().padLeft(2, '0')}:${due.minute.toString().padLeft(2, '0')}';
    // 不是今天的就带上日期：只写「09:00」会让人以为是今天九点——
    // 三月那条旧任务就是这样被当成今天的事顶在最上面的。
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(due.year, due.month, due.day);
    final when = day == today
        ? hm
        : day == today.subtract(const Duration(days: 1))
            ? tr('昨天 {hm}', args: {'hm': hm})
            : day == today.add(const Duration(days: 1))
                ? tr('明天 {hm}', args: {'hm': hm})
                : tr('{month}月{day}日 {hm}{range}', args: {
                    'month': '${due.month}',
                    'day': '${due.day}',
                    'hm': hm,
                    'range': '',
                  });

    return Container(
      // 和清单卡片同一副皮：底色、圆角、描边都读同一套。
      decoration: AppColors.themeStyle == AppThemeStyle.retro
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.surfaceBorder),
              ),
            )
          : BoxDecoration(
              color: AppColors.surface,
              borderRadius: AppRadius.card,
              border: Border.all(color: AppColors.surfaceBorder),
            ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 关闭点击完成框完成时恢复原来的优先级色条；横幅就是这条任务本身。
            if (!AppearanceAccess.tapToComplete)
              PriorityBar(color: priorityBarColor(task)),
            Expanded(
              child: Padding(
                // 与清单卡片同一套内边距（紧凑模式同样跟着缩）。
                padding: EdgeInsets.fromLTRB(
                    AppearanceAccess.tapToComplete ? 14 : 10,
                    AppearanceAccess.compact ? 7 : 10,
                    14,
                    AppearanceAccess.compact ? 7 : 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      task.title.trim().isEmpty
                          ? tr('未命名任务')
                          : task.title.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      // 尺寸和卡片标题一样（17），只重一档字重——高度因此
                      // 和卡片严丝合缝。
                      style: AppText.cardTitle
                          .copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Text(
                          overdue ? tr('最该处理') : tr('接下来'),
                          style: AppText.cardMeta.copyWith(
                            fontWeight: FontWeight.w600,
                            color: AppColors.inkSecondary,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          overdue
                              ? tr('逾期 · {clock}', args: {'clock': when})
                              : when,
                          style: AppText.cardMeta.copyWith(
                            color: overdue
                                ? AppColors.overdueMark
                                : AppColors.inkMeta,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

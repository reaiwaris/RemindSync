import 'app_icons.dart';
import 'background.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';
import '../data/ai_client.dart';
import '../data/ai_config.dart';
import '../data/apk_update.dart';
import '../data/app_update.dart';
import '../data/app_version.dart';
import '../data/preferences.dart';
import '../data/url_opener.dart';
import '../l10n/app_locale.dart';
import '../l10n/docs_en.dart';
import '../l10n/docs_i18n.dart';
import '../data/license.dart';
import '../data/platform_caps.dart';
import '../data/reminder_service.dart';
import '../data/theme_preference.dart';
import '../model/task.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_settings.dart';
import 'text_page.dart';
import 'theme.dart';
import 'toast_overlay.dart';
import 'permission_screen.dart';
import 'privacy_screen.dart';
import 'terms_screen.dart';
import 'round_back_button.dart';
import 'settings_metrics.dart';

/// 购买二维码。`assets/images/` 已经在 pubspec 里整目录注册。
const String _buyLicenseAsset = 'assets/images/buy-license.jpg';

/// 独立的设置页，从首页右上角的设置入口进入。
///
/// 页面由六张圆角卡片组成：除「我的数据」只做跳转外，其余卡片都可以展开，
/// 并且同一时间只展开一张（手风琴）。页面自身只保存展示状态，真实的数据
/// 读写都通过构造参数里的回调交给外层。
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.onOpenData,
    this.onOpenTrash,
    this.onOpenRecent,
    required this.taskCount,
    required this.openCount,
    required this.overdueCount,
    required this.notificationsAllowed,
    required this.exactAlarmAllowed,
    this.onTestReminder,
    this.onTestNormal,
    this.onTestStrong,
    this.onRequestNotifications,
    this.onOpenExactAlarm,
    this.onShowTestNotification,
    this.onOpenNotificationSettings,
    this.onSave,
    this.onSync,
    this.onReplayGuide,
    this.onThemeChanged,
    this.onLanguageChanged,
    this.onExport,
    this.onImport,
    this.onClearTasks,
    this.lastSyncLabel,
    this.syncCooldownLabel,
    this.lastCheckLabel,
    this.onOpenPermissions,
    this.initialThemeLabel,
    this.initialLanguage,
    this.initialSettings = const SyncSettings(),
    this.syncHasVault = false,
    this.syncUnlocked = false,
    this.lists = const [],
    this.onAddList,
    this.onRenameList,
    this.onDeleteList,
    this.onLocaleChange,
    this.upcomingTasks = const [],
    this.onRegenerateSyncKey,
    this.onSetPassphrase,
    this.onCreateVault,
    this.onProbeVault,
    this.onCheckUpdate,
    this.onOpenUrl,
    this.apkBridge,
    this.apkDownloader,
  });

  /// 网盘上还没有 vault 时，用这台设备创建第一份，返回 12 词恢复码。
  ///
  /// 参数是**表单里现在这一份**设置，不是已保存的那一份：用户很可能刚打完
  /// 地址和密码就点了创建，还没点「保存」。
  ///
  /// 以前手机只能「加入」别人建好的 vault：网盘空着时，填什么都失败。现在
  /// 任何一台设备都能当第一台，由用户自己选。
  final Future<List<String>> Function(SyncSettings settings, String passphrase)?
      onCreateVault;

  /// 探测网盘上有没有 vault.bin（填完地址/账号/密码后调一次）。
  ///
  /// 返回 true 表示已经有数据——界面该显示「填那台的 12 词」；false 表示空网盘，
  /// 显示「创建第一份」。
  final Future<bool> Function(SyncSettings settings)? onProbeVault;

  /// 「关于 → 检查更新」：默认走 Gitee 的 release 接口。
  ///
  /// 只为测试注入：[checkForUpdate] 自己会吞掉网络/超时/解析异常，界面
  /// 最坏只看到一句「检查失败，请稍后重试」。
  final Future<UpdateCheckResult> Function()? onCheckUpdate;

  /// 「打开下载页」：默认用系统浏览器打开。测试里注入假实现，不真的拉起浏览器。
  final Future<bool> Function(String url)? onOpenUrl;

  /// 原生桥：落盘路径 + 拉起安装器。null 时用 [ApkBridge]。
  final ApkBridge? apkBridge;

  /// APK 下载器。null 时用 [ApkDownloader]；测试注入假实现，不真的发网络请求。
  final ApkDownloader? apkDownloader;

  /// 生成一份新的 12 词同步密钥，返回那 12 个词。
  ///
  /// 手机自己也能生成：恢复码只在创建时显示过一次，之后谁也取不回来。换手机、
  /// 或者手上这把钥匙打不开网盘上的文件时，这是唯一的出路。
  final Future<List<String>> Function()? onRegenerateSyncKey;

  /// 给这份数据设一个主口令（已经有就替换）。主密钥不变。
  final Future<void> Function(String passphrase)? onSetPassphrase;

  /// 点击「我的数据」卡片时调用，用于跳转到统计页。
  final VoidCallback onOpenData;

  /// 打开「最近删除」。null 时不显示这一行。
  final VoidCallback? onOpenTrash;

  /// 打开「近期完成」。null 时不显示这一行。
  final VoidCallback? onOpenRecent;

  /// 「我的数据」卡片里展示的三项统计。
  final int taskCount;
  final int openCount;
  final int overdueCount;

  /// 系统通知权限与精确闹钟权限的当前状态。
  final bool notificationsAllowed;
  final bool exactAlarmAllowed;

  /// 立即发一条普通通知 / 强提醒，用来分别验证两种效果。
  final Future<String?> Function()? onTestNormal;
  final Future<String?> Function()? onTestStrong;

  /// 排一条 60 秒后的测试提醒；为 null 时按钮只给出触感反馈。
  final Future<void> Function()? onTestReminder;

  /// 「保存」按钮：把表单里的设置交给外层持久化。
  final Future<void> Function(SyncSettings)? onSave;

  /// 「立即同步」：外层用给出的设置跑一轮同步并回报结果。
  final Future<void> Function(SyncSettings)? onSync;

  /// 「关于 → 重新观看引导」：外层收掉设置页，回到首页重新播一遍新手引导。
  ///
  /// 为 null 时这一行不出现（测试里直接 new 设置页时不用再管它）。
  final VoidCallback? onReplayGuide;

  /// 申请通知权限，返回申请后的状态。
  final Future<bool> Function()? onRequestNotifications;

  /// 跳到系统的精确闹钟授权页，返回回来之后的状态。
  final Future<bool> Function()? onOpenExactAlarm;

  /// 立刻发一条通知，用来当场验证通知通道；返回是否发送成功。
  /// 立刻发一条通知。返回 null 表示成功，否则是给用户看的原因。
  final Future<String?> Function()? onShowTestNotification;

  /// 打开本应用在系统里的通知设置页，那里能逐个开关通知分类。
  final VoidCallback? onOpenNotificationSettings;

  /// 主题切换回调，参数是「浅色」「深色」「跟随系统」之一。
  final ValueChanged<String>? onThemeChanged;

  /// 语言切换回调，参数是「简体中文」「English」之一。
  final ValueChanged<String>? onLanguageChanged;

  /// 导出全部任务为 JSON 文本，由外层决定写到哪里。
  final Future<String> Function()? onExport;

  /// 导入 JSON 文本，返回写入（或合并）的任务条数。
  final Future<int> Function(String json)? onImport;

  /// 清空本机上的全部任务。危险操作，只有用户明确确认了才调用。
  final Future<void> Function()? onClearTasks;

  /// 上一轮同步的结果，直接显示在同步卡片底部。
  final String? lastSyncLabel;

  /// 撞上限流时的冷却提示（「限流中，约 X 分钟后再试」）。
  ///
  /// 不在冷却中为 null。放在「上次同步」下面一行：用户是来问「为什么同步
  /// 不动」的，这里要回答「还要等多久」，而不是把 503 原文糊在脸上。
  final String? syncCooldownLabel;

  /// 「及时同步」开关删掉之后，检查节奏不再可配置：前台后台都每 8 分钟一个
  /// `GET manifest.bin`。这里显示的是**上一次真的检查过没有**（诊断信息），
  /// 让用户和我们都能判断它到底跑没跑。
  final String? lastCheckLabel;

  /// 打开「权限」页。为 null 时这一行不出现（测试里直接 new 设置页时不用管）。
  final VoidCallback? onOpenPermissions;

  /// 打开页面时主题/语言卡片应该显示的当前值。
  ///
  /// 之前这两个分段控件固定从「浅色」「简体中文」起步，于是应用已经是深色时
  /// 设置页仍显示浅色被选中。由外层把真实状态传进来。
  final String? initialThemeLabel;
  final String? initialLanguage;

  /// 已保存的网盘设置，用于回填表单。
  final SyncSettings initialSettings;

  /// 网盘上确认存在 vault.bin 吗（[SyncController.hasVault]）。
  final bool syncHasVault;

  /// 当前这把钥匙已经解锁了吗（[SyncController.isUnlocked]）。
  final bool syncUnlocked;

  /// 当前清单（不含界面上的「全部」）。
  final List<String> lists;

  /// 清单的增删改。返回 false 表示名字重复或为空。
  final Future<bool> Function(String name)? onAddList;
  final Future<void> Function(String from, String to)? onRenameList;
  final Future<void> Function(String name)? onDeleteList;

  /// Change the app locale (Chinese / English).
  final Future Function(Locale locale)? onLocaleChange;

  /// 还没到点、排好等着响的提醒从这份任务里算出来。
  ///
  /// 通知插件只回 id 和标题、没有触发时间，所以「几点响」只能自己按任务算。
  final List<TaskItem> upcomingTasks;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// 发现新版本后用户选了什么。
enum _UpdateChoice { installNow, openPage }

class _SettingsScreenState extends State<SettingsScreen> {
  static const _licenseCard = 'license';
  static const _syncCard = 'sync';
  static const _aiCard = 'ai';
  static const _themeCard = 'theme';
  static const _languageCard = 'language';
  static const _notificationsCard = 'notifications';
  static const _appearanceCard = 'appearance';
  static const _backupCard = 'backup';
  // 已并入「关于」，保留常量名方便以后拆回来；当前未使用。
  // ignore: unused_field
  static const _securityCard = 'security';
  // 已并入「关于」，保留常量名方便以后拆回来；当前未使用。
  // ignore: unused_field
  static const _deviceCard = 'device';
  // 已并入「关于」，保留常量名方便以后拆回来；当前未使用。
  // ignore: unused_field
  static const _dangerCard = 'danger';
  static const _aboutCard = 'about';

  // 项目里没有 lib/data/background_guide.dart，按要求把 5 条引导文案内联；
  // 以后有了共享数据源，把这里换成 BackgroundGuide.steps 即可。

  final DateTime _today = DateTime.now();

  final TextEditingController _server = TextEditingController();
  final TextEditingController _account = TextEditingController();
  final TextEditingController _password = TextEditingController();

  /// 远端目录。留空表示「URL 本身就是同步根目录」，与桌面端的约定一致。
  final TextEditingController _directory = TextEditingController();

  /// 同步密钥：另一台设备上的 12 个单词，或当初设的主口令。
  /// 默认打码显示，右侧的眼睛才展开；复制按钮复制完整明文。
  final TextEditingController _recovery = TextEditingController();
  bool _showRecovery = false;

  /// 网盘上到底有没有 vault.bin。
  ///
  /// null = 还没探测过（或必填项没填全）：这时保持原来的样子，不吓人也不误导。
  /// false = 空网盘，显示「创建第一份 / 已经有别的设备」两块。
  /// true = 已经有一份，显示「填 12 词连接」。
  bool? _vaultOnDrive;

  /// 探测进行中（界面上给一句「正在检查网盘…」）。
  bool _probingVault = false;

  /// 上一次探测过的服务器参数指纹，避免每敲一个字都发一轮请求。
  String _probedKey = '';

  /// 输入停下来再探测：地址/账号/密码是一个一个字敲进来的。
  Timer? _probeDebounce;

  /// 「创建同步密钥」正在跑（Argon2id 两轮，不是瞬间的事）。
  bool _creatingVault = false;

  /// 「检查更新」正在请求 Gitee：期间再点不重复发请求。
  bool _checkingUpdate = false;

  /// 应用内下载 / 安装正在进行：期间再次触发「立即更新」直接忽略。
  bool _updatingInApp = false;

  /// 这一页里刚把第一份 vault 建出来。
  ///
  /// [SettingsScreen.syncHasVault] / [SettingsScreen.syncUnlocked] 是打开设置页那
  /// 一刻的快照；同一个页面里刚建完 vault 时，「关于 → 安全」要说的是「已经有
  /// 数据、可以重新生成」，而不是「网盘上还没有同步数据」。
  bool _createdHere = false;

  /// 对话框里的口令输入框。
  ///
  /// 做成页面状态而不是 showDialog 里的局部变量：对话框**退出动画**还会重建
  /// 一次输入框，弹窗一关就 dispose 会撞上「用了已经销毁的 TextEditingController」。
  final TextEditingController _newPassphrase = TextEditingController();
  final TextEditingController _newPassphraseAgain = TextEditingController();
  final TextEditingController _masterPassphrase = TextEditingController();
  final TextEditingController _masterPassphraseAgain = TextEditingController();

  /// 当前展开的卡片，null 表示全部收起。
  String? _expanded;

  /// 「关于」里当前展开的子模块（device / security / danger）。
  String _aboutSection = '';

  /// 有新版本时为 true：「关于」那一行的箭头左边会亮一个小红点。
  bool _hasNewVersion = false;

  String _theme = tr('浅色');
  double _radius = AppPrefs.radius;
  double _floatingBarRadius = AppPrefs.floatingBarRadius;

  String _language = tr('简体中文');

  /// 外观这几项：动画效果、每周起始日与信息密度。
  late bool _motionEnabled = AppPrefs.motionEnabled;
  late bool _weekStartsOnMonday = AppPrefs.weekStartsOnMonday;
  late bool _compact = AppPrefs.compact;
  late bool _floatingTabBar = AppPrefs.floatingTabBar;
  late bool _hapticsEnabled = AppPrefs.hapticsEnabled;

  /// 设备名：同步时写进文档，用来分辨是哪台设备改的。
  final TextEditingController _deviceName = TextEditingController();

  // —— AI 智能录入 ——

  /// 「加号」走哪条路。
  late AddMode _addMode = AppPrefs.addMode;

  /// AI 接口地址、密钥、模型。
  ///
  /// 密钥只存在本机，不进网盘同步——同步只搬外观那几个数字。
  final TextEditingController _aiBaseUrl = TextEditingController();
  final TextEditingController _aiApiKey = TextEditingController();
  final TextEditingController _aiModel = TextEditingController();
  final TextEditingController _aiVisionModel = TextEditingController();
  final TextEditingController _aiTranscribeModel = TextEditingController();

  /// 密钥默认打码，右侧的眼睛才展开。
  bool _showAiKey = false;

  /// 「测试连接」正在跑。
  bool _aiTesting = false;

  /// 测试结果或保存回执。
  String? _aiLabel;

  /// AI 智能录入的总开关。
  bool _aiEnabled = false;

  /// 「及时同步」开关已经删掉：检查永远开着，节奏固定 8 分钟。
  ///
  /// 权限状态是本页自己的可变状态：从系统设置里回来之后要就地刷新，
  /// 只读 widget 的入参会让用户看到过期的「未允许」。
  ///
  /// 「通知」卡片里**只**保留这一项权限状态：其余权限（精确闹钟、全屏通知、
  /// 悬浮窗、电池优化、完全后台行为、后台锁定、无障碍、自启动）全部集中到
  /// 「设置 → 权限」页，一页看全，不再散落在两个地方。
  late bool _notificationsAllowed = widget.notificationsAllowed;

  /// 保存后的回执，用来在按钮下方显示一行小字。
  String? _savedLabel;

  @override
  void initState() {
    super.initState();
    _theme = widget.initialThemeLabel ?? _theme;
    _language = widget.initialLanguage ?? _language;
    // 回填已保存的设置，否则每次进来都要重打一遍网盘地址。
    final saved = widget.initialSettings;
    _server.text = saved.url;
    _account.text = saved.username;
    _password.text = saved.password;
    _directory.text = saved.root;
    _recovery.text = saved.credential;
    // 设备名从同步设置里来。
    _deviceName.text = saved.deviceName;
    // AI 接口：回填上一次填的，不然每次进来都要重打一遍密钥。
    final ai = AiConfig.current;
    _aiEnabled = ai.enabled;
    _aiBaseUrl.text = ai.baseUrl;
    _aiApiKey.text = ai.apiKey;
    _aiModel.text = ai.model;
    _aiVisionModel.text = ai.visionModel;
    _aiTranscribeModel.text = ai.transcribeModel;
    // 必填项一填完就主动问一次网盘：界面要据此决定是「创建第一份」还是
    // 「填另一台的 12 词」。只在用户真的动过这几个框之后才问，见下面三个监听。
    for (final field in [_server, _account, _password, _directory]) {
      field.addListener(_scheduleProbe);
    }
    // 打开时如果设置已经填全，先探一次（不重复发：缓存按参数指纹去重）。
    _scheduleProbe();
    // 在设置页里激活成功之后，「同步」和「外观」两张卡片要立刻出现 /
    // 恢复可编辑；退出激活则立刻收起。不监听就只能关掉页面再进。
    LicenseStore.instance.addListener(_onLicenseChanged);
    // 打开设置页就顺手看一眼有没有新版本：有的话「关于」那行亮一个小红点。
    // 只查这一次，不轮询、不弹窗。
    //
    // iOS 上不查：那边没有「应用内更新」这条路径，查到了也装不了，
    // 只会让用户点进一个空的更新页。
    if (PlatformCaps.supportsInAppUpdate) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _detectUpdate());
    }
  }

  /// 进设置页时查一次有没有新版本。
  ///
  /// 查到就在「关于」那行的箭头左边点一个小红点，不弹窗、不打断用户——
  /// 要不要更版本由用户自己点进去决定。查失败（没网、超时、接口挂了）
  /// 就当没有这个版本，不弹任何提示。
  Future<void> _detectUpdate() async {
    UpdateCheckResult result;
    try {
      result = await (widget.onCheckUpdate ?? checkForUpdate)();
    } on Object catch (error) {
      debugPrint('update detect failed: $error');
      return;
    }
    if (!mounted) return;
    if (result.status != UpdateStatus.updateAvailable) return;
    setState(() => _hasNewVersion = true);
  }

  void _onLicenseChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    LicenseStore.instance.removeListener(_onLicenseChanged);
    _probeDebounce?.cancel();
    for (final field in [_server, _account, _password, _directory]) {
      field.removeListener(_scheduleProbe);
    }
    _server.dispose();
    _account.dispose();
    _password.dispose();
    _directory.dispose();
    _recovery.dispose();
    _newPassphrase.dispose();
    _newPassphraseAgain.dispose();
    _aiBaseUrl.dispose();
    _aiApiKey.dispose();
    _aiModel.dispose();
    _aiVisionModel.dispose();
    _aiTranscribeModel.dispose();
    _masterPassphrase.dispose();
    _masterPassphraseAgain.dispose();
    super.dispose();
  }

  /// 表单当前内容。口令两边都要一致，所以这里统一 trim。
  SyncSettings _collect() => SyncSettings(
        url: _server.text.trim(),
        username: _account.text.trim(),
        password: _password.text,
        root: _directory.text.trim(),
        credential: _recovery.text.trim(),
        deviceName: _deviceName.text.trim(),
      );

  String get _dateLabel {
    // 用系统的本地化格式：英文下就是 "Tuesday, October 27, 2026"，
    // 不再拼「年月日 周一」这种只在中文里成立的写法。
    return MaterialLocalizations.of(context).formatFullDate(_today);
  }

  void _toggleCard(String card) {
    Haptics.select();
    setState(() => _expanded = _expanded == card ? null : card);
    // 展开通知卡片时补登记一次分类：系统里没有登记过的分类，
    // 通知设置页只会显示「此应用未发布任何通知」。
    if (card == _notificationsCard && _expanded == _notificationsCard) {
      ReminderService.ensureChannels();
    }
    // 展开同步卡片时立刻探一次：用户多半就是来问「为什么同步不动」的。
    if (card == _syncCard && _expanded == _syncCard) {
      _scheduleProbe(immediate: true);
    }
  }

  void _openData() {
    Haptics.select();
    widget.onOpenData();
  }

  /// 打开「设置 → 权限」。
  ///
  /// 这一行以前只调 `widget.onOpenPermissions?.call()`：回调为 null 时整行
  /// 就是一个**点了没反应的死行**，路由完全依赖外层接线。现在页面自己就能
  /// 把 [PermissionScreen] 推出来，外层回调只作为额外钩子（进入后要做别的事
  /// 时用）；两层都兜住，点了一定有反应。
  Future<void> _openPermissions() async {
    Haptics.select();
    final extra = widget.onOpenPermissions;
    if (extra != null) {
      // 外层（HomeShell）负责 push，并在返回后刷新权限状态 / 看一次剪贴板。
      extra();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const PermissionScreen()),
    );
    if (mounted) setState(() {});
  }

  void _sync() {
    widget.onSync?.call(_collect());
  }

  /// 「已经有别的设备在用了」：填了 12 词/主口令就保存并连上去。
  ///
  /// 和下面的「立即同步」是同一件事，只是在这个位置叫「连接」更说得通。
  void _connect() {
    widget.onSync?.call(_collect());
  }

  /// 输入停下来 700ms 后再去探测，免得每敲一个字符就发四个 GET。
  void _scheduleProbe({bool immediate = false}) {
    if (widget.onProbeVault == null) return;
    _probeDebounce?.cancel();
    if (immediate) {
      unawaited(_probeVault(force: true));
      return;
    }
    _probeDebounce = Timer(const Duration(milliseconds: 700), () {
      unawaited(_probeVault());
    });
  }

  /// 问一次网盘：上面有没有 vault.bin。
  ///
  /// 必填项没填全就把判断清掉（回到「不知道」的显示），不发请求。同样的服务器
  /// 参数只问一次，除非 [force]（手动展开卡片、或刚创建完）。
  Future<void> _probeVault({bool force = false}) async {
    final probe = widget.onProbeVault;
    if (probe == null) return;
    final settings = _collect();
    if (!settings.isComplete) {
      if (mounted) setState(() => _vaultOnDrive = null);
      return;
    }
    final key =
        '${settings.url}|${settings.root}|${settings.username}|${settings.password}';
    if (!force && key == _probedKey && _vaultOnDrive != null) return;
    if (mounted) setState(() => _probingVault = true);
    try {
      final exists = await probe(settings);
      if (!mounted) return;
      setState(() {
        _vaultOnDrive = exists;
        _probedKey = key;
        _probingVault = false;
      });
    } on Object catch (error) {
      // 探测失败不回滚成「空网盘」：那会让用户看到「创建第一份」，然后在创建
      // 那一步再吃一次同样的错误。留在未知状态，让他先点同步看真实原因。
      debugPrint('vault probe failed: $error');
      if (!mounted) return;
      setState(() {
        _vaultOnDrive = null;
        _probingVault = false;
      });
    }
  }

  /// 复制同步密钥的**完整明文**（不是屏幕上那串圆点）。
  Future<void> _copyRecovery() async {
    final text = _recovery.text.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showToast(context, tr('已复制'));
  }

  Future<void> _save() async {
    Haptics.select();
    final save = widget.onSave;
    if (save == null) return;
    await save(_collect());
    if (!mounted) return;
    setState(() => _savedLabel = tr('已保存'));
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部（应用级）改了模式：把卡片上的选中项也跟上，否则看起来像没点动。
    final next = widget.initialThemeLabel;
    if (next != null && next != oldWidget.initialThemeLabel && next != _theme) {
      setState(() => _theme = next);
    }
  }

  /// 把翻译后的主题标签翻回中文原值（`_theme` 一直存中文）。
  String _rawThemeLabel(String label) {
    for (final raw in ['浅色', '深色', '跟随系统']) {
      // l10n-key
      if (tr(raw) == label) return raw;
    }
    return label;
  }

  void _selectTheme(String value) {
    if (value == _theme && themeModeFromLabel(value) == appThemeMode.value) {
      // 同一档再点一次也写一次盘，防止上一次写盘丢了。
      _persistTheme(value);
      return;
    }
    setState(() => _theme = value);
    // 直接改全局状态：不经过任何回调链，点了立刻生效。
    appThemeMode.value = themeModeFromLabel(value);
    _persistTheme(value);
    widget.onThemeChanged?.call(value);
  }

  /// 主题写进本地。
  ///
  /// 唯一口径：[ThemePreference.save] 双写 shared_preferences 与数据库，
  /// 锁屏那个独立引擎（读不到数据库）才能拿到用户刚选的那一档。
  Future<void> _persistTheme(String label) async {
    await ThemePreference.save(themeModeFromLabel(label));
  }

  /// 导出：把 JSON 显示在一个可选中的弹窗里，顺手复制到剪贴板。
  ///
  /// 没有引入文件选择器/分享插件，所以走剪贴板这条路——它不需要新依赖，而且
  /// 用户可以直接粘到任何地方保存。
  Future<void> _export() async {
    final export = widget.onExport;
    if (export == null) return;
    Haptics.select();
    final json = await export();
    if (!mounted) return;
    await Clipboard.setData(ClipboardData(text: json));
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('已复制到剪贴板')),
        content: SizedBox(
          height: 260,
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              json,
              style: const TextStyle(fontSize: 11, height: 1.4),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('关闭'))),
        ],
      ),
    );
  }

  /// 导入：粘贴 JSON，解析后合并进本地库。
  Future<void> _import() async {
    final import = widget.onImport;
    if (import == null) return;
    Haptics.select();
    final controller = TextEditingController();
    final json = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('粘贴备份内容')),
        content: TextField(
          controller: controller,
          maxLines: 8,
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            hintText: tr('把导出的 JSON 粘贴到这里'),
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('取消'))),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(tr('导入')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (json == null || json.trim().isEmpty || !mounted) return;
    try {
      final count = await import(json);
      if (!mounted) return;
      showToast(context, tr('已导入 {count} 条任务', args: {'count': '$count'}));
    } on FormatException catch (error) {
      if (!mounted) return;
      showToast(context, tr('导入失败：{msg}', args: {'msg': '${error.message}'}));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Colours are read from AppColors, which is not an InheritedWidget, so nothing
    // would otherwise mark this screen dirty when the mode changes. Reading the
    // theme here creates that dependency: a light/dark switch rebuilds the screen
    // and every card on it picks up the new palette.
    Theme.of(context);
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        top: false,
        bottom: false,
        // 设置页是纯文字卡片：平板上一行拉到 1200dp 很难读，收在 760dp 里居中。
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                  20, topInset(context) + 6, 20, bottomInset(context) + 28),
              children: [
                _buildHeader(),
                const SizedBox(height: 22),
                _buildDataCard(),
                // 试用到期且曾经配置过同步：同步卡片整张不出现，但必须说清楚本机
                // 数据没有被删——用户看到「同步没了」第一反应是「我的任务呢」。
                if (!syncUiVisible && widget.initialSettings.isComplete)
                  Container(
                    margin:
                        const EdgeInsets.only(bottom: SettingsMetrics.cardGap),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: AppColors.settingsSurface,
                      borderRadius: AppRadius.card,
                    ),
                    child: Text(
                      tr('本机数据仍在，激活后自动恢复同步。'),
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: AppColors.settingsInkSecondary,
                      ),
                    ),
                  ),
                // —— 分组 ——
                //
                // 以前每一行都是一张独立卡片：十四张卡片叠在一起，间距靠每个
                // 组件自己写 5/8/10/12，看起来忽大忽小。现在按语义分块，
                // 块内共用一张卡片、行间用 1px 分隔线；块与块之间只留统一的
                // [SettingsMetrics.cardGap]（10px），不再写分组标题。
                // 组内每一行的高度/图标/内边距都来自 [SettingsMetrics]。
                if (syncUiVisible) ...[
                  SettingsGroup(
                    children: [
                      SettingsRow(
                        title: tr('settings.sync'),
                        icon: AppIcons.cloudSync,
                        expandable: true,
                        expanded: _expanded == _syncCard,
                        onTap: () => _toggleCard(_syncCard),
                        showDivider: false,
                        child: _buildSyncBody(),
                      ),
                    ],
                  ),
                ],
                SettingsGroup(
                  children: [
                    SettingsRow(
                      title: tr('settings.theme'),
                      icon: AppIcons.moon,
                      summary: tr(_theme),
                      expandable: true,
                      expanded: _expanded == _themeCard,
                      onTap: () => _toggleCard(_themeCard),
                      showDivider: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 状态里存中文原值，显示与回传都经过翻译；否则英文下
                          // 选中项对不上，点了还会被当成默认值（看起来就是「切不动」）。
                          _SegmentedControl(
                            options: [tr('浅色'), tr('深色'), tr('跟随系统')],
                            value: tr(_theme),
                            onChanged: (label) =>
                                _selectTheme(_rawThemeLabel(label)),
                          ),
                        ],
                      ),
                    ),
                    // 语言：选项已经超过三个，用「点一行 → 弹出列表」而不是分段控件。
                    SettingsRow(
                      title: tr('settings.language'),
                      icon: AppIcons.globe,
                      summary: localeLabel(appLocale.value),
                      expandable: true,
                      expanded: _expanded == _languageCard,
                      onTap: () => _toggleCard(_languageCard),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final option in const [
                            AppLocale.zhHans,
                            AppLocale.zhHant,
                            AppLocale.ja,
                            AppLocale.es,
                            AppLocale.fr,
                            AppLocale.de,
                            AppLocale.en,
                            AppLocale.system,
                          ])
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () async {
                                Haptics.select();
                                await setLocale(option);
                                // 通知通道名也跟着语言走。
                                await ReminderService.refreshChannels();
                                if (!mounted) return;
                                setState(() {});
                                widget.onLocaleChange?.call(
                                  resolveLocale(option) == AppLocale.en ||
                                          resolveLocale(option) ==
                                              AppLocale.es ||
                                          resolveLocale(option) ==
                                              AppLocale.fr ||
                                          resolveLocale(option) ==
                                              AppLocale.de ||
                                          resolveLocale(option) == AppLocale.ja
                                      ? const Locale('en')
                                      : resolveLocale(option) ==
                                              AppLocale.zhHant
                                          ? const Locale('zh', 'TW')
                                          : const Locale('zh', 'CN'),
                                );
                              },
                              child: SizedBox(
                                height: SettingsMetrics.rowHeight,
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        localeLabel(option),
                                        style: TextStyle(
                                            fontSize: 15,
                                            color: AppColors.ink),
                                      ),
                                    ),
                                    if (option == appLocale.value)
                                      Icon(Icons.check_rounded,
                                          size: SettingsMetrics.trailingIconSize,
                                          color: AppColors.ink),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (appearanceAllowed)
                      SettingsRow(
                        title: tr('settings.appearance'),
                        icon: AppIcons.palette,
                        expandable: true,
                        expanded: _expanded == _appearanceCard,
                        onTap: () => _toggleCard(_appearanceCard),
                        child: _buildAppearanceBody(),
                      ),
                  ],
                ),
                // 「AI 智能录入」自己一张卡片：它有自己的接口地址、密钥和模型，
                // 塞在「通知」那张卡里会被一堆开关淹没。跟「同步」一样独立一张，
                // 想改的时候点开就行，不改的时候不占地方。
                SettingsGroup(
                  children: [
                    SettingsRow(
                      title: tr('AI 智能录入'),
                      icon: AppIcons.hexagon,
                      summary: _addMode == AddMode.ai
                          ? tr('已开启')
                          : tr('未开启'),
                      expandable: true,
                      expanded: _expanded == _aiCard,
                      onTap: () => _toggleCard(_aiCard),
                      showDivider: false,
                      child: _buildAiBody(),
                    ),
                  ],
                ),
                SettingsGroup(
                  children: [
                    SettingsRow(
                      title: tr('settings.notifications'),
                      icon: AppIcons.bell,
                      expandable: true,
                      expanded: _expanded == _notificationsCard,
                      onTap: () => _toggleCard(_notificationsCard),
                      showDivider: false,
                      child: _buildNotificationsBody(),
                    ),
                    // 「权限」入口：它自己就能把权限页推出来（见 _openPermissions），
                    // 不再依赖外面那个可为 null 的回调——以前回调没接上时，
                    // 这一行就是点了完全没反应。
                    //
                    // iOS 上没有「逐项权限」这回事：系统要用的时候自己弹窗询问，
                    // 九项 Android 权限一项都不成立，画出来只会让人以为坏了。
                    if (PlatformCaps.supportsPermissionsPage)
                      SettingsRow(
                        title: tr('权限'),
                        icon: AppIcons.shieldCheck,
                        summary: tr('通知、闹钟、后台等'),
                        onTap: _openPermissions,
                      ),
                  ],
                ),
                SettingsGroup(
                  children: [
                    SettingsRow(
                      title: tr('settings.backup'),
                      icon: AppIcons.archiveBox,
                      expandable: true,
                      expanded: _expanded == _backupCard,
                      onTap: () => _toggleCard(_backupCard),
                      showDivider: false,
                      child: _buildBackupBody(),
                    ),
                    SettingsRow(
                      title: tr('许可证'),
                      icon: AppIcons.shieldCheck,
                      summary: _licenseSummary(),
                      expandable: true,
                      expanded: _expanded == _licenseCard,
                      onTap: () => _toggleCard(_licenseCard),
                      child: _buildLicenseBody(),
                    ),
                  ],
                ),
                SettingsGroup(
                  children: [
                    SettingsRow(
                      title: tr('settings.about'),
                      icon: AppIcons.info,
                      expandable: true,
                      expanded: _expanded == _aboutCard,
                      onTap: () => _toggleCard(_aboutCard),
                      showDivider: false,
                      // 有新版本时，箭头左边亮一个小红点：不用点进去找，
                      // 打开设置就知道「有新版了」。
                      trailingBadge: _hasNewVersion ? const _NewVersionDot() : null,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildAboutBody(),
                          // 新手引导重看入口：看一遍就关掉之后再想找，只能从这里进。
                          // 和上面的「检查更新 / 使用手册 / 隐私说明」同一套行：
                          // 图标 22、行高 56、右侧箭头 16，只是点下去是重播而不是翻页。
                          if (widget.onReplayGuide != null)
                            _AboutLink(
                              title: tr('重新观看引导'),
                              icon: AppIcons.repeat,
                              onTap: widget.onReplayGuide!,
                            ),
                          // 每个子模块先折叠成一行，点开才展开：设置页第一屏应该能扫完，
                          // 细节按需展开。
                          const SizedBox(height: 12),
                          _AboutFold(
                            title: tr('设备名称'),
                            icon: AppIcons.phone,
                            expanded: _aboutSection == 'device',
                            onTap: () => setState(() => _aboutSection =
                                _aboutSection == 'device' ? '' : 'device'),
                            child: _buildDeviceBody(),
                          ),
                          _AboutFold(
                            title: tr('安全'),
                            icon: AppIcons.shieldCheck,
                            expanded: _aboutSection == 'security',
                            onTap: () => setState(() => _aboutSection =
                                _aboutSection == 'security' ? '' : 'security'),
                            child: _buildSecurityBody(),
                          ),
                          // 支持作者：和「危险操作」同级，默认收起。
                          _AboutFold(
                            title: tr('支持作者'),
                            icon: AppIcons.support,
                            expanded: _aboutSection == 'support',
                            onTap: () => setState(
                              () => _aboutSection =
                                  _aboutSection == 'support' ? '' : 'support',
                            ),
                            child: const _SupportBody(),
                          ),
                          // 危险操作单独放在整页最后、视觉上弱化：它不是日常动作，
                          // 不该和「设备名称」长成一个样子混在中间。
                          _AboutFold(
                            title: tr('危险操作'),
                            icon: AppIcons.warning,
                            danger: true,
                            expanded: _aboutSection == 'danger',
                            onTap: () => setState(() => _aboutSection =
                                _aboutSection == 'danger' ? '' : 'danger'),
                            child: _buildDangerBody(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 和「我的数据」页同一颗圆底返回键：无描边、无阴影。
        const RoundBackButton(key: ValueKey('settings_back')),
        const SizedBox(height: AppGap.gapLg),
        Text(
          tr('设置'),
          style: AppText.pageTitle.copyWith(color: AppColors.settingsInk),
        ),
        const SizedBox(height: AppGap.gapXs),
        Text(
          _dateLabel,
          style: AppText.pageSubtitle.copyWith(color: AppColors.settingsInk),
        ),
      ],
    );
  }

  Widget _buildDataCard() {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openData,
        child: Container(
          margin: const EdgeInsets.only(bottom: SettingsMetrics.cardGap),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.settingsSurface,
            borderRadius: AppRadius.card,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 标题行和其他设置行同一套尺寸：56 高、图标 22、间距 12、箭头 16。
              SizedBox(
                height: SettingsMetrics.rowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: SettingsMetrics.rowPadding),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: SettingsMetrics.iconSize,
                        height: SettingsMetrics.iconSize,
                        child: AppIcon(AppIcons.chart,
                            size: SettingsMetrics.iconSize, color: AppColors.ink),
                      ),
                      const SizedBox(width: SettingsMetrics.iconGap),
                      Expanded(
                          child: Text(
                        tr('我的数据'),
                        style: AppText.cardTitle
                            .copyWith(color: AppColors.settingsInk),
                      )),
                      SizedBox(
                        width: SettingsMetrics.trailingIconSize,
                        height: SettingsMetrics.trailingIconSize,
                        child: Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: SettingsMetrics.trailingIconSize,
                          color: AppColors.inkTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: SettingsMetrics.rowPadding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Divider(height: 1, thickness: 1, color: AppColors.divider),
                    _StatRow(label: tr('任务总数'), value: widget.taskCount),
                    Divider(height: 1, thickness: 1, color: AppColors.divider),
                    _StatRow(label: tr('待完成'), value: widget.openCount),
                    Divider(height: 1, thickness: 1, color: AppColors.divider),
                    _StatRow(label: tr('逾期数量'), value: widget.overdueCount),
                    if (widget.onOpenRecent != null) ...[
                      Divider(
                          height: 1, thickness: 1, color: AppColors.divider),
                      _dataLinkRow(
                        icon: AppIcons.archive,
                        label: tr('近期完成'),
                        onTap: () {
                          Haptics.select();
                          widget.onOpenRecent!();
                        },
                      ),
                    ],
                    if (widget.onOpenTrash != null) ...[
                      Divider(
                          height: 1, thickness: 1, color: AppColors.divider),
                      _dataLinkRow(
                        icon: AppIcons.archiveBox,
                        label: tr('最近删除'),
                        value: tr('保留一天'),
                        onTap: () {
                          Haptics.select();
                          widget.onOpenTrash!();
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }

  /// 「我的数据」卡里的一条跳转行（近期完成 / 最近删除）。
  ///
  /// 和数据卡标题行、设置页其它行共用同一套高度与左右留白；它比标题行低
  /// 一级，所以图标用次级墨色。
  Widget _dataLinkRow({
    required String icon,
    required String label,
    String? value,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: SettingsMetrics.rowHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: SettingsMetrics.iconSize,
                height: SettingsMetrics.iconSize,
                child: AppIcon(icon,
                    size: SettingsMetrics.iconSize,
                    color: AppColors.inkSecondary),
              ),
              const SizedBox(width: SettingsMetrics.iconGap),
              Expanded(
                child: Text(label,
                    style: TextStyle(
                        fontSize: 15, color: AppColors.settingsInk)),
              ),
              if (value != null) ...[
                Text(value,
                    style: TextStyle(
                        fontSize: 13,
                        color: AppColors.settingsInkSecondary)),
                const SizedBox(width: 8),
              ],
              SizedBox(
                width: SettingsMetrics.trailingIconSize,
                height: SettingsMetrics.trailingIconSize,
                child: Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: SettingsMetrics.trailingIconSize,
                  color: AppColors.inkTertiary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSyncBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WhiteField(
          controller: _server,
          hint: tr('服务器地址'),
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 6),
        // 责任边界写在这里：网盘是用户自己的服务，境内主机与域名的备案
        // 由用户（主办者）自己办，和应用作者无关。不写清楚，日后出问题
        // 容易扯不清。
        Text(
          tr('网盘由你自己提供：用境内服务器和域名时，ICP 备案等合规义务需自行完成。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.4, color: AppColors.inkTertiary),
        ),
        const SizedBox(height: 10),
        _WhiteField(
          controller: _account,
          hint: tr('账号'),
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 10),
        _WhiteField(
          controller: _password,
          hint: tr('应用密码'),
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          obscureText: true,
        ),
        const SizedBox(height: 10),
        _WhiteField(
          controller: _directory,
          hint: tr('同步目录（留空 = 自动找 remindsync）'),
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.next,
        ),
        if (_vaultOnDrive == false && !_probingVault) ...[
          const SizedBox(height: 10),
          _buildFirstDevicePanel(),
        ] else ...[
          const SizedBox(height: 10),
          _buildRecoveryField(),
        ],
        if (_probingVault) ...[
          const SizedBox(height: 6),
          Text(
            tr('正在检查网盘上有没有同步数据…'),
            style: TextStyle(
                fontSize: 12.5, height: 1.4, color: AppColors.inkTertiary),
          ),
        ],
        const SizedBox(height: 14),
        // 同步这一块只留两个动作：保存 / 立即同步。
        //
        // 「测试连接」和「同步自检」都拿掉了：它们问的是同一件事（网盘通不通），
        // 而「立即同步」本来就会在下面那行回执里说清楚结果——多两个按钮只会让
        // 用户先猜该点哪一个。
        Row(
          children: [
            Expanded(child: _PrimaryButton(label: tr('保存'), onPressed: _save)),
            const SizedBox(width: 10),
            Expanded(
                child: _SecondaryButton(label: tr('立即同步'), onPressed: _sync)),
          ],
        ),
        if (_savedLabel != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _savedLabel!,
              style: TextStyle(fontSize: 12.5, color: AppColors.priorityLow),
            ),
          ),
        const SizedBox(height: 12),
        Text(
          _vaultOnDrive == false
              ? tr('这台设备现在就能当第一台：点「创建同步密钥」；或者填另一台设备的 12 个词再点「连接」。')
              : tr('填另一台设备上的 12 个词或主口令；两台设备填一样的，任务就能互相同步。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.4, color: AppColors.inkTertiary),
        ),
        const SizedBox(height: 6),
        Text(
          tr('上次同步：{when}', args: {'when': widget.lastSyncLabel ?? tr('未同步')}),
          style: TextStyle(
              fontSize: 12.5, height: 1.4, color: AppColors.inkSecondary),
        ),
        if (widget.syncCooldownLabel != null) ...[
          const SizedBox(height: 6),
          Text(
            widget.syncCooldownLabel!,
            style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: AppColors.priorityHigh),
          ),
        ],
        const SizedBox(height: 10),
        Divider(height: 1, thickness: 1, color: AppColors.divider),
        // 检查节奏固定：前台、后台和锁屏时都每 8 分钟看一眼网盘索引，变了才
        // 同步，没变就只发这一个请求。
        //
        // 这里以前是一个「及时同步」开关。删掉它有两个原因：关掉之后应用就
        // 完全没有自动检查（另一台设备改了数据，这台永远不会自己看到），而且
        // 关过的用户升级之后那个 `0` 还留在偏好里，「同步不动」就是这么来的。
        const SizedBox(height: 10),
        Text(
          tr('每 8 分钟自动检查一次网盘索引（前台、后台和锁屏都查，关不掉）'),
          style: TextStyle(
              fontSize: 13,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: AppColors.ink),
        ),
        const SizedBox(height: 4),
        Text(
          tr('索引没变就只发这一个请求；变了才跑一轮完整同步。'),
          style: TextStyle(
              fontSize: 12, height: 1.35, color: AppColors.inkTertiary),
        ),
        const SizedBox(height: 8),
        Text(
          widget.lastCheckLabel ?? tr('上次检查：尚未检查'),
          style: TextStyle(
              fontSize: 12.5, height: 1.4, color: AppColors.inkSecondary),
        ),
      ],
    );
  }

  /// 同步密钥输入框：默认打码，右侧显示/复制。
  ///
  /// 抽出来是因为它有两个位置：有 vault 时独占一行；空网盘时在「已经有别的
  /// 设备」那一块里。两处用的是同一个 controller，内容不会对不上。
  Widget _buildRecoveryField() {
    return _WhiteField(
      controller: _recovery,
      hint: tr('同步密钥（另一台设备上的 12 个词，或你当初设置的主口令）'),
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.done,
      // 默认打码：旁边有人时不该把整串密钥晾在屏幕上。
      obscureText: !_showRecovery,
      trailing: [
        IconButton(
          tooltip: _showRecovery ? tr('隐藏') : tr('显示'),
          onPressed: () => setState(() => _showRecovery = !_showRecovery),
          icon: Icon(
            _showRecovery
                ? Icons.visibility_off_rounded
                : Icons.visibility_rounded,
            size: 20,
            color: AppColors.inkSecondary,
          ),
        ),
        IconButton(
          tooltip: tr('复制'),
          onPressed: _copyRecovery,
          icon:
              Icon(Icons.copy_rounded, size: 20, color: AppColors.inkSecondary),
        ),
      ],
    );
  }

  /// 网盘空着时的两块：这台当第一台 / 已经有别的设备。
  ///
  /// 以前这里只有一个「同步密钥」输入框，空网盘上填什么都会失败（解锁要求
  /// vault 已经存在），用户根本不知道第一步该干什么。
  Widget _buildFirstDevicePanel() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      decoration: BoxDecoration(
        color: AppColors.insetCard,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_upload_outlined,
                  size: 16, color: AppColors.inkSecondary),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  tr('网盘里还没有同步数据'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tr('这台设备可以作为第一台：创建一个同步密钥，之后别的设备用这 12 个词加入。'),
            style: TextStyle(
                fontSize: 12.5, height: 1.5, color: AppColors.inkSecondary),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: _PrimaryButton(
              label: _creatingVault ? tr('正在创建…') : tr('创建同步密钥'),
              onPressed: _createVault,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tr('输入口令（至少 8 位）→ 创建 → 弹出 12 个词'),
            style: TextStyle(
                fontSize: 12, height: 1.45, color: AppColors.inkTertiary),
          ),
          const SizedBox(height: 14),
          Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: 12),
          Text(
            tr('已经有别的设备在用了？'),
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            tr('填那台设备的 12 个词或主口令，再点「连接」。'),
            style: TextStyle(
                fontSize: 12.5, height: 1.5, color: AppColors.inkSecondary),
          ),
          const SizedBox(height: 8),
          _buildRecoveryField(),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: _SecondaryButton(
              label: tr('连接'),
              onPressed: widget.onSync == null ? null : _connect,
            ),
          ),
        ],
      ),
    );
  }

  /// 创建第一份 vault：输入两次口令 → 建 → 弹出 12 词。
  ///
  /// 口令只是「打开 vault 的一把钥匙」：主密钥是随机生成的，所以这个口令
  /// 忘了还有 12 词，12 词丢了还能用口令，两把钥匙同时有效。
  Future<void> _createVault() async {
    final callback = widget.onCreateVault;
    if (callback == null || _creatingVault) return;
    Haptics.select();
    _newPassphrase.clear();
    _newPassphraseAgain.clear();
    // 建在哪儿说清楚：留空目录时是 `remindsync`，写出来用户才知道另一台
    // 设备该去哪个目录找。
    final form = _collect();
    final folder = form.root.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    final place = folder.isEmpty ? 'remindsync' : folder;
    final base = form.url.trim().replaceAll(RegExp(r'/+$'), '');
    final target = base.isEmpty ? place : '$base/$place';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.canvas,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.sheet),
        title: Text(tr('创建同步密钥')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('设一个口令（至少 8 个字符）。它和稍后显示的 12 个词都能打开这份数据。'),
              style: TextStyle(
                  fontSize: 12.5, height: 1.5, color: AppColors.inkSecondary),
            ),
            const SizedBox(height: 6),
            Text(
              tr('会在 {path}/vault.bin 里创建第一份。', args: {'path': target}),
              style: TextStyle(
                  fontSize: 12, height: 1.45, color: AppColors.inkTertiary),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _newPassphrase,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(hintText: tr('口令')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _newPassphraseAgain,
              obscureText: true,
              decoration: InputDecoration(hintText: tr('再输一次')),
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
            child: Text(tr('创建')),
          ),
        ],
      ),
    );
    final value = _newPassphrase.text.trim();
    if (confirmed != true || !mounted) return;
    if (value.length < 8) {
      showToast(context, tr('主口令至少 8 个字符'));
      return;
    }
    if (value != _newPassphraseAgain.text.trim()) {
      // 打错一个字符就会建出一把谁都猜不到的口令；12 词还能救，但没必要让
      // 用户走到那一步。
      showToast(context, tr('两次输入的口令不一致'));
      return;
    }
    setState(() => _creatingVault = true);
    try {
      // 表单里现在这一份：用户可能还没点「保存」。
      final words = await callback(_collect(), value);
      if (!mounted) return;
      // 建完以后这台设备用的就是这 12 个词：输入框里得有，否则用户再点
      // 「立即同步」时表单还是空的。
      _recovery.text = words.join(' ');
      setState(() {
        _vaultOnDrive = true;
        _probedKey = '';
        _createdHere = true;
      });
      await _showWords(
        words,
        title: tr('同步密钥已创建'),
        note: tr('已上传，另一台设备用这 12 个词即可加入。'),
      );
    } on Object catch (error) {
      if (!mounted) return;
      debugPrint('vault creation failed: $error');
      // 网盘上已经有数据：这不是失败，是「这台不该当第一台」。界面立刻切到
      // 「填那台的 12 词」，用户不用自己猜为什么。
      if (error is SyncFailure && error.kind == SyncErrorKind.vaultExists) {
        setState(() => _vaultOnDrive = true);
      }
      showToast(context, _keyErrorText(error));
    } finally {
      if (mounted) setState(() => _creatingVault = false);
    }
  }

  /// 申请通知权限（Android 13+ 的运行时权限）。返回申请之后的状态。
  Future<bool> _requestNotifications() async {
    final callback = widget.onRequestNotifications;
    if (callback == null) return _notificationsAllowed;
    final allowed = await callback();
    if (!mounted) return allowed;
    setState(() => _notificationsAllowed = allowed);
    return allowed;
  }

  /// 「允许通知」这一行：先补运行时权限，再跳系统通知设置。
  ///
  /// 权限页管「有没有开」，这里管「去系统里开」——通知页只留这一个入口，
  /// 其余权限都在「设置 → 权限」。
  Future<void> _openNotificationSettings() async {
    if (!_notificationsAllowed) {
      // 13+ 第一次要弹系统对话框；拿到之后才有必要去设置页。
      await _requestNotifications();
    }
    if (!mounted) return;
    final open = widget.onOpenNotificationSettings;
    if (open != null) {
      open();
    } else {
      await ReminderService.openNotificationSettings();
    }
  }

  /// 发一条测试通知，并把结果说清楚：成功、失败原因、还是这个平台不支持。
  Future<void> _runTestNotification(
      Future<String?> Function()? callback) async {
    if (callback == null) {
      if (mounted) showToast(context, tr('这个平台不能发通知'));
      return;
    }
    final error = await callback();
    if (!mounted) return;
    showToast(
      context,
      error == null
          ? tr('通知已发送，看看通知栏')
          : tr('发送失败：{msg}', args: {'msg': error}),
    );
  }

  /// 设置 → 通知：**只有两项**。
  ///
  /// 1. 允许通知 —— 点一下去系统通知设置里开；
  /// 2. 测试通知 —— 发一条，当场验证通道通不通。
  ///
  /// 这里曾经塞着悬浮窗、全屏提醒、精确闹钟、打开系统通知设置……用户提了两次
  /// 「权限要在权限页集中管」。现在所有权限入口都在「设置 → 权限」，
  /// 这一页只剩这两个能当场验证的动作。
  Widget _buildNotificationsBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ActionRow(
          label: tr('允许通知'),
          value: _notificationsAllowed ? tr('已允许') : tr('未允许'),
          onTap: _openNotificationSettings,
        ),
        _TestRow(
          label: tr('测试通知'),
          onTest: () => _runTestNotification(widget.onTestNormal),
        ),
      ],
    );
  }

  Widget _buildAppearanceBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('底部栏样式'),
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.ink)),
        const SizedBox(height: 6),
        _SegmentedControl(
          options: [tr('通栏'), tr('悬浮')],
          value: _floatingTabBar ? tr('悬浮') : tr('通栏'),
          onChanged: (value) async {
            final floating = value == tr('悬浮');
            await AppPrefs.setFloatingTabBar(floating);
            if (!mounted) return;
            setState(() => _floatingTabBar = floating);
          },
        ),
        if (_floatingTabBar) ...[
          const SizedBox(height: 16),
          Text(
            tr('悬浮栏圆角 {r}', args: {'r': _floatingBarRadius.toStringAsFixed(0)}),
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.ink),
          ),
          Slider(
            value: _floatingBarRadius,
            min: 8,
            max: 28,
            divisions: 20,
            activeColor: AppColors.ink,
            // 拖动时只改本地值：每动一格就写盘会卡手，松手再存。
            onChanged: (value) => setState(() => _floatingBarRadius = value),
            onChangeEnd: (value) async {
              await AppPrefs.setFloatingBarRadius(value);
              if (!mounted) return;
              setState(() => _floatingBarRadius = AppPrefs.floatingBarRadius);
            },
          ),
        ],
        const SizedBox(height: 16),
        _BackgroundSection(),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(tr('圆角 {r}', args: {'r': _radius.toStringAsFixed(0)}),
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink)),
            ),
            IconButton(
              tooltip: tr('恢复默认圆角'),
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                await AppPrefs.setRadius(8);
                if (!mounted) return;
                setState(() => _radius = 8);
                appRadius.value = 8;
              },
              icon: SvgPicture.string(
                _iconReset,
                width: 20,
                height: 20,
                colorFilter: ColorFilter.mode(AppColors.ink, BlendMode.srcIn),
              ),
            ),
          ],
        ),
        Slider(
          value: _radius.clamp(0, 20),
          min: 0,
          max: 20,
          divisions: 20,
          activeColor: AppColors.ink,
          onChanged: (value) async {
            setState(() => _radius = value);
            await AppPrefs.setRadius(value);
            appRadius.value = value;
          },
        ),
        const SizedBox(height: 8),
        _SwitchRow(
          label: tr('动画效果'),
          value: _motionEnabled,
          onChanged: (value) async {
            await AppPrefs.setMotionEnabled(value);
            if (!mounted) return;
            setState(() => _motionEnabled = value);
          },
        ),
        const SizedBox(height: 8),
        Text(tr('每周从哪天开始'),
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.ink)),
        const SizedBox(height: 6),
        // 二选一：周一还是周日。以前是个开关，用户看不出「开着」是哪一天。
        _SegmentedControl(
          options: [tr('周一'), tr('周日')],
          value: _weekStartsOnMonday ? tr('周一') : tr('周日'),
          onChanged: (value) async {
            final monday = value == tr('周一');
            await AppPrefs.setWeekStartsOnMonday(monday);
            if (!mounted) return;
            setState(() => _weekStartsOnMonday = monday);
          },
        ),
        const SizedBox(height: 8),
        Text(tr('信息密度'),
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.ink)),
        const SizedBox(height: 6),
        _SegmentedControl(
          options: [tr('标准'), tr('紧凑')],
          value: _compact ? tr('紧凑') : tr('标准'),
          onChanged: (value) async {
            final compact = value == tr('紧凑');
            await AppPrefs.setCompact(compact);
            if (!mounted) return;
            setState(() => _compact = compact);
          },
        ),
        const SizedBox(height: 8),
        // 震动反馈：按钮、下拉、滑动这些操作要不要震。统一在这里关。
        _SwitchRow(
          label: tr('震动反馈'),
          value: _hapticsEnabled,
          onChanged: (value) async {
            await AppPrefs.setHapticsEnabled(value);
            if (!mounted) return;
            setState(() => _hapticsEnabled = value);
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(tr('优先级颜色'),
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink)),
            ),
            IconButton(
              tooltip: tr('恢复默认颜色'),
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                for (final entry in PriorityColors.defaults.entries) {
                  await PriorityColors.set(
                    entry.key,
                    Color(int.parse('FF${entry.value}', radix: 16)),
                  );
                }
                if (!mounted) return;
                setState(() {});
              },
              icon: SvgPicture.string(
                _iconReset,
                width: 20,
                height: 20,
                colorFilter: ColorFilter.mode(AppColors.ink, BlendMode.srcIn),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _ColorRow(
          label: tr('高'),
          value: PriorityColors.colorOf('high'),
          onPick: (color) async {
            await PriorityColors.set('high', color);
            if (!mounted) return;
            setState(() {});
          },
        ),
        _ColorRow(
          label: tr('中'),
          value: PriorityColors.colorOf('medium'),
          onPick: (color) async {
            await PriorityColors.set('medium', color);
            if (!mounted) return;
            setState(() {});
          },
        ),
        _ColorRow(
          label: tr('低'),
          value: PriorityColors.colorOf('low'),
          onPick: (color) async {
            await PriorityColors.set('low', color);
            if (!mounted) return;
            setState(() {});
          },
        ),
        _ColorRow(
          label: tr('无'),
          value: PriorityColors.colorOf('none'),
          onPick: (color) async {
            await PriorityColors.set('none', color);
            if (!mounted) return;
            setState(() {});
          },
        ),
      ],
    );
  }

  /// 许可证：爱发电买断码，离线验签。
  ///
  /// 未激活不影响本地待办和提醒——只有「多设备同步」需要激活。
  String _licenseSummary() {
    final store = LicenseStore.instance;
    switch (store.entitlement) {
      case Entitlement.licensed:
        return tr('已激活 · {id}', args: {'id': store.info?.shortId ?? '—'});
      case Entitlement.trial:
        return tr('试用中 · 还剩 {n} 天', args: {'n': '${store.trialDaysLeft}'});
      case Entitlement.free:
        return tr('未激活 · 试用已结束');
    }
  }

  Widget _buildLicenseBody() {
    return AnimatedBuilder(
      animation: LicenseStore.instance,
      builder: (context, _) {
        final store = LicenseStore.instance;
        final info = store.info;
        switch (store.entitlement) {
          case Entitlement.licensed:
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ActionRow(label: tr('状态'), value: tr('已激活')),
                // 只显示前 8 位：够核对，又不容易被截图复用。
                _ActionRow(
                  label: tr('许可证 ID'),
                  value: info?.shortId ?? '—',
                ),
                if (info != null) ...[
                  _ActionRow(label: tr('签发日期'), value: info.issuedDay),
                  _ActionRow(label: tr('最多设备数'), value: '${info.maxDevices}'),
                ],
                const SizedBox(height: 10),
                _ActionRow(
                  label: tr('更换激活码'),
                  value: tr('换机器时把新码输进来即可'),
                  onTap: _enterLicenseCode,
                ),
              ],
            );
          case Entitlement.trial:
            final daysLeft = store.trialDaysLeft;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ActionRow(
                  label: tr('状态'),
                  value: tr('试用中 · 还剩 {n} 天', args: {'n': '$daysLeft'}),
                ),
                const SizedBox(height: 8),
                Text(
                  tr('试用期内全功能可用。到期后外观自定义、强提醒、多设备同步会停用，本地待办与提醒照常。'),
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.inkTertiary),
                ),
                const SizedBox(height: 10),
                const _LicenseCompare(),
                const SizedBox(height: 12),
                _ActionRow(
                  label: tr('输入激活码'),
                  onTap: _enterLicenseCode,
                ),
                // 还没有激活码的人才需要购买入口。判断是「没激活」而不是
                // `fullAccess == false`：试用期内 fullAccess 是 true，可用户
                // 确实还没买，把他挡在二维码外面没有道理。已激活时整块不出现。
                if (!store.activated) _buyLicenseQr(),
              ],
            );
          case Entitlement.free:
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ActionRow(
                  label: tr('状态'),
                  value: tr('未激活 · 试用已结束'),
                ),
                const SizedBox(height: 10),
                Text(
                  tr('已停用：外观自定义（颜色 / 圆角 / 底部栏 / 背景）、强提醒、多设备同步。'),
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.inkSecondary),
                ),
                const SizedBox(height: 6),
                Text(
                  tr('仍可用：本地待办、提醒、日历、搜索、备份。'),
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.inkSecondary),
                ),
                const SizedBox(height: 6),
                Text(
                  tr('输入激活码即可恢复；原来的外观与强提醒设置会自动回来，数据没有丢。'),
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.inkTertiary),
                ),
                const SizedBox(height: 10),
                const _LicenseCompare(),
                const SizedBox(height: 12),
                _ActionRow(
                  label: tr('输入激活码'),
                  onTap: _enterLicenseCode,
                ),
                // 还没有激活码的人才需要购买入口。判断是「没激活」而不是
                // `fullAccess == false`：试用期内 fullAccess 是 true，可用户
                // 确实还没买，把他挡在二维码外面没有道理。已激活时整块不出现。
                if (!store.activated) _buyLicenseQr(),
              ],
            );
        }
      },
    );
  }

  /// 未激活时展示的购买入口：一张二维码 + 一句「买完把码粘到上面去」。
  ///
  /// 只在**没激活**时出现（调用方判断 `store.activated`）。图片本身是爱发电的
  /// 商品页截图，限宽 180dp；点一下能放大——手机屏幕上缩到 180 宽，二维码
  /// 勉强能扫，但多数人更愿意放大再扫。
  Widget _buyLicenseQr() {
    return Container(
      key: const ValueKey('license_buy_qr'),
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      decoration: BoxDecoration(
        color: AppColors.insetCard,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('还没有激活码？'),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            tr('扫码购买激活码 · 购买后把激活码粘贴到上面的输入框'),
            style: TextStyle(
                fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
          ),
          const SizedBox(height: 12),
          Center(
            child: Semantics(
              button: true,
              label: tr('查看购买二维码大图'),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openBuyLicenseImage,
                child: ClipRRect(
                  // 圆角和卡片本身一致：图贴在卡片里，不该出现第二种圆角。
                  borderRadius: AppRadius.card,
                  // 限宽 180dp；先按原图比例（750×1328）占好位置——图片是异步
                  // 解码的，不占位的话卡片会先塌一下、再被撑开。
                  child: SizedBox(
                    width: 180,
                    child: AspectRatio(
                      aspectRatio: 750 / 1328,
                      child: Image.asset(
                        _buyLicenseAsset,
                        fit: BoxFit.cover,
                        // 图挂了（打包漏了资产 / 文件坏了）也不能把整张卡片
                        // 带崩：换成一段说明，用户照样知道去哪儿买。
                        errorBuilder: (context, error, stackTrace) =>
                            _buyLicenseQrFallback(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 二维码加载失败时的兜底说明。
  Widget _buyLicenseQrFallback() {
    return Container(
      width: 180,
      height: 120,
      padding: const EdgeInsets.all(12),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Text(
        tr('购买二维码没能加载出来。可以到爱发电搜索「RemindSync」购买激活码。'),
        textAlign: TextAlign.center,
        style:
            TextStyle(fontSize: 12, height: 1.5, color: AppColors.inkTertiary),
      ),
    );
  }

  /// 点二维码：放大看。再点一下关掉。
  Future<void> _openBuyLicenseImage() async {
    Haptics.select();
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(20),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(dialogContext).pop(),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: ClipRRect(
              borderRadius: AppRadius.card,
              child: InteractiveViewer(
                maxScale: 4,
                child: Image.asset(
                  _buyLicenseAsset,
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) =>
                      _buyLicenseQrFallback(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _enterLicenseCode() async {
    final controller = TextEditingController();
    var busy = false;
    String? inlineError;

    Future<void> submit(Element dialogContext) async {
      final code = controller.text.trim();
      if (code.isEmpty) return;
      busy = true;
      inlineError = null;
      dialogContext.markNeedsBuild();
      try {
        await LicenseStore.instance.activate(code);
        if (!dialogContext.mounted) return;
        Navigator.of(dialogContext).pop();
        if (!mounted) return;
        setState(() {});
        showToast(context, tr('激活成功，强提醒与同步已解锁'));
      } on LicenseError catch (error) {
        inlineError = tr(error.messageKey);
        busy = false;
        if (dialogContext.mounted) dialogContext.markNeedsBuild();
      } on Object catch (error) {
        // 只给用户一句人话。技术细节进日志，绝不把它铺在对话框里。
        debugPrint('license activate failed: $error');
        inlineError = tr('激活失败，请稍后再试；多次失败请把激活码发给客服核对。');
        busy = false;
        if (dialogContext.mounted) dialogContext.markNeedsBuild();
      }
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          // StatefulBuilder 的 setState 才是这里的正主；上面用 markNeedsBuild
          // 只是为了让 submit() 不依赖闭包捕获。
          return AlertDialog(
            backgroundColor: AppColors.settingsSurfaceRaised,
            title: Text(tr('输入激活码')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  enabled: !busy,
                  minLines: 2,
                  maxLines: 5,
                  style: TextStyle(fontSize: 13, color: AppColors.ink),
                  decoration: InputDecoration(hintText: tr('粘贴激活码（RSYNC1.…）')),
                ),
                if (inlineError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    inlineError!,
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFFE5484D)),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed:
                    busy ? null : () => Navigator.of(dialogContext).pop(),
                child: Text(tr('取消')),
              ),
              TextButton(
                onPressed: busy ? null : () => submit(dialogContext as Element),
                child: Text(busy ? tr('激活中…') : tr('激活')),
              ),
            ],
          );
        },
      ),
    );
    controller.dispose();
  }

  /// AI 智能录入：「加号」走哪条路，以及接口怎么填。
  ///
  /// 密钥只留在本机：它不进网盘同步（同步只搬外观那几个数字），也不给作者。
  /// 用户填自己的接口，识别内容从设备直接发到那个接口。
  Widget _buildAiBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('添加方式'),
          style: TextStyle(fontSize: 14.5, color: AppColors.ink),
        ),
        const SizedBox(height: 4),
        Text(
          tr('「+」点开之后走哪条路。手动输入就是一直以来的那张纸。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.4, color: AppColors.inkTertiary),
        ),
        const SizedBox(height: 8),
        _AiModeRow(
          label: tr('手动输入'),
          selected: _addMode == AddMode.manual,
          onTap: () => _setAddMode(AddMode.manual),
        ),
        _AiModeRow(
          label: tr('AI 智能录入'),
          selected: _addMode == AddMode.ai,
          onTap: () => _setAddMode(AddMode.ai),
        ),
        const SizedBox(height: 12),
        _SwitchRow(
          label: tr('启用 AI 智能录入'),
          value: _aiEnabled,
          onChanged: (value) {
            Haptics.select();
            setState(() => _aiEnabled = value);
            _saveAiConfig();
          },
        ),
        const SizedBox(height: 10),
        _WhiteField(
          controller: _aiBaseUrl,
          hint: tr('接口地址'),
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 10),
        _WhiteField(
          controller: _aiApiKey,
          hint: tr('API 密钥'),
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.next,
          obscureText: !_showAiKey,
          trailing: [
            IconButton(
              onPressed: () => setState(() => _showAiKey = !_showAiKey),
              icon: Icon(
                _showAiKey
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_rounded,
                size: 20,
                color: AppColors.inkSecondary,
              ),
              tooltip: _showAiKey ? tr('隐藏') : tr('显示'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _WhiteField(
          controller: _aiModel,
          hint: tr('模型'),
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 10),
        _WhiteField(
          controller: _aiVisionModel,
          hint: tr('看图模型（留空就用上面那个）'),
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 10),
        _WhiteField(
          controller: _aiTranscribeModel,
          hint: tr('语音转文字模型（如 whisper-1）'),
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
        ),
        const SizedBox(height: 8),
        Text(
          tr('系统语音识别用不了时，录音会发到上面这个接口转成文字。'),
          style: TextStyle(
              fontSize: 12, height: 1.45, color: AppColors.inkTertiary),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _SecondaryButton(
                label: tr('保存'),
                onPressed: _saveAiConfig,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _SecondaryButton(
                label: _aiTesting ? tr('测试中…') : tr('测试连接'),
                onPressed: _aiTesting ? null : _testAiConfig,
              ),
            ),
          ],
        ),
        if (_aiLabel != null) ...[
          const SizedBox(height: 10),
          Text(
            _aiLabel!,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: _aiLabel!.startsWith('✓')
                  ? AppColors.inkSecondary
                  : const Color(0xFFE5484D),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          tr('内容会直接发到你填的接口，作者没有服务器；密钥只存在这台手机上，不会同步到网盘。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
        ),
      ],
    );
  }

  /// 切换「加号」的两种模式，并立刻存下来。
  Future<void> _setAddMode(AddMode mode) async {
    Haptics.select();
    setState(() => _addMode = mode);
    await AppPrefs.setAddMode(mode);
  }

  /// 把这一页填的东西写回本地。
  Future<void> _saveAiConfig() async {
    final config = AiConfig.current.copyWith(
      enabled: _aiEnabled,
      baseUrl: _aiBaseUrl.text.trim(),
      apiKey: _aiApiKey.text.trim(),
      model: _aiModel.text.trim(),
      visionModel: _aiVisionModel.text.trim(),
      transcribeModel: _aiTranscribeModel.text.trim(),
    );
    await AiConfig.save(config);
    if (!mounted) return;
    setState(() => _aiLabel = tr('已保存'));
  }

  /// 发一句最短的话过去：回得来就说明地址、密钥、模型都对。
  Future<void> _testAiConfig() async {
    final config = AiConfig.current.copyWith(
      enabled: _aiEnabled,
      baseUrl: _aiBaseUrl.text.trim(),
      apiKey: _aiApiKey.text.trim(),
      model: _aiModel.text.trim(),
      visionModel: _aiVisionModel.text.trim(),
      transcribeModel: _aiTranscribeModel.text.trim(),
    );
    setState(() {
      _aiTesting = true;
      _aiLabel = null;
    });
    final error = await AiClient.testConnection(config);
    if (!mounted) return;
    setState(() {
      _aiTesting = false;
      _aiLabel = error == null
          ? '✓ ${tr('连接正常')}'
          : _aiErrorText(error);
    });
  }

  String _aiErrorText(String key) {
    switch (key) {
      case 'ai.error.notConfigured':
        return tr('AI 接口还没配置');
      case 'ai.error.network':
        return tr('连不上接口，检查一下网络');
      case 'ai.error.http':
        return tr('接口返回错误，检查密钥和模型名');
      default:
        return tr('测试失败');
    }
  }

  /// 备份与恢复那张卡的内容。
  Widget _buildBackupBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
                child: _SecondaryButton(label: tr('导出备份'), onPressed: _export)),
            const SizedBox(width: 10),
            Expanded(
                child: _SecondaryButton(label: tr('导入备份'), onPressed: _import)),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          tr('导出的是一份 JSON，复制到剪贴板里就能存到任何地方；导入时把它粘贴回来。任务本身保存在手机本地，同步到网盘的是另一份加密文件。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
        ),
      ],
    );
  }

  /// 安全：同步密钥的说明。
  Widget _buildSecurityBody() {
    final hasCredential = _recovery.text.trim().isNotEmpty;
    // 打开设置页时的快照，加上这一页里探测/创建到的最新事实：刚建完 vault
    // 就该看到「重新生成 12 词」，而不是「网盘上还没有同步数据」。
    final hasVault = _vaultOnDrive ?? widget.syncHasVault;
    final unlocked = widget.syncUnlocked || _createdHere;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatusRow(
          label: tr('同步密钥'),
          allowed: hasCredential,
          allowedLabel: tr('已填写'),
          deniedLabel: tr('未填写'),
        ),
        const SizedBox(height: 8),
        Text(
          hasCredential
              ? tr('已填同步密钥，同步的文件可以被解开。')
              : tr('没填同步密钥时，只有普通任务会同步；要和另一台设备互相同步，得填它的 12 个词或主口令。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.5, color: AppColors.inkSecondary),
        ),
        const SizedBox(height: 10),
        Text(
          tr('同步密钥只保存在这台设备上（跟任务数据库放在同一个应用私有目录里），不会写进同步文件，也不会发到任何地方。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
        ),
        if (syncUiVisible && widget.onRegenerateSyncKey != null) ...[
          const SizedBox(height: 12),
          // 「生成 12 词」本质是**轮换**：要有 vault.bin、并且这把钥匙已经
          // 解锁，才能重新包一份。空网盘上它必然失败，所以不显示按钮，改为
          // 一段说明——第一份要到「同步」卡片里点「创建同步密钥」。
          if (hasVault && unlocked) ...[
            SizedBox(
              width: double.infinity,
              child: _SecondaryButton(
                label: _generatingKey ? tr('正在生成…') : tr('重新生成 12 词'),
                onPressed: _generatingKey ? null : _generateSyncKey,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr('生成一把新的：旧的 12 个词立刻作废，另一台设备要换成新的。主密钥不变，已经同步过的任务不用重传。'),
              style: TextStyle(
                  fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
            ),
            if (widget.onSetPassphrase != null) ...[
              const SizedBox(height: 16),
              Text(
                tr('主口令'),
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: _SecondaryButton(
                  label: _settingPassphrase ? tr('正在设置…') : tr('设置主口令'),
                  onPressed: _settingPassphrase ? null : _setPassphrase,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr('设了主口令，在别的设备上就可以用它解锁，不用非填 12 个词。主密钥不变，数据不重传。'),
                style: TextStyle(
                    fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
              ),
            ],
          ] else
            Text(
              tr('网盘上还没有同步数据：到「同步」卡片里点「创建同步密钥」，这台设备就能当第一台；创建之后这里才会出现「重新生成 12 词」。'),
              style: TextStyle(
                  fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
            ),
        ],
      ],
    );
  }

  bool _settingPassphrase = false;

  /// 设置主口令：输入两次，确认后写进网盘的 vault.bin。
  Future<void> _setPassphrase() async {
    _masterPassphrase.clear();
    _masterPassphraseAgain.clear();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('设置主口令')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr('至少 8 个字符。忘了还能用 12 词恢复码进来。'),
              style: TextStyle(fontSize: 12.5, color: AppColors.inkTertiary),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _masterPassphrase,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(hintText: tr('主口令')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _masterPassphraseAgain,
              obscureText: true,
              decoration: InputDecoration(hintText: tr('再输一次')),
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
            child: Text(tr('保存')),
          ),
        ],
      ),
    );
    final value = _masterPassphrase.text.trim();
    if (confirmed != true || !mounted) return;
    if (value.length < 8) {
      showToast(context, tr('主口令至少 8 个字符'));
      return;
    }
    setState(() => _settingPassphrase = true);
    try {
      await widget.onSetPassphrase!(value);
      if (mounted) showToast(context, tr('主口令已设置'));
    } catch (error) {
      if (mounted) {
        debugPrint('settings save failed: $error');
        showToast(context, tr('设置没保存成功，请再试一次'));
      }
    } finally {
      if (mounted) setState(() => _settingPassphrase = false);
    }
  }

  /// 生成一份新的 12 词同步密钥，然后把它摊给用户看、允许一键复制。
  bool _generatingKey = false;

  Future<void> _generateSyncKey() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.canvas,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.sheet),
        title: Text(tr('生成新的同步密钥？')),
        content: Text(
          tr('旧的 12 个单词会立刻作废，另一台设备要换成新词才能继续同步。\n任务本身不会动。'),
          style: TextStyle(fontSize: 14.5, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('生成')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _generatingKey = true);
    try {
      final words = await widget.onRegenerateSyncKey!.call();
      if (!mounted) return;
      await _showWords(words);
    } on Object catch (error) {
      if (!mounted) return;
      debugPrint('key generation failed: $error');
      showToast(context, _keyErrorText(error));
    } finally {
      if (mounted) setState(() => _generatingKey = false);
    }
  }

  /// 把「生成 / 创建同步密钥」失败的真实原因翻成一句人话。
  ///
  /// 以前这里统一吞成「没能生成，请再试一次」，用户根本不知道是没解锁、
  /// 网盘上还没有 vault，还是账号密码错了。现在按错误文本归类，给出能照做的
  /// 下一步；不认识的错误保留原文，至少不是一句空话。
  String _keyErrorText(Object error) {
    final raw = '$error'.replaceFirst(RegExp(r'^Bad state: '), '').trim();
    if (raw.contains('先解锁')) {
      return tr('先解锁再操作：先在同步页成功同步一次');
    }
    if (raw.contains('401')) {
      return tr('网盘账号或应用密码不正确（401）');
    }
    if (raw.contains('403') || raw.contains('不允许访问')) {
      return tr('这个地址不允许访问（403），确认它是 WebDAV 根路径');
    }
    if (raw.contains('503') || raw.contains('429') || raw.contains('请求太频繁')) {
      return tr('网盘临时限制访问（请求太频繁），请过几分钟再同步');
    }
    if (raw.contains('已经有数据')) {
      return tr('网盘里已经有数据了，不能覆盖：请用另一台设备的 12 词来解锁。');
    }
    if (raw.contains('vault.bin 不存在')) {
      return tr('网盘上还没有密钥文件：在「同步」里点「创建同步密钥」建第一份。');
    }
    return raw.isEmpty ? tr('没能生成，请再试一次') : raw;
  }

  /// 把 12 个词摊出来：默认打码，右侧复制完整明文，点眼睛才展开。
  ///
  /// [title] / [note] 让「刚创建完」和「重新生成」两种场景说不同的话：前者要
  /// 告诉用户这份已经传上网盘、另一台可以直接加入。
  Future<void> _showWords(
    List<String> words, {
    String? title,
    String? note,
  }) async {
    final text = words.join(' ');
    final masked = _maskWords(words);
    var revealed = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: AppColors.canvas,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: AppRadius.sheet),
          title: Text(title ?? tr('新的同步密钥')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                note ?? tr('把这 12 个词填到另一台设备的「同步密钥」里，两边就能互相同步。'),
                style: TextStyle(fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: AppRadius.card,
                  border: Border.all(color: AppColors.surfaceBorder),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        // 默认只露第一个词，旁人扫一眼看不出完整密钥。
                        revealed ? text : masked,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          letterSpacing: 0.3,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('复制'),
                      onPressed: () async {
                        // 复制的永远是完整明文，不是屏幕上那串圆点。
                        await Clipboard.setData(ClipboardData(text: text));
                        if (!mounted) return;
                        showToast(context, tr('已复制'));
                      },
                      icon: Icon(Icons.copy_rounded,
                          size: 20, color: AppColors.inkSecondary),
                    ),
                    IconButton(
                      tooltip: revealed ? tr('隐藏') : tr('显示'),
                      onPressed: () =>
                          setDialogState(() => revealed = !revealed),
                      icon: Icon(
                        revealed
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                        size: 20,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr('抄下来或者复制走；关掉这个窗口之后，这台设备也不会再显示它。'),
                style: TextStyle(
                    fontSize: 12, height: 1.5, color: AppColors.inkTertiary),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(tr('完成')),
            ),
          ],
        ),
      ),
    );
  }

  /// 打码形式：只露第一个词，其余每个词一个圆点。
  static String _maskWords(List<String> words) {
    if (words.isEmpty) return '';
    return '${words.first} ${List.filled(words.length - 1, '·').join(' ')}';
  }

  /// 设备名称：同步时写进文档的一个标签。
  Widget _buildDeviceBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WhiteField(
          controller: _deviceName,
          hint: tr('这台设备的名字'),
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: _SecondaryButton(label: tr('保存设备名'), onPressed: _save),
        ),
        const SizedBox(height: 8),
        Text(
          tr('只是给人看的标签：同步记录里会写上是哪台设备改的，方便回头查。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
        ),
      ],
    );
  }

  /// 危险操作：删掉本地数据之类的，不能手滑。
  Widget _buildDangerBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _DangerButton(
          label: tr('清空本机任务'),
          hint: tr('删除这台设备上的全部任务，不能撤销'),
          onPressed: _confirmClearTasks,
        ),
        // 同步用不了的时候（试用到期未激活），「重置同步设置」也是同步入口，
        // 一并收起来，别留一个点了只会清空的按钮。
        if (syncUiVisible) ...[
          const SizedBox(height: 10),
          _DangerButton(
            label: tr('重置同步设置'),
            hint: tr('清掉网盘地址、账号与设备名，不动任务'),
            onPressed: _confirmResetSync,
          ),
        ],
      ],
    );
  }

  Future<void> _confirmClearTasks() async {
    final confirmed = await _confirm(
      title: tr('清空本机任务？'),
      message: tr('这台设备上的全部任务都会被删掉，撤不回来。同步到网盘的那份不受影响。'),
      confirmLabel: tr('清空'),
    );
    if (!confirmed || !mounted) return;
    final clear = widget.onClearTasks;
    if (clear != null) {
      await clear();
      if (mounted) showToast(context, tr('已清空本机任务'));
    }
  }

  Future<void> _confirmResetSync() async {
    final confirmed = await _confirm(
      title: tr('重置同步设置？'),
      message: tr('网盘地址、账号、应用密码和设备名都会清空，任务本身不受影响。'),
      confirmLabel: tr('重置'),
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _server.clear();
      _account.clear();
      _password.clear();
      _directory.clear();
      _recovery.clear();
      _deviceName.clear();
    });
    await _save();
    if (mounted) showToast(context, tr('同步设置已重置'));
  }

  /// 危险操作的二次确认。
  Future<bool> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  /// 「关于 → 检查更新」：只在用户点的时候请求一次，没有后台轮询。
  ///
  /// 三种结果都只说人话：已是最新 / 有新版本（弹窗给下载页）/ 检查失败。
  /// 网络、超时、接口格式这些细节只进日志，不往界面上抛。
  Future<void> _checkForUpdates() async {
    if (_checkingUpdate) return;
    Haptics.select();
    setState(() => _checkingUpdate = true);

    var result = UpdateCheckResult.failed(
      currentVersion: normalizeVersion(appVersion),
    );
    try {
      result = await (widget.onCheckUpdate ?? checkForUpdate)();
    } on Object catch (error) {
      // checkForUpdate 自己已经收口；这里再兜一层，防注入实现/未来改动漏抛。
      debugPrint('update check failed: $error');
    }

    if (!mounted) return;
    setState(() => _checkingUpdate = false);

    switch (result.status) {
      case UpdateStatus.failed:
        showToast(context, tr('检查失败，请稍后重试'));
        return;
      case UpdateStatus.upToDate:
        showToast(
          context,
          tr('已是最新版本（当前 {version}）', args: {'version': result.currentVersion}),
        );
        return;
      case UpdateStatus.updateAvailable:
        // 手动查出来也有新版：红点补上，免得用户以为刚才那个红点看错了。
        if (!_hasNewVersion) setState(() => _hasNewVersion = true);
        final choice = await _showUpdateDialog(result);
        if (!mounted) return;
        switch (choice) {
          case _UpdateChoice.installNow:
            await _startInAppUpdate(result);
          case _UpdateChoice.openPage:
            await _openDownloadPage(result);
          case null:
            return;
        }
    }
  }

  /// 有新版时的弹窗：当前版本 → 最新版本，以及「立即更新 / 打开下载页 / 稍后」。
  ///
  /// 三个按钮纵向排列：主按钮在上、次要按钮在中间、「稍后」是文字按钮垫底。
  /// 以前是一排横着的 Material actions，和下面的下载进度框一个横一个竖，用户
  /// 看两次弹窗像两个应用。现在两个弹窗共用 [_UpdateDialogFrame]：内边距 20、
  /// 标题 17 半粗、正文 14、次要信息 12、按钮统一 48 高。
  ///
  /// release 里没有 APK 资产时 [UpdateCheckResult.apkUrl] 为 null：这时不显示
  /// 「立即更新」，行为和以前完全一样——只剩浏览器下载页这条老路。
  Future<_UpdateChoice?> _showUpdateDialog(UpdateCheckResult result) {
    final apkUrl = result.apkUrl;
    final canInstallInApp = apkUrl != null && apkUrl.isNotEmpty;
    return showDialog<_UpdateChoice>(
      context: context,
      builder: (dialogContext) => _UpdateDialogFrame(
        title: tr('发现新版本'),
        body: tr('当前 {current} → 最新 {latest}', args: {
          'current': result.currentVersion,
          'latest': result.latestVersion ?? '',
        }),
        secondary: canInstallInApp
            ? tr('下载完成后会打开系统安装界面。')
            : tr('这个版本没有应用内安装包，会用浏览器打开下载页。'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (canInstallInApp) ...[
              _UpdateDialogAction(
                label: tr('立即更新'),
                primary: true,
                onPressed: () => Navigator.of(dialogContext)
                    .pop(_UpdateChoice.installNow),
              ),
              const SizedBox(height: _updateDialogButtonGap),
            ],
            _UpdateDialogAction(
              label: tr('打开下载页'),
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_UpdateChoice.openPage),
            ),
            const SizedBox(height: _updateDialogButtonGap),
            _UpdateDialogAction(
              label: tr('稍后'),
              text: true,
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
          ],
        ),
      ),
    );
  }

  /// 「立即更新」：应用内下载 → 进度框 → 安装。
  ///
  /// 下载中再触发会被 [_updatingInApp] 挡住；取消由进度框里的「取消」按钮
  /// 驱动 [DownloadCancellation]，下载器自己删掉半截文件。
  Future<void> _startInAppUpdate(UpdateCheckResult result) async {
    if (_updatingInApp) return;
    final apkUrl = result.apkUrl;
    if (apkUrl == null || apkUrl.isEmpty) {
      // 没有 APK 资产：回退到原来的「打开下载页」。
      await _openDownloadPage(result);
      return;
    }

    Haptics.select();
    setState(() => _updatingInApp = true);

    final bridge = widget.apkBridge ?? const ApkBridge();
    final downloader = widget.apkDownloader ?? ApkDownloader();
    final progress = ValueNotifier<int>(0);
    final cancellation = DownloadCancellation();
    final fileName =
        bridge.fileNameFor(result.latestVersion ?? result.currentVersion);

    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateProgressDialog(
        progress: progress,
        onCancel: () {
          Haptics.select();
          cancellation.cancel();
        },
      ),
    ));

    ApkDownloadResult download;
    try {
      final path = await bridge.downloadPath(fileName);
      if (path == null || path.isEmpty) {
        download =
            const ApkDownloadResult.failed(ApkDownloadFailure.storage);
      } else {
        download = await downloader.download(
          url: Uri.parse(apkUrl),
          targetPath: path,
          onProgress: (percent) => progress.value = percent,
          cancellation: cancellation,
        );
      }
    } on Object catch (error) {
      // 注入实现 / 未来改动漏抛时也收口：界面只看到「下载失败」。
      debugPrint('apk update failed: $error');
      download = const ApkDownloadResult.failed(ApkDownloadFailure.network);
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      progress.dispose();
      if (mounted) setState(() => _updatingInApp = false);
    }

    if (!mounted) return;
    switch (download.status) {
      case ApkDownloadStatus.cancelled:
        showToast(context, tr('已取消下载'));
      case ApkDownloadStatus.failed:
        await _showUpdateFailureDialog(download.failure, result);
      case ApkDownloadStatus.completed:
        await _installDownloadedApk(download.filePath!, result);
    }
  }

  /// 下载失败 / 超时：说清楚发生了什么，并给「打开下载页」这条兜底。
  Future<void> _showUpdateFailureDialog(
    ApkDownloadFailure? failure,
    UpdateCheckResult result,
  ) async {
    final message = switch (failure) {
      ApkDownloadFailure.timeout =>
        tr('下载超时，网络不太稳定。可以打开下载页用浏览器下载。'),
      ApkDownloadFailure.storage =>
        tr('保存安装包失败，请检查存储空间后重试；也可以打开下载页用浏览器下载。'),
      ApkDownloadFailure.http =>
        tr('服务器暂时没有返回安装包，请稍后重试；也可以打开下载页用浏览器下载。'),
      ApkDownloadFailure.empty =>
        tr('下载到的安装包是空的，请稍后重试；也可以打开下载页用浏览器下载。'),
      _ => tr('下载失败，请检查网络后重试；也可以打开下载页用浏览器下载。'),
    };
    final open = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.settingsSurfaceRaised,
        title: Text(tr('下载失败')),
        content: Text(
          message,
          style: TextStyle(
              fontSize: 14, height: 1.5, color: AppColors.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('稍后')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('打开下载页')),
          ),
        ],
      ),
    );
    if (open == true && mounted) await _openDownloadPage(result);
  }

  /// 把下载好的 APK 交给系统安装器。
  ///
  /// Android 8+ 第一次会跳到「安装未知应用」设置页：用户回来后自动再试一次，
  /// 第二次仍然拉不起来安装界面，就退回浏览器下载页。
  Future<void> _installDownloadedApk(
    String path,
    UpdateCheckResult result,
  ) async {
    final bridge = widget.apkBridge ?? const ApkBridge();
    var outcome = await bridge.install(path);

    if (outcome == ApkInstallOutcome.needsPermission) {
      if (!mounted) return;
      showToast(context, tr('请允许「安装未知应用」，返回后会自动继续安装'));
      final resumed = await waitForAppResume();
      if (!mounted) return;
      if (resumed) outcome = await bridge.install(path);
    }

    if (!mounted || outcome == ApkInstallOutcome.opened) return;

    final open = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.settingsSurfaceRaised,
        title: Text(tr('无法启动安装')),
        content: Text(
          tr('安装包已经下载好，但系统没能打开安装界面。可以打开下载页用浏览器重新下载。'),
          style: TextStyle(
              fontSize: 14, height: 1.5, color: AppColors.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('稍后')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('打开下载页')),
          ),
        ],
      ),
    );
    if (open == true && mounted) await _openDownloadPage(result);
  }

  /// 交给系统浏览器；打不开就 toast 出地址，用户还能手动复制访问。
  Future<void> _openDownloadPage(UpdateCheckResult result) async {
    final url = result.downloadUrl;
    if (url == null || url.isEmpty) return;
    final opened = await (widget.onOpenUrl ?? UrlOpener.openExternal)(url);
    if (!opened && mounted) {
      showToast(
        context,
        tr('没能打开浏览器，请手动访问 {url}', args: {'url': url}),
      );
    }
  }

  /// 关于：版本与这个应用是干什么的。
  Widget _buildAboutBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'RemindSync',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          tr('加密提醒 · 同步到自己的网盘'),
          style: TextStyle(fontSize: 13, color: AppColors.inkSecondary),
        ),
        const SizedBox(height: 12),
        _StatRow(label: tr('版本'), value: appVersion),
        Divider(height: 1, thickness: 1, color: AppColors.divider),
        // 手动检查更新：只有点这一行才请求，启动/进设置页都不碰网络。
        //
        // iOS 上不画这一行：应用的更新由 App Store / TestFlight 负责，
        // 应用自己既不能下载安装包，也没有拉起安装器的通道。
        if (PlatformCaps.supportsInAppUpdate) ...[
          _AboutLink(
            title: _checkingUpdate ? tr('正在检查更新…') : tr('检查更新'),
            busy: _checkingUpdate,
            onTap: _checkForUpdates,
          ),
          Divider(height: 1, thickness: 1, color: AppColors.divider),
        ],

        const SizedBox(height: AppGap.gapSm),
        // 使用手册 / 隐私说明：和「设备名称 / 安全」同一套行样式，
        // 但箭头朝右——点开的是一整页，不是就地展开。
        _AboutLink(
          title: tr('使用手册'),
          onTap: () {
            Haptics.select();
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => TextPage(
                title: tr('使用手册'),
                body: pickDoc(
                  locale: resolveLocale(appLocale.value),
                  zh: _manualText,
                  en: manualEn,
                  ja: manualJa,
                  es: manualEs,
                  fr: manualFr,
                  de: manualDe,
                ),
              ),
            ));
          },
        ),
        _AboutLink(
          title: tr('隐私说明'),
          onTap: () {
            Haptics.select();
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const PrivacyScreen(),
            ));
          },
        ),
        // 免责声明与授权：代码怎么授权、许可证是使用权、数据归谁、
        // 备案和责任怎么分——都写在应用里，装了就能看到，不用去翻仓库。
        _AboutLink(
          title: tr('免责声明与授权'),
          onTap: () {
            Haptics.select();
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const TermsScreen(),
            ));
          },
        ),
      ],
    );
  }
}

/// 「普通 / 激活」对比表：把差别写在用户眼前，比一句「去激活」有用。
class _LicenseCompare extends StatelessWidget {
  const _LicenseCompare();

  @override
  Widget build(BuildContext context) {
    const allRows = <({String label, String free, String paid})>[
      (label: '本地待办 · 提醒 · 日历 · 小部件', free: '有', paid: '有'),
      (label: '导出 JSON / ICS', free: '有', paid: '有'),
      (label: '多设备同步（WebDAV 加密）', free: '—', paid: '有'),
      (label: '强提醒（到点全屏）', free: '—', paid: '有'),
      (label: '外观自定义（颜色 · 底部栏样式）', free: '—', paid: '有'),
    ];
    // iOS 没有全屏强提醒（见 `platform_caps.dart`），这一行就不该出现：
    // 摆着一项激活也拿不到的功能，比不摆更糟。
    final rows = PlatformCaps.supportsStrongReminder
        ? allRows
        : allRows.where((r) => r.label != '强提醒（到点全屏）').toList();

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.base),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(flex: 5, child: SizedBox()),
              Expanded(
                flex: 2,
                child: Text(
                  tr('普通'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkTertiary),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  tr('激活后'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final row in rows) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Text(
                      tr(row.label),
                      style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      tr(row.free),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12.5, color: AppColors.inkTertiary),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      tr(row.paid),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: AppColors.divider),
          ],
        ],
      ),
    );
  }
}

/// 已排好的提醒：按时间排序，一条一行。
///
/// 用户点进来要回答的问题只有一个——「哪些提醒真的排上了」。
/// 所以这里只列标题 + 时间（+ 提前几分钟），不堆别的。
///
/// 入口在「我的数据」页（统计页）底部。它以前挂在「设置 → 通知」里，但那一页
/// 现在只留「允许通知 / 测试通知」两项，权限和诊断都不再混进去。
class ScheduledRemindersPage extends StatelessWidget {
  const ScheduledRemindersPage({super.key, required this.tasks});

  final List<TaskItem> tasks;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final entries = <({TaskItem task, DateTime at, int offset})>[];
    for (final task in tasks) {
      if (task.done || task.dueAt == null) continue;
      final offsets = ReminderService.reminderOffsetsFor(task);
      if (offsets.isEmpty) continue;
      // 重复任务的下一次才是真正排上闹钟的时间点，原始 dueAt 是过去。
      final due = task.repeat == RepeatRule.none
          ? task.dueAt!
          : nextPendingOccurrence(task, after: now);
      if (due == null) continue;
      for (final offset in offsets) {
        final at = due.subtract(Duration(minutes: offset));
        if (at.isBefore(now)) continue;
        entries.add((task: task, at: at, offset: offset));
      }
    }
    entries.sort((a, b) => a.at.compareTo(b.at));

    return Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        backgroundColor: AppColors.canvas,
        surfaceTintColor: Colors.transparent,
        title: Text(tr('已排好的提醒'),
            style: TextStyle(fontSize: 17, color: AppColors.ink)),
        iconTheme: IconThemeData(color: AppColors.ink),
      ),
      body: entries.isEmpty
          ? Center(
              child: Text(
                tr('还没有排上的提醒。给任务设一个时间，它就会出现在这里。'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: AppColors.inkTertiary),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              itemCount: entries.length,
              separatorBuilder: (_, __) =>
                  Divider(height: 1, color: AppColors.divider),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final at = entry.at;
                final offsetLabel = entry.offset == 0
                    ? tr('准时')
                    : tr('提前 {n} 分钟', args: {'n': '${entry.offset}'});
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.task.title.trim().isEmpty
                                  ? tr('未命名任务')
                                  : entry.task.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tr('{when} · {offset}', args: {
                                'when': _whenLabel(at),
                                'offset': offsetLabel,
                              }),
                              style: TextStyle(
                                  fontSize: 12.5, color: AppColors.inkTertiary),
                            ),
                          ],
                        ),
                      ),
                      // iOS 上没有全屏强提醒，红铃不画（见 `platform_caps.dart`）。
                      if (entry.task.strongReminder &&
                          PlatformCaps.supportsStrongReminder)
                        Icon(Icons.notifications_active_rounded,
                            size: 16, color: const Color(0xFFE5484D)),
                    ],
                  ),
                );
              },
            ),
    );
  }

  /// 「今天 09:30」「明天 08:00」——比完整日期好读。
  String _whenLabel(DateTime at) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    final diff = day.difference(today).inDays;
    final time =
        '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    if (diff == 0) return tr('今天 {time}', args: {'time': time});
    if (diff == 1) return tr('明天 {time}', args: {'time': time});
    return tr('{m}月{d}日 {time}', args: {
      'm': '${at.month}',
      'd': '${at.day}',
      'time': time,
    });
  }
}

/// 「设置背景」：折叠一块，展开后可以选图、调位置、调模糊。
///
/// 背景本身存在应用私有目录，位置与模糊存在 meta 表里——重启还在。
class _BackgroundSection extends StatefulWidget {
  const _BackgroundSection();

  @override
  State<_BackgroundSection> createState() => _BackgroundSectionState();
}

class _BackgroundSectionState extends State<_BackgroundSection> {
  bool _open = false;
  bool _busy = false;

  Future<void> _pick() async {
    setState(() => _busy = true);
    try {
      final ok = await AppBackground.instance.pickFromGallery();
      if (!mounted) return;
      if (!ok) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const BackgroundEditorPage(),
      ));
    } on Object catch (error) {
      debugPrint('pick background failed: $error');
      if (!mounted) return;
      showToast(context, tr('没能读取这张照片，换一张试试'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppBackground.instance,
      builder: (context, _) {
        final bg = AppBackground.instance;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Text(
                      tr('设置背景'),
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink),
                    ),
                    const SizedBox(width: 8),
                    if (bg.enabled)
                      Text(
                        tr('已设置'),
                        style: TextStyle(
                            fontSize: 12, color: AppColors.inkTertiary),
                      ),
                    const Spacer(),
                    Icon(
                      _open
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: AppColors.inkTertiary,
                    ),
                  ],
                ),
              ),
            ),
            if (_open) ...[
              const SizedBox(height: 4),
              Text(
                tr('选一张照片当作背景；卡片和页面会变成毛玻璃，透出这张图。'),
                style: TextStyle(
                    fontSize: 12, height: 1.5, color: AppColors.inkTertiary),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _MiniButton(
                      label: bg.enabled ? tr('换一张') : tr('从相册选择'),
                      busy: _busy,
                      onTap: _pick,
                    ),
                  ),
                  if (bg.enabled) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: _MiniButton(
                        label: tr('调整位置'),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const BackgroundEditorPage(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (bg.enabled) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      tr('背景模糊 {v}', args: {'v': bg.blur.toStringAsFixed(0)}),
                      style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                    Expanded(
                      child: Slider(
                        value: bg.blur,
                        min: 0,
                        max: 24,
                        divisions: 24,
                        activeColor: AppColors.ink,
                        onChanged: (value) => bg.setBlur(value),
                      ),
                    ),
                  ],
                ),
                // 第二个旋钮：卡片/弹窗有多「实」。
                // 模糊固定 8 —— 糊得一样，透出多少才是强弱。
                Row(
                  children: [
                    Text(
                      tr('小卡片不透明度 {v}%', args: {
                        'v': '${(bg.cardOpacity * 100).round()}',
                      }),
                      style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                    Expanded(
                      child: Slider(
                        value: bg.cardOpacity,
                        min: 0.20,
                        max: 0.90,
                        divisions: 14,
                        activeColor: AppColors.ink,
                        onChanged: (value) => bg.setCardOpacity(value),
                      ),
                    ),
                  ],
                ),
                Text(
                  tr('越小越透：30% 已经能看清背后的照片，90% 只透一点。'),
                  style:
                      TextStyle(fontSize: 11.5, color: AppColors.inkTertiary),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      tr('大卡片不透明度 {v}%', args: {
                        'v': '${(bg.largeOpacity * 100).round()}',
                      }),
                      style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                    Expanded(
                      child: Slider(
                        value: bg.largeOpacity,
                        min: 0.50,
                        max: 0.90,
                        divisions: 16,
                        activeColor: AppColors.ink,
                        onChanged: (value) => bg.setLargeOpacity(value),
                      ),
                    ),
                  ],
                ),
                Text(
                  tr('大卡片指弹窗、底部栏、快速添加；50% 以下字会看不清，所以不到更低。'),
                  style:
                      TextStyle(fontSize: 11.5, color: AppColors.inkTertiary),
                ),
                const SizedBox(height: 4),
                _MiniButton(
                  label: tr('移除背景'),
                  onTap: () async {
                    await bg.clear();
                    if (!mounted) return;
                    setState(() {});
                  },
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}

/// 设置页里的小按钮：和 _ActionRow 不同，它是一颗明确的动作。
class _MiniButton extends StatelessWidget {
  const _MiniButton(
      {required this.label, required this.onTap, this.busy = false});

  final String label;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.settingsSurfaceRaised,
      borderRadius: BorderRadius.circular(AppRadius.base),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.base),
        onTap: busy ? null : onTap,
        child: SizedBox(
          height: 38,
          child: Center(
            child: busy
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.inkTertiary),
                  )
                : Text(label,
                    style: TextStyle(fontSize: 13, color: AppColors.ink)),
          ),
        ),
      ),
    );
  }
}

/// 更新弹窗的统一内边距：标题、正文、按钮都退到这条线。
const double _updateDialogPadding = 20;

/// 更新弹窗里按钮的高度。
const double _updateDialogButtonHeight = 48;

/// 纵向排列的按钮之间留 10。
const double _updateDialogButtonGap = 10;

/// 「发现新版本」和「正在下载」共用的弹窗骨架。
///
/// 一套尺寸只写一次：内边距 20、标题 17 / w600、正文 14、次要信息 12。
/// 两个弹窗长得一样，用户就不会觉得「检查更新」和「下载」是两个应用。
class _UpdateDialogFrame extends StatelessWidget {
  const _UpdateDialogFrame({
    required this.title,
    this.body,
    this.secondary,
    required this.child,
  });

  final String title;

  /// 正文：14sp，次级墨色。
  final String? body;

  /// 次要信息：12sp，再淡一档。
  final String? secondary;

  /// 按钮区（或进度条 + 按钮）。
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.settingsSurfaceRaised,
      titlePadding: const EdgeInsets.fromLTRB(
        _updateDialogPadding,
        _updateDialogPadding,
        _updateDialogPadding,
        0,
      ),
      contentPadding: const EdgeInsets.fromLTRB(
        _updateDialogPadding,
        10,
        _updateDialogPadding,
        _updateDialogPadding,
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          height: 1.3,
          color: AppColors.ink,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (body != null) ...[
            Text(
              body!,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: AppColors.inkSecondary,
              ),
            ),
            if (secondary != null) const SizedBox(height: 6),
          ],
          if (secondary != null)
            Text(
              secondary!,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: AppColors.inkTertiary,
              ),
            ),
          const SizedBox(height: 18),
          child,
        ],
      ),
    );
  }
}

/// 更新弹窗里的一颗通栏按钮：高 48、圆角 [AppRadius.control]。
///
/// * [primary]：黑底白字，主操作（立即更新）；
/// * [text]：纯文字，最弱的一档（稍后 / 取消）；
/// * 都不是：白底描边，次操作（打开下载页）。
class _UpdateDialogAction extends StatelessWidget {
  const _UpdateDialogAction({
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.text = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool primary;
  final bool text;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(borderRadius: AppRadius.control);
    final child = Text(
      label,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: primary
            ? AppColors.onInk
            : text
                ? AppColors.inkSecondary
                : AppColors.ink,
      ),
    );
    final Widget button;
    if (text) {
      button = TextButton(
        style: TextButton.styleFrom(
          shape: shape,
          padding: EdgeInsets.zero,
        ),
        onPressed: onPressed,
        child: child,
      );
    } else if (primary) {
      button = FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.ink,
          foregroundColor: AppColors.onInk,
          shape: shape,
          padding: EdgeInsets.zero,
        ),
        onPressed: onPressed,
        child: child,
      );
    } else {
      button = OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.ink,
          backgroundColor: AppColors.settingsSurfaceRaised,
          side: BorderSide(color: AppColors.divider),
          shape: shape,
          padding: EdgeInsets.zero,
        ),
        onPressed: onPressed,
        child: child,
      );
    }
    return SizedBox(
      width: double.infinity,
      height: _updateDialogButtonHeight,
      child: button,
    );
  }
}

/// 应用内下载进度框：`正在下载 43%` + 进度条 + 「取消」。
///
/// 用 [ValueListenable] 而不是 `setState` 驱动：下载器每收到一段数据就更新
/// 一次百分比，重建范围只在这张弹窗里，不会把整个设置页跟着刷一遍。
///
/// 下载期间禁止返回键关闭（[PopScope]）：关闭弹窗的唯一方式是点「取消」，
/// 这样不会出现「框没了但文件还在后台写」的状态。
///
/// 尺寸跟「发现新版本」共用 [_UpdateDialogFrame]：内边距 20、标题 17 半粗、
/// 次要信息 12、按钮 48 高，两张弹窗切换时不会跳一下。
class UpdateProgressDialog extends StatelessWidget {
  const UpdateProgressDialog({
    super.key,
    required this.progress,
    required this.onCancel,
  });

  /// 0–100 的百分比。
  final ValueListenable<int> progress;

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: ValueListenableBuilder<int>(
        valueListenable: progress,
        builder: (context, percent, _) => _UpdateDialogFrame(
          title: tr('正在下载 {percent}%', args: {'percent': '$percent'}),
          secondary: tr('下载完成后会打开系统安装界面。'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: percent.clamp(0, 100) / 100,
                  minHeight: 6,
                  backgroundColor: AppColors.divider,
                  valueColor: AlwaysStoppedAnimation<Color>(AppColors.ink),
                ),
              ),
              const SizedBox(height: 18),
              _UpdateDialogAction(
                label: tr('取消'),
                text: true,
                onPressed: onCancel,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一组设置行：共用一张卡片、一个圆角，行与行之间用 1px 分隔线。
///
/// 圆角和「清单卡片」用的是同一个 [AppRadius.card]；卡片之间的距离固定
/// [SettingsMetrics.cardGap]，不再由每个调用方各写一个 5/8/10/12。
///
/// 底色用 [AppColors.settingsSurface]：跟随用户的「背景透明度」设置，
/// 但不会低于 [AppColors.settingsMinAlpha]（0.82）——设置页以文字为主，
/// 再透下去字就压在照片上了。卡片里的正文颜色同时走
/// [AppColors.settingsInk] / [AppColors.settingsInkSecondary]，有背景图时
/// 对比度更高。
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    required this.children,
    this.margin = const EdgeInsets.only(bottom: SettingsMetrics.cardGap),
  });

  final List<Widget> children;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.settingsSurface,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// 设置页的一行。
///
/// 尺寸规则集中在 [SettingsMetrics]：高 56、图标 22×22、左内边距 16、
/// 图标与标题间距 12、右箭头 16×16 且距右 16。展开内容左边缘与图标左边缘
/// 对齐（16），不会缩进到标题下面。
///
/// * [expandable] = true：右侧是可旋转的下箭头，点开显示 [child]；
/// * 只有 [onTap]：右侧是 `>`，点一下去另一个页面；
/// * 两个都没有：纯信息行。
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.icon,
    this.summary,
    this.expandable = false,
    this.expanded = false,
    this.onTap,
    this.child,
    this.showDivider = true,
    this.trailingBadge,
  });

  final String title;
  final String? icon;
  final String? summary;
  final bool expandable;
  final bool expanded;
  final VoidCallback? onTap;
  final Widget? child;

  /// 箭头左边的小挂件（目前只有「有新版本」的红点）。
  ///
  /// 挂在**最右侧箭头**的左边：用户扫一眼卡片右边就知道有没有新版本，
  /// 不用点进去才发现。
  final Widget? trailingBadge;

  /// 组内第一行传 false：不要在卡片顶端再画一条线。
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final body = expandable && expanded ? child : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showDivider)
          Divider(
            height: 1,
            thickness: 1,
            indent: SettingsMetrics.rowPadding,
            endIndent: SettingsMetrics.rowPadding,
            color: AppColors.divider,
          ),
        Semantics(
          button: onTap != null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: SizedBox(
              height: SettingsMetrics.rowHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: SettingsMetrics.rowPadding),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      SizedBox(
                        width: SettingsMetrics.iconSize,
                        height: SettingsMetrics.iconSize,
                        child: AppIcon(icon!,
                            size: SettingsMetrics.iconSize,
                            color: AppColors.ink),
                      ),
                      const SizedBox(width: SettingsMetrics.iconGap),
                    ],
                    Expanded(
                      // 标题和右侧的值同处一块「可伸缩区域」：整块占满图标与
                      // 箭头之间的宽度，箭头才会稳定贴在卡片右边缘（只给
                      // 摘要一个 loose 的 Flexible，剩余空白会留在箭头右边，
                      // 箭头就参差了 6–7px）。
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: AppText.cardTitle
                                  .copyWith(color: AppColors.settingsInk),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (summary != null) ...[
                            const SizedBox(width: AppGap.gapSm),
                            // 摘要也得能缩：英文下「Recognise after copying」比
                            // 中文长一倍，不给 Flexible 就会撑爆这一行。
                            Flexible(
                              child: Text(
                                summary!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.cardMeta.copyWith(
                                    color: AppColors.settingsInkSecondary),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (trailingBadge != null) ...[
                      trailingBadge!,
                      const SizedBox(width: 8),
                    ],
                    _trailing(),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (expandable)
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: body != null
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(
                      SettingsMetrics.rowPadding,
                      0,
                      SettingsMetrics.rowPadding,
                      SettingsMetrics.contentBottom,
                    ),
                    child: body,
                  )
                : const SizedBox(width: double.infinity),
          ),
      ],
    );
  }

  Widget _trailing() {
    if (expandable) {
      return AnimatedRotation(
        turns: expanded ? 0.5 : 0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        child: SizedBox(
          width: SettingsMetrics.trailingIconSize,
          height: SettingsMetrics.trailingIconSize,
          child: Icon(
            Icons.expand_more_rounded,
            size: SettingsMetrics.trailingIconSize,
            color: AppColors.inkTertiary,
          ),
        ),
      );
    }
    if (onTap != null) {
      return SizedBox(
        width: SettingsMetrics.trailingIconSize,
        height: SettingsMetrics.trailingIconSize,
        child: Icon(
          Icons.arrow_forward_ios_rounded,
          size: SettingsMetrics.trailingIconSize,
          color: AppColors.inkTertiary,
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// 「关于」那一行箭头左边的小红点：有新版本时亮一下。
///
/// 直径 8、和右边箭头之间留 8 的空当——够小，不抢「关于」这两个字的视线；
/// 又够显眼，扫一眼卡片右下角就能看见。
class _NewVersionDot extends StatelessWidget {
  const _NewVersionDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('settings_new_version_dot'),
      width: 8,
      height: 8,
      decoration: const BoxDecoration(
        color: Color(0xFFE5484D),
        shape: BoxShape.circle,
      ),
    );
  }
}

/// 「我的数据」里的一行统计。
class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value});

  final String label;

  /// 数字或文字都可以，比如版本号。
  final Object value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Text(label,
              style: AppText.cardMeta
                  .copyWith(color: AppColors.settingsInkSecondary)),
          const Spacer(),
          Text(
            '$value',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: AppColors.settingsInk,
            ),
          ),
        ],
      ),
    );
  }
}

/// 白底圆角 14 的输入框，用于 WebDAV 配置。
class _WhiteField extends StatelessWidget {
  const _WhiteField({
    required this.controller,
    required this.hint,
    required this.keyboardType,
    required this.textInputAction,
    this.obscureText = false,
    this.trailing = const [],
  });

  final TextEditingController controller;
  final String hint;
  final TextInputType keyboardType;
  final TextInputAction textInputAction;
  final bool obscureText;

  /// 输入框右侧的按钮（显示 / 复制）。
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      padding: EdgeInsets.only(left: 14, right: trailing.isEmpty ? 14 : 4),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: AppColors.settingsSurfaceRaised,
        borderRadius: AppRadius.card,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              keyboardType: keyboardType,
              textInputAction: textInputAction,
              obscureText: obscureText,
              autocorrect: false,
              enableSuggestions: !obscureText,
              style: TextStyle(fontSize: 15, color: AppColors.ink),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle:
                    TextStyle(fontSize: 15, color: AppColors.inkTertiary),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// 黑底白字的主按钮。
class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          Haptics.medium();
          onPressed();
        },
        child: Container(
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.ink,
            borderRadius: AppRadius.card,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              // 黑底上的字必须是实色：以前用 surfaceRaised，开了背景图后
              // 它带透明度，主按钮的字会跟着变淡。
              color: AppColors.onInk,
            ),
          ),
        ),
      ),
    );
  }
}

/// 白底描边的次要按钮。
class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({
    required this.label,
    required this.onPressed,
  });

  final String label;

  /// 为空表示这个按钮暂时不可用（比如正在生成同步密钥）。
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled
            ? () {
                Haptics.medium();
                onPressed!();
              }
            : null,
        child: Container(
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.settingsSurfaceRaised,
            borderRadius: AppRadius.card,
            border: Border.all(color: AppColors.divider),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: enabled ? AppColors.ink : AppColors.inkTertiary,
            ),
          ),
        ),
      ),
    );
  }
}

/// 一行开关：左边标题和说明，右边一个开关。
/// 开关行：标题 + 开关。行间统一 5px。
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    // 展开内容里的开关行：和标题行同高 56、同一个左边线（内容区本身已经有
    // 16 的左内边距），不再给每一行套一张小卡片。
    return SizedBox(
      height: SettingsMetrics.rowHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14.5, color: AppColors.ink),
            ),
          ),
          Switch(
            value: value,
            onChanged: (next) {
              Haptics.select();
              onChanged(next);
            },
          ),
        ],
      ),
    );
  }
}

/// 「添加方式」里的一个选项：一行字，选中的右边画一个对勾。
///
/// 和「语言」那张卡用的是同一种写法（点一行就切，不做分段控件）——
/// 两个选项用分段控件会挤成两半，还得再解释每半边是什么意思。
class _AiModeRow extends StatelessWidget {
  const _AiModeRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: SettingsMetrics.rowHeight,
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(fontSize: 15, color: AppColors.ink),
              ),
            ),
            if (selected)
              Icon(
                Icons.check_rounded,
                size: SettingsMetrics.trailingIconSize,
                color: AppColors.ink,
              ),
          ],
        ),
      ),
    );
  }
}

/// 危险操作按钮：一行说明加一个红色的按钮。
class _DangerButton extends StatelessWidget {
  const _DangerButton({
    required this.label,
    required this.hint,
    required this.onPressed,
  });

  final String label;
  final String hint;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.settingsSurfaceRaised,
        borderRadius: AppRadius.card,
        border:
            Border.all(color: AppColors.overdueMark.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hint,
            style: TextStyle(
                fontSize: 12.5, height: 1.4, color: AppColors.inkSecondary),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Semantics(
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Haptics.medium();
                  onPressed();
                },
                child: Container(
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.overdueMark.withValues(alpha: 0.12),
                    borderRadius: AppRadius.card,
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.overdueMark,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 自定义分段控件：白色轨道，选中项是黑底白字胶囊。
class _SegmentedControl extends StatelessWidget {
  const _SegmentedControl({
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<String> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.settingsSurfaceRaised,
        // 分段控件跟卡片/底栏用同一套系统圆角，不再写死 999。
        borderRadius: AppRadius.control,
      ),
      child: Row(
        children: [
          for (final option in options)
            Expanded(
              child: Semantics(
                button: true,
                selected: option == value,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Haptics.select();
                    if (option == value) return;
                    onChanged(option);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color:
                          option == value ? AppColors.ink : Colors.transparent,
                      borderRadius: AppRadius.control,
                    ),
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight:
                            option == value ? FontWeight.w600 : FontWeight.w400,
                        color: option == value
                            ? AppColors.onInk
                            : AppColors.inkSecondary,
                      ),
                      child: Text(
                        option,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.label,
    required this.allowed,
    this.allowedLabel = '',
    this.deniedLabel = '',
  });

  final String label;
  final bool allowed;
  final String allowedLabel;
  final String deniedLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppColors.settingsSurfaceRaised,
        borderRadius: AppRadius.card,
      ),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 14, color: AppColors.ink),
          ),
          const Spacer(),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: allowed ? AppColors.ink : AppColors.inkTertiary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            allowed ? allowedLabel : deniedLabel,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: allowed ? FontWeight.w600 : FontWeight.w400,
              color: allowed ? AppColors.ink : AppColors.inkSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// 使用手册正文。
///
/// 按「要做哪件事」分节，而不是按功能名罗列：用户遇到问题时先想的是场景。
/// 每一步都给具体位置，不写「在设置里调整」这种等于没说的话。
const String _manualText = r"""
RemindSync 使用手册
适用版本：手机 1.8.x / 电脑 1.3.x
最后更新：2026-10-22
本文适用于两端全部功能；标「电脑」或「手机」的步骤仅在该端存在。

一、添加任务
1. 手机：点首页右下角的 ＋，在输入框里打一句话即可保存。
   说「明天下午三点提醒我交方案」，会自动识别出时间、提醒和标题。
2. 输入框下方的工具可以细调：清单、提醒、重复、时间、展开编辑。
3. 电脑：顶栏 ＋ 或快捷键 Ctrl+Shift+K 唤起快速添加。
4. 从剪贴板识别：复制一段文字（如「今晚八点拿快递」或多行聊天记录），
   回到应用时会询问是否建任务；在 设置 → 权限 里开启「无障碍服务」后，在别的
   应用里复制也会弹一张快捷卡。多行文字第一行当标题、其余进备注；
   没有具体时间也能建，提醒默认一小时后，卡片上可改。
5. AI 智能录入（可选，默认关闭）：在 设置 → AI 智能录入 里把「添加方式」切到
   「AI 智能录入」，填好接口地址、API 密钥和模型名（任何 OpenAI 兼容协议的服务
   都行），点「保存」，可以再点「测试连接」验一下。此后点 ＋ 换成一张「智能录入」
   面板，**面板一打开就开始录音**（下面有波形在动），不用再点一下；说完点一下
   那个圆钮停下。也可以选图片、选文件或直接打字，文字文件的内容会自动并进正文。
   点「识别成清单」后 AI 把内容拆成若干条，先弹一张验收页——逐条看过、改过、
   勾掉不要的，点「添加 N 条」才真正写进清单。
6. 接口地址和密钥只存在这台手机上，不会同步到网盘，换设备要自己再填一次。
   语音优先用本机识别（界面标注「本机识别，不联网」）；只能用系统识别时，
   音频可能由系统语音服务处理，界面会如实标注。

二、完成、编辑、删除
1. 手机：点卡片左侧的圆圈打勾即完成；点卡片正文进入编辑。
2. 电脑：卡片右侧是圆角方形对钩，点一下完成；鼠标悬停会出现编辑与删除按钮。
   已完成的条目会在标题上划线，颜色也比未完成的淡。
3. 删除不可撤销，但已完成的任务可以在「已完成」里找回。

三、清单
1. 设置 → 清单 → 新建清单；电脑端在清单页右上角「新建清单」。
2. 每条任务属于一个清单，清单名会随任务一起同步到另一端。
3. 今日页顺序：逾期 → 今天 → 近三日；清单页顺序：逾期 → 近七日 → 其余。

四、提醒
1. 编辑任务时在「提醒」下拉里选提前量（准点 / 提前 5 分 / 提前 1 小时…）；
   也可以直接在右侧填任意分钟数后点「添加」。一条任务可以有多个提醒。
2. 强提醒会亮屏并全屏弹出，适合必须看见的事。
3. 提醒由系统闹钟承载，杀掉应用也会响；但若系统限制了「闹钟和提醒」权限，
   时间会不准。到 系统设置 → 应用 → RemindSync → 闹钟和提醒 里允许。
4. 国产系统还需：允许自启动、电池不限制、在最近任务里锁定，否则清后台后
   不会响。设置 → 权限 里能看到这九项权限的实时状态；设置 → 通知 里有
   「测试通知」可以当场验证。

五、同步
1. 设置 → 同步：填设备名称、同步密钥，再填网盘地址、账号、应用密码。
2. 另一端填**同一个同步密钥**即可互通。数据在离开设备前已加密，
   网盘服务商看不到任务内容。
3. 频率：本机改动后约 1.5 秒推送；对方最长 1 分钟内拉到。
   网盘限流（如坚果云 503）时会自动停五分钟再试。
4. 每台设备的名称就是「正在同步的设备」里那一行；删除记录不会撤销钥匙。

六、外观
1. 设置 → 主题：浅色 / 深色 / 跟随系统。选浅色或深色后不再跟系统变；
   选跟随系统则随系统设置即时切换。选择会被记住。
2. 设置 → 圆角：滑块 0–20，默认 8；「恢复默认」一键回到 8。

七、桌面小组件（Android）
1. 长按桌面 → 小组件 → RemindSync，可选 1×4 / 2×2 / 4×2 / 4×4。
2. 1×4 显示最近一件事；2×2 上面一条清单 + 两个数字（逾期 / 今天待完成）；
   4×4 显示最近逾期 + 今天统计 + 最近三条。
3. 数据变化后组件自动刷新；系统也保证至少每 30 分钟刷新一次。

八、备份与迁移
1. 设置 → 关于 → 导出，会把全部任务导出为 JSON 文本，可复制保存。
2. 换设备时，填同一个同步密钥并同步一次，比导入导出更省事。

九、常见问题
1. 提醒晚了两三分钟：系统没给「闹钟和提醒」权限，非精确闹钟会被攒着发。
2. 两边都显示已同步却互相看不见：确认两端**同步密钥是否同一个**，
   以及网盘目录是否都指向 dav/remindsync。
3. 小组件显示「打开一次 RemindSync」：说明数据还没写进快照，打开应用几秒即可。
4. 清单名显示成「收件箱」：另一端只同步了内部 id，等它补齐清单名后会自动变回来。
""";

/// 一行颜色选择：左边是档位名，右边是八个可选色块 + 当前值。
class _ColorRow extends StatelessWidget {
  const _ColorRow({
    required this.label,
    required this.value,
    required this.onPick,
  });

  final String label;
  final Color value;
  final ValueChanged<Color> onPick;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
          for (final color in PriorityColors.palette)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onPick(color),
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: color.toARGB32() == value.toARGB32()
                        ? Border.all(color: AppColors.ink, width: 2.5)
                        : null,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「恢复默认」图标（Mage Icons：循环箭头）。
const String _iconReset =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><g fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.5"><path d="M19.75 6.75h-12a4 4 0 0 0-4 4v2m16-1v2a4 4 0 0 1-4 4h-12"/><path d="m16.75 9.75l3-3l-3-3m-10 11l-3 3l3 3"/></g></svg>';

/// 「关于」里的一行跳转：和 `_AboutFold` 同样的行高与字重，
/// 但箭头朝右——点开的是独立页面（或触发一次动作），不是就地展开。
///
/// 图标、间距、箭头尺寸都取 [SettingsMetrics]；左右内边距由外层展开内容
/// 统一给出（16），所以这里不再自己加 Padding，否则会缩进到 32。
class _AboutLink extends StatelessWidget {
  const _AboutLink({
    required this.title,
    required this.onTap,
    this.icon,
    this.busy = false,
  });

  final String title;

  /// 行首图标（Mage 图标集），尺寸固定 [SettingsMetrics.iconSize]。
  final String? icon;

  final VoidCallback onTap;

  /// 正在跑（例如检查更新）：用一个小转圈代替右箭头，点了也不会重复触发。
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: busy ? null : onTap,
      child: SizedBox(
        height: SettingsMetrics.rowHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (icon != null) ...[
              SizedBox(
                width: SettingsMetrics.iconSize,
                height: SettingsMetrics.iconSize,
                child: AppIcon(icon!,
                    size: SettingsMetrics.iconSize, color: AppColors.ink),
              ),
              const SizedBox(width: SettingsMetrics.iconGap),
            ],
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink),
              ),
            ),
            if (busy)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.inkSecondary,
                ),
              )
            else
              SizedBox(
                width: SettingsMetrics.trailingIconSize,
                height: SettingsMetrics.trailingIconSize,
                child: Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: SettingsMetrics.trailingIconSize,
                  color: AppColors.inkTertiary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 「关于」里的可折叠子模块：一行标题 + 箭头，点开才显示内容。
///
/// 和设置页其它行共用 [SettingsMetrics] 的尺寸；展开内容不再左右缩进，
/// 左边缘与图标左边缘齐平（16）。
class _AboutFold extends StatelessWidget {
  const _AboutFold({
    required this.title,
    required this.expanded,
    required this.onTap,
    required this.child,
    this.icon,
    this.danger = false,
  });

  final String title;

  /// 子模块图标（Mage 图标集），尺寸固定 [SettingsMetrics.iconSize]。
  final String? icon;

  /// 危险操作：整行用次级墨色，视觉上比「设备名称 / 安全」弱一档。
  final bool danger;

  final bool expanded;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ink = danger ? AppColors.inkSecondary : AppColors.ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              Haptics.select();
              onTap();
            },
            child: SizedBox(
              height: SettingsMetrics.rowHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    SizedBox(
                      width: SettingsMetrics.iconSize,
                      height: SettingsMetrics.iconSize,
                      child: AppIcon(icon!,
                          size: SettingsMetrics.iconSize, color: ink),
                    ),
                    const SizedBox(width: SettingsMetrics.iconGap),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: ink),
                    ),
                  ),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: SizedBox(
                      width: SettingsMetrics.trailingIconSize,
                      height: SettingsMetrics.trailingIconSize,
                      child: Icon(
                        Icons.expand_more_rounded,
                        size: SettingsMetrics.trailingIconSize,
                        color: AppColors.inkTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedCrossFade(
          firstChild: const SizedBox(width: double.infinity),
          secondChild: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: child,
          ),
          crossFadeState:
              expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
          duration: const Duration(milliseconds: 200),
        ),
      ],
    );
  }
}

/// 设置里的一行：左边标题，右边当前值 + 箭头。
class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.label, this.value, this.onTap});

  final String label;
  final String? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap == null
          ? null
          : () {
              Haptics.select();
              onTap!();
            },
      child: SizedBox(
        height: SettingsMetrics.rowHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14.5, color: AppColors.ink),
              ),
            ),
            if (value != null) ...[
              Text(value!,
                  style:
                      TextStyle(fontSize: 13.5, color: AppColors.inkSecondary)),
              const SizedBox(width: 8),
            ],
            if (onTap != null)
              SizedBox(
                width: SettingsMetrics.trailingIconSize,
                height: SettingsMetrics.trailingIconSize,
                child: Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: SettingsMetrics.trailingIconSize,
                  color: AppColors.inkTertiary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 「测试某某」这一行：左侧标题，右侧一颗小胶囊按钮。
class _TestRow extends StatelessWidget {
  const _TestRow({required this.label, required this.onTest});

  final String label;
  final VoidCallback onTest;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Haptics.select();
        onTest();
      },
      child: SizedBox(
        height: SettingsMetrics.rowHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14.5, color: AppColors.ink),
              ),
            ),
            Container(
              width: 66,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.ink,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                tr('测试'),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  // 压在 ink 色块上：必须用 onInk，canvas 在玻璃模式下是透明的。
                  color: AppColors.onInk,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「支持作者」：一张图，两个收款码。默认收起，点开才看得到。
class _SupportBody extends StatelessWidget {
  const _SupportBody();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('这个应用是个人作品：没有订阅、没有广告、数据也只存在你自己的网盘里。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.6, color: AppColors.inkTertiary),
        ),
        const SizedBox(height: 10),
        // 收款码图片本身是白底。卡片默认是灰底，图贴上去会看到一圈灰色的边。
        // 这一层把图片垫在纯白（深色模式用抬升色）上，和图片背景连成一片；
        // 内边距只留 6dp，不让白边显得比图还宽。
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppColors.isDark
                ? AppColors.settingsSurfaceRaised
                : const Color(0xFFFFFFFF),
            borderRadius: AppRadius.card,
            border: Border.all(color: AppColors.surfaceBorder),
          ),
          child: ClipRRect(
            borderRadius: AppRadius.card,
            child: Image.asset(
              'assets/support/support.png',
              width: double.infinity,
              fit: BoxFit.fitWidth,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          tr('左边微信、右边支付宝，随缘就好。'),
          style: TextStyle(
              fontSize: 12.5, height: 1.6, color: AppColors.inkTertiary),
        ),
      ],
    );
  }
}

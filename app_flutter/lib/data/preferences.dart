import 'dart:convert';
import 'dart:ui';

import 'package:shared_preferences/shared_preferences.dart';

import '../ui/theme.dart';

/// 「加号」点开之后走哪条路。
enum AddMode {
  /// 现在这种：一句话建一条任务，手写。
  manual,

  /// AI 智能录入：说一段 / 拍张照 / 丢个文件，AI 拆成清单，确认后加入。
  ai,
}

/// 应用里那些「改了立刻生效」的偏好。
///
/// 放在一个全局对象里，而不是层层往下传：这些设置在各个页面都要用（卡片、
/// 日历、粒子），传起来既啰嗦又容易漏掉一处。
class AppPrefs {
  AppPrefs._();

  // —— 外观的出厂默认值 ——
  //
  // 这几个常量有两层用途：新装应用时的初始值，以及试用到期后「回到默认外观」
  // 时生效的那一套（见 `data/appearance_access.dart`）。放在一处，避免两套默认
  // 值慢慢走偏。
  static const bool defaultMotionEnabled = true;
  static const bool defaultCompact = false;
  static const double defaultRadius = 16;
  static const bool defaultFloatingTabBar = false;
  static const double defaultFloatingBarRadius = 24;

  /// 圆角滑块的取值范围。
  ///
  /// 下限是 8：0 和 4 出来的是一张方方正正的卡片，在圆角矩形为主的界面里
  /// 看着像「没画完」，不是一种风格。上限 32：再大卡片就变成胶囊，标题和
  /// 时间挤在圆弧里，字反而不好读。中间这一段才是真正好看的那一段。
  static const double minRadius = 8;

  /// 桌面小组件的样式：`system` / `light` / `dark` / `glass`。
  ///
  /// 这些值同时写一份到 shared_preferences，原生小组件（Kotlin）直接读；
  /// 这样调样式时只需要 refresh，不用重新推一遍任务快照。
  static String widgetBackground = 'system';

  /// 磨砂程度 10–90（只对 `glass` 背景生效）。原生侧映射到半透明卡片底色。
  static int widgetFrost = 70;

  /// 小组件卡片左侧的优先级色条是否显示。
  static bool widgetShowPriority = true;

  /// 桌面小组件圆角：12 / 18 / 26 dp。1×4 保持原样，不受它影响。
  static const int widgetRadiusMin = 8;
  static const int widgetRadiusMax = 24;
  static int widgetRadius = 18;
  static const double maxRadius = 22;

  /// 悬浮底部栏的圆角范围。
  ///
  /// 下限 16：再小就接近方角，那一圈玻璃胶囊要靠足够圆的弧才看得出是「胶囊」。
  /// 上限 28：胶囊高 52，圆角超过 26 就开始像一只两头切平的长条，
  /// 26–28 已经是「最圆」的那一档。
  static const double minFloatingBarRadius = 16;
  static const double maxFloatingBarRadius = 28;

  /// 动画效果。关掉之后粒子、弹跳这些花活都不做，界面变成纯静态。
  ///
  /// 这里是**存储值**：用户选的，永远不动。界面要读生效值（授权降级后是
  /// 默认值），见 `AppearanceAccess.motionEnabled`。
  static bool motionEnabled = defaultMotionEnabled;

  /// 每周从周一开始还是周日开始。
  static bool weekStartsOnMonday = true;

  /// 紧凑模式：卡片上下留白更小，一屏能多看几条。
  ///
  /// **存储值**；生效值见 `AppearanceAccess.compact`。
  static bool compact = defaultCompact;

  /// 圆角基准值（dp）。默认 16，用户可以在设置里调。
  ///
  /// **存储值**；生效值见 `AppearanceAccess.radius` / [AppRadius.base]。
  static double radius = defaultRadius;

  /// 「点击卡片完成」：默认**关**，关着的时候只有左右滑动能改完成状态。
  ///
  /// **存储值**；生效值见 `AppearanceAccess.tapToComplete`（试用到期回默认关）。
  /// 会随 `appearance_sync` 一起同步。
  static const bool defaultTapToComplete = false;
  static bool tapToComplete = defaultTapToComplete;

  /// 保存「点击卡片完成」开关。
  static Future<void> setTapToComplete(bool value) async {
    tapToComplete = value;
    await _save('tap_to_complete', value);
  }

  /// 允许横屏。默认关（竖屏阅读更顺），开了之后应用会跟随手机方向转动。
  static bool allowLandscape = false;

  /// 底部栏样式：true = 悬浮（胶囊 + 独立圆形加号），false = 通栏（默认）。
  ///
  /// **存储值**；生效值见 `AppearanceAccess.floatingTabBar`。
  static bool floatingTabBar = defaultFloatingTabBar;

  /// 悬浮底部栏的圆角：8–28dp，用户在设置里调，本地保存。
  ///
  /// **存储值**；生效值见 `AppearanceAccess.floatingBarRadius`。
  static double floatingBarRadius = defaultFloatingBarRadius;

  /// 震动反馈：按钮、下拉、滑动等操作是否触发触觉反馈。
  static bool hapticsEnabled = true;

  /// 「根据用户复制来添加」：无障碍服务识别「复制」这个动作。
  ///
  /// 以前这里还有 `clipSourceInput`（识别输入框）和 `clipSourceScreen`
  /// （识别屏幕）两个开关，连同原生侧的 `src_input` / `src_screen` 分支一起
  /// 删掉了：微信这类自绘输入框根本不上报输入事件，而扫整屏文字误报多、还
  /// 费电。现在只认「复制」这一件事。
  static bool clipSourceCopy = true;

  static Future<void> setClipSourceCopy(bool value) async {
    clipSourceCopy = value;
    await _save('clip_src_copy', value);
  }

  /// 手机边缘的悬浮快捷按钮：默认关，开启后需要悬浮窗权限。
  static bool quickButtonEnabled = false;
  static bool quickButtonPriorityColor = false;

  /// 到期前 10 分钟让便签伸出显示标题和时间；默认开。
  static bool quickButtonPeekEnabled = true;

  /// 首页时间轴功能：默认开启；长按左下角清单按钮进入/退出。
  static bool calendarTimelineEnabled = true;

  /// 首页当前是否停在时间轴形态；默认开启，长按清单按钮切换后跨重启保留。
  static bool homeTimelineActive = true;

  /// 已经点过提醒、用户自己明白的逾期条目键（taskId|dueMillis）。
  static Set<String> overdueAcknowledged = <String>{};

  /// 出厂提醒提前量：准点、5 分钟、10 分钟、30 分钟、1 小时、1 天、1 周、1 个月。
  static const List<int> defaultReminderPresetMinutes = <int>[
    0,
    5,
    10,
    30,
    60,
    1440,
    10080,
    43200,
  ];

  /// 新任务默认提前多少分钟提醒（预装 5 分钟）。
  static int defaultReminderMinutes = 5;

  /// 提醒面板里可以勾选的提前量；用户可以在设置里追加。
  static List<int> reminderPresets = List<int>.of(defaultReminderPresetMinutes);

  static Future<void> setQuickButtonEnabled(bool value) async {
    quickButtonEnabled = value;
    await _save('quick_button_enabled', value);
  }

  static Future<void> setQuickButtonPriorityColor(bool value) async {
    quickButtonPriorityColor = value;
    await _save('quick_button_priority', value);
  }

  static Future<void> setQuickButtonPeekEnabled(bool value) async {
    quickButtonPeekEnabled = value;
    await _save('quick_button_peek', value);
  }

  static Future<void> setCalendarTimelineEnabled(bool value) async {
    calendarTimelineEnabled = value;
    await _save('calendar_timeline_enabled', value);
  }

  static Future<void> setHomeTimelineActive(bool value) async {
    homeTimelineActive = value;
    await _save('home_timeline_active', value);
  }

  /// 时间轴功能开关和当前是否停在时间轴，必须在数据库打开后再读。
  /// 启动早期 [load] 走 shared_preferences，拿不到数据库里的值。
  static Future<void> loadTimelineMode() async {
    final feature = await PrefsBackend.read('calendar_timeline_enabled');
    calendarTimelineEnabled = feature == null ? true : feature == '1';
    final active = await PrefsBackend.read('home_timeline_active');
    // 之前没写过这个键：功能开着就按新默认直接进时间轴；写过的以用户为准。
    homeTimelineActive =
        active == null ? calendarTimelineEnabled : active == '1';
  }

  /// 读回已经点过的逾期提醒（也必须等数据库打开后再读）。
  static Future<void> loadOverdueAcknowledged() async {
    final raw = await PrefsBackend.read('overdue_ack');
    if (raw == null || raw.isEmpty) {
      overdueAcknowledged = <String>{};
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        overdueAcknowledged = {
          for (final item in decoded)
            if (item is String && item.isNotEmpty) item,
        };
      }
    } catch (_) {
      overdueAcknowledged = <String>{};
    }
  }

  static bool isOverdueAcknowledged(String key) =>
      overdueAcknowledged.contains(key);

  static Future<void> acknowledgeOverdue(String key) async {
    overdueAcknowledged.add(key);
    await PrefsBackend.write(
        'overdue_ack', jsonEncode(overdueAcknowledged.toList()));
  }

  static List<int> normalizeReminderPresets(Iterable<int> values) {
    final unique = <int>{};
    for (final value in values) {
      if (value >= 0 && value <= 10 * 365 * 24 * 60) unique.add(value);
    }
    // 默认项永远是默认项：旧版本用户升级后自动补齐新增的默认提前量。
    unique.addAll(defaultReminderPresetMinutes);
    final out = unique.toList()..sort();
    return out;
  }

  static Future<void> setDefaultReminderMinutes(int value) async {
    defaultReminderMinutes = value < 0 ? 0 : value;
    await PrefsBackend.write('default_reminder_minutes', '$value');
  }

  static Future<void> setReminderPresets(Iterable<int> values) async {
    reminderPresets = normalizeReminderPresets(values);
    await PrefsBackend.write('reminder_presets', jsonEncode(reminderPresets));
  }

  static Future<void> loadReminderSettings() async {
    final rawDefault = await PrefsBackend.read('default_reminder_minutes');
    final parsedDefault = int.tryParse(rawDefault ?? '');
    if (parsedDefault != null && parsedDefault >= 0) {
      defaultReminderMinutes = parsedDefault;
    }
    final rawPresets = await PrefsBackend.read('reminder_presets');
    if (rawPresets != null && rawPresets.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPresets);
        if (decoded is List) {
          reminderPresets = normalizeReminderPresets(
            decoded.whereType<num>().map((value) => value.toInt()),
          );
        }
      } on Object {
        // 旧数据坏掉就回退到出厂那六个，不让设置页打不开。
      }
    }
    // 默认值不在列表里（例如用户清掉了自定义项）就补回去，避免选不回来。
    if (!reminderPresets.contains(defaultReminderMinutes)) {
      reminderPresets.add(defaultReminderMinutes);
      reminderPresets.sort();
    }
  }

  /// 从剪贴板识别任务并弹快捷添加卡：默认开，用户可以在设置里关掉。
  static bool clipboardQuickAdd = true;

  /// 「加号」点开之后走哪条路。
  ///
  /// [AddMode.manual] 是现在这种：一句话建一条任务，手写。
  /// [AddMode.ai] 是智能录入：说一段或拍张照，AI 拆成清单，确认后加入。
  ///
  /// 默认手动：老用户点「+」还是那张熟悉的纸，什么都没变。想用 AI 的人自己去
  /// 设置里切一下。
  static AddMode addMode = AddMode.manual;

  /// 切换「加号」的两种模式。
  static Future<void> setAddMode(AddMode value) async {
    addMode = value;
    // 存的是字符串，不是开关：`_save` 只收 bool，这里直接走 PrefsBackend。
    await PrefsBackend.write('add_mode', _addModeValues[value] ?? 'manual');
  }

  /// 启动时读一次「加号」的模式。
  static Future<AddMode> loadAddMode() async {
    final raw = await PrefsBackend.read('add_mode');
    addMode = _addModeFrom(raw);
    return addMode;
  }

  static const Map<AddMode, String> _addModeValues = {
    AddMode.manual: 'manual',
    AddMode.ai: 'ai',
  };

  static AddMode _addModeFrom(String? raw) {
    return raw == _addModeValues[AddMode.ai] ? AddMode.ai : AddMode.manual;
  }

  /// 「轻量检查」的诊断信息：上一次检查是什么时候、查出了什么。
  ///
  /// 同步面板上那三行（上次检查 / 上次成功同步 / 本轮检查间隔）就是从这里来的。
  /// 存在偏好里而不是只放内存：进程被系统杀掉之后重开，用户仍然看得到
  /// 「上次检查是 40 分钟前」——「8 分钟检查到底跑没跑」只有这一个证据。
  ///
  /// 以前这里放的是「及时同步」开关（`timely_sync`）。那个开关已经删掉：检查
  /// 永远开着，用户关不掉。**旧的 `timely_sync=0` 不再读**，一台关过它的设备
  /// 升级之后不会继续「一声不吭地不同步」。
  static DateTime? lastCheckAt;

  /// 上一次检查的结果，存 [SyncCheckResult] 的枚举名（`unchanged` / `changed` /
  /// `changedFailed` / `error` / `noData`）。空串 = 还没查过。
  static String lastCheckResult = '';

  /// 上次成功同步之后网盘索引的指纹（`ManifestMark.digest`）。
  ///
  /// 冷启动时灌回调度器：什么都没变的话，第一次检查只发一个 GET 就结束，
  /// 而不是「不知道基线 → 当成变了」→ 每次打开应用都跑一轮完整同步。
  static String lastManifestMark = '';

  /// 限流冷却到什么时候（持久化）。
  ///
  /// 以前冷却只在内存里：进程被杀 / 用户重新打开应用就清零，于是每次打开
  /// 都立刻再撞一次 503，网盘还在限流窗口里就越撞越久。现在连冷却截止时间
  /// 和连续限流次数一起落盘，重开应用也会先等到时间。
  static DateTime? syncCooldownUntil;

  /// 连续撞限流的次数（用于 30 → 60 → 120 分钟退避，成功一轮清零）。
  static int syncRateLimitStreak = 0;

  /// 读回轻量检查的诊断信息。
  static Future<void> loadCheckDiagnostics() async {
    try {
      final at = await PrefsBackend.read('last_check_at');
      lastCheckAt = at == null ? null : DateTime.tryParse(at);
      lastCheckResult = await PrefsBackend.read('last_check_result') ?? '';
      lastManifestMark = await PrefsBackend.read('last_manifest_mark') ?? '';
      final cooldown = await PrefsBackend.read('sync_cooldown_until');
      syncCooldownUntil = cooldown == null || cooldown.isEmpty
          ? null
          : DateTime.tryParse(cooldown);
      final streak = await PrefsBackend.read('sync_rate_limit_streak');
      syncRateLimitStreak = int.tryParse(streak ?? '') ?? 0;
    } catch (_) {
      // 读不到就当作「还没检查过」：诊断信息不该影响启动。
    }
  }

  /// 记下一次检查的结果（时间和结果一起落盘）。
  static Future<void> noteCheck(DateTime at, String result) async {
    lastCheckAt = at;
    lastCheckResult = result;
    await PrefsBackend.write('last_check_at', at.toIso8601String());
    await PrefsBackend.write('last_check_result', result);
  }

  /// 记下这一轮之后网盘索引的指纹。
  static Future<void> noteManifestMark(String digest) async {
    lastManifestMark = digest;
    await PrefsBackend.write('last_manifest_mark', digest);
  }

  /// 持久化限流冷却（重开应用不再立刻重撞 503）。
  static Future<void> saveSyncCooldown(DateTime? until, int streak) async {
    syncCooldownUntil = until;
    syncRateLimitStreak = streak;
    await PrefsBackend.write(
      'sync_cooldown_until',
      until?.toIso8601String() ?? '',
    );
    await PrefsBackend.write('sync_rate_limit_streak', '$streak');
  }

  /// 保存剪贴板快捷添加开关。
  static Future<void> setClipboardQuickAdd(bool value) async {
    clipboardQuickAdd = value;
    await _save('clipboard_quick_add', value);
  }

  /// 上一次已经问过「要不要创建任务」的那段剪贴板文字。
  ///
  /// 存下来是为了同一段文字只问一次：用户忽略过的东西，下次进应用不该再弹。
  static String dismissedClipboard = '';

  /// 上一次**看过**的剪贴板文字（不管有没有弹卡）。
  ///
  /// 回到前台时读一次剪贴板，只有和这个值不同才算「刚复制了新东西」。存在本地
  /// 是为了杀掉应用再打开时也不重复弹同一段：以前只比内存里的 `_clipboardText`，
  /// 重启后就忘了，于是同一段文字会被再问一遍。
  static String lastClipboardSeen = '';

  /// 记下「这段剪贴板已经看过了」。
  static Future<void> noteClipboardSeen(String text) async {
    if (lastClipboardSeen == text) return;
    lastClipboardSeen = text;
    await PrefsBackend.write('clip_last_seen', text);
  }

  /// 从本地读一遍偏好。
  ///
  /// 读不到就用默认值：偏好只是锦上添花，不该因为存储坏了就开不了应用。
  static Future<void> load() async {
    // 一律走 PrefsBackend（数据库）。以前这里有几步直接问
    // SharedPreferences——那台机器上它的原生插件会抛 NoSuchMethodError，
    // 整个 try 直接跳到 catch，于是**所有**偏好都回到默认值：
    // 底部栏圆角「调完就丢」就是这个原因。
    Future<bool?> readBool(String key) async {
      final raw = await PrefsBackend.read(key);
      if (raw == null) return null;
      return raw == '1';
    }

    try {
      motionEnabled = await readBool('motion_enabled') ?? motionEnabled;
      weekStartsOnMonday =
          await readBool('week_starts_monday') ?? weekStartsOnMonday;
      compact = await readBool('compact') ?? compact;
      tapToComplete = await readBool('tap_to_complete') ?? tapToComplete;
      quickButtonEnabled =
          await readBool('quick_button_enabled') ?? quickButtonEnabled;
      quickButtonPriorityColor =
          await readBool('quick_button_priority') ?? quickButtonPriorityColor;
      quickButtonPeekEnabled =
          await readBool('quick_button_peek') ?? quickButtonPeekEnabled;
      await loadReminderSettings();
      allowLandscape = await readBool('allow_landscape') ?? allowLandscape;
      floatingTabBar = await readBool('floating_tab_bar') ?? floatingTabBar;
      hapticsEnabled = await readBool('haptics_enabled') ?? hapticsEnabled;

      final widgetBg = await PrefsBackend.read('widget_background');
      if (widgetBg == 'system' ||
          widgetBg == 'light' ||
          widgetBg == 'dark' ||
          widgetBg == 'glass') {
        widgetBackground = widgetBg!;
      }
      final widgetFrostRaw = await PrefsBackend.read('widget_frost');
      final widgetFrostValue = int.tryParse(widgetFrostRaw ?? '');
      if (widgetFrostValue != null) {
        widgetFrost = widgetFrostValue.clamp(10, 90);
      }
      final widgetShowPriorityRaw =
          await PrefsBackend.read('widget_show_priority');
      if (widgetShowPriorityRaw != null) {
        widgetShowPriority = widgetShowPriorityRaw != '0';
      }
      final widgetRadiusRaw = await PrefsBackend.read('widget_radius');
      final widgetRadiusValue = int.tryParse(widgetRadiusRaw ?? '');
      if (widgetRadiusValue != null &&
          widgetRadiusValue >= widgetRadiusMin &&
          widgetRadiusValue <= widgetRadiusMax) {
        widgetRadius = widgetRadiusValue;
      }

      final radiusRaw = await PrefsBackend.read('radius');
      final radiusValue = double.tryParse(radiusRaw ?? '');
      if (radiusValue != null) radius = radiusValue;

      await loadFloatingBarRadius();
      dismissedClipboard =
          await PrefsBackend.read('dismissed_clipboard') ?? dismissedClipboard;
      lastClipboardSeen =
          await PrefsBackend.read('clip_last_seen') ?? lastClipboardSeen;
    } catch (_) {
      // 读不到就用默认值：偏好只是锦上添花。
    }
  }

  /// 保存震动反馈开关。
  static Future<void> setHapticsEnabled(bool value) async {
    hapticsEnabled = value;
    await _save('haptics_enabled', value);
  }

  /// 保存动画开关。
  static Future<void> setMotionEnabled(bool value) async {
    motionEnabled = value;
    await _save('motion_enabled', value);
  }

  /// 保存每周起始日。
  static Future<void> setWeekStartsOnMonday(bool value) async {
    weekStartsOnMonday = value;
    await _save('week_starts_monday', value);
  }

  /// 保存紧凑模式。
  ///
  /// 除了 [PrefsBackend]（数据库优先），也往 shared_preferences 写一份同一个
  /// key：锁屏强提醒页是**独立引擎**，读不到数据库，只能从这里拿
  /// （`lib/strong_reminder_main.dart` 在 runApp 前读回 `AppPrefs.compact`，
  /// 页面据此决定用不用紧凑尺寸）。和主题一样：同一个 key、同一个值，不另存状态。
  static Future<void> setCompact(bool value) async {
    compact = value;
    await _save('compact', value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('compact', value ? '1' : '0');
    } catch (_) {
      // 写不进 shared_preferences 时数据库还兜着：主应用照样记得住。
    }
  }

  /// 保存底部栏样式。
  /// 保存悬浮栏圆角（夹在 8–28 之间，避免出现尖角或半圆）。
  static Future<void> setFloatingBarRadius(double value) async {
    floatingBarRadius = value.clamp(minFloatingBarRadius, maxFloatingBarRadius);
    await PrefsBackend.write(
      'floating_bar_radius',
      floatingBarRadius.toStringAsFixed(0),
    );
  }

  static Future<void> setFloatingTabBar(bool value) async {
    floatingTabBar = value;
    await PrefsBackend.write('floating_tab_bar', value ? '1' : '0');
  }

  /// 保存横屏开关。
  static Future<void> setAllowLandscape(bool value) async {
    allowLandscape = value;
    await PrefsBackend.write('allow_landscape', value ? '1' : '0');
  }

  /// 保存桌面小组件背景风格。
  static Future<void> setWidgetBackground(String value) async {
    if (value != 'system' &&
        value != 'light' &&
        value != 'dark' &&
        value != 'glass') {
      return;
    }
    widgetBackground = value;
    await _saveWidgetPref('widget_background', value);
  }

  /// 保存桌面小组件磨砂程度。
  static Future<void> setWidgetFrost(int value) async {
    widgetFrost = value.clamp(10, 90);
    await _saveWidgetPref('widget_frost', '$widgetFrost');
  }

  /// 保存桌面小组件是否显示优先级色条。
  static Future<void> setWidgetShowPriority(bool value) async {
    widgetShowPriority = value;
    await _saveWidgetPref('widget_show_priority', value ? '1' : '0');
  }

  /// 保存桌面小组件圆角。
  static Future<void> setWidgetRadius(int value) async {
    if (value < widgetRadiusMin || value > widgetRadiusMax) return;
    widgetRadius = value;
    await _saveWidgetPref('widget_radius', '$widgetRadius');
  }

  /// 小组件样式要同时在数据库（主应用读）和 shared_preferences（原生读）
  /// 各写一份。原生读的是 `flutter.widget_*`；Dart 侧写不带前缀的 key。
  static Future<void> _saveWidgetPref(String key, String value) async {
    await PrefsBackend.write(key, value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {
      // shared_preferences 写不进去时数据库那份还在，原生下次冷启动再读。
    }
  }

  /// 保存圆角。改完立刻作用到 [AppRadius.base]，界面下一次重建就生效。
  static Future<void> setRadius(double value) async {
    radius = value.clamp(minRadius, maxRadius);
    await PrefsBackend.write('radius', radius.toString());
  }

  /// 读圆角（数据库优先）。
  ///
  /// 读出来也夹到 [minRadius]–[maxRadius]：老版本存过 0–20 之间的值，升级
  /// 之后不能让一个「0」留在库里把整屏画成方块。
  static Future<double> loadRadius() async {
    final raw = await PrefsBackend.read('radius');
    final parsed = double.tryParse(raw ?? '');
    if (parsed != null) radius = parsed.clamp(minRadius, maxRadius);
    return radius;
  }

  /// 读回悬浮底栏圆角（8–28）。
  ///
  /// 启动时 `main` 以前只读了 `floating_tab_bar` 这个开关，漏了圆角数字，
  /// 于是「底部栏选了悬浮、圆角调过」重启后圆角又回到 24。这个方法和
  /// [setFloatingBarRadius] 成对，写进去的值一定能读回来。
  static Future<double> loadFloatingBarRadius() async {
    final raw = await PrefsBackend.read('floating_bar_radius');
    final parsed = double.tryParse(raw ?? '');
    if (parsed != null) {
      floatingBarRadius =
          parsed.clamp(minFloatingBarRadius, maxFloatingBarRadius);
    }
    return floatingBarRadius;
  }

  /// 记住「这段剪贴板已经问过了」，下次不再弹。
  static Future<void> setDismissedClipboard(String text) async {
    dismissedClipboard = text;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('dismissed_clipboard', text);
    } catch (_) {
      // 存不上也不该打断用户：这一次会话里照样生效。
    }
  }

  static Future<void> _save(String key, bool value) async {
    // 走 PrefsBackend（数据库优先）：这台 ROM 上 shared_preferences 的原生
    // 插件会抛异常，以前写在这里的开关重启就丢。
    await PrefsBackend.write(key, value ? '1' : '0');
  }
}

/// 偏好的实际存储位置。
///
/// 默认走 shared_preferences；但某些 ROM 上它的原生插件会抛
/// `NoSuchMethodError`（「关于 → 本地偏好」那行能看到）。启动时如果能拿到
/// 数据库，就把这里换成数据库实现——数据库一直是好的。
class PrefsBackend {
  PrefsBackend._();

  static Future<String?> Function(String key)? _read;
  static Future<void> Function(String key, String value)? _write;

  static void useDatabase({
    required Future<String?> Function(String key) read,
    required Future<void> Function(String key, String value) write,
  }) {
    _read = read;
    _write = write;
  }

  static Future<String?> read(String key) async {
    final reader = _read;
    if (reader != null) {
      try {
        return await reader(key);
      } catch (_) {
        // 落到 shared_preferences。
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String key, String value) async {
    final writer = _write;
    if (writer != null) {
      try {
        await writer(key, value);
        return;
      } catch (_) {
        // 落到 shared_preferences。
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {
      // 两条路都不通：这一次会话里照样生效。
    }
  }
}

/// 优先级颜色。
///
/// 默认四档是设计稿定的（红 / 橘 / 蓝 / 灰）；用户可以在外观里换。
/// 存成 8 位十六进制字符串，读不到就用默认。
class PriorityColors {
  PriorityColors._();

  static const List<Color> palette = [
    Color(0xFFE5484D), // 红
    Color(0xFFF0A020), // 橙
    Color(0xFF6B9BE5), // 蓝
    Color(0xFF5FB865), // 绿
    Color(0xFF8E6BE5), // 紫
    Color(0xFF6B6B6B), // 深灰
    Color(0xFFC9C9C9), // 浅灰
    Color(0xFFE56BA8), // 粉
  ];

  static Map<String, String> defaults = const {
    'high': 'E5484D', // 红
    'medium': 'F0A020', // 橘
    'low': '6B9BE5', // 蓝
    'none': 'C9C9C9', // 灰
  };

  /// 当前值（十六进制，不带 #）。
  static final Map<String, String> values = Map.of(defaults);

  static Color colorOf(String key) =>
      Color(int.parse('FF${values[key] ?? defaults[key]!}', radix: 16));

  /// 把颜色应用到 [AppColors]。
  ///
  /// [customEnabled] 是「外观自定义现在能不能用」：试用到期后传 false，
  /// 渲染回默认四色，但 [values] 里用户选的那一套原样保留——激活后再传 true，
  /// 立刻就是用户原来那套颜色。默认 true 让直接写偏好的路径（用户改色）不变。
  static void apply({bool customEnabled = true}) {
    if (!customEnabled) {
      AppColors.priorityHighOverride = null;
      AppColors.priorityMediumOverride = null;
      AppColors.priorityLowOverride = null;
      AppColors.priorityNoneOverride = null;
      return;
    }
    AppColors.priorityHighOverride = colorOf('high');
    AppColors.priorityMediumOverride = colorOf('medium');
    AppColors.priorityLowOverride = colorOf('low');
    AppColors.priorityNoneOverride = colorOf('none');
  }

  static Future<void> load() async {
    for (final key in defaults.keys) {
      final raw = await PrefsBackend.read('priority_$key');
      if (raw != null && raw.length >= 6) values[key] = raw;
    }
    apply();
  }

  static Future<void> set(String key, Color color) async {
    final hex = color
        .toARGB32()
        .toRadixString(16)
        .padLeft(8, '0')
        .substring(2)
        .toUpperCase();
    values[key] = hex;
    apply();
    await PrefsBackend.write('priority_$key', hex);
  }

  static Future<void> resetDefaults() async {
    for (final entry in defaults.entries) {
      values[entry.key] = entry.value;
      await PrefsBackend.write('priority_${entry.key}', entry.value);
    }
    AppColors.priorityHighOverride = null;
    AppColors.priorityMediumOverride = null;
    AppColors.priorityLowOverride = null;
    AppColors.priorityNoneOverride = null;
  }
}

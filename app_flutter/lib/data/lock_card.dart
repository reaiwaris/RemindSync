/// 锁屏常驻的**待办卡片**。
///
/// ## 这块卡片是什么
///
/// 到了某件待办的**提前量**（默认 3 小时）之前，锁屏上会常驻一张卡片，写着
/// 接下来要做的待办——最多五条，样式和应用里的待办卡片一样（圆角卡 + 优先级色条
/// + 标题 + 时间行）。点一下进应用。
///
/// 提前量到了、窗口里没有待办，卡片自己撤掉——锁屏不该被一张空卡片占着。
///
/// ## 为什么是「通知」而不是「锁屏小组件」
///
/// 小组件要用户自己去锁屏上手动添加一次，而且加上了就没法「关掉」；通知是
/// 自动出现、自动撤掉，用户左右一划就能临时收起来，正好是「不用用户手动添加」。
///
/// ## 形状在哪一段算
///
/// 窗口 = `[现在, 现在 + 提前量]`。窗口里**已经逾期**的待办也算——它当然
/// 是「要做的」，只是晚了。
///
/// 真正决定「什么时候出现 / 什么时候消失」的时间点，原生那边自己算（见
/// `LockCardNotifier.kt`）：Dart 只负责把**候选任务**和**提前量**推过去。
/// 这样应用没在运行时，原生也能按时把卡片挂上 / 撤下。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../l10n/app_locale.dart';
import '../model/task.dart';
import '../ui/theme.dart';
import 'appearance_access.dart';
import 'preferences.dart';
import 'widget_bridge.dart';

/// 锁屏卡片的底色。
///
/// 参考稿里给了两张：一张**没有底**（字和色胶囊直接浮在壁纸上），一张有底。
/// 这里做成三档，用户自己挑——默认「跟随应用」，卡片底色和应用里的卡片是
/// 同一档明暗，锁屏和桌面看起来是一套东西。
enum LockCardBackground {
  /// 跟随应用：底色和明暗都跟应用里的卡片一致。
  follow,

  /// 强制浅色卡片（不受应用深浅影响）。
  light,

  /// 强制深色卡片。
  dark,

  /// 无背景：只有字和色胶囊，透出壁纸。
  none,

  /// 毛玻璃：半透明的底，壁纸透出来一点。
  glass,
}

extension LockCardBackgroundInfo on LockCardBackground {
  /// 存进偏好里的标识（英文，跨语言稳定）。
  String get id => switch (this) {
        LockCardBackground.follow => 'follow',
        LockCardBackground.light => 'light',
        LockCardBackground.dark => 'dark',
        LockCardBackground.none => 'none',
        LockCardBackground.glass => 'glass',
      };

  /// 界面上显示的名字。
  String get label => switch (this) {
        LockCardBackground.follow => tr('跟随应用'),
        LockCardBackground.light => tr('浅色'),
        LockCardBackground.dark => tr('深色'),
        LockCardBackground.none => tr('无背景'),
        LockCardBackground.glass => tr('毛玻璃'),
      };
}

/// 锁屏卡片在屏幕上的位置。
enum LockCardPosition {
  top,
  center,
  bottom,
}

/// 锁屏卡片显示哪些待办。
enum LockCardScope {
  /// 接下来所有未完成任务（默认：锁屏上总能看到清单，不会因为「还没到
  /// 提前量」而整块空着）。
  all,

  /// 只显示进入「提前多久」窗口的待办。
  window,
}

extension LockCardScopeInfo on LockCardScope {
  String get id => switch (this) {
        LockCardScope.all => 'all',
        LockCardScope.window => 'window',
      };

  String get label => switch (this) {
        LockCardScope.all => tr('所有待办'),
        LockCardScope.window => tr('提前量内'),
      };
}

extension LockCardPositionInfo on LockCardPosition {
  String get id => switch (this) {
        LockCardPosition.top => 'top',
        LockCardPosition.center => 'center',
        LockCardPosition.bottom => 'bottom',
      };

  String get label => switch (this) {
        LockCardPosition.top => tr('顶部'),
        LockCardPosition.center => tr('居中'),
        LockCardPosition.bottom => tr('底部'),
      };
}

/// 锁屏卡片的设置：开不开、提前多久、底色和位置。
class LockCardPreference {
  LockCardPreference._();

  /// 偏好里的 key。
  static const String enabledKey = 'lock_card_enabled';
  static const String hoursKey = 'lock_card_hours';
  static const String backgroundKey = 'lock_card_background';
  static const String positionKey = 'lock_card_position';
  static const String scopeKey = 'lock_card_scope';
  static const String radiusKey = 'lock_card_radius';
  static const String opacityKey = 'lock_card_opacity';
  static const String offsetKey = 'lock_card_offset';

  /// 默认：**关**，提前 3 小时。
  ///
  /// 默认关着是有意的：这一页会把锁屏顶掉一次（页面方案绕不开），对一个
  /// 刚装好应用的人等于「锁屏突然变了」。所以先不打扰，等用户自己到
  /// 「外观 → 提醒 → 锁屏待办」里打开——打开时页面上已经写清楚了代价。
  static const bool defaultEnabled = false;
  static const int defaultHours = 3;

  /// 默认背景：跟随应用。
  static const LockCardBackground defaultBackground = LockCardBackground.follow;

  /// 锁屏卡片圆角可选范围（dp）；设置页用滑杆连续调。
  static const List<int> radiusOptions = <int>[14, 22, 30];
  static const int minRadius = 8;
  static const int maxRadius = 40;
  static const int defaultRadius = 22;

  /// 卡片背景透明度（0–100）和纵向位置（0–100，0 最靠上）。
  static const int defaultOpacity = 100;
  static const int defaultOffset = 0;

  /// 默认位置：顶部（保持旧版本的行为）。
  static const LockCardPosition defaultPosition = LockCardPosition.top;

  /// 默认范围：全部待办，先保证锁屏上能看到清单。
  static const LockCardScope defaultScope = LockCardScope.all;

  /// 提前量可选的几档（小时）。
  ///
  /// 只给几档而不是滑杆：这件事的量级就是「半小时 / 一小时 / 半天 / 一天」，
  /// 滑杆上拖出 2 小时 37 分这种数字对用户没有意义。
  static const List<int> hoursOptions = <int>[1, 2, 3, 6, 12];

  /// 当前生效值。
  static bool enabled = defaultEnabled;
  static int hours = defaultHours;
  static LockCardBackground background = defaultBackground;
  static int radius = defaultRadius;
  static int opacity = defaultOpacity;
  static int offset = defaultOffset;
  static LockCardPosition position = defaultPosition;
  static LockCardScope scope = defaultScope;

  /// 读当前设置。
  static Future<void> load() async {
    final rawEnabled = await PrefsBackend.read(enabledKey);
    enabled = rawEnabled == null ? defaultEnabled : rawEnabled == '1';
    final rawHours = await PrefsBackend.read(hoursKey);
    final parsed = int.tryParse(rawHours ?? '');
    hours = hoursOptions.contains(parsed) ? parsed! : defaultHours;
    background = backgroundFromId(await PrefsBackend.read(backgroundKey));
    position = positionFromId(await PrefsBackend.read(positionKey));
    final radiusRaw = await PrefsBackend.read(radiusKey);
    final parsedRadius = int.tryParse(radiusRaw ?? '');
    radius = parsedRadius != null &&
            parsedRadius >= minRadius &&
            parsedRadius <= maxRadius
        ? parsedRadius
        : defaultRadius;
    final opacityRaw = await PrefsBackend.read(opacityKey);
    final parsedOpacity = int.tryParse(opacityRaw ?? '');
    opacity =
        parsedOpacity == null ? defaultOpacity : parsedOpacity.clamp(0, 100);
    final offsetRaw = await PrefsBackend.read(offsetKey);
    final parsedOffset = int.tryParse(offsetRaw ?? '');
    offset = parsedOffset == null ? defaultOffset : parsedOffset.clamp(0, 100);
    scope = scopeFromId(await PrefsBackend.read(scopeKey));
  }

  /// 按 id 找回显示范围；认不出来就用全部待办。
  static LockCardScope scopeFromId(String? raw) {
    for (final value in LockCardScope.values) {
      if (value.id == raw) return value;
    }
    return defaultScope;
  }

  /// 按 id 找回位置；认不出来就用顶部。
  static LockCardPosition positionFromId(String? raw) {
    for (final value in LockCardPosition.values) {
      if (value.id == raw) return value;
    }
    return defaultPosition;
  }

  /// 按 id 找回背景档位；认不出来就用默认。
  static LockCardBackground backgroundFromId(String? raw) {
    for (final value in LockCardBackground.values) {
      if (value.id == raw) return value;
    }
    return defaultBackground;
  }

  /// 存当前设置。
  static Future<void> save({
    bool? enabled,
    int? hours,
    LockCardBackground? background,
    LockCardPosition? position,
    LockCardScope? scope,
    int? radius,
    int? opacity,
    int? offset,
  }) async {
    if (enabled != null) LockCardPreference.enabled = enabled;
    if (hours != null) LockCardPreference.hours = hours;
    if (background != null) LockCardPreference.background = background;
    if (position != null) LockCardPreference.position = position;
    if (scope != null) LockCardPreference.scope = scope;
    if (radius != null && radius >= minRadius && radius <= maxRadius) {
      LockCardPreference.radius = radius;
    }
    if (opacity != null) LockCardPreference.opacity = opacity.clamp(0, 100);
    if (offset != null) LockCardPreference.offset = offset.clamp(0, 100);
    await PrefsBackend.write(
      enabledKey,
      LockCardPreference.enabled ? '1' : '0',
    );
    await PrefsBackend.write(hoursKey, '${LockCardPreference.hours}');
    await PrefsBackend.write(backgroundKey, LockCardPreference.background.id);
    await PrefsBackend.write(positionKey, LockCardPreference.position.id);
    await PrefsBackend.write(scopeKey, LockCardPreference.scope.id);
    await PrefsBackend.write(radiusKey, '${LockCardPreference.radius}');
    await PrefsBackend.write(opacityKey, '${LockCardPreference.opacity}');
    await PrefsBackend.write(offsetKey, '${LockCardPreference.offset}');
  }
}

/// 锁屏卡片的 Dart 侧桥：把候选任务推给原生，让它自己在合适的时候挂上 / 撤下。
class LockCardBridge {
  LockCardBridge._();

  /// 锁屏清单暂时停用：UI 隐藏、启动时清掉旧快照并停掉常驻服务。
  /// 以后恢复时把这个开关改回 true 即可，原生侧也有一份同名开关。
  static bool featureEnabled = false;

  static const MethodChannel _channel =
      MethodChannel('app.remindsync/lockcard');

  /// 候选任务最多带多少条。
  ///
  /// 带的**不只是窗口里的那些**：窗口外（还没到提前量）的也得带上，原生那边
  /// 靠它们算「下一条什么时候进窗口」，然后排下一次闹钟。
  static const int _maxCandidates = 80;

  /// 往前看多少天。
  ///
  /// 六十天够把「今天做的那件事」和「下个月要做的那件事」都盖住；更远的先
  /// 不管，等应用下次同步时再说。
  static const int _horizonDays = 60;

  /// 最后一次推过来的任务。锁屏开关在设置里打开时，原生那边可能已经因为
  /// 之前关着而删掉了快照；这里留一份，`resume` 时重新推一次。否则用户会
  /// 看到「权限都开了，锁屏上还是什么都没有」。
  static List<TaskItem> _lastTasks = const <TaskItem>[];

  /// 测试用：清掉上一条用例缓存的任务，避免静态状态串用例。
  static void resetCacheForTesting() => _lastTasks = const <TaskItem>[];

  /// 把当前任务整理成原生要的形状，推过去。
  ///
  /// [tasks] 是应用里的全部任务；筛选在内部做。
  ///
  /// [resetDismissal] 传 true 表示「这是应用刚启动时推的」：把用户之前划掉
  /// 锁屏卡片的那笔账忘掉——他都打开应用了，应该是又想看这些待办。
  static Future<void> sync(
    List<TaskItem> tasks, {
    bool resetDismissal = false,
  }) async {
    // 网页版没有锁屏卡片：不整理快照、也不碰原生通道。
    if (kIsWeb) return;
    _lastTasks = List<TaskItem>.of(tasks);
    if (!featureEnabled) {
      await cancel();
      return;
    }
    if (!LockCardPreference.enabled || !AppearanceAccess.allowed) {
      await cancel();
      return;
    }
    final now = DateTime.now();
    final hours = LockCardPreference.hours;
    final far = now.add(const Duration(days: _horizonDays));

    final startOfToday = DateTime(now.year, now.month, now.day);
    final upcoming = <TaskItem>[];
    final overdue = <TaskItem>[];
    for (final task in tasks) {
      if (task.done || task.dueAt == null) continue;
      for (final occurrence in WidgetBridge.projectOccurrence(task, now)) {
        final due = occurrence.dueAt!;
        if (due.isAfter(far)) continue;
        // 今天及以后的任务留着：原生跨天时还要靠它们算「今天还剩」。
        // 逾期只带最近 10 条；锁屏只会显示其中最近 2 条。
        if (due.isBefore(startOfToday)) {
          overdue.add(occurrence);
        } else {
          upcoming.add(occurrence);
        }
      }
    }
    upcoming.sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    overdue.sort((a, b) => b.dueAt!.compareTo(a.dueAt!));
    final candidates = <TaskItem>[
      ...upcoming.take(_maxCandidates - 10),
      ...overdue.take(10),
    ]..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));

    final payload = jsonEncode(<String, Object?>{
      'hours': hours,
      'reset': resetDismissal,
      // 样式：底色档位 + 应用现在是深还是浅。原生按这两个自己挑底和字色。
      'bg': LockCardPreference.background.id,
      'position': LockCardPreference.position.id,
      'scope': LockCardPreference.scope.id,
      'radius': LockCardPreference.radius,
      'opacity': LockCardPreference.opacity,
      'offset': LockCardPreference.offset,
      'dark': AppColors.isDark,
      'tasks': <Map<String, Object?>>[
        for (final task in candidates.take(_maxCandidates))
          WidgetBridge.rowFor(task, now),
      ],
      // 原生那边没有 i18n：时间行的格式串在这里翻好传过去。
      'strings': <String, String>{
        'lockTitle': tr('锁屏清单'),
        'overdue': tr('最近逾期'),
        'today': tr('今天还剩'),
        'empty': tr('今天没有待办'),
        'tomorrow': tr('明天 {clock}'),
        'date': tr('{month}月{day}日 {clock}'),
      },
    });
    await _push('update', payload);
  }

  /// 收起卡片（关了开关、没激活、或者任务都做完了）。
  static Future<void> cancel() async {
    await _push('cancel', null);
  }

  /// 只改了提前小时数：不用重推任务列表，原生那边改个数字自己重算。
  static Future<void> setHours(int hours) async {
    if (kIsWeb || !featureEnabled) return;
    try {
      await _channel.invokeMethod<void>('setHours', hours);
    } on MissingPluginException {
      // 非 Android：没有锁屏卡片这回事。
    } on PlatformException {
      // 原生还没接上：忽略，不能因此把整页崩掉。
    }
  }

  /// 只改了样式（背景档位 / 明暗）：不用重推任务列表。
  static Future<void> setStyle() async {
    if (kIsWeb || !featureEnabled) return;
    try {
      await _channel.invokeMethod<void>('setStyle', <String, Object?>{
        'bg': LockCardPreference.background.id,
        'position': LockCardPreference.position.id,
        'scope': LockCardPreference.scope.id,
        'radius': LockCardPreference.radius,
        'opacity': LockCardPreference.opacity,
        'offset': LockCardPreference.offset,
        'dark': AppColors.isDark,
      });
    } on MissingPluginException {
      // 同上。
    } on PlatformException {
      // 同上。
    }
  }

  /// 重新打开：把手上这份任务再推一次（关闭时原生删掉了快照，**不能**只让
  /// 原生用旧的空列表 resume）。只有任务列表从未推过时才退回原生 resume。
  static Future<void> resume() async {
    if (kIsWeb) return;
    if (!featureEnabled) {
      await cancel();
      return;
    }
    if (LockCardPreference.enabled && _lastTasks.isNotEmpty) {
      await sync(_lastTasks);
      return;
    }
    await _push('resume', null);
  }

  static Future<void> _push(String method, String? payload) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>(method, payload);
    } on MissingPluginException {
      // 非 Android：没有锁屏卡片这回事。
    } on PlatformException {
      // 原生还没接上：忽略，不能因此把整页崩掉。
    }
  }
}

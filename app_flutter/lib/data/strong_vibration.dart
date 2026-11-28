import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_locale.dart';
import 'preferences.dart';

/// 强提醒的**震动节奏**。
///
/// ## 为什么节奏要放在 Dart 侧
///
/// 强提醒的震动有**两处**要一致：
///
///  1. 锁屏上那一页自己放的那段强震动（`StrongVibration.kt`）；
///  2. 通知渠道的震动图案（`StrongAlarm.kt` 里的 `vibrationPattern`）。
///
/// 这两处以前各写了一份，改一处另一处就悄悄走偏了。现在节奏的定义只有
/// **这一份**（本文件），原生那边只负责「照着播」——外观页里画出来的波形
/// 和真正响起来的震动因此永远是同一套，不会两处各写一份然后走偏。
///
/// ## 为什么不用 Android 那几个预定义触感
///
/// `VibrationEffect.EFFECT_CLICK` / `EFFECT_TICK` / `EFFECT_DOUBLE_CLICK` 这些
/// 预定义效果，官方文档明确要求「各应用应当表现一致」，也就是说**每个 App
/// 震出来的手感都一样**。强提醒要的是「更精准地叫醒人」，得自己排节奏，
/// 所以这里用的是 `createWaveform` 的原始波形，而不是预定义效果。
///
/// 预定义效果只用来**校准**本文档里的力度基准（见每一档的注释）。
///
/// ## 波形怎么表示
///
/// Android 的 `VibrationEffect.createWaveform(timings, amplitudes)` 约定是：
///
///  * `timings[0]` 是**第一次震动之前的延时**，之后按「震 / 停」交替；
///  * `amplitudes` 与 `timings` 等长，偶数位是停顿（力度 0），奇数位是震动；
///  * 力度 0–255，255 是满幅。
///
/// 这里用 [StrongVibrationPulse] 列表表示——每一项就是「震一下还是停一下、
/// 多久、多大力」，再由 [StrongVibrationStep.timings] 拼成 Android 要的形状。
class StrongVibrationPulse {
  const StrongVibrationPulse(this.durationMillis, this.amplitude);

  /// 这一下持续多久（毫秒）。
  final int durationMillis;

  /// 力度 0–255。**0 表示那一下是停**（不震）。
  ///
  /// 满幅 255 并不是「最舒服」，在很多机型上是「手机要掉出去了」。真正
  /// 有效的做法是**有起伏**：弱的一档先抓住注意力，强的一档给出「该起来了」
  /// 的信号。
  final int amplitude;

  /// 这一下是震还是停。
  bool get isVibration => amplitude > 0;
}

/// 一段震动：一串「震 / 停」，播完之后停 [gapMillis] 再接下一段。
class StrongVibrationStep {
  const StrongVibrationStep(this.pulses, this.gapMillis);

  final List<StrongVibrationPulse> pulses;

  /// 这一段播完停多久才接下一段。
  final int gapMillis;

  /// Android `createWaveform` 要的 `timings`。
  List<int> get timings => <int>[
        0, // 第一次震动前的延时：始终 0（起震就是立刻）
        for (final pulse in pulses) pulse.durationMillis,
      ];

  /// Android `createWaveform` 要的 `amplitudes`。
  List<int> get amplitudes => <int>[
        0, // 和 timings[0] 对齐：起震前不震
        for (final pulse in pulses) pulse.amplitude,
      ];

  /// 这一段一共震多久（不含段间的停顿）。
  int get totalMillis =>
      pulses.fold(0, (sum, pulse) => sum + pulse.durationMillis);
}

/// 一档震动节奏。
class StrongVibrationPattern {
  const StrongVibrationPattern({required this.id, required this.steps});

  /// 存进偏好里的标识（英文，跨语言稳定）。
  final String id;

  /// 循环播放的几段。
  final List<StrongVibrationStep> steps;

  /// 通知渠道用的**扁平**节奏：只有时长，没有力度。
  ///
  /// 渠道的 `vibrationPattern` 是一串「停 / 震」交替的毫秒数（第一项是起震
  /// 前的延时），跟 `createWaveform` 一个约定，所以这里把几段接起来：
  /// 第一段整段接上，段与段之间用「这一段之后的停顿」占位。
  ///
  /// 渠道那条只有时长、没有力度——力度那一维由锁屏上那一页的强震动负责。
  List<int> get channelPattern {
    final out = <int>[];
    for (var i = 0; i < steps.length; i++) {
      final step = steps[i];
      if (i == 0) {
        out.addAll(step.timings);
      } else {
        // 后面几段前面那个「起震前的延时」不要了：上一段末尾的停顿已经占位。
        out.addAll(step.timings.sublist(1));
      }
      out.add(step.gapMillis);
    }
    return out;
  }

  /// 交给原生平台通道的参数。
  ///
  /// 原生那边只照着播，不自己算节奏——这样「界面上画的」和「实际震的」是
  /// 同一份数据。
  Map<String, Object?> toChannelArguments() => <String, Object?>{
        'steps': <Map<String, Object?>>[
          for (final step in steps)
            <String, Object?>{
              'timings': step.timings,
              'amplitudes': step.amplitudes,
              'gap': step.gapMillis,
            },
        ],
      };
}

/// 四档节奏。
///
/// 力度基准参照 Android 的预定义触感：`EFFECT_CLICK`(0) 是最常用的基准，
/// `EFFECT_TICK`(2) 比 click 更弱，`EFFECT_DOUBLE_CLICK`(1) 是双击，
/// `EFFECT_HEAVY_CLICK`(5) 比 click 更强。下面每一档都在注释里写明它
/// 参照的是哪一个。
class StrongVibrationPatterns {
  StrongVibrationPatterns._();

  /// **渐强**（默认）：由弱到强，三段递进。
  ///
  /// 参照 Material 3 的触感原则：haptics 只用在有意义的事件上，而「叫醒一个
  /// 睡着的人」属于最重的一级——用**渐强**的爆发（escalating burst），而不是
  /// 恒定强度。恒定强度容易被耳朵迅速适应（听觉适应），醒来概率反而低。
  ///
  /// 三段分别承担不同任务：
  ///
  ///  1. 轻（150）：三个短脉冲抓住注意力，像「滴答」，和低频嗡鸣完全不同；
  ///  2. 中（200 → 235）：一长一短两下，把人从浅睡往深唤醒推；
  ///  3. 强（255）：一记长震，给出「该起来了」的信号。
  ///
  /// 一轮约 1.6 秒，循环播放到用户处理掉这一页。
  static const StrongVibrationPattern escalating = StrongVibrationPattern(
    id: 'escalating',
    steps: <StrongVibrationStep>[
      StrongVibrationStep(
        <StrongVibrationPulse>[
          StrongVibrationPulse(70, 150),
          StrongVibrationPulse(80, 0),
          StrongVibrationPulse(70, 150),
          StrongVibrationPulse(80, 0),
          StrongVibrationPulse(70, 150),
        ],
        260,
      ),
      StrongVibrationStep(
        <StrongVibrationPulse>[
          StrongVibrationPulse(220, 200),
          StrongVibrationPulse(120, 0),
          StrongVibrationPulse(120, 235),
        ],
        240,
      ),
      StrongVibrationStep(
        <StrongVibrationPulse>[
          StrongVibrationPulse(520, 255),
        ],
        420,
      ),
    ],
  );

  /// **心跳**：一重一轻两下，停一拍再来。
  ///
  /// 参照 `VibrationEffect.EFFECT_DOUBLE_CLICK`(1) 的「双击」语义，并把生理心
  /// 跳的「lub-dub」（强-弱两拍）套进去：一轮正好 1000 毫秒，也就是 60 次/分
  /// ——接近安静状态的心率，人对这个节奏天然有反应。
  ///
  /// 适合浅睡被吵醒、或者容易被强震动吓到的用户。
  static const StrongVibrationPattern heartbeat = StrongVibrationPattern(
    id: 'heartbeat',
    steps: <StrongVibrationStep>[
      StrongVibrationStep(
        <StrongVibrationPulse>[
          StrongVibrationPulse(140, 235),
          StrongVibrationPulse(110, 0),
          StrongVibrationPulse(90, 175),
        ],
        660,
      ),
    ],
  );

  /// **急促**：密集的短脉冲。
  ///
  /// 参照 `VibrationEffect.EFFECT_TICK`(2)——比 click 更弱、但更密的「轻点」。
  /// 45ms 的短脉冲 + 55ms 的间隔 ≈ 每秒 10 下，节奏密到不会漏听；力度压到
  /// 190，比满幅温和，但反复的密集刺激同样能穿透浅睡。
  ///
  /// 适合浅睡、或者马达较弱（长震听起来只是一声闷响）的机型。
  static const StrongVibrationPattern rapid = StrongVibrationPattern(
    id: 'rapid',
    steps: <StrongVibrationStep>[
      StrongVibrationStep(
        <StrongVibrationPulse>[
          StrongVibrationPulse(45, 190),
          StrongVibrationPulse(55, 0),
          StrongVibrationPulse(45, 190),
          StrongVibrationPulse(55, 0),
          StrongVibrationPulse(45, 190),
          StrongVibrationPulse(55, 0),
          StrongVibrationPulse(45, 190),
        ],
        260,
      ),
    ],
  );

  /// **闹钟**：两下一组，一组比一组响。
  ///
  /// 参照 AOSP 的默认通知震动图案
  /// `NotificationManagerService.DEFAULT_VIBRATE_PATTERN = {0, 250, 250, 250}`
  /// ——就是「两下一组」的经典结构（250ms 震、250ms 停、250ms 再震）。这里保留
  /// 这个骨架，再叠一层「一组比一组响」，让它更像闹钟而不是提示音。
  ///
  /// 适合环境很吵、或者需要「明确知道是闹钟」的用户。
  static const StrongVibrationPattern alarm = StrongVibrationPattern(
    id: 'alarm',
    steps: <StrongVibrationStep>[
      StrongVibrationStep(
        <StrongVibrationPulse>[
          StrongVibrationPulse(250, 210),
          StrongVibrationPulse(250, 0),
          StrongVibrationPulse(250, 210),
        ],
        340,
      ),
      StrongVibrationStep(
        <StrongVibrationPulse>[
          StrongVibrationPulse(250, 255),
          StrongVibrationPulse(250, 0),
          StrongVibrationPulse(250, 255),
        ],
        640,
      ),
    ],
  );

  /// 全部四档，按界面里的顺序。
  static const List<StrongVibrationPattern> all = <StrongVibrationPattern>[
    escalating,
    heartbeat,
    rapid,
    alarm,
  ];

  /// 默认那一档。
  static const StrongVibrationPattern fallback = escalating;

  /// 按 id 找一档；找不到就回默认。
  static StrongVibrationPattern byId(String? id) {
    for (final pattern in all) {
      if (pattern.id == id) return pattern;
    }
    return fallback;
  }

  /// 这一档的名称。
  static String nameOf(StrongVibrationPattern pattern) => switch (pattern.id) {
        'escalating' => tr('渐强'),
        'heartbeat' => tr('心跳'),
        'rapid' => tr('急促'),
        'alarm' => tr('闹钟'),
        _ => tr('渐强'),
      };

  /// 这一档的一句说明：它在什么场景下更合适。
  static String descriptionOf(StrongVibrationPattern pattern) =>
      switch (pattern.id) {
        'escalating' => tr('由弱到强三段递进，最容易把人叫醒'),
        'heartbeat' => tr('一重一轻两下，像心跳一下一下地敲'),
        'rapid' => tr('密集的短脉冲，马达弱的机型也听得见'),
        'alarm' => tr('两下一组、一组比一组响，像闹钟一样'),
        _ => tr('由弱到强三段递进，最容易把人叫醒'),
      };
}

/// 震动节奏在本地的那**一份**存储。
///
/// 和主题一样走「shared_preferences + 数据库双写、读 shared_preferences 优先」
///（见 `ThemePreference`）：锁屏强提醒是**独立引擎**，读得到 shared_preferences，
/// 读不到主应用的数据库；原生侧（`StrongAlarm.kt`）也要读同一份，才能让通知
/// 渠道的震动图案跟着用户选的那一档走。
class StrongVibrationPreference {
  StrongVibrationPreference._();

  /// 偏好里的 key，值是节奏 id（`escalating` / `heartbeat` / `rapid` / `alarm`）。
  static const String key = 'strong_vibration_pattern';

  /// 通知渠道用的扁平节奏，值是逗号分隔的毫秒数。
  ///
  /// 原生侧（`StrongAlarm.kt`）直接读这个 key：渠道属性建好之后系统就不让改
  /// 了，图案变了只能删掉渠道重建，所以原生那边得知道「现在该用哪一串」。
  static const String channelKey = 'strong_vibration_channel_pattern';

  /// 当前生效的那一档。
  ///
  /// 同步可读，所以强提醒页在 `initState` 里就能把它交给原生（那一页一出现就
  /// 要开始震，等不及一次异步读取）。
  static StrongVibrationPattern selected = StrongVibrationPatterns.fallback;

  /// 读当前节奏。读不到就用默认那一档。
  ///
  /// 顺序和 `ThemePreference` 一样：先读 shared_preferences（锁屏引擎和原生
  /// 只认这一份），再读数据库（主应用兜底）。
  static Future<StrongVibrationPattern> load() async {
    String? raw;
    try {
      final prefs = await SharedPreferences.getInstance();
      raw = prefs.getString(key);
    } catch (_) {
      // 某些 ROM 上 shared_preferences 的原生插件会抛，继续走数据库。
    }
    if (raw == null) {
      try {
        raw = await PrefsBackend.read(key);
      } catch (_) {
        raw = null;
      }
    }
    selected = StrongVibrationPatterns.byId(raw);
    return selected;
  }

  /// 存当前节奏：shared_preferences 与数据库各写一份。
  ///
  /// 除了 id，还把**扁平节奏**写进 shared_preferences——原生侧建通知渠道时要
  /// 用它，渠道的震动图案建好就不能改，得跟用户选的那一档对上。
  static Future<void> save(StrongVibrationPattern pattern) async {
    selected = pattern;
    final flat = pattern.channelPattern.join(',');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, pattern.id);
      await prefs.setString(channelKey, flat);
    } catch (_) {
      // 写不进 shared_preferences 时数据库还兜着（原生那一份会退回默认值）。
    }
    await PrefsBackend.write(key, pattern.id);
  }
}

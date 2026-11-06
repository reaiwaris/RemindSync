import 'dart:async';

import 'manifest_mark.dart';

/// 什么时候该主动同步一轮。
///
/// 网盘按请求数限流（坚果云尤其明显），所以节奏由「数据变了没有」决定：
///
///  * [noteLocalChange]：本机增删改任务/清单之后，[debounce] 内的多次改动合并成
///    一轮（一次编辑会连着改标题、时间、标签，不能每改一个字段就同步一次）；
///  * [refreshNow]：用户下拉刷新或点「立即同步」，马上跑，不等防抖；
///  * [enterForeground]：回到前台（冷启动也算），只有「攒着没推的改动」或者
///    「距上次成功同步超过 30 分钟」才补一轮；
///  * **轻量检查**：每 [checkInterval]（8 分钟）只发**一个**请求
///    `GET manifest.bin`。索引没变就到此为止；变了才跑一轮完整同步。别的设备
///    改了数据，这台设备最多 8 分钟就能看到，而网盘每 8 分钟只多一个 GET。
///    用户可以在设置里关掉（[timelySync]），关掉就是纯事件驱动。
///
/// **这里只管前台（和后台还没被冻结的那段时间）的节奏**：Android 12+ 的
/// Cached App Freezer 会在锁屏约十分钟后把整个进程冻住，Dart 定时器随之停摆。
/// 长期后台检查由原生 WorkManager 的 15 分钟周期任务接过去（`SyncCheckWorker`），
/// 它同样只发一个 manifest 请求、变了才完整同步。两套节奏的下限都是「没变化时
/// 不额外请求」。
///
/// **前后台都查**：用户大部分会开自启动 / 后台不限制，锁屏时也应该把别的设备
/// 的改动拉下来，所以这里不按 `AppLifecycleState` 决定查不查——[enterBackground]
/// 只是停掉本机改动的防抖，检查计时器照跑。唯一不查的是下面这两条，加上用户
/// 自己关掉开关。
///
/// 轻量检查的闸门：
///
///  * 冷却期（503 之后 30 分钟）→ 不检查，免得越试封得越久；
///  * 正在同步 → 跳过本轮（这一轮的完整同步结束之后会重新计时）；
///  * 一轮完整同步结束 → 计时从那一刻重新算，不会刚同步完又立刻去查。
///
/// 计时器是一次性的：每次检查结束后再排下一次。系统把进程挂起（Doze / 电池
/// 优化）再恢复时，过期的那一次只会触发**一次**，然后重新排下一轮——不会把
/// 错过的几轮一口气补出来。
///
/// 限流冷却不在这里实现：503 之后 [SyncController] 自己进入 30 分钟冷却，
/// [coolingDown] 只是把这段时间里的自动同步挡掉。冷却期间攒下的改动留在
/// [_pending] 里，下一次回前台 / 下拉刷新 / 再改一条时会补发。
class SyncScheduler {
  SyncScheduler({
    required Future<void> Function(String reason) onSync,
    required bool Function() canSync,
    bool Function()? coolingDown,
    bool Function()? timelySync,
    bool Function()? isSyncing,
    Future<ManifestMark?> Function()? checkRemote,
    DateTime Function() now = DateTime.now,
    this.debounce = defaultDebounce,
    this.checkInterval = defaultCheckInterval,
  })  : _onSync = onSync,
        _canSync = canSync,
        _coolingDown = coolingDown,
        _timelySync = timelySync,
        _isSyncing = isSyncing,
        _checkRemote = checkRemote,
        _now = now;

  /// 本机改动的合并窗口：30 秒内的多次改动只同步一轮。
  static const Duration defaultDebounce = Duration(seconds: 30);

  /// 回到前台时，距上次成功同步超过这么久才补一轮。
  static const Duration resumeCatchUpAfter = Duration(minutes: 30);

  /// 轻量检查的间隔：前台每 8 分钟一个 `GET manifest.bin`。
  ///
  /// 后台被系统冻结之后由 WorkManager 的 15 分钟周期任务接管。
  static const Duration defaultCheckInterval = Duration(minutes: 8);

  final Future<void> Function(String reason) _onSync;

  /// 现在能不能同步（填好网盘 + 有同步密钥 + 已激活）。
  final bool Function() _canSync;

  /// 网盘是不是正在限流冷却中。
  final bool Function()? _coolingDown;

  /// 「及时同步」开关：关掉就不做轻量检查。为 null 时按开着处理。
  final bool Function()? _timelySync;

  /// 是不是正有一轮完整同步在跑（在跑就跳过本轮检查）。
  final bool Function()? _isSyncing;

  /// 轻量检查本身：只发一个 `GET manifest.bin`，返回索引的指纹。
  final Future<ManifestMark?> Function()? _checkRemote;

  final DateTime Function() _now;

  /// 本机改动的合并窗口。测试会把它调小，生产用 [defaultDebounce]。
  final Duration debounce;

  /// 轻量检查的间隔。测试会把它调小，生产用 [defaultCheckInterval]。
  final Duration checkInterval;

  Timer? _timer;
  bool _foreground = true;

  /// 有没有「已经改过、但还没成功推上去」的本地改动。
  ///
  /// 只在同步成功（[noteSuccess]）时清掉：一轮失败之后它仍然是 true，下一次
  /// 回前台会再试一次，不会因为「30 分钟内」这个门槛把改动一直留在手机里。
  bool _pending = false;

  DateTime? _lastSuccessAt;

  /// 上一次看到（或自己写下）的网盘 manifest 指纹。
  ///
  /// 为 null 表示「这一轮还不知道远端长什么样」：那第一次检查就当它变了，
  /// 让完整同步去把状态对齐；同步成功后 [noteSuccess] 会把指纹换成这一轮
  /// 写下去的那一份，之后同样的内容就不会再触发同步。
  ManifestMark? _remoteMark;

  /// 轻量检查的计时器。
  Timer? _checkTimer;

  DateTime? get lastSuccessAt => _lastSuccessAt;

  /// 有还没推上去的本地改动。
  bool get hasPendingChanges => _pending;

  /// 防抖计时器正在跑（还没到 30 秒）。
  bool get isWaitingForDebounce => _timer?.isActive == true;

  /// 轻量检查的计时器正在跑。
  bool get isWaitingForCheck => _checkTimer?.isActive == true;

  /// 从本地读回来的「上次成功同步」，启动时灌进来。
  void noteLastSuccessAt(DateTime? at) {
    _lastSuccessAt = at;
  }

  /// 这一轮同步成功了。
  ///
  /// [mark] 是这一轮写下去之后网盘上那份 manifest 的指纹：下一次轻量检查拿
  /// 同一个指纹来比，就知道「没人动过」。不传（或者还没读出来）时清掉旧指纹，
  /// 下一轮检查会当成变了，宁可多同步一次也不漏掉别的设备的改动。
  void noteSuccess([DateTime? at, ManifestMark? mark]) {
    _lastSuccessAt = at ?? _now();
    _pending = false;
    _remoteMark = mark;
    // 一轮完整同步结束：计时从这一刻重新算，避免刚同步完立刻又查一次。
    _scheduleCheck();
  }

  /// 本机数据变了：等 [debounce] 再推一轮。
  ///
  /// 后台期间只记下「有改动」，回到前台由 [enterForeground] 补推。
  void noteLocalChange() {
    if (!_canSync()) return;
    _pending = true;
    if (!_foreground) return;
    _timer?.cancel();
    _timer = Timer(debounce, () {
      _timer = null;
      unawaited(_push('local-change'));
    });
  }

  /// 回到前台（冷启动也算一次）。
  ///
  /// 没有本地改动、又刚同步过（不到 [resumeCatchUpAfter]）就什么都不做——
  /// 用户只是切出去看了一眼消息，不该因此多打一轮。轻量检查从现在开始计时。
  Future<void> enterForeground({String reason = 'resume'}) async {
    _foreground = true;
    if (_shouldCatchUp()) {
      await _push(reason);
    } else {
      _scheduleCheck();
    }
  }

  /// 切到后台：只停掉本机改动的防抖，把还没发出去的改动记成「待推」。
  ///
  /// **轻量检查不停**：用户开自启动 / 后台不限制，就是为了让锁屏时也把别的
  /// 设备的改动拉下来。只有 [stop]（未激活 / 清掉同步设置）才停。
  void enterBackground() {
    _foreground = false;
    if (_timer?.isActive == true) _pending = true;
    _timer?.cancel();
    _timer = null;
  }

  /// 用户主动要的那一下（下拉刷新 / 立即同步）：不等防抖、不看 30 分钟门槛。
  ///
  /// 冷却期间也交给 [SyncController] 处理：它在发请求之前就返回一句「约 X 分钟
  /// 后再试」，所以网盘上不会多出一个请求，用户也能看到原因。
  Future<void> refreshNow() async {
    _timer?.cancel();
    _timer = null;
    await _push('pull');
  }

  /// 停掉所有自动同步（未激活、或用户清掉了同步设置）。
  void stop() {
    _timer?.cancel();
    _timer = null;
    _checkTimer?.cancel();
    _checkTimer = null;
    _pending = false;
    _remoteMark = null;
  }

  /// 设置里刚换了「及时同步」开关：开着就重新起计时，关掉就立刻停。
  void noteTimelyCheckChanged() {
    if (_timelyEnabled()) {
      _scheduleCheck();
    } else {
      _checkTimer?.cancel();
      _checkTimer = null;
    }
  }

  bool _timelyEnabled() => _timelySync?.call() ?? true;

  /// 这一轮该不该补。
  bool _shouldCatchUp() {
    if (_pending) return true;
    final last = _lastSuccessAt;
    if (last == null) return true;
    return _now().difference(last) > resumeCatchUpAfter;
  }

  Future<void> _push(String reason) async {
    if (!_canSync()) return;
    // 冷却期间的自动同步一个请求都不发（reason == 'pull' 是用户自己按的，
    // 交给 controller 的冷却短路去回答）。
    if (reason != 'pull' && (_coolingDown?.call() ?? false)) {
      _pending = true;
      _scheduleCheck();
      return;
    }
    // 一轮完整同步会改写网盘上的 manifest：旧计时作废，等它结束再重新开始。
    _checkTimer?.cancel();
    _checkTimer = null;
    try {
      await _onSync(reason);
    } finally {
      _scheduleCheck();
    }
  }

  /// 排下一次轻量检查。任何一条闸门不成立就不排（回到前台 / 同步成功时会再排）。
  ///
  /// 不看前后台：锁屏 / 后台同样按时检查。
  void _scheduleCheck() {
    _checkTimer?.cancel();
    _checkTimer = null;
    if (!_timelyEnabled()) return;
    if (!_canSync()) return;
    if (_checkRemote == null) return;
    _checkTimer = Timer(checkInterval, _checkNow);
  }

  /// 计时器到点：发**一个** manifest 请求，没变就到此为止。
  Future<void> _checkNow() async {
    _checkTimer = null;
    if (!_timelyEnabled() || !_canSync()) return;
    // 冷却期不检查：每 8 分钟去撞一次 503 只会封得更久。
    if (_coolingDown?.call() ?? false) {
      _scheduleCheck();
      return;
    }
    // 正在同步：跳过本轮，这一轮结束之后会重新计时。
    if (_isSyncing?.call() ?? false) {
      _scheduleCheck();
      return;
    }
    final check = _checkRemote;
    if (check == null) return;
    final ManifestMark? mark;
    try {
      mark = await check();
    } on Object {
      // 检查失败不打乱节奏：下一轮再说（503 已经让 controller 进了冷却）。
      _scheduleCheck();
      return;
    }
    // null = 网盘上还没有索引（或还不知道目录）：没有可比的东西。
    if (mark == null) {
      _scheduleCheck();
      return;
    }
    final previous = _remoteMark;
    if (previous != null && previous == mark) {
      // 版本号 / updatedAt 都没变：立即结束，不发任何其它请求。
      _scheduleCheck();
      return;
    }
    // 变了（或者这一轮还不知道远端长什么样）：跑一轮完整同步。指纹留给
    // [noteSuccess] 更新——同步失败时它还是旧的，下一轮会再试一次。
    await _push('poll');
  }
}

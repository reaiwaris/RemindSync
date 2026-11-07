import 'dart:async';

import 'manifest_mark.dart';

/// 一次「轻量检查」的结果。
///
/// 这四（五）种状态是给**用户**看的诊断信息：同步面板上那句
/// 「上次检查：3 分钟前（无变化）」就是它。没有它，「8 分钟检查到底跑没跑」
/// 只能靠猜——用户看到的是「另一台改了，这台半小时没动」，我们也无从判断。
enum SyncCheckResult {
  /// 网盘上的索引和上一轮一样：没人动过。
  unchanged,

  /// 索引变了（或者这一轮还不知道基线），已经跑完一轮完整同步。
  changed,

  /// 索引变了，但那一轮完整同步没成功（限流 / 断网 / 钥匙不对）。
  changedFailed,

  /// 检查请求本身失败了（401 / 503 / 断网）。
  error,

  /// 网盘上还没有 `manifest.bin`，没有可比的东西。
  noData,
}

/// 把落盘的结果名读回枚举（认不出来就是「还没检查过」）。
SyncCheckResult? parseSyncCheckResult(String? code) {
  if (code == null || code.isEmpty) return null;
  for (final value in SyncCheckResult.values) {
    if (value.name == code) return value;
  }
  return null;
}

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
///
/// **检查永远开着，用户关不掉**（以前设置里有个「及时同步」开关，关掉就等于
/// 完全没有自动检查；一台设备上关过，升级之后那个 `0` 还留在偏好里，于是
/// 「另一台改了数据，这台半小时都没同步」——这是本次去掉开关的原因）。
///
/// **前后台都查**：用户大部分会开自启动 / 后台不限制，锁屏时也应该把别的设备
/// 的改动拉下来，所以这里不按 `AppLifecycleState` 决定查不查——[enterBackground]
/// 只是停掉本机改动的防抖，检查计时器照跑。唯一不查的是下面这几条闸门。
///
/// 轻量检查的闸门：
///
///  * 冷却期（503 之后 30 分钟）→ 不检查，免得越试封得越久；
///  * 正在同步 → 跳过本轮（这一轮的完整同步结束之后会重新计时）；
///  * 一轮完整同步结束 → 计时从那一刻重新算，不会刚同步完又立刻去查。
///
/// 计时器是一次性的：每次检查结束后再排下一次。系统把进程挂起（Doze / 电池
/// 优化）再恢复时，过期的那一次只会触发**一次**，然后重新排下一轮——不会把
/// 错过的几轮一口气补出来。锁屏太久、进程被冻结时计时器根本不会走，所以回到
/// 前台时如果发现「距上次检查已经超过一个间隔」，会**立刻补查一次**
/// （见 [enterForeground]），而不是再等满 8 分钟。
///
/// 限流冷却不在这里实现：503 之后 [SyncController] 自己进入 30 分钟冷却，
/// [coolingDown] 只是把这段时间里的自动同步挡掉。冷却期间攒下的改动留在
/// [_pending] 里，下一次回前台 / 下拉刷新 / 再改一条时会补发。
class SyncScheduler {
  SyncScheduler({
    required Future<bool> Function(String reason) onSync,
    required bool Function() canSync,
    bool Function()? coolingDown,
    bool Function()? isSyncing,
    Future<ManifestMark?> Function()? checkRemote,
    void Function(DateTime at, SyncCheckResult result)? onCheck,
    DateTime Function() now = DateTime.now,
    this.debounce = defaultDebounce,
    this.checkInterval = defaultCheckInterval,
  })  : _onSync = onSync,
        _canSync = canSync,
        _coolingDown = coolingDown,
        _isSyncing = isSyncing,
        _checkRemote = checkRemote,
        _onCheck = onCheck,
        _now = now;

  /// 本机改动的合并窗口：30 秒内的多次改动只同步一轮。
  static const Duration defaultDebounce = Duration(seconds: 30);

  /// 回到前台时，距上次成功同步超过这么久才补一轮。
  static const Duration resumeCatchUpAfter = Duration(minutes: 30);

  /// 轻量检查的间隔：每 8 分钟一个 `GET manifest.bin`（前后台一样）。
  static const Duration defaultCheckInterval = Duration(minutes: 8);

  /// 跑一轮完整同步，返回它成功与否。
  final Future<bool> Function(String reason) _onSync;

  /// 现在能不能同步（填好网盘 + 有同步密钥 + 已激活）。
  final bool Function() _canSync;

  /// 网盘是不是正在限流冷却中。
  final bool Function()? _coolingDown;

  /// 是不是正有一轮完整同步在跑（在跑就跳过本轮检查）。
  final bool Function()? _isSyncing;

  /// 轻量检查本身：只发一个 `GET manifest.bin`，返回索引的指纹。
  final Future<ManifestMark?> Function()? _checkRemote;

  /// 每次检查结束的通知：上层据此把「上次检查 / 结果」写进偏好，重启后还在。
  final void Function(DateTime at, SyncCheckResult result)? _onCheck;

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

  /// 上一次轻量检查的时间，以及那次查出了什么。
  ///
  /// 只给诊断用，不参与任何调度决策，所以放在这里（而不是上层）也没有副作用：
  /// 调度器自己最清楚「我这次到底跑没跑、跑出了什么」。
  DateTime? _lastCheckAt;
  SyncCheckResult? _lastCheckResult;

  DateTime? get lastSuccessAt => _lastSuccessAt;

  /// 上一次轻量检查的时间；从没检查过为 null。
  DateTime? get lastCheckAt => _lastCheckAt;

  /// 上一次轻量检查的结果；从没检查过为 null。
  SyncCheckResult? get lastCheckResult => _lastCheckResult;

  /// 这一轮之后网盘索引的指纹（重启时从本地读回来，避免冷启动必然多跑一轮）。
  ManifestMark? get lastRemoteMark => _remoteMark;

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

  /// 从本地读回来的「上次检查 / 结果」，启动时灌进来。
  ///
  /// 有了它，冷启动后的第一次回前台就能判断「是不是早就该查了」——以前
  /// 关掉应用再打开，计时器从零开始，锁屏前那段空档就白等了。
  void noteLastCheck(DateTime? at, SyncCheckResult? result) {
    _lastCheckAt = at;
    _lastCheckResult = result;
  }

  /// 从本地读回来的 manifest 指纹（上次成功同步之后网盘上那一份）。
  ///
  /// 没有它的话，冷启动后的第一次检查必然「不知道基线 → 当成变了」→ 每次
  /// 打开应用都跑一轮完整同步（Argon2 + 六七个请求）。有了它，什么都没变时
  /// 冷启动也只发一个 GET。
  void noteLastRemoteMark(ManifestMark? mark) {
    _remoteMark = mark;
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
  /// 用户只是切出去看了一眼消息，不该因此多打一轮。但**检查**该做还是要做：
  /// 锁屏 / Doze 期间计时器是被冻住的，回到前台先看一眼「距上次检查多久了」，
  /// 超过一个间隔就立刻补查，而不是再等满 8 分钟。这一步是「半小时没同步」
  /// 最直接的止血点：用户一解锁，最多一个 GET 就知道有没有变化。
  Future<void> enterForeground({String reason = 'resume'}) async {
    _foreground = true;
    if (_shouldCatchUp()) {
      await _push(reason);
      return;
    }
    if (_checkOverdue()) {
      await _checkNow();
      return;
    }
    _scheduleCheck();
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

  /// 同步配置 / 授权刚变了（刚填好网盘、刚激活）：立刻按新状态重新起计时。
  ///
  /// 以前这里是「及时同步开关变了」的入口。开关去掉之后它仍然需要存在：
  /// 配置从「不能同步」变成「能同步」时，[_scheduleCheck] 之前因为闸门关着
  /// 一次都没排过计时器，不重新起的话要等下一次回前台/同步成功才会开始查。
  void noteSyncSettingsChanged() {
    _scheduleCheck();
  }

  /// 这一轮该不该补。
  bool _shouldCatchUp() {
    if (_pending) return true;
    final last = _lastSuccessAt;
    if (last == null) return true;
    return _now().difference(last) > resumeCatchUpAfter;
  }

  /// 距上次检查已经超过一个间隔了吗。
  ///
  /// 从没检查过时返回 false：没查过不代表该在回前台时立刻查一次（那会在每次
  /// 冷启动都多一个请求），交给正常的 8 分钟计时器起步就行。
  bool _checkOverdue() {
    final last = _lastCheckAt;
    if (last == null) return false;
    return _now().difference(last) >= checkInterval;
  }

  Future<bool> _push(String reason) async {
    if (!_canSync()) return false;
    // 冷却期间的自动同步一个请求都不发（reason == 'pull' 是用户自己按的，
    // 交给 controller 的冷却短路去回答）。
    if (reason != 'pull' && (_coolingDown?.call() ?? false)) {
      _pending = true;
      _scheduleCheck();
      return false;
    }
    // 一轮完整同步会改写网盘上的 manifest：旧计时作废，等它结束再重新开始。
    _checkTimer?.cancel();
    _checkTimer = null;
    try {
      return await _onSync(reason);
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
    if (!_canSync()) return;
    if (_checkRemote == null) return;
    _checkTimer = Timer(checkInterval, _checkNow);
  }

  /// 记下这一轮检查的时间与结果，并交给上层落盘。
  ///
  /// [at] 是**读到索引那一刻**的时间（发现变化之后还要跑一轮完整同步，几十秒
  /// 都可能），不传就是现在。
  void _noteCheck(SyncCheckResult result, {DateTime? at}) {
    final when = at ?? _now();
    _lastCheckAt = when;
    _lastCheckResult = result;
    _onCheck?.call(when, result);
  }

  /// 计时器到点：发**一个** manifest 请求，没变就到此为止。
  Future<void> _checkNow() async {
    _checkTimer = null;
    if (!_canSync()) return;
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
      // 检查失败也要记下来：以前这里只是「下一轮再说」，用户看到的永远是
      // 「已同步」，而实际上一个请求都没成功过。
      _noteCheck(SyncCheckResult.error);
      _scheduleCheck();
      return;
    }
    // null = 网盘上还没有索引（或还不知道目录）：没有可比的东西。
    if (mark == null) {
      _noteCheck(SyncCheckResult.noData);
      _scheduleCheck();
      return;
    }
    final previous = _remoteMark;
    if (previous != null && previous == mark) {
      // 版本号 / updatedAt 都没变：立即结束，不发任何其它请求。
      _noteCheck(SyncCheckResult.unchanged);
      _scheduleCheck();
      return;
    }
    // 变了（或者这一轮还不知道远端长什么样）：跑一轮完整同步。指纹留给
    // [noteSuccess] 更新——同步失败时它还是旧的，下一轮会再试一次。
    final checkAt = _now();
    final ok = await _push('poll');
    _noteCheck(ok ? SyncCheckResult.changed : SyncCheckResult.changedFailed,
        at: checkAt);
  }
}

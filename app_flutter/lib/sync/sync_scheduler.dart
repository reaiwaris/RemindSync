import 'dart:async';

/// 什么时候该主动同步一轮。
///
/// 网盘按请求数限流（坚果云尤其明显），所以节奏由「数据变了没有」决定，不再有
/// 定时轮询：没有本地改动、距上次成功同步又不到 [resumeCatchUpAfter] 的时候，
/// 切后台再回来也一个请求都不发。
///
/// 只有三个入口：
///
///  * [noteLocalChange]：本机增删改任务/清单之后，[debounce] 内的多次改动合并成
///    一轮（一次编辑会连着改标题、时间、标签，不能每改一个字段就同步一次）；
///  * [refreshNow]：用户下拉刷新或点「立即同步」，马上跑，不等防抖；
///  * [enterForeground]：回到前台（冷启动也算），只有「攒着没推的改动」或者
///    「距上次成功同步超过 30 分钟」才补一轮。
///
/// 限流冷却不在这里实现：503 之后 [SyncController] 自己进入 30 分钟冷却，
/// [coolingDown] 只是把这段时间里的自动同步挡掉。冷却期间攒下的改动留在
/// [_pending] 里，下一次回前台 / 下拉刷新 / 再改一条时会补发。
class SyncScheduler {
  SyncScheduler({
    required Future<void> Function(String reason) onSync,
    required bool Function() canSync,
    bool Function()? coolingDown,
    DateTime Function() now = DateTime.now,
    this.debounce = defaultDebounce,
  })  : _onSync = onSync,
        _canSync = canSync,
        _coolingDown = coolingDown,
        _now = now;

  /// 本机改动的合并窗口：30 秒内的多次改动只同步一轮。
  static const Duration defaultDebounce = Duration(seconds: 30);

  /// 回到前台时，距上次成功同步超过这么久才补一轮。
  static const Duration resumeCatchUpAfter = Duration(minutes: 30);

  final Future<void> Function(String reason) _onSync;

  /// 现在能不能同步（填好网盘 + 有同步密钥 + 已激活）。
  final bool Function() _canSync;

  /// 网盘是不是正在限流冷却中。
  final bool Function()? _coolingDown;

  final DateTime Function() _now;

  /// 本机改动的合并窗口。测试会把它调小，生产用 [defaultDebounce]。
  final Duration debounce;

  Timer? _timer;
  bool _foreground = true;

  /// 有没有「已经改过、但还没成功推上去」的本地改动。
  ///
  /// 只在同步成功（[noteSuccess]）时清掉：一轮失败之后它仍然是 true，下一次
  /// 回前台会再试一次，不会因为「30 分钟内」这个门槛把改动一直留在手机里。
  bool _pending = false;

  DateTime? _lastSuccessAt;

  DateTime? get lastSuccessAt => _lastSuccessAt;

  /// 有还没推上去的本地改动。
  bool get hasPendingChanges => _pending;

  /// 防抖计时器正在跑（还没到 30 秒）。
  bool get isWaitingForDebounce => _timer?.isActive == true;

  /// 从本地读回来的「上次成功同步」，启动时灌进来。
  void noteLastSuccessAt(DateTime? at) {
    _lastSuccessAt = at;
  }

  /// 这一轮同步成功了。
  void noteSuccess([DateTime? at]) {
    _lastSuccessAt = at ?? _now();
    _pending = false;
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
  /// 用户只是切出去看了一眼消息，不该因此多打一轮。
  Future<void> enterForeground({String reason = 'resume'}) async {
    _foreground = true;
    if (!_shouldCatchUp()) return;
    await _push(reason);
  }

  /// 切到后台：停掉防抖计时器，把还没发出去的改动记成「待推」。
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
    _pending = false;
  }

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
      return;
    }
    await _onSync(reason);
  }
}

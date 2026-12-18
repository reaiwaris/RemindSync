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

/// 自动检查为什么没在跑。
///
/// 这是给**用户**看的：同步面板上写一句「自动检查未启动（原因：未激活）」，
/// 用户就知道该去激活，而不是对着「上次检查：尚未检查」猜。调度器只给原因，
/// 文案由界面用 tr() 翻——调度器里不出现界面语言。
///
/// 以前没有这个东西：计时器没排上时面板照样写「8 分钟检查」，用户和我们都
/// 看不出它其实一次都没跑（realme 那台就是这样）。
enum SyncCheckBlock {
  /// 网盘地址 / 账号 / 应用密码没填全。
  notConfigured,

  /// 试用到期且没激活：同步闸门关着。
  notActivated,

  /// 撞上限流，控制器的 30 分钟冷却还没过去。
  coolingDown,

  /// 能同步，但轻量检查暂时发不出去（控制器还没建好 / 同步密钥还没解出来）。
  waitingForUnlock,

  /// 条件都成立、也没在检查，却没有计时器——这就是「该排没排」的 bug 状态。
  notScheduled,
}

/// 什么时候该主动同步一轮。
///
/// 网盘按请求数限流（坚果云尤其明显），所以节奏由「数据变了没有」决定：
///
///  * [noteLocalChange]：本机增删改任务/清单之后，[debounce] 内的多次改动合并成
///    一轮（一次编辑会连着改标题、时间、标签，不能每改一个字段就同步一次）；
///  * [refreshNow]：用户下拉刷新或点「立即同步」，马上跑，不等防抖；
///  * [enterForeground]：回到前台（冷启动也算），只要同步条件成立就**立刻查
///    一次**（不等 8 分钟）；只有「攒着没推的改动」或者「距上次成功同步超过
///    30 分钟」才直接补一整轮完整同步；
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
/// 前台时不论距上次检查多久都会**立刻查一次**（见 [enterForeground]），
/// 而不是再等满 8 分钟。
///
/// 限流冷却不在这里实现：503 之后 [SyncController] 自己进入 30 分钟冷却，
/// [coolingDown] 只是把这段时间里的自动同步挡掉。冷却期间攒下的改动留在
/// [_pending] 里，下一次回前台 / 下拉刷新 / 再改一条时会补发。
class SyncScheduler {
  SyncScheduler({
    required Future<bool> Function(String reason) onSync,
    required bool Function() canSync,
    bool Function()? isConfigured,
    bool Function()? isActivated,
    bool Function()? coolingDown,
    bool Function()? isSyncing,
    Future<ManifestMark?> Function()? checkRemote,
    void Function(DateTime at, SyncCheckResult result)? onCheck,
    DateTime Function() now = DateTime.now,
    this.debounce = defaultDebounce,
    this.checkInterval = defaultCheckInterval,
  })  : _onSync = onSync,
        _canSync = canSync,
        _isConfigured = isConfigured,
        _isActivated = isActivated,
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

  /// 网盘设置填全了吗（只用来把「未配置」和「未激活」分开说清楚）。
  final bool Function()? _isConfigured;

  /// 同步闸门开着吗（只用来把「未激活」和「等待解锁」分开说清楚）。
  final bool Function()? _isActivated;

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

  /// 下一次检查的计划时间；计时器没排时为 null。
  ///
  /// 只给诊断用（面板上「下次检查：约 5 分钟后」）。用户最想知道的本来就是
  /// 「它到底还打不打算查」——这个值就是回答。
  DateTime? _nextCheckAt;

  /// 一轮轻量检查正在跑（请求在飞）。这段时间里 [_checkTimer] 是 null。
  bool _checking = false;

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

  /// 自动检查的计时器已经武装好了（到点就会真的去查一次）。
  ///
  /// 和 [isWaitingForCheck] 是同一个东西，这个名字是给诊断/测试用的：
  /// 「武装」强调的是「它到点会开火」，而不只是「有个 Timer 对象」。
  bool get isCheckArmed => _checkTimer?.isActive == true;

  /// 下一轮检查的计划时间；没武装时为 null。
  DateTime? get nextCheckAt => isCheckArmed ? _nextCheckAt : null;

  /// 距下一轮检查还有几分钟（向上取整，至少 1）；没武装时为 null。
  ///
  /// 面板每 0.7 秒读一次，所以这个数字是活的：8 → 7 → … → 1。
  int? get checkMinutesLeft {
    final next = nextCheckAt;
    if (next == null) return null;
    final left = next.difference(_now());
    if (left <= Duration.zero) return 0;
    final ms = left.inMilliseconds;
    return ms <= 0 ? 0 : (ms + 59999) ~/ 60000;
  }

  /// 轻量检查是不是正在跑（请求在飞，计时器暂时为空）。
  bool get isChecking => _checking;

  /// 自动检查为什么没在跑；正在跑或已武装时为 null。
  ///
  /// 诊断用：同步面板据此写「自动检查未启动（原因：…）」。文案在界面层，
  /// 调度器只给原因码——这里不引 tr()，调度逻辑不依赖界面语言。
  SyncCheckBlock? get checkBlockedBy {
    if (!_canSync()) {
      if (!(_isConfigured?.call() ?? true)) return SyncCheckBlock.notConfigured;
      if (!(_isActivated?.call() ?? true)) return SyncCheckBlock.notActivated;
      // 配置齐了、也激活了，却还是不能同步：密钥还没解出来 / 控制器还没建好。
      return SyncCheckBlock.waitingForUnlock;
    }
    if (_coolingDown?.call() ?? false) return SyncCheckBlock.coolingDown;
    if (_checkRemote == null) return SyncCheckBlock.waitingForUnlock;
    if (_checking) return null;
    // 完整同步在跑：这一轮结束之后才会重新排检查，不是「该排没排」。
    if (_pushing) return null;
    if (isCheckArmed) return null;
    // 条件都成立却没有计时器：这就是「该排没排」的状态，要说出来。
    return SyncCheckBlock.notScheduled;
  }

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
  /// **进来就查一次**：只要同步条件成立、不在冷却期；不再看「距上次成功同步
  /// 是否满 30 分钟」，也不看「距上次检查是否满 8 分钟」——用户切回应用（或
  /// 冷启动、解锁）时正是最希望看到最新数据的时候，这是「同步不及时」最直接的
  /// 止血点：进来立刻一个 `GET manifest.bin`，变了才跑完整同步。
  ///
  /// 唯一不走轻量检查的是「攒着本机改动」或「已经太久没成功同步」：那本来就要
  /// 跑一轮完整同步（[resumeCatchUpAfter]），检查这一步就包含在里面了，不再
  /// 额外发一个 GET。完整同步结束时 [_push] 会重新起 8 分钟计时，不会和
  /// 「进来这一次」叠加成两个请求。
  ///
  /// 无论走哪条分支，最后都 [ensureCheckScheduled]：这就是「冷启动之后一定
  /// 有个计时器在跑」的保证。以前只有最后那条 `else` 分支才排计时器，前面两条
  /// 依赖 `_push` 的 finally——而 `_push` 在闸门关着时会**直接返回**，
  /// 计时器就再也没人排了。
  Future<void> enterForeground({String reason = 'resume'}) async {
    _foreground = true;
    if (_canSync() && !(_coolingDown?.call() ?? false)) {
      if (_shouldCatchUp()) {
        await _push(reason);
      } else if (_checkOverdue()) {
        // 距上次检查满一个间隔才补查：切出去看一眼消息再回来，不该多打
        // 一个请求。上一次检查 / 同步的时间从本机读回来，冷启动也按同一
        // 门槛判断，不会因为重启就多查一次。
        await _checkNow();
      }
    }
    ensureCheckScheduled();
  }

  /// 距上一次跟网盘打过交道（轻量检查或完整同步成功）超过一个检查间隔了吗？
  ///
  /// 完整同步成功之后也算「刚查过」：[noteSuccess] 只记了同步时间，如果这里
  /// 只看轻量检查时间，一次完整同步之后切回前台还会马上多查一个 GET。取两者
  /// 里更晚的那个，同步刚结束的 8 分钟内不重复检查。
  bool _checkOverdue() {
    DateTime? last = _lastCheckAt;
    final success = _lastSuccessAt;
    if (success != null && (last == null || success.isAfter(last))) last = success;
    if (last == null) return false;
    return _now().difference(last) >= checkInterval;
  }

  /// 切到后台：停掉本机改动的防抖，也停掉轻量检查。
  ///
  /// **后台不轮询**（和桌面版一致）：Android 上自启动 / 后台不限制会让进程
  /// 存活很久，每 8 分钟一个请求累积起来正好撞上坚果云的按请求数限流。
  /// 后台期间本机改动只记成「待推」，回到前台（且距上次检查满一个间隔）
  /// 再补查。
  void enterBackground() {
    _foreground = false;
    if (_timer?.isActive == true) _pending = true;
    _timer?.cancel();
    _timer = null;
    _checkTimer?.cancel();
    _checkTimer = null;
    _nextCheckAt = null;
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
    _nextCheckAt = null;
    _pending = false;
    _remoteMark = null;
  }

  /// 同步配置 / 授权刚变了（刚填好网盘、刚激活）：按新状态把检查接回来。
  ///
  /// 以前这里是「及时同步开关变了」的入口。现在它只是 [ensureCheckScheduled]
  /// 的别名：已经武装着就什么都不做（不会把 8 分钟重新计时）。
  void noteSyncSettingsChanged() {
    ensureCheckScheduled();
  }

  /// **幂等地**保证自动检查已经武装好。
  ///
  /// 这是整个「8 分钟检查」唯一的守门人：设置加载完成、回到前台、保存设置、
  /// 激活成功、同步成功之后都调它一次。
  ///
  /// 为什么需要它：[_scheduleCheck] 在闸门关着时会静默返回，而以前**没有任何
  /// 地方会再来问一次**。冷启动那一下如果 `_canSync()` 恰好处在 false（设置还
  /// 没读完 / 授权还没读出来 / 冷却中），计时器就永远不会排上，面板上只能看到
  /// 「上次检查：尚未检查」。`ensureCheckScheduled` 把这些入口统一成一句
  /// 「现在能查就排上」，不再依赖某一条具体路径恰好在那一刻成立。
  ///
  /// 幂等：计时器已经在跑就原样返回——重复调用绝不会排出两个一次性计时器
  /// （两个计时器各跑各的，等于把间隔减半、请求翻倍）。
  void ensureCheckScheduled() {
    if (!_foreground) return;
    if (_checking) return;
    if (isCheckArmed) return;
    if (!_canSync()) return;
    if (_checkRemote == null) return;
    if (_coolingDown?.call() ?? false) return;
    _scheduleCheck();
  }

  /// 这一轮该不该补。
  bool _shouldCatchUp() {
    if (_pending) return true;
    final last = _lastSuccessAt;
    if (last == null) return true;
    return _now().difference(last) > resumeCatchUpAfter;
  }

  /// 一轮完整同步正在跑（严格单飞）。
  bool _pushing = false;

  /// 同步在跑的时候又有人要同步：合并成「跑完再补一轮」，不再并发发一套请求。
  bool _queuedPush = false;

  Future<bool> _push(String reason) async {
    if (!_canSync()) return false;
    // 冷却期间的自动同步一个请求都不发（reason == 'pull' 是用户自己按的，
    // 交给 controller 的冷却短路去回答）。
    if (reason != 'pull' && (_coolingDown?.call() ?? false)) {
      _pending = true;
      _scheduleCheck();
      return false;
    }
    if (_pushing) {
      // 严格单飞：同一时刻只有一轮完整同步在碰网盘。后到的触发（切前台 /
      // 保存设置 / 检查发现变化）合并成一次「跑完再补一轮」——以前这些可以
      // 各发一套请求，请求数直接翻倍，正是限流的主要来源之一。
      _queuedPush = true;
      return false;
    }
    _pushing = true;
    // 一轮完整同步会改写网盘上的 manifest：旧计时作废，等它结束再重新开始。
    _checkTimer?.cancel();
    _checkTimer = null;
    _nextCheckAt = null;
    var current = reason;
    var result = false;
    try {
      do {
        _queuedPush = false;
        result = await _onSync(current);
        // 排队的那一轮用 poll：它往往来自后台的轻量检查，不要求窗口可见。
        current = 'poll';
      } while (_queuedPush &&
          _canSync() &&
          !(_coolingDown?.call() ?? false));
    } finally {
      _pushing = false;
      _scheduleCheck();
    }
    return result;
  }

  /// 排下一次轻量检查。任何一条闸门不成立就不排（回到前台 / 同步成功时会再排）。
  ///
  /// **后台不排**：切后台时 [enterBackground] 会取消计时器；回到前台后
  /// [ensureCheckScheduled] 重新武装。
  ///
  /// 内部原语：它会把已有的计时器换掉（同步结束要**重新计时**）。要让「该有
  /// 计时器时一定有」，请用 [ensureCheckScheduled]。
  void _scheduleCheck() {
    _checkTimer?.cancel();
    _checkTimer = null;
    _nextCheckAt = null;
    // 完整同步在跑：等 [SyncScheduler._push] 的 finally 里再排——同步成功时
    // noteSuccess 也会调到这里，那时计时必须从「这一轮真正结束」重新算，
    // 不能在同步中途就把 8 分钟的计时武装上。
    if (_pushing) return;
    if (!_foreground) return;
    if (!_canSync()) return;
    if (_checkRemote == null) return;
    // 冷却期不排：每 8 分钟去撞一次 503 只会封得更久。冷却结束之后由回前台 /
    // 保存设置 / 下一次同步成功（它们都调 [ensureCheckScheduled]）重新武装。
    if (_coolingDown?.call() ?? false) return;
    _checkTimer = Timer(checkInterval, _checkNow);
    _nextCheckAt = _now().add(checkInterval);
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

  /// 计时器到点（或刚进来要查）：发**一个** manifest 请求，没变就到此为止。
  Future<void> _checkNow() async {
    // 后台 / 锁屏不查：见 [enterBackground] 与 [_scheduleCheck]。
    if (!_foreground) return;
    // 一次轻量检查正在飞：不再发第二个（回前台恰好撞上计时器检查时，以前
    // 会并行两个 GET；检查中的那一轮结束后会自己排下一次）。
    if (_checking) return;
    // 把已经排着的计时器取消掉再立即检查：否则这一轮查完、新计时器排上，
    // 旧计时器到点还会再查一次——同一段窗口里多出一个请求。
    _checkTimer?.cancel();
    _checkTimer = null;
    _nextCheckAt = null;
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
    // 调度器自己有一轮完整同步在跑（哪怕 HomeShell 还没把 syncing 置上）。
    if (_pushing) {
      _scheduleCheck();
      return;
    }
    final check = _checkRemote;
    if (check == null) return;
    _checking = true;
    try {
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
      // 检查请求在飞的这段时间里，已经有人启动了一轮完整同步（本机改动 /
      // 回前台 / 保存设置）：它会读同一份 manifest 并把变化拉下来，不再叠
      // 第二轮完整同步。等那一轮结束 [noteSuccess] 会更新基线并重新排计时。
      if (_pushing || (_isSyncing?.call() ?? false)) {
        _noteCheck(SyncCheckResult.changed, at: checkAt);
        _scheduleCheck();
        return;
      }
      final ok = await _push('poll');
      _noteCheck(ok ? SyncCheckResult.changed : SyncCheckResult.changedFailed,
          at: checkAt);
    } finally {
      _checking = false;
    }
  }
}

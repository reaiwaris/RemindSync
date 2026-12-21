import 'dart:convert';
import '../l10n/app_locale.dart';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

import '../crypto/key_derivation.dart';
import 'manifest_mark.dart';
import 'sync_engine.dart';
import 'sync_settings.dart';
import 'sync_store.dart';
import 'vault.dart';

/// 同步失败的机器可读分类。
///
/// 以前上层靠 `text.contains('请求太频繁')` / `contains('先解锁')` 认错误：文案一旦
/// 翻译成别的语言就认不出来，限流冷却、解锁提示这些分支会悄悄失效。分类跟着
/// 异常走，不跟文案走。
enum SyncErrorKind {
  throttled,
  locked,
  missingVault,

  /// 网盘上已经有一份 `vault.bin`，创建被拒绝了。
  ///
  /// 界面靠它把「创建第一份」切回「填另一台的 12 词」：这不是配置错误，是
  /// 这台设备不该再当第一台。
  vaultExists,
}

/// 带分类的同步失败。[message] 已经翻译好，可以直接显示给用户。
class SyncFailure implements Exception {
  const SyncFailure(this.kind, this.message, {this.retryAfter});

  final SyncErrorKind kind;
  final String message;

  /// 服务器在 `Retry-After` 里要求的等待时长（限流时才有）。
  final Duration? retryAfter;

  @override
  String toString() => message;
}

/// Owns the keys and the engine for one set of sync settings.
///
/// ## How the keys are obtained
///
/// This is the desktop client's handshake, reproduced:
///
/// 1. `GET vault.bin` — plaintext JSON holding the master key wrapped one or more ways.
/// 2. `KEK = Argon2id13("remindsync:recovery:v1:<words>", salt, opslimit, memlimit)`,
///    with the salt and cost read from the vault's own `kdf` block.
/// 3. `master = AES-KW-unwrap(KEK, wrap.ciphertext)` (or XChaCha20-Poly1305 when the
///    vault says so).
/// 4. The three subkeys come from `crypto_kdf_derive_from_key`, which
///    `KeyDerivation` now reproduces byte for byte.
///
/// The consequence is that the phone needs **the same 12-word recovery code the
/// desktop printed**, not a passphrase of its own. An earlier version invented a
/// "同步口令" field; it derived a perfectly valid key that no other client could ever
/// reproduce, which is worse than useless because it looks like it worked.
///
/// The other half of that handshake is [createVaultOnDrive]: when the drive is
/// empty there is nothing to unlock, so any device may become the first one by
/// minting a random master key and publishing a vault that wraps it both ways.
class SyncController {
  SyncController({
    required this.store,
    required this.deviceId,
    this.client,
    this.onRateLimitChanged,
  });

  /// The store the engine reads and writes through.
  ///
  /// Typed as the [SyncStore] interface rather than the app's SQLite store: the
  /// controller never touches storage itself — it only hands it to the engine —
  /// so a test can pass an in-memory one instead of opening a database.
  final SyncStore store;
  final String deviceId;

  /// 走 HTTP 的客户端；为 null 时用默认的（生产就是这样）。
  ///
  /// 「轻量检查」以前只能对着真实网盘测，因为它自己 new 了一个 [SyncEngine]、
  /// 谁也插不进假客户端。现在可以：[checkManifestMark] 用它，测试就能用
  /// `MockClient` 断言「冷启动 + 目录留空」时到底打了哪个 URL。
  final http.Client? client;

  /// 限流冷却变化时通知上层落盘；没有回调（测试）也不影响行为。
  final void Function()? onRateLimitChanged;

  /// 整个 controller 共用的客户端：连接可以复用，测试也能换掉。
  ///
  /// 以前解锁 / 探测这些路径直接用 `http.get` 新建客户端，测试插不进桩，
  /// 每次请求也都是一条新连接。现在统一走这里。
  late final http.Client _ownedClient = http.Client();
  http.Client get _http => client ?? _ownedClient;

  Uint8List? _contentKey;
  Uint8List? _nameKey;

  /// 主密钥本身。只有在解锁之后才拿得到，重新生成 12 词密钥时要用它重新包一次。
  Uint8List? _masterKey;

  String? _fingerprint;
  String? _unlockedFor;

  /// 网盘上确认存在 `vault.bin` 吗。
  ///
  /// 只有 [_resolveRoot] 找到它、或者 [_fetchVault] 成功读到它之后才是 true。
  /// 设置页靠它决定「重新生成 12 词」这个按钮该不该出现：空网盘上这个操作
  /// 必然失败，它本质是**轮换**已有的钥匙，不是创建第一把。
  bool _hasVault = false;
  bool get hasVault => _hasVault;

  String? get fingerprint => _fingerprint;
  bool get isUnlocked => _contentKey != null;

  /// 上一轮成功同步之后网盘上那份 `manifest.bin` 的指纹。
  ///
  /// 轻量检查（每 8 分钟一个 GET）拿它当基线：网盘上读回来的指纹和它一样，
  /// 就说明这一轮之后没人动过索引，一个请求到此为止；不一样才跑完整同步。
  ManifestMark? _lastManifestMark;
  ManifestMark? get lastManifestMark => _lastManifestMark;

  SyncConfig _configFor(SyncSettings settings) {
    return SyncConfig(
      url: settings.url.trim(),
      username: settings.username.trim(),
      password: settings.password,
      // Empty means "work it out": see [_resolveRoot]. The desktop puts its files
      // in a folder called `remindsync` under the address it was given, so that
      // is the first place to look — otherwise the two clients sit in two
      // different folders on the same drive and never see each other.
      root: _resolvedRoot ?? settings.root.trim(),
    );
  }

  /// The folder the two clients share, once it has been worked out.
  String? _resolvedRoot;

  /// The `url|root` pair [_resolvedRoot] belongs to.
  String? _resolvedFor;

  /// The folder this device ended up talking to.
  ///
  /// Shown in the sync dialog: "网盘 dav.jianguoyun.com / 目录 remindsync"是用户
  /// 排查「为什么两边不同步」时要看的第一行。
  String get resolvedRoot => _resolvedRoot ?? '';

  /// 记着「上次同步用的是哪个目录」；换了目录就把本机的同步状态清掉。
  ///
  /// 这是「原有数据不过去」的成因：手机以前把任务推到了另一个目录（或者用
  /// 另一把钥匙推的），本机记着"这些字段已经发过"，于是新目录里一条都没有，
  /// 两边却都显示"已同步"。清掉之后下一轮会把本地任务整份重新发一遍——远端
  /// 按字段时间戳合并，是合并不是覆盖。
  Future<void> _ensureRootMatchesStore() async {
    final root = _resolvedRoot ?? '';
    try {
      final previous = await store.readState('syncRoot');
      if (previous == root) return;
      if (previous != null) await store.resetSyncState();
      await store.writeState('syncRoot', root);
      // 换了目录 = 换了一份 manifest：旧的指纹不再是「网盘上现在长什么样」。
      _lastManifestMark = null;
    } on Object catch (error) {
      // 清不掉也不该挡住这一轮同步：最坏情况是这一轮少发几条。
      debugPrint('reset sync state failed: $error');
    }
  }

  /// 换了同步密钥（同一目录里出现了一把新的 vault）时，旧 vault 留下的
  /// “这些字段已经同步过”的记录必须作废，否则本机原有任务会被当成已上传，
  /// 新 vault 里只有之后新建的任务。桌面端早已按 vault 指纹拦住这种情况，
  /// 手机端以前只比较目录，所以换过密钥后会漏掉整份旧清单。
  ///
  /// 指纹第一次落盘时，用 vault 的 createdAt 与上次成功同步时间判断是不是
  /// 新 vault：旧版本没有记录过指纹，但旧 vault 必然早于本机上次同步；新
  /// vault 则一定是在上次同步之后才被造出来的。只有确认是新 vault 才清，
  /// 避免普通升级把所有用户的任务整份重推一遍。
  Future<void> _ensureVaultMatchesStore(int? vaultCreatedAt) async {
    final fingerprint = _fingerprint ?? '';
    try {
      final previous = await store.readState('syncVault');
      final root = await store.readState('syncRoot');
      var reset = false;
      if (previous != null) {
        reset = previous != fingerprint;
      } else if (root != null) {
        final raw = await store.readState('lastSyncAt');
        final last = raw == null ? null : DateTime.tryParse(raw);
        reset = last != null &&
            vaultCreatedAt != null &&
            vaultCreatedAt > last.millisecondsSinceEpoch;
      }
      if (reset) {
        await store.resetSyncState();
        if (root != null) await store.writeState('syncRoot', root);
        _lastManifestMark = null;
      }
      await store.writeState('syncVault', fingerprint);
    } on Object catch (error) {
      debugPrint('reset sync state for vault failed: $error');
    }
  }

  /// 探测目录时顺手读到的 `vault.bin` 正文。
  ///
  /// 以前 `_resolveRoot` 为了确认目录 GET 一次 `vault.bin`（拿到就扔），紧接着
  /// `_fetchVault` 又 GET 一次同一份文件：冷启动一次同步白多一个请求。现在
  /// 探测读到正文就存下来，`unlock` 直接用它；**每次 `_resolveRoot` 开头都会
  /// 清掉**，所以它只服务当次调用，不会变成永久的缓存（解锁本来要求每次重读，
  /// 因为电脑端可能重新包过钥匙）。
  String? _vaultProbeText;

  /// Work out which folder inside the drive holds the vault.
  ///
  /// A filled-in 同步目录 is used as typed — but the *address* can still differ
  /// between the two clients, and that is the failure that looks most like
  /// "both say synced, nothing arrives":
  ///
  ///  * 坚果云 mounts WebDAV under `/dav`, and the desktop's settings page saves
  ///    `https://dav.jianguoyun.com/dav`. A phone that was typed the bare host
  ///    writes to `https://dav.jianguoyun.com/remindsync` instead — a folder on
  ///    the same drive that no other client ever looks at. Both sides sync
  ///    happily, forever, into two different folders.
  ///  * The desktop puts everything in `remindsync/` under the address.
  ///
  /// So: if the address has no path of its own, the `/dav` form is tried first,
  /// then the address as typed. Whichever folder actually has a `vault.bin`
  /// wins, and the winner is written back into the settings (see
  /// `resolvedRoot`), so the two clients end up on one path.
  Future<void> _resolveRoot(SyncSettings settings) async {
    final key = '${settings.url.trim()}|${settings.root.trim()}';
    _vaultProbeText = null;
    if (_resolvedFor == key) return;

    final candidates = _candidateRoots(settings);
    for (final root in candidates) {
      final vaultJson = await _readVaultAt(settings, root);
      if (vaultJson != null) {
        _resolvedRoot = root;
        _resolvedFor = key;
        _hasVault = true;
        _vaultProbeText = vaultJson;
        return;
      }
    }
    // 一个都没有：停在用户填的那个目录上（留空就是地址本身），让解锁那一步
    // 说「这里没有密钥文件」，而不是把地址悄悄换成猜出来的那个。
    _resolvedRoot = settings.root.trim();
    _resolvedFor = key;
    _hasVault = false;
  }

  /// 候选目录，最可能是电脑端那个的排在前面。
  ///
  /// 返回的是相对「地址」的路径（`dav/remindsync` 这种），可以直接交给
  /// [SyncConfig.scopedUrl] 拼成完整 URL。
  static List<String> _candidateRoots(SyncSettings settings) {
    final url = settings.url.trim().replaceAll(RegExp(r'/+$'), '');
    final typed = settings.root.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    final names = typed.isNotEmpty ? <String>[typed] : <String>['remindsync', ''];

    // 地址自己带路径（`.../dav`、`.../remote.php/dav/files/我`）就不再猜了。
    final path = Uri.tryParse(url)?.path ?? '';
    final prefixes = path.isEmpty || path == '/'
        ? <String>['dav', '']
        : <String>[''];

    final roots = <String>[];
    for (final prefix in prefixes) {
      for (final name in names) {
        // 上一轮落盘的目录可能已经带着 `dav/`（例如 url 没写路径时解析出来的
        // `dav/remindsync`）。再拼一次前缀就成了 `dav/dav/remindsync`，那是一个
        // 不存在的地址，白多一个 404 请求。
        final root =
            prefix.isNotEmpty && (name == prefix || name.startsWith('$prefix/'))
                ? name
                : <String>[prefix, name]
                    .where((part) => part.isNotEmpty)
                    .join('/');
        if (root.isNotEmpty && !roots.contains(root)) roots.add(root);
      }
    }
    return roots;
  }

  /// `<url>/<root>/vault.bin` 的正文；不存在（或网络失败）时返回 null。
  Future<String?> _readVaultAt(SyncSettings settings, String root) async {
    final config = SyncConfig(
      url: settings.url.trim(),
      username: settings.username.trim(),
      password: settings.password,
      root: root,
    );
    final uri = Uri.parse('${config.scopedUrl()}/${VaultFile.path}');
    try {
      final response = await _http
          .get(uri, headers: _authFor(config))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      return utf8.decode(response.bodyBytes);
    } on Object {
      return null;
    }
  }

  Map<String, String> _authFor(SyncConfig config) {
    final token = base64Encode(utf8.encode('${config.username}:${config.password}'));
    return {
      'authorization': 'Basic $token',
    };
  }

  /// 这一轮在跟哪个地址说话，写成 `地址/目录` 的样子，报错时用得上。
  String _where(String? url) {
    final base = (url ?? '').trim();
    final root = _resolvedRoot ?? '';
    if (root.isEmpty) return base;
    return '${base.replaceAll(RegExp(r'/+$'), '')}/$root';
  }

  /// Read `vault.bin` from the drive and return its text.
  Future<String> _fetchVault(SyncSettings settings) async {
    final config = _configFor(settings);
    final uri = Uri.parse('${config.scopedUrl()}/${VaultFile.path}');
    final http.Response response;
    try {
      response = await _http
          .get(uri, headers: _authFor(config))
          .timeout(const Duration(seconds: 20));
    } on Object catch (error) {
      // 503 单独说清楚：这是「请求太频繁被临时拦了」，不是配置错了。
      final text = describeNetworkError(error);
      if (text.contains('503') || text.contains('429')) {
        throw SyncFailure(
            SyncErrorKind.throttled,
            tr('网盘临时限制访问（请求太频繁），请过几分钟再同步'));
      }
      throw StateError(tr('无法访问网盘：{msg}', args: {'msg': '$text'}));
    }
    if (response.statusCode == 429 || response.statusCode == 503) {
      throw SyncFailure(
          SyncErrorKind.throttled,
          tr('网盘临时限制访问（请求太频繁），请过几分钟再同步'),
          retryAfter: SyncEngine.retryAfterOf(response.headers));
    }
    if (response.statusCode == 401) {
      throw StateError(tr('网盘账号或应用密码不正确（401）'));
    }
    if (response.statusCode == 404) {
      _hasVault = false;
      throw SyncFailure(
          SyncErrorKind.missingVault,
          tr('{path}/vault.bin 不存在 —— 请先在另一台设备上同步一次，或者在「同步目录」里填上那台设备用的文件夹',
              args: {'path': _where(settings.url)}));
    }
    if (response.statusCode != 200) {
      throw StateError(tr('读取同步密钥文件失败：HTTP {code}', args: {'code': '${response.statusCode}'}));
    }
    _hasVault = true;
    return utf8.decode(response.bodyBytes);
  }

  /// Derive the subkeys from the recovery code. Re-running with the same code is free.
  Future<void> unlock(SyncSettings settings) async {
    if (settings.url.trim().isEmpty ||
        settings.username.trim().isEmpty ||
        settings.password.isEmpty) {
      throw StateError(tr('请先填写服务器地址、账号和应用密码'));
    }
    final code = settings.credential.trim();
    if (code.isEmpty) throw StateError(tr('请填写同步密钥'));

    // 先确定这一轮走哪个目录，再决定能不能跳过解锁。
    //
    // 目录换了（例如手机终于找到电脑端那个 /dav/... 目录），本机「已经同步过」
    // 的记录也要跟着作废。`_resolveRoot` 自己带缓存，网上不会多问。
    await _resolveRoot(settings);
    await _ensureRootMatchesStore();
    if (_contentKey != null && _unlockedFor == code) return;

    // The vault is re-read on every unlock on purpose: the desktop may have re-wrapped
    // the key (new salt, new recovery code) since this device last synced.
    //
    // 但 `_resolveRoot` 刚刚为了确认目录读过同一份文件（每次调用开头都清缓存，
    // 所以这只会是「这一次」读到的）：用它就行，别再 GET 第二遍。
    final probed = _vaultProbeText;
    _vaultProbeText = null;
    final vaultJson = probed ?? await _fetchVault(settings);
    _hasVault = true;
    final vault = VaultFile.parse(vaultJson);
    final decodedVault = jsonDecode(vaultJson);
    final vaultCreatedAt = decodedVault is Map
        ? (decodedVault['createdAt'] as num?)?.toInt()
        : null;
    final Uint8List master;
    try {
      master = await VaultFile.unlockWithCredential(
          vault: vault, credential: code);
    } on FormatException catch (error) {
      // 打不开有两种完全不同的原因，用户没法从「密钥不正确」里分辨：
      // 一是他自己填错了，二是网盘上那份 vault.bin 是别人的旧文件——电脑端
      // 以前只在「远端变了」时才重发自己的 vault，一旦远端被一份陈旧文件占住，
      // 就永远修不好，手机端每次都读到一个谁也打不开的文件。
      throw FormatException(
        tr('{msg} · 如果同步密钥没有配错，那这份密钥文件八成是旧的：先在另一台设备上「同步」一次，'
            '再回来试试。', args: {'msg': '${error.message}'}),
      );
    }
    final keys = await KeyDerivation.subkeys(master);

    _contentKey = keys.content;
    _nameKey = keys.name;
    _masterKey = master;
    _fingerprint = KeyDerivation.fingerprint(master);
    _unlockedFor = code;
    await _ensureVaultMatchesStore(vaultCreatedAt);
  }


  /// 探测网盘上有没有 `vault.bin`，顺便把同步目录定下来。
  ///
  /// 设置页在用户填完地址/账号/密码后主动调一次：结果决定界面显示「创建第一份」
  /// 还是「填另一台的 12 词」。返回 true = 网盘上已经有。
  ///
  /// 不复用上一次的目录缓存：用户可能刚在网盘上删掉或换过文件，缓存会让界面
  /// 一直停在过期的判断上。
  Future<bool> probeVault(SyncSettings settings) async {
    if (!settings.isComplete) {
      _hasVault = false;
      return false;
    }
    _resolvedFor = null;
    await _resolveRoot(settings);
    return _hasVault;
  }

  /// 创建 vault 成功、但「第一轮把本机任务推上去」没成功时的原因。
  ///
  /// 这句话不能当异常抛：vault 已经建好，12 词只在这一次返回，丢了就再也看不到。
  /// 界面把它写进同步回执，下一轮自动同步会再试。
  String? _lastCreateWarning;
  String? get lastCreateWarning => _lastCreateWarning;

  /// 网盘上还没有 vault.bin 时，用这台设备创建第一份。返回 12 词恢复码。
  ///
  /// 和桌面端的 `createVault(passphrase)` 同一个做法：**随机**生成 32 字节主密钥，
  /// 再用两种方式各包一份写进 `vault.bin`（口令 + 12 词）。主密钥不是从口令推
  /// 出来的，所以以后换口令、重新生成 12 词都不动数据。
  ///
  /// 绝不覆盖：网盘上任何候选目录里已经有 `vault.bin` 就失败。那里面可能是另一
  /// 台设备的数据，和一把还没抄下来的钥匙。
  ///
  /// [opsLimit] / [memLimit] 是 Argon2id 的代价，默认与桌面端一致；测试传小值
  /// 可以让「创建 + 解锁」跑得快一些。它们会写进文件，读的一方照着算。
  Future<List<String>> createVaultOnDrive(
    SyncSettings settings,
    String passphrase, {
    Random? random,
    int opsLimit = VaultFile.defaultOpsLimit,
    int memLimit = VaultFile.defaultMemLimit,
  }) async {
    if (!settings.isComplete) {
      throw StateError(tr('请先填写服务器地址、账号和应用密码'));
    }
    final pass = passphrase.trim();
    if (pass.length < 8) {
      throw StateError(tr('主口令至少 8 个字符'));
    }

    // 1. 网盘上已经有一份了吗？有就停在这里——创建是「第一台设备」才做的事。
    await probeVault(settings);
    if (_hasVault) {
      throw SyncFailure(SyncErrorKind.vaultExists, _vaultExistsMessage);
    }

    // 2. 目录：用户填了就照他填的，留空用桌面端的默认目录 remindsync。
    //
    // 不能沿用 [_resolveRoot] 的兜底值（留空 = 地址本身）：电脑端默认把文件放在
    // `remindsync/` 里，手机要是在地址根上建 vault，电脑永远找不到它。
    final root = _rootForCreation(settings);
    _resolvedRoot = root;
    _resolvedFor = '${settings.url.trim()}|${settings.root.trim()}';
    final config = _configFor(settings);

    // 3. 随机主密钥 + 双包装的 vault 文件。
    final rng = random ?? Random.secure();
    final master = Uint8List.fromList(
        List<int>.generate(KeyDerivation.masterKeyLength, (_) => rng.nextInt(256)));
    final created = await VaultFile.create(
      passphrase: pass,
      masterKey: master,
      label: deviceNameFor(settings),
      random: rng,
      opsLimit: opsLimit,
      memLimit: memLimit,
    );

    // 4. 上传。先 GET 探一次（200 = 已经有），再带 `If-None-Match: *` 写。
    final uri = Uri.parse('${config.scopedUrl()}/${VaultFile.path}');
    try {
      final probe = await _http
          .get(uri, headers: _authFor(config))
          .timeout(const Duration(seconds: 20));
      if (probe.statusCode == 200) {
        _hasVault = true;
        throw SyncFailure(SyncErrorKind.vaultExists, _vaultExistsMessage);
      }
      if (probe.statusCode != 404) _throwVaultWriteStatus(probe.statusCode);

      var response = await _putVault(config, uri, created.vaultJson);
      if (response.statusCode == 404 || response.statusCode == 409) {
        // 目录还不存在。新账号的第一台设备就走到这里：先建目录，再写一次。
        await _ensureFoldersForCreate(config, settings);
        response = await _putVault(config, uri, created.vaultJson);
      }
      if (response.statusCode >= 300) {
        _throwVaultWriteStatus(response.statusCode);
      }
    } on SyncFailure {
      rethrow;
    } on StateError {
      // 401 / 403 之类已经是给人看的一句话了。
      rethrow;
    } on Object catch (error) {
      final text = describeNetworkError(error);
      if (text.contains('503') || text.contains('429')) {
        noteRateLimited();
        throw SyncFailure(
            SyncErrorKind.throttled, tr('网盘临时限制访问（请求太频繁），请过几分钟再同步'));
      }
      throw StateError(tr('无法访问网盘：{msg}', args: {'msg': text}));
    }

    // 5. 本地生效：走的还是 [unlock] 的那套派生，没有第二条路径。
    _hasVault = true;
    _masterKey = master;
    final keys = await KeyDerivation.subkeys(master);
    _contentKey = keys.content;
    _nameKey = keys.name;
    _fingerprint = KeyDerivation.fingerprint(master);
    final credential = created.words.join(' ');
    _unlockedFor = credential;

    // 6. 本机现有任务整份推一次。
    //
    // 先清掉「已经同步过」的记录：这是一份新 vault，网盘上的文件全是新的，不清
    // 的话引擎会以为本地没有变化，一条也推不上去（以前换目录踩过同一个坑）。
    _lastCreateWarning = null;
    try {
      await store.resetSyncState();
      await store.writeState('syncRoot', _resolvedRoot ?? '');
      await store.writeState('syncVault', _fingerprint ?? '');
      final first = engine(settings);
      final outcome = await first.syncOnce();
      final written = first.lastWrittenManifestMark;
      if (written != null) _lastManifestMark = written;
      if (outcome.ok) {
        _rateLimitStreak = 0;
        onRateLimitChanged?.call();
      }
      if (!outcome.ok) _lastCreateWarning = outcome.message;
    } on Object catch (error) {
      // vault 已经建好、12 词已经在手上：这里失败只是「第一轮上传没成功」，
      // 绝不能把 12 词吞掉。
      _lastCreateWarning = _explain(error);
    }
    try {
      // 让另一台设备在列表里马上看见这台。
      await engine(settings).publishPresence();
      _lastPresenceAt = DateTime.now();
    } on Object catch (error) {
      debugPrint('presence after create failed: $error');
    }
    return created.words;
  }

  /// 「网盘里已经有数据」那句话，两处（探测到 200 / 写入回 412）共用。
  String get _vaultExistsMessage =>
      tr('网盘里已经有数据，不能覆盖；请用另一台设备的 12 词来解锁');

  /// **重建**网盘上的 `vault.bin`：这台设备重新生成一把钥匙，覆盖掉旧文件。
  ///
  /// 只有一种情况该用它：网盘上那份密钥文件已经被别的设备换掉（典型是旧的
  /// 电脑端版本会把自己的密钥传上去），本机这把钥匙再也打不开它——于是每次
  /// 同步都报「同步密钥不正确，或数据已损坏」。这时候两台设备各自拿着一把
  /// 谁也打不开对方的钥匙，靠填词是走不出来的。
  ///
  /// 做法和「第一台设备创建」完全一样（新的随机主密钥 + 新的 12 词），区别只
  /// 在于**允许覆盖**。所以：
  ///   * 本机的任务不会丢，创建完会整份推上去（见第 6 步）；
  ///   * 其它设备需要**用这串新 12 词重新连一次**，旧词再也不通；
  ///   * 调用方必须先让用户明确确认，这是一次不可撤销的换钥匙。
  Future<List<String>> rebuildVaultOnDrive(
    SyncSettings settings,
    String passphrase, {
    Random? random,
    int opsLimit = VaultFile.defaultOpsLimit,
    int memLimit = VaultFile.defaultMemLimit,
  }) async {
    if (!settings.isComplete) {
      throw StateError(tr('请先填写服务器地址、账号和应用密码'));
    }
    final pass = passphrase.trim();
    if (pass.length < 8) {
      throw StateError(tr('主口令至少 8 个字符'));
    }

    // 目录照旧：用户填了就照他填的，留空用桌面端的默认目录。
    final root = _rootForCreation(settings);
    _resolvedRoot = root;
    _resolvedFor = '${settings.url.trim()}|${settings.root.trim()}';
    final config = _configFor(settings);

    final rng = random ?? Random.secure();
    final master = Uint8List.fromList(
        List<int>.generate(KeyDerivation.masterKeyLength, (_) => rng.nextInt(256)));
    final created = await VaultFile.create(
      passphrase: pass,
      masterKey: master,
      label: deviceNameFor(settings),
      random: rng,
      opsLimit: opsLimit,
      memLimit: memLimit,
    );

    final uri = Uri.parse('${config.scopedUrl()}/${VaultFile.path}');
    try {
      var response =
          await _putVault(config, uri, created.vaultJson, overwrite: true);
      if (response.statusCode == 404 || response.statusCode == 409) {
        // 目录还不存在（或网盘拒绝直接覆盖），建好目录再写一次。
        await _ensureFoldersForCreate(config, settings);
        response =
            await _putVault(config, uri, created.vaultJson, overwrite: true);
      }
      if (response.statusCode >= 300) {
        _throwVaultWriteStatus(response.statusCode);
      }
    } on SyncFailure {
      rethrow;
    } on StateError {
      rethrow;
    } on Object catch (error) {
      final text = describeNetworkError(error);
      if (text.contains('503') || text.contains('429')) {
        noteRateLimited();
        throw SyncFailure(
            SyncErrorKind.throttled, tr('网盘临时限制访问（请求太频繁），请过几分钟再同步'));
      }
      throw StateError(tr('无法访问网盘：{msg}', args: {'msg': text}));
    }

    // 本机切到新钥匙。
    _hasVault = true;
    _masterKey = master;
    final keys = await KeyDerivation.subkeys(master);
    _contentKey = keys.content;
    _nameKey = keys.name;
    _fingerprint = KeyDerivation.fingerprint(master);
    _unlockedFor = created.words.join(' ');

    // 整份重推一次：换钥匙之后网盘上的旧文件都是别人钥匙下的密文。
    _lastCreateWarning = null;
    try {
      await store.resetSyncState();
      await store.writeState('syncRoot', _resolvedRoot ?? '');
      await store.writeState('syncVault', _fingerprint ?? '');
      final first = engine(settings);
      final outcome = await first.syncOnce();
      final written = first.lastWrittenManifestMark;
      if (written != null) _lastManifestMark = written;
      if (outcome.ok) _rateLimitStreak = 0;
      if (!outcome.ok) _lastCreateWarning = outcome.message;
    } on Object catch (error) {
      _lastCreateWarning = _explain(error);
    }
    try {
      await engine(settings).publishPresence();
      _lastPresenceAt = DateTime.now();
    } on Object catch (error) {
      debugPrint('presence after rebuild failed: $error');
    }
    return created.words;
  }

  /// 创建时用哪个目录：用户填了就照他填的，留空就是桌面端的默认 `remindsync`。
  static String _rootForCreation(SyncSettings settings) {
    final typed = settings.root.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    return typed.isEmpty ? 'remindsync' : typed;
  }

  /// 带 `If-None-Match: *` 写 vault.bin。
  ///
  /// 这个头是「只在文件不存在时才写」：网盘里已经有一份的时候服务器要回 412，
  /// 于是连竞态窗口里都不会覆盖别人的 vault。
  Future<http.Response> _putVault(
      SyncConfig config, Uri uri, String vaultJson,
      {bool overwrite = false}) {
    return _http
        .put(
          uri,
          headers: {
            ..._authFor(config),
            'content-type': 'application/json; charset=utf-8',
            // 默认**绝不覆盖**：创建是「第一台设备」的事，网盘上已有别人的
            // vault 时必须失败。只有「重建」这一条用户明确确认过的路径才传
            // overwrite: true。
            if (!overwrite) 'if-none-match': '*',
          },
          body: utf8.encode(vaultJson),
        )
        .timeout(const Duration(seconds: 30));
  }

  /// 上传 vault.bin 时服务器回的状态码 → 一句能照做的错误。
  ///
  /// 和 [_fetchVault] 一样只认协议信号（状态码），不认文案：文案会随语言变。
  Never _throwVaultWriteStatus(int code) {
    if (code == 401) {
      throw StateError(tr('网盘账号或应用密码不正确（401）'));
    }
    if (code == 403) {
      throw StateError(tr('这个地址不允许访问（403），确认它是 WebDAV 根路径'));
    }
    if (code == 412) {
      throw SyncFailure(SyncErrorKind.vaultExists, _vaultExistsMessage);
    }
    if (code == 503 || code == 429) {
      noteRateLimited();
      throw SyncFailure(
          SyncErrorKind.throttled, tr('网盘临时限制访问（请求太频繁），请过几分钟再同步'));
    }
    if (code == 404 || code == 409) {
      throw StateError(tr('网盘上没有这个同步目录，也没能建出来：检查「同步目录」填的名字'));
    }
    throw StateError(tr('上传 vault.bin 失败：HTTP {code}', args: {'code': '$code'}));
  }

  /// 建同步目录（根、oplog、presence）。
  ///
  /// 走 [SyncEngine.ensureFolders]：MKCOL 的状态码语义（405 表示已存在、301 是
  /// 缺斜杠）那边已经踩过一遍，这里不重写。引擎要密钥，但这个操作只用配置，
  /// 和 [testConnection] 一样拿占位密钥构造。
  Future<void> _ensureFoldersForCreate(
      SyncConfig config, SyncSettings settings) async {
    final placeholder = Uint8List(32);
    final engine = SyncEngine(
      config: config,
      store: store,
      contentKey: placeholder,
      nameKey: placeholder,
      deviceId: deviceId,
      deviceName: deviceNameFor(settings),
      client: _http,
    );
    await engine.ensureFolders();
  }

  ///
  /// 给这份数据设一个主口令（已经有就替换）。
  ///
  /// 主密钥不变，所以网盘上的任务文件不用重传；12 词那一份也保留，
  /// 两把钥匙同时有效。之后在别的设备上既可以填 12 词，也可以填主口令。
  Future<void> setPassphrase(SyncSettings settings, String passphrase) async {
    final master = _masterKey;
    if (master == null) {
      throw SyncFailure(SyncErrorKind.locked, tr('先解锁，才能设置主口令'));
    }
    if (passphrase.trim().length < 8) {
      throw StateError(tr('主口令至少 8 个字符'));
    }
    await _resolveRoot(settings);
    final config = _configFor(settings);
    final vaultJson = await _fetchVault(settings);
    _hasVault = true;
    final raw = jsonDecode(vaultJson);
    if (raw is! Map) {
      throw FormatException(tr('vault.bin 顶层不是对象'));
    }

    final nextJson = await VaultFile.setPassphrase(
      raw: Map<String, Object?>.from(raw),
      masterKey: master,
      passphrase: passphrase,
    );
    final uri = Uri.parse('${config.scopedUrl()}/${VaultFile.path}');
    final response = await _http.put(
      uri,
      headers: {
        ..._authFor(config),
        'content-type': 'application/json; charset=utf-8',
      },
      body: utf8.encode(nextJson),
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode >= 300) {
      throw StateError(
          tr('主口令没传上网盘：HTTP {code}', args: {'code': '${response.statusCode}'}));
    }

    // 手上这把钥匙没变，指纹也不变；只是重读一次，确保缓存和网盘一致。
    _unlockedFor = null;
    final vault = VaultFile.parse(nextJson);
    final nextMaster =
        await VaultFile.unlockWithPassphrase(vault: vault, passphrase: passphrase);
    final keys = await KeyDerivation.subkeys(nextMaster);
    _contentKey = keys.content;
    _nameKey = keys.name;
    _masterKey = nextMaster;
  }

  /// 生成一份新的 12 词同步密钥，并立刻上传到网盘。
  ///
  /// 主密钥不变，所以已经同步过的数据一条都不用重传——变的只是打开它的钥匙。
  /// 旧的 12 个词同时作废。
  ///
  /// 需要先 [unlock]：手上没有主密钥的时候，没法重新包一份。
  Future<List<String>> regenerateSyncKey(SyncSettings settings) async {
    final master = _masterKey;
    if (master == null) {
      throw SyncFailure(SyncErrorKind.locked, tr('先解锁，才能生成新的同步密钥'));
    }
    await _resolveRoot(settings);
    final config = _configFor(settings);
    final vaultJson = await _fetchVault(settings);
    _hasVault = true;
    final raw = jsonDecode(vaultJson);
    if (raw is! Map) {
      throw FormatException(tr('vault.bin 顶层不是对象'));
    }

    final result = await VaultFile.regenerateRecovery(
      raw: Map<String, Object?>.from(raw),
      masterKey: master,
    );

    final uri = Uri.parse('${config.scopedUrl()}/${VaultFile.path}');
    final response = await _http.put(
      uri,
      headers: {
        ..._authFor(config),
        'content-type': 'application/json; charset=utf-8',
      },
      body: utf8.encode(result.vaultJson),
    ).timeout(const Duration(seconds: 30));
    if (response.statusCode >= 300) {
      throw StateError(tr('新密钥没传上网盘：HTTP {code}', args: {'code': '${response.statusCode}'}));
    }

    // 用新词重新解锁一次，缓存里的指纹和密钥跟着更新。
    _unlockedFor = null;
    final newCredential = result.words.join(' ');
    final vault = VaultFile.parse(result.vaultJson);
    final nextMaster =
        await VaultFile.unlockWithCredential(vault: vault, credential: newCredential);
    final keys = await KeyDerivation.subkeys(nextMaster);
    _contentKey = keys.content;
    _nameKey = keys.name;
    _masterKey = nextMaster;
    _fingerprint = KeyDerivation.fingerprint(nextMaster);
    _unlockedFor = newCredential;
    return result.words;
  }

  /// 把一台设备从「正在同步的设备」里去掉。
  ///
  /// 删的是它在网盘上的那条在场记录（`presence/<派生名>`），所以下一轮它就
  /// 不再出现在列表里。**这不是吊销**：它手里还有那把钥匙，只要它还开着应用就
  /// 照样能读写。真要让它不能再同步，只能用「生成新的同步密钥」。
  Future<void> forgetDevice(SyncSettings settings, SyncDevice device) async {
    await unlock(settings);
    final nameKey = _nameKey;
    if (nameKey == null) return;
    final fileName = await KeyDerivation.fileNameFor(
      nameKey: nameKey,
      logicalPath: '${SyncEngine.presenceDir}/${device.deviceId}',
    );
    final config = _configFor(settings);
    final uri = Uri.parse(
        '${config.scopedUrl()}/${SyncEngine.presenceDir}/$fileName');
    final response = await _http
        .delete(uri, headers: _authFor(config))
        .timeout(const Duration(seconds: 20));
    if (response.statusCode >= 300 && response.statusCode != 404) {
      throw StateError(tr('删除失败：HTTP {code}', args: {'code': '${response.statusCode}'}));
    }
  }

  /// 最近一次用来同步的引擎：界面要读它统计到的索引条数。
  SyncEngine? _lastEngine;

  SyncEngine? get lastEngine => _lastEngine;

  SyncEngine engine(SyncSettings settings) {
    if (_contentKey == null || _nameKey == null) {
      throw StateError('call unlock() before engine()');
    }
    final built = SyncEngine(
      config: _configFor(settings),
      store: store,
      contentKey: _contentKey!,
      nameKey: _nameKey!,
      deviceId: deviceId,
      deviceName: deviceNameFor(settings),
      client: _http,
    );
    _lastEngine = built;
    return built;
  }

  /// The name this device goes by in the sync.
  ///
  /// It is the name the user typed in the settings; without one the device
  /// calls itself 未命名, the same word the settings card shows.
  String deviceNameFor(SyncSettings settings) {
    final name = settings.deviceName.trim();
    return name.isEmpty ? tr('未命名') : name;
  }

  /// The devices taking part in the sync, this one included.
  ///
  /// Reading the presence files needs the vault's keys, so it only works after
  /// the recovery code has been entered in this session. When it does not, the
  /// list comes back empty and the caller says so.
  ///
  /// **失败要冒泡，不要吞成空列表。**
  ///
  /// 以前这里 `catch` 住一切、返回 `const []`，于是「读失败」和「网盘上确实
  /// 没有别的设备」在界面上是同一句话。手机端 12 词解不开网盘上被换掉的
  /// `vault.bin` 时，用户看到的是「网盘上还没有别的设备说过话」——一句听起来
  /// 像「一切都好，只是没别人」的话，把真正的原因藏掉了。
  Future<List<SyncDevice>> listDevices(SyncSettings settings) async {
    if (!settings.isComplete) return const [];
    await unlock(settings);
    final devices = await engine(settings).listDevices();
    return [
      for (final device in devices)
        device.copyWith(isCurrent: device.deviceId == deviceId),
    ];
  }

  /// Only checks that the drive answers — no keys are involved, so a user with an
  /// unreachable server gets the right message without needing a recovery code first.
  Future<String> testConnection(SyncSettings settings) async {
    if (!settings.isComplete) return tr('请先填写服务器地址、账号和应用密码');
    await _resolveRoot(settings);
    // The engine requires keys to exist, but this path never touches them.
    final placeholder = Uint8List(32);
    final engine = SyncEngine(
      config: _configFor(settings),
      store: store,
      contentKey: placeholder,
      nameKey: placeholder,
      deviceId: deviceId,
      deviceName: 'Flutter',
      client: _http,
    );
    return engine.testConnection();
  }

  /// 轻量检查：只 `GET` 一次 `manifest.bin`，看别的设备动过索引没有。
  ///
  /// 只发这一个请求：不解锁、不读 `vault.bin`、不发 `PROPFIND`、不碰 presence。
  /// 返回 manifest 的内容指纹；网盘上还没有索引时返回 null（调用方会跳过这一轮）。
  ///
  /// ## 为什么这里要自己确定目录
  ///
  /// 轻量检查的全部意义是「不跑完整同步」，可目录（[_resolvedRoot]）以前只在
  /// `unlock()` 里才确定——也就是**只有跑过一轮完整同步它才有值**。冷启动之后
  /// （自启动把进程拉起来、然后一直锁屏，正是用户那两台设备的状态），
  /// `_resolvedRoot` 是 null；「同步目录」又留空（界面上写着「留空 = 自动找
  /// remindsync」，这是默认用法）。于是每一个 8 分钟都走进下面那句
  /// 「不知道目录 → 一个请求都不发」，检查计时器在跑，网盘上却一次都没问过。
  /// 结果就是：另一台设备改了数据，这台直到用户真的打开应用之前都不会同步。
  ///
  /// 现在按「上次成功同步用的目录（已落盘）→ 用户填的 → remindsync → 地址本身」
  /// 的顺序找，找到有 manifest 的那个就把目录记在内存里，之后一次请求到底。
  ///
  /// 出错（401 / 503 / 断网）**抛出去**，不再伪装成「网盘上没有索引」：上层要
  /// 记录「检查失败」，用户才分得清「没变化」和「根本没查成」。
  Future<ManifestMark?> checkManifestMark(SyncSettings settings) async {
    if (!settings.isComplete) return null;
    final roots = await _checkRoots(settings);
    Object? failure;
    for (final root in roots) {
      try {
        final mark = await _readManifestMarkAt(settings, root);
        if (mark != null) {
          _resolvedRoot = root;
          return mark;
        }
      } on Object catch (error) {
        // 账号 / 限流是全局错误：换目录还是同一个错，不必再试。
        failure = error;
        break;
      }
    }
    if (failure != null) {
      // 503 / 429 和正式同步走同一段冷却：检查撞出来的限流也是限流。
      if (failure is SyncThrottled) {
        noteRateLimited(retryAfter: failure.retryAfter);
      } else if (_isThrottled('$failure')) {
        noteRateLimited();
      }
      throw failure;
    }
    return null;
  }

  /// 在某个目录下发一个 `GET manifest.bin`。
  Future<ManifestMark?> _readManifestMarkAt(
      SyncSettings settings, String root) {
    final placeholder = Uint8List(32);
    final probe = SyncEngine(
      config: SyncConfig(
        url: settings.url.trim(),
        username: settings.username.trim(),
        password: settings.password,
        root: root,
      ),
      store: store,
      contentKey: placeholder,
      nameKey: placeholder,
      deviceId: deviceId,
      deviceName: 'Flutter',
      client: _http,
    );
    return probe.readManifestMark();
  }

  /// 轻量检查该去哪些目录看一眼，最可能的排在前面。
  ///
  /// 用户自己填了目录就只查那一个（不猜）；否则先看上次成功同步用的是哪个
  /// （已经存在本地库里），再退回电脑端的默认 `remindsync`，最后才是地址本身。
  Future<List<String>> _checkRoots(SyncSettings settings) async {
    final known = _resolvedRoot;
    if (known != null) return <String>[known];
    final typed = settings.root.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    if (typed.isNotEmpty) return <String>[typed];
    final roots = <String>[];
    void add(String root) {
      final value = root.trim().replaceAll(RegExp(r'^/+|/+$'), '');
      if (!roots.contains(value)) roots.add(value);
    }

    try {
      final saved = await store.readState('syncRoot');
      if (saved != null) add(saved);
    } on Object catch (error) {
      debugPrint('read sync root failed: $error');
    }
    add('remindsync');
    add('');
    return roots;
  }

  /// The full self-check, in the order a real sync runs.
  ///
  /// The engine answers the three questions the drive can answer (reachable,
  /// readable, writable) and whether the vault is there; this method adds the one
  /// only the credential can answer — does the recovery code actually open it.
  /// A self-check that stops before that step would leave the most common
  /// failure (a mistyped recovery code) unmentioned.
  Future<List<SyncProbeStep>> diagnose(SyncSettings settings) async {
    if (!settings.isComplete) {
      return [
        (label: tr('连接网盘'), ok: false, detail: tr('请先填写服务器地址、账号和应用密码')),
      ];
    }
    final placeholder = Uint8List(32);
    await _resolveRoot(settings);
    final engine = SyncEngine(
      config: _configFor(settings),
      store: store,
      contentKey: placeholder,
      nameKey: placeholder,
      deviceId: deviceId,
      deviceName: 'Flutter',
      client: _http,
    );
    final steps = <SyncProbeStep>[...await engine.diagnose()];

    final code = settings.credential.trim();
    if (code.isEmpty) {
      steps.add((label: tr('同步密钥'), ok: false, detail: tr('没填同步密钥（另一台设备上的 12 个词）')));
      return steps;
    }
    try {
      await unlock(settings);
      steps.add((label: tr('同步密钥'), ok: true, detail: tr('同步密钥能打开网盘上的数据')));
    } on FormatException catch (error) {
      final message = error.message;
      final detail = message.isEmpty ? tr('同步密钥打不开这份数据') : message;
      steps.add((label: tr('同步密钥'), ok: false, detail: detail));
    } on StateError catch (error) {
      steps.add((label: tr('同步密钥'), ok: false, detail: error.message));
    } on Object catch (error) {
      steps.add((label: tr('同步密钥'), ok: false, detail: '$error'));
    }
    return steps;
  }

  /// 限流冷却截止时间：坚果云撞限流后会连着拒（503 / BlockedTemporarily），
  /// 冷却期内一个请求都不发，否则越试封得越久。
  DateTime? _cooldownUntil;

  /// 连续撞限流的次数：冷却按 30 → 60 → 120 分钟指数退避，成功一轮就清零。
  ///
  /// 以前不管第几次都是固定 30 分钟：网盘还在限流的窗口里，每 30 分钟准时再撞
  /// 一次，反而让它封得更久。服务端给了 `Retry-After` 就按它说的等（取更长者）。
  int _rateLimitStreak = 0;

  /// 25 分钟前才写过 presence（见 [SyncEngine.publishPresence]）。
  ///
  /// 这一条只给别的设备看「谁在同步」，和任务数据无关；以前**每一轮完整同步**
  /// 都 PUT 一次，等于每轮多一个写请求。现在完整同步成功时最多每 30 分钟写一次。
  DateTime? _lastPresenceAt;

  static const Duration _presenceInterval = Duration(minutes: 30);

  /// 冷却中吗？（界面据此显示「稍后再试」，也据此禁用按钮）
  bool get coolingDown =>
      _cooldownUntil != null && DateTime.now().isBefore(_cooldownUntil!);

  /// 还在冷却的话，大约还要等多少分钟（向上取整，至少 1）。
  int? get cooldownMinutes {
    final until = _cooldownUntil;
    if (until == null) return null;
    final left = until.difference(DateTime.now());
    if (left <= Duration.zero) return null;
    return (left.inSeconds / 60).ceil();
  }

  /// 冷却期间统一给用户看的一句话。
  String get cooldownMessage =>
      tr('限流中，约 {n} 分钟后再试', args: {'n': '${cooldownMinutes ?? 1}'});

  /// 冷却截止时间（给上层持久化用）。
  DateTime? get cooldownUntil => _cooldownUntil;

  /// 连续限流次数（给上层持久化用）。
  int get rateLimitStreak => _rateLimitStreak;

  /// 冷启动时把落盘的冷却 / 退避次数灌回来。
  void restoreRateLimit({DateTime? until, int streak = 0}) {
    if (until != null && until.isAfter(DateTime.now())) {
      _cooldownUntil = until;
    }
    if (streak > _rateLimitStreak) {
      _rateLimitStreak = streak > 8 ? 8 : streak;
    }
  }

  /// 从别处（例如抛成 StateError 的 503）发现限流时，也进入同一段冷却。
  ///
  /// 连续撞上限流会指数延长：30 → 60 → 120 分钟（封顶 2 小时）。服务器在
  /// `Retry-After` 里要求更久，就按服务器说的来。
  void noteRateLimited({
    Duration cooldown = const Duration(minutes: 30),
    Duration? retryAfter,
  }) {
    _rateLimitStreak = (_rateLimitStreak + 1).clamp(1, 8);
    final doublings = (_rateLimitStreak - 1).clamp(0, 2);
    var wait = cooldown * (1 << doublings);
    const cap = Duration(hours: 2);
    if (wait > cap) wait = cap;
    if (retryAfter != null && retryAfter > wait) wait = retryAfter;
    _cooldownUntil = DateTime.now().add(wait);
    onRateLimitChanged?.call();
  }

  /// 这段文字是不是网盘在说「请求太频繁」。
  ///
  /// 只认协议层面的信号（503 / 429 / 服务商的原文）；**不要**在这里匹配自家
  /// 文案——文案会随语言变，认一次漏一次。[SyncFailure] 的分类才是跨语言可靠
  /// 的入口。
  static bool _isThrottled(String text) {
    final lower = text.toLowerCase();
    return lower.contains('503') ||
        lower.contains('429') ||
        lower.contains('too many requests') ||
        lower.contains('blockedtemporarily');
  }

  /// 正在跑的那一轮完整同步。
  ///
  /// **同一时刻只允许一轮**：保存设置、切前台、8 分钟检查同时触发时，以前可能
  /// 各自解锁、各自发一套 GET/PUT，请求数直接翻倍，正是被限流的原因之一。
  /// 后到的调用直接复用同一轮的结果；调度器那边会把「跑完还想再同步」合并成
  /// 下一轮。
  Future<SyncOutcome>? _inFlightSync;

  /// 只走 WebDAV 网盘同步一轮。
  Future<SyncOutcome> sync(SyncSettings settings) {
    final running = _inFlightSync;
    if (running != null) return running;
    late final Future<SyncOutcome> tracked;
    tracked = _syncInternal(settings).whenComplete(() {
      if (identical(_inFlightSync, tracked)) _inFlightSync = null;
    });
    _inFlightSync = tracked;
    return tracked;
  }

  Future<SyncOutcome> _syncInternal(SyncSettings settings) async {
    if (coolingDown) {
      return SyncOutcome(
        pulled: 0,
        pushed: 0,
        message: cooldownMessage,
        ok: false,
      );
    }
    if (!settings.isComplete) {
      return SyncOutcome(
          pulled: 0, pushed: 0, message: tr('请先填写网盘信息'), ok: false);
    }
    if (settings.credential.trim().isEmpty) {
      return SyncOutcome(
        pulled: 0,
        pushed: 0,
        message: tr('请填写同步密钥：另一台设备上的 12 个词，或你当初设置的主口令'),
        ok: false,
      );
    }
    try {
      await unlock(settings);
      final syncing = engine(settings);
      final outcome = await syncing.syncOnce();
      // 这一轮写下去的 manifest 就是「轻量检查」的新基线。
      final written = syncing.lastWrittenManifestMark;
      if (written != null) _lastManifestMark = written;
      if (outcome.ok) _rateLimitStreak = 0;
      // 让别的设备看见这台设备：谁在同步、同步叫什么。这条路最多 30 分钟
      // 写一次——它是给人看的在场记录，不是任务数据，不值得每轮一个 PUT。
      final now = DateTime.now();
      final lastPresence = _lastPresenceAt;
      if (lastPresence == null ||
          now.difference(lastPresence) >= _presenceInterval) {
        try {
          await syncing.publishPresence();
          _lastPresenceAt = now;
        } catch (_) {
          // 这条记录只是给人看的：写不进去也不该让这一轮同步算失败。
        }
      }
      // 这一轮的告警（例如网盘上有一份别的密钥写的索引）由 outcome 带出去，
      // 消息里已经写明了，这里不再拼一次。
      return outcome;
    } on SyncThrottled catch (error) {
      // 引擎层把 429/503 和 Retry-After 一起带上来：按服务器要求等待，
      // 连续撞限流则指数延长冷却。
      noteRateLimited(retryAfter: error.retryAfter);
      return SyncOutcome(
          pulled: 0, pushed: 0, message: cooldownMessage, ok: false);
    } on SyncFailure catch (error) {
      if (error.kind == SyncErrorKind.throttled) {
        noteRateLimited(retryAfter: error.retryAfter);
        return SyncOutcome(
            pulled: 0, pushed: 0, message: cooldownMessage, ok: false);
      }
      return SyncOutcome(pulled: 0, pushed: 0, message: error.message, ok: false);
    } on StateError catch (error) {
      // `_fetchVault` 会把 503 翻成一句 StateError；那个分支以前绕过了冷却，
      // 于是下一轮轮询立刻又去撞一次，越撞封得越久。
      if (_isThrottled(error.message)) {
        noteRateLimited();
        return SyncOutcome(
            pulled: 0, pushed: 0, message: cooldownMessage, ok: false);
      }
      return SyncOutcome(pulled: 0, pushed: 0, message: error.message, ok: false);
    } on FormatException catch (error) {
      return SyncOutcome(
          pulled: 0, pushed: 0, message: error.message.toString(), ok: false);
    } on Object catch (error) {
      final text = _explain(error);
      if (_isThrottled(text)) {
        noteRateLimited();
        return SyncOutcome(
            pulled: 0, pushed: 0, message: cooldownMessage, ok: false);
      }
      return SyncOutcome(pulled: 0, pushed: 0, message: text, ok: false);
    }
  }

  /// Turn the exceptions the crypto layer throws into a sentence.
  ///
  /// These used to reach the screen raw — `同步失败：SecretBoxAuthenticationError:
  /// SecretBox has wrong message authentication code (MAC)` — which names no
  /// cause and suggests no fix. The class name is the only thing worth matching
  /// on: the message text is the implementation's, not ours.
  static String _explain(Object error) {
    final text = '$error';
    if (text.contains('SecretBoxAuthenticationError') ||
        text.contains('MessageAuthenticationCode')) {
      return tr('同步密钥打不开网盘上的数据：那份数据是用另一个同步密钥写的，或者文件坏了');
    }
    // 浏览器里访问 WebDAV 会被跨域策略拦下：这跟「网线没插」不是一回事，
    // 单独说清楚，用户才知道该换网盘 / 换设备，而不是反复检查网络。
    if (isBrowserCorsFailure(error)) {
      return tr('浏览器跨域限制：该网盘不允许网页直接访问，换一个允许跨域的网盘，或在手机端 / 桌面端同步');
    }
    if (text.contains('SocketException') || text.contains('ClientException')) {
      return tr('连不上网盘，检查一下网络或同步地址');
    }
    if (text.contains('TimeoutException')) {
      return tr('网盘没有响应，稍后再试');
    }
    return text;
  }
}

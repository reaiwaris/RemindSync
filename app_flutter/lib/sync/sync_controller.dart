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

/// 后台（WorkManager headless 入口）一次 manifest 检查的分类。
///
/// 前台拿 [SyncController.checkManifestMark] 的 null 就够了：查不了就等下一轮。
/// 后台不行——它要告诉系统这一轮该不该重试，所以「没变化」「网盘不可达」
/// 「限流冷却」必须分开。见 [SyncController.probeManifest]。
enum ManifestProbeKind {
  /// 网盘上的索引和基线一样，这一轮到此为止。
  unchanged,

  /// 索引变了（或者这台设备还没有基线）：值得跑一轮完整同步。
  changed,

  /// 网盘上还没有 `manifest.bin`：没有东西可同步。
  missing,

  /// 撞上限流（503 / 429）：这一轮必须结束，重试只会被封得更久。
  throttled,

  /// 网络 / 服务器暂时不可达：可以稍后重试。
  unreachable,

  /// 网盘明确拒绝了请求（401 / 403）：重试没用，等用户改设置。
  rejected,

  /// 设置不完整，或者还不知道同步目录：一个请求都不发。
  skipped,
}

/// 带分类的同步失败。[message] 已经翻译好，可以直接显示给用户。
class SyncFailure implements Exception {
  const SyncFailure(this.kind, this.message);

  final SyncErrorKind kind;
  final String message;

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
  });

  /// The store the engine reads and writes through.
  ///
  /// Typed as the [SyncStore] interface rather than the app's SQLite store: the
  /// controller never touches storage itself — it only hands it to the engine —
  /// so a test can pass an in-memory one instead of opening a database.
  final SyncStore store;
  final String deviceId;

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
  /// 轻量检查（前台每 8 分钟一个 GET）拿它当基线：网盘上读回来的指纹和它一样，
  /// 就说明这一轮之后没人动过索引，一个请求到此为止；不一样才跑完整同步。
  ///
  /// 这个指纹还会被写进本地同步状态（`manifestMark`）：后台 WorkManager 是另一个
  /// 隔离区，拿不到这里的内存值，只能从存储里读回基线。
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
    if (_resolvedFor == key) return;

    for (final root in _candidateRoots(settings)) {
      if (await _vaultExistsAt(settings, root)) {
        _resolvedRoot = root;
        _resolvedFor = key;
        _hasVault = true;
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
        final root = <String>[prefix, name].where((part) => part.isNotEmpty).join('/');
        if (root.isNotEmpty && !roots.contains(root)) roots.add(root);
      }
    }
    return roots;
  }

  /// Whether `<url>/<root>/vault.bin` answers 200.
  Future<bool> _vaultExistsAt(SyncSettings settings, String root) async {
    final config = SyncConfig(
      url: settings.url.trim(),
      username: settings.username.trim(),
      password: settings.password,
      root: root,
    );
    final uri = Uri.parse('${config.scopedUrl()}/${VaultFile.path}');
    try {
      final response = await http
          .get(uri, headers: _authFor(config))
          .timeout(const Duration(seconds: 15));
      return response.statusCode == 200;
    } on Object {
      return false;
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
      response = await http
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
    final vaultJson = await _fetchVault(settings);
    _hasVault = true;
    final vault = VaultFile.parse(vaultJson);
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
      final probe = await http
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
      final first = engine(settings);
      final outcome = await first.syncOnce();
      final written = first.lastWrittenManifestMark;
      if (written != null) _lastManifestMark = written;
      if (!outcome.ok) _lastCreateWarning = outcome.message;
    } on Object catch (error) {
      // vault 已经建好、12 词已经在手上：这里失败只是「第一轮上传没成功」，
      // 绝不能把 12 词吞掉。
      _lastCreateWarning = _explain(error);
    }
    try {
      // 让另一台设备在列表里马上看见这台。
      await engine(settings).publishPresence();
    } on Object catch (error) {
      debugPrint('presence after create failed: $error');
    }
    return created.words;
  }

  /// 「网盘里已经有数据」那句话，两处（探测到 200 / 写入回 412）共用。
  String get _vaultExistsMessage =>
      tr('网盘里已经有数据，不能覆盖；请用另一台设备的 12 词来解锁');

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
      SyncConfig config, Uri uri, String vaultJson) {
    return http
        .put(
          uri,
          headers: {
            ..._authFor(config),
            'content-type': 'application/json; charset=utf-8',
            'if-none-match': '*',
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
    final response = await http.put(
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
    final response = await http.put(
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
    final response = await http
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
  Future<List<SyncDevice>> listDevices(SyncSettings settings) async {
    if (!settings.isComplete) return const [];
    try {
      await unlock(settings);
      final devices = await engine(settings).listDevices();
      return [
        for (final device in devices)
          device.copyWith(isCurrent: device.deviceId == deviceId),
      ];
    } on Object {
      return const [];
    }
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
    );
    return engine.testConnection();
  }

  /// 轻量检查：只 `GET` 一次 `manifest.bin`，看别的设备动过索引没有。
  ///
  /// 只发这一个请求：不解锁、不读 `vault.bin`、不发 `PROPFIND`、不碰 presence。
  /// 返回 manifest 的内容指纹；网盘上还没有索引、或者这一轮根本没法检查时返回
  /// null（调用方会跳过这一轮，什么都不做）。
  ///
  /// 不知道真正的同步目录时（这台设备从没成功同步过、设置里又留空）一个请求
  /// 都不发：对着猜出来的地址每 8 分钟问一次，只会白费额度。
  Future<ManifestMark?> checkManifestMark(SyncSettings settings) async {
    try {
      return await _readRemoteMark(settings);
    } on Object catch (error) {
      // 503 / 429 和正式同步走同一段冷却：检查撞出来的限流也是限流。
      if (_isThrottled('$error')) noteRateLimited();
      return null;
    }
  }

  /// [checkManifestMark] 的实际请求，异常照抛。
  ///
  /// 前后台两条轻量检查都走这里，保证「一轮只发一个 `GET manifest.bin`」这件事
  /// 只有一份实现。前台把异常吞掉（下一轮再查）；后台（WorkManager）需要区分
  /// 网络不通和没有变化，所以由 [probeManifest] 自己接住异常。
  Future<ManifestMark?> _readRemoteMark(SyncSettings settings) async {
    if (!settings.isComplete) return null;
    final typedRoot = settings.root.trim();
    final knownRoot = _resolvedRoot;
    if (knownRoot == null && typedRoot.isEmpty) return null;
    final placeholder = Uint8List(32);
    final probe = SyncEngine(
      config: SyncConfig(
        url: settings.url.trim(),
        username: settings.username.trim(),
        password: settings.password,
        root: knownRoot ?? typedRoot,
      ),
      store: store,
      contentKey: placeholder,
      nameKey: placeholder,
      deviceId: deviceId,
      deviceName: 'Flutter',
    );
    return probe.readManifestMark();
  }

  /// 后台一次检查的结果，供 WorkManager 的 headless 入口使用。
  ///
  /// 和 [checkManifestMark] 发的是**同一个请求**，区别只在结果要把「网盘不可达」
  /// 与「索引没变」分开：前者应该让 WorkManager 重试，后者应该直接结束这一轮。
  Future<ManifestProbeKind> probeManifest(
    SyncSettings settings, {
    ManifestMark? baseline,
  }) async {
    if (!settings.canSync) return ManifestProbeKind.skipped;
    final typedRoot = settings.root.trim();
    // 还不知道真正的同步目录：发出去也只是对着猜出来的地址问一次，白费一个请求。
    if (_resolvedRoot == null && typedRoot.isEmpty) {
      return ManifestProbeKind.skipped;
    }
    final ManifestMark? mark;
    try {
      mark = await _readRemoteMark(settings);
    } on Object catch (error) {
      final text = '$error';
      if (_isThrottled(text)) {
        noteRateLimited();
        return ManifestProbeKind.throttled;
      }
      // 账号 / 权限不对：重试一万次也不会变好，等用户去改设置。
      if (text.contains('401') || text.contains('403')) {
        return ManifestProbeKind.rejected;
      }
      return ManifestProbeKind.unreachable;
    }
    // null = 网盘上还没有索引（或者还没配置完整）：没有可比的东西。
    if (mark == null) return ManifestProbeKind.missing;
    if (baseline != null && baseline == mark) return ManifestProbeKind.unchanged;
    // 基线未知也当成「变了」：宁可多完整同步一次，也不漏掉别的设备的改动。
    return ManifestProbeKind.changed;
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

  /// 从别处（例如抛成 StateError 的 503）发现限流时，也进入同一段冷却。
  void noteRateLimited({Duration cooldown = const Duration(minutes: 30)}) {
    _cooldownUntil = DateTime.now().add(cooldown);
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

  /// 只走 WebDAV 网盘同步一轮。
  Future<SyncOutcome> sync(SyncSettings settings) => _syncInternal(settings);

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
      // 让别的设备看见这台设备：谁在同步、同步叫什么。
      try {
        await syncing.publishPresence();
      } catch (_) {
        // 这条记录只是给人看的：写不进去也不该让这一轮同步算失败。
      }
      // 这一轮的告警（例如网盘上有一份别的密钥写的索引）由 outcome 带出去，
      // 消息里已经写明了，这里不再拼一次。
      return outcome;
    } on SyncFailure catch (error) {
      if (error.kind == SyncErrorKind.throttled) {
        noteRateLimited();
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
    if (text.contains('SocketException') || text.contains('ClientException')) {
      return tr('连不上网盘，检查一下网络或同步地址');
    }
    if (text.contains('TimeoutException')) {
      return tr('网盘没有响应，稍后再试');
    }
    return text;
  }
}

import 'dart:convert';
import '../data/appearance_sync.dart';
import '../l10n/app_locale.dart';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show parseHttpDate;

import '../crdt/hlc.dart';
import '../crdt/merge.dart';
import '../crypto/envelope.dart';
import '../crypto/key_derivation.dart';
import 'manifest_mark.dart';
import 'sync_store.dart';
import 'task_document.dart';

/// One device that takes part in the sync.
///
/// The record behind it is a small encrypted blob on the drive: a name, a
/// platform and a timestamp — never task content. Every client publishes one and
/// reads them all, so each of them can say who else is in the same vault.
class SyncDevice {
  const SyncDevice({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.lastSeenAt,
    this.isCurrent = false,
  });

  final String deviceId;

  /// What the device calls itself. Set by the user in the settings.
  final String name;

  /// A coarse label: `android`, `ios`, `windows`, `macos`, `linux`, `web`.
  final String platform;

  /// When the device last said hello.
  final DateTime lastSeenAt;

  /// True for the device this app is running on.
  final bool isCurrent;

  SyncDevice copyWith({bool? isCurrent}) => SyncDevice(
        deviceId: deviceId,
        name: name,
        platform: platform,
        lastSeenAt: lastSeenAt,
        isCurrent: isCurrent ?? this.isCurrent,
      );
}

/// The platform label written into the presence record.
///
/// The desktop client reads the user agent; a phone knows its own platform
/// without asking anybody.
String detectPlatform() {
  // Web 上 defaultTargetPlatform 跟着宿主系统走（Android Chrome 会报 Android），
  // 这里要写的是「客户端是什么平台」，所以先判 kIsWeb。
  if (kIsWeb) return 'web';
  if (defaultTargetPlatform == TargetPlatform.android) return 'android';
  if (defaultTargetPlatform == TargetPlatform.iOS) return 'ios';
  if (defaultTargetPlatform == TargetPlatform.macOS) return 'macos';
  if (defaultTargetPlatform == TargetPlatform.windows) return 'windows';
  if (defaultTargetPlatform == TargetPlatform.linux) return 'linux';
  return 'unknown';
}

/// 浏览器里的请求被跨域策略拦下了吗。
///
/// 浏览器 XHR / fetch 在服务端没给 `Access-Control-Allow-Origin` 时不会告诉
/// 我们「状态码 0」以外的任何东西，Dart 侧只能看到这些英文串。手机端不存在
/// 这个问题，所以单独认出来，给用户一句能看懂的提示，而不是一串网络错误。
bool isBrowserCorsFailure(Object error) {
  final text = error.toString();
  return text.contains('XMLHttpRequest error') ||
      text.contains('Failed to fetch') ||
      text.contains('Cross-Origin') ||
      text.contains('CORS') ||
      text.contains('FetchError') ||
      text.contains('NetworkError when attempting to fetch') ||
      text.contains('Load failed');
}

/// The file names in a WebDAV `207 Multistatus` body.
///
/// Namespace prefixes differ between servers (`d:`, `D:`, or none) and the order
/// of the elements is not guaranteed, so the body is read with regular
/// expressions — the same way the desktop client reads it. The collection itself
/// comes back as an entry too, and it is skipped: only files are wanted.
List<String> parseDavNames(String xml, String folderName) {
  final names = <String>[];
  final responsePattern = RegExp(
    r'<(?:[A-Za-z0-9_-]+:)?response\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?response>',
    caseSensitive: false,
  );
  for (final match in responsePattern.allMatches(xml)) {
    final block = match.group(1) ?? '';
    final href = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?href>',
      caseSensitive: false,
    ).firstMatch(block);
    if (href == null) continue;
    var raw = href.group(1)!.trim();
    try {
      raw = Uri.decodeComponent(raw);
    } catch (_) {
      // Keep the raw href when it is not valid percent-encoding.
    }
    final trimmed = raw.replaceAll(RegExp(r'/+$'), '');
    final name = trimmed.split('/').last;
    if (name.isEmpty || name == folderName) continue;
    if (RegExp(r'<(?:[A-Za-z0-9_-]+:)?collection\b', caseSensitive: false)
        .hasMatch(block)) {
      continue;
    }
    names.add(name);
  }
  return names;
}

/// Turn a platform socket failure into something the user can act on.
///
/// Android reports a missing INTERNET permission — and a phone with no network — as
/// `Failed host lookup ... errno = 7`, which reads like the server address is wrong.
/// Naming the real cause saves a round trip.
String describeNetworkError(Object error) {
  final text = error.toString();
  if (isBrowserCorsFailure(error)) {
    return tr('浏览器跨域限制：该网盘不允许网页直接访问，换一个允许跨域的网盘，或在手机端 / 桌面端同步');
  }
  if (text.contains('Failed host lookup') || text.contains('errno = 7')) {
    return tr('域名解析失败。这台设备可能没联网，或系统没给这个应用联网权限。');
  }
  if (text.contains('errno = 13') || text.contains('Permission denied')) {
    return tr('系统拒绝了网络访问（缺少联网权限）。');
  }
  if (text.contains('timed out') || text.contains('TimeoutException')) {
    return tr('连接超时，网盘没有在预期时间内响应。');
  }
  if (text.contains('Connection refused')) {
    return tr('服务器拒绝了连接，检查地址的协议和端口。');
  }
  if (text.contains('Handshake') || text.contains('CERTIFICATE')) {
    return tr('HTTPS 握手失败，证书或网络中间设备有问题。');
  }
  return error.toString();
}

/// WebDAV plus the oplog protocol, matching the TypeScript and Kotlin clients.
///
/// The wire format is not a design decision here — it is a contract. Two other
/// clients already read and write these files, so every path, field name and byte
/// layout below is copied rather than invented:
///
///   vault.bin              the master key, wrapped by the recovery code (not written here)
///   manifest.bin           { version, deviceId, deviceName, oplogIndex, updatedAt }
///   oplog/<base32>.bin     one operation, sealed
///   presence/<base32>.bin  who else is syncing
///
/// The manifest is keyed by *operation id* and stores sizes and timestamps, never
/// file names. That is what lets a new device find every file with nothing but the
/// master key: it derives each name locally from the logical path.
class SyncConfig {
  const SyncConfig({
    required this.url,
    required this.username,
    required this.password,
    this.root = 'remindsync',
  });

  final String url;
  final String username;
  final String password;
  final String root;

  bool get isConfigured => url.isNotEmpty && username.isNotEmpty && password.isNotEmpty;

  String scopedUrl() {
    final base = url.replaceAll(RegExp(r'/+$'), '');
    final folder = root.replaceAll(RegExp(r'^/+|/+$'), '');
    return folder.isEmpty ? base : '$base/$folder';
  }
}

class SyncOutcome {
  const SyncOutcome({
    required this.pulled,
    required this.pushed,
    required this.message,
    this.ok = true,
    this.warning,
  });

  final int pulled;
  final int pushed;
  final String message;

  /// Something worth telling the user that did not stop the pass — a drive that
  /// held an index this key could not read, for instance.
  final String? warning;

  /// Whether the pass actually went through.
  ///
  /// The message says what happened; this says whether it worked, so the header
  /// badge can tell "everything is in sync" from "it did not go through".
  final bool ok;
}

/// One line of the sync self-check: what was asked, whether it worked, and — when
/// it did not — the sentence the user can act on.
typedef SyncProbeStep = ({String label, bool ok, String detail});

/// Thrown when the drive refuses a manifest write because another device wrote
/// it first. The caller merges the two manifests and tries again.
class ManifestConflict implements Exception {
  const ManifestConflict(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 网盘在限流（429 / 503）。
///
/// 以前这些状态码只被翻成一句 `StateError('...HTTP 503')`，上层靠字符串里的
/// 「503」认出来，于是服务器给的 `Retry-After` 被整个丢掉，只能一律等 30 分钟。
/// 把状态码和 `Retry-After` 一起带上来：冷却可以按服务器说的时长来，而不是拍脑袋。
class SyncThrottled implements Exception {
  const SyncThrottled(this.statusCode, {this.retryAfter, this.message});

  final int statusCode;

  /// 服务器在 `Retry-After` 里要求等多久（秒数或 HTTP 日期）。没有就是 null。
  final Duration? retryAfter;

  final String? message;

  @override
  String toString() => message ?? 'HTTP $statusCode';
}

/// Build one line of the self-check.
SyncProbeStep _step(String label, bool ok, String detail) =>
    (label: label, ok: ok, detail: detail);

class SyncEngine {
  SyncEngine({
    required this.config,
    required this.store,
    required this.contentKey,
    required this.nameKey,
    required this.deviceId,
    this.deviceName = 'Flutter',
    this.client,
    this.extraHeaders = const {},
  }) : _clock = HlcClock(deviceId);

  final SyncConfig config;
  final SyncStore store;
  final Uint8List contentKey;
  final Uint8List nameKey;
  final String deviceId;
  final String deviceName;
  final http.Client? client;

  /// 局域网传输时额外带的头（同步密钥指纹）。WebDAV 上为空。
  final Map<String, String> extraHeaders;

  /// 本机的混合逻辑时钟。
  ///
  /// **它必须活过一整轮同步**：以前每轮都 new 一个，那一轮看过的远端
  /// 时间戳下一轮就忘了——本机的改动于是又拿「本机墙上时间」去和远端比，
  /// 慢一点就被盖掉。现在它是引擎上的一个常驻对象：每一轮拉取时看见的
  /// 远端时间戳、本地文档上已有的时间戳，都会把它往前推。
  final HlcClock _clock;

  static const manifestPath = 'manifest.bin';
  static const oplogDir = 'oplog';
  static const presenceDir = 'presence';
  static const vaultPath = 'vault.bin';

  /// 拉取时每处理这么多条就落一次进度，并停 [pullThrottle] 喘一口气。
  ///
  /// 新设备第一次同步要拉全部历史（oplog 只增不删），几百条请求连着打，
  /// 坚果云这类按请求数限流的网盘必然回 503。分批落盘还有个好处：中途被
  /// 限流打断时，下一轮从上次的位置接着来，而不是从第一条重新开始。
  static const int pullProgressBatch = 20;

  /// 每批之间的间隔。20 条 + 150ms → 大约每秒 13 个请求的瞬时速率。
  static const Duration pullThrottle = Duration(milliseconds: 150);

  /// The operations the drive knows about, by id.
  final Map<String, dynamic> _index = <String, dynamic>{};

  /// The operations this device has already applied.
  Set<String> _applied = <String>{};

  /// 网盘索引里一共有几条操作，其中几条是本机写的。
  ///
  /// 「两边都显示已同步、却互相看不见」最需要的两个数字：如果本机一条都没
  /// 出现在网盘上，说明推没上去；如果网盘上一条都没有，说明目录或钥匙不对。
  /// 清单文档的统计：本机表里有几个、网盘索引里有几个。
  ///
  /// 「手机建的清单电脑看不到」这类问题，看这两个数字就能定位：本机有 5、
  /// 网盘有 0 说明没推上去；网盘有 5、本机 0 说明没拉下来。
  ({int local, int remote}) get listStats {
    var remote = 0;
    for (final key in _index.keys) {
      if (key.startsWith('l:')) remote += 1;
    }
    return (local: _localListCount, remote: remote);
  }

  int _localListCount = 0;



  ({int total, int mine}) get indexStats {
    var mine = 0;
    for (final value in _index.values) {
      if (value is Map && value['deviceId'] == deviceId) mine += 1;
    }
    return (total: _index.length, mine: mine);
  }

  /// Set when the drive held something this key could not read.
  ///
  /// Reset at the start of every pass; the UI shows it next to the counts.
  String? lastWarning;

  /// 这一轮同步结束时，网盘上那份 `manifest.bin` 的指纹。
  ///
  /// 「轻量检查」拿它当基线：下一次 `GET manifest.bin` 得到同样的指纹，就说明
  /// 这一轮之后没人动过索引，不需要再同步。这一轮什么都没推时不会重写
  /// manifest（省一个 PUT），这时它就是这一轮**读回来**的那份的指纹；
  /// 只有配置不全提前返回 / 中途抛错时保持 null。
  ManifestMark? lastWrittenManifestMark;

  /// 默认客户端只建一次并在整个引擎里复用。
  ///
  /// 以前 `client ?? http.Client()` 每发一个请求就新建一个客户端：一次完整
  /// 同步的六七次请求就是六七条 TCP/TLS 连接，连接复用没了，网盘看到的还是
  /// 一串陌生的短连接，更容易被当成异常流量。连接复用本身不省请求数，但省
  /// 握手，也让「轻量检查」真的只有一个请求的开销。
  late final http.Client _ownedClient = http.Client();
  http.Client get _http => client ?? _ownedClient;

  /// 从响应头里读 `Retry-After`（秒数或 HTTP 日期），读不出来就是 null。
  static Duration? retryAfterOf(Map<String, String> headers) {
    final raw = headers['retry-after']?.trim();
    if (raw == null || raw.isEmpty) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      return seconds > 0 ? Duration(seconds: seconds) : null;
    }
    try {
      final at = parseHttpDate(raw);
      final wait = at.toUtc().difference(DateTime.now().toUtc());
      return wait > Duration.zero ? wait : null;
    } on Object {
      return null;
    }
  }

  SyncThrottled _throttled(
          int code, Map<String, String> headers, String message) =>
      SyncThrottled(code,
          retryAfter: retryAfterOf(headers), message: message);

  Map<String, String> get _auth {
    final token = base64Encode(utf8.encode('${config.username}:${config.password}'));
    return {'authorization': 'Basic $token', ...extraHeaders};
  }

  Uri _uri(String logicalPath) => Uri.parse('${config.scopedUrl()}/$logicalPath');

  /// Whether the drive answers at all, and whether we may actually write to it.
  ///
  /// The probe speaks WebDAV, not plain HTTP: `PROPFIND` to read the collection,
  /// `PUT` to prove write access. The previous probe used `HEAD`, and a HEAD on a
  /// collection is exactly the request a WebDAV server refuses — Nutstore answers
  /// **403**, which reads like "your password is wrong" and sends the user off
  /// fixing credentials that were never the problem.
  Future<String> testConnection() async {
    if (!config.isConfigured) return tr('请先填写服务器地址、账号和应用密码');
    final steps = await _probeServer();
    final failed = steps.where((step) => !step.ok).toList();
    if (failed.isEmpty) return tr('连接成功');
    return failed.first.detail;
  }

  /// The self-check, in the order a real sync runs.
  ///
  /// Every step answers one question and reports its own reason, so the user never
  /// has to guess which part of the chain broke.
  Future<List<SyncProbeStep>> diagnose() async {
    final steps = <SyncProbeStep>[...await _probeServer()];

    // The vault is the one file the protocol stores in the clear. Without it there
    // is nothing to unlock, so it is worth a step of its own.
    try {
      final response = await _http
          .get(_uri(vaultPath), headers: _auth)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        steps.add(_step(tr('同步密钥文件'), true, tr('网盘上找到了同步密钥（{size} 字节）',
        args: {'size': '${response.bodyBytes.length}'})));
      } else if (response.statusCode == 404) {
        steps.add(_step(
            tr('同步密钥文件'), false, tr('网盘上还没有同步密钥：请先在另一台设备上完成一次同步')));
      } else if (response.statusCode == 401) {
        steps.add(_step(tr('同步密钥文件'), false, tr('账号或应用密码不正确（401）')));
      } else {
        steps.add(_step(tr('同步密钥文件'), false, tr('读取同步密钥失败：HTTP {code}', args: {'code': '${response.statusCode}'})));
      }
    } catch (error) {
      steps.add(_step(tr('同步密钥文件'), false, tr('无法读取网盘：{msg}', args: {'msg': '${describeNetworkError(error)}'})));
    }
    return steps;
  }

  /// Ask the drive three separate questions: are you there, may I read you, may I
  /// write you. A read-only share answers the second and fails the third, and that
  /// only shows up here — in a real sync it would look like a mysterious failure
  /// halfway through.
  Future<List<SyncProbeStep>> _probeServer() async {
    final steps = <SyncProbeStep>[];

    // 1. Read. PROPFIND with depth 0 asks "does this collection exist and may I
    //    see it", which is the question a WebDAV server is built to answer.
    try {
      var response = await _send(
        'PROPFIND',
        _collectionUri(''),
        headers: {..._auth, 'content-type': 'application/xml; charset=utf-8', 'depth': '0'},
        body: '<?xml version="1.0" encoding="utf-8"?>'
            '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getetag/></d:prop></d:propfind>',
      ).timeout(const Duration(seconds: 20));
      var code = response.statusCode;
      await response.stream.drain<void>();

      if (code == 404) {
        // A brand new account has no folder yet. Creating it here is what the
        // desktop does too, and it is the difference between "your settings are
        // wrong" and "your folder did not exist yet".
        final created = await _makeCollection();
        steps.add(_step(tr('连接网盘'), created.ok, created.detail));
        if (!created.ok) return steps;
      } else if (code == 401) {
        steps.add(_step(tr('连接网盘'), false, tr('账号或应用密码不正确（401）')));
        return steps;
      } else if (code == 403) {
        steps.add(_step(tr('连接网盘'), false,
            tr('服务器拒绝了这个账号（403）：应用密码要在网盘的「安全选项」里打开 WebDAV 权限，「服务器地址」也要写全（形如 https://dav.jianguoyun.com/dav/你的邮箱）')));
        return steps;
      } else if (code == 207 || (code >= 200 && code < 300)) {
        steps.add(_step(tr('连接网盘'), true, tr('服务器认得这个账号，同步目录可以读取')));
      } else {
        steps.add(_step(tr('连接网盘'), false, tr('服务器返回 {code}', args: {'code': '$code'})));
        return steps;
      }
    } catch (error) {
      steps.add(_step(tr('连接网盘'), false, tr('无法连接到网盘：{msg}', args: {'msg': '${describeNetworkError(error)}'})));
      return steps;
    }

    // 2. Write. Put one small file and delete it again.
    const probe = '.remindsync-probe';
    try {
      final response = await _send(
        'PUT',
        _uri(probe),
        headers: {..._auth, 'content-type': 'application/octet-stream'},
        body: 'ok',
      ).timeout(const Duration(seconds: 20));
      final code = response.statusCode;
      await response.stream.drain<void>();
      if (code >= 300) {
        steps.add(_step(tr('写入权限'), false,
            tr('写不进网盘（HTTP {code}）：这个账号只有读权限，或者「同步目录」填错了（它要写网盘里的文件夹名，比如 remindsync）',
                args: {'code': '$code'})));
        return steps;
      }
      final removed = await _send('DELETE', _uri(probe), headers: _auth)
          .timeout(const Duration(seconds: 20));
      await removed.stream.drain<void>();
      steps.add(_step(tr('写入权限'), true, tr('可以写入网盘')));
    } catch (error) {
      steps.add(_step(tr('写入权限'), false, tr('写不进网盘：{msg}', args: {'msg': '${describeNetworkError(error)}'})));
    }
    return steps;
  }

  /// Create the sync folder. "Already exists" counts as success.
  Future<({bool ok, String detail})> _makeCollection() async {
    try {
      final response = await _send('MKCOL', _collectionUri(''), headers: _auth)
          .timeout(const Duration(seconds: 20));
      final code = response.statusCode;
      await response.stream.drain<void>();
      if (code == 201 || code == 200) {
        return (ok: true, detail: tr('同步目录还不存在，已经替你建好了'));
      }
      if (code == 405 || code == 409 || code == 301) {
        return (ok: true, detail: tr('服务器认得这个账号，同步目录可以读取'));
      }
      if (code == 401) {
        return (ok: false, detail: tr('账号或应用密码不正确（401）'));
      }
      if (code == 403) {
        return (ok: false, detail: tr('服务器拒绝了这个账号（403）：应用密码要在网盘的「安全选项」里打开 WebDAV 权限'));
      }
      return (ok: false, detail: tr('创建同步目录失败：HTTP {code}', args: {'code': '$code'}));
    } catch (error) {
      return (ok: false, detail: tr('无法访问网盘：{msg}', args: {'msg': '${describeNetworkError(error)}'}));
    }
  }

  /// The address of a collection. It always ends in a slash.
  ///
  /// Without the slash the server answers 301, and a client that follows a 301 by
  /// rewriting MKCOL into GET ends up asking a folder for its contents — which
  /// Nutstore refuses with 403. The trailing slash removes the redirect entirely.
  Uri _collectionUri(String logicalPath) {
    final base = config.scopedUrl();
    if (logicalPath.isEmpty) return Uri.parse('$base/');
    return Uri.parse('$base/${logicalPath}/');
  }

  /// Send a request **without** following redirects automatically.
  ///
  /// Dart rewrites the method to GET on a 301/302/303, which turns MKCOL and PUT
  /// into something the server treats as a read of a folder. Redirects are
  /// followed by hand in [_send] so the method survives.
  Future<http.StreamedResponse> _sendRaw(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    final request = http.Request(method, uri)
      ..followRedirects = false
      ..headers.addAll(headers);
    if (body != null) request.body = body;
    return _http.send(request);
  }

  /// Send a request, following a redirect once — keeping the method intact.
  Future<http.StreamedResponse> _send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    var response = await _sendRaw(method, uri, headers: headers, body: body);
    if (response.statusCode == 301 ||
        response.statusCode == 307 ||
        response.statusCode == 308) {
      final location = response.headers['location'];
      if (location != null && location.isNotEmpty) {
        final next = uri.resolve(location);
        if (next != uri) {
          response = await _sendRaw(method, next, headers: headers, body: body);
        }
      }
    }
    return response;
  }

  /* ---------------------------------------------------------------- */
  /* Presence                                                          */
  /* ---------------------------------------------------------------- */

  /// Say hello: "this device is here, and this is what it is called".
  ///
  /// The record is a small encrypted JSON blob — a name, a platform and a
  /// timestamp, never task content. The other clients read it to show who is
  /// taking part in the sync. The file name is derived from the device id the
  /// same way the desktop client derives it, so both write to the same place.
  Future<void> publishPresence() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final fileName = await KeyDerivation.fileNameFor(
      nameKey: nameKey,
      logicalPath: '$presenceDir/$deviceId',
    );
    final record = {
      'deviceId': deviceId,
      'name': deviceName,
      'fileName': fileName,
      'createdAt': now,
      'lastSeenAt': now,
      'platform': detectPlatform(),
    };
    final sealed = await Envelope.seal(
      key: contentKey,
      plaintext: Uint8List.fromList(utf8.encode(jsonEncode(record))),
    );
    final response = await _http.put(
      _uri('$presenceDir/$fileName'),
      headers: {..._auth, 'content-type': 'application/octet-stream'},
      body: sealed,
    );
    if (response.statusCode >= 300) {
      throw StateError(tr('写入设备记录失败：HTTP {code}', args: {'code': '${response.statusCode}'}));
    }
  }

  /// Read every presence file on the drive: the devices that are taking part.
  ///
  /// A device that has not said hello for a long time simply stops appearing —
  /// the list is derived from the files, so there is nothing to clean up.
  Future<List<SyncDevice>> listDevices() async {
    final names = await _listCollection(presenceDir);
    final devices = <SyncDevice>[];
    for (final name in names.take(50)) {
      try {
        final response =
            await _http.get(_uri('$presenceDir/$name'), headers: _auth);
        if (response.statusCode != 200) continue;
        final plain =
            await Envelope.open(key: contentKey, envelope: response.bodyBytes);
        final json = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
        final id = json['deviceId'] as String? ?? '';
        final label = json['name'] as String? ?? '';
        if (id.isEmpty || label.isEmpty) continue;
        devices.add(SyncDevice(
          deviceId: id,
          name: label,
          platform: json['platform'] as String? ?? '',
          lastSeenAt: DateTime.fromMillisecondsSinceEpoch(
              json['lastSeenAt'] as int? ?? 0),
          isCurrent: id == deviceId,
        ));
      } catch (_) {
        // A record we cannot read is skipped, not fatal: one bad file must not
        // hide the other devices.
      }
    }
    devices.sort((a, b) => b.lastSeenAt.compareTo(a.lastSeenAt));
    return devices;
  }

  /// The names of the files inside a collection, read with a depth-1 PROPFIND.
  Future<List<String>> _listCollection(String logicalPath) async {
    final response = await _send(
      'PROPFIND',
      _collectionUri(logicalPath),
      headers: {
        ..._auth,
        'content-type': 'application/xml; charset=utf-8',
        'depth': '1',
      },
      body: '<?xml version="1.0" encoding="utf-8"?>'
          '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/>'
          '<d:getcontentlength/></d:prop></d:propfind>',
    ).timeout(const Duration(seconds: 20));
    final code = response.statusCode;
    if (code != 207 && (code < 200 || code >= 300)) {
      await response.stream.drain<void>();
      return const [];
    }
    final body = await response.stream.bytesToString();
    return parseDavNames(body, logicalPath);
  }

  /* ---------------------------------------------------------------- */
  /* Manifest                                                          */
  /* ---------------------------------------------------------------- */

  /// The manifest on the drive, and the tag it had when it was read.
  ///
  /// The tag is what makes the write below safe: if another device rewrote the
  /// manifest in the meantime, the write is refused and the two manifests are
  /// merged instead of one of them winning.
  ({Map<String, dynamic>? manifest, String? etag}) _manifest = (
    manifest: null,
    etag: null,
  );

  /// 轻量检查：只 `GET` 一次 `manifest.bin`，返回它的内容指纹。
  ///
  /// 「别的设备动过数据没有」只需要这一个请求：不解锁、不读 `vault.bin`、不发
  /// `PROPFIND`、不碰 presence。网盘上还没有索引（404）时返回 null。
  ///
  /// 每次检查都会重新读，不复用 [_manifest]：要的正是「网盘上现在是什么样」，
  /// 用上次同步时缓存的那一份就永远看不到变化。
  Future<ManifestMark?> readManifestMark() async {
    final http.Response response;
    try {
      response = await _http
          .get(_uri(manifestPath), headers: _auth)
          .timeout(const Duration(seconds: 20));
    } on Object catch (error) {
      throw StateError(tr('无法读取网盘索引：{msg}',
          args: {'msg': describeNetworkError(error)}));
    }
    if (response.statusCode == 404) return null;
    if (response.statusCode == 401) {
      throw StateError(tr('网盘账号或应用密码不正确（401）'));
    }
    if (response.statusCode == 429 || response.statusCode == 503) {
      throw _throttled(
          response.statusCode,
          response.headers,
          tr('读取 manifest 失败：HTTP {code}',
              args: {'code': '${response.statusCode}'}));
    }
    if (response.statusCode != 200) {
      throw StateError(tr('读取 manifest 失败：HTTP {code}',
          args: {'code': '${response.statusCode}'}));
    }
    return ManifestMark(await manifestDigest(response.bodyBytes));
  }

  /// manifest 内容的摘要。写下去和读回来算的是同一个函数，两边才对得上。
  static Future<String> manifestDigest(List<int> bytes) async {
    final hash = await Sha256().hash(bytes);
    return base64Url.encode(hash.bytes);
  }

  /// 读回来的那份 manifest 的指纹。
  ///
  /// 一轮什么都没变的同步不会再写 manifest（省掉一个 PUT），这时它拿这份读回
  /// 来的指纹当基线交给轻量检查，和「写下去之后算一遍」是同一个值。
  ManifestMark? _readMark;

  /// 推送阶段撞上的第一个限流（429 / 503）。
  ///
  /// `_publish` 要返回「这条推没推上去」，以前 429/503 也只是 `false`，于是
  /// 循环继续把剩下的任务一条条 PUT 一遍——限流的时候最不该做的就是接着敲。
  /// 记在这里，循环看到它就停，等 manifest 处理完再把它抛给上层冷却。
  SyncThrottled? _pushThrottle;

  Future<Map<String, dynamic>?> _readManifest() async {
    final response = await _http.get(_uri(manifestPath), headers: _auth);
    if (response.statusCode == 404) {
      _manifest = (manifest: null, etag: null);
      _readMark = null;
      return null;
    }
    if (response.statusCode == 429 || response.statusCode == 503) {
      throw _throttled(
          response.statusCode,
          response.headers,
          tr('读取 manifest 失败：HTTP {code}',
              args: {'code': '${response.statusCode}'}));
    }
    if (response.statusCode != 200) {
      throw StateError(tr('读取 manifest 失败：HTTP {code}', args: {'code': '${response.statusCode}'}));
    }
    // The manifest sits at a fixed path, so it is the one file on the drive that
    // can belong to a *different* vault: create the 同步密钥 again, or point two
    // devices at one folder with different keys, and this file outlives its key.
    // The desktop client meets the same file and shrugs (`sync.ts` catches the
    // open failure, logs `error.corrupt` and reseeds); without the same guard the
    // phone aborted the whole pass with a bare `SecretBoxAuthenticationError`,
    // which told the user nothing. Treat it as "the drive has no index" — the
    // merged write at the end of the pass then replaces it with a fresh one.
    final Map<String, dynamic> parsed;
    try {
      final plain =
          await Envelope.open(key: contentKey, envelope: response.bodyBytes);
      parsed = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
      _manifest = (manifest: parsed, etag: response.headers['etag']);
      _readMark = ManifestMark(await manifestDigest(response.bodyBytes));
    } on Object {
      _manifest = (manifest: null, etag: null);
      _readMark = null;
      lastWarning = tr('网盘上有一份别的同步密钥写的索引，已当作空的，并重新上传');
      return null;
    }
    return parsed;
  }

  Future<void> _writeManifest(Map<String, dynamic> manifest) async {
    final sealed = await Envelope.seal(
      key: contentKey,
      plaintext: Uint8List.fromList(utf8.encode(jsonEncode(manifest))),
    );
    final headers = <String, String>{
      ..._auth,
      'content-type': 'application/octet-stream',
    };
    final etag = _manifest.etag;
    if (etag != null && etag.isNotEmpty) headers['if-match'] = etag;
    final response = await _http.put(
      _uri(manifestPath),
      headers: headers,
      body: sealed,
    );
    if (response.statusCode == 412) {
      throw ManifestConflict(tr('另一个设备刚改过 manifest'));
    }
    if (response.statusCode == 429 || response.statusCode == 503) {
      throw _throttled(
          response.statusCode,
          response.headers,
          tr('写入 manifest 失败：HTTP {code}',
              args: {'code': '${response.statusCode}'}));
    }
    if (response.statusCode >= 300) {
      throw StateError(tr('写入 manifest 失败：HTTP {code}', args: {'code': '${response.statusCode}'}));
    }
    // 服务器上存的就是这串字节：记住它的指纹，下一次轻量检查读回同样的内容
    // 就知道「这一轮之后没人动过」，不会刚同步完又立刻同步一遍。
    lastWrittenManifestMark = ManifestMark(await manifestDigest(sealed));
  }

  /// Write the manifest, merging with whatever the drive holds.
  ///
  /// Another device may write the manifest between our read and our write. The
  /// `If-Match` tag makes the server refuse the write in that case, and the two
  /// indexes are merged and the write retried — without that, one device's
  /// manifest would quietly drop the other's operations and a task would stop
  /// travelling.
  Future<void> _writeManifestMerged(Map<String, dynamic> manifest) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await _writeManifest(manifest);
        return;
      } on ManifestConflict {
        final fresh = await _readManifest();
        if (fresh == null) return;
        final freshIndex = fresh['oplogIndex'];
        final merged = <String, dynamic>{
          if (freshIndex is Map) ...freshIndex,
          ...(manifest['oplogIndex'] as Map? ?? const {}),
        };
        manifest = {...manifest, 'oplogIndex': merged};
      }
    }
    throw StateError(tr('写入 manifest 失败：网盘上的清单一直在变'));
  }

  /// Create the sync folder tree when the drive does not have it yet.
  ///
  /// A PUT into a missing collection answers 409 on every server that follows the
  /// protocol, so a brand-new account cannot be written to without this. Servers report
  /// "already exists" as 405 or 409 (some as 201), and all of those mean proceed.
  ///
  /// Public because creating the first vault is not a sync pass: the controller has
  /// to make the folder before it can PUT `vault.bin`, and this is the one place
  /// that knows the MKCOL status codes.
  Future<void> ensureFolders() async {
    for (final path in <String>['', oplogDir, presenceDir]) {
      final http.StreamedResponse response;
      try {
        // `Client` has no verb-generic helper, so a custom MKCOL goes through a
        // Request object. The body is never read: only the status matters.
        response = await _send('MKCOL', _collectionUri(path), headers: _auth);
      } on http.ClientException catch (error) {
        throw StateError(tr('无法访问网盘：{msg}', args: {'msg': '$error'}));
      }
      final code = response.statusCode;
      await response.stream.drain<void>();
      // 405 = 已经存在（RFC 4918 的标准回法）；301 = 少了结尾斜杠。
      // 409 **不是**「已存在」：它的含义是「父目录不存在」，把它当成功会让
      // 后面的 PUT 直接 404，用户只看到「没建出来」却不知道是地址写错了。
      if (code == 201 || code == 405 || code == 301) continue;
      if (code == 409) {
        throw StateError(tr(
            '网盘上没有这个目录的上一层：多半是「服务器地址」少了路径前缀（例如 /dav）。'
            '地址应形如 https://你的服务/路径，同步目录填这一层下面的文件夹名'));
      }
      if (code == 401) {
        throw StateError(tr('账号或应用密码不正确（401）'));
      }
      if (code == 403) {
        throw StateError(tr('服务器拒绝了这个账号（403）：应用密码要在网盘的「安全选项」里打开 WebDAV 权限'));
      }
      if (code == 429 || code == 503) {
        throw _throttled(
            code,
            response.headers,
            path.isEmpty
                ? tr('创建同步目录失败：HTTP {code}', args: {'code': '$code'})
                : tr('创建同步目录失败（{path}）：HTTP {code}',
                    args: {'path': path, 'code': '$code'}));
      }
      if (code >= 300) {
        throw StateError(path.isEmpty
            ? tr('创建同步目录失败：HTTP {code}', args: {'code': '$code'})
            : tr('创建同步目录失败（{path}）：HTTP {code}',
                args: {'path': path, 'code': '$code'}));
      }
    }
  }

  /* ---------------------------------------------------------------- */
  /* Operations                                                        */
  /* ---------------------------------------------------------------- */

  /// Serialise an operation. Plain JSON inside the envelope, matching the other
  /// clients field for field: the patches live under `patches`, and a timestamp
  /// is an object with its three parts — not a string.
  Map<String, dynamic> _encodeOp(Op op) => {
        'opId': op.id,
        'deviceId': op.deviceId,
        'hlc': op.hlc == null ? null : hlcToJson(op.hlc!),
        'docId': op.docId,
        'kind': op.kind.name,
        'patches': [
          for (final patch in op.patches)
            {
              'key': patch.key,
              'value': patch.value,
              'hlc': hlcToJson(patch.hlc),
            },
        ],
        'ts': op.ts,
      };

  Op _decodeOp(Map<String, dynamic> json) {
    final patches = <FieldPatch>[];
    // `entries` is what an older build of this app wrote; reading it costs
    // nothing and keeps those files usable.
    final raw = json['patches'] ?? json['entries'];
    if (raw is List) {
      for (final patch in raw) {
        if (patch is! Map) continue;
        final hlc = hlcFromJson(patch['hlc']);
        if (hlc == null) continue;
        patches.add(FieldPatch(
          key: patch['key'] as String? ?? '',
          value: patch['value'],
          hlc: hlc,
        ));
      }
    }
    return Op(
      id: json['opId'] as String? ?? '',
      docId: json['docId'] as String? ?? '',
      deviceId: json['deviceId'] as String? ?? '',
      kind: switch (json['kind'] as String? ?? 'update') {
        'create' => OpKind.create,
        'delete' => OpKind.delete,
        'restore' => OpKind.restore,
        'patch' => OpKind.patch,
        _ => OpKind.update,
      },
      patches: patches,
      hlc: hlcFromJson(json['hlc']),
      ts: (json['ts'] as num?)?.toInt() ?? 0,
    );
  }

  /* ---------------------------------------------------------------- */
  /* Sync                                                              */
  /* ---------------------------------------------------------------- */

  /// One pass: pull what other devices published, merge, then push ours.
  ///
  /// Pull before push, and never destructive: the local document only gains
  /// fields whose timestamp wins. A conflict therefore cannot lose data — the
  /// loser keeps its own value until its own next write.
  Future<SyncOutcome> syncOnce({bool retried = false}) async {
    if (!config.isConfigured) {
      return SyncOutcome(pulled: 0, pushed: 0, message: tr('请先在设置里填写网盘信息'));
    }
    lastWarning = null;
    lastWrittenManifestMark = null;
    _pushThrottle = null;

    // 1. The remote manifest says which operations live on the drive.
    final remote = await _readManifest();
    // 目录只在「连 manifest 都还没有」时才去建（MKCOL × 3）。
    //
    // 以前每一轮完整同步都先发 3 个 MKCOL：目录早就在了，服务器只会回 405，
    // 却仍然是 3 个计入限额的请求。现在 manifest 能读到，说明目录早就在；
    // 读不到（首次 / 目录被删）才建，建完再继续。这样一轮「什么都没变」
    // 的同步只剩一个 GET。
    if (remote == null) await ensureFolders();
    _index.clear();
    if (remote != null) {
      final remoteIndex = remote['oplogIndex'];
      if (remoteIndex is Map) {
        for (final entry in remoteIndex.entries) {
          _index[entry.key as String] = entry.value;
        }
      }
    }
    _applied = await _loadAppliedOps();

    // 本机的时钟。整个这一轮都用它：拉取时它要「看见」远端的时间戳，
    // 推送时它给出的戳必须排在刚刚看见的那些之后。
    final clock = _clock;

    // 1b. 这个目录里一条都不是本机写的，可本机明明有同步过的文档。
    //
    // 这正是「原来的任务没过去」的样子：任务以前推到了**另一个目录**（或者用
    // 另一把钥匙推的），本机记着「这些字段已经发过了」，于是新目录里一条都没有，
    // 两边都显示「已同步」。清掉本机的同步状态再来一遍，这一回没有任何文档，
    // 每个字段都会当成新内容发出去——远端按时间戳合并，不覆盖别人的。
    if (!retried) {
      final mine = _index.values.where((value) {
        return value is Map && value['deviceId'] == deviceId;
      }).length;
      if (mine == 0) {
        final documents = await store.loadDocumentIds();
        // **本机已经从这个目录拉过东西，就别再 reset。**
        //
        // 新设备（第三台手机）天然满足「远端一条都不是本机写的」——它从没
        // 推过任何东西。但它在第一轮里已经拉下来一批文档，于是第二轮就
        // 撞上这个判断 → resetSyncState() → 进度和 appliedOps 一起被清空
        // → 从头再拉 → 又撞一次限流 → 再清空……
        //
        // 用户看到的就是「加第三台设备，怎么都同步不完，一直限流」。
        //
        // 判据换成「本机有没有这个目录的拉取进度」：`appliedOps` 非空
        // 就说明目录和钥匙都是对的，只是还没轮到本机推东西而已。
        final hasPulledHere = _applied.isNotEmpty;
        if (documents.isNotEmpty && !hasPulledHere) {
          await store.resetSyncState();
          return syncOnce(retried: true);
        }
      }
    }

    // 2. Pull the operations we have not applied yet.
    var pulled = 0;
    // 「索引里有、却拿不到 / 解不开」的条数。
    //
    // 这三种情况以前**全都静默跳过**：GET 不是 200 就 continue，解密或解析
    // 失败就 catch 吞掉。于是「电脑端推了、手机端就是看不到」这种故障在手机上
    // 表现成「已同步、什么都没有」，一个字的线索都不留。
    //
    // 现在数出来，并挂到这一轮的 warning 上：用户同步完就能看到「索引里 12 条，
    // 3 条取不到文件、2 条解不开」——是没推、推丢了、还是钥匙不对，一眼分开。
    var missingFiles = 0;
    var unreadable = 0;
    String? firstReadError;
    // 这一轮真正应用下去几条：用来分批落盘（断点续传）和节流。
    var appliedThisRound = 0;
    for (final opId in _index.keys.toList()) {
      if (_applied.contains(opId)) continue;
      final fileName = await KeyDerivation.fileNameFor(
        nameKey: nameKey,
        logicalPath: '$oplogDir/$opId',
      );
      final response = await _http.get(_uri('$oplogDir/$fileName'), headers: _auth);
      // 429 / 503：网盘在限流。
      //
      // 这里**先把已经拿到的进度落盘再抛**。以前进度只在整轮结束时保存一次，
      // 于是一撞限流这一轮就白干——下一轮从第一条开始重拉，再撞一次限流，
      // 越试越糟，新设备（历史最多、要拉的条数最多）几乎永远同步不完。
      //
      // 抛出去而不是静默 continue：上层 `SyncController` 认得 503/429，
      // 会进入 30 分钟冷却，而不是继续在这里敲。
      if (response.statusCode == 429 || response.statusCode == 503) {
        await _saveAppliedOps(_applied);
        throw _throttled(
          response.statusCode,
          response.headers,
          tr(
            'HTTP {code}（网盘限流；已拉 {got}/{total} 条，稍后接着来）',
            args: {
              'code': '${response.statusCode}',
              'got': '${_applied.length}',
              'total': '${_index.length}',
            },
          ),
        );
      }
      if (response.statusCode != 200) {
        missingFiles += 1;
        debugPrint('remote op $opId missing: HTTP ${response.statusCode}');
        continue;
      }
      var applied = false;
      try {
        final plain = await Envelope.open(key: contentKey, envelope: response.bodyBytes);
        final op = _decodeOp(jsonDecode(utf8.decode(plain)) as Map<String, dynamic>);
        // 远端的时间戳要「看见」：本机这一轮之后的每一次改动都必须排在它后面。
        //
        // 以前这个时钟是每轮新造的、也从来不 observe 远端，于是本机改动拿到
        // 的戳只跟**本机墙上时间**有关。手机时间慢一分钟、或者电脑端刚写完
        // 的那条更「新」，本机这条就会被远端按「谁新谁赢」悄悄盖掉——用户
        // 明明刚改过，那条改动却没过去。先看见再动手，才谈得上精准。
        final remoteStamp = op.hlc;
        if (remoteStamp != null) clock.observe(remoteStamp);
        if (op.docId == AppearanceSync.docId) {
          await _applyRemotePrefs(op);
        } else if (op.docId.startsWith('l:')) {
          await _applyRemoteList(op);
        } else {
          await _applyRemote(op);
          pulled += 1;
        }
        _applied.add(opId);
        applied = true;
      } catch (error) {
        // A file we cannot read is skipped, not fatal: another device may have
        // written it with a format this build does not know yet. But it is
        // counted now — silence is what made this class of bug invisible.
        unreadable += 1;
        firstReadError ??= '$error';
        debugPrint('remote op $opId unreadable: $error');
      }
      if (!applied) continue;
      appliedThisRound += 1;
      // 分批落盘 + 喘气。
      //
      // 新设备第一次同步要拉全部历史（oplog 只增不删，见 1.3.84 的修复），
      // 几百条请求连着打，坚果云这类按请求数限流的网盘必然回 503。这里每
      // [pullProgressBatch] 条存一次进度、停 [pullThrottle] 一下：
      // 既降低瞬时速率，也让中途被打断时能接着上次的位置来。
      if (appliedThisRound % pullProgressBatch == 0) {
        await _saveAppliedOps(_applied);
        await Future<void>.delayed(pullThrottle);
      }
    }
    if (missingFiles > 0 || unreadable > 0) {
      lastWarning = tr(
        '远端索引里 {total} 条，其中 {missing} 条取不到文件、{bad} 条解不开{sample}',
        args: {
          'total': '${_index.length}',
          'missing': '$missingFiles',
          'bad': '$unreadable',
          'sample': firstReadError == null ? '' : tr('（第一条：{e}）', args: {'e': firstReadError}),
        },
      );
    }
    await _saveAppliedOps(_applied);

    // 远端任务上出现过的清单名，补进本地清单表：电脑端建的清单在手机上
    // 也就有了（清单页、按清单筛选都看得到）。
    //
    // 本地已有的任务也要扫一遍：老版本同步下来的那条早就 applied 过了，
    // 这一轮不会再走 `_applyRemote`，只靠「拉取时顺手记」永远补不到它。
    // 空清单不在这个范围里，那要清单自己作为一份文档同步，见 3b。
    final listNames = <String>{..._seenListNames};
    for (final task in await store.loadAll()) {
      final name = task.listName?.trim() ?? '';
      if (name.isNotEmpty) listNames.add(name);
    }
    await _adoptSeenLists(listNames);

    // 3. Push what changed here, one operation per task.
    final tasks = await store.loadAll();
    var pushed = 0;
    // 本次真正推出去的标签字段数：用来确认「加在手机上」有没有离开设备。
    var tagsPushed = 0;
    var completedPushed = 0;
    for (final task in tasks) {
      final docId = taskDocId(task.id);
      final doc = await _loadDoc(docId);
      // 本机这份文档上的时间戳也要「看见」：里面有远端写的字段，也有本机
      // 上一轮写的。这一轮拉取时应用过的远端操作已经进到文档里了，时钟
      // 必须排在它们后面——否则本机这一次的改动会被旧的那条盖掉。
      final known = doc == null ? null : _maxStamp(doc.stamps);
      if (known != null) clock.observe(known);
      final next = taskToFields(task);
      final stamp = clock.tick();
      final patches = _diff(doc, next, stamp);
      if (patches.isEmpty) continue;
      if (await _publish(docId: docId, patches: patches, stamp: stamp)) {
        pushed += 1;
        for (final patch in patches) {
          if (patch.key.startsWith('tag:') && patch.value == true) tagsPushed += 1;
          if (patch.key.startsWith('completedDay:') && patch.value == true) {
            completedPushed += 1;
          }
        }
      }
      // 这个 PUT 撞上限流：别再对剩下的任务一个个敲门了，收手去冷却。
      if (_pushThrottle != null) break;
    }

    // 3b. Tasks deleted here: the row is gone but the document is still there.
    //     A `deleted` patch tells the other devices to delete it as well.
    if (_pushThrottle == null) {
      final knownIds = tasks.map((task) => task.id).toSet();
      for (final docId in await store.loadDocumentIds()) {
        // 只处理任务的文档。以前这里把 `s:prefs`（外观偏好）也当成「任务被删了」：
        // 它不在 tasks 里，于是每台设备第一次同步后都会多推一条
        // `deleted: true` 到偏好文档上——多一个 PUT oplog、多一次 manifest 重写，
        // 偏好文档还平白多出一个墓碑字段。
        if (!docId.startsWith('t:')) continue;
        final taskId = docId.substring(2);
        if (knownIds.contains(taskId)) continue;
        final doc = await _loadDoc(docId);
        if (doc == null || doc.values['deleted'] == true) continue;
        final stamp = clock.tick();
        if (await _publish(
          docId: docId,
          patches: [FieldPatch(key: 'deleted', value: true, hlc: stamp)],
          stamp: stamp,
        )) {
          pushed += 1;
        }
        if (_pushThrottle != null) break;
      }
    }
    // 3c. 外观偏好：一条 `s:prefs` 文档，只装颜色/毛玻璃/圆角这些数字。
    //     照片不进去（几 MB 的 JPEG 会把网盘额度吃光）。
    if (_pushThrottle == null) {
      try {
        final docId = AppearanceSync.docId;
        final doc = await _loadDoc(docId);
        final json = AppearanceSync.fingerprint();
        if (doc?.values['json'] != json) {
          final stamp = clock.tick();
          if (await _publish(
            docId: docId,
            patches: [FieldPatch(key: 'json', value: json, hlc: stamp)],
            stamp: stamp,
          )) {
            pushed += 1;
          }
        }
      } catch (error) {
        // 限流要交给上层去冷却，不能当「外观没推上去」吞掉。
        if (_pushThrottle != null) rethrow;
        debugPrint('prefs push failed: $error');
      }
    }

    await _saveAppliedOps(_applied);

    // 4. Rewrite the manifest so the next device sees the new operations.
    //
    // The snapshot fields are kept as they are: they belong to the device that
    // took the snapshot, and dropping them would make that device download the
    // whole history again.
    final manifest = <String, dynamic>{
      if (remote != null) ...remote,
      'version': ((remote?['version'] as int?) ?? 0) + 1,
      'deviceId': deviceId,
      'deviceName': deviceName,
      'oplogIndex': _index,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    // 3b. 清单：每张清单也是一份文档（`l:<uuid>`）。电脑端一直在同步它们，
    //     手机以前只读自己的清单表——电脑端建的清单手机看得到，手机建的却永远
    //     到不了电脑端。这里补上另一半。
    // 清单文档（l:）不再推送：清单已经从应用里移除，继续同步它们只会
    // 多出若干次 PROPFIND/PUT，让坚果云更容易回 503。

    // 4. 只有「这一轮确实多了操作」或「网盘上还没有 manifest」才写。
    //
    // 以前无条件 PUT 一次：什么都没变的一轮也要 GET manifest + PUT manifest，
    // 服务器上的 version/updatedAt 每次都被 refreshed。现在没有本机推送就
    // 跳过 PUT，把读回来的那份指纹直接当作下一轮轻量检查的基线——内容没变，
    // 基线本来就是它。省下的这个 PUT 是「小数据也很快限流」的主要来源之一。
    final needsManifest = remote == null || pushed > 0;
    if (needsManifest) {
      await _writeManifestMerged(manifest);
    } else {
      final read = _readMark;
      if (read != null) lastWrittenManifestMark = read;
    }
    // 推的时候撞了限流：本轮能做的已经做完（成功的那些已经落盘、manifest
    // 也尽量补齐），现在把限流抛给上层去冷却，而不是继续敲别的任务。
    if (_pushThrottle != null) throw _pushThrottle!;

    final warning = lastWarning;
    return SyncOutcome(
      pulled: pulled,
      pushed: pushed,
      message: tr('拉取 {pulled} 条，推送 {pushed} 条（其中标签 {tags} 个、完成记录 {done} 条），远端共 {total} 条操作{warn}',
          args: {
            'pulled': '$pulled',
            'pushed': '$pushed',
            'tags': '$tagsPushed',
            'done': '$completedPushed',
            'total': '${_index.length}',
            'warn': warning == null ? '' : tr('（{msg}）', args: {'msg': warning}),
          }),
      warning: warning,
    );
  }

  /// Publish one operation and remember it.
  ///
  /// The operation is sealed, written to the oplog under a name derived from
  /// its id, and added to the manifest index. The local document is updated
  /// with the same patches, so the next pass does not publish them again.
  Future<bool> _publish({
    required String docId,
    required List<FieldPatch> patches,
    required Hlc stamp,
  }) async {
    final op = Op(
      id: _newOpId(),
      docId: docId,
      deviceId: deviceId,
      kind: OpKind.update,
      patches: patches,
      hlc: stamp,
      ts: DateTime.now().millisecondsSinceEpoch,
    );
    final sealed = await Envelope.seal(
      key: contentKey,
      plaintext: Uint8List.fromList(utf8.encode(jsonEncode(_encodeOp(op)))),
    );
    final fileName = await KeyDerivation.fileNameFor(
      nameKey: nameKey,
      logicalPath: '$oplogDir/${op.id}',
    );
    final response = await _http.put(
      _uri('$oplogDir/$fileName'),
      headers: {..._auth, 'content-type': 'application/octet-stream'},
      body: sealed,
    );
    if (response.statusCode == 429 || response.statusCode == 503) {
      _pushThrottle ??= _throttled(
          response.statusCode,
          response.headers,
          // 这个异常由 `SyncController` 翻成「限流中，稍后再试」；这里只保留
          // 协议信号（状态码 / Retry-After），不放中文文案。
          'HTTP ${response.statusCode}');
      return false;
    }
    if (response.statusCode >= 300) return false;

    _index[op.id] = {
      'size': sealed.length,
      'hlc': hlcToJson(stamp),
      'deviceId': deviceId,
    };
    final doc = await _loadDoc(docId) ?? DocRecord(id: docId);
    applyOp(doc, op);
    await _saveDoc(doc);
    _applied.add(op.id);
    return true;
  }

  /// 一份文档里最新的那个时间戳。
  static Hlc? _maxStamp(Map<String, Hlc> stamps) {
    Hlc? best;
    for (final stamp in stamps.values) {
      if (best == null || compareHlc(stamp, best) > 0) best = stamp;
    }
    return best;
  }

  /// The fields that changed since the local document was written.
  ///
  /// Only the fields this client owns are compared: a field another client
  /// wrote and this one does not understand (`source`, `updatedAt`) is left
  /// alone rather than wiped.
  List<FieldPatch> _diff(DocRecord? doc, Map<String, Object?> next, Hlc stamp) {    final current = doc?.values ?? const <String, Object?>{};
    final patches = <FieldPatch>[];
    for (final key in next.keys) {
      if (!_managedFields.contains(key) &&
          !key.startsWith('tag:') &&
          !key.startsWith('completedDay:')) {
        continue;
      }
      if (_sameValue(current[key], next[key])) continue;
      patches.add(FieldPatch(key: key, value: next[key], hlc: stamp));
    }
    // A field that is gone now leaves a tombstone: `null` says "this value is
    // gone", and the timestamp keeps it from being resurrected.
    for (final key in current.keys) {
      if (next.containsKey(key)) continue;
      if (!_managedFields.contains(key) &&
          !key.startsWith('tag:') &&
          !key.startsWith('completedDay:')) {
        continue;
      }
      if (current[key] == null) continue;
      patches.add(FieldPatch(key: key, value: null, hlc: stamp));
    }
    return patches;
  }

  /// The fields this client writes. The rest belong to the other clients.
  static const Set<String> _managedFields = {
    'title',
    'notes',
    'due',
    'recurrence',
    'priority',
    'status',
    'completedAt',
    'createdAt',
    'listId',
    'order',
    'deleted',
    // 软删除的时间戳：和电脑端的 `deletedAt` 同名同义，
    // 少了它「最近删除」恢复了也不会同步出去。
    'deletedAt',
    'reminders',
    'dueEnd',
    'strongReminder',
  };

  /// Whether two field values are the same. JSON is compared by its text, which
  /// is exact for everything the format carries.
  static bool _sameValue(Object? a, Object? b) {
    if (a == null || b == null) return a == b;
    return jsonEncode(a) == jsonEncode(b);
  }

  /// A fresh operation id: the device, the clock and a counter.
  String _newOpId() {
    final prefix = deviceId.length > 6 ? deviceId.substring(0, 6) : deviceId;
    return '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_opCounter++}';
  }

  int _opCounter = 0;

  /// Apply one remote operation to the local task list.
  /// 清单文档（`l:<uuid>`）落到本地的清单表里。
  Future<void> _applyRemoteList(Op op) async {
    final doc = await _loadDoc(op.docId);
    if (doc == null) return;
    applyOp(doc, op);
    await _saveDoc(doc);
    final name = (doc.values['name'] as String? ?? '').trim();
    if (name.isEmpty) return;
    if (doc.values['deleted'] == true) {
      await store.deleteList(name);
      await store.writeState('listDoc:$name', '');
      return;
    }
    await store.addList(name);
    await store.writeState('listDoc:$name', doc.id);
  }



  /// 这张清单对应的远端文档 id：先看记下来的映射，再看带同名 name 的 `l:` 文档。


  /// 应用远端的外观偏好（`s:prefs`）。
  Future<void> _applyRemotePrefs(Op op) async {
    final doc = await _loadDoc(op.docId) ?? DocRecord(id: op.docId);
    if (applyOp(doc, op).isEmpty) return;
    await _saveDoc(doc);
    final raw = doc.values['json'];
    if (raw is String) {
      await AppearanceSync.applyJson(raw);
    }
  }

  Future<void> _applyRemote(Op op) async {
    final taskId = op.docId.replaceFirst(RegExp(r'^t:'), '');
    final doc = await _loadDoc(op.docId) ?? DocRecord(id: op.docId);
    if (applyOp(doc, op).isEmpty) return;
    await _saveDoc(doc);

    final merged = fieldsToTask(taskId, doc.values);
    if (merged == null) {
      await store.delete(taskId);
      await store.deleteDocument(op.docId);
    } else {
      await store.upsert(merged);
      // 任务带着一个「清单表里还没有」的清单名：记下来，拉完统一补。
      //
      // 电脑端没有「清单」这个实体，清单只是任务上的一个字符串字段
      // （`listId` / `listName` 都是名字）。所以电脑端建的清单，任务能同步
      // 过来，清单本身却不在 —— 手机端清单页是按本地 `lists` 表画的，于是
      // 那个清单在手机上根本不存在，按清单筛选也筛不出来。
      //
      // 这里补齐：任务上出现过什么清单名，就把它们补进清单表。
      final name = merged.listName?.trim() ?? '';
      if (name.isNotEmpty) _seenListNames.add(name);
    }
  }

  /// 这一轮拉取里遇到的任务清单名，拉完统一补进清单表。
  final Set<String> _seenListNames = <String>{};

  /// 把 [seen] 里的清单名补进本地清单表（已存在的不动）。
  ///
  /// 已知清单先一次性取出来再比对：清单表通常只有几条，而任务可能上千条，
  /// 逐条 `addList` 就是上千次主键查询。
  ///
  /// 「已存在」包括**软删除**的那些：真实存储的 `addList` 是按名字查的，
  /// 名字在表里就直接返回 false，所以用户刚删掉的清单不会因为某个任务还
  /// 引用着它而自己冒回来。
  Future<void> _adoptSeenLists(Set<String> seen) async {
    if (seen.isEmpty) return;
    Set<String> known;
    try {
      known = (await store.loadLists()).toSet();
    } catch (error) {
      debugPrint('load lists failed: $error');
      return;
    }
    for (final name in seen) {
      if (known.contains(name)) continue;
      try {
        if (await store.addList(name)) known.add(name);
      } catch (error) {
        // 补不进去不该让整轮同步失败：任务本身已经落地了。
        debugPrint('adopt list failed: $name ($error)');
      }
    }
    seen.clear();
  }

  /* ---------------------------------------------------------------- */
  /* The local document                                                */
  /* ---------------------------------------------------------------- */

  /// Read a task's document: the fields and the timestamp of each of them.
  Future<DocRecord?> _loadDoc(String docId) async {
    final document = await store.loadDocument(docId);
    if (document == null) return null;
    return DocRecord(
      id: docId,
      values: Map<String, Object?>.from(document.values),
      stamps: Map<String, Hlc>.from(document.clocks),
    );
  }

  /// Write a task's document back.
  Future<void> _saveDoc(DocRecord doc) async {
    await store.saveDocument(
      doc.id,
      SyncDocument(values: doc.values, clocks: doc.stamps),
    );
  }

  /// The operations this device has already applied.
  Future<Set<String>> _loadAppliedOps() async {
    final raw = await store.readState('appliedOps');
    if (raw == null) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<String>().toSet();
    } on FormatException {
      // A state we cannot read is treated as empty: the operations are simply
      // applied again, which changes nothing.
    }
    return <String>{};
  }

  Future<void> _saveAppliedOps(Set<String> applied) async {
    await store.writeState('appliedOps', jsonEncode(applied.toList()));
  }
}

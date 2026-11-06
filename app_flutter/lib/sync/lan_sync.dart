import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../l10n/app_locale.dart';

/// 一台在同一局域网里、可以被当作 WebDAV 网盘使用的设备。
///
/// 它不是「另一套同步协议」：`SyncEngine` 仍然说 WebDAV，只是 base URL 从
/// 坚果云换成了 `http://192.168.x.x:48620`。加密信封、文件名 HMAC、
/// manifest/oplog 的结构一个字节都没变。
class LanPeer {
  const LanPeer({
    required this.deviceId,
    required this.name,
    required this.host,
    required this.port,
    required this.secret,
    required this.keyFingerprint,
    this.lastSeen,
  });

  final String deviceId;
  final String name;
  final String host;
  final int port;

  /// 配对时对端发的一次性共享密钥，用作 WebDAV 的 Basic 密码。
  final String secret;

  /// 配对时双方核对过的同步密钥指纹。每个请求都带上它，对端会再核一次。
  final String keyFingerprint;

  final DateTime? lastSeen;

  String get baseUrl => 'http://$host:$port';

  LanPeer copyWith({String? host, int? port, DateTime? lastSeen}) => LanPeer(
        deviceId: deviceId,
        name: name,
        host: host ?? this.host,
        port: port ?? this.port,
        secret: secret,
        keyFingerprint: keyFingerprint,
        lastSeen: lastSeen ?? this.lastSeen,
      );

  Map<String, Object?> toJson() => {
        'deviceId': deviceId,
        'name': name,
        'host': host,
        'port': port,
        'secret': secret,
        'keyFingerprint': keyFingerprint,
      };

  factory LanPeer.fromJson(Map<String, Object?> json) => LanPeer(
        deviceId: json['deviceId'] as String? ?? '',
        name: json['name'] as String? ?? '',
        host: json['host'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? LanSyncServer.defaultPort,
        secret: json['secret'] as String? ?? '',
        keyFingerprint: json['keyFingerprint'] as String? ?? '',
      );
}

/// 局域网同步的设置：一个总开关 + 记住的已配对设备。
///
/// 默认关。打开后每次同步先看有没有已配对、可连上的设备；有就走局域网，
/// 没有或失败再回原来的 WebDAV。
class LanSettings {
  const LanSettings({this.enabled = false, this.peers = const []});

  final bool enabled;
  final List<LanPeer> peers;

  LanSettings copyWith({bool? enabled, List<LanPeer>? peers}) =>
      LanSettings(enabled: enabled ?? this.enabled, peers: peers ?? this.peers);

  Map<String, Object?> toJson() => {
        'enabled': enabled,
        'peers': [for (final peer in peers) peer.toJson()],
      };

  factory LanSettings.fromJson(Map<String, Object?> json) {
    final raw = json['peers'];
    return LanSettings(
      enabled: json['enabled'] as bool? ?? false,
      peers: raw is List
          ? [
              for (final item in raw)
                if (item is Map)
                  LanPeer.fromJson(Map<String, Object?>.from(item)),
            ]
          : const [],
    );
  }
}

/// 局域网设置存在应用私有目录里，和同步设置、任务库放在一起。
class LanSettingsStore {
  LanSettingsStore._(this._file);

  final File _file;

  static Future<LanSettingsStore> open() async {
    final directory = await getDatabasesPath();
    return LanSettingsStore._(File(p.join(directory, 'lan-sync.json')));
  }

  Future<LanSettings> load() async {
    try {
      if (!await _file.exists()) return const LanSettings();
      final decoded = jsonDecode(await _file.readAsString());
      if (decoded is! Map) return const LanSettings();
      return LanSettings.fromJson(Map<String, Object?>.from(decoded));
    } on Object {
      // 配置文件坏了就回到默认关：绝不能因为一行 JSON 让应用起不来。
      return const LanSettings();
    }
  }

  Future<void> save(LanSettings settings) async {
    await _file.writeAsString(jsonEncode(settings.toJson()),
        mode: FileMode.writeOnly);
  }
}

/// 局域网 WebDAV 服务端。
///
/// 只实现同步引擎真正会发的那些方法：PROPFIND（depth 0/1）、GET、PUT、
/// MKCOL、DELETE。**每个写操作都是先写临时文件再 rename**，所以对端不会
/// 读到半个文件；PUT 还支持 `If-None-Match` / `If-Match`，重复写同一个
/// 内容寻址的 oplog 文件是幂等的。
///
/// 安全：
///  * 每个请求都要 Basic 认证（配对时发的 secret）和 `x-remindsync-key`，
///    后者必须等于本机的同步密钥指纹；
///  * 路径逐段检查，`..`、`.`、路径分隔符一律拒绝，解析后还必须落在
///    [directory] 里面——不能拿它读手机上的别的文件。
class LanSyncServer {
  LanSyncServer({
    required this.directory,
    this.port = defaultPort,
    this.deviceId = '',
    this.deviceName = '',
  });

  static const int defaultPort = 48620;
  static const String _pairPath = '/.remindsync/pair';
  static const String _infoPath = '/.remindsync/info';

  final Directory directory;
  final int port;
  final String deviceId;
  final String deviceName;

  HttpServer? _server;
  final Map<String, String> _secrets = <String, String>{};
  final Random _random = Random.secure();
  String _pairingCode = '';
  String _selfSecret = '';
  int _pairAttempts = 0;
  int _writes = 0;

  /// 本机的同步密钥指纹。配对成功后、每次请求都会拿它和对端带来的指纹比。
  String? fingerprint;

  /// 正在显示的 6 位配对码。
  String get pairingCode => _pairingCode;

  bool get running => _server != null;
  int get boundPort => _server?.port ?? port;

  /// 这轮服务端一共收到了多少个写请求（测试用来断言幂等）。
  int get writeCount => _writes;

  Future<void> start() async {
    if (_server != null) return;
    await directory.create(recursive: true);
    _pairingCode = (100000 + _random.nextInt(900000)).toString();
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    } on SocketException catch (error) {
      throw LanSyncError(tr('局域网端口 {port} 被占用，或系统不允许监听：{error}',
          args: {'port': '$port', 'error': '$error'}));
    }
    // 本机也要当自己共享目录的客户端：对端推进来的数据要拉回本地库。
    _selfSecret = _newSecret();
    _secrets[_selfSecret] = _selfSecret;
    _server!.listen(_handle, onError: (Object error) {});
  }

  String _newSecret() => base64Url
      .encode(List<int>.generate(32, (_) => _random.nextInt(256)))
      .replaceAll('=', '');

  /// 本机作为客户端访问自己的共享目录时用的 peer。
  LanPeer get selfPeer => LanPeer(
        deviceId: deviceId,
        name: deviceName,
        host: InternetAddress.loopbackIPv4.address,
        port: boundPort,
        secret: _selfSecret,
        keyFingerprint: fingerprint ?? '',
      );

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  /// 把本机的 vault.bin 放进共享目录。
  ///
  /// 局域网对端要先打开这份文件才能拿到同步密钥；它本身是用 12 词恢复码
  /// 包起来的密文，放在共享目录里不泄露主密钥。
  Future<void> writeVault(Uint8List bytes) async {
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, 'vault.bin'));
    final temp = File('${file.path}.tmp-${_random.nextInt(1 << 32)}');
    await temp.writeAsBytes(bytes, flush: true);
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }

  /// 测试/配对用：直接登记一个客户端的共享密钥。
  void allowClient(String secret) {
    if (secret.isEmpty) return;
    _secrets[secret] = secret;
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (path == _pairPath) return await _handlePair(request);
      if (path == _infoPath) return await _handleInfo(request);
      if (!_authorized(request)) {
        return await _plain(request, HttpStatus.unauthorized, 'unauthorized');
      }
      switch (request.method) {
        case 'PROPFIND':
          return await _handlePropfind(request);
        case 'GET':
          return await _handleGet(request);
        case 'PUT':
          return await _handlePut(request);
        case 'MKCOL':
          return await _handleMkcol(request);
        case 'DELETE':
          return await _handleDelete(request);
        case 'OPTIONS':
          request.response.headers.set('allow',
              'OPTIONS, PROPFIND, GET, PUT, MKCOL, DELETE');
          return await _plain(request, HttpStatus.ok, '');
        default:
          return await _plain(request, HttpStatus.methodNotAllowed, 'method');
      }
    } on Object catch (error) {
      try {
        _plain(request, HttpStatus.internalServerError, '$error');
      } on Object {
        // 客户端提前断开时响应写不回去，忽略。
      }
    }
  }

  bool _authorized(HttpRequest request) {
    if (fingerprint == null || fingerprint!.isEmpty) return false;
    final auth = request.headers.value('authorization') ?? '';
    if (!auth.startsWith('Basic ')) return false;
    String decoded;
    try {
      decoded = utf8.decode(base64Decode(auth.substring(6)));
    } on Object {
      return false;
    }
    final split = decoded.indexOf(':');
    if (split < 0) return false;
    final password = decoded.substring(split + 1);
    if (!_secrets.containsKey(password)) return false;
    final key = request.headers.value('x-remindsync-key') ?? '';
    return key == fingerprint;
  }

  Future<void> _handleInfo(HttpRequest request) async {
    if (!_authorized(request)) {
      return _plain(request, HttpStatus.unauthorized, 'unauthorized');
    }
    await _json(request, HttpStatus.ok, {
      'deviceId': deviceId,
      'name': deviceName,
      'fingerprint': fingerprint,
      'protocol': 1,
    });
  }

  Future<void> _handlePair(HttpRequest request) async {
    if (request.method != 'POST') {
      return _plain(request, HttpStatus.methodNotAllowed, 'method');
    }
    if (_pairingCode.isEmpty) {
      return _plain(request, HttpStatus.forbidden, 'pairing is closed');
    }
    if (fingerprint == null || fingerprint!.isEmpty) {
      return _json(request, HttpStatus.conflict, {'error': 'host-not-ready'});
    }
    if (_pairAttempts >= 30) {
      return _plain(request, HttpStatus.forbidden, 'too many attempts');
    }
    _pairAttempts += 1;
    final body = await utf8.decoder.bind(request).join();
    Map<String, Object?> json;
    try {
      json = Map<String, Object?>.from(jsonDecode(body) as Map);
    } on Object {
      return _plain(request, HttpStatus.badRequest, 'bad body');
    }
    final code = (json['code'] as String? ?? '').trim();
    if (code != _pairingCode) {
      return _plain(request, HttpStatus.forbidden, 'wrong code');
    }
    final secret = _newSecret();
    _secrets[secret] = secret;
    await _json(request, HttpStatus.ok, {
      'secret': secret,
      'deviceId': deviceId,
      'name': deviceName,
      'fingerprint': fingerprint,
      'protocol': 1,
    });
  }

  Future<void> _handlePropfind(HttpRequest request) async {
    final target = _resolve(request.uri);
    if (target == null) return _plain(request, HttpStatus.forbidden, 'bad path');
    final type = await FileSystemEntity.type(target);
    if (type == FileSystemEntityType.notFound) {
      return _plain(request, HttpStatus.notFound, 'missing');
    }
    final depth = request.headers.value('depth') ?? '1';
    final xml = StringBuffer(
        '<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">');
    final hrefPath = _hrefFor(request.uri);
    if (type == FileSystemEntityType.directory) {
      _appendCollection(xml, hrefPath);
      if (depth != '0') {
        await for (final entry in Directory(target).list(followLinks: false)) {
          final name = p.basename(entry.path);
          final last = await entry.stat();
          if (entry is Directory) {
            _appendCollection(xml, '$hrefPath$name/');
          } else {
            _appendFile(xml, '$hrefPath$name', last.size, last.modified);
          }
        }
      }
    } else {
      final stat = await File(target).stat();
      _appendFile(xml, hrefPath, stat.size, stat.modified);
    }
    xml.write('</d:multistatus>');
    request.response.statusCode = 207;
    request.response.headers.contentType =
        ContentType('application', 'xml', charset: 'utf-8');
    request.response.write(xml.toString());
    await request.response.close();
  }

  Future<void> _handleGet(HttpRequest request) async {
    final target = _resolve(request.uri);
    if (target == null) return _plain(request, HttpStatus.forbidden, 'bad path');
    final type = await FileSystemEntity.type(target);
    if (type != FileSystemEntityType.file) {
      return _plain(request, HttpStatus.notFound, 'missing');
    }
    final bytes = await File(target).readAsBytes();
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType =
        ContentType('application', 'octet-stream');
    request.response.headers.set('etag', await _etag(bytes));
    request.response.headers.contentLength = bytes.length;
    request.response.add(bytes);
    await request.response.close();
  }

  Future<void> _handlePut(HttpRequest request) async {
    final target = _resolve(request.uri);
    if (target == null) return _plain(request, HttpStatus.forbidden, 'bad path');
    final file = File(target);
    final exists = await file.exists();
    final currentEtag = exists ? await _etag(await file.readAsBytes()) : null;
    final ifNone = request.headers.value('if-none-match');
    final ifMatch = request.headers.value('if-match');
    if (ifNone != null && exists) {
      if (ifNone.trim() == '*' || ifNone.contains(currentEtag ?? '')) {
        return _plain(request, HttpStatus.preconditionFailed, 'exists');
      }
    }
    if (ifMatch != null && ifMatch.trim() != '*') {
      if (!exists || !ifMatch.contains(currentEtag ?? '')) {
        return _plain(request, HttpStatus.preconditionFailed, 'etag');
      }
    }
    final bytes = await _readBody(request);
    if (bytes == null) {
      return _plain(request, HttpStatus.requestEntityTooLarge, 'too large');
    }
    await Directory(p.dirname(target)).create(recursive: true);
    // 原子写：临时文件 + rename，读的一方永远看不到半个文件。
    final temp = File('$target.tmp-${_random.nextInt(1 << 32)}');
    await temp.writeAsBytes(bytes, flush: true);
    try {
      // POSIX 上 rename 直接原子替换；Windows 不允许覆盖已存在的文件，
      // 退化成「先删后改名」（只在这一个文件上，且有进程内串行写）。
      await temp.rename(target);
    } on FileSystemException {
      if (await file.exists()) await file.delete();
      await temp.rename(target);
    }
    _writes += 1;
    request.response.statusCode = exists ? HttpStatus.noContent : HttpStatus.created;
    request.response.headers.set('etag', await _etag(bytes));
    await request.response.close();
  }

  Future<void> _handleMkcol(HttpRequest request) async {
    final target = _resolve(request.uri);
    if (target == null) return _plain(request, HttpStatus.forbidden, 'bad path');
    final type = await FileSystemEntity.type(target);
    if (type == FileSystemEntityType.directory) {
      return _plain(request, HttpStatus.methodNotAllowed, 'exists');
    }
    if (type != FileSystemEntityType.notFound) {
      return _plain(request, HttpStatus.conflict, 'not a folder');
    }
    await Directory(target).create(recursive: true);
    return _plain(request, HttpStatus.created, '');
  }

  Future<void> _handleDelete(HttpRequest request) async {
    final target = _resolve(request.uri);
    if (target == null) return _plain(request, HttpStatus.forbidden, 'bad path');
    final type = await FileSystemEntity.type(target);
    if (type == FileSystemEntityType.notFound) {
      return _plain(request, HttpStatus.notFound, 'missing');
    }
    if (type == FileSystemEntityType.directory) {
      await Directory(target).delete(recursive: true);
    } else {
      await File(target).delete();
    }
    _writes += 1;
    return _plain(request, HttpStatus.noContent, '');
  }

  /// 把 URL 路径安全地映射到共享目录里。
  ///
  /// 解码后的每一段都单独检查：`..`、`.`、反斜杠和斜杠都不允许；拼好之后
  /// 还必须用 `path.isWithin` 再确认一次。只靠 `normalize` 是不够的——
  /// 大小写、盘符和符号链接都可能在 Windows 上绕过字符串判断。
  String? _resolve(Uri uri) =>
      resolveWithin(directory.absolute.path, uri.pathSegments);

  /// 纯函数版本，给测试直接喂 `..` 这类路径。
  static String? resolveWithin(String rootPath, Iterable<String> pathSegments) {
    final root = p.normalize(p.absolute(rootPath));
    final segments = <String>[];
    for (final raw in pathSegments) {
      if (raw.isEmpty) continue;
      if (raw == '.' || raw == '..') return null;
      if (raw.contains('/') || raw.contains('\\')) return null;
      segments.add(raw);
    }
    final target = p.normalize(p.joinAll([root, ...segments]));
    if (target == root) return root;
    if (!p.isWithin(root, target)) return null;
    return target;
  }

  String _hrefFor(Uri uri) {
    final buffer = StringBuffer('/');
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    for (var i = 0; i < segments.length; i++) {
      buffer.write(Uri.encodeComponent(segments[i]));
      if (i != segments.length - 1) buffer.write('/');
    }
    final text = buffer.toString();
    return text.endsWith('/') ? text : '$text/';
  }

  void _appendCollection(StringBuffer xml, String href) {
    xml.write('<d:response><d:href>$href</d:href>'
        '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype>'
        '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>');
  }

  void _appendFile(StringBuffer xml, String href, int size, DateTime modified) {
    final stamp = HttpDate.format(modified.toUtc());
    xml.write('<d:response><d:href>$href</d:href>'
        '<d:propstat><d:prop><d:resourcetype/>'
        '<d:getcontentlength>$size</d:getcontentlength>'
        '<d:getlastmodified>$stamp</d:getlastmodified>'
        '<d:getetag>"$size-$stamp"</d:getetag>'
        '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>');
  }

  Future<Uint8List?> _readBody(HttpRequest request) async {
    const limit = 64 * 1024 * 1024;
    final builder = BytesBuilder(copy: false);
    await for (final chunk in request) {
      builder.add(chunk);
      if (builder.length > limit) {
        request.response.statusCode = HttpStatus.requestEntityTooLarge;
        await request.response.close();
        return null;
      }
    }
    return builder.takeBytes();
  }

  Future<String> _etag(List<int> bytes) async {
    final hash = await Sha256().hash(bytes);
    return '"${base64Url.encode(hash.bytes)}"';
  }

  Future<void> _plain(HttpRequest request, int status, String message) async {
    request.response.statusCode = status;
    request.response.headers.contentType =
        ContentType('text', 'plain', charset: 'utf-8');
    request.response.write(message);
    await request.response.close();
  }

  Future<void> _json(
      HttpRequest request, int status, Map<String, Object?> body) async {
    request.response.statusCode = status;
    request.response.headers.contentType =
        ContentType('application', 'json', charset: 'utf-8');
    request.response.write(jsonEncode(body));
    await request.response.close();
  }
}

class LanSyncError implements Exception {
  const LanSyncError(this.message);
  final String message;

  @override
  String toString() => message;
}

/// UDP 广播发现：每 10 秒喊一次「我是谁、在哪个端口」，30 秒没声音就从
/// 列表里消失。
///
/// 发现只是锦上添花：手动填 IP 的配对永远可用，广播被系统或路由器挡住时
/// 也不影响手动配好的设备。
class LanDiscovery {
  static const int protocol = 1;
  static const Duration beaconEvery = Duration(seconds: 10);
  static const Duration staleAfter = Duration(seconds: 30);

  RawDatagramSocket? _socket;
  Timer? _beacon;
  final Map<String, LanPeer> _peers = <String, LanPeer>{};

  Iterable<LanPeer> get peers => _peers.values;

  LanPeer? peer(String deviceId) => _peers[deviceId];

  Future<void> start({
    required String deviceId,
    required String name,
    required int port,
  }) async {
    await stop();
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
      );
      socket.broadcastEnabled = true;
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket.receive();
        if (datagram == null) return;
        final peer = _parse(utf8.decode(datagram.data, allowMalformed: true));
        if (peer == null || peer.deviceId == deviceId) return;
        _peers[peer.deviceId] = peer.copyWith(
          lastSeen: DateTime.now(),
          host: datagram.address.address,
        );
      });
      _socket = socket;
      final payload = jsonEncode({
        'proto': protocol,
        'deviceId': deviceId,
        'name': name,
        'port': port,
      });
      void beacon() {
        try {
          _socket?.send(
              utf8.encode(payload), InternetAddress('255.255.255.255'), port);
        } on Object {
          // 广播失败无所谓，手动 IP 仍然可用。
        }
      }

      _beacon = Timer.periodic(beaconEvery, (_) => beacon());
      beacon();
    } on Object {
      // 没有网络、端口被占用、系统禁止广播：静默降级，不影响手动配对。
      _socket = null;
    }
  }

  Future<void> stop() async {
    _beacon?.cancel();
    _beacon = null;
    _socket?.close();
    _socket = null;
    _peers.clear();
  }

  /// 把一条广播解析成 peer；协议号不对或字段缺失就丢弃。
  static LanPeer? _parse(String text) {
    try {
      final json = jsonDecode(text);
      if (json is! Map) return null;
      if ((json['proto'] as num?)?.toInt() != protocol) return null;
      final deviceId = json['deviceId'] as String? ?? '';
      final name = json['name'] as String? ?? '';
      final port = (json['port'] as num?)?.toInt() ?? 0;
      if (deviceId.isEmpty || port <= 0 || port > 65535) return null;
      return LanPeer(
        deviceId: deviceId,
        name: name,
        host: '',
        port: port,
        secret: '',
        keyFingerprint: '',
      );
    } on Object {
      return null;
    }
  }

  /// 测试用：喂一条广播，返回是否接纳。
  bool acceptBroadcast(String text, {String selfDeviceId = ''}) {
    final peer = _parse(text);
    if (peer == null || peer.deviceId == selfDeviceId) return false;
    _peers[peer.deviceId] = peer.copyWith(lastSeen: DateTime.now());
    return true;
  }

  /// 丢掉 30 秒没有声音的设备（以及手动登记的过期项）。
  void purge({DateTime? now}) {
    final clock = now ?? DateTime.now();
    _peers.removeWhere((_, peer) {
      final seen = peer.lastSeen;
      return seen != null && clock.difference(seen) > staleAfter;
    });
  }
}

/// 本机作为局域网服务端时，共享目录放在数据库旁边。
Future<Directory> lanShareDirectory() async {
  final base = await getDatabasesPath();
  return Directory(p.join(base, 'lan-share'));
}

/// 配对和连通性检查。
///
/// 配对码只在对方屏幕上显示一次，用来换一个长期共享密钥；同时双方交换
/// 同步密钥指纹，以后每个请求都带着它，对端再核一次——冒充成同一台设备
/// 但拿不出同一把钥匙的会被 401 挡下。
class LanPairing {
  /// 把用户输入的地址（`192.168.1.5`、`192.168.1.5:48620`、
  /// `http://192.168.1.5:48620`）规整成 host + port。
  static ({String host, int port})? parseAddress(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    return (host: uri.host, port: uri.hasPort ? uri.port : LanSyncServer.defaultPort);
  }

  /// 用 6 位配对码换回一个长期共享密钥。
  ///
  /// 返回 `(peer: null, error: ...)` 时，[error] 是能直接给用户看的一句话。
  static Future<({LanPeer? peer, String? error})> pair({
    required String address,
    required String code,
    required String localDeviceId,
    required String localName,
    required String localFingerprint,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final parsed = parseAddress(address);
    if (parsed == null) {
      return (peer: null, error: tr('地址格式不对，填对方屏幕上显示的 IP（可带端口）'));
    }
    if (localFingerprint.isEmpty) {
      return (peer: null, error: tr('先让本机成功同步一次，拿到同步密钥后再配对'));
    }
    final base = 'http://${parsed.host}:${parsed.port}';
    try {
      final response = await http
          .post(
            Uri.parse('$base/.remindsync/pair'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'code': code.trim(),
              'deviceId': localDeviceId,
              'name': localName,
            }),
          )
          .timeout(timeout);
      if (response.statusCode == 403) {
        return (peer: null, error: tr('配对码不对，或者对方已经关闭了配对'));
      }
      if (response.statusCode == 409) {
        return (peer: null, error: tr('对方还没准备好同步密钥：先在对方设备上成功同步一次'));
      }
      if (response.statusCode != 200) {
        return (
          peer: null,
          error: tr('对方没有答应配对（HTTP {status}）',
              args: {'status': '${response.statusCode}'}),
        );
      }
      final json = jsonDecode(response.body);
      if (json is! Map) {
        return (peer: null, error: tr('对方返回的内容看不懂'));
      }
      final remoteFingerprint = json['fingerprint'] as String? ?? '';
      if (remoteFingerprint.isEmpty ||
          remoteFingerprint != localFingerprint) {
        return (peer: null, error: tr('对方的同步密钥和你不一致，换设备前先对一下 12 个词'));
      }
      final secret = json['secret'] as String? ?? '';
      if (secret.isEmpty) {
        return (peer: null, error: tr('对方没有发共享密钥'));
      }
      return (
        peer: LanPeer(
          deviceId: json['deviceId'] as String? ?? '',
          name: json['name'] as String? ?? tr('局域网设备'),
          host: parsed.host,
          port: parsed.port,
          secret: secret,
          keyFingerprint: remoteFingerprint,
        ),
        error: null,
      );
    } on Object catch (error) {
      return (peer: null, error: tr('连不上对方：{error}', args: {'error': '$error'}));
    }
  }

  /// 同步前先敲一下门：能连上、认证通过、指纹一致才走局域网。
  ///
  /// 返回 null 表示可以用；否则是回退到网盘时要写进「最近问题」的原因。
  static Future<String?> check(LanPeer peer,
      {Duration timeout = const Duration(seconds: 4)}) async {
    try {
      final token =
          base64Encode(utf8.encode('remindsync:${peer.secret}'));
      final response = await http.get(
        Uri.parse('${peer.baseUrl}/.remindsync/info'),
        headers: {
          'authorization': 'Basic $token',
          'x-remindsync-key': peer.keyFingerprint,
        },
      ).timeout(timeout);
      if (response.statusCode == 401) return tr('对方拒绝了这把钥匙（同步密钥可能已更换）');
      if (response.statusCode != 200) {
        return tr('局域网设备没有响应（HTTP {status}）',
            args: {'status': '${response.statusCode}'});
      }
      final json = jsonDecode(response.body);
      if (json is! Map ||
          (json['fingerprint'] as String? ?? '') != peer.keyFingerprint) {
        return tr('对方的同步密钥和你不一致');
      }
      return null;
    } on Object catch (error) {
      return tr('局域网连不上：{error}', args: {'error': '$error'});
    }
  }
}

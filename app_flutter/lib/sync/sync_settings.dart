import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../l10n/app_locale.dart';

/// The WebDAV endpoint plus the passphrase that produces this device's keys.
///
/// [root] is the folder *inside* the WebDAV URL. The desktop client treats the URL it
/// is given as the sync root, so leaving this empty points the phone at exactly the
/// same folder — which is the whole point of having compatible key derivation.
class SyncSettings {
  const SyncSettings({
    this.url = '',
    this.username = '',
    this.password = '',
    this.root = '',
    this.credential = '',
    this.deviceId = '',
    this.deviceName = '',
  });

  final String url;
  final String username;
  final String password;
  final String root;

  /// 这台设备的名字。同步时写进文档，用来分辨是哪台设备改的。
  ///
  /// 只是给人看的标签，不参与任何加密或合并规则；改了也不影响别的设备。
  final String deviceName;

  /// The 12-word recovery code the desktop client shows when the vault is created.
  ///
  /// This is the only credential that produces the vault's master key — the phone
  /// must accept the *same* code the desktop printed, otherwise it derives a different
  /// key and can never read the desktop's files. It never leaves the device.
  final String credential;

  /// This install's CRDT device id.
  ///
  /// It has to be unique per device: the merge rules break ties on it, so two phones
  /// sharing an id would silently overwrite each other's edits.
  final String deviceId;

  /// A fresh id. Deliberately not derived from anything stable — a reinstall is
  /// allowed to look like a new device.
  static String newDeviceId() {
    final random = Random.secure();
    final suffix = List.generate(6, (_) => random.nextInt(256))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return 'flutter-$suffix';
  }

  bool get isComplete =>
      url.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;

  bool get canSync => isComplete && credential.trim().isNotEmpty;

  SyncSettings copyWith({
    String? url,
    String? username,
    String? password,
    String? root,
    String? credential,
    String? deviceId,
    String? deviceName,
  }) =>
      SyncSettings(
        url: url ?? this.url,
        username: username ?? this.username,
        password: password ?? this.password,
        root: root ?? this.root,
        credential: credential ?? this.credential,
        deviceId: deviceId ?? this.deviceId,
        deviceName: deviceName ?? this.deviceName,
      );

  Map<String, Object?> toJson() => {
        'url': url,
        'username': username,
        'password': password,
        'root': root,
        'credential': credential,
        'deviceId': deviceId,
        'deviceName': deviceName,
      };

  factory SyncSettings.fromJson(Map<String, Object?> json) => SyncSettings(
        url: json['url'] as String? ?? '',
        username: json['username'] as String? ?? '',
        password: json['password'] as String? ?? '',
        root: json['root'] as String? ?? '',
        credential: json['credential'] as String? ?? '',
        deviceId: json['deviceId'] as String? ?? '',
        deviceName: json['deviceName'] as String? ?? '',
      );
}

/// Persists [SyncSettings] next to the task database.
///
/// ## What this costs
///
/// The WebDAV **app password** is stored in clear text in the app's private directory.
/// On Android that directory is sandboxed to this app, which is the same protection the
/// task database has — but it is not a keystore, and a rooted device can read it.
///
/// The **recovery code** is stored next to it, in that same sandboxed directory. It has
/// to be there: the app loads the drive by itself when it opens, and without the code
/// it cannot derive the vault's key — so a version that asked for it on every launch
/// would never be able to sync on its own. The vault holds the very tasks the database
/// already keeps in plain text, so the code sits next to the data it opens rather than
/// away from it. It never leaves the device and never goes into a synced file.
class SyncSettingsStore {
  SyncSettingsStore._(this._file);

  final File _file;

  static Future<SyncSettingsStore> open() async {
    final directory = await getDatabasesPath();
    return SyncSettingsStore._(File(p.join(directory, 'sync-settings.json')));
  }

  Future<SyncSettings> load() async {
    try {
      final file = _file;
      if (!await file.exists()) return const SyncSettings();
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return const SyncSettings();
      return SyncSettings.fromJson(Map<String, Object?>.from(decoded));
    } on Object {
      // A corrupt settings file must not take the whole app down: the tasks are in
      // the database, and sync can be reconfigured.
      return const SyncSettings();
    }
  }

  Future<void> save(SyncSettings settings) async {
    try {
      await _file.writeAsString(jsonEncode(settings.toJson()),
          mode: FileMode.writeOnly);
    } on Object catch (error) {
      throw SyncSettingsError(
          tr('无法保存同步设置：{error}', args: {'error': '$error'}));
    }
  }
}

class SyncSettingsError implements Exception {
  const SyncSettingsError(this.message);

  final String message;

  @override
  String toString() => message;
}

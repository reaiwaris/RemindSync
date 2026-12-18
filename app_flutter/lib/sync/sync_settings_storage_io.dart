import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'sync_settings_storage_base.dart';

/// 非 Web：沿用原来的位置——数据库旁边的一份 JSON 文件。
Future<SyncSettingsStorage> openSyncSettingsStorage() async {
  final directory = await getDatabasesPath();
  return _FileSyncSettingsStorage(File(p.join(directory, 'sync-settings.json')));
}

class _FileSyncSettingsStorage implements SyncSettingsStorage {
  _FileSyncSettingsStorage(this._file);

  final File _file;

  @override
  Future<String?> read() async {
    if (!await _file.exists()) return null;
    return _file.readAsString();
  }

  @override
  Future<void> write(String content) async {
    await _file.writeAsString(content, mode: FileMode.writeOnly);
  }
}

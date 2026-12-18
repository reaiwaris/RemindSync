import 'package:shared_preferences/shared_preferences.dart';

import 'sync_settings_storage_base.dart';

/// Web：没有应用私有目录，同步设置存进浏览器本地的 `shared_preferences`
/// （localStorage / IndexedDB），和任务数据库一样只留在这台设备的这个浏览器里。
const String _syncSettingsKey = 'sync_settings_json';

Future<SyncSettingsStorage> openSyncSettingsStorage() async =>
    _WebSyncSettingsStorage();

class _WebSyncSettingsStorage implements SyncSettingsStorage {
  @override
  Future<String?> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_syncSettingsKey);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String content) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_syncSettingsKey, content);
  }
}

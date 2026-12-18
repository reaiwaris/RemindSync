import 'sync_settings_storage_base.dart';
import 'sync_settings_storage_io.dart'
    if (dart.library.js_interop) 'sync_settings_storage_web.dart' as impl;

export 'sync_settings_storage_base.dart';

/// 按当前平台打开同步设置的本地存储。
Future<SyncSettingsStorage> openSyncSettingsStorage() =>
    impl.openSyncSettingsStorage();

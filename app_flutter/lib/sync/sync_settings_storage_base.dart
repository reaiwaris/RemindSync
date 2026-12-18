/// 同步设置的存储接口。
///
/// 手机 / 桌面写在应用私有目录的 `sync-settings.json`（[SyncSettingsStorage] 的
/// IO 实现）；Web 上没有文件系统，改存 `shared_preferences`（浏览器本地存储）。
/// 两边都只留在本地，不会上传到任何服务器。
library;

abstract class SyncSettingsStorage {
  /// 读出 JSON 文本；还没有存过时返回 null。
  Future<String?> read();

  /// 覆盖写入 JSON 文本。
  Future<void> write(String content);
}

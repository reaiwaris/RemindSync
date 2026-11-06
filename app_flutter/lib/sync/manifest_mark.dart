/// 网盘上 `manifest.bin` 的一份指纹。
///
/// 「轻量检查」要回答的问题只有一个：**别的设备动过索引没有**。
///
/// manifest 里写着 `version` 和 `updatedAt`，每写一次这两样都会往前跳；可这两
/// 个字段是封在加密信封里的，读它们就得先解锁（等于再读一次 `vault.bin`），
/// 而轻量检查的全部意义就是「只发一个 manifest 请求」。所以这里比的是**文件
/// 内容**：manifest 只要被任何一个设备重写，version / updatedAt 就变了，内容
/// 也就不一样；反过来内容一模一样，就说明没人动过。比内容比字段更严格，
/// 而且不需要钥匙。
class ManifestMark {
  const ManifestMark(this.digest);

  /// manifest 文件内容的摘要（Base64 的 SHA-256）。
  final String digest;

  @override
  bool operator ==(Object other) =>
      other is ManifestMark && other.digest == digest;

  @override
  int get hashCode => digest.hashCode;

  @override
  String toString() => 'ManifestMark($digest)';
}

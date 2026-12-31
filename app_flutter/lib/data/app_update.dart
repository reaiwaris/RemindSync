import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'app_version.dart';

/// Release 里可以下载的安装包后缀。
const String apkAssetSuffix = '.apk';

/// 更新源。
///
/// 主站是 GitHub；国内网络无法访问 GitHub 时，自动回退到同仓库的 Gitee
/// 镜像。两边发布的是同一套 tag / 同名 APK，用户不需要手动切换。
enum UpdateSource { github, gitee }

/// 默认优先顺序：GitHub 主站 → Gitee 国内镜像。
const List<UpdateSource> defaultUpdateSources = [
  UpdateSource.github,
  UpdateSource.gitee,
];

/// GitHub 主站上的 release 列表 / 最新 release 接口。
const String githubLatestReleaseApi =
    'https://api.github.com/repos/reaiwaris/RemindSync/releases/latest';
const String githubReleasesListApi =
    'https://api.github.com/repos/reaiwaris/RemindSync/releases?per_page=30&page=1';
const String githubReleasePageFallback =
    'https://github.com/reaiwaris/RemindSync/releases';

/// Gitee 国内镜像的 release 最新接口。
const String latestReleaseApi =
    'https://gitee.com/api/v5/repos/warisablimit/RemindSync/releases/latest';

/// 版本列表（新→旧）。安卓端的更新检查优先用它。
///
/// `/releases/latest` 在 Gitee 上是「**创建时间**最晚的那个 release」，而不是
/// 「版本号最大的那个」。这个仓库同时发安卓（1.86.x）和桌面（1.3.x）两条线，
/// 只要桌面版是最后创建的，latest 就指向 `v1.3.89`，手机拿它和 1.86.58 一比，
/// 结论永远是「已是最新」——用户就这样收不到安卓更新。
///
/// 所以改成拉一页列表，只认**带 APK 附件**的那些，再取版本号最大的一条。桌面
/// 端的 release 没有 APK，天然被排除，两条线的先后顺序也不再影响结果。
const String releasesListApi =
    'https://gitee.com/api/v5/repos/warisablimit/RemindSync/releases?per_page=30&page=1';

/// 用户点「检查更新」后最多等 12 秒：超时就当失败，界面给一句人话提示。
///
/// 12 而不是 8：国内移动网络第一次 TLS 握手偶尔要好几秒，8 秒会把「其实
/// 能通」的请求判成超时，用户看到的就是一句莫名的「检查失败」。
const Duration updateCheckTimeout = Duration(seconds: 12);

/// 接口没给 `html_url` 时的兜底下载页（Gitee 的 release 列表）。
const String releasePageFallback =
    'https://gitee.com/warisablimit/RemindSync/releases';

/// GitHub 主站的超时比镜像短：连不上 GitHub 时尽快切到 Gitee，
/// 不让国内用户陪着等满 12 秒。能访问 GitHub 的用户仍然先走 GitHub。
const Duration githubUpdateTimeout = Duration(seconds: 5);

/// Gitee release 接口里我们用到的两个字段。
@immutable
class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.version,
    required this.htmlUrl,
    this.apkUrl,
  });

  /// 原始 tag，例如 `v1.85.15`。
  final String tagName;

  /// 去掉 `v` 前缀（以及 `+构建号`）后的版本，例如 `1.85.15`。
  final String version;

  /// 这个 release 的网页地址，供「打开下载页」使用。
  final String htmlUrl;

  /// release 附件里 `.apk` 的直链；没有 APK 资产时为 null。
  ///
  /// 有它才能应用内下载；为 null 时界面只剩「打开下载页」这条老路。
  final String? apkUrl;
}

/// 手动检查更新的结果。
enum UpdateStatus { upToDate, updateAvailable, failed }

/// 检查更新为什么失败。
///
/// 以前所有失败都收成一句「检查失败，请稍后重试」——用户看不出是**自己没网**、
/// 还是**服务器那边出问题**，只能反复点。四种原因分开，界面就能说清卡在哪一步：
///
///   * [offline]     —— 根本没连上（DNS 解析不了、无网、TLS 握手失败）；
///   * [timeout]     —— 连上了，但服务器太久没回话；
///   * [badStatus]   —— 服务器回了，状态码不是 200（404 / 403 / 5xx）；
///   * [badResponse] —— 回了 200，但内容不是预期的 JSON（接口变了、被劫持）。
enum UpdateFailure {
  /// 连不上服务器。
  offline,

  /// 服务器没在限定时间内回话。
  timeout,

  /// 服务器返回了非 200 的状态码。
  badStatus,

  /// 返回的内容解析不出 release 信息。
  badResponse,
}

@immutable
class UpdateCheckResult {
  const UpdateCheckResult._({
    required this.status,
    required this.currentVersion,
    this.latestVersion,
    this.downloadUrl,
    this.apkUrl,
    this.failure,
    this.statusCode,
  });

  const UpdateCheckResult.upToDate({
    required String currentVersion,
    String? latestVersion,
  }) : this._(
          status: UpdateStatus.upToDate,
          currentVersion: currentVersion,
          latestVersion: latestVersion,
        );

  const UpdateCheckResult.updateAvailable({
    required String currentVersion,
    required String latestVersion,
    required String downloadUrl,
    String? apkUrl,
  }) : this._(
          status: UpdateStatus.updateAvailable,
          currentVersion: currentVersion,
          latestVersion: latestVersion,
          downloadUrl: downloadUrl,
          apkUrl: apkUrl,
        );

  const UpdateCheckResult.failed({
    required String currentVersion,
    UpdateFailure failure = UpdateFailure.offline,
    int? statusCode,
  }) : this._(
          status: UpdateStatus.failed,
          currentVersion: currentVersion,
          failure: failure,
          statusCode: statusCode,
        );

  final UpdateStatus status;

  /// 本机版本（已去掉 `+构建号`）。
  final String currentVersion;

  /// 远端最新版本；失败时为 null。
  final String? latestVersion;

  /// 「打开下载页」要打开的地址；只有 [UpdateStatus.updateAvailable] 时非空。
  final String? downloadUrl;

  /// 应用内下载用的 APK 直链；release 里没有 APK 资产时为 null。
  final String? apkUrl;

  /// 失败原因；成功时为 null。
  final UpdateFailure? failure;

  /// 服务器返回的状态码（只有 [UpdateFailure.badStatus] 时有值）。
  final int? statusCode;
}

/// 把 `v1.85.15`、`1.85.15+1864`、` 1.85.15 ` 统一成 `1.85.15`。
String normalizeVersion(String raw) {
  var text = raw.trim();
  if (text.startsWith('v') || text.startsWith('V')) {
    text = text.substring(1).trim();
  }
  final plus = text.indexOf('+');
  if (plus >= 0) text = text.substring(0, plus);
  return text.trim();
}

/// 按**数字**逐段比较两个版本号：`1.85.9 < 1.85.14`，不是字符串比较。
///
/// 返回 -1 / 0 / 1；缺的段按 0 补（`1.85` 等于 `1.85.0`）。
int compareVersions(String a, String b) {
  final left = normalizeVersion(a).split('.');
  final right = normalizeVersion(b).split('.');
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? _numberPrefix(left[i]) : 0;
    final r = i < right.length ? _numberPrefix(right[i]) : 0;
    if (l != r) return l < r ? -1 : 1;
  }
  return 0;
}

/// [candidate] 是否比 [current] 新。
bool isNewerVersion(String candidate, String current) =>
    compareVersions(candidate, current) > 0;

/// 取一段版本号开头的数字；`15-beta` 记作 15，非数字记 0。
int _numberPrefix(String raw) {
  final match = RegExp(r'^\d+').firstMatch(raw.trim());
  if (match == null) return 0;
  return int.tryParse(match.group(0)!) ?? 0;
}

/// 解析 Gitee 的 release JSON。
///
/// 只返回界面真正需要的字段；字段缺失或格式不对时返回 null，由调用方当作
/// 「检查失败」，绝不把异常抛到界面上。
ReleaseInfo? parseLatestRelease(String body, {String fallbackPage = releasePageFallback}) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return null;
    final tag = decoded['tag_name'];
    if (tag is! String || tag.trim().isEmpty) return null;
    final version = normalizeVersion(tag);
    if (version.isEmpty) return null;

    final rawUrl = decoded['html_url'];
    final htmlUrl = rawUrl is String ? rawUrl.trim() : '';
    return ReleaseInfo(
      tagName: tag,
      version: version,
      htmlUrl: _isHttpUrl(htmlUrl) ? htmlUrl : fallbackPage,
      apkUrl: pickApkAssetUrl(decoded['assets']),
    );
  } on Object {
    return null;
  }
}

/// 从一页 release 列表里挑出「安卓端最新的那个版本」。
///
/// 规则两条，缺一不可：
///   1. 必须**带 APK 附件**——没有 APK 的是桌面版，装不到手机上；
///   2. 取 [ReleaseInfo.version] 最大的那一条（不是列表第一项，Gitee 按创建
///      时间倒序，和版本号大小无关）。
///
/// 一个可用的都没有时返回 null，调用方回退到 `/releases/latest`。
ReleaseInfo? parseBestAndroidRelease(String body, {String fallbackPage = releasePageFallback}) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! List) return null;
    ReleaseInfo? best;
    for (final item in decoded) {
      if (item is! Map) continue;
      final apk = pickApkAssetUrl(item['assets']);
      if (apk == null) continue; // 桌面版：手机上装不了
      final tag = item['tag_name'];
      if (tag is! String || tag.trim().isEmpty) continue;
      final version = normalizeVersion(tag);
      if (version.isEmpty) continue;
      final rawUrl = item['html_url'];
      final htmlUrl = rawUrl is String ? rawUrl.trim() : '';
      final info = ReleaseInfo(
        tagName: tag,
        version: version,
        htmlUrl: _isHttpUrl(htmlUrl) ? htmlUrl : fallbackPage,
        apkUrl: apk,
      );
      if (best == null || isNewerVersion(info.version, best.version)) best = info;
    }
    return best;
  } on Object {
    return null;
  }
}

/// 从 Gitee release 的 `assets[]` 里挑出 APK 的下载直链。
///
/// 规则只有一条：`name` 以 `.apk` 结尾（大小写不敏感）就用它的
/// `browser_download_url`。别的资产（zip、txt、sha256…）一律跳过；地址不是
/// http/https 的也跳过——别让接口返回值把用户带进 `intent://` 之类的地址。
///
/// 没有 APK 资产时返回 null，调用方据此回退到「打开下载页」。
String? pickApkAssetUrl(Object? assets) {
  if (assets is! List) return null;
  for (final asset in assets) {
    if (asset is! Map) continue;
    final name = asset['name'];
    if (name is! String || !name.trim().toLowerCase().endsWith(apkAssetSuffix)) {
      continue;
    }
    final rawUrl = asset['browser_download_url'];
    if (rawUrl is! String) continue;
    final url = rawUrl.trim();
    if (_isHttpUrl(url)) return url;
  }
  return null;
}

bool _isHttpUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

/// 请求一个更新源，和本机版本比较。
///
/// 先用「带 APK 的 release 列表」找 Android 最新版，找排序逻辑与 Gitee 相同；
/// 列表接口不可用时才退回 `/releases/latest`。任何失败都返回 failed，不抛异常。
Future<UpdateCheckResult> _checkSource({
  required http.Client client,
  required UpdateSource source,
  required String currentVersion,
  required Map<String, String> headers,
  required Duration timeout,
}) async {
  final listApi = source == UpdateSource.github
      ? githubReleasesListApi
      : releasesListApi;
  final latestApi = source == UpdateSource.github
      ? githubLatestReleaseApi
      : latestReleaseApi;
  final fallbackPage = source == UpdateSource.github
      ? githubReleasePageFallback
      : releasePageFallback;

  try {
    var response = await client.get(Uri.parse(listApi), headers: headers)
        .timeout(timeout);
    ReleaseInfo? release;
    if (response.statusCode == 200) {
      release = parseBestAndroidRelease(
        response.body,
        fallbackPage: fallbackPage,
      );
    }
    if (release == null) {
      response = await client.get(Uri.parse(latestApi), headers: headers)
          .timeout(timeout);
      if (response.statusCode != 200) {
        debugPrint('update check bad status (${source.name}): ${response.statusCode}');
        return UpdateCheckResult.failed(
          currentVersion: currentVersion,
          failure: UpdateFailure.badStatus,
          statusCode: response.statusCode,
        );
      }
      release = parseLatestRelease(response.body, fallbackPage: fallbackPage);
    }
    if (release == null) {
      debugPrint('update check unparsable body (${source.name}, ${response.body.length} chars)');
      return UpdateCheckResult.failed(
        currentVersion: currentVersion,
        failure: UpdateFailure.badResponse,
      );
    }
    if (isNewerVersion(release.version, currentVersion)) {
      return UpdateCheckResult.updateAvailable(
        currentVersion: currentVersion,
        latestVersion: release.version,
        downloadUrl: release.htmlUrl,
        apkUrl: release.apkUrl,
      );
    }
    return UpdateCheckResult.upToDate(
      currentVersion: currentVersion,
      latestVersion: release.version,
    );
  } on TimeoutException catch (error) {
    debugPrint('update check timed out (${source.name}): $error');
    return UpdateCheckResult.failed(
      currentVersion: currentVersion,
      failure: UpdateFailure.timeout,
    );
  } on Object catch (error) {
    debugPrint('update check failed (${source.name}): $error');
    return UpdateCheckResult.failed(
      currentVersion: currentVersion,
      failure: UpdateFailure.offline,
    );
  }
}

/// 检查更新：默认 GitHub 主站优先，失败后自动走 Gitee 国内镜像。
///
/// 每个源内部仍然先用 release 列表挑最大的 Android 版本，再退回 latest；
/// 一个源失败（被墙、超时、接口 500、JSON 坏了）就换下一个源。**只有所有源
/// 都失败时才返回 failed**，错误原因保留最后一个源的具体原因。
///
/// [sources] 只给测试和调试用；正常调用不传，就是 GitHub → Gitee。
Future<UpdateCheckResult> checkForUpdate({
  http.Client? httpClient,
  List<UpdateSource> sources = defaultUpdateSources,
}) async {
  final currentVersion = normalizeVersion(appVersion);
  if (sources.isEmpty) {
    return UpdateCheckResult.failed(currentVersion: currentVersion);
  }
  final client = httpClient ?? http.Client();
  const headers = {
    // 带上 UA：Gitee 前面的 CDN 会拦「一个 UA 都没有」的请求；GitHub
    // API 也要求有 User-Agent。
    'Accept': 'application/json',
    'User-Agent': 'RemindSync/$appVersion (Android)',
  };
  try {
    UpdateCheckResult? lastFailure;
    for (final source in sources) {
      final result = await _checkSource(
        client: client,
        source: source,
        currentVersion: currentVersion,
        headers: headers,
        timeout: source == UpdateSource.github
            ? githubUpdateTimeout
            : updateCheckTimeout,
      );
      if (result.status != UpdateStatus.failed) return result;
      lastFailure = result;
    }
    return lastFailure ??
        UpdateCheckResult.failed(currentVersion: currentVersion);
  } finally {
    if (httpClient == null) client.close();
  }
}

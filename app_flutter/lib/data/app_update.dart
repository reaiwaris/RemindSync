import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'app_version.dart';

/// Gitee release 里可以下载的安装包后缀。
const String apkAssetSuffix = '.apk';

/// Gitee 上这个仓库的最新 release 接口。
const String latestReleaseApi =
    'https://gitee.com/api/v5/repos/warisablimit/RemindSync/releases/latest';

/// 用户点「检查更新」后最多等 12 秒：超时就当失败，界面给一句人话提示。
///
/// 12 而不是 8：国内移动网络第一次 TLS 握手偶尔要好几秒，8 秒会把「其实
/// 能通」的请求判成超时，用户看到的就是一句莫名的「检查失败」。
const Duration updateCheckTimeout = Duration(seconds: 12);

/// 接口没给 `html_url` 时的兜底下载页（Gitee 的 release 列表）。
const String releasePageFallback =
    'https://gitee.com/warisablimit/RemindSync/releases';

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
ReleaseInfo? parseLatestRelease(String body) {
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
      htmlUrl: _isHttpUrl(htmlUrl) ? htmlUrl : releasePageFallback,
      apkUrl: pickApkAssetUrl(decoded['assets']),
    );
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

/// 请求 Gitee 最新 release，和本机版本比较。
///
/// 任何失败（无网、超时、非 200、JSON 不对）都返回 [UpdateStatus.failed]，
/// 不抛异常——按钮点下去界面最坏也只是弹一句「检查失败，请稍后重试」。
///
/// [httpClient] 只给测试注入用；传 null 时自己建一个，并在结束时关掉。
Future<UpdateCheckResult> checkForUpdate({http.Client? httpClient}) async {
  final currentVersion = normalizeVersion(appVersion);
  final client = httpClient ?? http.Client();
  try {
    final response = await client.get(
      Uri.parse(latestReleaseApi),
      // 带上 UA：Gitee 前面的 CDN 会拦「一个 UA 都没有」的请求（浏览器和 curl
      // 都自带一个，所以从电脑上试总是好的，手机上却可能被挡）。
      headers: const {
        'Accept': 'application/json',
        'User-Agent': 'RemindSync/$appVersion (Android)',
      },
      // 国内移动网络第一次 TLS 握手偶尔要好几秒，8 秒会把「其实能通」的请求
      // 判成超时。12 秒仍然是一个用户愿意等的长度。
    ).timeout(updateCheckTimeout);

    if (response.statusCode != 200) {
      debugPrint('update check bad status: ${response.statusCode}');
      return UpdateCheckResult.failed(
        currentVersion: currentVersion,
        failure: UpdateFailure.badStatus,
        statusCode: response.statusCode,
      );
    }
    final release = parseLatestRelease(response.body);
    if (release == null) {
      debugPrint('update check unparsable body (${response.body.length} chars)');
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
    debugPrint('update check timed out: $error');
    return UpdateCheckResult.failed(
      currentVersion: currentVersion,
      failure: UpdateFailure.timeout,
    );
  } on Object catch (error) {
    // SocketException / HandshakeException / FormatException 都在这里收口。
    debugPrint('update check failed: $error');
    return UpdateCheckResult.failed(
      currentVersion: currentVersion,
      failure: UpdateFailure.offline,
    );
  } finally {
    if (httpClient == null) client.close();
  }
}

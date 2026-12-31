import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:remindsync/data/app_update.dart';
import 'package:remindsync/data/app_version.dart';

void main() {
  group('版本号比较是按数字逐段，不是字符串', () {
    test('1.85.9 < 1.85.14（字符串比较会得出相反结论）', () {
      expect(compareVersions('1.85.9', '1.85.14'), -1);
      expect(compareVersions('1.85.14', '1.85.9'), 1);
    });

    test('相同版本返回 0', () {
      expect(compareVersions('1.85.14', '1.85.14'), 0);
      expect(compareVersions('v1.99.0', '1.99.0'), 0);
    });

    test('本地更新时远端不算新', () {
      expect(compareVersions('1.85.14', '1.86.0'), -1);
      expect(isNewerVersion('1.85.9', '1.85.14'), isFalse);
      expect(isNewerVersion('1.85.14', '1.85.14'), isFalse);
      expect(isNewerVersion('1.86.0', '1.85.14'), isTrue);
    });

    test('缺段按 0 补，构建号与 v 前缀不影响比较', () {
      expect(compareVersions('1.85', '1.85.0'), 0);
      expect(compareVersions('1.85.14+1864', '1.85.14'), 0);
      expect(normalizeVersion(' v1.99.0+2000 '), '1.99.0');
    });
  });

  group('解析 Gitee release JSON', () {
    test('拿到 tag_name / html_url，并去掉 v 前缀', () {
      final release = parseLatestRelease(jsonEncode({
        'tag_name': 'v1.99.0',
        'html_url':
            'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0',
      }));
      expect(release, isNotNull);
      expect(release!.tagName, 'v1.99.0');
      expect(release.version, '1.99.0');
      expect(release.htmlUrl,
          'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0');
    });

    test('缺 tag_name / 非 JSON 都返回 null，不抛异常', () {
      expect(
          parseLatestRelease(jsonEncode({'html_url': 'https://gitee.com/x'})),
          isNull);
      expect(parseLatestRelease('not json'), isNull);
      expect(parseLatestRelease('[]'), isNull);
    });

    test('缺 html_url 时回退到 release 列表页', () {
      final release = parseLatestRelease(jsonEncode({'tag_name': '1.99.0'}));
      expect(release, isNotNull);
      expect(release!.htmlUrl, releasePageFallback);
    });
  });

  group('从 assets 里挑 APK 下载地址', () {
    const apkUrl =
        'https://gitee.com/warisablimit/RemindSync/releases/download/v1.99.0/RemindSync-1.99.0.apk';

    test('只认 .apk 资产，跳过 zip / 校验文件', () {
      final release = parseLatestRelease(jsonEncode({
        'tag_name': 'v1.99.0',
        'html_url':
            'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0',
        'assets': [
          {
            'name': 'RemindSync-1.99.0.zip',
            'browser_download_url': 'https://gitee.com/x/RemindSync.zip',
          },
          {
            'name': 'sha256sum.txt',
            'browser_download_url': 'https://gitee.com/x/sha256sum.txt',
          },
          {
            'name': 'RemindSync-1.99.0.apk',
            'browser_download_url': apkUrl,
          },
        ],
      }));

      expect(release, isNotNull);
      expect(release!.apkUrl, apkUrl);
      // 下载页仍然是 release 的网页地址，两个用途互不覆盖。
      expect(release.htmlUrl,
          'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0');
    });

    test('后缀大小写不敏感', () {
      final release = parseLatestRelease(jsonEncode({
        'tag_name': 'v2.0.0',
        'assets': [
          {
            'name': 'RemindSync-2.0.0.APK',
            'browser_download_url': apkUrl,
          },
        ],
      }));
      expect(release!.apkUrl, apkUrl);
    });

    test('没有 apk 资产时 apkUrl 为 null，回退到下载页', () {
      final release = parseLatestRelease(jsonEncode({
        'tag_name': 'v1.99.0',
        'html_url':
            'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0',
        'assets': [
          {
            'name': 'RemindSync-1.99.0.zip',
            'browser_download_url': 'https://gitee.com/x/RemindSync.zip',
          },
        ],
      }));

      expect(release, isNotNull);
      expect(release!.apkUrl, isNull);
      expect(release.htmlUrl,
          'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0');
    });

    test('assets 缺失 / 不是数组 / 地址不合法时都不抛异常', () {
      expect(pickApkAssetUrl(null), isNull);
      expect(pickApkAssetUrl('not-a-list'), isNull);
      expect(pickApkAssetUrl(const []), isNull);
      // .apk 资产但地址是 intent://：跳过，不能把用户带出浏览器。
      expect(
        pickApkAssetUrl(const [
          {
            'name': 'RemindSync.apk',
            'browser_download_url': 'intent://evil',
          },
        ]),
        isNull,
      );
    });
  });

  group('checkForUpdate', () {
    Future<UpdateCheckResult> run(MockClient client) => checkForUpdate(
          httpClient: client,
          // 下面这些用例验证的是 Gitee 镜像本身；默认顺序（GitHub → Gitee）
          // 另有专门用例覆盖，避免两套断言互相干扰。
          sources: const [UpdateSource.gitee],
        );

    /// 桩：版本列表返回 [list]，`/releases/latest` 返回 [latest]（可为 null）。
    ///
    /// 更新检查现在**先**打列表接口（只认带 APK 的那条），拿不到才退回
    /// `/releases/latest`，所以桩要按 URL 分流。
    MockClient serve({
      required Object listBody,
      Object? latestBody,
      int listStatus = 200,
      int latestStatus = 200,
    }) {
      return MockClient((request) async {
        final url = request.url.toString();
        if (url == releasesListApi) {
          return http.Response(
            listBody is String ? listBody : jsonEncode(listBody),
            listStatus,
          );
        }
        expect(url, latestReleaseApi);
        final body = latestBody ??
            (listBody is List ? listBody.first : listBody);
        return http.Response(
          body is String ? body : jsonEncode(body),
          latestStatus,
        );
      });
    }

    Map<String, Object?> releaseJson(
      String tag, {
      String? apk,
      bool desktop = false,
      String repoBase = 'https://gitee.com/warisablimit/RemindSync',
    }) =>
        {
          'tag_name': tag,
          'html_url': '$repoBase/releases/tag/$tag',
          'assets': [
            if (apk != null)
              {
                'name': apk.split('/').last,
                'browser_download_url': apk,
              },
            if (desktop)
              {
                'name': 'RemindSync-1.3.90-win-x64.zip.001',
                'browser_download_url':
                    '$repoBase/releases/download/v1.3.90/RemindSync-1.3.90-win-x64.zip.001',
              },
          ],
        };

    test('远端更新时给出最新版本、下载页和 APK 直链', () async {
      const apkUrl =
          'https://gitee.com/warisablimit/RemindSync/releases/download/v1.99.0/RemindSync-1.99.0.apk';
      final result = await run(serve(
        listBody: [releaseJson('v1.99.0', apk: apkUrl)],
      ));
      expect(result.status, UpdateStatus.updateAvailable);
      expect(result.currentVersion, appVersion);
      expect(result.latestVersion, '1.99.0');
      expect(result.downloadUrl,
          'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0');
      expect(result.apkUrl, apkUrl);
    });

    /// 真实踩过的坑：桌面版 release 创建得更晚，Gitee 的 `/releases/latest`
    /// 就指向它（`v1.3.89`），手机拿 1.3.89 和 1.86.58 一比，结论永远是
    /// 「已是最新」——安卓更新再也收不到。列表里有桌面版也不该干扰。
    test('桌面版的 release 不会盖住安卓的最新版', () async {
      const apkUrl =
          'https://gitee.com/warisablimit/RemindSync/releases/download/v1.99.0/RemindSync-1.99.0.apk';
      final result = await run(serve(
        listBody: [
          // 列表第一条是「刚创建」的桌面版：按创建时间倒序，它排在最前面。
          releaseJson('v1.3.90', desktop: true),
          releaseJson('v1.99.0', apk: apkUrl),
          releaseJson('v1.86.10', apk: apkUrl.replaceAll('1.99.0', '1.86.10')),
        ],
        // 而且 latest 接口也返回桌面版（这就是线上真实情况）。
        latestBody: releaseJson('v1.3.90', desktop: true),
      ));
      expect(result.status, UpdateStatus.updateAvailable,
          reason: '1.99.0 比 $appVersion 新，不该被桌面版挡掉');
      expect(result.latestVersion, '1.99.0');
      expect(result.apkUrl, apkUrl);
    });

    test('列表接口不可用时退回 /releases/latest', () async {
      const apkUrl =
          'https://gitee.com/warisablimit/RemindSync/releases/download/v1.99.0/RemindSync-1.99.0.apk';
      final result = await run(serve(
        listBody: 'server error',
        listStatus: 500,
        latestBody: releaseJson('v1.99.0', apk: apkUrl),
      ));
      expect(result.status, UpdateStatus.updateAvailable);
      expect(result.latestVersion, '1.99.0');
    });

    test('同版本 / 本地更新时都是已是最新', () async {
      for (final tag in ['v$appVersion', 'v1.85.9']) {
        final result = await run(serve(
          listBody: [releaseJson(tag, apk: 'https://example.com/$tag.apk')],
        ));
        expect(result.status, UpdateStatus.upToDate, reason: tag);
        expect(result.downloadUrl, isNull);
      }
    });

    test('接口 500 / JSON 坏掉 / 无网都收口成 failed', () async {
      final failures = <MockClient>[
        MockClient((_) async => http.Response('server error', 500)),
        MockClient((_) async => http.Response('not json', 200)),
        MockClient((_) async => throw const SocketException('offline')),
      ];
      for (final client in failures) {
        final result = await run(client);
        expect(result.status, UpdateStatus.failed);
        expect(result.currentVersion, appVersion);
        expect(result.downloadUrl, isNull);
      }
    });

    test('失败原因分开说：无网 / 超时 / 状态码 / 内容看不懂', () async {
      // 用户看到的是「检查失败，请稍后重试」——这一句把所有情况说成同一件事，
      // 他没法和「自己网断了」区分开。四种原因必须能分辨出来。
      final offline = await run(
        MockClient((_) async => throw const SocketException('offline')),
      );
      expect(offline.failure, UpdateFailure.offline);

      final timedOut = await run(
        MockClient((_) async {
          // 比 updateCheckTimeout 拖得久就一定会走到 TimeoutException。
          await Future<void>.delayed(updateCheckTimeout + const Duration(seconds: 1));
          return http.Response('{}', 200);
        }),
      );
      expect(timedOut.failure, UpdateFailure.timeout);

      final notFound = await run(MockClient((_) async => http.Response('nope', 404)));
      expect(notFound.failure, UpdateFailure.badStatus);
      expect(notFound.statusCode, 404);

      final garbage = await run(MockClient((_) async => http.Response('not json', 200)));
      expect(garbage.failure, UpdateFailure.badResponse);
    });

    test('请求带上 User-Agent：CDN 会拦「一个 UA 都没有」的请求', () async {
      String? seenUa;
      await run(MockClient((request) async {
        seenUa = request.headers['User-Agent'] ??
            request.headers['user-agent'];
        return http.Response('{}', 200);
      }));
      expect(seenUa, isNotNull);
      expect(seenUa, contains('RemindSync'));
    });

    test('默认源：GitHub 主站优先', () async {
      const githubBase = 'https://github.com/reaiwaris/RemindSync';
      const apkUrl =
          '$githubBase/releases/download/v1.99.0/RemindSync-1.99.0-android.apk';
      final requested = <String>[];
      final client = MockClient((request) async {
        final url = request.url.toString();
        requested.add(url);
        if (url == githubReleasesListApi) {
          return http.Response(
            jsonEncode([
              releaseJson('v1.99.0', apk: apkUrl, repoBase: githubBase),
            ]),
            200,
          );
        }
        return http.Response('unexpected $url', 500);
      });

      final result = await checkForUpdate(httpClient: client);

      expect(requested.first, githubReleasesListApi);
      expect(result.status, UpdateStatus.updateAvailable);
      expect(result.latestVersion, '1.99.0');
      expect(result.downloadUrl, '$githubBase/releases/tag/v1.99.0');
      expect(result.apkUrl, apkUrl);
    });

    test('GitHub 不可用时自动回退到 Gitee 镜像', () async {
      const apkUrl =
          'https://gitee.com/warisablimit/RemindSync/releases/download/v1.99.0/RemindSync-1.99.0-android.apk';
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.startsWith('https://api.github.com')) {
          throw const SocketException('github blocked');
        }
        if (url == releasesListApi) {
          return http.Response(jsonEncode([releaseJson('v1.99.0', apk: apkUrl)]), 200);
        }
        return http.Response('not found', 404);
      });

      final result = await checkForUpdate(httpClient: client);

      expect(result.status, UpdateStatus.updateAvailable);
      expect(result.latestVersion, '1.99.0');
      expect(result.downloadUrl,
          'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0');
      expect(result.apkUrl, apkUrl);
    });

    test('GitHub 返回 500 时也回退到 Gitee 镜像', () async {
      const apkUrl =
          'https://gitee.com/warisablimit/RemindSync/releases/download/v1.99.0/RemindSync-1.99.0-android.apk';
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (url.startsWith('https://api.github.com')) {
          return http.Response('rate limited', 403);
        }
        if (url == releasesListApi) {
          return http.Response(jsonEncode([releaseJson('v1.99.0', apk: apkUrl)]), 200);
        }
        return http.Response('not found', 404);
      });

      final result = await checkForUpdate(httpClient: client);

      expect(result.status, UpdateStatus.updateAvailable);
      expect(result.apkUrl, apkUrl);
    });

    test('超时上限是 12 秒', () {
      // 12 而不是 8：国内移动网络第一次 TLS 握手偶尔要好几秒，8 秒会把
      // 「其实能通」的请求判成超时。
      expect(updateCheckTimeout, const Duration(seconds: 12));
    });
  });

  test('appVersion 与 pubspec.yaml 的 version 前缀一致', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match =
        RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(pubspec);
    expect(match, isNotNull, reason: 'pubspec.yaml 里找不到 version:');
    expect(appVersion, normalizeVersion(match!.group(1)!));
  });
}

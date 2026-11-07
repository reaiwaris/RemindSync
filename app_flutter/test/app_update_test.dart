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
    Future<UpdateCheckResult> run(MockClient client) =>
        checkForUpdate(httpClient: client);

    test('远端更新时给出最新版本、下载页和 APK 直链', () async {
      const apkUrl =
          'https://gitee.com/warisablimit/RemindSync/releases/download/v1.99.0/RemindSync-1.99.0.apk';
      final result = await run(MockClient((request) async {
        expect(request.url.toString(), latestReleaseApi);
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.99.0',
            'html_url':
                'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0',
            'assets': [
              {
                'name': 'RemindSync-1.99.0.apk',
                'browser_download_url': apkUrl,
              },
            ],
          }),
          200,
        );
      }));
      expect(result.status, UpdateStatus.updateAvailable);
      expect(result.currentVersion, appVersion);
      expect(result.latestVersion, '1.99.0');
      expect(result.downloadUrl,
          'https://gitee.com/warisablimit/RemindSync/releases/tag/v1.99.0');
      expect(result.apkUrl, apkUrl);
    });

    test('同版本 / 本地更新时都是已是最新', () async {
      for (final tag in ['v$appVersion', 'v1.85.9']) {
        final result = await run(MockClient(
          (_) async => http.Response(jsonEncode({'tag_name': tag}), 200),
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

    test('超时上限是 8 秒', () {
      expect(updateCheckTimeout, const Duration(seconds: 8));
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

/// 链接读取：把网址变成可交给模型读的正文。
///
/// 守两条底线：
///  1. **不能把链接原样丢给模型**——它不能联网，只会答「我无法访问」或者瞎编。
///     所以剪贴板里是链接时，必须先真的把页面读下来。
///  2. **抓不到要说清为什么**：网络、HTTP 状态、不是网页、页面没字，四件事
///     用户要做的下一步不同。
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:remindsync/data/link_reader.dart';

void main() {
  group('从一段文字里找链接', () {
    test('光一条链接', () {
      expect(
        LinkReader.firstUrl('https://example.com/a?id=1'),
        'https://example.com/a?id=1',
      );
    });

    test('「标题 + 链接」这种复制格式也能抠出来', () {
      const copied = '明天开会 https://example.com/meeting 记得看';
      expect(LinkReader.firstUrl(copied), 'https://example.com/meeting');
    });

    test('链接尾巴上的中文标点和右括号要剪掉', () {
      // 微信和邮件里经常这样复制，带着标点直接请求会 404。
      expect(
        LinkReader.firstUrl('看这个：https://example.com/x。'),
        'https://example.com/x',
      );
      expect(
        LinkReader.firstUrl('（https://example.com/y）'),
        'https://example.com/y',
      );
    });

    test('没有链接就返回 null', () {
      expect(LinkReader.firstUrl('明天下午三点交周报'), isNull);
      expect(LinkReader.firstUrl(''), isNull);
    });
  });

  group('读网页', () {
    test('剥掉脚本和样式，只留正文', () async {
      const html = '''
<html><head><title>明天上午十点体检</title>
<style>.a{color:red}</style>
<script>var x = 1;</script></head>
<body><p>请于明天上午十点到医院三楼。</p>
<div>记得空腹。</div></body></html>
''';
      final client = MockClient((_) async => http.Response.bytes(
            utf8.encode(html),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          ));
      final content = await LinkReader.read('https://example.com/p', client: client);
      expect(content.title, '明天上午十点体检');
      expect(content.text, contains('请于明天上午十点到医院三楼'));
      expect(content.text, contains('记得空腹'));
      // 脚本和样式不该漏进正文——它们会把模型的注意力带偏。
      expect(content.text, isNot(contains('color:red')));
      expect(content.text, isNot(contains('var x')));
      expect(content.asPrompt, contains('明天上午十点体检'));
    });

    test('HTML 实体还原成人看的字', () async {
      const html = '<html><body><p>价格 &lt; 100 &amp;&amp; 含税&#44; 明天截止</p></body></html>';
      final client = MockClient((_) async => http.Response.bytes(
            utf8.encode(html),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          ));
      final content = await LinkReader.read('https://example.com/p', client: client);
      expect(content.text, contains('< 100 && 含税'));
      expect(content.text, contains('明天截止'));
    });

    test('正文太长会截断，不把整站塞给模型', () async {
      final html = '<html><body><p>${'很长的正文' * 4000}</p></body></html>';
      final client = MockClient((_) async => http.Response.bytes(
            utf8.encode(html),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          ));
      final content = await LinkReader.read(
        'https://example.com/p',
        client: client,
        maxChars: 500,
      );
      expect(content.text.length, lessThanOrEqualTo(500));
    });

    test('纯文本页面直接用', () async {
      final client = MockClient((_) async => http.Response.bytes(
            utf8.encode('明天上午九点交房租'),
            200,
            headers: {'content-type': 'text/plain; charset=utf-8'},
          ));
      final content = await LinkReader.read('https://example.com/a.txt', client: client);
      expect(content.text, contains('明天上午九点交房租'));
    });

    test('HTTP 错误说「打不开」', () async {
      final client = MockClient((_) async => http.Response('nope', 404));
      await expectLater(
        LinkReader.read('https://example.com/p', client: client),
        throwsA(isA<LinkException>()
            .having((e) => e.messageKey, 'messageKey', 'link.error.http')),
      );
    });

    test('不是网页说「读不了正文」', () async {
      final client = MockClient((_) async => http.Response.bytes(
            [1, 2, 3],
            200,
            headers: {'content-type': 'application/pdf'},
          ));
      await expectLater(
        LinkReader.read('https://example.com/a.pdf', client: client),
        throwsA(isA<LinkException>()
            .having((e) => e.messageKey, 'messageKey', 'link.error.notWebPage')),
      );
    });

    test('页面没字说「没有可读的文字」', () async {
      const html = '<html><head><script>1</script></head><body></body></html>';
      final client = MockClient((_) async => http.Response.bytes(
            utf8.encode(html),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          ));
      await expectLater(
        LinkReader.read('https://example.com/p', client: client),
        throwsA(isA<LinkException>()
            .having((e) => e.messageKey, 'messageKey', 'link.error.empty')),
      );
    });

    test('网络失败说「检查网络」', () async {
      final client = MockClient((_) async => throw const SocketExceptionLike());
      await expectLater(
        LinkReader.read('https://example.com/p', client: client),
        throwsA(isA<LinkException>()
            .having((e) => e.messageKey, 'messageKey', 'link.error.network')),
      );
    });

    test('file: 这种协议不读', () async {
      await expectLater(
        LinkReader.read('file:///etc/passwd'),
        throwsA(isA<LinkException>()
            .having((e) => e.messageKey, 'messageKey', 'link.error.notUrl')),
      );
    });
  });
}

/// 测试里假装一个网络异常（不去真的连 SocketException，避免平台差异）。
class SocketExceptionLike implements Exception {
  const SocketExceptionLike();
  @override
  String toString() => 'SocketException: offline';
}

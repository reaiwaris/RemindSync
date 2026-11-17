import 'dart:convert';

import 'package:http/http.dart' as http;

/// 把一条链接**读进来**，变成纯文字。
///
/// ## 为什么不能直接把链接丢给 AI
///
/// 剪贴板里复制过来的往往是一个网址。把 `https://example.com/a/123` 原样交给
/// 模型，它只能猜——它没有联网能力，看到的就是这串字符本身，于是要么答
/// 「我无法访问链接」，要么凭空编一条。用户要的是「从那条链接里挑出要提醒的
/// 事」，所以得先把网页下载下来、抽出正文，再把正文交给模型。
///
/// ## 为什么自己写剥标签
///
/// 为了这一个功能引入一个 HTML 解析库不值当：我们要的只是「一段能读的文字」，
/// 不需要 DOM、不需要选择器。这里用几条正则把脚本、样式、注释、标签去掉，
/// 再把实体还原、空白压平，就够模型用了。代价是排版信息全丢——但对「从文章里
/// 找时间点」这件事来说，排版本来也没用。
///
/// ## 边界
///
/// * 只认 `http` / `https`；`file:`、`javascript:` 这类一律拒绝。
/// * 只读 `text/html` 和 `text/plain`；PDF、图片给一句「不是网页」。
/// * 正文截到 [maxChars]（默认 6000 字）：再长模型也读不完，只是白花 token。
class LinkReader {
  LinkReader._();

  /// 默认截断长度。
  static const int defaultMaxChars = 6000;

  /// 单次抓取超时。
  static const Duration timeout = Duration(seconds: 15);

  /// 从一段文字里抠出第一个 http(s) 链接；没有就返回 null。
  ///
  /// 复制过来的经常是「标题 + 链接」连在一起的一坨（微信、邮件、笔记应用都这样），
  /// 所以这里扫第一个链接，而不是要求整段就是一个 URL。
  static String? firstUrl(String text) {
    final match = RegExp("https?://[^\\s<>\"']+").firstMatch(text);
    if (match == null) return null;
    // 中文标点、右括号、句号常常被一起复制进来，粘在链接尾巴上会让请求 404。
    var url = match.group(0)!;
    while (url.isNotEmpty && '.,;:!?)]}、。，；：！？）】」』'.contains(url[url.length - 1])) {
      url = url.substring(0, url.length - 1);
    }
    if (url.length <= 'https://'.length) return null;
    return url;
  }

  /// 读一条链接，返回可以交给模型的文字。
  ///
  /// 抛 [LinkException] 时，[LinkException.messageKey] 是一句给用户看的话对应的
  /// 词条 key；技术细节只放在 [LinkException.detail] 里，不铺到界面上。
  static Future<LinkContent> read(
    String url, {
    http.Client? client,
    int maxChars = defaultMaxChars,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      throw const LinkException('link.error.notUrl');
    }

    final httpClient = client ?? http.Client();
    http.Response response;
    try {
      response = await httpClient.get(
        uri,
        headers: const {
          // 有些站点（尤其新闻站）对没有 UA 的请求直接返回 403 或一个空壳。
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36',
          'Accept': 'text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
        },
      ).timeout(timeout);
    } on Object catch (error) {
      throw LinkException('link.error.network', detail: '$error');
    } finally {
      if (client == null) httpClient.close();
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw LinkException(
        'link.error.http',
        detail: 'HTTP ${response.statusCode}',
      );
    }

    final contentType = (response.headers['content-type'] ?? '').toLowerCase();
    final isPlain = contentType.startsWith('text/plain');
    final isHtml = contentType.isEmpty ||
        contentType.contains('text/html') ||
        contentType.contains('application/xhtml');
    if (!isHtml && !isPlain) {
      throw LinkException('link.error.notWebPage', detail: contentType);
    }

    // 自己解码而不是用 `response.body`：那边在响应头缺 charset 时会按 latin1
    // 解，中文站点的正文会变成一片乱码。
    final raw = _decode(response);
    final title = isPlain ? '' : _titleOf(raw);
    final body = isPlain ? raw.trim() : _htmlToText(raw);

    // 纯文本不做长度门槛：一行「明天九点交房租」就是完整内容。
    // 网页则要挡一下——很多页面抓下来只剩一个空壳（正文靠 JS 渲染），
    // 那种情况交给模型只会让它瞎编。
    final tooShort = isPlain ? body.isEmpty : (body.length < 20 && title.isEmpty);
    if (tooShort) {
      throw const LinkException('link.error.empty');
    }
    final trimmed = body.length > maxChars ? body.substring(0, maxChars) : body;
    return LinkContent(
      url: uri.toString(),
      title: title,
      text: trimmed,
    );
  }

  /// 按 utf-8 解码。
  ///
  /// 不按响应头的 charset 分支处理：Dart 核心库只有 utf-8 / latin1 / ascii，
  /// 解不了 GBK，而为了让少数老站点不乱码去引一个编码库不值当。中文站点现在
  /// 绝大多数是 utf-8；真碰上 GBK 的，正文会夹杂替换符——这时模型仍然能看出
  /// 大意，比整条链接读不出来强。
  static String _decode(http.Response response) =>
      utf8.decode(response.bodyBytes, allowMalformed: true);

  /// 网页标题。没有就返回空串。
  static String _titleOf(String html) {
    final match = RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false)
        .firstMatch(html);
    if (match == null) return '';
    return _unescape(match.group(1)!).replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// 网页 → 一段文字。
  static String _htmlToText(String html) {
    var text = html;
    text = text.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ');
    // 这些标签里的东西不是给人读的正文。
    text = text.replaceAll(
      RegExp(
        r'<(script|style|noscript|svg|iframe|template|canvas)\b[\s\S]*?</\1>',
        caseSensitive: false,
      ),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'<head\b[\s\S]*?</head>', caseSensitive: false),
      ' ',
    );
    // 块级元素断行：不然两段话会粘成一句，AI 分不清哪句属于哪件事。
    text = text.replaceAll(
      RegExp(r'<(br|hr)\s*/?>', caseSensitive: false),
      '\n',
    );
    text = text.replaceAll(
      RegExp(
        r'</(p|div|li|tr|h1|h2|h3|h4|h5|h6|section|article|header|footer|blockquote)\s*>',
        caseSensitive: false,
      ),
      '\n',
    );
    text = text.replaceAll(RegExp(r'<[^>]+>'), ' ');
    text = _unescape(text);
    // 压平空白：一行里塞一堆空格对模型没用。
    text = text.replaceAll(RegExp(r'[ \t\u00a0\u3000]+'), ' ');
    text = text.replaceAll(RegExp(r' *\n *'), '\n');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }

  /// HTML 实体 → 真字符。
  static String _unescape(String text) {
    var out = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&mdash;', '—')
        .replaceAll('&ndash;', '–')
        .replaceAll('&hellip;', '…');
    out = out.replaceAllMapped(RegExp(r'&#(\d{1,6});'), (match) {
      final code = int.tryParse(match.group(1)!);
      if (code == null || code <= 0 || code > 0x10FFFF) return '';
      return String.fromCharCode(code);
    });
    out = out.replaceAllMapped(RegExp(r'&#[xX]([0-9a-fA-F]{1,6});'), (match) {
      final code = int.tryParse(match.group(1)!, radix: 16);
      if (code == null || code <= 0 || code > 0x10FFFF) return '';
      return String.fromCharCode(code);
    });
    return out;
  }
}

/// 读进来的一个页面。
class LinkContent {
  const LinkContent({
    required this.url,
    required this.title,
    required this.text,
  });

  final String url;

  /// 网页标题（`<title>`）。纯文本页面为空。
  final String title;

  /// 已经剥掉标签、压平空白的正文。
  final String text;

  /// 交给模型的整段内容：标题在前，正文在后。
  ///
  /// 标题带上有用——新闻标题里常常就写着「明天上午十点」这种时间点。
  String get asPrompt => title.isEmpty ? text : '$title\n\n$text';

  bool get isEmpty => text.trim().isEmpty && title.trim().isEmpty;
}

/// 读链接失败。
class LinkException implements Exception {
  const LinkException(this.messageKey, {this.detail});

  /// 界面上那句话对应的词条 key。
  final String messageKey;

  /// HTTP 状态码、原始报错之类，只进日志。
  final String? detail;

  @override
  String toString() => 'LinkException($messageKey, $detail)';
}

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../model/task.dart';
import '../voice/quick_parse.dart';
import 'ai_config.dart';

/// AI 识别失败时抛出。
///
/// [messageKey] 是给界面用的词条 key：技术细节（HTTP 状态码、原始报错）留在
/// [detail] 里，只进日志，不铺在对话框上。
class AiException implements Exception {
  const AiException(this.messageKey, {this.detail});

  final String messageKey;
  final String? detail;

  @override
  String toString() => 'AiException($messageKey, $detail)';
}

/// 一张待确认的任务草稿。
///
/// AI 只负责「拆」，拆出来的东西还要经用户过目确认才进清单——
/// 所以这里不是 [TaskItem]，而是一个不带 id 的草稿。
class AiTaskDraft {
  const AiTaskDraft({
    required this.title,
    this.dueAt,
    this.dueText,
    this.priority = Priority.none,
    this.tags = const [],
    this.notes,
    this.repeat = RepeatRule.none,
    this.remindMinutes = 0,
  });

  final String title;
  final DateTime? dueAt;

  /// 原文中表示时间的那句话（AI 没能给出确定时间时留着，本地再解析一次）。
  final String? dueText;

  final Priority priority;
  final List<String> tags;
  final String? notes;
  final RepeatRule repeat;

  /// 提前多少分钟提醒，0 表示准点。
  final int remindMinutes;

  AiTaskDraft copyWith({
    String? title,
    DateTime? dueAt,
    bool clearDueAt = false,
    String? dueText,
    Priority? priority,
    List<String>? tags,
    String? notes,
    bool clearNotes = false,
    RepeatRule? repeat,
    int? remindMinutes,
  }) {
    return AiTaskDraft(
      title: title ?? this.title,
      dueAt: clearDueAt ? null : (dueAt ?? this.dueAt),
      dueText: dueText ?? this.dueText,
      priority: priority ?? this.priority,
      tags: tags ?? this.tags,
      notes: clearNotes ? null : (notes ?? this.notes),
      repeat: repeat ?? this.repeat,
      remindMinutes: remindMinutes ?? this.remindMinutes,
    );
  }
}

/// 一个待识别的附件（照片或文件）。
class AiAttachment {
  const AiAttachment({
    required this.bytes,
    required this.mime,
    this.name = '',
  });

  final List<int> bytes;
  final String mime;
  final String name;

  /// data URI：OpenAI 兼容接口认这个格式。
  String get dataUri => 'data:$mime;base64,${base64Encode(bytes)}';
}

/// 调 OpenAI 兼容接口，把一段话或几张图拆成任务草稿。
class AiClient {
  const AiClient._();

  /// 给模型看的指令。
  ///
  /// 写成英文：模型对英文指令的遵守度更稳，而**输出语言由输入决定**——
  /// 最后一行明确要求「标题用和用户输入相同的语言」，所以中文输入出来的
  /// 仍然是中文标题。
  static const String _systemPrompt = '''
You turn a spoken sentence, a photo, or a screenshot into a todo list.
Reply with a JSON array only. No prose, no Markdown fences, no code blocks.
Every element is an object with exactly these fields:
- "title": string, required. The task itself, without time words, tags or priority words.
- "due": string or null. Local time in ISO 8601 without timezone, e.g. "2026-11-17T09:30:00".
- "dueText": string or null. The original wording of the time, kept for fallback parsing.
- "priority": "high" | "medium" | "low" | "none".
- "tags": array of strings, [] when there are none.
- "notes": string or null. Extra details worth keeping.
- "repeat": "none" | "daily" | "weekdays" | "weekly" | "monthly" | "yearly".
- "remindMinutes": integer, minutes before the due time; 0 means on time.
Use the same language as the user's input for "title" and "notes".
If the input contains several separate things to do, return one element for each.
''';

  /// 把内容交给 AI，换成一组任务草稿。
  ///
  /// [text] 是识别出来的文字（可以为空——只看图也行）；
  /// [attachments] 是照片或文件。
  static Future<List<AiTaskDraft>> extractTasks({
    required AiConfig config,
    required String text,
    List<AiAttachment> attachments = const [],
    http.Client? client,
  }) async {
    if (!config.isConfigured) {
      throw const AiException('ai.error.notConfigured');
    }
    final endpoint = config.endpoint;
    if (endpoint.isEmpty) {
      throw const AiException('ai.error.notConfigured');
    }

    final hasImages = attachments.isNotEmpty;
    final model = hasImages && config.hasVisionModel
        ? config.visionModel.trim()
        : config.model.trim();

    final userContent = <Map<String, dynamic>>[
      {
        'type': 'text',
        'text': text.trim().isEmpty
            ? 'Extract the todo list from the attached image(s).'
            : text.trim(),
      },
    ];
    for (final attachment in attachments) {
      userContent.add({
        'type': 'image_url',
        'image_url': {'url': attachment.dataUri},
      });
    }

    final payload = <String, dynamic>{
      'model': model,
      'temperature': 0.2,
      'messages': [
        {'role': 'system', 'content': _systemPrompt},
        {'role': 'user', 'content': userContent},
      ],
    };

    final httpClient = client ?? http.Client();
    http.Response response;
    try {
      response = await httpClient
          .post(
            Uri.parse(endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${config.apiKey.trim()}',
            },
            body: jsonEncode(payload),
          )
          .timeout(Duration(seconds: config.timeoutSeconds));
    } on Object catch (error) {
      throw AiException('ai.error.network', detail: '$error');
    } finally {
      if (client == null) httpClient.close();
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiException(
        'ai.error.http',
        detail: 'HTTP ${response.statusCode}: ${response.body}',
      );
    }

    final content = _readContent(response.body);
    if (content == null || content.trim().isEmpty) {
      throw const AiException('ai.error.emptyResponse');
    }
    return parseAiTasks(content);
  }

  /// 试一下接口通不通。返回 null 表示通了，否则返回一句给用户看的话。
  ///
  /// 用一句最短的话问回去：接口能回一个字就说明地址、密钥、模型都对。
  ///
  /// [client] 只是给测试用的：真机上用的是自己的客户端。
  static Future<String?> testConnection(
    AiConfig config, {
    http.Client? client,
  }) async {
    if (config.baseUrl.trim().isEmpty ||
        config.apiKey.trim().isEmpty ||
        config.model.trim().isEmpty) {
      return 'ai.error.notConfigured';
    }
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient
          .post(
            Uri.parse(config.endpoint),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${config.apiKey.trim()}',
            },
            body: jsonEncode({
              'model': config.model.trim(),
              'max_tokens': 8,
              'messages': [
                {'role': 'user', 'content': 'ping'},
              ],
            }),
          )
          .timeout(Duration(seconds: config.timeoutSeconds));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return null;
      }
      return 'ai.error.http';
    } on Object {
      return 'ai.error.network';
    } finally {
      if (client == null) httpClient.close();
    }
  }

  /// 从响应体里取出模型写的那段文字。
  ///
  /// 兼容几种形状：`choices[0].message.content` 是字符串（绝大多数服务），
  /// 或者是数组（部分服务按内容块返回）。
  static String? _readContent(String body) {
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final first = choices.first;
    if (first is! Map) return null;
    final message = first['message'];
    if (message is! Map) return null;
    final content = message['content'];
    if (content is String) return content;
    if (content is List) {
      final buffer = StringBuffer();
      for (final part in content) {
        if (part is Map && part['text'] is String) buffer.write(part['text']);
      }
      final text = buffer.toString();
      return text.isEmpty ? null : text;
    }
    return null;
  }

  /// 把模型写的文本解析成任务草稿。
  ///
  /// 单独拆成一个纯函数：模型不保证听话——可能带 Markdown 围栏、可能前后
  /// 多说两句、可能少给字段。这里逐层兜底，能救回来就救，救不回来就抛
  /// 一个「格式不对」的错，让用户重试，而不是界面崩在半路。
  static List<AiTaskDraft> parseAiTasks(String raw) {
    final json = _extractJsonArray(raw);
    if (json == null) {
      throw const AiException('ai.error.badFormat');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(json);
    } on FormatException {
      throw const AiException('ai.error.badFormat');
    }
    if (decoded is! List) {
      throw const AiException('ai.error.badFormat');
    }

    final drafts = <AiTaskDraft>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final draft = _draftFrom(item);
      if (draft != null) drafts.add(draft);
    }
    if (drafts.isEmpty) {
      throw const AiException('ai.error.emptyResult');
    }
    return drafts;
  }

  /// 从模型给的第一个 JSON 数组里抠出数组文本。
  static String? _extractJsonArray(String raw) {
    var text = raw.trim();
    // 去掉 ```json ... ``` 围栏。
    if (text.startsWith('```')) {
      final firstBreak = text.indexOf('\n');
      if (firstBreak >= 0) {
        text = text.substring(firstBreak + 1);
      }
      final end = text.lastIndexOf('```');
      if (end >= 0) text = text.substring(0, end);
      text = text.trim();
    }
    final start = text.indexOf('[');
    final end = text.lastIndexOf(']');
    if (start < 0 || end <= start) return null;
    return text.substring(start, end + 1);
  }

  /// 一条草稿。字段缺了就用默认值，标题是空的就整条丢掉。
  static AiTaskDraft? _draftFrom(Map<Object?, Object?> raw) {
    final title = _string(raw['title']).trim();
    if (title.isEmpty) return null;

    final dueText = _string(raw['dueText']).trim();
    var dueAt = _parseIso(_string(raw['due']));
    // 模型没给出确定时间，但给了原话：本地再解析一次（中文「明天九点」这类）。
    if (dueAt == null && dueText.isNotEmpty) {
      try {
        dueAt = QuickParse.parse(dueText).dueAt;
      } on Object {
        dueAt = null;
      }
    }

    final tags = <String>[];
    final rawTags = raw['tags'];
    if (rawTags is List) {
      for (final tag in rawTags) {
        final text = _string(tag).trim();
        if (text.isNotEmpty) tags.add(text);
      }
    }

    return AiTaskDraft(
      title: title,
      dueAt: dueAt,
      dueText: dueText.isEmpty ? null : dueText,
      priority: _priority(_string(raw['priority'])),
      tags: tags,
      notes: _string(raw['notes']).trim().isEmpty
          ? null
          : _string(raw['notes']).trim(),
      repeat: _repeat(_string(raw['repeat'])),
      remindMinutes: _int(raw['remindMinutes']),
    );
  }

  static String _string(Object? value) {
    if (value == null) return '';
    if (value is String) return value;
    return value.toString();
  }

  static int _int(Object? value) {
    if (value is num) return value.toInt();
    return int.tryParse(_string(value)) ?? 0;
  }

  /// 解析 ISO 时间。容忍 `2026-11-17 09:30` 这种带空格的写法。
  static DateTime? _parseIso(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed != null) return parsed;
    final normalized = text.replaceFirst(' ', 'T');
    return DateTime.tryParse(normalized);
  }

  static Priority _priority(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'high':
        return Priority.high;
      case 'medium':
        return Priority.medium;
      case 'low':
        return Priority.low;
      default:
        return Priority.none;
    }
  }

  static RepeatRule _repeat(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'daily':
        return RepeatRule.daily;
      case 'weekdays':
        return RepeatRule.weekdays;
      case 'weekly':
        return RepeatRule.weekly;
      case 'monthly':
        return RepeatRule.monthly;
      case 'yearly':
        return RepeatRule.yearly;
      default:
        return RepeatRule.none;
    }
  }
}

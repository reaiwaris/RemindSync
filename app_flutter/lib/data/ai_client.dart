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
    this.dueEnd,
    this.priority = Priority.none,
    this.tags = const [],
    this.notes,
    this.repeat = RepeatRule.none,
    this.remindMinutes = 0,
    this.strongReminder = false,
  });

  final String title;
  final DateTime? dueAt;

  /// 原文中表示时间的那句话（AI 没能给出确定时间时留着，本地再解析一次）。
  final String? dueText;

  /// 这件事占一整段时间（会议、课程）时的结束时间。
  final DateTime? dueEnd;

  final Priority priority;
  final List<String> tags;
  final String? notes;
  final RepeatRule repeat;

  /// 提前多少分钟提醒，0 表示准点，-1 表示不提醒。
  ///
  /// 这个数不是用户填的，是 AI 按事情的关键程度自己定的：越是要紧、越是不
  /// 能错过的事，提醒得越早（见 [AiClient._systemPrompt] 里的规则）。
  final int remindMinutes;

  /// 要不要用**全屏通知**提醒。
  ///
  /// 强提醒是那种「错过了就出事」的事：就医、赶飞机、面试、缴费截止。
  /// 普通的家务事用横幅就够了，不该把用户从别的应用里拽出来。
  final bool strongReminder;

  AiTaskDraft copyWith({
    String? title,
    DateTime? dueAt,
    bool clearDueAt = false,
    String? dueText,
    DateTime? dueEnd,
    bool clearDueEnd = false,
    Priority? priority,
    List<String>? tags,
    String? notes,
    bool clearNotes = false,
    RepeatRule? repeat,
    int? remindMinutes,
    bool? strongReminder,
  }) {
    return AiTaskDraft(
      title: title ?? this.title,
      dueAt: clearDueAt ? null : (dueAt ?? this.dueAt),
      dueText: dueText ?? this.dueText,
      dueEnd: clearDueEnd ? null : (dueEnd ?? this.dueEnd),
      priority: priority ?? this.priority,
      tags: tags ?? this.tags,
      notes: clearNotes ? null : (notes ?? this.notes),
      repeat: repeat ?? this.repeat,
      remindMinutes: remindMinutes ?? this.remindMinutes,
      strongReminder: strongReminder ?? this.strongReminder,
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
  ///
  /// ## 为什么要把「判断」也交给模型
  ///
  /// 用户要的是「说一句，AI 就把它安排好」，而不是「AI 拆完还得自己填一遍
  /// 优先级、提醒、强提醒」。所以这里不只让它拆标题和时间，还让它**替用户
  /// 做决定**：
  ///
  /// * 优先级按「这件事错过会怎样」分；
  /// * 强提醒只给那种「错过了真会出事」的（全屏弹窗很打扰，用滥了就等于没有）；
  /// * 提前多少分钟提醒按两件事定：事情有多要紧、要不要留准备时间——
  ///   「记得提前两小时去机场」这句话里的两小时就该直接变成提醒提前量。
  ///
  /// 规则写得越具体，模型的行为越可预期；用户也可以在验收页里改回来。
  static const String _systemPrompt = '''
You turn a spoken sentence, a photo, or a screenshot into a todo list.
Reply with a JSON array only. No prose, no Markdown fences, no code blocks.
Every element is an object with exactly these fields:
- "title": string, required. The task itself, without time words, tags or priority words.
- "due": string or null. Local time in ISO 8601 without timezone, e.g. "2026-11-17T09:30:00".
- "dueText": string or null. The original wording of the time, kept for fallback parsing.
- "dueEnd": string or null. End time in the same ISO 8601 format, only when the task spans a period (meeting, class, trip).
- "priority": "high" | "medium" | "low" | "none".
- "tags": array of strings, [] when there are none.
- "notes": string or null. Extra details worth keeping.
- "repeat": "none" | "daily" | "weekdays" | "weekly" | "monthly" | "yearly".
- "remindMinutes": integer, minutes before the due time; 0 means on time, -1 means no reminder.
- "strongReminder": boolean, true only for a full-screen alert.

Judge the task, do not just transcribe it:
- priority follows how much it matters. "high" when missing it causes real damage
  (deadline, health, money, a person waiting on you); "medium" for ordinary errands
  and appointments; "low" for optional chores; "none" when the user said nothing about it.
- strongReminder is true only when the task is time-critical and costly to miss:
  medical appointments, exams, flights, picking up someone at the airport,
  payment deadlines, alarms, anything where being late has real consequences.
  Never set it for chores, shopping or anything the user can still do later today.
- remindMinutes scales with both importance and needed preparation:
  0 for "do it right now"; 10 for routine appointments; 30 when you need to get ready;
  60 for an hour of preparation; 1440 for the day before.
  If the user says how early to be there ("be at the airport two hours early",
  "leave half an hour early"), use exactly that number of minutes.
  When the task has no time at all, use 0.
Use the same language as the user's input for "title" and "notes".
If the input contains several separate things to do, return one element for each.
''';

  /// 系统语言对应的输出语言要求。不同地区用户说中文/日文/西语时，任务字段
  /// 也应该落在同一门语言里，而不是跟着模型默认英文走。
  static String _languageInstruction(String? locale) {
    switch (locale) {
      case 'zhHans':
        return 'Output language: Simplified Chinese. Write title, notes and tags in Simplified Chinese; keep dueText in the user\'s original language.';
      case 'zhHant':
        return 'Output language: Traditional Chinese. Write title, notes and tags in Traditional Chinese; keep dueText in the user\'s original language.';
      case 'ja':
        return 'Output language: Japanese. Write title, notes and tags in Japanese; keep dueText in the user\'s original language.';
      case 'es':
        return 'Output language: Spanish. Write title, notes and tags in Spanish; keep dueText in the user\'s original language.';
      case 'fr':
        return 'Output language: French. Write title, notes and tags in French; keep dueText in the user\'s original language.';
      case 'de':
        return 'Output language: German. Write title, notes and tags in German; keep dueText in the user\'s original language.';
      case 'en':
        return 'Output language: English. Write title, notes and tags in English; keep dueText in the user\'s original language.';
      default:
        return 'Use the same language as the user\'s input for title, notes and tags.';
    }
  }

  static String _promptFor({String? locale, required DateTime now}) {
    final weekday = const [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ][now.weekday - 1];
    final hour = now.hour.toString().padLeft(2, '0');
    final minute = now.minute.toString().padLeft(2, '0');
    final language = _languageInstruction(locale);
    return '''$_systemPrompt

Current local date and time: ${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} $hour:$minute ($weekday).
Resolve relative dates and times (today, tomorrow, next Monday, in two hours, tonight) against this local date and time.
For a task with a specific due time, set dueEnd as well. If the duration is not stated, use one hour after due. For an all-day or no-time task leave dueEnd null.
Do not leave priority, repeat, remindMinutes, strongReminder or dueEnd unset when the input gives a clue; infer the most reasonable value from what the user said. Repeat should be inferred from phrases such as every day, every weekday, every week, every month, every year. Strong reminder is only for genuinely critical events.
$language''';
  }

  /// 把内容交给 AI，换成一组任务草稿。
  ///
  /// [text] 是识别出来的文字（可以为空——只看图也行）；
  /// [attachments] 是照片或文件。
  static Future<List<AiTaskDraft>> extractTasks({
    required AiConfig config,
    required String text,
    List<AiAttachment> attachments = const [],
    http.Client? client,
    String? locale,
    DateTime? now,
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
        {
          'role': 'system',
          'content': _promptFor(locale: locale, now: now ?? DateTime.now()),
        },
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

  /// 把一段录音转成文字。
  ///
  /// 只有一条路会走到这里：**系统语音识别不可用**（很多国内机型没有识别引擎，
  /// `SpeechRecognizer` 建得起来但一开口就报 `ERROR_CLIENT`）。那就自己录一段
  /// 音频，发到用户填的那个接口的 `/audio/transcriptions`。
  ///
  /// 音频从这台手机直接发往用户自己的地址，作者仍然没有服务器。
  static Future<String> transcribe({
    required AiConfig config,
    required List<int> bytes,
    String mime = 'audio/m4a',
    String? languageTag,
    http.Client? client,
  }) async {
    if (!config.isConfigured) {
      throw const AiException('ai.error.notConfigured');
    }
    final uri = Uri.tryParse(config.audioEndpoint);
    if (uri == null || uri.toString().isEmpty) {
      throw const AiException('ai.error.notConfigured');
    }
    if (bytes.isEmpty) {
      throw const AiException('ai.error.emptyAudio');
    }

    final request = http.MultipartRequest('POST', uri)
      ..headers['Authorization'] = 'Bearer ${config.apiKey.trim()}'
      ..fields['model'] = config.transcribeModel.trim().isEmpty
          ? AiConfig.defaultTranscribeModel
          : config.transcribeModel.trim()
      ..fields['response_format'] = 'json';
    if (languageTag != null && languageTag.isNotEmpty) {
      request.fields['language'] = languageTag.split('-').first;
    }
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: mime.contains('wav') ? 'voice.wav' : 'voice.m4a',
      ),
    );

    final httpClient = client ?? http.Client();
    http.Response response;
    try {
      final streamed = await httpClient
          .send(request)
          .timeout(Duration(seconds: config.timeoutSeconds));
      response = await http.Response.fromStream(streamed);
    } on Object catch (error) {
      throw AiException('ai.error.network', detail: '$error');
    } finally {
      if (client == null) httpClient.close();
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      // 404 / 405 基本就是「这家服务没有音频转写这个接口」。把它和「密钥错」
      // 分开报：用户要做的下一步完全不同——换服务商，而不是去翻密钥。
      if (response.statusCode == 404 || response.statusCode == 405) {
        throw AiException(
          'ai.error.noAudioApi',
          detail: 'HTTP ${response.statusCode}: ${response.body}',
        );
      }
      if (response.statusCode == 400 || response.statusCode == 422) {
        throw AiException(
          'ai.error.badTranscribeModel',
          detail: 'HTTP ${response.statusCode}: ${response.body}',
        );
      }
      throw AiException(
        'ai.error.http',
        detail: 'HTTP ${response.statusCode}: ${response.body}',
      );
    }
    final text = _readTranscript(response.body);
    if (text == null || text.trim().isEmpty) {
      throw const AiException('ai.error.emptyTranscript');
    }
    return text.trim();
  }

  /// 从转写响应里取文字。
  ///
  /// 绝大多数服务回 `{"text": "..."}`；也有直接回纯文本的（`response_format=text`），
  /// 所以两条都认。
  static String? _readTranscript(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    if (!trimmed.startsWith('{')) return trimmed;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map && decoded['text'] is String) {
        return decoded['text'] as String;
      }
    } on FormatException {
      return trimmed;
    }
    return null;
  }

  /// 试一下接口通不通。返回 null 表示通了，否则返回一句给用户看的话。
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
    final dueEnd = _parseIso(_string(raw['dueEnd']));

    final tags = <String>[];
    final rawTags = raw['tags'];
    if (rawTags is List) {
      for (final tag in rawTags) {
        final text = _string(tag).trim();
        if (text.isNotEmpty) tags.add(text);
      }
    }

    final priority = _priority(_string(raw['priority']));
    final lead =
        _leadMinutes(raw['remindMinutes'], priority: priority, dueAt: dueAt);

    return AiTaskDraft(
      title: title,
      dueAt: dueAt,
      dueText: dueText.isEmpty ? null : dueText,
      dueEnd: dueEnd,
      priority: priority,
      tags: tags,
      notes: _string(raw['notes']).trim().isEmpty
          ? null
          : _string(raw['notes']).trim(),
      repeat: _repeat(_string(raw['repeat'])),
      remindMinutes: lead,
      strongReminder: _bool(raw['strongReminder']),
    );
  }

  /// 提前多少分钟提醒。
  ///
  /// 模型自己会按事情的关键程度给一个数（「要准备一小时」就给 60），那个数
  /// 优先用模型的。但模型经常偷懒——尤其是「就医」这种明显该提前的场合，
  /// 它会图省事给 0。这里再兜一层：**模型给 0、但事情是重要且有确定时间的，
  /// 就按优先级补一个**（高 30 分钟、中 10 分钟）。
  ///
  /// 这一步不依赖语言，判断依据只有「优先级」和「有没有时间」，所以中英文
  /// 表现一致。
  static int _leadMinutes(
    Object? raw, {
    required Priority priority,
    required DateTime? dueAt,
  }) {
    final given = _int(raw);
    if (given > 0) {
      // 再离谱也别超过一周：提醒提前一周没有意义，只是让提醒排在很早以前。
      return given.clamp(0, 60 * 24 * 7);
    }
    if (given < 0) return -1;
    if (dueAt == null) return 0;
    return switch (priority) {
      Priority.high => 30,
      Priority.medium => 10,
      Priority.low => 0,
      Priority.none => 0,
    };
  }

  /// 模型给的是 true / false / "true" 都认；没有就当没有。
  static bool _bool(Object? value) {
    if (value is bool) return value;
    final text = _string(value).trim().toLowerCase();
    return text == 'true' || text == 'yes' || text == '1';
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

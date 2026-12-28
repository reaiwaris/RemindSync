/// AI 智能录入：拆解、配置、验收。
///
/// 三条底线，测试就是守着它们：
///  1. **模型不听话也要能救回来**：带 Markdown 围栏、前后多说两句、少给字段
///     ——能救就救，救不回来才报错，而不是界面崩在半路。
///  2. **AI 不直接落库**：拆出来的东西必须先过验收页，用户勾过、改过才算数。
///  3. **密钥不跟网盘走**：API 密钥只留在本机，同步快照里不能出现它。
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:remindsync/data/ai_client.dart';
import 'package:remindsync/data/ai_config.dart';
import 'package:remindsync/data/appearance_sync.dart';
import 'package:remindsync/data/audio_recorder.dart';
import 'package:remindsync/data/file_bridge.dart';
import 'package:remindsync/data/link_reader.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/speech_bridge.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/ai_capture_sheet.dart';
import 'package:remindsync/ui/ai_review_sheet.dart';

void main() {
  group('AI 拆解', () {
    test('规规矩矩的 JSON 数组能拆成草稿', () {
      final drafts = AiClient.parseAiTasks('''
[{"title":"交周报","due":"2026-11-17T09:30:00","priority":"high","tags":["工作"],"notes":"周五前","repeat":"weekly","remindMinutes":10}]
''');
      expect(drafts, hasLength(1));
      final draft = drafts.first;
      expect(draft.title, '交周报');
      expect(draft.dueAt, DateTime(2026, 11, 17, 9, 30));
      expect(draft.priority, Priority.high);
      expect(draft.tags, ['工作']);
      expect(draft.notes, '周五前');
      expect(draft.repeat, RepeatRule.weekly);
      expect(draft.remindMinutes, 10);
    });

    test('带 ```json 围栏也能拆', () {
      final drafts = AiClient.parseAiTasks('''
```json
[{"title":"买牛奶"}]
```
''');
      expect(drafts.single.title, '买牛奶');
    });

    test('前后有多余的话，也能把数组抠出来', () {
      final drafts = AiClient.parseAiTasks('''
好的，这是清单：
[{"title":"寄快递"}]
希望对你有帮助。
''');
      expect(drafts.single.title, '寄快递');
    });

    test('字段缺了就用默认值，标题空的那条丢掉', () {
      final drafts = AiClient.parseAiTasks('''
[{"title":"买牛奶"},{"title":"  "},{"note":"没标题"}]
''');
      expect(drafts, hasLength(1));
      expect(drafts.single.title, '买牛奶');
      expect(drafts.single.dueAt, isNull);
      expect(drafts.single.priority, Priority.none);
      expect(drafts.single.tags, isEmpty);
    });

    test('给不出确定时间，但给了原话时，本地再解析一次', () {
      final drafts = AiClient.parseAiTasks('''
[{"title":"交周报","dueText":"明天下午三点"}]
''');
      final due = drafts.single.dueAt;
      expect(due, isNotNull);
      expect(due!.day, DateTime.now().add(const Duration(days: 1)).day);
      expect(due.hour, 15);
    });

    test('优先级和重复规则认英文小写', () {
      final drafts = AiClient.parseAiTasks('''
[{"title":"a","priority":"MEDIUM","repeat":"Daily"},{"title":"b","priority":"low","repeat":"yearly"}]
''');
      expect(drafts[0].priority, Priority.medium);
      expect(drafts[0].repeat, RepeatRule.daily);
      expect(drafts[1].priority, Priority.low);
      expect(drafts[1].repeat, RepeatRule.yearly);
    });

    test('模型判断错了关键程度时，本地按优先级补一个提前量', () {
      // 模型偷懒给了 0，但这件事是高优先级、又有确定时间：不能真按「准点提醒」。
      final drafts = AiClient.parseAiTasks('''
[{"title":"去医院复查","due":"2026-11-17T09:30:00","priority":"high","remindMinutes":0}]
''');
      expect(drafts.single.remindMinutes, 30);
      // 中优先级给 10 分钟。
      final medium = AiClient.parseAiTasks('''
[{"title":"交周报","due":"2026-11-17T09:30:00","priority":"medium","remindMinutes":0}]
''');
      expect(medium.single.remindMinutes, 10);
      // 没有时间就没什么可提前的。
      final noTime = AiClient.parseAiTasks('''
[{"title":"买点菜","priority":"high","remindMinutes":0}]
''');
      expect(noTime.single.remindMinutes, 0);
    });

    test('模型给了提前量就照用，但离谱的会被挡住', () {
      final drafts = AiClient.parseAiTasks('''
[{"title":"赶飞机","due":"2026-11-17T09:30:00","remindMinutes":120}]
''');
      expect(drafts.single.remindMinutes, 120);
      // 一周以上没有意义：提醒排在太早以前，用户只会觉得莫名其妙。
      final crazy = AiClient.parseAiTasks('''
[{"title":"x","due":"2026-11-17T09:30:00","remindMinutes":999999}]
''');
      expect(crazy.single.remindMinutes, 60 * 24 * 7);
    });

    test('强提醒和结束时间都能拆出来', () {
      final drafts = AiClient.parseAiTasks('''
[{"title":"牙医复诊","due":"2026-11-17T09:30:00","dueEnd":"2026-11-17T10:00:00","strongReminder":true}]
''');
      expect(drafts.single.strongReminder, isTrue);
      expect(drafts.single.dueEnd, DateTime(2026, 11, 17, 10));
      // 没给就是不要强提醒。
      final plain = AiClient.parseAiTasks('[{"title":"买牛奶"}]');
      expect(plain.single.strongReminder, isFalse);
      expect(plain.single.dueEnd, isNull);
    });

    test('完全看不懂时抛「格式不对」', () {
      expect(
        () => AiClient.parseAiTasks('今天天气不错'),
        throwsA(
          isA<AiException>()
              .having((e) => e.messageKey, 'messageKey', 'ai.error.badFormat'),
        ),
      );
    });

    test('空数组抛「没识别出任务」', () {
      expect(
        () => AiClient.parseAiTasks('[]'),
        throwsA(
          isA<AiException>().having(
              (e) => e.messageKey, 'messageKey', 'ai.error.emptyResult'),
        ),
      );
    });
  });

  group('AI 接口', () {
    test('提示词带上系统语言和当前本地日期', () async {
      String? systemPrompt;
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final messages = body['messages'] as List<dynamic>;
        systemPrompt =
            (messages.first as Map<String, dynamic>)['content'] as String?;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': '[{"title":"歯医者"}]',
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      await AiClient.extractTasks(
        config: const AiConfig(
          enabled: true,
          baseUrl: 'https://example.com/v1',
          apiKey: 'secret',
          model: 'gpt-4o-mini',
        ),
        text: '明日歯医者',
        locale: 'ja',
        now: DateTime(2026, 12, 28, 13, 45),
        client: client,
      );
      expect(systemPrompt, contains('Output language: Japanese'));
      expect(systemPrompt, contains('2026-12-28 13:45'));
    });

    test('模型答对了，就拆得出草稿', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/v1/chat/completions');
        expect(request.headers['Authorization'], 'Bearer secret');
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': '[{"title":"买牛奶","priority":"low"}]',
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final drafts = await AiClient.extractTasks(
        config: const AiConfig(
          enabled: true,
          baseUrl: 'https://example.com/v1',
          apiKey: 'secret',
          model: 'gpt-4o-mini',
        ),
        text: '明天记得买牛奶',
        client: client,
      );
      expect(drafts.single.title, '买牛奶');
      expect(drafts.single.priority, Priority.low);
    });

    test('接口报错时抛「接口返回错误」，技术细节只进 detail', () async {
      final client = MockClient((_) async => http.Response('nope', 401));
      try {
        await AiClient.extractTasks(
          config: const AiConfig(
            enabled: true,
            baseUrl: 'https://example.com/v1',
            apiKey: 'secret',
            model: 'gpt-4o-mini',
          ),
          text: 'x',
          client: client,
        );
        fail('应该抛异常');
      } on AiException catch (error) {
        expect(error.messageKey, 'ai.error.http');
        expect(error.detail, contains('401'));
      }
    });

    test('没配置好就不该发请求', () async {
      var called = false;
      final client = MockClient((_) async {
        called = true;
        return http.Response('{}', 200);
      });
      await expectLater(
        AiClient.extractTasks(
          config: const AiConfig(),
          text: 'x',
          client: client,
        ),
        throwsA(
          isA<AiException>().having(
              (e) => e.messageKey, 'messageKey', 'ai.error.notConfigured'),
        ),
      );
      expect(called, isFalse);
    });

    test('测试连接：通就返回 null，不通给一句话', () async {
      final ok = MockClient((_) async => http.Response('{}', 200));
      expect(
        await AiClient.testConnection(
          const AiConfig(
            enabled: true,
            baseUrl: 'https://example.com/v1',
            apiKey: 'k',
            model: 'm',
          ),
          client: ok,
        ),
        isNull,
      );
      // 没填齐就不该去发请求。
      expect(
        await AiClient.testConnection(const AiConfig()),
        'ai.error.notConfigured',
      );
      final bad = MockClient((_) async => http.Response('nope', 401));
      expect(
        await AiClient.testConnection(
          const AiConfig(
            enabled: true,
            baseUrl: 'https://example.com/v1',
            apiKey: 'k',
            model: 'm',
          ),
          client: bad,
        ),
        'ai.error.http',
      );
    });
  });

  group('语音转写（系统识别不可用时的后路）', () {
    test('发到 /audio/transcriptions，读回 text 字段', () async {
      late http.BaseRequest seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({'text': '明天下午三点交周报'}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final text = await AiClient.transcribe(
        config: const AiConfig(
          enabled: true,
          baseUrl: 'https://example.com/v1',
          apiKey: 'secret',
          model: 'gpt-4o-mini',
          transcribeModel: 'whisper-1',
        ),
        bytes: List<int>.filled(2048, 7),
        languageTag: 'zh-CN',
        client: client,
      );
      expect(text, '明天下午三点交周报');
      expect(seen.url.path, '/v1/audio/transcriptions');
      expect(seen.headers['Authorization'], 'Bearer secret');
    });

    test('接口报错时抛「接口返回错误」', () async {
      final client = MockClient((_) async => http.Response('nope', 401));
      await expectLater(
        AiClient.transcribe(
          config: const AiConfig(
            enabled: true,
            baseUrl: 'https://example.com/v1',
            apiKey: 'k',
            model: 'm',
          ),
          bytes: List<int>.filled(2048, 7),
          client: client,
        ),
        throwsA(isA<AiException>()
            .having((e) => e.messageKey, 'messageKey', 'ai.error.http')),
      );
    });

    test('返回里没有文字时说「没听清」', () async {
      final client = MockClient(
        (_) async => http.Response(jsonEncode({'text': '  '}), 200),
      );
      await expectLater(
        AiClient.transcribe(
          config: const AiConfig(
            enabled: true,
            baseUrl: 'https://example.com/v1',
            apiKey: 'k',
            model: 'm',
          ),
          bytes: List<int>.filled(2048, 7),
          client: client,
        ),
        throwsA(isA<AiException>().having(
            (e) => e.messageKey, 'messageKey', 'ai.error.emptyTranscript')),
      );
    });

    test('接口没有转写能力时，报的是「没有语音转写」而不是「密钥错」', () async {
      // 很多服务商（DeepSeek、Moonshot……）根本没有 /audio/transcriptions。
      // 报「接口返回错误，检查密钥和模型名」会把人带偏。
      final client = MockClient((_) async => http.Response('not found', 404));
      await expectLater(
        AiClient.transcribe(
          config: const AiConfig(
            enabled: true,
            baseUrl: 'https://example.com/v1',
            apiKey: 'k',
            model: 'm',
          ),
          bytes: List<int>.filled(2048, 7),
          client: client,
        ),
        throwsA(isA<AiException>()
            .having((e) => e.messageKey, 'messageKey', 'ai.error.noAudioApi')),
      );
    });

    test('接口不认这个转写模型时，单独报出来', () async {
      final client = MockClient((_) async => http.Response('bad model', 400));
      await expectLater(
        AiClient.transcribe(
          config: const AiConfig(
            enabled: true,
            baseUrl: 'https://example.com/v1',
            apiKey: 'k',
            model: 'm',
          ),
          bytes: List<int>.filled(2048, 7),
          client: client,
        ),
        throwsA(isA<AiException>().having(
            (e) => e.messageKey, 'messageKey', 'ai.error.badTranscribeModel')),
      );
    });

    test('没配好就不发请求', () async {
      await expectLater(
        AiClient.transcribe(
          config: const AiConfig(),
          bytes: List<int>.filled(2048, 7),
        ),
        throwsA(isA<AiException>().having(
            (e) => e.messageKey, 'messageKey', 'ai.error.notConfigured')),
      );
    });
  });

  group('AI 配置', () {
    test('开关、地址、密钥、模型都齐了才算配置好', () {
      const base = AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'm',
      );
      expect(base.isConfigured, isTrue);
      expect(base.copyWith(apiKey: '  ').isConfigured, isFalse);
      expect(base.copyWith(enabled: false).isConfigured, isFalse);
      expect(base.copyWith(model: '').isConfigured, isFalse);
    });

    test('地址末尾的斜杠不会拼出 //chat/completions', () {
      const config = AiConfig(baseUrl: 'https://example.com/v1/');
      expect(config.endpoint, 'https://example.com/v1/chat/completions');
      expect(
        const AiConfig(baseUrl: 'https://example.com/v1').endpoint,
        'https://example.com/v1/chat/completions',
      );
    });

    test('密钥打码只露头尾', () {
      expect(const AiConfig(apiKey: '').maskedApiKey, '');
      expect(const AiConfig(apiKey: 'short').maskedApiKey, '••••');
      expect(
        const AiConfig(apiKey: 'sk-1234567890abcdef').maskedApiKey,
        'sk-1••••••cdef',
      );
    });

    test('存进去能读回来', () async {
      final memory = <String, String>{};
      PrefsBackend.useDatabase(
        read: (key) async => memory[key],
        write: (key, value) async => memory[key] = value,
      );
      const config = AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'sk-secret',
        model: 'gpt-4o-mini',
        visionModel: 'gpt-4o',
      );
      await AiConfig.save(config);
      // 模拟重启：内存里的当前值先冲掉，再从存储读。
      AiConfig.current = const AiConfig();
      final loaded = await AiConfig.load();
      expect(loaded.enabled, isTrue);
      expect(loaded.baseUrl, 'https://example.com/v1');
      expect(loaded.apiKey, 'sk-secret');
      expect(loaded.model, 'gpt-4o-mini');
      expect(loaded.visionModel, 'gpt-4o');
    });

    test('密钥不跟着网盘同步走', () {
      // 同步只搬外观那几个数字，API 密钥不该出现在快照里。
      final snapshot = AppearanceSync.snapshot();
      expect(snapshot.keys, isNot(contains('ai_api_key')));
      expect(snapshot.keys.any((key) => key.startsWith('ai_')), isFalse);
      expect(
        jsonEncode(snapshot).contains('sk-'),
        isFalse,
        reason: '密钥一旦进了同步文档，就会躺在网盘里',
      );
    });
  });

  group('「+」的两种走法', () {
    test('默认是手动输入', () async {
      final memory = <String, String>{};
      PrefsBackend.useDatabase(
        read: (key) async => memory[key],
        write: (key, value) async => memory[key] = value,
      );
      expect(await AppPrefs.loadAddMode(), AddMode.manual);
    });

    test('切成 AI 之后能读回来', () async {
      final memory = <String, String>{};
      PrefsBackend.useDatabase(
        read: (key) async => memory[key],
        write: (key, value) async => memory[key] = value,
      );
      await AppPrefs.setAddMode(AddMode.ai);
      expect(memory['add_mode'], 'ai');
      // 模拟重启。
      AppPrefs.addMode = AddMode.manual;
      expect(await AppPrefs.loadAddMode(), AddMode.ai);
    });
  });

  group('选文件', () {
    test('图片看 mime，文本看后缀', () {
      expect(
        const PickedFile(
          name: 'calendar.ics',
          mime: 'application/octet-stream',
          bytes: [1],
        ).isCalendar,
        isTrue,
      );
      expect(
        const PickedFile(
          name: 'calendar.json',
          mime: 'application/json',
          bytes: [1],
        ).isCalendar,
        isFalse,
      );
      expect(
        const PickedFile(name: 'a.png', mime: 'image/png', bytes: [1]).isImage,
        isTrue,
      );
      expect(
        const PickedFile(name: 'a.txt', mime: 'text/plain', bytes: [1]).isText,
        isTrue,
      );
      // 有的应用给 .md / .csv 的类型是空的或者 octet-stream。
      expect(
        const PickedFile(
          name: 'list.md',
          mime: 'application/octet-stream',
          bytes: [1],
        ).isText,
        isTrue,
      );
      expect(
        const PickedFile(name: 'a.pdf', mime: 'application/pdf', bytes: [1])
            .isText,
        isFalse,
      );
    });

    test('文本读得出来，坏字节也不至于整份失败', () {
      expect(
        const PickedFile(name: 'a.txt', mime: 'text/plain', bytes: [104, 105])
            .asText,
        'hi',
      );
      expect(
        const PickedFile(name: 'a.txt', mime: 'text/plain', bytes: [0xff, 0xfe])
            .asText,
        isNotNull,
      );
    });
  });

  group('验收页', () {
    /// 打开验收页，返回用户确认后的草稿（取消返回 null）。
    Future<List<AiTaskDraft>?> openReview(
      WidgetTester tester, {
      required List<AiTaskDraft> drafts,
    }) async {
      List<AiTaskDraft>? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showAiReviewSheet(context, drafts: drafts);
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      return result;
    }

    List<AiTaskDraft> sample() => const [
          AiTaskDraft(title: '交周报', priority: Priority.high),
          AiTaskDraft(title: '买牛奶'),
        ];

    testWidgets('默认全勾：AI 拆得对的时候，用户想的是「少一条」', (tester) async {
      await openReview(tester, drafts: sample());
      expect(find.text('AI 识别出 2 条'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '添加 2 条'), findsOneWidget);
    });

    testWidgets('取消勾选一条，底下那个数跟着减', (tester) async {
      await openReview(tester, drafts: sample());
      await tester.tap(find.byIcon(Icons.check_circle_rounded).first);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, '添加 1 条'), findsOneWidget);
    });

    testWidgets('全不选之后按钮禁用', (tester) async {
      await openReview(tester, drafts: sample());
      await tester.tap(find.text('全不选'));
      await tester.pumpAndSettle();
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '添加 0 条'),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('纸够高：至少半屏，按钮贴在最下面', (tester) async {
      await openReview(tester, drafts: sample());
      final screen =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      final sheet = tester.getRect(find.byType(AiReviewSheet));
      expect(
        sheet.height,
        greaterThanOrEqualTo(screen * 0.5 - 1),
        reason: '验收纸至少要占屏幕的一半',
      );
      // 按钮固定在最下面：不是跟着内容浮在中间。
      final button =
          tester.getRect(find.widgetWithText(FilledButton, '添加 2 条'));
      expect(
        sheet.bottom - button.bottom,
        lessThan(40),
        reason: '按钮要贴着纸的底部',
      );
    });

    testWidgets('内容再多也不越过顶部安全区', (tester) async {
      // 造一个有刘海的屏幕：状态栏占 120 物理像素。
      tester.view.viewPadding = const FakeViewPadding(top: 120);
      tester.view.padding = const FakeViewPadding(top: 120);
      addTearDown(() {
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });

      // 20 条，足够把纸撑到上限。
      await openReview(
        tester,
        drafts: List.generate(20, (i) => AiTaskDraft(title: '任务 $i')),
      );
      final dpr = tester.view.devicePixelRatio;
      final screen = tester.view.physicalSize.height / dpr;
      final safeTop = tester.view.padding.top / dpr;
      final sheet = tester.getRect(find.byType(AiReviewSheet));
      expect(
        sheet.top,
        greaterThanOrEqualTo(safeTop - 0.5),
        reason: '纸的上沿不能压到状态栏里',
      );
      expect(sheet.height, lessThanOrEqualTo(screen - safeTop + 0.5));
    });

    testWidgets('AI 判的强提醒和提前量都摆在明面上，点一下能改', (tester) async {
      List<AiTaskDraft>? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showAiReviewSheet(
                    context,
                    drafts: const [
                      AiTaskDraft(
                        title: '去医院复查',
                        priority: Priority.high,
                        remindMinutes: 60,
                        strongReminder: true,
                      ),
                    ],
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      // 提前一小时 + 强提醒，都看得见。
      expect(find.text('提前 1 小时'), findsOneWidget);
      expect(find.text('强提醒'), findsOneWidget);
      // 强提醒可以关掉——全屏通知太打扰，得让人能反悔。
      await tester.tap(find.text('强提醒'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '添加 1 条'));
      await tester.pumpAndSettle();
      expect(result!.single.strongReminder, isFalse);
      expect(result!.single.remindMinutes, 60);
    });

    testWidgets('验收页给有开始时间的草稿补上默认一小时截止时间', (tester) async {
      final due = DateTime(2026, 12, 28, 9);
      List<AiTaskDraft>? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showAiReviewSheet(
                    context,
                    drafts: [AiTaskDraft(title: '开会', dueAt: due)],
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('开始'), findsOneWidget);
      expect(find.text('截止'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '添加 1 条'));
      await tester.pumpAndSettle();
      expect(result!.single.dueEnd, due.add(const Duration(hours: 1)));
    });

    testWidgets('验收页可以手动改提醒提前量和重复', (tester) async {
      List<AiTaskDraft>? result;
      final due = DateTime(2026, 12, 28, 9);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showAiReviewSheet(
                    context,
                    drafts: [
                      AiTaskDraft(
                        title: '交周报',
                        dueAt: due,
                        remindMinutes: 60,
                        repeat: RepeatRule.weekly,
                      ),
                    ],
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('提前 1 小时').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('提前 5 分钟').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('每周').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('每天').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '添加 1 条'));
      await tester.pumpAndSettle();
      expect(result!.single.remindMinutes, 5);
      expect(result!.single.repeat, RepeatRule.daily);
    });

    testWidgets('确认后交回勾上的那些条', (tester) async {
      List<AiTaskDraft>? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showAiReviewSheet(context, drafts: sample());
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.check_circle_rounded).first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '添加 1 条'));
      await tester.pumpAndSettle();
      expect(result, hasLength(1));
      // 勾掉的是第一条（交周报），留下的自然是第二条。
      expect(result!.single.title, '买牛奶');
    });
  });

  group('草稿本身', () {
    test('copyWith 改标题不改时间，清时间要显式说', () {
      final draft = AiTaskDraft(
        title: '交周报',
        dueAt: DateTime(2026, 11, 17, 9, 30),
      );
      expect(draft.copyWith(title: '写周报').title, '写周报');
      expect(draft.copyWith(title: '写周报').dueAt, isNotNull);
      expect(draft.copyWith(clearDueAt: true).dueAt, isNull);
    });
  });

  group('采集面板', () {
    /// 把原生那一侧假装出来：可用性、权限、start/stop 都记下调用。
    List<String> calls = <String>[];

    void mockSpeech({bool available = true, bool startReturns = true}) {
      calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SpeechBridge.channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'isAvailable':
            return available;
          case 'hasPermission':
            return true;
          case 'start':
            return startReturns;
          default:
            return null;
        }
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SpeechBridge.channel, null);
      });
    }

    /// 原生把一个事件推给 Dart（partial / final / error…）。
    Future<void> pushSpeech(String method,
        {String text = '', String code = ''}) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        SpeechBridge.channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, {'text': text, 'code': code}),
        ),
        (ByteData? _) {},
      );
    }

    /// 打开采集面板。注意：波形动画一直在跑，不能用 pumpAndSettle（它会等到天荒地老）。
    Future<void> openCapture(
      WidgetTester tester, {
      Future<List<AiTaskDraft>> Function(
        String text,
        List<AiAttachment> attachments,
      )? onRecognize,
      Future<LinkContent> Function(String url)? onReadLink,
    }) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showAiCaptureSheet(
                  context,
                  onRecognize: onRecognize ??
                      (text, attachments) async => const <AiTaskDraft>[],
                  onReadLink: onReadLink,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    /// 打开右上角「⋯」菜单并点某一项。
    ///
    /// 图片 / 拍照 / 文件 / 链接 现在都收在这个菜单里：它们只有 AI 才做得到，
    /// 不该在面板上和白底输入区抢位置。
    Future<void> pickFromMenu(WidgetTester tester, String label) async {
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      // 菜单是弹出动画：多推几帧，别用 pumpAndSettle（波形一直在动）。
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.tap(find.text(label).last);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    testWidgets('打开面板就开始录，不用点任何按钮', (tester) async {
      mockSpeech();
      await openCapture(tester);
      expect(calls, contains('start'));
      // 没有圆钮，只有一行状态和波形。
      expect(find.byIcon(Icons.mic_rounded), findsNothing);
      expect(find.byIcon(Icons.stop_rounded), findsNothing);
      expect(find.text('正在听…'), findsOneWidget);
    });

    testWidgets('查询说没有服务，也照样先试着开录', (tester) async {
      // 有些国产 ROM 上 isAvailable 返回 false，但识别器其实建得起来。
      // 所以不能拿它提前否决：一律先试，真失败等原生报 unavailable。
      mockSpeech(available: false);
      await openCapture(tester);
      expect(calls, contains('start'));
    });

    testWidgets('原生说没有引擎、又没配 AI 时，说清现状', (tester) async {
      mockSpeech();
      await openCapture(tester);
      await pushSpeech('error', code: 'unavailable');
      await tester.pump();
      expect(find.text('正在听…'), findsNothing);
      expect(
        find.text('系统识别不可用，点这里录音转文字'),
        findsOneWidget,
      );
    });

    testWidgets('系统识别没了就自动改用录音转写', (tester) async {
      // 配好接口 → 有转写这条后路；系统一报 unavailable，应当立刻转成录音，
      // 而不是把语音区收掉让用户干瞪眼。
      AiConfig.current = const AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'm',
        transcribeModel: 'whisper-1',
      );
      addTearDown(() => AiConfig.current = const AiConfig());
      mockSpeech();
      final audioCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AudioRecorder.channel, (call) async {
        audioCalls.add(call.method);
        return call.method == 'start' ? true : null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(AudioRecorder.channel, null);
      });

      await openCapture(tester);
      await pushSpeech('error', code: 'unavailable');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(audioCalls, contains('start'));
      expect(find.text('正在录音，说完点这里'), findsOneWidget);
    });

    testWidgets('四个入口收在「⋯」里：照片、拍照、文件、链接', (tester) async {
      AiConfig.current = const AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'm',
      );
      addTearDown(() => AiConfig.current = const AiConfig());
      mockSpeech();
      await openCapture(tester);
      // 默认面板上看不到这四样：它们是「更多方式」，不该和白底输入区抢位置。
      expect(find.text('照片识别'), findsNothing);
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      for (final label in ['照片识别', '拍照识别', '文件识别', '复制链接']) {
        expect(find.text(label), findsOneWidget, reason: '菜单里缺少「$label」');
      }
    });

    testWidgets('没配 AI 就不画「⋯」', (tester) async {
      mockSpeech();
      await openCapture(tester);
      expect(find.byIcon(Icons.more_horiz_rounded), findsNothing);
    });

    testWidgets('说完话停一下就自动识别，不用点按钮', (tester) async {
      mockSpeech();
      AiConfig.current = const AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'm',
      );
      addTearDown(() => AiConfig.current = const AiConfig());
      var calls = 0;
      await openCapture(
        tester,
        onRecognize: (text, attachments) async {
          calls++;
          return const [AiTaskDraft(title: '买牛奶')];
        },
      );
      await pushSpeech('partial', text: '买牛奶');
      await tester.pump();
      // 还没到防抖窗口，不该发请求。
      await tester.pump(const Duration(milliseconds: 600));
      expect(calls, 0);
      // 停下来超过窗口了：自动识别。
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump();
      expect(calls, 1);
    });

    testWidgets('选完图片就自动识别，不用再点输入框', (tester) async {
      // 这条守的是一个真 bug：选图期间 _picking 为 true，_scheduleAuto 会被
      // 自己挡掉；如果只在选完之后调一次而没在 finally 里重排，用户必须
      // 再敲一下输入框才会触发识别。
      mockSpeech();
      AiConfig.current = const AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'm',
      );
      addTearDown(() => AiConfig.current = const AiConfig());
      var calls = 0;
      await openCapture(
        tester,
        onRecognize: (text, attachments) async {
          calls++;
          return const [AiTaskDraft(title: '看截图')];
        },
      );
      // 用文件通道塞一张图片：它和「照片识别」走的是同一条
      // `_picking = true … finally 重排防抖」的路径，正好验证这个 bug。
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(FileBridge.channel, (call) async {
        return <String, dynamic>{
          'name': 'shot.png',
          'mime': 'image/png',
          'bytes': base64Encode(const [137, 80, 78, 71, 1, 2, 3]),
        };
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(FileBridge.channel, null);
      });

      await pickFromMenu(tester, '文件识别');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // 还没到防抖窗口。
      expect(calls, 0);
      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pump();
      expect(calls, 1, reason: '选完文件应当自己触发识别，不该等用户再点输入框');
    });

    testWidgets('内容没变就不会重复发请求', (tester) async {
      mockSpeech();
      AiConfig.current = const AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'm',
      );
      addTearDown(() => AiConfig.current = const AiConfig());
      var calls = 0;
      await openCapture(
        tester,
        onRecognize: (text, attachments) async {
          calls++;
          throw const AiException('ai.error.network');
        },
      );
      await pushSpeech('partial', text: '买牛奶');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pump();
      expect(calls, 1);
      // 同样的内容再来一次（语音又吐了一遍同样的字）：不该重复发。
      await pushSpeech('partial', text: '买牛奶');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pump();
      expect(calls, 1);
    });

    testWidgets('识别结果是累积的，后来的换掉前一段而不是再追加', (tester) async {
      mockSpeech();
      await openCapture(tester);
      await pushSpeech('partial', text: '买牛');
      await tester.pump();
      await pushSpeech('partial', text: '买牛奶');
      await tester.pump();
      await pushSpeech('partial', text: '买牛奶和鸡蛋');
      await tester.pump();
      final editable = tester.widget<EditableText>(find.byType(EditableText));
      expect(editable.controller.text, '买牛奶和鸡蛋');
    });

    testWidgets('没听清不算失败，说完接着听', (tester) async {
      mockSpeech();
      await openCapture(tester);
      await pushSpeech('error', code: 'ERROR_NO_MATCH');
      await tester.pump();
      expect(
        find.text('没听清，再说一遍试试'),
        findsOneWidget,
      );
      // 过一会儿自动接着听。
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      expect(calls.where((c) => c == 'start').length, greaterThanOrEqualTo(2));
    });

    testWidgets('连不上网络说的是网络，不是笼统的「没成功」', (tester) async {
      mockSpeech();
      await openCapture(tester);
      await pushSpeech('error', code: 'ERROR_NETWORK');
      await tester.pump();
      expect(
        find.text('语音识别连不上网络，检查一下网络'),
        findsOneWidget,
      );
    });

    testWidgets('剪贴板是链接时，先把网页读下来再交给 AI', (tester) async {
      mockSpeech();
      AiConfig.current = const AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'm',
      );
      addTearDown(() => AiConfig.current = const AiConfig());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{
            'text': '会议通知 https://example.com/notice 记得看',
          };
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final readUrls = <String>[];
      String? sentText;
      await openCapture(
        tester,
        onReadLink: (url) async {
          readUrls.add(url);
          return const LinkContent(
            url: 'https://example.com/notice',
            title: '会议通知',
            text: '明天上午十点在二楼会议室开会。',
          );
        },
        onRecognize: (text, attachments) async {
          sentText = text;
          return const [AiTaskDraft(title: '开会')];
        },
      );
      await pickFromMenu(tester, '复制链接');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 关键：真的去读了那个网址，而不是把 URL 原样丢给模型。
      expect(readUrls, ['https://example.com/notice']);
      final editable = tester.widget<EditableText>(find.byType(EditableText));
      expect(editable.controller.text, contains('明天上午十点在二楼会议室开会'));
      expect(editable.controller.text, isNot(contains('https://')));

      // 停下来之后自动识别，交给 AI 的是**正文**。
      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pump();
      expect(sentText, isNotNull);
      expect(sentText, contains('明天上午十点在二楼会议室开会'));
      expect(sentText, isNot(contains('https://')));
    });

    testWidgets('链接读不出来时说清原因，不会把链接丢给 AI', (tester) async {
      AiConfig.current = const AiConfig(
        enabled: true,
        baseUrl: 'https://example.com/v1',
        apiKey: 'k',
        model: 'm',
      );
      addTearDown(() => AiConfig.current = const AiConfig());
      mockSpeech();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': 'https://example.com/broken'};
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await openCapture(
        tester,
        onReadLink: (url) async =>
            throw const LinkException('link.error.network'),
      );
      await pickFromMenu(tester, '复制链接');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('打不开这个链接，检查一下网络'), findsOneWidget);
      final editable = tester.widget<EditableText>(find.byType(EditableText));
      expect(editable.controller.text, isEmpty);
    });
  });

  tearDown(() {
    // 语言默认简体，测试里的中文文案才对得上。
    appLocale.value = AppLocale.zhHans;
  });
}

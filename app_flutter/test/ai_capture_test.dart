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
import 'package:remindsync/data/file_bridge.dart';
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
          isA<AiException>()
              .having((e) => e.messageKey, 'messageKey', 'ai.error.emptyResult'),
        ),
      );
    });
  });

  group('AI 接口', () {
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
          isA<AiException>()
              .having((e) => e.messageKey, 'messageKey', 'ai.error.notConfigured'),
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
        const PickedFile(name: 'a.png', mime: 'image/png', bytes: [1])
            .isImage,
        isTrue,
      );
      expect(
        const PickedFile(name: 'a.txt', mime: 'text/plain', bytes: [1])
            .isText,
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
    Future<void> pushSpeech(String method, {String text = '', String code = ''}) async {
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
    Future<void> openCapture(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showAiCaptureSheet(
                  context,
                  onRecognize: (text, attachments) async => const <AiTaskDraft>[],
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

    testWidgets('打开面板就开始录，不用再点一下大圆钮', (tester) async {
      mockSpeech();
      await openCapture(tester);
      expect(calls, contains('isAvailable'));
      expect(calls, contains('start'));
      // 录音中：按钮从麦克风变成停止。
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
      expect(find.byIcon(Icons.mic_rounded), findsNothing);
    });

    testWidgets('设备没有语音服务时就不画录音入口', (tester) async {
      mockSpeech(available: false);
      await openCapture(tester);
      expect(calls, isNot(contains('start')));
      expect(find.byIcon(Icons.mic_rounded), findsNothing);
      expect(
        find.text('这台设备没有可用的语音识别服务，可以直接打字或选图片。'),
        findsOneWidget,
      );
    });

    testWidgets('只留「选图片」和「选文件」两个按钮', (tester) async {
      mockSpeech();
      await openCapture(tester);
      expect(find.text('选图片'), findsOneWidget);
      expect(find.text('选文件'), findsOneWidget);
      expect(find.text('拍照'), findsNothing);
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
  });

  tearDown(() {
    // 语言默认简体，测试里的中文文案才对得上。
    appLocale.value = AppLocale.zhHans;
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../data/ai_client.dart';
import '../data/ai_config.dart';
import '../data/audio_recorder.dart';
import '../data/file_bridge.dart';
import '../data/link_reader.dart';
import '../data/platform_caps.dart';
import '../data/speech_bridge.dart';
import '../l10n/app_locale.dart';
import '../model/task.dart';
import '../voice/quick_parse.dart';
import 'background.dart';
import 'ai_skeleton.dart';
import 'haptics.dart';
import 'spring_sheet.dart';
import 'theme.dart';
import 'wave_form.dart';

/// 「AI 智能录入」的那张纸：说一段、拍张照、丢个文件，AI 拆成清单。
///
/// 四路输入可以混着来：一边说一边补一张截图，最后一起交给 AI。
/// 识别结果**不会直接进清单**——上层会先弹一张验收页，用户逐条看过、
/// 改过、勾掉不要的，才真正落库。
///
/// ## 不用点按钮
///
/// 这里**没有**「识别成清单」那个按钮：内容一停下来（停手打字或说完一句），
/// 就自动把内容送去识别（见 [_autoDelay]）。用户要做的只有「说」和「看」，
/// 多一个按钮就多一次犹豫——按下去之前总会想「我再改一个字」。
class AiCaptureSheet extends StatefulWidget {
  const AiCaptureSheet({
    super.key,
    required this.onRecognize,
    this.onOpenSettings,
    this.onReadLink = LinkReader.read,
  });

  /// 去 AI 那边把内容拆成任务草稿。抛异常时界面显示一句人话。
  final Future<List<AiTaskDraft>> Function(
    String text,
    List<AiAttachment> attachments,
  ) onRecognize;

  /// 「还没配置 AI」时给一个跳设置的入口。
  final VoidCallback? onOpenSettings;

  /// 读一个网页链接，返回可交给模型的正文。
  ///
  /// 默认就是 [LinkReader.read]；留出参数是为了测试能塞一个假的进来，
  /// 不必真的去访问网络。
  final Future<LinkContent> Function(String url) onReadLink;

  @override
  State<AiCaptureSheet> createState() => _AiCaptureSheetState();
}

class _AiCaptureSheetState extends State<AiCaptureSheet> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// 正在听（系统识别）。
  bool _listening = false;

  /// 系统识别彻底不可用：改成录音 + AI 转写。
  bool _available = true;

  /// 正在录音（给 AI 转写用）。
  bool _recording = false;

  /// 正在把录音送去转写。
  bool _transcribing = false;

  /// 这次是不是本机（离线）识别。
  bool _onDevice = false;

  /// 已经选好的附件（只放图片；文本文件会拼进文字里）。
  final List<AiAttachment> _attachments = <AiAttachment>[];

  /// 附件的名字，界面上显示用。
  final List<String> _attachmentNames = <String>[];

  /// 语音识别里拼进来的文字（文件内容也拼在这里）。
  String _spoken = '';

  bool _busy = false;
  String? _error;

  /// 正在下载剪贴板里那条链接的正文。
  ///
  /// 单独一个标志，不并进 [_busy]：读链接和「AI 正在拆」是两件事，界面要
  /// 分别说清在等什么。读完了才轮到 AI。
  bool _readingLink = false;

  Function()? _unsubscribe;

  // —— 语音文字怎么进输入框 ——

  /// 语音那一段在输入框里的区间 [start, end)。
  ///
  /// 系统给的 partial 是**累积**的（「买牛」→「买牛奶」→「买牛奶和鸡蛋」），
  /// 直接往框里追加会把每一版都留在里面，攒成一堆重复的字。所以这里记住
  /// 区间，后来的结果把这一段**换掉**，而不是再追加一段。
  int _voiceStart = -1;
  int _voiceEnd = -1;

  /// 用户自己改过识别出来的那段之后，就不再自动覆盖：改过了就算他的。
  bool _voiceFrozen = false;

  /// 程序化改文本时，别把 onChanged 当成「用户打字」。
  bool _suppressTextChange = false;

  /// 上一版文本，用来算出用户这次改了哪一段。
  String _lastText = '';

  /// 说话强度（0~1），喂给波形动画。
  double _level = 0;

  /// 强度衰减用的计时器：说完一段之后波形要慢慢落下去。
  Timer? _decay;

  // —— 自动识别 ——

  /// 内容停下来多久就送去识别。
  ///
  /// 这个窗口要够长，长过「说完一句话之后系统还会再吐一两个 partial」这段
  /// 时间：不然会对着一句半话连发三次请求。1.2 秒是个体感上「说完了」的
  /// 停顿，打字的人也不会在 1.2 秒内一个字都不动。
  static const Duration _autoDelay = Duration(milliseconds: 1200);

  /// 自动识别的定时器。内容一变就重排。
  Timer? _auto;

  /// 上一次发请求时内容的签名（文字 + 附件数）。
  ///
  /// 同样的内容不重复发：识别失败时不至于一直重试，用户改了点什么才重来。
  String? _lastSignature;

  /// 正在挑文件/拍照：这时候不该发请求（相机都还没打开呢）。
  bool _picking = false;

  /// 上一次识别没成功：给一个「重新识别」的出口。
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (PlatformCaps.supportsSpeechRecognition) {
      _unsubscribe = SpeechBridge.listen(_onSpeechEvent);
      _prepareSpeech();
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    _decay?.cancel();
    _auto?.cancel();
    _text.dispose();
    _focus.dispose();
    // 面板关了就别占着麦克风。
    SpeechBridge.cancel();
    AudioRecorder.cancel();
    super.dispose();
  }

  /// 有没有「录音 → AI 转写」这条后路。
  bool get _canTranscribe =>
      PlatformCaps.supportsAudioRecording && AiConfig.current.canTranscribe;

  /// 进面板就开始。
  ///
  /// 顺序是：**先让系统识别**（免费、离线、最快），它当场报「没有引擎」时再
  /// 退到自己录音 + 用户接口转写。之所以不先问 `isRecognitionAvailable`：那个
  /// 查询在很多国产 ROM 上会误报 false，而有些机型即使报 false 也能识别。
  Future<void> _prepareSpeech() async {
    await _startListening();
  }

  /// 开始识别。
  Future<void> _startListening() async {
    setState(() {
      _error = null;
      _spoken = '';
    });
    await SpeechBridge.start(languageTag: _languageTag());
    if (!mounted) return;
    // 原生返回 false 多半是「麦克风权限弹窗刚弹出去，结果还没回来」。
    // 这时候先按「在听」处理，等原生把 permissionDenied 或者 ready 推过来
    // 再纠正——否则用户会看到一句「需要麦克风权限」，其实权限已经给了。
    setState(() => _listening = true);
    _startDecay();
  }

  void _stopListening() {
    SpeechBridge.stop();
    if (mounted) {
      setState(() => _listening = false);
    }
    _stopDecay();
  }

  void _startDecay() {
    _decay?.cancel();
    _decay = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted) return;
      if (_level <= 0.02) return;
      setState(() => _level = (_level - 0.09).clamp(0.0, 1.0));
    });
  }

  void _stopDecay() {
    _decay?.cancel();
    _decay = null;
  }

  void _onSpeechEvent(SpeechEvent event) {
    if (!mounted) return;
    switch (event.type) {
      case 'ready':
        setState(() {
          _onDevice = event.text == 'onDevice';
          _error = null;
          _listening = true;
        });
      case 'partial':
        final grew = event.text.length - _spoken.length;
        setState(() {
          _spoken = event.text;
          _level = (_level + 0.25 + grew * 0.06).clamp(0.0, 1.0);
          _syncText();
        });
        // partial 也在改内容：重排自动识别，免得在半句话上就发请求。
        _scheduleAuto();
      case 'final':
        setState(() {
          _spoken = event.text;
          _listening = false;
          _level = 0.15;
          _syncText();
        });
        _stopDecay();
        _scheduleAuto();
      case 'permissionDenied':
        setState(() {
          _listening = false;
          _level = 0;
          _error = tr('需要麦克风权限');
        });
        _stopDecay();
      case 'error':
        // 「unavailable」不是一次识别失败，是这台设备根本没有识别引擎。
        // 这时候如果有 AI 转写这条后路，就直接切过去继续听——用户说的是
        // 「我要把话变成字」，不该因为系统少个组件就卡住。
        if (event.code == 'unavailable' && _canTranscribe) {
          setState(() {
            _available = false;
            _listening = false;
            _level = 0;
            _error = null;
          });
          _stopDecay();
          _startRecording();
          return;
        }
        final missing = event.code == 'unavailable';
        setState(() {
          _listening = false;
          _level = 0;
          if (missing) _available = false;
          _error = missing ? null : _messageForCode(event.code);
        });
        _stopDecay();
        // 「没听清」「没听到声音」这种不算失败，接着听就行——
        // 用户往往只是停顿了一下，或者环境太吵。
        if (_autoRestartCodes.contains(event.code)) {
          Future<void>.delayed(const Duration(milliseconds: 500), () {
            if (mounted && !_listening) _startListening();
          });
        }
    }
  }

  /// 开始录音（给 AI 转写用）。
  Future<void> _startRecording() async {
    final ok = await AudioRecorder.start();
    if (!mounted) return;
    if (!ok) {
      setState(() => _error = tr('录不了音，检查麦克风权限'));
      return;
    }
    setState(() {
      _recording = true;
      _level = 0;
      _error = null;
    });
    _startDecay();
  }

  /// 停止录音并送去转写。
  Future<void> _finishRecording() async {
    final audio = await AudioRecorder.stop();
    if (!mounted) return;
    setState(() {
      _recording = false;
      _level = 0;
    });
    _stopDecay();
    if (audio == null) {
      setState(() => _error = tr('没有听到声音'));
      return;
    }
    setState(() {
      _transcribing = true;
      _error = null;
    });
    try {
      final text = await AiClient.transcribe(
        config: AiConfig.current,
        bytes: audio.bytes,
        mime: audio.mime,
        languageTag: _languageTag(),
      );
      if (!mounted) return;
      setState(() => _transcribing = false);
      final trimmed = text.trim();
      if (trimmed.isEmpty) {
        setState(() => _error = tr('没有听清，再说一遍试试'));
        return;
      }
      _appendText(trimmed);
      _scheduleAuto();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _transcribing = false;
        _error = _messageFor(error);
      });
    }
  }

  /// 语音那一段始终占据输入框里的同一段位置，后来的结果把它**换掉**；
  /// 用户自己敲的字在前面或后面，原样留着。
  void _syncText() {
    if (_voiceFrozen) return;
    final spoken = _spoken.trim();
    final text = _text.text;
    if (_voiceStart < 0) {
      // 第一段语音：插在光标处。
      final selection = _text.selection;
      final at = (selection.isValid &&
              selection.start >= 0 &&
              selection.start <= text.length)
          ? selection.start
          : text.length;
      _voiceStart = at;
      _voiceEnd = at;
    }

    var head = text.substring(0, _voiceStart);
    var offset = _voiceStart;
    if (spoken.isNotEmpty) {
      if (head.isNotEmpty && !head.endsWith('\n')) {
        head = '$head\n';
        offset += 1;
      }
      head = '$head$spoken';
    }
    var tail = text.substring(_voiceEnd);
    if (tail.isNotEmpty && spoken.isNotEmpty && !head.endsWith('\n')) {
      head = '$head\n';
      offset += 1;
    }

    final next = '$head$tail';
    _suppressTextChange = true;
    _text.text = next;
    _text.selection = TextSelection.collapsed(offset: next.length);
    _suppressTextChange = false;
    _lastText = next;
    _voiceStart = offset;
    _voiceEnd = offset + spoken.length;
  }

  /// 用户在输入框里打字：把语音那一段的区间挪对。
  ///
  /// 改在语音段外面 → 只是把它挪一挪；改在语音段里面 → 他改的就是识别
  /// 出来的那几个字，算他的，我们从此不再自动覆盖。
  void _adjustVoiceRange(String oldText, String newText) {
    if (_voiceStart < 0) return;
    var p = 0;
    final maxP =
        oldText.length < newText.length ? oldText.length : newText.length;
    while (p < maxP && oldText.codeUnitAt(p) == newText.codeUnitAt(p)) {
      p++;
    }
    var s = 0;
    while (s < maxP - p &&
        oldText.codeUnitAt(oldText.length - 1 - s) ==
            newText.codeUnitAt(newText.length - 1 - s)) {
      s++;
    }
    final editFrom = p;
    final editTo = oldText.length - s;
    final touchesVoice = editFrom < _voiceEnd && editTo > _voiceStart;
    if (touchesVoice) {
      _voiceStart = -1;
      _voiceEnd = -1;
      _voiceFrozen = true;
      return;
    }
    final delta = (newText.length - s - p) - (editTo - editFrom);
    if (editFrom <= _voiceStart) {
      _voiceStart += delta;
      _voiceEnd += delta;
    }
  }

  void _onTextChanged(String value) {
    if (_suppressTextChange) {
      _lastText = value;
      return;
    }
    final old = _lastText;
    _lastText = value;
    _adjustVoiceRange(old, value);
    // 用户还在打字就别急着发：停手 1.2 秒才算说完。
    _scheduleAuto();
  }

  // —— 自动识别 ——

  /// 内容变了就重排一次自动识别。
  ///
  /// 每次都重排（而不是「已经在等就不重排」）：打字的时候每个字都会把窗口
  /// 往后推，所以只有**停下来**的那一段空白才会真的触发。
  void _scheduleAuto() {
    _auto?.cancel();
    _auto = null;
    if (_busy || _picking || _readingLink) return;
    if (!AiConfig.current.isConfigured) return;
    if (!_hasContent) return;
    _auto = Timer(_autoDelay, _autoRecognize);
  }

  /// 有没有值得送去识别的内容。
  ///
  /// 只有一个字不算：环境里的一声「嗯」不该换来一次请求。
  bool get _hasContent {
    if (_attachments.isNotEmpty) return true;
    return _text.text.trim().length >= 2;
  }

  /// 内容签名：文字 + 附件数量。一样的内容不重复发。
  String get _signature => '${_text.text.trim()}|${_attachments.length}';

  /// 到了：把内容送去识别。
  Future<void> _autoRecognize() async {
    if (_busy) return;
    final signature = _signature;
    if (signature == _lastSignature) return;
    await _recognize();
  }

  /// 送去识别。失败时把签名清掉，好让用户能重来。
  Future<void> _recognize({bool force = false}) async {
    final text = _text.text.trim();
    if (text.isEmpty && _attachments.isEmpty) {
      setState(() => _error = tr('先说点什么，或者选一张图片'));
      return;
    }
    if (!AiConfig.current.isConfigured) {
      setState(() => _error = tr('AI 接口还没配置'));
      return;
    }
    final signature = _signature;
    if (!force && signature == _lastSignature) return;
    _lastSignature = signature;
    Haptics.select();
    setState(() {
      _busy = true;
      _error = null;
      _failed = false;
    });
    try {
      final drafts = await widget.onRecognize(text, _attachments);
      if (!mounted) return;
      setState(() => _busy = false);
      if (drafts.isEmpty) {
        setState(() {
          _error = tr('没有识别出任务');
          _failed = true;
        });
        return;
      }
      Navigator.of(context).pop(drafts);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _messageFor(error);
        _failed = true;
      });
      // 签名**不**清掉：同样的内容不再自动重发。
      // 接口报错时反复自动重试，等于拿用户的内容去打接口——要么用户改了点什么，
      // 要么点那个「重新识别」按钮。
    }
  }

  // —— 四路输入 ——

  Future<void> _pickImage(ImageSource source) async {
    Haptics.select();
    _picking = true;
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        // 4K 以内足够 AI 看清，再大只是白占内存和流量。
        maxWidth: 2160,
        maxHeight: 2160,
        imageQuality: 88,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _attachments.add(
          AiAttachment(bytes: bytes, mime: picked.mimeType ?? 'image/jpeg'),
        );
        _attachmentNames.add(picked.name);
        _error = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _error = tr('选图片失败：{msg}', args: {'msg': '$error'}));
    } finally {
      _picking = false;
      // **必须在这里重排防抖**：选图期间 `_scheduleAuto` 会被 `_picking`
      // 挡掉，之前只在选中后调一次，等于什么都没排——用户看到的
      // 「拍完没反应，点一下输入框才开始识别」就是这么来的。
      if (mounted) _scheduleAuto();
    }
  }

  Future<void> _pickFile() async {
    Haptics.select();
    _picking = true;
    try {
      final file = await FileBridge.pick();
      if (!mounted) return;
      if (file == null) return;
      if (file.isImage) {
        setState(() {
          _attachments.add(AiAttachment(bytes: file.bytes, mime: file.mime));
          _attachmentNames.add(file.name);
          _error = null;
        });
        return;
      }
      if (file.isText) {
        final content = file.asText.trim();
        if (content.isEmpty) {
          setState(() => _error = tr('这个文件是空的'));
          return;
        }
        setState(() {
          _spoken = _spoken.isEmpty ? content : '$_spoken\n$content';
          _syncText();
          _error = null;
        });
        return;
      }
      setState(() => _error = tr('只支持图片和文本文件'));
    } finally {
      _picking = false;
      if (mounted) _scheduleAuto();
    }
  }

  /// 把剪贴板里的内容拿过来。
  ///
  /// 如果里面是一个**链接**，就先真的把那个网页读下来（见 [LinkReader]），
  /// 把正文放进输入框，再由 AI 从正文里挑事。直接把 `https://…` 这串字符
  /// 交给模型是没用的：它不能联网，只能猜，或者答「我无法访问链接」。
  ///
  /// 不是链接（或者链接读不出来）就退回原来的做法：把那句话贴进来。
  Future<void> _pasteFromClipboard() async {
    Haptics.select();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = (data?.text ?? '').trim();
    if (text.isEmpty) {
      setState(() => _error = tr('剪贴板里没有内容'));
      return;
    }

    final url = LinkReader.firstUrl(text);
    if (url == null) {
      _appendText(text);
      setState(() => _error = null);
      _scheduleAuto();
      return;
    }

    // 有链接：先读页面。
    setState(() {
      _readingLink = true;
      _error = null;
    });
    try {
      final content = await widget.onReadLink(url);
      if (!mounted) return;
      setState(() => _readingLink = false);
      // 链接以外的文字（微信那种「标题 + 链接」）留着，放在正文前面。
      final extra = text.replaceFirst(url, '').trim();
      final parts = <String>[
        if (extra.isNotEmpty) extra,
        if (content.title.trim().isNotEmpty) content.title.trim(),
        content.text.trim(),
      ];
      _appendText(parts.join('\n\n'));
      _scheduleAuto();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _readingLink = false;
        _error = _messageForLink(error);
      });
    }
  }

  /// 读链接失败 → 一句人话。
  String _messageForLink(Object error) {
    if (error is LinkException) {
      switch (error.messageKey) {
        case 'link.error.notUrl':
          return tr('这不是一个能打开的链接');
        case 'link.error.network':
          return tr('打不开这个链接，检查一下网络');
        case 'link.error.http':
          return tr('这个链接打不开');
        case 'link.error.notWebPage':
          return tr('这个链接不是网页，读不了正文');
        case 'link.error.empty':
          return tr('这个页面没有可读的文字');
      }
    }
    return tr('读不了这个链接：{msg}', args: {'msg': '$error'});
  }

  /// 往输入框末尾接一段字。
  ///
  /// 语音段在前面，所以接在末尾不会动到它——语音识别继续说话时，替换的
  /// 还是原来那一段。
  void _appendText(String value) {
    final current = _text.text;
    final next = current.trim().isEmpty ? value : '$current\n$value';
    _suppressTextChange = true;
    _text.text = next;
    _text.selection = TextSelection.collapsed(offset: next.length);
    _suppressTextChange = false;
    _lastText = next;
  }

  /// 把异常翻译成一句人话：AI 那边抛的是词条 key。
  String _messageFor(Object error) {
    if (error is AiException) {
      switch (error.messageKey) {
        case 'ai.error.notConfigured':
          return tr('AI 接口还没配置');
        case 'ai.error.network':
          return tr('连不上接口，检查一下网络');
        case 'ai.error.http':
          return tr('接口返回错误，检查密钥和模型名');
        case 'ai.error.emptyResponse':
          return tr('模型没有返回内容');
        case 'ai.error.badFormat':
          return tr('返回格式看不懂，再试一次');
        case 'ai.error.emptyResult':
          return tr('没有识别出任务');
        case 'ai.error.emptyAudio':
          return tr('没有听到声音');
        case 'ai.error.emptyTranscript':
          return tr('没有听清，再说一遍试试');
        case 'ai.error.noAudioApi':
          return tr('这个接口没有语音转写，换一个支持的服务，或装个语音识别引擎');
        case 'ai.error.badTranscribeModel':
          return tr('转写模型不对，检查设置里的「语音转文字模型」');
      }
    }
    return tr('识别失败：{msg}', args: {'msg': '$error'});
  }

  /// 语音识别的错误码 → 一句人话。
  ///
  /// 「没听清」和「连不上语音服务」是两回事，用户要做的下一步也完全不同。
  /// 只回一句「识别失败」等于什么都没说。
  String _messageForCode(String code) {
    switch (code) {
      case 'unavailable':
        return tr('这台手机没装语音识别引擎，装上后这里会自动出现录音');
      case 'ERROR_INSUFFICIENT_PERMISSIONS':
        return tr('需要麦克风权限');
      case 'ERROR_NO_MATCH':
        return tr('没听清，再说一遍试试');
      case 'ERROR_SPEECH_TIMEOUT':
        return tr('没有听到声音');
      case 'ERROR_NETWORK':
      case 'ERROR_NETWORK_TIMEOUT':
        return tr('语音识别连不上网络，检查一下网络');
      case 'ERROR_SERVER':
      case 'ERROR_SERVER_DISCONNECTED':
        return tr('系统语音服务暂时不可用');
      case 'ERROR_CLIENT':
        return tr('语音识别被系统拒绝了');
      case 'ERROR_RECOGNIZER_BUSY':
        return tr('语音识别正忙，稍等一下');
      case 'ERROR_TOO_MANY_REQUESTS':
        return tr('识别请求太频繁，稍后再试');
      case 'ERROR_LANGUAGE_NOT_SUPPORTED':
      case 'ERROR_LANGUAGE_UNAVAILABLE':
        return tr('这台设备不支持这个语言的语音识别');
      case 'ERROR_AUDIO':
        return tr('麦克风没有声音');
      case 'ERROR_CANNOT_CHECK_SUPPORT':
        return tr('系统说不准能不能用语音识别');
      default:
        return tr('语音识别没有成功，请再试一次');
    }
  }

  /// 这些错误过一会儿接着听就行：多半只是停顿了一下。
  static const Set<String> _autoRestartCodes = {
    'ERROR_NO_MATCH',
    'ERROR_SPEECH_TIMEOUT',
    'ERROR_RECOGNIZER_BUSY',
  };

  String _languageTag() {
    switch (resolveLocale(appLocale.value)) {
      case AppLocale.zhHans:
        return 'zh-CN';
      case AppLocale.zhHant:
        return 'zh-TW';
      case AppLocale.ja:
        return 'ja-JP';
      case AppLocale.es:
        return 'es-ES';
      case AppLocale.fr:
        return 'fr-FR';
      case AppLocale.de:
        return 'de-DE';
      case AppLocale.en:
        return 'en-US';
      case AppLocale.system:
        return 'zh-CN';
    }
  }

  // —— 界面 ——

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    // 系统识别坏了、但 AI 能转写时，仍然要显示语音区（走录音那条路）。
    final showVoice = PlatformCaps.supportsSpeechRecognition || _canTranscribe;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;
    final configured = AiConfig.current.isConfigured;
    return GlassSurface(
      radius: AppRadius.sheetRadius,
      color: AppColors.sheetCard,
      elevation: 12,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _topBar(configured),
                  const SizedBox(height: AppGap.gapLg),
                  if (showVoice) ...[
                    _voiceCard(),
                    const SizedBox(height: AppGap.gapLg),
                  ],
                  _textCard(),
                  if (_attachmentNames.isNotEmpty) ...[
                    const SizedBox(height: AppGap.gapSm),
                    _attachmentChips(),
                  ],
                  if (_readingLink ||
                      _busy ||
                      _transcribing ||
                      _error != null ||
                      !configured) ...[
                    const SizedBox(height: AppGap.gapMd),
                    _statusArea(),
                  ],
                  if (_busy) ...[
                    const SizedBox(height: AppGap.gapSm),
                    const AiTaskSkeletonList(count: 2),
                  ],
                  if (!configured) ...[
                    const SizedBox(height: AppGap.gapMd),
                    _localSubmitButton(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 顶上那一行：把手居中，右边一个「⋯」。
  ///
  /// 这个「⋯」里装的是**只有 AI 才做得到**的三件事：读图、拍照、读文件。
  /// 没配接口时整颗按钮都不画——点开是一片「没配置」的菜单，比没有更烦。
  Widget _topBar(bool configured) {
    return SizedBox(
      height: 40,
      child: Stack(
        children: [
          Align(alignment: Alignment.center, child: _grabber()),
          if (configured)
            Align(
              alignment: Alignment.centerRight,
              child: PopupMenuButton<String>(
                tooltip: tr('更多方式'),
                icon: Icon(
                  Icons.more_horiz_rounded,
                  color: AppColors.inkSecondary,
                ),
                color: AppColors.surfaceRaised,
                shape: RoundedRectangleBorder(borderRadius: AppRadius.card),
                onSelected: (value) {
                  Haptics.select();
                  switch (value) {
                    case 'photo':
                      _pickImage(ImageSource.gallery);
                    case 'camera':
                      _pickImage(ImageSource.camera);
                    case 'file':
                      _pickFile();
                    case 'link':
                      _pasteFromClipboard();
                  }
                },
                itemBuilder: (context) => [
                  _menuItem('photo', Icons.image_rounded, tr('照片识别')),
                  // 浏览器里 image_picker 只支持相册选图；相机和任意文件选择
                  // 都走原生通道，Web 上不画这两个入口。
                  if (PlatformCaps.supportsCamera)
                    _menuItem('camera', Icons.photo_camera_rounded, tr('拍照识别')),
                  if (PlatformCaps.supportsFilePicker)
                    _menuItem('file', Icons.attach_file_rounded, tr('文件识别')),
                  _menuItem('link', Icons.link_rounded, tr('复制链接')),
                ],
              ),
            ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _menuItem(String value, IconData icon, String label) {
    return PopupMenuItem<String>(
      value: value,
      height: 44,
      child: Row(
        children: [
          Icon(icon, size: 19, color: AppColors.inkSecondary),
          const SizedBox(width: 10),
          Text(label, style: const TextStyle(fontSize: 14)),
        ],
      ),
    );
  }

  Widget _grabber() {
    return Container(
      width: 36,
      height: 4,
      decoration: BoxDecoration(
        color: AppColors.divider,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }

  /// 语音那一块：**没有按钮**，只有波形和一行状态。
  ///
  /// 两种模式共用这一块：
  /// * 系统识别能用 → 显示「正在听…」，音频交给系统的识别器；
  /// * 系统识别当场报「没有引擎」→ 自动换成自己录音，说完点一下，音频送到
  ///   用户自己的接口转写成文字。
  ///
  /// 整块都可以点：系统模式点一下是停/继续，录音模式点一下是「说完了」。
  Widget _voiceCard() {
    final active = _listening || _recording;
    final status = _transcribing
        ? tr('正在转写…')
        : _recording
            ? tr('正在录音，说完点这里')
            : _listening
                ? tr('正在听…')
                : (_available
                    ? (_onDevice ? tr('本机识别，不联网') : tr('已停止，点这里再说'))
                    : tr('系统识别不可用，点这里录音转文字'));
    return GestureDetector(
      onTap: () {
        if (_transcribing) return;
        Haptics.select();
        if (_recording) {
          _finishRecording();
        } else if (_listening) {
          _stopListening();
        } else if (!_available && _canTranscribe) {
          _startRecording();
        } else {
          _startListening();
        }
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.card,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: active
                        ? const Color(0xFFE5484D)
                        : AppColors.inkTertiary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: active ? AppColors.ink : AppColors.inkSecondary,
                    ),
                  ),
                ),
                if (_transcribing)
                  const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: AppGap.gapMd),
            VoiceWaveform(
              active: active,
              level: _level,
              color: active ? AppColors.ink : AppColors.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }

  /// 没配 AI 时，把输入框这一句话直接变成一条任务。
  ///
  /// 「只走一种样式」的另一半：没有接口也能用这张纸。语音（如果系统支持）
  /// 或手打一句，点一下就是一条，不必先去设置里填一堆东西。
  Widget _localSubmitButton() {
    final enabled = _text.text.trim().isNotEmpty;
    return SizedBox(
      height: 46,
      child: FilledButton(
        onPressed: enabled ? _submitLocally : null,
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.ink,
          foregroundColor: AppColors.onInk,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.control),
        ),
        child: Text(
          tr('添加'),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  void _submitLocally() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    Haptics.select();
    final parsed = QuickParse.parse(text);
    final title = parsed.title.trim().isEmpty ? text : parsed.title.trim();
    Navigator.of(context).pop(<AiTaskDraft>[
      AiTaskDraft(
        title: title,
        dueAt: parsed.dueAt,
        priority: _priorityFromName(parsed.priority),
        tags: parsed.tags,
        remindMinutes: (parsed.reminderOffsetSecs ?? 0) ~/ 60,
      ),
    ]);
  }

  static Priority _priorityFromName(String name) {
    switch (name) {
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

  /// 输入区：**没有底色、没有边框**，就是一块可以直接写的空白。
  ///
  /// 上一版给它铺了一层浅灰底，结果和下面四个工具键抢眼——一个「写字的
  /// 地方」不该长得像一个「能点的东西」。现在字直接落在页面上，靠上下留白
  /// 和工具行分开。
  Widget _textCard() {
    return TextField(
      controller: _text,
      focusNode: _focus,
      maxLines: 6,
      minLines: 4,
      textInputAction: TextInputAction.newline,
      style: const TextStyle(fontSize: 16, height: 1.5),
      onChanged: _onTextChanged,
      decoration: InputDecoration(
        hintText: tr('说点什么，会自动识别'),
        hintStyle: TextStyle(fontSize: 16, color: AppColors.inkTertiary),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 4),
      ),
    );
  }

  Widget _attachmentChips() {
    return Wrap(
      spacing: AppGap.gapSm,
      runSpacing: AppGap.gapSm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < _attachmentNames.length; i++)
          InputChip(
            label: Text(
              _attachmentNames[i],
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
            onDeleted: () {
              setState(() {
                _attachments.removeAt(i);
                _attachmentNames.removeAt(i);
              });
              _scheduleAuto();
            },
            deleteIcon: const Icon(Icons.close_rounded, size: 16),
            backgroundColor: AppColors.surface,
            side: BorderSide(color: AppColors.surfaceBorder),
          ),
      ],
    );
  }

  /// 状态行：只在**真有事**的时候出现。
  ///
  /// 一切正常时这一行根本不画——「停下来就会自动识别」已经写在输入框
  /// 的提示里了，再单占一行只是噪音。
  Widget _statusArea() {
    if (_readingLink) {
      return Row(
        children: [
          const SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppGap.gapSm),
          Expanded(
            child: Text(
              tr('正在读取链接…'),
              style: TextStyle(fontSize: 12.5, color: AppColors.inkSecondary),
            ),
          ),
        ],
      );
    }
    if (_busy) {
      return Row(
        children: [
          const SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppGap.gapSm),
          Text(
            tr('AI 正在识别…'),
            style: TextStyle(fontSize: 12.5, color: AppColors.inkSecondary),
          ),
        ],
      );
    }
    if (_error != null) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 15,
            color: Color(0xFFE5484D),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _error!,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFFE5484D)),
            ),
          ),
          if (_failed)
            GestureDetector(
              onTap: () => _recognize(force: true),
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  tr('重新识别'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ),
            )
          else if (widget.onOpenSettings != null)
            // 转写/接口类错误：多半是配置不对，给一个直接跳设置的入口，
            // 比让用户自己去找「AI 智能录入」那张卡快得多。
            GestureDetector(
              onTap: widget.onOpenSettings,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  tr('去设置'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ),
        ],
      );
    }
    // 走到这里说明只剩一种情况：接口还没配置。
    return Row(
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 15,
          color: AppColors.inkMeta,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            tr('AI 接口还没配置，去设置里填一下'),
            style: TextStyle(fontSize: 12.5, color: AppColors.inkMeta),
          ),
        ),
        if (widget.onOpenSettings != null)
          GestureDetector(
            onTap: widget.onOpenSettings,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                tr('去设置'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 打开「AI 智能录入」那张纸。
///
/// 平板上从右侧滑出，手机上从底部弹起——和「快捷新增」走同一套路由。
Future<List<AiTaskDraft>?> showAiCaptureSheet(
  BuildContext context, {
  required Future<List<AiTaskDraft>> Function(
    String text,
    List<AiAttachment> attachments,
  ) onRecognize,
  VoidCallback? onOpenSettings,
  Future<LinkContent> Function(String url)? onReadLink,
}) {
  Haptics.select();
  return showSpringSheet<List<AiTaskDraft>>(
    context,
    builder: (context) => AiCaptureSheet(
      onRecognize: onRecognize,
      onOpenSettings: onOpenSettings,
      onReadLink: onReadLink ?? LinkReader.read,
    ),
  );
}

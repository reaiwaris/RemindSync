import 'dart:async';

import 'package:flutter/material.dart';

import '../data/ai_client.dart';
import '../data/ai_config.dart';
import '../data/audio_recorder.dart';
import '../data/platform_caps.dart';
import '../data/speech_bridge.dart';
import '../l10n/app_locale.dart';
import 'haptics.dart';
import 'theme.dart';
import 'wave_form.dart';

/// 「一句话建一条」那张纸上的语音条。
///
/// 三条规则，都是用户提过的：
///
///  1. **没有按钮**：这张纸一打开就在听，中间不该再摆一颗「点一下说话」。
///  2. **系统优先**：先让 Android 自带的识别器干活（免费、离线、最快）。
///  3. **系统不行才找 AI**：很多国内机型根本没有识别引擎（识别器建得起来，
///     一开口就被 `ERROR_CLIENT` 拒）。这时如果用户配过 AI 接口，就自己录
///     一段，发到那个接口的 `/audio/transcriptions` 转成文字。
///
/// 识别到的文字通过 [onText] 交给外面的输入框。整条都可以点：录的时候点一下
/// 是「说完了」，系统识别时点一下是「停/继续」。
class InlineVoiceInput extends StatefulWidget {
  const InlineVoiceInput({
    super.key,
    required this.onText,
    this.onError,
    this.autoStart = false,
  });

  /// 识别/转写出来的文字。
  final ValueChanged<String> onText;

  /// 出错了（给外面显示一行红字）。
  final ValueChanged<String?>? onError;

  /// 打开就开始听。
  final bool autoStart;

  @override
  State<InlineVoiceInput> createState() => _InlineVoiceInputState();
}

class _InlineVoiceInputState extends State<InlineVoiceInput> {
  bool _listening = false;
  bool _recording = false;
  bool _transcribing = false;

  /// 系统识别彻底不可用。
  bool _systemBroken = false;

  /// 这次是不是本机（离线）识别。
  bool _onDevice = false;

  double _level = 0;
  Timer? _decay;
  Function()? _unsubscribe;

  bool get _canTranscribe =>
      PlatformCaps.supportsAudioRecording && AiConfig.current.canTranscribe;

  bool get _active => _listening || _recording;

  @override
  void initState() {
    super.initState();
    if (PlatformCaps.supportsSpeechRecognition) {
      _unsubscribe = SpeechBridge.listen(_onSpeech);
      if (widget.autoStart) {
        // 等一帧再开：立刻 start 会在面板还在做入场动画时抢麦克风。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _startSystem();
        });
      }
    }
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    _decay?.cancel();
    SpeechBridge.cancel();
    AudioRecorder.cancel();
    super.dispose();
  }

  void _report(String? message) => widget.onError?.call(message);

  Future<void> _startSystem() async {
    await SpeechBridge.start(languageTag: _languageTag());
    if (!mounted) return;
    // 原生返回 false 多半是权限弹窗刚弹出去，先按「在听」处理。
    setState(() => _listening = true);
    _startDecay();
  }

  void _stopSystem() {
    SpeechBridge.stop();
    if (mounted) setState(() => _listening = false);
    _stopDecay();
  }

  Future<void> _startRecording() async {
    final ok = await AudioRecorder.start();
    if (!mounted) return;
    if (!ok) {
      _report(tr('录不了音，检查麦克风权限'));
      return;
    }
    setState(() {
      _recording = true;
      _level = 0;
    });
    _report(null);
    _startDecay();
  }

  Future<void> _finishRecording() async {
    final audio = await AudioRecorder.stop();
    if (!mounted) return;
    setState(() {
      _recording = false;
      _level = 0;
    });
    _stopDecay();
    if (audio == null) {
      _report(tr('没有听到声音'));
      return;
    }
    setState(() => _transcribing = true);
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
        _report(tr('没有听清，再说一遍试试'));
        return;
      }
      _report(null);
      widget.onText(trimmed);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _transcribing = false);
      _report(_messageFor(error));
    }
  }

  void _onSpeech(SpeechEvent event) {
    if (!mounted) return;
    switch (event.type) {
      case 'ready':
        setState(() {
          _onDevice = event.text == 'onDevice';
          _listening = true;
        });
      case 'partial':
      case 'final':
        final grew = event.text.length;
        setState(() => _level = (_level + 0.2 + grew * 0.02).clamp(0.0, 1.0));
        if (event.text.trim().isNotEmpty) {
          widget.onText(event.text.trim());
        }
        if (event.type == 'final') {
          setState(() => _listening = false);
          _stopDecay();
        }
      case 'permissionDenied':
        setState(() {
          _listening = false;
          _level = 0;
        });
        _stopDecay();
        _report(tr('需要麦克风权限'));
      case 'error':
        if (event.code == 'unavailable' && _canTranscribe) {
          setState(() {
            _systemBroken = true;
            _listening = false;
            _level = 0;
          });
          _stopDecay();
          _startRecording();
          return;
        }
        setState(() {
          _listening = false;
          _level = 0;
          if (event.code == 'unavailable') _systemBroken = true;
        });
        _stopDecay();
        if (event.code != 'unavailable') {
          _report(_messageForCode(event.code));
        }
    }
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

  String _messageFor(Object error) {
    if (error is AiException) {
      switch (error.messageKey) {
        case 'ai.error.noAudioApi':
          return tr('这个接口没有语音转写，换一个支持的服务，或装个语音识别引擎');
        case 'ai.error.badTranscribeModel':
          return tr('转写模型不对，检查设置里的「语音转文字模型」');
        case 'ai.error.network':
          return tr('连不上接口，检查一下网络');
        case 'ai.error.http':
          return tr('接口返回错误，检查密钥和模型名');
        case 'ai.error.notConfigured':
          return tr('AI 接口还没配置');
        case 'ai.error.emptyAudio':
        case 'ai.error.emptyTranscript':
          return tr('没有听清，再说一遍试试');
      }
    }
    return tr('识别失败：{msg}', args: {'msg': '$error'});
  }

  String _messageForCode(String code) {
    switch (code) {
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
      case 'ERROR_RECOGNIZER_BUSY':
        return tr('语音识别正忙，稍等一下');
      case 'ERROR_AUDIO':
        return tr('麦克风没有声音');
      default:
        return tr('语音识别没有成功，请再试一次');
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _transcribing
        ? tr('正在转写…')
        : _recording
            ? tr('正在录音，说完点这里')
            : _listening
                ? tr('正在听…')
                : !_systemBroken
                    ? (_onDevice ? tr('本机识别，不联网') : tr('点这里继续说'))
                    : _canTranscribe
                        ? tr('系统识别不可用，点这里录音转文字')
                        : tr('系统识别不可用');
    return GestureDetector(
      onTap: () {
        if (_transcribing) return;
        Haptics.select();
        // 开始说话前先把键盘收掉：它弹着的时候既挡着纸，也挡着麦克风。
        if (!_active) FocusManager.instance.primaryFocus?.unfocus();
        if (_recording) {
          _finishRecording();
        } else if (_listening) {
          _stopSystem();
        } else if (_systemBroken && _canTranscribe) {
          _startRecording();
        } else {
          _startSystem();
        }
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: AppRadius.card,
        ),
        child: Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: _active ? const Color(0xFFE5484D) : AppColors.inkTertiary,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: _active ? AppColors.ink : AppColors.inkSecondary,
                ),
              ),
            ),
            if (_transcribing)
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              VoiceWaveform(
                active: _active,
                level: _level,
                barCount: 14,
                height: 16,
                color: _active ? AppColors.ink : AppColors.inkTertiary,
              ),
          ],
        ),
      ),
    );
  }
}

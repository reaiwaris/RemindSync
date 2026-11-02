import 'dart:async';

import '../../l10n/app_locale.dart';
import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'theme.dart';
import 'toast_overlay.dart';

/// 语音输入按钮。
///
/// 点一下开始听，按钮变红并做呼吸脉冲；再点一下停止，把当前识别到的文本通过
/// [onResult] 交给调用方。识别也会在静音超时或引擎自己结束时收尾，这时同样
/// 只回调一次非空文本。组件被卸载时会取消正在进行的识别，避免迟到的结果打到
/// 已经销毁的页面。
///
/// ## 平台接线（由宿主工程统一完成）
///
/// Android 需要在 `android/app/src/main/AndroidManifest.xml` 中声明录音权限，
/// 并让系统能查询到语音识别服务（Android 11+ 的 package visibility）：
///
/// ```xml
/// <uses-permission android:name="android.permission.RECORD_AUDIO"/>
/// <uses-permission android:name="android.permission.INTERNET"/>
/// <queries>
///   <intent>
///     <action android:name="android.speech.RecognitionService"/>
///   </intent>
/// </queries>
/// ```
///
/// iOS 需要在 `ios/Runner/Info.plist` 中增加：
///
/// ```xml
/// <key>NSMicrophoneUsageDescription</key>
/// <string>用于语音输入任务</string>
/// <key>NSSpeechRecognitionUsageDescription</key>
/// <string>用于把语音转成任务文字</string>
/// ```
///
/// 权限弹窗由 `speech_to_text` 在第一次初始化时触发，本组件不重复申请。
class VoiceInputButton extends StatefulWidget {
  const VoiceInputButton({
    super.key,
    required this.onResult,
    this.size = 24,
  });

  /// 听完后拿到的文本。一次听写只会回调一次，且不会回调空字符串。
  final ValueChanged<String> onResult;

  /// 麦克风图标的尺寸；点击热区会自动加一圈内边距。
  final double size;

  @override
  State<VoiceInputButton> createState() => _VoiceInputButtonState();
}

class _VoiceInputButtonState extends State<VoiceInputButton>
    with SingleTickerProviderStateMixin {
  static const String _localeId = 'zh_CN';
  static const String _androidPackage = 'app.remindsync';
  static String get _permissionMessage => tr('麦克风权限被拒绝，请在系统设置 → 应用 → RemindSync → 权限 → 麦克风 里允许');

  /// 和提醒里的高优先级同色，在黑白界面里唯一能表达「正在录音」的颜色。
  static Color _activeRed = AppColors.priorityHigh;

  final SpeechToText _speech = SpeechToText();

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
    lowerBound: 0.85,
    upperBound: 1.0,
    value: 1.0,
  );

  bool _initialized = false;
  bool _listening = false;
  bool _busy = false;
  bool _unsupported = false;
  bool _delivered = false;
  String _lastWords = '';

  double get _diameter => widget.size + 24;

  /// speech_to_text 支持的平台。不支持的平台直接把按钮置灰，不让用户点了才
  /// 发现没有实现；Windows 由 speech_to_text_windows 提供，Linux / Fuchsia 没有。
  static bool get _platformHasSpeech {
    if (kIsWeb) return true;
    return switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS ||
      TargetPlatform.windows =>
        true,
      TargetPlatform.linux || TargetPlatform.fuchsia => false,
    };
  }

  @override
  void initState() {
    super.initState();
    _unsupported = !_platformHasSpeech;
  }

  @override
  void dispose() {
    _pulse.dispose();
    // 用 cancel 而不是 stop：页面已经销毁，不需要也不应该再收到最终结果。
    if (_initialized) {
      _speech.cancel().catchError((Object error) {
        debugPrint(tr('取消语音监听失败:{msg}', args: {'msg': '$error'}));
      });
    }
    super.dispose();
  }

  void _handleTap() {
    if (_busy || _unsupported) return;
    Haptics.medium();
    if (_listening) {
      _setIdle();
      _emit();
      unawaited(_stopEngine());
    } else {
      unawaited(_startListening());
    }
  }

  Future<void> _startListening() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!_initialized) {
        // initialize 同时负责请求麦克风权限；第一次点击才调用，避免一进页面
        // 就弹系统权限框。
        final ready = await _speech.initialize(
          onError: _onSpeechError,
          onStatus: _onSpeechStatus,
        );
        if (!mounted) return;
        if (!ready) {
          final granted = await _hasMicrophonePermission();
          if (!mounted) return;
          if (granted) {
            // 有权限却初始化失败，通常是系统里没有可用的识别服务。
            setState(() => _unsupported = true);
          } else {
            _showPermissionDenied();
          }
          return;
        }
        _initialized = true;
      }

      if (!_speech.isAvailable) {
        if (!mounted) return;
        setState(() => _unsupported = true);
        return;
      }

      _lastWords = '';
      _delivered = false;
      await _speech.listen(
        onResult: _onSpeechResult,
        listenOptions: SpeechListenOptions(
          localeId: _localeId,
          listenFor: const Duration(minutes: 1),
          pauseFor: const Duration(seconds: 4),
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
        ),
      );
      if (!mounted) return;
      // 状态回调通常已经先到；这里兜住「先返回、后回调」的实现。
      if (!_listening && _speech.isListening) {
        setState(() => _listening = true);
        _pulse.repeat(reverse: true);
      }
    } on MissingPluginException catch (error) {
      debugPrint(tr('语音插件不可用:{msg}', args: {'msg': '$error'}));
      if (mounted) setState(() => _unsupported = true);
    } on PlatformException catch (error) {
      debugPrint(tr('启动语音识别失败:{msg}', args: {'msg': '$error'}));
      if (!mounted) return;
      if (error.code.toLowerCase().contains('permission')) {
        _showPermissionDenied();
      } else {
        _showFailure();
      }
    } on ListenFailedException catch (error) {
      debugPrint(tr('启动语音识别失败:{msg}', args: {'msg': '${error.message}'}));
      if (!mounted) return;
      if ((error.message ?? '').toLowerCase().contains('permission')) {
        _showPermissionDenied();
      } else {
        _showFailure();
      }
    } on SpeechToTextNotInitializedException catch (error) {
      debugPrint(tr('语音识别尚未初始化:{msg}', args: {'msg': '$error'}));
      if (mounted) _showFailure();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopEngine() async {
    try {
      await _speech.stop();
    } catch (error) {
      debugPrint(tr('停止语音识别失败:{msg}', args: {'msg': '$error'}));
    }
  }

  Future<bool> _hasMicrophonePermission() async {
    try {
      return await _speech.hasPermission;
    } catch (error) {
      debugPrint(tr('检查麦克风权限失败:{msg}', args: {'msg': '$error'}));
      return false;
    }
  }

  void _onSpeechStatus(String status) {
    if (!mounted) return;
    if (status == 'listening') {
      if (!_listening) {
        setState(() => _listening = true);
        _pulse.repeat(reverse: true);
      }
    } else if (status == 'done') {
      // 最终结果已经到了，收尾并把它交出去。
      _setIdle();
      _emit();
    } else if (status == 'notListening') {
      // notListening 只表示麦克风停了，最终结果可能还在路上；先收回红色
      // 状态，等 done / finalResult 再回调文本。
      _setIdle();
    }
  }

  void _onSpeechResult(SpeechRecognitionResult result) {
    if (!mounted) return;
    final words = result.recognizedWords.trim();
    if (words.isNotEmpty) {
      _lastWords = words;
    }
    if (result.finalResult) {
      _setIdle();
      _emit();
    }
  }

  void _onSpeechError(SpeechRecognitionError error) {
    debugPrint(tr('语音识别错误:{msg}', args: {'msg': '${error.errorMsg}'}));
    if (!mounted) return;
    if (error.errorMsg.toLowerCase().contains('permission')) {
      _setIdle();
      _showPermissionDenied();
    } else if (error.permanent) {
      _setIdle();
      _showFailure();
    }
  }

  void _setIdle() {
    if (!_listening) return;
    setState(() => _listening = false);
    _pulse.stop();
    _pulse.value = 1.0;
  }

  void _emit() {
    final words = _lastWords.trim();
    if (words.isEmpty || _delivered) return;
    _delivered = true;
    widget.onResult(words);
  }

  void _showPermissionDenied() {
    if (!mounted) return;
    showToast(context, _permissionMessage, action: SnackBarAction(
      label: tr('去设置'),
      onPressed: _openAppSettings,
    ));
  }

  void _showFailure() {
    if (!mounted) return;
    showToast(context, tr('语音识别没有成功，请再试一次'));
  }

  void _openAppSettings() {
    Haptics.select();
    unawaited(_launchAppSettings());
  }

  Future<void> _launchAppSettings() async {
    // android_intent_plus 只在 Android 上有实现；其它平台保留 SnackBar 里的
    // 文字指引即可。
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await const AndroidIntent(
        action: 'android.settings.APPLICATION_DETAILS_SETTINGS',
        data: 'package:$_androidPackage',
      ).launch();
    } on PlatformException catch (error) {
      debugPrint(tr('打开应用设置失败:{msg}', args: {'msg': '$error'}));
    } on MissingPluginException {
      // 插件不可用时只显示文字指引。
    }
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _unsupported;
    final listening = _listening;
    final tooltip = disabled
        ? tr('此设备不支持语音输入')
        : listening
            ? tr('点击停止')
            : _busy
                ? tr('正在启动语音识别')
                : tr('语音输入');

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: !disabled,
        label: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: disabled ? null : _handleTap,
          child: AnimatedBuilder(
            animation: _pulse,
            builder: (context, _) {
              final scale = listening ? _pulse.value : 1.0;
              return Transform.scale(
                scale: scale,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  width: _diameter + 8,
                  height: _diameter + 8,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: listening
                        ? _activeRed.withValues(alpha: 0.12)
                        : Colors.transparent,
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    width: _diameter,
                    height: _diameter,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: listening ? _activeRed : Colors.transparent,
                    ),
                    child: Icon(
                      Icons.mic_none_rounded,
                      size: widget.size,
                      color: listening
                          ? Colors.white
                          : disabled
                              ? AppColors.inkTertiary
                              : AppColors.inkSecondary,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform_caps.dart';

/// 语音识别在原生侧的桥（MethodChannel `app.remindsync/speech`）。
///
/// ## 为什么自己写，不装插件
///
/// 系统自带的 `android.speech.SpeechRecognizer` 就够用，而且**优先用本机识别**
/// （Android 12 起可以建「离线识别器」）：不上传音频、不经过任何服务器。
/// 装第三方插件会多一份依赖、多一份权限声明，也拦不住它走云端。
///
/// ## 事件怎么回来
///
/// 识别过程中原生会**反过来调用**同一个通道，把 `partial` / `final` / `error`
/// 推给 Dart（见原生侧 `SpeechBridge.kt` 的 `push`）。所以这里要自己挂一个
/// `setMethodCallHandler`，不能只发命令。
///
/// iOS 上没有这套原生实现（[PlatformCaps.supportsSpeechRecognition] 为 false），
/// 界面直接不画录音按钮——宁可少一个入口，也不要画了点了没反应。
class SpeechBridge {
  SpeechBridge._();

  /// 与 Kotlin 侧逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/speech');

  /// 识别过程中的事件。
  static void Function(SpeechEvent)? _listener;

  /// 挂一个监听。返回的函数用来取消挂载。
  static void Function() listen(void Function(SpeechEvent) onEvent) {
    // 没有原生识别器（Web / iOS）：不挂通道，返回一个空的取消函数。
    if (!PlatformCaps.supportsSpeechRecognition) return () {};
    _listener = onEvent;
    channel.setMethodCallHandler(_handle);
    return () {
      if (_listener == onEvent) {
        _listener = null;
        channel.setMethodCallHandler(null);
      }
    };
  }

  static Future<dynamic> _handle(MethodCall call) async {
    final event = SpeechEvent.from(call);
    _listener?.call(event);
    return null;
  }

  /// 系统上有没有可用的识别器。
  static Future<bool> isAvailable() async {
    if (!PlatformCaps.supportsSpeechRecognition) return false;
    try {
      return await channel.invokeMethod<bool>('isAvailable') ?? false;
    } on Object catch (error) {
      debugPrint('speech isAvailable failed: $error');
      return false;
    }
  }

  /// 麦克风权限是否已经给了。
  static Future<bool> hasPermission() async {
    if (!PlatformCaps.supportsSpeechRecognition) return false;
    try {
      return await channel.invokeMethod<bool>('hasPermission') ?? false;
    } on Object catch (error) {
      debugPrint('speech hasPermission failed: $error');
      return false;
    }
  }

  /// 申请麦克风权限。
  ///
  /// 返回 true 表示**这一次已经授予**；false 可能表示用户拒绝了，
  /// 也可能表示申请弹窗刚弹出来、结果还没回来（原生侧会推一条
  /// `permissionDenied` 事件过来，界面据此提示）。
  static Future<bool> requestPermission() async {
    if (!PlatformCaps.supportsSpeechRecognition) return false;
    try {
      return await channel.invokeMethod<bool>('requestPermission') ?? false;
    } on Object catch (error) {
      debugPrint('speech requestPermission failed: $error');
      return false;
    }
  }

  /// 开始识别。[languageTag] 形如 `zh-CN`、`en-US`。
  static Future<bool> start({String languageTag = 'zh-CN'}) async {
    if (!PlatformCaps.supportsSpeechRecognition) return false;
    try {
      return await channel.invokeMethod<bool>(
            'start',
            <String, Object?>{'language': languageTag},
          ) ??
          false;
    } on Object catch (error) {
      debugPrint('speech start failed: $error');
      return false;
    }
  }

  /// 停止识别，但保留已经听到的内容（会推一条 `final`）。
  static Future<void> stop() async {
    if (!PlatformCaps.supportsSpeechRecognition) return;
    try {
      await channel.invokeMethod<void>('stop');
    } on Object catch (error) {
      debugPrint('speech stop failed: $error');
    }
  }

  /// 取消识别，已听到的内容作废（不会推 `final`）。
  static Future<void> cancel() async {
    if (!PlatformCaps.supportsSpeechRecognition) return;
    try {
      await channel.invokeMethod<void>('cancel');
    } on Object catch (error) {
      debugPrint('speech cancel failed: $error');
    }
  }
}

/// 一次识别事件。
class SpeechEvent {
  const SpeechEvent({required this.type, this.text = '', this.code = ''});

  /// `partial`（还在听）、`final`（出结果了）、`error`、`ready`、`permissionDenied`。
  final String type;

  /// 识别到的文字。
  final String text;

  /// 错误码（原生侧的 `RecognitionListener` 错误码）。
  final String code;

  static SpeechEvent from(MethodCall call) {
    final args = call.arguments;
    final map = args is Map ? args : const <Object?, Object?>{};
    return SpeechEvent(
      type: call.method,
      text: map['text'] is String ? map['text'] as String : '',
      code: map['code'] is String ? map['code'] as String : '',
    );
  }

  bool get isPartial => type == 'partial';
  bool get isFinal => type == 'final';
  bool get isError => type == 'error';
}

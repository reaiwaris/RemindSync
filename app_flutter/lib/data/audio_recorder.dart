import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// 录音（只有 Android 有）。
///
/// 用途很窄：**系统语音识别用不了的时候**，录一段音频交给用户自己的 AI 接口
/// 转写成文字。系统 `SpeechRecognizer` 不是自带引擎，国内大量机型根本没装，
/// 建得出对象却一开口就被拒——那时候除了自己录，没有第二条路能把「说话」
/// 变成文字。
class AudioRecorder {
  AudioRecorder._();

  /// 与 Kotlin 侧 `AudioBridge.CHANNEL` 逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/audio');

  /// 开始录。返回 false 表示没权限 / 设备不给录。
  static Future<bool> start() async {
    if (kIsWeb) return false;
    try {
      return await channel.invokeMethod<bool>('start') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 停止并交出音频。没有内容（按错了一下）时返回 null。
  static Future<RecordedAudio?> stop() async {
    if (kIsWeb) return null;
    try {
      final raw = await channel.invokeMethod<Map<Object?, Object?>>('stop');
      if (raw == null) return null;
      final encoded = raw['base64'] as String?;
      if (encoded == null || encoded.isEmpty) return null;
      return RecordedAudio(
        bytes: base64Decode(encoded),
        mime: (raw['mime'] as String?) ?? 'audio/m4a',
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 放弃这次录音：停掉并删文件，不上传。
  static Future<void> cancel() async {
    if (kIsWeb) return;
    try {
      await channel.invokeMethod<void>('cancel');
    } on PlatformException {
      // 忽略：本来就没有东西可取消。
    } on MissingPluginException {
      // 桌面/测试环境没有这个桥。
    }
  }
}

/// 一段录好的音频。
class RecordedAudio {
  const RecordedAudio({required this.bytes, required this.mime});

  final Uint8List bytes;
  final String mime;

  int get size => bytes.length;
}

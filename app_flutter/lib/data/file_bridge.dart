import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/services.dart';

/// 选文件在原生侧的桥（MethodChannel `app.remindsync/file`）。
///
/// 走系统 SAF 选择器，所以**不需要存储权限**——用户挑什么就给什么，
/// 应用读不到别的目录。
class FileBridge {
  FileBridge._();

  /// 与 Kotlin 侧 `FileBridge.CHANNEL` 逐字一致。
  static const MethodChannel channel = MethodChannel('app.remindsync/file');

  /// 弹系统选择器，等用户选完。
  ///
  /// 返回 null 表示用户取消了、或者这台设备上打不开选择器。
  /// 让用户挑一个位置并写出一个文本文件（`.ics` 导出走这里）。
  ///
  /// 使用系统的 `ACTION_CREATE_DOCUMENT`，不需要存储权限；用户取消返回 false。
  static Future<bool> saveText({
    required String name,
    required String mime,
    required String text,
  }) async {
    if (kIsWeb) return false;
    try {
      final saved = await channel.invokeMethod<bool>('save', <String, Object?>{
        'name': name,
        'mime': mime,
        'text': text,
      });
      return saved ?? false;
    } on Object catch (error) {
      debugPrint('file save failed: $error');
      return false;
    }
  }

  static Future<PickedFile?> pick() async {
    // Web 上没有这条原生桥；相关入口在界面里隐藏，这里再兜一道。
    if (kIsWeb) return null;
    try {
      final raw = await channel.invokeMethod<Map<Object?, Object?>>('pick');
      if (raw == null) return null;
      final name = raw['name'] is String ? raw['name'] as String : '';
      final mime = raw['mime'] is String ? raw['mime'] as String : '';
      final encoded = raw['bytes'] is String ? raw['bytes'] as String : '';
      if (encoded.isEmpty) return null;
      return PickedFile(
        name: name,
        mime: mime,
        bytes: base64Decode(encoded),
      );
    } on Object catch (error) {
      debugPrint('file pick failed: $error');
      return null;
    }
  }
}

/// 一个被选中的文件。
class PickedFile {
  const PickedFile({
    required this.name,
    required this.mime,
    required this.bytes,
  });

  final String name;
  final String mime;
  final List<int> bytes;

  /// 能不能直接当作图片发给 AI。
  bool get isImage => mime.startsWith('image/');

  /// 能不能当作纯文本读进来。
  ///
  /// `text/*` 是标准 MIME；再补几个常见后缀——有的应用给 `.md`、`.csv`
  /// 的类型是空的或者 `application/octet-stream`。
  /// 任务导入导出只认 .ics（日历标准）；别的文本类型即使能读也不该当日历。
  bool get isCalendar {
    final lower = name.toLowerCase();
    return mime == 'text/calendar' ||
        mime == 'application/ics' ||
        lower.endsWith('.ics') ||
        lower.endsWith('.ical');
  }

  bool get isText {
    if (mime.startsWith('text/')) return true;
    final lower = name.toLowerCase();
    return lower.endsWith('.txt') ||
        lower.endsWith('.md') ||
        lower.endsWith('.csv') ||
        lower.endsWith('.json') ||
        lower.endsWith('.ics') ||
        lower.endsWith('.ical') ||
        lower.endsWith('.log');
  }

  /// 当成文本读。解码失败的部分丢掉——宁可少几行，也不要整份失败。
  String get asText {
    try {
      return const Utf8Decoder(allowMalformed: true).convert(bytes);
    } on Object {
      return '';
    }
  }

  /// 给人看的一行摘要。
  String get summary {
    if (bytes.length < 1024) return '$name · ${bytes.length} B';
    if (bytes.length < 1024 * 1024) {
      return '$name · ${(bytes.length / 1024).toStringAsFixed(0)} KB';
    }
    return '$name · ${(bytes.length / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

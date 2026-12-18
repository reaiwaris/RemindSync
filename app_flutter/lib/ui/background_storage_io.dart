import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

bool get supportsBackgroundStorage => true;

Future<bool> backgroundFileExists(String path) async {
  try {
    return await File(path).exists();
  } on Object {
    return false;
  }
}

Future<Uint8List?> backgroundReadBytes(String path) async {
  try {
    final file = File(path);
    if (!await file.exists()) return null;
    return await file.readAsBytes();
  } on Object {
    return null;
  }
}

Future<String> backgroundSaveImage(Uint8List bytes) async {
  final dir = await getApplicationDocumentsDirectory();
  final target = File(
    '${dir.path}/background-${DateTime.now().millisecondsSinceEpoch}.jpg',
  );
  await target.writeAsBytes(bytes, flush: true);
  return target.path;
}

Future<void> backgroundDelete(String path) async {
  try {
    final old = File(path);
    if (await old.exists()) await old.delete();
  } on Object {
    // 旧文件删不掉就算了，不影响新图。
  }
}

Future<void> backgroundEvict(String path) async {
  try {
    await FileImage(File(path)).evict();
  } on Object {
    // 清不掉缓存也不影响新图。
  }
}

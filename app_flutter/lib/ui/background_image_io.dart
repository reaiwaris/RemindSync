import 'dart:io';

import 'package:flutter/material.dart';

/// 用文件里的照片铺背景（非 Web）。
Widget backgroundImage(
  String path, {
  BoxFit fit = BoxFit.cover,
  double? width,
  double? height,
  int? cacheWidth,
  Widget Function(BuildContext, Object, StackTrace?)? errorBuilder,
  bool gaplessPlayback = false,
}) {
  return Image.file(
    File(path),
    fit: fit,
    width: width,
    height: height,
    cacheWidth: cacheWidth,
    gaplessPlayback: gaplessPlayback,
    filterQuality: FilterQuality.low,
    errorBuilder: errorBuilder,
  );
}

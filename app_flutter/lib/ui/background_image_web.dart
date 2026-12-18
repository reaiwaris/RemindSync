import 'package:flutter/material.dart';

/// Web 上没有自定义背景（设置入口已隐藏）；万一被画到，这里给一块空白。
Widget backgroundImage(
  String path, {
  BoxFit fit = BoxFit.cover,
  double? width,
  double? height,
  int? cacheWidth,
  Widget Function(BuildContext, Object, StackTrace?)? errorBuilder,
  bool gaplessPlayback = false,
}) {
  return const SizedBox.shrink();
}

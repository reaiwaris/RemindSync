import 'package:flutter/foundation.dart';

import 'app_update.dart';
import 'app_version.dart';

/// 「发现新版本」的那颗小红点。
///
/// ## 为什么要提到全局
///
/// 以前这件事只发生在设置页里：进了设置才查一次，查到了就在「关于」那一行点
/// 一个小红点。可用户根本不会天天进设置——新版本就躺在那儿没人知道。
///
/// 现在改成：应用启动后查一次，有新版就在**首页顶栏的设置图标右上角**点亮。
/// 用户点进设置（看到「关于」那一行）之后，这颗点就算「已读」，消失。
///
/// ## 只查一次
///
/// 不轮询、不弹窗。查失败（没网、超时、接口挂了）就当没有新版——宁可漏一次
/// 提示，也不要拿一个假红点骗用户点进来。
final ValueNotifier<bool> hasNewVersion = ValueNotifier<bool>(false);

/// 查过一次就不再重复发请求。
bool _checked = false;

/// 有没有新版本（启动后调一次就够）。
Future<void> checkForNewVersion() async {
  if (_checked) return;
  _checked = true;
  try {
    final result = await checkForUpdate();
    hasNewVersion.value = result.status == UpdateStatus.updateAvailable;
  } on Object catch (error) {
    debugPrint('update check failed: $error');
  }
}

/// 用户已经看到过了：把红点灭掉。
void markNewVersionSeen() {
  hasNewVersion.value = false;
}

/// 当前版本号（红点旁边偶尔要显示它）。
String get currentVersionLabel => appVersion;

/// 测试用：把「查过一次」的闸重新打开。
@visibleForTesting
void resetNewVersionCheckForTest() {
  _checked = false;
  hasNewVersion.value = false;
}

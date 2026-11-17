import 'package:flutter/foundation.dart';

/// 各平台「能做到什么」的一张表。
///
/// 这个应用的核心（任务、清单、日历、搜索、提醒排程、WebDAV 加密同步、备份、
/// 八种语言）全平台一样；但有几项能力是 **Android 独有** 的，iOS 上没有等价物：
///
///  * 强提醒 —— 亮屏 + 全屏弹窗。iOS 要做到类似效果得申请 Time Sensitive 特权，
///    Apple 需要单独审批，而且 iOS 本身也不允许应用在锁屏上盖住整个屏幕。
///  * 跨应用剪贴板监听 + 悬浮窗快捷卡片 —— iOS 不允许应用在后台读剪贴板。
///  * 桌面小组件 —— Android 是 AppWidget，iOS 要另写一个 WidgetKit 扩展。
///  * 应用内下载 APK 并拉起安装器 —— iOS 的更新只走 App Store。
///  * 九项系统权限（精确闹钟 / 全屏通知 / 悬浮窗 / 电池优化 / 自启动……）——
///    iOS 没有「逐项权限管理」这回事，系统在用到的时候自己问。
///
/// 这些差异**在界面上直接隐藏**，而不是画一个点了没反应的按钮：宁可少一个
/// 入口，也不要让用户以为功能坏了。
class PlatformCaps {
  PlatformCaps._();

  /// 当前是不是 Android。
  static bool get isAndroid => defaultTargetPlatform == TargetPlatform.android;

  /// 当前是不是 iOS。
  static bool get isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  /// 录音（`AudioBridge`）：系统语音识别不可用时，录一段送去用户自己的接口转写。
  ///
  /// iOS 那边还没写这个桥，先关掉；`AudioRecorder` 在缺少插件时会返回 false，
  /// 界面自然不会画录音入口。
  static bool get supportsAudioRecording => isAndroid;

  /// 强提醒：到点亮屏、全屏弹窗。
  static bool get supportsStrongReminder => isAndroid;

  /// 「设置 → 权限」页：逐项列出九项系统权限并能跳到对应的系统设置页。
  static bool get supportsPermissionsPage => isAndroid;

  /// 应用内检查更新并直接下载安装（APK）。
  ///
  /// iOS 上更新由 App Store / TestFlight 负责，应用自己不能装新版本。
  static bool get supportsInAppUpdate => isAndroid;

  /// 跨应用剪贴板监听（Android 的 `ClipWatchService`）。
  ///
  /// iOS 不允许后台读剪贴板；应用在前台时自己读一次是可以的，那条路与平台无关。
  static bool get supportsCrossAppClipboardWatch => isAndroid;

  /// 桌面小组件（Android AppWidget / iOS WidgetKit）。
  static bool get supportsHomeWidget => isAndroid;

  /// 后台按固定节奏轮询网盘索引。
  ///
  /// Android 靠前台服务 + 系统闹钟能一直跑；iOS 的后台执行由系统决定频率
  /// （`BGAppRefreshTask` 通常几十分钟才给一次，甚至不给），写死 8 分钟没有意义，
  /// 那边改成「打开应用时同步 + 系统给机会时补一轮」。
  static bool get supportsFixedBackgroundPolling => isAndroid;

  /// 语音识别（AI 智能录入用）。
  ///
  /// 安卓用系统自带的 `SpeechRecognizer`，优先本机（离线）模型。
  /// iOS 侧没有这套原生实现（`SFSpeechRecognizer` 要另写一个 Swift 扩展，
  /// 而原生代码只能在 Mac 上编译验证），那边不画录音按钮。
  static bool get supportsSpeechRecognition => isAndroid;
}

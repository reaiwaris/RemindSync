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
  ///
  /// Web 上必须显式排除：浏览器的 `defaultTargetPlatform` 会跟着宿主系统走
  /// （Android Chrome 就会报 Android），但我们跑的是一份网页，原生通道一条都不存在。
  static bool get isWeb => kIsWeb;

  /// 当前是不是 Android（浏览器里永远是 false）。
  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 当前是不是 iOS（浏览器里永远是 false）。
  static bool get isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// 系统通知（本地通知插件 + 精确闹钟 + 强提醒）。
  ///
  /// Web 上 `flutter_local_notifications` 没有实现，浏览器也只允许页面里的
  /// Notification API（需用户授权、且要页面开着），与手机端「杀掉应用也会响」
  /// 不是一回事——所以网页版直接把通知相关入口隐藏，不尝试调通道。
  static bool get supportsNotifications => !kIsWeb;

  /// 桌面小组件「快照」的原生通道。
  static bool get supportsWidgets => isAndroid;

  /// 锁屏待办卡片（原生 Activity + 悬浮窗权限）。
  static bool get supportsLockCard => isAndroid;

  /// 手机边缘的悬浮快捷按钮（原生悬浮窗）。
  static bool get supportsQuickButton => isAndroid;

  /// 跨应用 / 后台剪贴板识别与悬浮快捷卡（Android 无障碍服务）。
  ///
  /// 网页版不读系统剪贴板（浏览器会在没有用户手势时拒绝，且会弹权限提示），
  /// 既不弹识别卡也不装原生队列。
  static bool get supportsClipboardQuickAdd => !kIsWeb;

  /// 应用私有目录里的文件（自定义背景图、错误日志、同步设置文件）。
  ///
  /// 网页版没有可写的应用目录：背景图设置直接隐藏，同步设置改存到
  /// `shared_preferences`（浏览器本地存储），错误日志只留在内存里。
  static bool get supportsFileSystem => !kIsWeb;

  /// 自定义背景图（需要把图片拷贝进应用私有目录）。
  static bool get supportsCustomBackground => supportsFileSystem;

  /// 原生按钮震动 / 触感反馈（Web 上是空操作）。
  static bool get supportsHaptics => !kIsWeb;

  /// 用系统选择器挑任意文件（SAF / 原生桥）。
  static bool get supportsFilePicker => !kIsWeb;

  /// 把图片保存进系统相册（原生桥）。
  static bool get supportsMediaSave => !kIsWeb;

  /// 原生 URL 打开通道；Web 上走浏览器新标签页（见 `UrlOpener`）。
  static bool get supportsNativeUrlOpen => !kIsWeb;

  /// 从相机拍一张照片（`image_picker` 的 Web 实现只支持相册选图）。
  static bool get supportsCamera => !kIsWeb;

  /// 局域网直连同步（需要监听端口 / 原始 socket，浏览器做不到）。
  static bool get supportsLanSync => !kIsWeb;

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

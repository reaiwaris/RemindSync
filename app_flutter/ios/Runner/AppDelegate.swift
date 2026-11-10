import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // iOS 10+ 必须把通知中心指到本 App，应用才会收到通知的点击回调，
    // 前台时也才有机会把通知显示出来。FlutterAppDelegate 实现了
    // UNUserNotificationCenterDelegate 并把回调转发给插件，所以指到 self 即可。
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // 自己那条通道先挂上，再让插件注册（顺序反了也没关系，两边互不干扰）。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RemindSyncChannels") {
      registerSettingsChannel(with: registrar)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  /// 打开「本应用在系统设置里的那一页」。
  ///
  /// Android 那边用 Intent 能跳到通知设置、闹钟设置这些具体子页；iOS 不允许
  /// 应用跳到系统的任意子页，只能跳到自己的应用设置页——那里同样列着
  /// 「允许通知」「照片」「麦克风」等开关，够用了。
  ///
  /// 通道名与 Dart 侧 `lib/data/app_settings_opener.dart` 逐字一致。
  private func registerSettingsChannel(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "app.remindsync/settings",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "openAppSettings":
        self.openAppSettings(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func openAppSettings(result: @escaping FlutterResult) {
    guard let url = URL(string: UIApplication.openSettingsURLString) else {
      result(false)
      return
    }
    DispatchQueue.main.async {
      guard UIApplication.shared.canOpenURL(url) else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in
        result(opened)
      }
    }
  }
}

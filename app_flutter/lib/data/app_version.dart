/// 当前应用版本，取自 `pubspec.yaml` 的 `version:` 里 `+` 前面那段。
///
/// `pubspec.yaml` 不会随 APK 打包，运行时读不到；因此这里保留一份**构建期**
/// 版本号，并由 `test/app_update_test.dart` 直接读 `pubspec.yaml` 断言两者
/// 一致——发版时只改 pubspec 忘了改这里，测试会立刻失败，不会悄悄播错版本。
const String appVersion = '1.86.101';

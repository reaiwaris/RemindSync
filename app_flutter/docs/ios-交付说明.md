# iOS 版本：现状、构建与交付

> 最后更新：2026-11-10（对应安卓 1.85.33）

这份文档回答三个问题：**iOS 版现在是什么状态**、**在 Mac 上怎么出包**、
**iOS 上有哪些和安卓不一样的地方**。

---

## 一、先说结论

| 问题 | 答案 |
|---|---|
| 代码能不能跑在 iOS 上？ | **能。** 核心功能全是跨平台 Flutter 代码，iOS 工程已经在仓库里（`app_flutter/ios/`，46 个文件全部纳入 git）。 |
| 能不能在这台 Windows 机器上出 `.ipa`？ | **不能。** Apple 的工具链只存在于 macOS：`xcodebuild`、CocoaPods、代码签名都必须在 Mac 上跑，Windows 上没有任何替代方案。 |
| 能交付什么？ | ① 完整的 iOS 工程（已就绪）；② 一条命令的构建脚本；③ 这份逐步操作说明。**二进制文件必须由 Mac 产出。** |
| 现在的 iOS 版功能全吗？ | 核心功能全；**六项 Android 专属能力在 iOS 上没有等价物**，已在界面上隐藏（见第四节）。 |

---

## 二、仓库里已经有的 iOS 资产

```
app_flutter/ios/
├── Runner/
│   ├── AppDelegate.swift        # 通知代理 + 「打开本 App 的系统设置页」通道
│   ├── SceneDelegate.swift
│   ├── Info.plist               # 用途说明（麦克风/语音识别/相册）+ 后台刷新模式
│   └── Assets.xcassets/         # 应用图标全套尺寸、启动图
├── Runner.xcodeproj/            # 工程文件（bundle id：app.remindsync.remindsync）
├── Runner.xcworkspace/
├── RunnerTests/
└── Flutter/                     # Flutter 框架配置
```

- **bundle id**：`app.remindsync.remindsync`
- **最低系统**：iOS 15.0
- **签名**：Automatic（需要填自己的 Team）
- 图标已由 `flutter_launcher_icons` 从 `assets/icons/icon.png` 生成，无需再改。

### 依赖的插件在 iOS 上都有实现

| 插件 | iOS | 用途 |
|---|---|---|
| `flutter_local_notifications` | ✅ | 到点弹通知（提醒排程） |
| `sqflite` / `sqflite_darwin` | ✅ | 本地数据库 |
| `shared_preferences` | ✅ | 本地偏好 |
| `path_provider` | ✅ | 数据库/附件目录 |
| `image_picker` | ✅ | 选背景图 |
| `android_intent_plus` | ❌ 仅 Android | 打开 Android 系统设置页（iOS 走另一条通道） |

直接用到的依赖里**只有 `android_intent_plus` 是 Android 专属**，代码里所有调用
都有 `_isAndroid` 守卫，iOS 上不会崩。

---

## 三、在 Mac 上怎么出包

### 3.1 需要准备什么

| 项目 | 说明 |
|---|---|
| Mac | macOS 13+，Apple 芯片（M 系列）最省事 |
| Xcode | 15 或 16；`xcode-select --install` 装命令行工具 |
| Flutter | 与本仓库一致的 3.47.7（`flutter doctor` 要全绿） |
| Apple 账号 | 见下面三条分发路径 |

### 3.2 三条分发路径（决定了要不要付费）

| 路径 | 需要什么 | 有效期 | 能装几台 | 适合 |
|---|---|---|---|---|
| **A. 自装到自己的 iPhone** | 免费 Apple ID | 7 天，到期重签 | 1 台 | 自己先用起来 |
| **B. TestFlight 内测** | Apple Developer Program（￥688/年） | 90 天 | 最多 10000 名测试者 | 发给朋友、内测 |
| **C. App Store 上架** | 同上 | 正式发布 | 公开 | 对外发布 |

> 免费 Apple ID 签出来的包每 7 天过期，重新跑一次构建脚本即可续签。
> 路径 B / C 需要在 developer.apple.com 注册账号并把 App Group / 推送等能力配好。

### 3.3 构建脚本

```bash
cd app_flutter
./tool/build_ios.sh doctor      # 环境自检：Flutter / Xcode / 签名身份
./tool/build_ios.sh sim         # 跑模拟器，改界面时最快
./tool/build_ios.sh device      # 出装到真机的 ipa（需要填 Team）
./tool/build_ios.sh archive     # 出 App Store / TestFlight 用的 ipa
```

脚本做的事：

1. `flutter pub get` + `flutter precache --ios`；
2. `flutter build ipa`（按模式带不同的 `--export-method`）；
3. 把产物复制到 `发布/iOS/`，并打印 SHA256。

**首次构建**还会跑 `pod install`（拉插件的 iOS 原生代码）。若提示
`FlutterGeneratedPluginSwiftPackage` 相关错误，先删掉
`app_flutter/ios/Flutter/ephemeral/` 再重跑脚本。

### 3.4 手工命令（不想用脚本时）

```bash
cd app_flutter
flutter pub get
flutter build ipa --release --export-method development   # 自装
flutter build ipa --release --export-method app-store       # 上架
```

签名要在 **Xcode → Runner → Signing & Capabilities** 里选自己的 Team；
如果要用「不签名的包」做冷启动测试，用
`flutter build ios --release --no-codesign`。

---

## 四、iOS 和安卓的差异（已经按平台分岔的部分）

Android 有一部分能力 iOS 没有等价物。这些入口在 iOS 上**直接不显示**，
而不是画一个点了没反应的按钮。判定统一放在
`lib/data/platform_caps.dart`，改动只动这一个文件。

| 能力 | 安卓 | iOS | 处理方式 |
|---|---|---|---|
| 普通提醒（到点弹通知） | ✅ | ✅ | 同一套 `flutter_local_notifications`；iOS 上补了**主动申请通知权限**（以前非安卓分支直接写「已允许」，iOS 用户会以为提醒排好了却一条收不到） |
| 强提醒（亮屏全屏弹窗） | ✅ | ❌ | 隐藏开关、隐藏红铃、对比表里去掉这一行。iOS 要类似效果得申请 Time Sensitive 特权，Apple 需单独审批 |
| 「设置 → 权限」九项 | ✅ | ❌ | 整行隐藏。iOS 没有逐项权限管理，系统用到时自己弹窗 |
| 应用内下载 APK 自更新 | ✅ | ❌ | 「关于 → 检查更新」隐藏。iOS 的更新由 App Store / TestFlight 负责 |
| 跨应用剪贴板监听 + 悬浮窗快捷卡片 | ✅ | ❌ | Android 侧的原生服务，iOS 上不存在；应用在前台自己读一次剪贴板仍然可用 |
| 桌面小组件 | ✅ | ❌ | iOS 要另写一个 WidgetKit 扩展（独立 target + SwiftUI + App Group），工作量最大，**本轮未做** |

另外两处平台差异（还没写进界面，但要知道）：

- **后台同步节奏**：安卓靠前台服务每 8 分钟查一次网盘索引；iOS 的后台执行
  由系统决定频率（`BGAppRefreshTask` 常常几十分钟才给一次，甚至不给），
  实际表现是「打开应用时同步 + 系统给机会时补一轮」。
- **系统设置跳转**：安卓能跳到通知设置、闹钟设置等具体子页；iOS 只能跳到
  本应用自己的设置页（已通过 `app.remindsync/settings` 通道实现）。

---

## 五、还没做的（要做的话工作量在这里）

1. **WidgetKit 小组件**：新建一个 iOS 扩展 target，用 App Group 共享数据，
   写 SwiftUI 视图。大约 1～2 天，且必须先在 Apple 后台配 App Group。
2. **Time Sensitive 强提醒**：需要向 Apple 申请
   `com.apple.developer.usernotifications.time-sensitive` 特权，审批周期不定。
3. **BGTaskScheduler 后台同步**：把「打开应用时同步」升级成系统调度的后台任务。
4. **App Store 上架材料**：App 隐私问卷（需如实勾选「收集数据」项）、出口合规
   （本应用使用加密，若按豁免申报可免问卷）、图标与截图、描述文案。

---

## 六、iOS 版的隐私与法务口径

跟安卓版一致，没有额外收集：

- 没有服务器，没有埋点、没有崩溃上报、没有广告 SDK；
- 数据只在本机与用户自己的 WebDAV 网盘之间端到端加密传输；
- 许可证在本机离线校验，不联网、不上传设备信息、不统计激活数量。

详见应用内「设置 → 隐私说明」「设置 → 免责声明与授权」——
这两页以及使用手册都已译成八种语言，日/西/法/德有自己的整篇译文。

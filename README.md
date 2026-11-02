# RemindSync · 提醒同步

一个**离线优先**的待办 / 提醒应用，两个客户端：

```
桌面端（Electron + Vite + React）    —— Windows
安卓端（Flutter）                    —— Android 8.0+
```

数据默认只存在你自己的设备上。要用多设备同步时，**填你自己的 WebDAV 地址**（任何标准 WebDAV 服务都可以），
文件在本地加密后再上传，服务端只能看到密文。

> 授权：PolyForm Noncommercial License 1.0.0 —— 可自由使用、修改、分享，禁止商用。
> 中文摘要见 [LICENSE.zh.md](LICENSE.zh.md)，商用授权请联系作者。

---

## 下载

安装包在 **Releases** 页面：

| 平台 | 文件 |
|---|---|
Windows | `RemindSync-1.3.66-win-x64.zip.001` + `.002` + `一键合并并解压.bat` |
Android | `RemindSync-1.83.2-tablet.apk` |

**Windows 下载步骤**（Gitee 单个附件上限 100 MB，所以桌面安装包分成两卷）：

1. 把 `.001`、`.002` 和 `一键合并并解压.bat` 下到**同一个文件夹**
2. 双击 `一键合并并解压.bat` —— 自动合并、自动解压
3. 进入解压出来的文件夹，双击 `RemindSync.exe`

也可以手工合并：`copy /b xxx.zip.001 + xxx.zip.002 xxx.zip` 后解压。

---

## 能做什么

**任务与提醒**

- 一次性任务与重复任务：每天 / 周一至周五 / 每周 / 每月 / 每年
- 重复任务按天记录完成，过点没做的自动滚到下一次
- 提醒可提前：5 分钟 / 30 分钟 / 1 小时 / 1 天 / 自定义
- 提醒走系统通知（Windows 通知中心 / 安卓通知栏）
- 逾期单独分组；优先级四档，颜色可自定义

**同步与安全**

- 端到端加密：主密钥只在本机，网盘上全是密文
- 12 词恢复码：换设备时用它打开同一份数据
- 冲突用 CRDT 合并（同一任务两端同时改，最终收敛）
- 「最近删除」保留一天，跨设备可恢复

---

## 免费与激活

| 能力 | 免费 | 需要激活 |
|---|---|---|
本地待办增删改、提醒、日历、搜索 | ✅ | |
备份导出、最近删除 | ✅ | |
云同步（WebDAV） | | ✅ |
外观自定义（主题色 / 圆角 / 毛玻璃 / 背景图） | | ✅ |
强提醒 | | ✅（未激活时退化为系统通知）|
试用期 | **3 天全功能** | |

激活码是**离线**的：Ed25519 签名，客户端内置公钥本地验签，不联网、不检查设备数、不上报。
格式 `RSYNC1.<base64url(payload)>.<base64url(signature)>`。

**作者签码**（私钥不入库）：

```powershell
cd desktop-app
node tools/gen-license-keys.mjs                                  # 首次：生成密钥对
node tools/issue-license.mjs --count 50 --out out/codes.txt \
     --csv out/ledger.csv [--max-devices 10] [--email xxx]
```

---

## 桌面端构建

```powershell
cd desktop-app
npm install
npm run build          # 类型检查 + Vite 打包
npm test               # vitest
node scripts/package-desktop.mjs   # 产出 安装包\Windows\RemindSync-<版本>-win-x64
```

目录：

```
desktop-app/
  src/        界面与状态（React）
  desktop/    Electron 主进程、预加载桥
  scripts/    构建、打包、自检脚本
  tools/      激活码签发与密钥生成
  tests/      单元测试
app_flutter/  安卓端（Flutter）
```

---

## 安卓端构建

```powershell
cd app_flutter
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

国内网络建议先设镜像，否则拉引擎会很慢：

```powershell
setx FLUTTER_STORAGE_BASE_URL https://storage.flutter-io.cn
```

---

## 同步协议（两端一致）

```
vault.bin             主密钥的两种包装（口令 / 12 词恢复码），明文 JSON
manifest.bin          { version, deviceId, deviceName, oplogIndex, updatedAt }
oplog/<hash>.bin      一次操作一个文件（加密）
```

- 文件名：`HMAC(nameKey, 逻辑路径)` 前 26 个 base32 字符 + `.bin`
- 信封：`version(1) | flags(1) | nonce(24) | ciphertext | tag(16)`，XChaCha20-Poly1305
- 子密钥：`crypto_kdf_derive_from_key(32, id, context, masterKey)`，context 为 `rs-conte` / `rs-fname` / `rs-devic`
- 文档字段逐字段带 HLC 时间戳，删除是墓碑

---

## 常见问题

**提醒不响？**
手机：打开通知权限、精确闹钟、允许全屏提醒，并把应用从电池优化里放行。
桌面：确认「关闭窗口后常驻托盘」已开，系统通知未被专注助手拦截。

**换电脑怎么接上原来的数据？**
装好后进同步设置，填自己的 WebDAV 地址与目录，在「同步密钥」里粘贴另一台设备上的 12 个词，保存并同步。

**网盘返回 503？**
多半是请求太频繁被临时限制。客户端会自动进入冷却期（30 分钟内不再请求），等一段时间再手动同步一次即可。

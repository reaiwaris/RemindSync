#!/usr/bin/env bash
# 在 macOS 上构建 RemindSync 的 iOS 版本。
#
# 用法：
#   ./tool/build_ios.sh doctor     环境自检：Flutter / Xcode / 签名身份
#   ./tool/build_ios.sh sim        跑 iOS 模拟器（改界面时最快）
#   ./tool/build_ios.sh device     出装到真机的 ipa
#   ./tool/build_ios.sh archive    出 App Store / TestFlight 用的 ipa
#
# iOS 构建只能在 macOS 上跑（Apple 的工具链没有 Windows 版），
# 详细说明见 docs/ios-交付说明.md。
set -euo pipefail

cd "$(dirname "$0")/.."

MODE="${1:-device}"
BUNDLE_ID="app.remindsync.remindsync"
OUT_DIR="$(cd .. && pwd)/发布/iOS"

log() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m警告:\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m错误:\033[0m %s\n' "$*" >&2; exit 1; }

require_mac() {
  if [ "$(uname -s)" != "Darwin" ]; then
    die "iOS 只能在 macOS 上构建（当前是 $(uname -s)）。"
  fi
}

doctor() {
  require_mac
  log "Flutter 版本"
  flutter --version || die "找不到 flutter，请先把它加进 PATH"
  log "Xcode"
  xcodebuild -version || die "找不到 Xcode，先装 Xcode 并运行 xcode-select --install"
  log "开发者目录"
  xcode-select -p
  log "已安装的签名身份（Personal Team 也要在 Xcode 里登录过）"
  security find-identity -v -p codesigning 2>/dev/null || \
    warn "没有找到代码签名身份；先在 Xcode → Settings → Accounts 里登录 Apple ID"
  log "CocoaPods"
  pod --version 2>/dev/null || warn "没装 CocoaPods（这个工程用 Swift Package Manager，可能用不上）"
  log "目标工程"
  [ -d ios/Runner.xcworkspace ] || die "找不到 ios/Runner.xcworkspace"
  grep -q "$BUNDLE_ID" ios/Runner.xcodeproj/project.pbxproj || \
    warn "工程里没有 bundle id $BUNDLE_ID"
}

prepare() {
  require_mac
  log "拉依赖"
  flutter pub get
  log "准备 iOS 构建产物"
  flutter precache --ios
}

build_ipa() {
  local method="$1" label="$2"
  prepare
  log "构建 ipa（export-method=$method）"
  flutter build ipa --release --export-method "$method"
  local src="build/ios/ipa"
  [ -d "$src" ] || die "没有产出 ipa 目录"
  mkdir -p "$OUT_DIR"
  local version
  version="$(grep '^version:' pubspec.yaml | sed -E 's/.*\+.*//; s/version:[[:space:]]*//')"
  local dest="$OUT_DIR/RemindSync-$version-ios-$label.ipa"
  local found
  found="$(find "$src" -name '*.ipa' | head -n 1)"
  [ -n "$found" ] || die "没找到 .ipa 文件"
  cp "$found" "$dest"
  log "产物：$dest"
  log "大小：$(du -h "$dest" | cut -f1)"
  if command -v shasum >/dev/null 2>&1; then
    log "SHA256：$(shasum -a 256 "$dest" | cut -d' ' -f1)"
  fi
}

case "$MODE" in
  doctor)
    doctor
    ;;
  sim)
    prepare
    log "启动模拟器"
    flutter devices
    flutter run -d "${SIM_DEVICE:-iPhone 16}"
    ;;
  device)
    # 自装到自己的设备：development 导出方式，用自己的 Team 签。
    build_ipa development device
    ;;
  archive)
    # 上架 / TestFlight：app-store 导出方式，需要付费开发者账号。
    build_ipa app-store archive
    ;;
  *)
    die "未知模式「$MODE」；可用：doctor / sim / device / archive"
    ;;
esac

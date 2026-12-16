#!/bin/bash
# Builds dist.noindex/拾文.app with the share extension inside it.
#
#   scripts/build_app.sh            # build + sign (ad-hoc)
#   scripts/build_app.sh --install  # also copy to ~/Applications and register the
#                                   # extension, so WeChat's 其他应用 list shows it
#
# The extension is only discovered inside an installed app that Launch Services has
# indexed; running the bundle from ./dist.noindex leaves pluginkit nothing to register.
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
APP_NAME="拾文"
APP="$ROOT/dist.noindex/$APP_NAME.app"  # .noindex keeps Spotlight from listing a second 拾文
APPEX="$APP/Contents/PlugIns/ForwardShare.appex"
IDENTITY="${IDENTITY:--}"   # ad-hoc unless a code-signing identity is given

cd "$ROOT"
echo "==> [1/4] 编译 Release"
swift build -c release --product WeChatZipReader
swift build -c release --product ForwardShare
BIN="$(swift build -c release --show-bin-path)"

if ! nm -u "$BIN/ForwardShare" | grep -F '_NSExtensionMain' >/dev/null; then
  echo "ForwardShare 未链接到 _NSExtensionMain，检查 Package.swift 的 -e 链接参数" >&2
  exit 1
fi

echo "==> [2/4] 组装应用包"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APPEX/Contents/MacOS"
cp "$BIN/WeChatZipReader" "$APP/Contents/MacOS/WeChatZipReader"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp "$BIN/ForwardShare" "$APPEX/Contents/MacOS/ForwardShare"
cp "$ROOT/Resources/Share-Info.plist" "$APPEX/Contents/Info.plist"

echo "==> [3/4] 签名（先扩展后应用）"
codesign --force --sign "$IDENTITY" --options runtime --entitlements "$ROOT/Resources/Share.entitlements" "$APPEX"
codesign --force --sign "$IDENTITY" --options runtime --entitlements "$ROOT/Resources/App.entitlements" "$APP"
codesign --verify --strict "$APPEX"
codesign --verify --strict "$APP"

if [ "${1:-}" = "--install" ]; then
  echo "==> [4/4] 安装到 ~/Applications 并注册扩展"
  DEST="$HOME/Applications/$APP_NAME.app"
  if [ -e "$DEST" ] || [ -L "$DEST" ]; then
    echo "已有 $DEST。请先退出并移走旧应用，再重新安装。原文件未改动。" >&2
    exit 1
  fi
  mkdir -p "$HOME/Applications"
  ditto "$APP" "$DEST"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
  pluginkit -a "$DEST/Contents/PlugIns/ForwardShare.appex" || true
  pluginkit -e use -i io.github.gleaner.reader.Share || true
  echo "已安装：$DEST"
  pluginkit -m -p com.apple.share-services -vv 2>/dev/null | grep -A2 io.github.gleaner.reader.Share || echo "扩展尚未出现在系统列表里，请先打开一次拾文并检查系统分享扩展设置"
else
  echo "==> [4/4] 跳过安装（加 --install 安装到 ~/Applications）"
fi
echo "完成：$APP"

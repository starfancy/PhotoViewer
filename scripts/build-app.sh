#!/bin/bash
# 构建并打包 PhotoViewer.app（本机无完整 Xcode，走 SPM + 手写 Info.plist）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN="$BIN_DIR/PhotoViewer"
APP="$ROOT/build/PhotoViewer.app"

if [ ! -x "$BIN" ]; then
  echo "构建产物不存在: $BIN" >&2
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/PhotoViewer"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 本地 ad-hoc 签名，无需开发者账号
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || \
  echo "警告：ad-hoc 签名失败，应用仍可直接运行"

# 让 LaunchServices 立即识别，便于 Finder 右键「打开方式」
LSREGISTER="$(xcrun --find lsregister 2>/dev/null || true)"
if [ -n "$LSREGISTER" ] && [ -x "$LSREGISTER" ]; then
  "$LSREGISTER" -f "$APP" >/dev/null 2>&1 || true
fi

echo "==> 完成: $APP"
echo "    打开方式: open -a \"$APP\" /path/to/photo.jpg"

#!/usr/bin/env bash
# 构建 SipMoment.app（ad-hoc 签名，自用）
# 用法：bash scripts/build-app.sh [debug|release]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
APP="$ROOT/dist/SipMoment.app"

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG" --disable-sandbox

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN="$BIN_DIR/SipMoment"
if [ ! -f "$BIN" ]; then
  echo "!! 找不到可执行文件：$BIN" >&2
  exit 1
fi

echo "==> 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/SipMoment"
chmod 755 "$APP/Contents/MacOS/SipMoment"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

for f in meeting_whitelist.json privacy.html; do
  if [ -f "$ROOT/Resources/$f" ]; then
    cp "$ROOT/Resources/$f" "$APP/Contents/Resources/$f"
  fi
done

# App 图标
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# ad-hoc 签名（自用，无 Developer ID / 无公证）
echo "==> codesign (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || {
  echo "!! codesign 失败" >&2
  exit 1
}

echo "==> 完成：$APP"
du -sh "$APP" | awk '{print "   体积：" $1}'
codesign -dv "$APP" 2>&1 | sed -n '1,6p'

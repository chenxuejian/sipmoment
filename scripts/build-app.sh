#!/usr/bin/env bash
# 构建 SipMoment.app（ad-hoc 签名，自用）
# 用法：bash scripts/build-app.sh [debug|release] [universal]
#   第二个参数传 universal 时构建 arm64 + x86_64 通用二进制
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="${1:-release}"
UNIVERSAL="${2:-}"
APP="$ROOT/dist/SipMoment.app"

# 只构建可执行产品，避免 release 打包时连带编译测试目标
# （测试目标含 `@testable import`，release 默认不开启 testability）。
if [ "$UNIVERSAL" = "universal" ]; then
  echo "==> swift build -c $CONFIG (universal: arm64 + x86_64)"
  swift build -c "$CONFIG" --arch arm64 --arch x86_64 --product SipMoment --disable-sandbox
  BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --arch x86_64 --show-bin-path)"
else
  echo "==> swift build -c $CONFIG"
  swift build -c "$CONFIG" --product SipMoment --disable-sandbox
  BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
fi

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

# 打赏收款码（本地图片，不发起任何网络请求）
if [ -d "$ROOT/Resources/donate" ]; then
  mkdir -p "$APP/Contents/Resources/donate"
  cp "$ROOT/Resources/donate/"*.jpg "$APP/Contents/Resources/donate/" 2>/dev/null || true
fi

# ad-hoc 签名（自用，无 Developer ID / 无公证）
echo "==> codesign (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || {
  echo "!! codesign 失败" >&2
  exit 1
}

echo "==> 完成：$APP"
du -sh "$APP" | awk '{print "   体积：" $1}'
lipo -archs "$APP/Contents/MacOS/SipMoment" 2>/dev/null | awk '{print "   架构：" $0}'
codesign -dv "$APP" 2>&1 | sed -n '1,6p'

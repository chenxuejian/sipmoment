#!/usr/bin/env bash
# 零网络门禁：断言二进制不链接网络框架、不引用网络符号、plist 无 ATS 放宽、
# 源码不含网络 API，且 Domain 层不 import AppKit / SwiftUI。
# 用法：bash scripts/assert-no-network.sh [SipMoment.app 路径]
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1:-$ROOT/dist/SipMoment.app}"
BIN="$APP/Contents/MacOS/SipMoment"
PLIST="$APP/Contents/Info.plist"

FAIL=0
note() { printf '  %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; FAIL=1; }
pass() { printf 'PASS: %s\n' "$1"; }

echo "== 1) 二进制链接的框架 =="
if [ ! -f "$BIN" ]; then
  fail "找不到可执行文件 $BIN（先跑 scripts/build-app.sh）"
else
  if otool -L "$BIN" | grep -Eq 'CFNetwork|/Network\.framework|libnetwork'; then
    fail "二进制链接了网络框架"
    otool -L "$BIN" | grep -E 'CFNetwork|Network' || true
  else
    pass "未链接 CFNetwork / Network.framework"
  fi

  echo "== 2) 未定义符号表 =="
  if nm -u "$BIN" 2>/dev/null | grep -Eq 'URLSession|CFHTTP|nw_connection|nw_path'; then
    fail "二进制引用了网络符号"
    nm -u "$BIN" 2>/dev/null | grep -E 'URLSession|CFHTTP|nw_connection|nw_path' || true
  else
    pass "无 URLSession / CFHTTP / nw_connection 符号"
  fi
fi

echo "== 3) Info.plist 无 ATS =="
if [ -f "$PLIST" ]; then
  if /usr/libexec/PlistBuddy -c 'Print :NSAppTransportSecurity' "$PLIST" >/dev/null 2>&1; then
    fail "Info.plist 含 NSAppTransportSecurity"
  else
    pass "Info.plist 无 NSAppTransportSecurity"
  fi
  if /usr/libexec/PlistBuddy -c 'Print :NSAccessibilityUsageDescription' "$PLIST" >/dev/null 2>&1 \
    || /usr/libexec/PlistBuddy -c 'Print :NSMicrophoneUsageDescription' "$PLIST" >/dev/null 2>&1 \
    || /usr/libexec/PlistBuddy -c 'Print :NSCameraUsageDescription' "$PLIST" >/dev/null 2>&1; then
    fail "Info.plist 含多余的权限用途说明"
  else
    pass "Info.plist 无权限用途说明（权限最小化）"
  fi
else
  fail "找不到 Info.plist"
fi

echo "== 4) 源码不含网络 API =="
if grep -rnE 'URLSession|CFNetwork|NWConnection|nw_connection|WKWebView|NSAppTransportSecurity' "$ROOT/Sources" >/dev/null 2>&1; then
  fail "源码出现网络 API"
  grep -rnE 'URLSession|CFNetwork|NWConnection|nw_connection|WKWebView|NSAppTransportSecurity' "$ROOT/Sources" || true
else
  pass "源码无 URLSession / CFNetwork / NWConnection / WKWebView"
fi

echo "== 5) Domain 层不 import AppKit / SwiftUI / SQLite3 =="
if grep -rnE '^\s*import\s+(AppKit|SwiftUI|Cocoa|Combine|SQLite3|UserNotifications|ServiceManagement)' "$ROOT/Sources/SipMomentKit/Domain" >/dev/null 2>&1; then
  fail "Domain 层 import 了非 Foundation 框架"
  grep -rnE '^\s*import\s+(AppKit|SwiftUI|Cocoa|Combine|SQLite3|UserNotifications|ServiceManagement)' "$ROOT/Sources/SipMomentKit/Domain" || true
else
  pass "Domain 只依赖 Foundation"
fi

echo "== 6) 禁用 API（辅助功能 / kiosk / 锁键鼠） =="
if grep -rnE 'AXIsProcessTrusted|NSApp\.presentationOptions|CGDisplayCapture|CGEventTapCreate|\.disableProcessSwitching|\.hideDock' "$ROOT/Sources" >/dev/null 2>&1; then
  fail "源码出现禁用 API"
  grep -rnE 'AXIsProcessTrusted|NSApp\.presentationOptions|CGDisplayCapture|CGEventTapCreate|\.disableProcessSwitching|\.hideDock' "$ROOT/Sources" || true
else
  pass "无辅助功能 / kiosk / 键鼠锁定 API"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "==> assert-no-network: ALL PASS"
  exit 0
else
  echo "==> assert-no-network: FAILED"
  exit 1
fi

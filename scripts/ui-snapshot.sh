#!/usr/bin/env bash
# UI 走查 / 回归脚本：隔离数据目录启动各界面，检查进程存活并尽量截图。
#
# 用法：
#   bash scripts/ui-snapshot.sh                 # 浅色外观，全部界面
#   bash scripts/ui-snapshot.sh --dark          # 深色外观（-AppleInterfaceStyle Dark）
#   bash scripts/ui-snapshot.sh --no-shot       # 只做启动存活检查，不截图
#   SIPMOMENT_APP=/Applications/SipMoment.app bash scripts/ui-snapshot.sh
#
# 产物：artifacts/ui-snapshots/<外观>/<场景>.png
# 说明：截图依赖系统的「屏幕录制」权限；无权限时 screencapture 会失败，但存活检查仍然有效。

set -o pipefail
set +m

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${SIPMOMENT_APP:-$ROOT/dist/SipMoment.app}"
if [ ! -x "$APP/Contents/MacOS/SipMoment" ]; then
  APP="$ROOT/.build/release/SipMoment.app"
fi
BIN="$APP/Contents/MacOS/SipMoment"
if [ ! -x "$BIN" ]; then
  echo "找不到可执行文件：$BIN"
  echo "请先执行：bash scripts/build-app.sh release universal"
  exit 1
fi

MODE="light"
SHOT=1
for arg in "$@"; do
  case "$arg" in
    --dark) MODE="dark" ;;
    --light) MODE="light" ;;
    --no-shot) SHOT=0 ;;
    *) echo "未知参数：$arg"; exit 2 ;;
  esac
done

OUT="$ROOT/artifacts/ui-snapshots/$MODE"
mkdir -p "$OUT"
DATA_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sipmoment-ui-XXXXXX")"
FAIL=0

cleanup() {
  rm -rf "$DATA_DIR"
}
trap cleanup EXIT

# 场景定义：名称|SIPMOMENT_DEBUG_OPEN|SIPMOMENT_DEBUG_TAB|是否跳过首次引导
SCENARIOS=(
  "popover|popover||1"
  "settings-tab0|settings|0|1"
  "settings-tab1|settings|1|1"
  "settings-tab2|settings|2|1"
  "settings-tab3-wellness|settings|3|1"
  "settings-tab4-data|settings|4|1"
  "settings-tab5-general|settings|5|1"
  "onboarding|onboarding||0"
  "fullscreen|fullscreen||1"
  "floatingcard|floatingcard||1"
  "donate|donate||1"
)

run_scenario() {
  local name="$1" open="$2" tab="$3" skip="$4"
  local skip_env=""
  if [ "$skip" = "1" ]; then
    skip_env="SIPMOMENT_DEBUG_SKIP_ONBOARDING=1"
  fi
  env SIPMOMENT_DATA_DIR="$DATA_DIR" \
      SIPMOMENT_DEBUG_OPEN="$open" \
      SIPMOMENT_DEBUG_TAB="$tab" \
      SIPMOMENT_DEBUG_APPEARANCE="$MODE" \
      $skip_env \
      "$BIN" >/dev/null 2>&1 &
  local pid=$!
  sleep 2.0

  if ! kill -0 "$pid" 2>/dev/null; then
    echo "FAIL  ${name}（进程在 2 秒内退出）"
    wait "$pid" 2>/dev/null
    return 1
  fi
  echo "OK    ${name}（进程存活）"

  if [ "$SHOT" = "1" ]; then
    if screencapture -x "$OUT/$name.png" 2>/dev/null && [ -f "$OUT/$name.png" ]; then
      echo "      截图 → ${OUT}/${name}.png"
    else
      echo "      跳过截图（无屏幕录制权限）"
    fi
  fi

  kill "$pid" 2>/dev/null
  # ⌘Q 语义是收起到后台，直接发 SIGKILL 结束本次走查实例
  sleep 0.3
  kill -9 "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  # 清空数据目录，保证下一个场景从干净状态启动
  rm -rf "$DATA_DIR"
  mkdir -p "$DATA_DIR"
}

echo "外观：$MODE  应用：$APP"
for entry in "${SCENARIOS[@]}"; do
  IFS='|' read -r name open tab skip <<< "$entry"
  # 子 shell 执行：屏蔽 bash 对被杀子进程的 "Terminated" 提示
  ( run_scenario "$name" "$open" "$tab" "$skip" ) 2>/dev/null || FAIL=1
done

if [ "$FAIL" -ne 0 ]; then
  echo "UI 走查失败：存在启动即退出的场景"
  exit 1
fi
echo "UI 走查完成：${#SCENARIOS[@]} 个场景全部存活"

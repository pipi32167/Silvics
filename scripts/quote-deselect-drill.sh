#!/bin/bash
#
# 引用随取消选中一起消失的演练（issue #66）。
#
# 跑一遍真实链路，三拍各存一张图：
#   1. 选中正文一段 → AI 右栏出现引用卡片；
#   2. 按 `→` 让选区塌陷 → 引用卡片跟着消失；
#   3. `⌘⇧Q` 显式引用 → 再按 `→` → 引用卡片还在。
#
# 用法：
#   scripts/quote-deselect-drill.sh [输出目录]      # 默认 /tmp/issue66-ai/shots
#   SILVICS_DRILL_DARK=1 scripts/quote-deselect-drill.sh /tmp/issue66-ai/shots-dark
#   SILVICS_DRILL_WINDOW=900x600 scripts/quote-deselect-drill.sh /tmp/issue66-ai/shots-narrow
#
# 隔离：拷一份 Debug 产物、改 bundle id（独立设置域），vault 与 sqlite 都落在输出目录里，
# remoteURL 留空。不写用户真实的 vault / 设置 / 库。
#
# 断言在 `/tmp/silvics-debug.log` 的 `[quote-deselect]` 行里（只读最近 2 分钟，免得混进别人的）。

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC="$ROOT/.build/Build/Products/Debug/Silvics.app"
OUT="${1:-/tmp/issue66-ai/shots}"
DOMAIN="com.silvics.app.iso66.quote-deselect"
WORK="$OUT/iso"
APP="$WORK/Silvics66QuoteDeselect.app"
LOG="/tmp/silvics-debug.log"

[ -d "$APP_SRC" ] || { echo "先构建 Debug 版：xcodebuild ... build"; exit 1; }
mkdir -p "$OUT" "$WORK/vault" "$WORK/db"

rm -rf "$APP"
cp -R "$APP_SRC" "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $DOMAIN" "$APP/Contents/Info.plist"
codesign --force --deep --sign - --identifier "$DOMAIN" "$APP" >/dev/null 2>&1

# 同步设置得是 Data（App 用 `data(forKey:)` 解 JSON），vault 指到工作目录，remoteURL 留空。
HEX=$(printf '%s' "{\"vaultPath\":\"$WORK/vault\",\"remoteURL\":\"\",\"branch\":\"main\",\"authorName\":\"drill\",\"authorEmail\":\"drill@localhost\",\"sshKeyPath\":\"\",\"backgroundSync\":false,\"syncIntervalMinutes\":60,\"syncClips\":false,\"lastSyncedAt\":0,\"lastMessage\":\"\"}" | xxd -p | tr -d '\n')
defaults write "$DOMAIN" silvics.sync.settings -data "$HEX"

START=$(date +%s)
rm -f "$LOG" "$OUT"/deselect*.png
ENV_ARGS=(
  SILVICS_SEED=1
  SILVICS_SHOW=ai
  SILVICS_SELECT="稀疏重复优于集中突击"
  SILVICS_SELFTEST=quote-deselect
  SILVICS_CAPTURE="$OUT/deselect.png"
  SILVICS_WINDOW="${SILVICS_DRILL_WINDOW:-1280x900}"
)
[ "${SILVICS_DRILL_DARK:-0}" = "1" ] && ENV_ARGS+=(SILVICS_DARK=1)

env SILVICS_DB="$WORK/db/silvics.sqlite" "${ENV_ARGS[@]}" "$APP/Contents/MacOS/Silvics" \
  > "$OUT/app.log" 2>&1 &
PID=$!

for _ in $(seq 1 60); do
  [ -f "$OUT/deselect-quote-deselect-explicit.png" ] && break
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
sleep 1
kill "$PID" 2>/dev/null || true
wait "$PID" 2>/dev/null || true

echo "== 断言日志（${LOG}，起点 $(date -r "$START" +%H:%M:%S)） =="
grep "\[quote-deselect\]" "$LOG" || echo "（没有 [quote-deselect] 行）"

echo
echo "== 图 =="
ls -l "$OUT"/deselect-quote-deselect-*.png 2>/dev/null || echo "（没有产出图）"
echo
echo "拼并排图： magick +append $OUT/deselect-quote-deselect-before.png $OUT/deselect-quote-deselect-after.png $OUT/side-by-side.png"

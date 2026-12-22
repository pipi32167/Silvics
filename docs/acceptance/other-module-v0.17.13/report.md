# silvics · feat/issue-116-other 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | f13e8cb356697670ecb86897b8d35c2656c2f3f6 |
| 验收时间 | 2026-12-22 14:32 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / 1440×900 pt @2x（菜单整屏为 1230×820 pt @2x） |
| 数据 | 默认主题（苔绿浅色）；「其他」演示数据 4 条（#灵感/#旅行、#书单、#食谱/#家常、无标签）+ 同库 1 篇普通笔记对照；空态为独立空沙箱；全部隔离在 /tmp 沙箱，独立 bundle id 副本启动，不写真实库 / vault / UserDefaults |
| 缓存版本 | 不适用（macOS 原生应用） |
| 验收人 | agent |

## 结论

通过 3 项，不通过 0 项，待确认 0 项，未覆盖 5 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 其他模块状态矩阵（全部 / 笔记对照 / 无标签 / 空态） | 「其他·全部」列 4 篇带标签条目、不混入笔记；「笔记·全部」只有 1 篇普通笔记，其他条目不进来；「其他·无标签」只剩 1 篇无标签条目；空库显示空态与「按 ⌘N 新建」提示（O03 标签隔离、O09 空态） | 通过 | `artifacts/01-other-states-grid.png` |
| 02 | 笔记 / 其他互移的菜单项与文案 | 「其他」模块菜单显示「移到笔记」，「笔记」模块菜单显示「移到其他」，位于「编辑别名…」之后、同一分组内（O02 移动入口） | 通过 | `artifacts/02-menu-move.png` |
| 03 | 「其他」按标签范围筛选（#灵感） | 选标签范围「#灵感」后，范围从「全部 4 篇」变为「#灵感 1 篇」，列表只保留带 #灵感 的条目并选中首条（O03 标签范围与标签隔离） | 通过 | `artifacts/03-other-tag-scope.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| iOS 底部栏第五项「其他」（O10） | 仓库只有 macOS Silvics target，没有 iOS target，本次验收不覆盖 iOS |
| 深色 / 其它主题（苔绿浅色以外） | 按 AGENTS 约定，验收一律只出默认主题（苔绿浅色），不为其它主题花时间取证 |
| 提及 / 孤儿 / 同步往返 / 旧版本兼容（O05 / O06 / O07） | 由 Tests/SilvicsTests/Issue116OtherTests.swift 单测覆盖，无对应截图证据 |
| 新建 / ⌘P / 长标题与长标签（O01 / O04 / O08） | 由 Tests/SilvicsTests/Issue116OtherTests.swift 单测覆盖，无对应截图证据 |
| 移动后 dismissed 提及的处置 | other 类型 scanMentions=false，移动后未链接提及被清空是既有行为，不是本次改动 |

## 复现命令

```bash
# 1) 全量测试（Debug、自有临时库；结果：Executed 1874 tests, with 0 failures (0 unexpected) / TEST SUCCEEDED）
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build \
  CODE_SIGNING_ALLOWED=NO test > /tmp/silvics-test.log 2>&1
grep -E "Executed [0-9]+ tests|TEST (SUCCEEDED|FAILED)" /tmp/silvics-test.log
# 2) 截图沙箱：构建 Debug 产物 → 复制成独立 bundle id 的副本（不改真实 UserDefaults、不碰 /Applications/Silvics.app）→ 隔离沙箱启动 SILVICS_SHOW=other-tag
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build \
  CODE_SIGNING_ALLOWED=NO build
SRC=/Volumes/WD_BLACK_2T/tmp/Xcode/Build/Products/Debug/Silvics.app   # 本机 SYMROOT
DST=/tmp/silvics-issue-116-capture/SilvicsCapture116.app
rm -rf /tmp/silvics-issue-116-capture && mkdir -p /tmp/silvics-issue-116-capture
cp -R "$SRC" "$DST"
mv "$DST/Contents/MacOS/Silvics" "$DST/Contents/MacOS/SilvicsCapture116"
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable SilvicsCapture116" \
  -c "Set :CFBundleIdentifier com.silvics.app.capture116" "$DST/Contents/Info.plist"
codesign --force --deep --sign - --identifier com.silvics.app.capture116 "$DST"
SANDBOX=/tmp/silvics-116-sandbox-tag; rm -rf "$SANDBOX"; mkdir -p "$SANDBOX"
open -n "$DST" \
  --env SILVICS_DB="$SANDBOX/silvics.sqlite" \
  --env SILVICS_VAULT="$SANDBOX/vault" \
  --env SILVICS_NO_SYNC=1 \
  --env SILVICS_SHOW=other-tag \
  --env SILVICS_WINDOW_SIZE=1440x900 \
  --env SILVICS_CAPTURE=/tmp/reports/silvics-issue-116/artifacts/raw/07-other-tag.png \
  --env SILVICS_CAPTURE_FRAME=1
# 等图落盘后按自己的 pid 退出（不按进程名杀用户正在用的 /Applications/Silvics.app）
PID=$(pgrep -f "SilvicsCapture116.app/Contents/MacOS/SilvicsCapture116" || true); [ -n "$PID" ] && kill "$PID"
# 3) 证据拼图与报告（原始单图在 artifacts/raw/）
SC=~/.local/bin/shot-compare; DIR=/tmp/reports/silvics-issue-116; RAW=$DIR/artifacts/raw
$SC init --dir "$DIR" --project silvics --branch feat/issue-116-other --commit f13e8cb356697670ecb86897b8d35c2656c2f3f6
$SC grid "$RAW/01-other-module.png" "$RAW/02-notes-module.png" "$RAW/03-other-untagged.png" "$RAW/04-other-empty.png" \
  --labels "其他·全部（4 篇）" "笔记·全部（对照，1 篇）" "其他·无标签（1 篇）" "其他·空态（0 篇）" \
  --cols 2 --out 01-other-states-grid.png --dir "$DIR" --report
$SC grid "$RAW/05-menu-move-to-notes.png" "$RAW/06-menu-move-to-other.png" \
  --labels "其他·菜单「移到笔记」" "笔记·菜单「移到其他」" \
  --cols 2 --out 02-menu-move.png --dir "$DIR" --report
$SC pair "$RAW/01-other-module.png" "$RAW/07-other-tag.png" \
  --labels "其他·全部（4 篇）" "其他·#灵感（1 篇）" \
  --out 03-other-tag-scope.png --dir "$DIR" --report
$SC finish --dir "$DIR"
```

## 证据图

### 01 其他模块状态矩阵（全部 / 笔记对照 / 无标签 / 空态）

<img src="artifacts/01-other-states-grid.png" alt="01-其他模块状态矩阵全部-笔记对照-无标签-空态" width="640">

[原图](artifacts/01-other-states-grid.png) · 通过 · 判据 「其他·全部」列 4 篇带标签条目、不混入笔记；「笔记·全部」只有 1 篇普通笔记，其他条目不进来；「其他·无标签」只剩 1 篇无标签条目；空库显示空态与「按 ⌘N 新建」提示（O03 标签隔离、O09 空态）

4 张 1440×900 @2x 窗口截图拼成 2×2 状态矩阵，每格带页眉标签；演示数据与空态各用独立 /tmp 沙箱。

### 02 笔记 / 其他互移的菜单项与文案

<img src="artifacts/02-menu-move.png" alt="02-笔记-其他互移的菜单项与文案" width="720">

[原图](artifacts/02-menu-move.png) · 通过 · 判据 「其他」模块菜单显示「移到笔记」，「笔记」模块菜单显示「移到其他」，位于「编辑别名…」之后、同一分组内（O02 移动入口）

两张 1230×820 pt @2x 整屏截图并排（菜单展开态）：左「其他」里是「移到笔记」，右「笔记」里是「移到其他」。

### 03 「其他」按标签范围筛选（#灵感）

<img src="artifacts/03-other-tag-scope.png" alt="03-其他按标签范围筛选灵感" width="720">

[原图](artifacts/03-other-tag-scope.png) · 通过 · 判据 选标签范围「#灵感」后，范围从「全部 4 篇」变为「#灵感 1 篇」，列表只保留带 #灵感 的条目并选中首条（O03 标签范围与标签隔离）

左：全部 4 篇；右：#灵感 1 篇。右图 07-other-tag.png 为本次用 SILVICS_SHOW=other-tag 在隔离沙箱 + 默认主题重拍（1440×900 @2x），与左图同尺寸同主题。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-other-states-grid.png` | 4 张 1440×900 @2x 窗口截图拼成 2×2 状态矩阵，每格带页眉标签；演示数据与空态各用独立 /tmp 沙箱。 | — |
| `artifacts/02-menu-move.png` | 两张 1230×820 pt @2x 整屏截图并排（菜单展开态）：左「其他」里是「移到笔记」，右「笔记」里是「移到其他」。 | — |
| `artifacts/03-other-tag-scope.png` | 左：全部 4 篇；右：#灵感 1 篇。右图 07-other-tag.png 为本次用 SILVICS_SHOW=other-tag 在隔离沙箱 + 默认主题重拍（1440×900 @2x），与左图同尺寸同主题。 | — |

# Silvics · fix/issue-62-clip-edit 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 698117a |
| 验收时间 | 2026-12-01 11:48 CST |
| 环境 | macOS 27 / Debug 构建 / 900x600 pt 窗口 / DPR 2（PNG 1800x1200） |
| 数据 | SILVICS_SEED=1 演示库 22 篇（含 3 篇剪藏，正文 146 字）；隔离库 db/ + 临时 vault/ |
| 缓存版本 | 不涉及（首启播种，未复用缓存） |
| 验收人 | worker（子 agent） |

## 结论

通过 3 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

**根因**：剪藏正文的编辑会话存在 `ClipReaderView` 的 `@State`（`isEditing` / `draftBody`），唯一的保存点在 `.onChange(of: isEditing)` 里调 `flushBodyIfNeeded()`，那一刻 `isEditing` 已是 `false`，而它的首行就是 `guard isEditing`，于是恒假、正文永不落库。

**修法**：编辑会话提到 `AppState`（`clipEditingNoteID` / `clipDraftBody` / `isEditingClipBody`，动作是 `beginClipBodyEdit` / `endClipBodyEdit`），退出编辑态与切走笔记（`select` / `loadNote` 换篇）都按记下的 id 落库；阅读视图只读这三个值，不再依赖 SwiftUI 生命周期。

**单测**：`Issue62ClipEditTests` 6 条全绿（E1 完编辑落库、E2 无改动不写库、E3 编辑中切走先存、E4 重复结束幂等、E5 只读浏览不动正文、E6 只对剪藏生效）；把 `endClipBodyEdit` 改回旧语义时 E1/E3/E4 三条红。全量 `Executed 833 tests, with 0 failures`。

**真机**：`[clip-edit] before=存率高出约 20 个百分点。 after=分点。⏎【#62 编辑生效】 db=分点。⏎【#62 编辑生效】 saved=true`，即下方 C1–C3 三张图（日志：`clip-edit.log`、`clip-edit-debug.log`）。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | C1 剪藏正文编辑前后（缺陷用例） | align 2 + tolerance 8 后差异只剩 3 个区域（标题栏字数、右栏字数、正文末尾新增一行）；工具按 32px 网格切块计 6 块 | 通过 | `artifacts/01-c1-before-after.png` |
| 02 | C2 状态矩阵：编辑前 / 编辑中 / 完成编辑后 | 编辑中右上角是「✓ 完成编辑」且正文末尾有标记；完成后回到只读态、按钮回到「编辑正文」、标记仍在 | 通过 | `artifacts/02-c2-states.png` |
| 03 | C3 完成后正文末尾 4x 细节 | 放大后能认出【#62 编辑生效】，且它是正文最后一行 | 通过 | `artifacts/03-c3-tail-4x.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 剪藏正文含远程图片时保存 | 保存会先走 ClipAttachments.localize 下载图片（有预算与超时），这段里界面已退出编辑态、按旧 note.body 渲染只读态，用户会先看到旧正文再跳到新正文（异步回退）。drill 用的演示正文没有远程图片，没量到这段长度。 |
| 真实鼠标点击「编辑正文」/「完成编辑」按钮 | drill 直接调 beginClipBodyEdit / endClipBodyEdit（就是按钮 action 里调的那两个方法），没有自动化鼠标点击链路；按钮与状态绑定只做了目视（截图里按钮文案随状态变）。 |
| 编辑中直接退出 App | 未测。退出不走 select / loadNote，本次没有为退出路径加保存点；若 onDisappear 不触发，草稿会丢。属已知未覆盖。 |

## 复现命令

```bash
# 1) 构建（必须设 DEVELOPER_DIR）
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd ~/work/dev/Silvics-62-clip-edit
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
# 2) 隔离库 + 临时 vault 跑 drill（先拷一份 .app、改 Bundle ID 重签，避开本机在用的 Silvics）
caffeinate -d -u -t 1800 &
APP=/tmp/reports/silvics-62/Silvics62.app
cp -R /Volumes/WD_BLACK_2T/tmp/Xcode/Build/Products/Debug/Silvics.app "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleName Silvics62" -c "Set :CFBundleExecutable Silvics62" \
  -c "Set :CFBundleIdentifier com.silvics.probe62" "$APP/Contents/Info.plist"
mv "$APP/Contents/MacOS/Silvics" "$APP/Contents/MacOS/Silvics62"
codesign --force --deep --sign - --identifier com.silvics.probe62 "$APP"
rm -rf /tmp/reports/silvics-62/db /tmp/reports/silvics-62/vault
mkdir -p /tmp/reports/silvics-62/db /tmp/reports/silvics-62/vault
rm -f /tmp/silvics-debug.log
SILVICS_DB=/tmp/reports/silvics-62/db/silvics.sqlite \
SILVICS_VAULT=/tmp/reports/silvics-62/vault \
SILVICS_SEED=1 \
SILVICS_SELECT_CLIP=间隔重复 \
SILVICS_CAPTURE=/tmp/reports/silvics-62/out.png \
SILVICS_SELFTEST=clip-edit \
SILVICS_QUIT_AFTER_SELFTEST=1 \
  /tmp/reports/silvics-62/Silvics62.app/Contents/MacOS/Silvics62 > /tmp/reports/silvics-62/clip-edit.log 2>&1
# 立刻存一份调试日志（/tmp/silvics-debug.log 是全局共享文件，别的 Silvics 实例会覆盖）
cp /tmp/silvics-debug.log /tmp/reports/silvics-62/clip-edit-debug.log
grep "\\[clip-edit\\]" /tmp/reports/silvics-62/clip-edit-debug.log
# 输出：before=… after=… db=… saved=true；三张图 out.png / out-clip-edit-typing.png / out-clip-edit.png
# 3) 单测：新用例 + 全量
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO \
  test -only-testing:SilvicsTests/Issue62ClipEditTests > /tmp/silvics-62-green.log 2>&1
grep -E "Test Case.*(passed|failed)" /tmp/silvics-62-green.log

xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO \
  test > /tmp/silvics-62-test.log 2>&1
grep -E "Test Case.*failed|TEST (SUCCEEDED|FAILED)|Executed [0-9]+ tests" /tmp/silvics-62-test.log
# 4) 报告（本文件由它生成；finish 之后补写「结论」段）
shot-compare init --dir /tmp/reports/silvics-62 ...
shot-compare pair  out.png out-clip-edit.png --align 2 --tolerance 8 --with-diff --report ...
shot-compare grid  out.png out-clip-edit-typing.png out-clip-edit.png --cols 3 --report ...
shot-compare crop  out-clip-edit.png --box 350,930,340,110 --zoom 4 --report ...
shot-compare uncovered / repro ...
shot-compare finish --dir /tmp/reports/silvics-62
```

## 证据图

### 01 C1 剪藏正文编辑前后（缺陷用例）

<img src="artifacts/01-c1-before-after.png" alt="01-C1-剪藏正文编辑前后缺陷用例" width="720">

[原图](artifacts/01-c1-before-after.png) · 通过 · 差异 3764 px (0.174%) 区块 6 · 判据 align 2 + tolerance 8 后差异只剩 3 个区域（标题栏字数、右栏字数、正文末尾新增一行）；工具按 32px 网格切块计 6 块

左：打开剪藏时的只读态（146 字）。右：点「完成编辑」后的只读态，正文末尾多出「【#62 编辑生效】」（157 字）。

### 02 C2 状态矩阵：编辑前 / 编辑中 / 完成编辑后

<img src="artifacts/02-c2-states.png" alt="02-C2-状态矩阵编辑前-编辑中-完成编辑后" width="720">

[原图](artifacts/02-c2-states.png) · 通过 · 判据 编辑中右上角是「✓ 完成编辑」且正文末尾有标记；完成后回到只读态、按钮回到「编辑正文」、标记仍在

三态同一篇剪藏：只读 → 编辑（可写、按钮变「完成编辑」）→ 退出编辑后仍能读到刚写的那行。

### 03 C3 完成后正文末尾 4x 细节

<img src="artifacts/03-c3-tail-4x.png" alt="03-C3-完成后正文末尾-4x-细节" width="640">

[原图](artifacts/03-c3-tail-4x.png) · 通过 · 判据 放大后能认出【#62 编辑生效】，且它是正文最后一行

细节放大 1 块 x4

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-c1-before-after.png` | 左：打开剪藏时的只读态（146 字）。右：点「完成编辑」后的只读态，正文末尾多出「【#62 编辑生效】」（157 字）。 | 差异 3764 px (0.174%) 区块 6 |
| `artifacts/02-c2-states.png` | 三态同一篇剪藏：只读 → 编辑（可写、按钮变「完成编辑」）→ 退出编辑后仍能读到刚写的那行。 | — |
| `artifacts/03-c3-tail-4x.png` | 细节放大 1 块 x4 | — |

# Silvics · issue-115-v0.17.20 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 2dcac2b（Mac 基线 0864c25；iOS 985d651 / 代码冻结 2ed5361） |
| 验收时间 | 2026-12-31 11:50 CST |
| 环境 | macOS 27 / Apple 芯片 / Xcode 27.2 / Debug / 目标版本 0.17.20（未发布；截图来自 0.17.19(453) Debug 重签副本） |
| 数据 | 隔离沙箱库 + 隔离 vault + DEBUG fixture（RUN /private/tmp/silvics-run.jzPEuLHQ）；未触碰真实库/vault/偏好/凭据/通用剪贴板/远端 |
| 缓存版本 | 内置盘 RUN /private/tmp/silvics-run.jzPEuLHQ；XCTestDevices 空 |
| 验收人 | pi / ios-worker |

## 结论

通过 7 项，不通过 0 项，待确认 0 项，未覆盖 10 项。

## 验收摘要与关键口径

- 本轮只整理/归档既有证据，不重跑构建、测试、截图，不改源码。
- 视觉验收：覆盖用例 7/7 通过（见下），另有 10 项未覆盖（见「未覆盖」）。图为 `shot-compare` 生成的并排/状态矩阵/局部放大对照图，已逐张目视核对。
- 测试验收：Mac 去重 **2306/2306** 个独立用例（199 个类）至少一次通过；这不是单次运行，源自 bc454ec full + 2dcac2b batch1/batch2 + 2 项强退补测。无任何用例只有失败记录；源码声明与观测一致（199 类 / 2306）。
- 双端严格兼容（iOS `985d651` × Mac `2dcac2b`）：`evidence/strict-both.log` 退出码 0，8/8 场景 PASS，`SUMMARY: scenariosFailed=0 macSideBlockers=0 in 79.10s`。
- 结论：验收证据齐备并**附带已知限制**——无单次全量全绿、swiftlint 未过、真实微信抓取未实拍、冲突面板/手动指引无有效图；详见「未覆盖」与「方法与限制」。

### Mac 分批测试总结（无单次全量全绿）

| 运行 | 提交 | 结果 | 说明 |
| --- | --- | --- | --- |
| `test-accept-full.log` | bc454ec | 901 通过 / 0 失败，exit=75，`** TEST INTERRUPTED **` | 初轮全量在 901 项后为隔离通用剪贴板主动中止；不作为全量通过证据 |
| `test-accept-batch1.log` | 2dcac2b | 41/41 通过，exit=0 | `Issue115ReaderTests` 22 + `Issue79TableFallbackTests` 19 |
| `test-accept-batch2.log` | 2dcac2b | 1403 通过 + 2 外部强退，exit=65 | 跳过 82 个类（通过记录在 bc454ec full）；xcresult 11-17-33：passed 1403 / failed 2 / skipped 0，2 项均为 `Test crashed with signal term.` |
| `test-recheck-two.log`、`test-recheck-two-run2.log` | 2dcac2b | 2/2 通过 ×2，exit=0 | 仅重跑上述 2 项（1.950s/1.557s 与 1.998s/1.543s） |
| 去重覆盖 | 多份日志 | 2306 个独立用例 / 199 类全部至少一次 passed | `failed and never passed anywhere: []`；声明 199 类 2306 方法 = 观测 199 类 2306，`declared_not_observed=0`、`observed_not_declared=0`（`recount.py|txt`、`coverage-final.txt`） |

`2dcac2b` 是 `bc454ec` 的子提交；两者 diff 仅 `Sources/Silvics/UI/NewClipSheet.swift`、`Tests/SilvicsTests/Issue115ReaderTests.swift`、`Tests/SilvicsTests/Issue79TableFallbackTests.swift`。后两者由 batch1 在 `2dcac2b` 重跑通过；batch2 跳过的 82 类在 `bc454ec` full 日志有通过记录。`Issue115ConflictResolutionTests` 12 项、`Issue115SyncCompatibilityTests` 12 项、`SyncSettingsTests` 6 项、`ClipWiringTests` 冲突 4 项在 `test-green-conflict-final.log` 中 34/34 通过；`test-red-clipfix-1.log`（6 tests / 25 failures）→ `test-green-clipfix-2.log` 6/6、`test-green-clipfix-related-final.log` 249/249；`test-int-6.log` 39/39、`test-green-snapshot-link.log` 22/22。

### 失败历史与不可用旧证据（保留）

- `test-red-conflict-app.log`（3 tests / 9 failures）所用内置盘 `VaultSync`/`GitClient` 字节等于 `0864c25`，是旧源码产物，**不可作为当前实现的红证据**；当前红证据是 `test-red-conflict-app-2.log`（3 tests / 15 failures，新同步层 + 旧 AppState）。旧日志保留不动。
- `test-accept-batch2.log` 的 `** TEST FAILED **` 含两项 `Test crashed with signal term.`：没有失败断言、没有崩溃报告，是系统 `loginwindow _LSForceQuitApplication` 对名为 `Silvics` 的测试宿主执行 Force Quit（`evidence-forcequit.txt`，pid 22163 / 27746）；该时刻无 osascript/System Events 证据，发起者未定位。补测两轮 2/2 通过，日志 `test-recheck-two*.log`。
- `test-accept-full.log` 在 901 项后 `** TEST INTERRUPTED **`（exit 75），为修正测试/取证对通用剪贴板的读写而主动中止；不伪造为单次全量通过。
- 其余红/绿/快照路径历史日志（`test-red-snapshot-alias.log`、`test-red-snapshot-link.log`、`test-green-snapshot-link.log` 等）保留在报告目录与 RUN，未删除。

### 双端严格兼容（`evidence/strict-both.log`）

- 命令、两端 HEAD（iOS `985d651`、Mac `2dcac2b`）、`exit_code: 0` 与 8 个场景完整输出见 `evidence/strict-both.log`；`PASS`: roundtrip、mac-new-types、conflict、offline-reject、interruption、clip-switch、mac-clip-off、delete-journal-conflicts（79.10s，`scenariosFailed=0 macSideBlockers=0`）。
- 冲突门槛未弱化：iOS 冲突阻断且远端未推进、跨重开持久化、拒绝陈旧基线、手工解析确认；Mac `conflicts=1 pushed=false remoteMoved=false archives=2`；`syncClips` 重开触发安全阻断；删除/编辑冲突保留本地文本；同日日记冲突手工合并确认。
- 使用隔离本地 bare git 仓库与只读依赖路径；未访问真实 GitHub 远端/凭据。

### 方法与限制（必须与结论一起读）

- **原版与微信图片截图不是微信实拍**：取自隔离 `ClipImageBackfillFixture`（DEBUG，桩渲染/桩下载/现场生成假 PNG，不联网）；原版档为隔离 `ClipSnapshotWebView`，用 `SILVICS_CAPTURE_WEBSNAP=1` + `WKWebView.takeSnapshot` 按窗口坐标叠加回窗口图（离屏 `cacheDisplay`/`dataWithPDF` 拍不到 WebKit 远程层）。真实 WKWebView 内联路径仅由本机回环单测 `testCaptureInlinesWeChatStyleLazyPlaceholderIntoOfflineSnapshot` 覆盖（`LocalHTTPServer`，无外网）；本验收未访问真实微信/外网。
- **粘贴测试**：`testPastedPlainTextKeepsNewlinesAndReopens` 用 `NSPasteboard.withUniqueName()` 私有板写入 CRLF 多行文本，经 `textView.readSelection(from:type:)` 原生粘贴通道进 `NewClipSheet`，经 `ingestPaste` + `save(useAI:false)` 落库并写 vault 文件，再重建空库/新 `AppState` 重开断言换行与空行保留、不伪造快照。**初轮**旧 `Issue79TableFallbackTests` 复制用例读写 `NSPasteboard.general`（`textView.copy(nil)` + tearDown 恢复），`NewClipSheet.onAppear` 在测试/取证环境也会读通用板；`2dcac2b` 已修复：复制用例改私有板 + `writeSelection(to:types:)`，`NewClipSheet.shouldReadSystemPasteboard` 在 `XCTestConfigurationFilePath`/`SILVICS_CAPTURE`/`SILVICS_OFFSCREEN`/`SILVICS_SHOW` 下返回 false（真实启动行为不变），并新增隔离断言 `testNewClipSheetSkipsSystemPasteboardInTestsAndCapture`。此后测试/取证不读写通用剪贴板。
- **截图版本与隔离**：截图来自重签隔离副本 `SilvicsR115A.app`（`com.silvics.app.r115accept`，`SILVICS_NO_SYNC=1 SILVICS_NO_UPDATE=1`，每场景独立库+vault）；图上版本为 `0.17.19 (453)` Debug，目标版本是 `0.17.20`（未发布、未改版本号/未 tag/未推送/未合主干）。真实库修改时间仍 Dec 30 10:44、真实 vault HEAD 仍 `b3163b7`（`RUN/recheck-pre.txt`/`recheck-post.txt`）。
- **截图有效性核对**：`shots-accept/conflict-sheet-raster-0.png` 与空剪藏主窗同字节，`conflict-sheet-raster-1.png` 与 `sync-paused-settings-2.png` 全黑，`sync-paused-settings-0.png` 是空剪藏主窗，`manual.png` 与 `table-reader-wrapped.png` 同字节且 `manual.log` 为空——均不采用、不入库；本报告只采用 `sync-paused-settings-1.png` 的有效设置页图。另有 `table-reader-kern.png`（旧 kern 路径编辑态）保留在 RUN 未入库。
- **未单次全量**：`2dcac2b` 未重跑全部 82 个跳过类；其通过证据引用 `bc454ec` full，并以 `git diff bc454ec 2dcac2b` 的源码变化范围（`NewClipSheet` 与两个测试文件，后者在 batch1 重跑）作为论证。两强退项仅在 `2dcac2b` 补测两轮通过；没有伪造成单次全量通过。

### 评审 F1–F9 处理对照

| 评审项 | 处理 / 现状 |
| --- | --- |
| F1、F4 冲突显式采用与同步暂停 | `1c3071e`、`9f2cbe8`；`test-green-conflict-final.log` 34/34；strict conflict 场景；仅设置页暂停有有效图（07），冲突面板无有效图 |
| F2、F3 红色测试与旧红日志 | 测试已追踪并在 `2dcac2b` 跑绿；旧 `test-red-conflict-app.log` 为旧源码（保留历史），改用 `test-red-conflict-app-2.log`（15 failures） |
| F5 相邻段转义重排 | `b474de9`；图 04；`Issue115ReaderTests` 在 batch1 通过 |
| F6 表格转义 / 源码映射 | `b474de9`；图 03；batch1 通过；旧 kern 路径单测 `testLegacyKernTableAlignsWithHiddenEscapes` 通过 |
| F7 验收报告与合格证据 | 本报告（`shot-compare` 生成并校验，`finish` 返回 0）；`docs/acceptance/issue-115-v0.17.20/` 归档（目标版本未发布） |
| F8 粘贴测试口径 | 私有板 + `readSelection`（见上）；`2dcac2b` 隔离通用剪贴板 |
| F9 文件导入换行归一 | 未实现，保留在「未覆盖」 |

### 归档与证据位置

- 报告目录 `/Volumes/WD_BLACK_2T/tmp/reports/silvics-issue-115-integration/` 保留全部既有证据：`artifacts/raw/` 既有 2560×2000 原图、`artifacts/*.log`、`evidence/strict-both.log`、`evidence/mac-test-batch-summary.txt`，以及本次 `artifacts/01..07*.png`。
- 内置盘 RUN 保留未清理：`/private/tmp/silvics-run.jzPEuLHQ`（测试日志、`evidence-forcequit.txt`、`recount/coverage`、`lint-accept/`、`shots/`、`shots-accept/`、`scenes-accept/` 等）。
- 本仓归档只含 `report.md`、7 张最长边 ≤1280 的派生对照图、`evidence/strict-both.log`、`evidence/mac-test-batch-summary.txt`；整份 ≤2 MB。原始大图与完整日志留在报告目录/RUN，不重复入库。
- **swiftlint 口径**：`lint-accept/lint-delta.txt` 是 `bc454ec` 的 41 个改动文件 252 Error / 570 Warning，对比 `0864c25` 基线 34 个既有文件 183 Error / 498 Warning（+69 Error）；`2dcac2b` 后未重跑，不声称 lint 已过。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 阅读版：4–6 级标题与正文转义隐藏（修改前后） | 4–6 级标题不显示 ####；正文 \[1\]/\[2\] 显示 [1]/[2]；行内代码与代码块保留 \[；默认笔记 3 级上限不变 | 通过 | `artifacts/01-reader-heading-escape-pair.png` |
| 02 | 三档阅读与窄窗：阅读版 / Markdown / 原版 / 900×560 | Markdown 档保留源码反斜杠与 ####；原版档 1–6 级标题与转义渲染一致；窄窗布局不溢出；原版档为隔离 fixture + WKWebView.takeSnapshot 叠加 | 通过 | `artifacts/02-reader-modes-and-narrow-grid.png` |
| 03 | 表格转义：阅读版隐藏反斜杠 / Markdown 保留源码 | 阅读版表格单元格不显示反斜杠（显示 [1]、甲、*重点*）；Markdown 档保留 \[1\] 与 \*重点\*；列宽按显示文本 | 通过 | `artifacts/03-table-escape-pair.png` |
| 04 | 相邻两段转义：光标段落露源码，另一段隐藏（F5） | 光标在第 1 段时第 1 段显示 \[1\]、第 2 段显示 [2]；光标移到第 2 段后交换 | 通过 | `artifacts/04-caret-adjacent-escape-pair.png` |
| 05 | 微信图片补抓·原版：占位转圈 → 本地图（隔离 fixture） | 原版由灰色转圈占位变为本地图，状态行显示「原版快照已更新，正文有 1 张图片已存到本地。」；下方正文与批注引文不变 | 通过 | `artifacts/05-images-original-backfill-pair.png` |
| 06 | 微信图片补抓·阅读版：空白占位 → 本地附件图 | 补抓后阅读版由空白占位显示 vault 内本地图片；图片下方正文保留「图片下方正文与批注锚点保持不变。」 | 通过 | `artifacts/06-images-reader-backfill-pair.png` |
| 07 | 同步暂停：设置页显示暂停原因与笔记冲突入口 | 设置页状态区显示「同步已暂停」、原因「《间隔重复优于集中突击》正文两边都改了，未合并，已留档」与「处理 1 处笔记冲突...」按钮；不显示「已同步」 | 通过 | `artifacts/07-sync-paused-settings-crop.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 真实微信文章抓取 / 屏幕实拍 | 原版档与微信图片补抓截图为隔离夹具 ClipImageBackfillFixture + SILVICS_CAPTURE_WEBSNAP=1 的 WKWebView.takeSnapshot 叠加，非微信实拍、不联网；真实 WKWebView 内联仅由本机回环单测 testCaptureInlinesWeChatStyleLazyPlaceholderIntoOfflineSnapshot 覆盖，未访问真实微信/外网。 |
| 单次全量 xcodebuild test 全绿 | 不存在单次全量全绿：full 在 901 项后因通用剪贴板隔离主动中止（exit 75）；2dcac2b 上 batch1 41 + batch2 1403 通过 + 2 项外部强退，补测 2×2 通过；合并去重 2306/2306（199 类）。batch2 跳过 82 类，其通过记录来自 bc454ec full（源码 diff 仅 NewClipSheet.swift 与两个测试文件，后两者在 2dcac2b 由 batch1 覆盖）。 |
| swiftlint 全绿 | 未通过。RUN/lint-accept/lint-delta.txt 是 bc454ec 的 41 个改动文件：252 Error / 570 Warning，对比 0864c25 基线 34 个既有文件 183 Error / 498 Warning（+69 Error）；2dcac2b 后未重跑，不得声称 lint 已过。 |
| 冲突面板 / 手动指引截图 | shots-accept/conflict-sheet-raster-0 与空剪藏主窗同字节、-1 与 sync-paused-settings-2 全黑、manual.png 与 table-reader-wrapped 同字节且 manual.log 为空 -> 未取得有效图，均未入库；仅设置页暂停状态已截图，冲突面板与手动指引行为由单测与 strict 日志覆盖。 |
| 真实键盘路径与 Full Keyboard Access / tooltip / 4–6 级大纲 | ClipReaderPaging 的窗口 NSEvent monitor 与 WKWebView keyDown 仅单测直接调 handler/keyDown；未做真机按键与 FKA 第一响应者取证；ClipOriginalCopy tooltip 与 4–6 级大纲未截图。 |
| 非笔记冲突一键保留本机 / 标题冲突专用界面 | 按 Mac 交接未实现；模板/附件/原页/删除/元数据冲突只有安全指引与 Core API，界面只显示暂停原因与指引；无对应 UI 截图。 |
| 文件导入换行归一（评审 F9） | ClipFileImport 未对拖入的 .md/.txt/PDF 做换行归一，不在 #115 已提交修复范围；仅粘贴路径有归一与测试。 |
| 真实 GitHub 远端 / 凭据 / 通用剪贴板 / 其它主题 | 双端 strict 只用本地 bare 仓库，未触碰真实远端与凭据；未读写通用剪贴板（2dcac2b 隔离修复）；按约定只验默认苔绿浅色主题，深色/其他主题未验。 |
| 两项 batch2 强退的发起者 | 只确认系统 loginwindow 对名为 Silvics 的测试宿主执行 Force Quit（无崩溃报告、无失败断言），未定位发起者；该时刻无 osascript/System Events 证据。 |
| 历史临时目录清理 | 未清理历史遗留 $TMPDIR/silvics-tests-*；本轮保留 RUN 供父级核查。 |

## 复现命令

```bash
# 本轮只归档既有证据，以下命令本轮未重跑（均为既有日志记录）
$RUN/xcb.sh "$RUN" test -only-testing:SilvicsTests/Issue79TableFallbackTests -only-testing:SilvicsTests/Issue115ReaderTests   # batch1：41/41
$RUN/run-batch2.sh   # batch2：82 类跳过 + 1403 通过 + 2 强退（2 强退原因见 RUN/evidence-forcequit.txt）
$RUN/xcb.sh "$RUN" test-without-building -only-testing:SilvicsTests/Issue115SyncCompatibilityTests/testLocalDeleteWithRemoteMetadataOnlyEditResurrectsRemoteInsteadOfLosingEdit -only-testing:SilvicsTests/Issue115SyncCompatibilityTests/testUnsafeRemotePathsAndLocalSymlinksBlockSyncWithoutWritingOutsideVault   # 补测 2×2，两轮均 exit=0
SILVICS_COMPAT_LIBGIT2=/Volumes/WD_BLACK_2T/tmp/silvics-115-refresh-derived/SourcePackages/checkouts/libgit2 SILVICS_COMPAT_GRDB=/Volumes/WD_BLACK_2T/work/million/Silvics/.build/SourcePackages/checkouts/GRDB.swift SILVICS_COMPAT_MARKDOWN=/Volumes/WD_BLACK_2T/work/million/Silvics/.build/SourcePackages/checkouts/swift-markdown SILVICS_COMPAT_CMARK=/Volumes/WD_BLACK_2T/work/million/Silvics/.build/SourcePackages/checkouts/swift-cmark DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer Tools/SyncCompat/run.sh --strict-mac-gaps --mac-repo /Volumes/WD_BLACK_2T/work/dev/Silvics-issue-115-integration --ios-repo /Volumes/WD_BLACK_2T/projects/worktrees/Silvics-iOS-115-integration --work /Volumes/WD_BLACK_2T/tmp/silvics-115-final-both   # 8/8 场景 PASS，exit=0
见 RUN/capture-accept.sh、capture115.sh、capture-int.sh；原版叠图用 SILVICS_CAPTURE_WEBSNAP=1 + WKWebView.takeSnapshot；本次未重跑截图
```

## 证据图

### 01 阅读版：4–6 级标题与正文转义隐藏（修改前后）

<img src="artifacts/01-reader-heading-escape-pair.png" alt="01-阅读版46-级标题与正文转义隐藏修改前后" width="640">

[原图](artifacts/01-reader-heading-escape-pair.png) · 通过 · 判据 4–6 级标题不显示 ####；正文 \[1\]/\[2\] 显示 [1]/[2]；行内代码与代码块保留 \[；默认笔记 3 级上限不变

左：4–6 级标题仍是 ####，正文与脚注显示 \[1\]/\[2\]。右：1–6 级标题按级排版，正文转义隐藏，行内代码与代码块保留反斜杠。

### 02 三档阅读与窄窗：阅读版 / Markdown / 原版 / 900×560

<img src="artifacts/02-reader-modes-and-narrow-grid.png" alt="02-三档阅读与窄窗阅读版-Markdown-原版-900560" width="618">

[原图](artifacts/02-reader-modes-and-narrow-grid.png) · 通过 · 判据 Markdown 档保留源码反斜杠与 ####；原版档 1–6 级标题与转义渲染一致；窄窗布局不溢出；原版档为隔离 fixture + WKWebView.takeSnapshot 叠加

左上：阅读版 1–6 级标题与转义隐藏。右上：Markdown 档保留 #### 与 \[1\]/\[2\]。左下：原版档（ClipSnapshotWebView fixture；用 WKWebView.takeSnapshot 叠回窗口图，非微信实拍）。右下：900×560 窄窗仍正常换行。

### 03 表格转义：阅读版隐藏反斜杠 / Markdown 保留源码

<img src="artifacts/03-table-escape-pair.png" alt="03-表格转义阅读版隐藏反斜杠-Markdown-保留源码" width="720">

[原图](artifacts/03-table-escape-pair.png) · 通过 · 判据 阅读版表格单元格不显示反斜杠（显示 [1]、甲、*重点*）；Markdown 档保留 \[1\] 与 \*重点\*；列宽按显示文本

左：阅读版表格与相邻脚注行隐藏反斜杠。右：Markdown 档保留 \[1\]、\[2\]、\[1\] 与 \*重点\* 源码。

### 04 相邻两段转义：光标段落露源码，另一段隐藏（F5）

<img src="artifacts/04-caret-adjacent-escape-pair.png" alt="04-相邻两段转义光标段落露源码另一段隐藏F5" width="720">

[原图](artifacts/04-caret-adjacent-escape-pair.png) · 通过 · 判据 光标在第 1 段时第 1 段显示 \[1\]、第 2 段显示 [2]；光标移到第 2 段后交换

左：第 1 段露 \[1\]，第 2 段隐藏。右：第 1 段隐藏，第 2 段露 \[2\]。证明相邻两段都含转义时也会重排。

### 05 微信图片补抓·原版：占位转圈 → 本地图（隔离 fixture）

<img src="artifacts/05-images-original-backfill-pair.png" alt="05-微信图片补抓原版占位转圈--本地图隔离-fixture" width="640">

[原图](artifacts/05-images-original-backfill-pair.png) · 通过 · 判据 原版由灰色转圈占位变为本地图，状态行显示「原版快照已更新，正文有 1 张图片已存到本地。」；下方正文与批注引文不变

fixture 桩渲染/桩下载，不联网、非真实微信文章实拍；真实 WKWebView 内联由本机回环单测 testCaptureInlinesWeChatStyleLazyPlaceholderIntoOfflineSnapshot 覆盖。

### 06 微信图片补抓·阅读版：空白占位 → 本地附件图

<img src="artifacts/06-images-reader-backfill-pair.png" alt="06-微信图片补抓阅读版空白占位--本地附件图" width="640">

[原图](artifacts/06-images-reader-backfill-pair.png) · 通过 · 判据 补抓后阅读版由空白占位显示 vault 内本地图片；图片下方正文保留「图片下方正文与批注锚点保持不变。」

截图来自 ClipImageBackfillFixture（旧剪藏远程图 → 真实 refreshClipSnapshot 路径 + 桩渲染/下载），非真实微信页面抓取。

### 07 同步暂停：设置页显示暂停原因与笔记冲突入口

<img src="artifacts/07-sync-paused-settings-crop.png" alt="07-同步暂停设置页显示暂停原因与笔记冲突入口" width="640">

[原图](artifacts/07-sync-paused-settings-crop.png) · 通过 · 判据 设置页状态区显示「同步已暂停」、原因「《间隔重复优于集中突击》正文两边都改了，未合并，已留档」与「处理 1 处笔记冲突...」按钮；不显示「已同步」

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-reader-heading-escape-pair.png` | 左：4–6 级标题仍是 ####，正文与脚注显示 \[1\]/\[2\]。右：1–6 级标题按级排版，正文转义隐藏，行内代码与代码块保留反斜杠。 | — |
| `artifacts/02-reader-modes-and-narrow-grid.png` | 左上：阅读版 1–6 级标题与转义隐藏。右上：Markdown 档保留 #### 与 \[1\]/\[2\]。左下：原版档（ClipSnapshotWebView fixture；用 WKWebView.takeSnapshot 叠回窗口图，非微信实拍）。右下：900×560 窄窗仍正常换行。 | — |
| `artifacts/03-table-escape-pair.png` | 左：阅读版表格与相邻脚注行隐藏反斜杠。右：Markdown 档保留 \[1\]、\[2\]、\[1\] 与 \*重点\* 源码。 | — |
| `artifacts/04-caret-adjacent-escape-pair.png` | 左：第 1 段露 \[1\]，第 2 段隐藏。右：第 1 段隐藏，第 2 段露 \[2\]。证明相邻两段都含转义时也会重排。 | — |
| `artifacts/05-images-original-backfill-pair.png` | fixture 桩渲染/桩下载，不联网、非真实微信文章实拍；真实 WKWebView 内联由本机回环单测 testCaptureInlinesWeChatStyleLazyPlaceholderIntoOfflineSnapshot 覆盖。 | — |
| `artifacts/06-images-reader-backfill-pair.png` | 截图来自 ClipImageBackfillFixture（旧剪藏远程图 → 真实 refreshClipSnapshot 路径 + 桩渲染/下载），非真实微信页面抓取。 | — |
| `artifacts/07-sync-paused-settings-crop.png` | 细节放大 1 块 x2 | — |

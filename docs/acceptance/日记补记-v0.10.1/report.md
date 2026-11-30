# Silvics · feat/issue-59-backdate 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | ae257db |
| 验收时间 | 2026-11-30 17:08 CST |
| 环境 | macOS 27.2 / arm64 / Xcode 27.2 / Debug 构建（CODE_SIGNING_ALLOWED=NO） |
| 数据 | 隔离副本 SilvicsBackdate.app（bundle id com.silvics.app.backdate-capture）+ 临时库 /tmp/reports/silvics-59-db/*.sqlite + 临时 vault /tmp/reports/silvics-59-vault* |
| 缓存版本 | 新构建，无缓存依赖 |
| 验收人 | worker |

## 结论

通过 9 项，不通过 0 项，待确认 0 项，未覆盖 1 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | S1 面板·该日缺失 —— 通过 | 面板标题「补记日记」；日期 2026/11/20 + 周五；结论「这一天还没有日记。会新建一篇，模板：工作、生活。会从 11-19 带入 4 条未完成待办。」；灰字提示「11-21 的日记已存在，不会改动它。」；按钮为「补记」。带入条数是真并入数：11-19 的 4 条在骨架里都没有，所以仍是 4（R1） | 通过 | `artifacts/01-S1-面板-该日缺失.png` |
| 02 | S2 面板·该日已有 —— 通过 | 日期 2026/11/19 + 周四；只显示一句结论「这一天已有日记，点「打开」直接进去。」；主按钮为「打开」；不再显示「11-21 的日记已存在，不会改动它。」这类灰字提示（R3） | 通过 | `artifacts/02-S2-面板-该日已有.png` |
| 03 | S3 面板·深色外观 —— 通过 | 同一状态（该日缺失 + 带入 4 条 + 下一篇已存在）在深色外观下完整可读：标题、日期、结论、灰字提示、取消/补记的层级与浅色版一致 | 通过 | `artifacts/03-S3-面板-深色.png` |
| 04 | S4 补记结果·侧栏多一行 + 状态栏带入提示 —— 通过 | 侧栏日记列表出现 2026-11-20（周五·未完成 4 条）并被选中，夹在 11-21 与 11-19 之间；状态栏写「已建 2026-11-20 的日记，从 11-19 带入 4 条。」；右栏「融合自 2026-11-19、未完成 4 条」与正文里的 4 条一致（R1 的真并入数） | 通过 | `artifacts/04-S4-补记结果.png` |
| 05 | S5 列表空态文案·日记为空 —— 通过 | 空库时列表写「还没有日记。按 ⌘⇧J 打开今天，或按 ⇧⌘D 补记某天。」；底部新建行右端有日历按钮作为鼠标入口；中栏空态写「选一篇日记，⌘⇧J 打开今天，⇧⌘D 补记某天」（R4） | 通过 | `artifacts/05-S5-空态文案-还没有日记.png` |
| 06 | S5 列表空态文案·今天没有日记 —— 通过 | 有日记但今天没建时列表写「今天还没有日记。⌘⇧J 建一篇，⇧⌘D 补记别的日子。」，与上一条区分开，不误说「还没有日记」；同样的补记按钮在新建行右端 | 通过 | `artifacts/06-S5-空态文案-今天没有日记.png` |
| 07 | S6 补记后待办总览包含该篇 —— 通过 | 待办总览 4 行全部来自补记的 11-20：「最近 11-20 · 共 2 天」，右侧跳转日期 2026-11-20；补记当天就是这些条目的最近出现日 | 通过 | `artifacts/07-S6-待办总览.png` |
| 08 | S7 面板·模板为空 + 上一篇有待办 —— 通过 | 临时 vault 里没有模板，11-19 有 2 条未完成项：结论同时出现两句「这一天还没有日记。会新建一篇空日记（没有模板）。会从 11-19 带入 2 条未完成待办。」；按钮为「补记」（R2） | 通过 | `artifacts/08-S7-面板-模板为空也报带入.png` |
| 09 | S8 笔记模块·底部新建行 —— 通过 | 笔记模块列表正常（全部 2：遗忘曲线决定复习时机 / 稀疏重复优于集中突击，标题与摘要都在）；底部新建行只写「+ 新建笔记」，右端没有日历按钮 —— 与 05/06 日记模块的 list-backdate 对照（R6 回归） | 通过 | `artifacts/09-S8-笔记模块新建行.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 模板为空 + 上一篇有未完成项 | §4.4：结论由「模板句 + 带入句」两句拼成，模板为空时也照样说带入条数 | 模板句给「会新建一篇空日记（没有模板）」，带入句给「会从 11-19 带入 2 条未完成待办」，两句紧挨着显示 | 已修复 | `artifacts/08-S7-面板-模板为空也报带入.png` |
| 带入条数的口径 | §4.4 / §5.5：carryCount = 真并入数（与 journalNote 同一套骨架 + 同一个 JournalMerge.merge） | backdatePreview 用 JournalTemplates.skeleton + JournalMerge.merge(...).added 计算；骨架里已有的同名待办被判重跳过，不再报来源条数 | 已修复 | `artifacts/04-S4-补记结果.png` |
| 已有日记时的灰字提示 | §4.4：灰字提示只在该日没有日记时出现 | exists 为真时只留「这一天已有日记，点「打开」直接进去。」，「下一篇已存在」「就是今天」都不再显示 | 已修复 | `artifacts/02-S2-面板-该日已有.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 未来日期不可选（B01） | DatePicker 的 range 是 ...Date()，未来日期在选择器里点不到、也输不进去；静态截图无法证明「选不到」。该判据落在单测：JournalBackdateTests.testBackfillRejectsFutureDay 断言 backfillJournal 返回 nil、backdateError 非空且不落文件。 |

## 复现命令

```bash
caffeinate -d -u -t 900 &
# 1) 隔离副本：拷 App、改 bundle id 与可执行名、重签
cp -R /Volumes/WD_BLACK_2T/tmp/Xcode/Build/Products/Debug/Silvics.app /tmp/reports/silvics-59-capture/SilvicsBackdate.app
cd /tmp/reports/silvics-59-capture/SilvicsBackdate.app/Contents && mv MacOS/Silvics MacOS/SilvicsBackdate
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.silvics.app.backdate-capture" -c "Set :CFBundleName SilvicsBackdate" -c "Set :CFBundleExecutable SilvicsBackdate" Info.plist
codesign --force --deep --sign - --identifier com.silvics.app.backdate-capture /tmp/reports/silvics-59-capture/SilvicsBackdate.app
# 2) 临时 vault（seed.sh 生成 main / s7 / s8 / s5 四份），并用 setvault.sh 把副本的 vaultPath 指过去
/tmp/reports/silvics-59-capture/seed.sh
/tmp/reports/silvics-59-capture/setvault.sh /tmp/reports/silvics-59-vault
# 3) 每次都用 --env SILVICS_DB=<临时库> --env SILVICS_VAULT=<临时 vault>，绝不碰 ~/Library/Application Support/Silvics
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/main.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_SHOW=backdate --env SILVICS_BACKDATE=2026-11-20   # S1
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/main.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_SHOW=backdate --env SILVICS_BACKDATE=2026-11-19   # S2
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/main.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_DARK=1 --env SILVICS_SHOW=backdate --env SILVICS_BACKDATE=2026-11-20   # S3
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/main.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_SHOW=backdate-result --env SILVICS_BACKDATE=2026-11-20   # S4（会真的建出 11-20）
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/main.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_LIST_WIDTH=360 --env SILVICS_SHOW=module-journal   # S5（今天没有日记）
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/s5.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault-s5 --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_LIST_WIDTH=360 --env SILVICS_SHOW=module-journal   # S5（还没有日记，空库）
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/main.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_SHOW=todo-overview   # S6
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/s7.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault-s7 --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_SHOW=backdate --env SILVICS_BACKDATE=2026-11-20   # S7（模板为空 + 上一篇有待办）
open /tmp/reports/silvics-59-capture/SilvicsBackdate.app --env SILVICS_DB=/tmp/reports/silvics-59-db/s8.sqlite --env SILVICS_VAULT=/tmp/reports/silvics-59-vault-s8 --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_WINDOW=1400x900 --env SILVICS_LIST_WIDTH=360 --env SILVICS_SHOW=module-notes   # S8（笔记模块底部新建行）
# 4) 抓图：screencapture -l<窗口号>（App 自绘对侧栏材质会画成黑块，见 HANDOFF §7）
```

## 证据图

### 01 S1 面板·该日缺失 —— 通过

<img src="artifacts/01-S1-面板-该日缺失.png" alt="01-S1-面板该日缺失--通过" width="640">

[原图](artifacts/01-S1-面板-该日缺失.png) · 通过 · 判据 面板标题「补记日记」；日期 2026/11/20 + 周五；结论「这一天还没有日记。会新建一篇，模板：工作、生活。会从 11-19 带入 4 条未完成待办。」；灰字提示「11-21 的日记已存在，不会改动它。」；按钮为「补记」。带入条数是真并入数：11-19 的 4 条在骨架里都没有，所以仍是 4（R1）

细节放大 1 块 x2

### 02 S2 面板·该日已有 —— 通过

<img src="artifacts/02-S2-面板-该日已有.png" alt="02-S2-面板该日已有--通过" width="640">

[原图](artifacts/02-S2-面板-该日已有.png) · 通过 · 判据 日期 2026/11/19 + 周四；只显示一句结论「这一天已有日记，点「打开」直接进去。」；主按钮为「打开」；不再显示「11-21 的日记已存在，不会改动它。」这类灰字提示（R3）

细节放大 1 块 x2

### 03 S3 面板·深色外观 —— 通过

<img src="artifacts/03-S3-面板-深色.png" alt="03-S3-面板深色外观--通过" width="640">

[原图](artifacts/03-S3-面板-深色.png) · 通过 · 判据 同一状态（该日缺失 + 带入 4 条 + 下一篇已存在）在深色外观下完整可读：标题、日期、结论、灰字提示、取消/补记的层级与浅色版一致

细节放大 1 块 x2

### 04 S4 补记结果·侧栏多一行 + 状态栏带入提示 —— 通过

<img src="artifacts/04-S4-补记结果.png" alt="04-S4-补记结果侧栏多一行--状态栏带入提示--通过" width="640">

[原图](artifacts/04-S4-补记结果.png) · 通过 · 判据 侧栏日记列表出现 2026-11-20（周五·未完成 4 条）并被选中，夹在 11-21 与 11-19 之间；状态栏写「已建 2026-11-20 的日记，从 11-19 带入 4 条。」；右栏「融合自 2026-11-19、未完成 4 条」与正文里的 4 条一致（R1 的真并入数）

细节放大 2 块 x2

### 05 S5 列表空态文案·日记为空 —— 通过

<img src="artifacts/05-S5-空态文案-还没有日记.png" alt="05-S5-列表空态文案日记为空--通过" width="493">

[原图](artifacts/05-S5-空态文案-还没有日记.png) · 通过 · 判据 空库时列表写「还没有日记。按 ⌘⇧J 打开今天，或按 ⇧⌘D 补记某天。」；底部新建行右端有日历按钮作为鼠标入口；中栏空态写「选一篇日记，⌘⇧J 打开今天，⇧⌘D 补记某天」（R4）

细节放大 3 块 x2

### 06 S5 列表空态文案·今天没有日记 —— 通过

<img src="artifacts/06-S5-空态文案-今天没有日记.png" alt="06-S5-列表空态文案今天没有日记--通过" width="590">

[原图](artifacts/06-S5-空态文案-今天没有日记.png) · 通过 · 判据 有日记但今天没建时列表写「今天还没有日记。⌘⇧J 建一篇，⇧⌘D 补记别的日子。」，与上一条区分开，不误说「还没有日记」；同样的补记按钮在新建行右端

细节放大 2 块 x2

### 07 S6 补记后待办总览包含该篇 —— 通过

<img src="artifacts/07-S6-待办总览.png" alt="07-S6-补记后待办总览包含该篇--通过" width="640">

[原图](artifacts/07-S6-待办总览.png) · 通过 · 判据 待办总览 4 行全部来自补记的 11-20：「最近 11-20 · 共 2 天」，右侧跳转日期 2026-11-20；补记当天就是这些条目的最近出现日

细节放大 1 块 x2

### 08 S7 面板·模板为空 + 上一篇有待办 —— 通过

<img src="artifacts/08-S7-面板-模板为空也报带入.png" alt="08-S7-面板模板为空--上一篇有待办--通过" width="640">

[原图](artifacts/08-S7-面板-模板为空也报带入.png) · 通过 · 判据 临时 vault 里没有模板，11-19 有 2 条未完成项：结论同时出现两句「这一天还没有日记。会新建一篇空日记（没有模板）。会从 11-19 带入 2 条未完成待办。」；按钮为「补记」（R2）

细节放大 1 块 x2

### 09 S8 笔记模块·底部新建行 —— 通过

<img src="artifacts/09-S8-笔记模块新建行.png" alt="09-S8-笔记模块底部新建行--通过" width="440">

[原图](artifacts/09-S8-笔记模块新建行.png) · 通过 · 判据 笔记模块列表正常（全部 2：遗忘曲线决定复习时机 / 稀疏重复优于集中突击，标题与摘要都在）；底部新建行只写「+ 新建笔记」，右端没有日历按钮 —— 与 05/06 日记模块的 list-backdate 对照（R6 回归）

细节放大 2 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-S1-面板-该日缺失.png` | 细节放大 1 块 x2 | — |
| `artifacts/02-S2-面板-该日已有.png` | 细节放大 1 块 x2 | — |
| `artifacts/03-S3-面板-深色.png` | 细节放大 1 块 x2 | — |
| `artifacts/04-S4-补记结果.png` | 细节放大 2 块 x2 | — |
| `artifacts/05-S5-空态文案-还没有日记.png` | 细节放大 3 块 x2 | — |
| `artifacts/06-S5-空态文案-今天没有日记.png` | 细节放大 2 块 x2 | — |
| `artifacts/07-S6-待办总览.png` | 细节放大 1 块 x2 | — |
| `artifacts/08-S7-面板-模板为空也报带入.png` | 细节放大 1 块 x2 | — |
| `artifacts/09-S8-笔记模块新建行.png` | 细节放大 2 块 x2 | — |

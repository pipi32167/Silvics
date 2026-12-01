# silvics-issue61 · fix/issue-61-marks 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | c72af42（发版前 HEAD） |
| 验收时间 | 2026-12-01 13:45 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4；窗口通道取证（SILVICS_CAPTURE + SILVICS_SELFTEST=prefix-edit / fence-caret），落点走 characterIndexForInsertion，不走 mouseDown 跟踪循环 |
| 数据 | 隔离库 /tmp/61-report/db.sqlite（列表演示笔记）与 /tmp/61-report6/db.sqlite（《围栏行取证》）；SILVICS_SHOW=lists / fence-demo 灌演示笔记，SILVICS_SELFTEST=prefix-edit / fence-caret 各跑一遍 |
| 缓存版本 | 不涉及（每次冷起编辑器与演示库） |
| 验收人 | pi agent |
| 测试 | /tmp/silvics-test-61d.log：Executed 889 tests, with 0 failures |

## 结论

通过 4 项，不通过 0 项，待确认 0 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 点压宽前缀内部：插入点归到正文起点 | 两图 0 差异像素（容差 8 / align 2）＝ 吸附只动选区、排版不变（S68 不变）；插入点归位由 selftest ① 的 caret 数字给出（修复后 index=24 → caret=30 = 正文起点） | 通过 | `artifacts/01-点内部-pair.png` |
| 02 | 点内部后打字：复选框还在、字进正文 | 待办行的复选框像素仍在（修复后）；修复前该行变成方括号源码、字符插进标记里（行首出现「乙[]」），复选框整块消失 | 通过 | `artifacts/02-打字后复选框-pair.png` |
| 03 | 正文起点退格：整段前缀一次删掉 | 修复后该行只剩正文（乙待办复选框改成浮层）、前缀整段消失、正文左缘回到行首 0 pt；修复前插入点停在前缀起点（行首），一次退格把上一行的换行吃掉，两条待办并成一行，行内露出可见的方括号 | 通过 | `artifacts/03-正文起点退格-pair.png` |
| 04 | 围栏行插入点：光标进入后字号与行高一起恢复 | 折殁态 0.1 pt 字号 / 1 pt 行高 / 插入点框 1 pt → 光标进入后 13.5 pt 字号 / 正文行高（min=max=0）/ 插入点框 16 pt；两图差异 177184 px 全落在两块代码区（区块 x1344 y320 w1184 h96 等 3 块），正文段落 0 差异像素 | 通过 | `artifacts/04-围栏行插入点-pair.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 围栏代码行的插入点 | S65：光标落在该行才恢复原文（字号、行高、字色一起） | 已修复。修复前：光标进围栏行只恢复字色（alpha 0.50），字号留 0.1 pt、行高留 1 pt、插入点框 1 pt 高（光标落在看不见的位置）。修复后：进入整行恢复原文 —— font=13.50 / kern=0.00 / lineH=0.0/0.0 / 插入点框 16.0 pt，离开折回 0.10 / 1.0 | 已修复 | `artifacts/fence-caret-metrics-fixed.txt` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 深色外观下的同一组截图 | 本批截图只取浅色外观；折叠前缀的压宽是字号 + kern，与外观无关，深色下未单独取证 |
| ⌘← / ⌥← 越过前缀的截图 | 方向键行为只有 XCTest（testArrowLeftAtBodyStartSkipsToPreviousLineEnd / testOptionArrowLeftNeverStopsInsidePrefix），截图通道没有对应 selftest |
| 滚动位置在围栏行折殁 / 露出时的前后对照 | 只量到整篇重排的耗时（77 字笔记 0.5–2 ms，artifacts/fence-caret-restyle-trace.txt）；进入围栏行本身就多出一行高度（S65 语义），滚动位置没有做前后对照取证 |
| 两条围栏行之间直接移动的截图对照 | 截图通道（SILVICS_SELFTEST=fence-caret）只把光标放进一条围栏行；从 ```swift 直接移到收尾的 ``` 这条路径只有 XCTest 覆盖（testCaretMovingBetweenTwoFenceLinesRevealsTheSecondOne），判据与单条一致（代码字号 13.5 pt / 正文行高 0 / 插入点框 > 10 pt），没有另拍像素对照 |

## 复现命令

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build SYMROOT=$PWD/.build/Build/Products OBJROOT=$PWD/.build/Build/Intermediates.noindex CODE_SIGNING_ALLOWED=NO test
rm -rf /tmp/61-report; SILVICS_DB=/tmp/61-report/db.sqlite SILVICS_VAULT=/tmp/61-report/vault SILVICS_NO_KEYCHAIN=1 SILVICS_SHOW=lists SILVICS_SELECT=待办 SILVICS_CAPTURE=/tmp/61-report/prefix-edit.png SILVICS_SELFTEST=prefix-edit open .build/Build/Products/Debug/Silvics.app
grep "\[prefix\]" /tmp/silvics-debug.log   # ① 落点/吸附后 caret ② 打字后是否仍是待办 ③ 退格删了什么
git checkout 817844f -- Sources/Silvics/UI/EditorView.swift Sources/Silvics/App/DebugCapture.swift && mv Sources/Silvics/EditorKit/CollapsedPrefix.swift /tmp && xcodegen generate && xcodebuild ... build && <同上 open 命令>   # 复现「修复前」截图；跑完 git checkout HEAD -- 那两个文件并搬回 CollapsedPrefix.swift
rm -rf /tmp/61-report6; open -n /tmp/silvics-61c-app/Silvics61C.app --env SILVICS_DB=/tmp/61-report6/db.sqlite --env SILVICS_NO_KEYCHAIN=1 --env SILVICS_SHOW=fence-demo --env SILVICS_CAPTURE=/tmp/61-report6/fence.png --env SILVICS_SELFTEST=fence-caret --stdout /tmp/61-report6/app.log   # 出 fence-fence-caret-before.png / -after.png；grep "\[fence\]" /tmp/silvics-debug.log 看字号与行高
注意：`SILVICS_VAULT` 会写进共享的 `com.silvics.app` 同步设置（不是单进程的临时状态）。本次取证曾把它指到 /tmp/61-report2/vault，跑完已把 vaultPath 改回 /Users/million/Documents/Silvics Vault；后续取证不要用这个变量，库用 SILVICS_DB 隔离即可。
cp -R /Volumes/WD_BLACK_2T/tmp/Xcode/Build/Products/Debug/Silvics.app /tmp/silvics-61c-app/Silvics61C.app && cd /tmp/silvics-61c-app/Silvics61C.app/Contents && plutil -replace CFBundleIdentifier -string com.silvics.app.61c Info.plist && plutil -replace CFBundleName -string Silvics61C Info.plist && plutil -replace CFBundleExecutable -string Silvics61C Info.plist && mv MacOS/Silvics MacOS/Silvics61C && codesign --force --deep --sign - --identifier com.silvics.app.61c /tmp/silvics-61c-app/Silvics61C.app   # 拷一份改 bundle id 再重签：不与本机在用的 Silvics 抢 UserDefaults / 窗口，取证不会写到用户的库或同步设置
```

## 证据图

### 01 点压宽前缀内部：插入点归到正文起点

<img src="artifacts/01-点内部-pair.png" alt="01-点压宽前缀内部插入点归到正文起点" width="720">

[原图](artifacts/01-点内部-pair.png) · 通过 · 判据 两图 0 差异像素（容差 8 / align 2）＝ 吸附只动选区、排版不变（S68 不变）；插入点归位由 selftest ① 的 caret 数字给出（修复后 index=24 → caret=30 = 正文起点）

点的是同一处（- [ ] 前缀内部）。两图逐像素相同：前缀本来就被压到 ≈ 0 宽，插入点没有画进截图。插入点归位看日志：修复前（旧实现，单测同款输入 - [ ] 甲）点内部 → caret=5，停在标记里、正文起点=6；修复后 ① 落点 index=24 → 吸附后 caret=30 = 正文起点=30（artifacts/prefix-log-after.txt、artifacts/matrix-before.log）

### 01 差异热图：点前缀内部 0 px 差异——吸附只动选区，没有把标记露出来，也没有重排

<img src="artifacts/01-点内部-diff.png" alt="01-差异热图点前缀内部-0-px-差异吸附只动选区没有把标记露出来也没有重排" width="720">

[原图](artifacts/01-点内部-diff.png) · 差异 0 px (0.000%) 区块 0

### 01 细节 4x：待办行首。左右都是复选框 + 正文，没有半截标记；插入点不在截图里（见上面日志数字）

<img src="artifacts/01-点内部-crop.png" alt="01-细节-4x待办行首左右都是复选框--正文没有半截标记插入点不在截图里见上面日志数字" width="640">

[原图](artifacts/01-点内部-crop.png) · 

### 02 点内部后打字：复选框还在、字进正文

<img src="artifacts/02-打字后复选框-pair.png" alt="02-点内部后打字复选框还在字进正文" width="720">

[原图](artifacts/02-打字后复选框-pair.png) · 通过 · 判据 待办行的复选框像素仍在（修复后）；修复前该行变成方括号源码、字符插进标记里（行首出现「乙[]」），复选框整块消失

两侧都在同一处敲了「乙」。左：- [ ]乙 待办…，复选框消失、方括号复宽露出；右：- [ ] 乙待办…，复选框照画，字进正文。日志：修复前 ① caret=5 → 打出 - [ ]乙 甲（不再是待办）；修复后 ② caret=31、仍是待办=true、行=- [ ] 乙待办…

### 02 差异热图：6631 px 全在待办行——复选框那一格 x=1312 w=32 h=64，其余两行与正文段 0 差异

<img src="artifacts/02-打字后复选框-diff.png" alt="02-差异热图6631-px-全在待办行复选框那一格-x1312-w32-h64其余两行与正文段-0-差异" width="720">

[原图](artifacts/02-打字后复选框-diff.png) · 差异 6631 px (0.082%) 区块 3

### 02 细节 4x：左（修复前）没有复选框、字符插在方括号前；右（修复后）复选框照画、字符落在正文起点

<img src="artifacts/02-打字后复选框-crop.png" alt="02-细节-4x左修复前没有复选框字符插在方括号前右修复后复选框照画字符落在正文起点" width="640">

[原图](artifacts/02-打字后复选框-crop.png) · 

### 03 正文起点退格：整段前缀一次删掉

<img src="artifacts/03-正文起点退格-pair.png" alt="03-正文起点退格整段前缀一次删掉" width="720">

[原图](artifacts/03-正文起点退格-pair.png) · 通过 · 判据 修复后该行只剩正文（乙待办复选框改成浮层）、前缀整段消失、正文左缘回到行首 0 pt；修复前插入点停在前缀起点（行首），一次退格把上一行的换行吃掉，两条待办并成一行，行内露出可见的方括号

两侧都在同一处按了一次退格。左（修复前）：插入点停在前缀起点（行首），退格吃掉上一行的换行，两条待办并成一行、行内露出可见的方括号；右（修复后）：插入点归到正文起点，整段 - [ ] 一起消失，字符 乙 成为正文。日志：修复后 ③ 退格前 caret=30 → 退格后 caret=24、还认这一行为列表=false、行=乙待办复选框改成浮层

### 12 区块：修复前两行并成一行、行内多出方括号，随后整篇上移；修复后只是前缀那一段消失、正文从行首起排。差异量就是「前缀有没有整段删掉」的量化判据

<img src="artifacts/03-正文起点退格-diff.png" alt="12-区块修复前两行并成一行行内多出方括号随后整篇上移修复后只是前缀那一段消失正文从行首起排差异量就是前缀有没有整段删掉的量化判据" width="720">

[原图](artifacts/03-正文起点退格-diff.png) · 差异 32028 px (0.397%) 区块 12

### 03 细节 4x：左（修复前）两条待办并成一行、行内露出可见的方括号，行首没有正文起点；右（修复后）前缀整段删掉，只剩正文 乙待办复选框改成浮层

<img src="artifacts/03-正文起点退格-crop.png" alt="03-细节-4x左修复前两条待办并成一行行内露出可见的方括号行首没有正文起点右修复后前缀整段删掉只剩正文-乙待办复选框改成浮层" width="640">

[原图](artifacts/03-正文起点退格-crop.png) · 

### 04 围栏行插入点：光标进入后字号与行高一起恢复

<img src="artifacts/04-围栏行插入点-pair.png" alt="04-围栏行插入点光标进入后字号与行高一起恢复" width="720">

[原图](artifacts/04-围栏行插入点-pair.png) · 通过 · 差异 177184 px (2.197%) 区块 3 · 判据 折殁态 0.1 pt 字号 / 1 pt 行高 / 插入点框 1 pt → 光标进入后 13.5 pt 字号 / 正文行高（min=max=0）/ 插入点框 16 pt；两图差异 177184 px 全落在两块代码区（区块 x1344 y320 w1184 h96 等 3 块），正文段落 0 差异像素

同一篇《围栏行取证》，两次都走落点算法放插入点。左（光标在首段）：四行围栏折殁成 1 pt 高，代码块顶上看不到 ```swift；右（光标进开围栏那一行，落点 index=43）：整行露出原文。属性值见 artifacts/fence-caret-metrics-fixed.txt

### 04 差异热图：177184 px（2.197%）全落在两块代码区，正文首段与右栏 0 差异 —— 改动只在围栏行那一行的几何

<img src="artifacts/04-围栏行插入点-diff.png" alt="04-差异热图177184-px2.197全落在两块代码区正文首段与右栏-0-差异--改动只在围栏行那一行的几何" width="720">

[原图](artifacts/04-围栏行插入点-diff.png) · 差异 177184 px (2.197%) 区块 3

### 04 细节 4x：上（折殁态）代码块顶直接是 let a = 1；下（露出态）多出 ```swift 这一行，字号与正文代码行同宽同高

<img src="artifacts/04-围栏行插入点-crop.png" alt="04-细节-4x上折殁态代码块顶直接是-let-a--1下露出态多出-swift-这一行字号与正文代码行同宽同高" width="640">

[原图](artifacts/04-围栏行插入点-crop.png) · 

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-点内部-pair.png` | 点的是同一处（- [ ] 前缀内部）。两图逐像素相同：前缀本来就被压到 ≈ 0 宽，插入点没有画进截图。插入点归位看日志：修复前（旧实现，单测同款输入 - [ ] 甲）点内部 → caret=5，停在标记里、正文起点=6；修复后 ① 落点 index=24 → 吸附后 caret=30 = 正文起点=30（artifacts/prefix-log-after.txt、artifacts/matrix-before.log） | — |
| `artifacts/01-点内部-diff.png` | 01 差异热图：点前缀内部 0 px 差异——吸附只动选区，没有把标记露出来，也没有重排 | 差异 0 px (0.000%) 区块 0 |
| `artifacts/01-点内部-crop.png` | 01 细节 4x：待办行首。左右都是复选框 + 正文，没有半截标记；插入点不在截图里（见上面日志数字） | — |
| `artifacts/02-打字后复选框-pair.png` | 两侧都在同一处敲了「乙」。左：- [ ]乙 待办…，复选框消失、方括号复宽露出；右：- [ ] 乙待办…，复选框照画，字进正文。日志：修复前 ① caret=5 → 打出 - [ ]乙 甲（不再是待办）；修复后 ② caret=31、仍是待办=true、行=- [ ] 乙待办… | — |
| `artifacts/02-打字后复选框-diff.png` | 02 差异热图：6631 px 全在待办行——复选框那一格 x=1312 w=32 h=64，其余两行与正文段 0 差异 | 差异 6631 px (0.082%) 区块 3 |
| `artifacts/02-打字后复选框-crop.png` | 02 细节 4x：左（修复前）没有复选框、字符插在方括号前；右（修复后）复选框照画、字符落在正文起点 | — |
| `artifacts/03-正文起点退格-pair.png` | 两侧都在同一处按了一次退格。左（修复前）：插入点停在前缀起点（行首），退格吃掉上一行的换行，两条待办并成一行、行内露出可见的方括号；右（修复后）：插入点归到正文起点，整段 - [ ] 一起消失，字符 乙 成为正文。日志：修复后 ③ 退格前 caret=30 → 退格后 caret=24、还认这一行为列表=false、行=乙待办复选框改成浮层 | — |
| `artifacts/03-正文起点退格-diff.png` | 12 区块：修复前两行并成一行、行内多出方括号，随后整篇上移；修复后只是前缀那一段消失、正文从行首起排。差异量就是「前缀有没有整段删掉」的量化判据 | 差异 32028 px (0.397%) 区块 12 |
| `artifacts/03-正文起点退格-crop.png` | 03 细节 4x：左（修复前）两条待办并成一行、行内露出可见的方括号，行首没有正文起点；右（修复后）前缀整段删掉，只剩正文 乙待办复选框改成浮层 | — |
| `artifacts/04-围栏行插入点-pair.png` | 同一篇《围栏行取证》，两次都走落点算法放插入点。左（光标在首段）：四行围栏折殁成 1 pt 高，代码块顶上看不到 ```swift；右（光标进开围栏那一行，落点 index=43）：整行露出原文。属性值见 artifacts/fence-caret-metrics-fixed.txt | 差异 177184 px (2.197%) 区块 3 |
| `artifacts/04-围栏行插入点-diff.png` | 04 差异热图：177184 px（2.197%）全落在两块代码区，正文首段与右栏 0 差异 —— 改动只在围栏行那一行的几何 | 差异 177184 px (2.197%) 区块 3 |
| `artifacts/04-围栏行插入点-crop.png` | 04 细节 4x：上（折殁态）代码块顶直接是 let a = 1；下（露出态）多出 ```swift 这一行，字号与正文代码行同宽同高 | — |

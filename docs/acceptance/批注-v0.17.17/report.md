# Silvics · issue-120 批注 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | a3575ca（阶段 C）+ 阶段 D 来源条文案与列表副信息顺序修正 |
| 验收时间 | 2026-12-28 17:53 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / 2560x1600 @2x（1280x800 主窗口），窄窗 900x600，默认主题（苔绿浅色） |
| 数据 | DEBUG 夹具：SILVICS_SHOW=annotation-*（一篇原文 + 五条批注：正文带标签 / 纯高亮 / 重复段落按上下文 / 待重新定位 / 原文已删除），每场景独立 /tmp 沙箱（SILVICS_DB、SILVICS_VAULT、SILVICS_NO_SYNC=1），改过 bundle id 的 app 副本 com.silvics.app.capture120；不写真实库、vault、UserDefaults |
| 缓存版本 | 不适用（macOS 原生应用） |
| 验收人 | agent |

## 结论

通过 7 项，不通过 0 项，待确认 0 项，未覆盖 6 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | AN01 添加批注后原文高亮 | 三条批注（含纯高亮、含重复段落）在原文对应位置画高亮底色 + 左缘 2 pt 主题色标记，高亮不遮字、标记可见；批注另存 annotations/<id>.md，type: annotation，正文不动 | 通过 | `artifacts/01-原文高亮-2x.png` |
| 02 | AN15 / AN17 右栏「批注」页签：引文 + 正文 + 标签 + 时间 + 动作，四页签不挤 | 302 pt 右栏四个页签「连接 / 大纲 / 批注 / AI」全部完整显示、无截断；当前笔记的三条批注按原文位置列出（含纯高亮），每条有引文、可编辑正文（纯高亮占位文案）、标签、时间与「独立打开 / 回到原文 / 转为笔记 / 删除」 | 通过 | `artifacts/02-右栏批注页签-2x.png` |
| 03 | 批注模块「全部」与「按来源」列表 | 模块栏第 6 项「批注」可进；「全部」列全部 5 条批注（标题 + 副信息：命中字段 / 状态 / 摘要 / 来源，摘要不被长来源挤掉），不混普通笔记；「按来源」按来源标题分组，组头带计数，组内按原文位置升序；选中行带勾与竖线 | 通过 | `artifacts/03-批注模块-全部与按来源.png` |
| 04 | 批注范围「待重新定位」与「标签」 | 「待重新定位」只列引文在原文里找不到的批注，行副信息带状态且摘要可见；「标签」范围只统计批注自带的标签（#学习方法 / #锚点 / #批注），列出的行带该标签；范围行右侧计数与列表条数一致 | 通过 | `artifacts/04-范围-待重新定位与标签.png` |
| 05 | 独立批注页来源条：引文 + 来源 + 回到原文 / 待重新定位 / 原文已删除 | 独立打开一条批注时编辑器上方有来源条：引文、来源标题与动作在一条里；已定位给「回到原文」，待重新定位仍给入口（点了只提示、不跳错位置），原文已删除改文案且不给跳转；三态状态文案各只出现一次（原文已删除只在右侧）；长引文不撑破一行、右端动作不换行 | 通过 | `artifacts/05-独立批注页来源条三态.png` |
| 06 | AN07 / AN08 / AN09 搜索命中批注：命中引文 / 命中来源 | 批注模块搜索在筛出命中批注的同时，行副信息最前面给出命中字段「命中引文 / 命中来源 / 命中正文 / 命中标题」，其后是状态、摘要、来源（摘要优先于来源）；范围行显示命中条数；纯高亮不混入搜索结果 | 通过 | `artifacts/06-搜索命中批注-2x.png` |
| 07 | AN17 900x600 最小窗口：右栏改浮层，四页签与批注行不挤爆 | 900x600 下侧栏收起、正文不重排，高亮照常；右栏以浮层出现，四个页签全部完整显示不截断；浮层里批注行的引文、正文框、标签、时间与四个动作都在一行内，不溢出 | 通过 | `artifacts/07-窄窗900x600四页签.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 原文已删除批注的来源条文案 | 来源条右侧用状态文案替代动作（不给跳转）；状态文案只出现一次 | 已修：左侧只留来源标题「已被删除的原文笔记」，右侧给「原文已删除」且只出现一次；待重新定位仍为左侧「会被改写的原文笔记 · 待重新定位」+ 右侧「回到原文」，也只有一次状态 | 已修复 | `artifacts/05-独立批注页来源条三态.png` |
| 254 pt 侧栏的批注行副信息 | 行副信息一行里给：命中字段 → 状态 → 摘要 → 来源 | 已修：摘要移到来源前（命中字段 · 状态 · 摘要 · 来源）；全部 / 按来源 / 待重新定位 / 标签 / 搜索各范围与 900×600 窄窗里摘要可见、不溢出，长内容按既有行规则尾截断（省略号） | 已修复 | `artifacts/03-批注模块-全部与按来源.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| AN16 真实中文 IME 组字期间高亮不跑位 | SILVICS_CAPTURE 只摆状态，不能驱动真实中文输入法；组字隐藏、结束重排由 AnnotationHighlights.ranges(isComposing:) 与 testAnnotationPlacementAndComposingHighlightPolicy 覆盖，像素未取证 |
| 右键「添加批注…」/ ⌥⌘B 新建并聚焦右栏输入框；Enter 换行、⌘↩ 保存、失焦保存 | 取证通道不合成鼠标/键盘事件；动作链路由 testAnnotationPanelDataEditingDeletingAndConverting 等状态层测试覆盖 |
| 右栏点引文跳正文并选中；「独立打开 / 回到原文 / 转为笔记（含弹窗）/ 删除（确认弹窗）」的点击 | 同上，只有数据层与跳转目标测试（testJumpToAnnotationSelectsResolvedRangeAndNotifiesWhenInvalid） |
| 「模块栏 6 项」 | 精修窗口没有竖排模块栏，模块入口是顶栏下拉（图 03–06 的「批注 ▾」）。改用老四栏骨架取模块栏时实测失败：cacheDisplay 与 dataWithPDF（含 SILVICS_CAPTURE_RASTER=1、SILVICS_CAPTURE_DELAY=5 各复测一次）都把 NavigationSplitView 的侧栏（NSVisualEffectView）画成整块黑，取不到 6 项；6 个模块与 ⌘6 由 NavigationTests / testAnnotationModuleMetadataAndScopeStorage 固定 |
| AN12 删库重建 / AN13 双设备合并 / AN14 旧版本打开 vault | 数据层行为，没有稳定可拍的界面态，由阶段 A/B 的 Core 与同步测试覆盖 |
| 剪藏原版 HTML 快照批注（P2）、多级回复 / 已解决状态 / 多色高亮（暂缓）、深色与其它主题 | 按 issue 范围与 AGENTS「只验默认主题」不做 |

## 复现命令

```bash
# 构建（新 worktree 首次需 xcodegen generate 与 SPM 代理，见 AGENTS.md「环境」）
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
# 全量测试（日志 /Volumes/WD_BLACK_2T/tmp/silvics-issue120-phaseD-test.log）
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test > /tmp/silvics-120-test.log 2>&1
grep -E "Executed [0-9]+ tests|TEST (SUCCEEDED|FAILED)" /tmp/silvics-120-test.log | tail -3   # Executed 2097 tests, with 0 failures
# 复制调试产物、改 bundle id 与可执行名并 ad-hoc 重签（不碰 /Applications/Silvics.app 与真实偏好域）
SB=/tmp/silvics-120-sandbox; SRC=/Volumes/WD_BLACK_2T/tmp/Xcode/Build/Products/Debug/Silvics.app; DST="$SB/capture/SilvicsCapture120.app"
rm -rf "$SB/capture"; mkdir -p "$SB/capture"; cp -R "$SRC" "$DST"
mv "$DST/Contents/MacOS/Silvics" "$DST/Contents/MacOS/SilvicsCapture120"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName SilvicsCapture120' -c 'Set :CFBundleExecutable SilvicsCapture120' -c 'Set :CFBundleIdentifier com.silvics.app.capture120' "$DST/Contents/Info.plist"
codesign --force --deep --sign - --identifier com.silvics.app.capture120 "$DST"
# 逐场景截图：每场景独立 /tmp 沙箱（库 + vault），SILVICS_NO_SYNC=1，按 pid 结束自己的副本
RAW=/Volumes/WD_BLACK_2T/tmp/reports/silvics-120/raw
run() { tag=$1; show=$2; shift 2; SCENE="$SB/scene-$tag"; rm -rf "$SCENE"; mkdir -p "$SCENE/vault"
  env SILVICS_DB="$SCENE/silvics.sqlite" SILVICS_VAULT="$SCENE/vault" SILVICS_NO_SYNC=1 \
      SILVICS_SHOW="$show" SILVICS_CAPTURE="$RAW/$tag.png" "$@" \
      "$DST/Contents/MacOS/SilvicsCapture120" > "$SB/logs/$tag.log" 2>&1 & pid=$!
  for i in $(seq 1 60); do ls "$RAW/$tag"*.png >/dev/null 2>&1 && break; sleep 0.5; done; sleep 0.6; kill $pid; wait $pid 2>/dev/null; }
run C01 annotation-demo SILVICS_REFINED_PANEL=annotations SILVICS_WINDOW_SIZE=1280x800 SILVICS_CAPTURE_FRAME=1
run C02 module-annotation SILVICS_WINDOW_SIZE=1280x800 SILVICS_CAPTURE_FRAME=1
run C03 annotation-by-source SILVICS_WINDOW_SIZE=1280x800 SILVICS_CAPTURE_FRAME=1
run C04 annotation-pending SILVICS_WINDOW_SIZE=1280x800 SILVICS_CAPTURE_FRAME=1
run C05 annotation-tag SILVICS_WINDOW_SIZE=1280x800 SILVICS_CAPTURE_FRAME=1
run C06 annotation-open SILVICS_WINDOW_SIZE=1280x800 SILVICS_CAPTURE_FRAME=1
run C07 annotation-search SILVICS_WINDOW_SIZE=1280x800 SILVICS_CAPTURE_FRAME=1
run C08 annotation-demo SILVICS_REFINED_PANEL=annotations SILVICS_WINDOW_SIZE=900x600 SILVICS_CAPTURE_FRAME=1   # 窄窗出 C08-0（主窗）+ C08-1（浮层）
# 拼接证据图（本目录）：crop / grid 见 artifacts
shot-compare crop "$RAW/C01.png" --box 640,440,1120,410 --zoom 2 --out 01-原文高亮-2x.png --report ...
shot-compare crop "$RAW/C01.png" --box 1960,60,600,1180 --zoom 2 --out 02-右栏批注页签-2x.png --report ...
shot-compare grid "$RAW/C02.png" "$RAW/C03.png" --cols 2 --out 03-批注模块-全部与按来源.png --report ...
shot-compare grid "$RAW/C04.png" "$RAW/C05.png" --cols 2 --out 04-范围-待重新定位与标签.png --report ...
shot-compare grid bar-C06.png bar-C04.png bar-C02.png --cols 1 --out 05-独立批注页来源条三态.png --report ...
shot-compare crop "$RAW/C07.png" --box 0,40,510,840 --zoom 2 --out 06-搜索命中批注-2x.png --report ...
shot-compare grid "$RAW/C08-0.png" "$RAW/C08-1.png" --cols 2 --out 07-窄窗900x600四页签.png --report ...
shot-compare finish --dir /Volumes/WD_BLACK_2T/tmp/reports/silvics-120/acceptance
```

## 证据图

### 01 AN01 添加批注后原文高亮

<img src="artifacts/01-原文高亮-2x.png" alt="01-AN01-添加批注后原文高亮" width="640">

[原图](artifacts/01-原文高亮-2x.png) · 通过 · 判据 三条批注（含纯高亮、含重复段落）在原文对应位置画高亮底色 + 左缘 2 pt 主题色标记，高亮不遮字、标记可见；批注另存 annotations/<id>.md，type: annotation，正文不动

细节放大 1 块 x2

### 02 AN15 / AN17 右栏「批注」页签：引文 + 正文 + 标签 + 时间 + 动作，四页签不挤

<img src="artifacts/02-右栏批注页签-2x.png" alt="02-AN15-AN17-右栏批注页签引文--正文--标签--时间--动作四页签不挤" width="238">

[原图](artifacts/02-右栏批注页签-2x.png) · 通过 · 判据 302 pt 右栏四个页签「连接 / 大纲 / 批注 / AI」全部完整显示、无截断；当前笔记的三条批注按原文位置列出（含纯高亮），每条有引文、可编辑正文（纯高亮占位文案）、标签、时间与「独立打开 / 回到原文 / 转为笔记 / 删除」

细节放大 1 块 x2

### 03 批注模块「全部」与「按来源」列表

<img src="artifacts/03-批注模块-全部与按来源.png" alt="03-批注模块全部与按来源列表" width="720">

[原图](artifacts/03-批注模块-全部与按来源.png) · 通过 · 判据 模块栏第 6 项「批注」可进；「全部」列全部 5 条批注（标题 + 副信息：命中字段 / 状态 / 摘要 / 来源，摘要不被长来源挤掉），不混普通笔记；「按来源」按来源标题分组，组头带计数，组内按原文位置升序；选中行带勾与竖线

左：范围「全部」5 篇——原文已删除 / 待重新定位 / 纯高亮 / 普通批注都在列表里，副信息按「状态 → 摘要 → 来源」一行给出，摘要优先、超长按既有行规则尾截断；右：范围「按来源」，三组（会被改写的原文笔记 1 / 已被删除的原文笔记 1 / 间隔重复与长期记忆 3），组内按位置排

### 04 批注范围「待重新定位」与「标签」

<img src="artifacts/04-范围-待重新定位与标签.png" alt="04-批注范围待重新定位与标签" width="720">

[原图](artifacts/04-范围-待重新定位与标签.png) · 通过 · 判据 「待重新定位」只列引文在原文里找不到的批注，行副信息带状态且摘要可见；「标签」范围只统计批注自带的标签（#学习方法 / #锚点 / #批注），列出的行带该标签；范围行右侧计数与列表条数一致

左：待重新定位 1 篇 + 独立页，顶部来源条写明「会被改写的原文笔记 · 待重新定位」（状态只出现一次，右侧是「回到原文」）；右：标签范围「#学习方法 1 篇」，只出带这个批注标签的那一条，行副信息摘要优先

### 05 独立批注页来源条：引文 + 来源 + 回到原文 / 待重新定位 / 原文已删除

<img src="artifacts/05-独立批注页来源条三态.png" alt="05-独立批注页来源条引文--来源--回到原文-待重新定位-原文已删除" width="720">

[原图](artifacts/05-独立批注页来源条三态.png) · 通过 · 判据 独立打开一条批注时编辑器上方有来源条：引文、来源标题与动作在一条里；已定位给「回到原文」，待重新定位仍给入口（点了只提示、不跳错位置），原文已删除改文案且不给跳转；三态状态文案各只出现一次（原文已删除只在右侧）；长引文不撑破一行、右端动作不换行

三条分别来自已定位批注（主动回忆…）、待重新定位批注（会被改掉的引文）、原文已删除批注（原文删掉后批注独立保留）；「回到原文」用主题色，删除态右侧给「原文已删除」、左侧只留来源标题（不重复）

### 06 AN07 / AN08 / AN09 搜索命中批注：命中引文 / 命中来源

<img src="artifacts/06-搜索命中批注-2x.png" alt="06-AN07-AN08-AN09-搜索命中批注命中引文-命中来源" width="289">

[原图](artifacts/06-搜索命中批注-2x.png) · 通过 · 判据 批注模块搜索在筛出命中批注的同时，行副信息最前面给出命中字段「命中引文 / 命中来源 / 命中正文 / 命中标题」，其后是状态、摘要、来源（摘要优先于来源）；范围行显示命中条数；纯高亮不混入搜索结果

细节放大 1 块 x2

### 07 AN17 900x600 最小窗口：右栏改浮层，四页签与批注行不挤爆

<img src="artifacts/07-窄窗900x600四页签.png" alt="07-AN17-900x600-最小窗口右栏改浮层四页签与批注行不挤爆" width="720">

[原图](artifacts/07-窄窗900x600四页签.png) · 通过 · 判据 900x600 下侧栏收起、正文不重排，高亮照常；右栏以浮层出现，四个页签全部完整显示不截断；浮层里批注行的引文、正文框、标签、时间与四个动作都在一行内，不溢出

左：900x600 主窗口，窄窗按既有规则收起侧栏，原文与三处高亮不受影响；右：浮层窗口，四页签同排完整，行内动作「独立打开 / 回到原文 / 转为笔记 / 删除」未折行。两个窗口来自同一次启动（同一份沙箱数据）

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-原文高亮-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/02-右栏批注页签-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/03-批注模块-全部与按来源.png` | 左：范围「全部」5 篇——原文已删除 / 待重新定位 / 纯高亮 / 普通批注都在列表里，副信息按「状态 → 摘要 → 来源」一行给出，摘要优先、超长按既有行规则尾截断；右：范围「按来源」，三组（会被改写的原文笔记 1 / 已被删除的原文笔记 1 / 间隔重复与长期记忆 3），组内按位置排 | — |
| `artifacts/04-范围-待重新定位与标签.png` | 左：待重新定位 1 篇 + 独立页，顶部来源条写明「会被改写的原文笔记 · 待重新定位」（状态只出现一次，右侧是「回到原文」）；右：标签范围「#学习方法 1 篇」，只出带这个批注标签的那一条，行副信息摘要优先 | — |
| `artifacts/05-独立批注页来源条三态.png` | 三条分别来自已定位批注（主动回忆…）、待重新定位批注（会被改掉的引文）、原文已删除批注（原文删掉后批注独立保留）；「回到原文」用主题色，删除态右侧给「原文已删除」、左侧只留来源标题（不重复） | — |
| `artifacts/06-搜索命中批注-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/07-窄窗900x600四页签.png` | 左：900x600 主窗口，窄窗按既有规则收起侧栏，原文与三处高亮不受影响；右：浮层窗口，四页签同排完整，行内动作「独立打开 / 回到原文 / 转为笔记 / 删除」未折行。两个窗口来自同一次启动（同一份沙箱数据） | — |

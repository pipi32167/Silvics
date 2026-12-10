# Silvics · feat/issue-100-note-window-polish 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 76673ce (代码) / 59876c2 (文档) |
| 验收时间 | 2026-12-10 12:07 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug / 苔绿浅色 / 2× |
| 数据 | 隔离 App（com.silvics.preview100）+ 临时库/vault + SILVICS_NO_SYNC=1；fixture 11 篇（d100–d110） |
| 缓存版本 | 无（与 Release 共用 .build） |
| 验收人 | subagent worker（issue #100 收尾） |
| 构建 | Debug / Release 均 ** BUILD SUCCEEDED **（CODE_SIGNING_ALLOWED=NO，绝对 SYMROOT/OBJROOT） |
| 测试 | ** TEST SUCCEEDED **；Executed 1628 tests, with 0 failures (0 unexpected) in 183.484 (184.063) seconds（-skip-testing:SilvicsTests/FontInstallScriptTests）。新增 EditorColumnLayoutTests 10 项 + RefinedPanelFormatTests 19 项 = 29 项全绿（Executed 29 tests, with 0 failures (0 unexpected) in 0.131 (0.145) seconds） |
| 归档 | docs/acceptance/note-window-v0.17.8/；图按 sips -Z 1280 转 JPEG（质量 82），整份 1.5 MB |

## 结论

通过 13 项，不通过 0 项，待确认 2 项，未覆盖 6 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 宽窗改前后（右栏与标题列） | 右栏三页签、连接页只列本笔记、标题与正文左缘对齐 | 通过 | `artifacts/01-before-after.jpg` |
| 02 | 设计稿并排 | 三页签、侧栏范围行、正文列与右栏位置和取色一致 | 待确认 | `artifacts/02-design-pair.jpg` |
| 03 | 设计稿差异热图 | 差异集中在示例内容与系统工具栏；布局与右栏结构可对位 | 待确认 | `artifacts/03-design-diff.jpg` |
| 04 | 右栏 4 倍细节 | 页签选中态字重与 2 pt 下划线、分组标题、片段竖线与取色一致 | 通过 | `artifacts/04-panel-detail.jpg` |
| 05 | 宽窗三页签 | 三个页签各自内容正确；切页签不改正文、插入点与滚动位置 | 通过 | `artifacts/05-wide-tabs.jpg` |
| 06 | 900 pt 窄窗三页签 | 窄窗用 302×400 浮层承载同一份右栏，三页签都可切换 | 通过 | `artifacts/06-narrow-tabs.jpg` |
| 07 | 窄窗 Esc 收起浮层 | Esc 关掉浮层，键盘焦点回到正文编辑器 | 通过 | `artifacts/07-narrow-escape.jpg` |
| 08 | 大纲点标题跳转 | 点一条标题后插入点落在标题起点，键盘焦点回到正文 | 通过 | `artifacts/08-outline-jump.jpg` |
| 09 | 空连接（本笔记口径） | 本笔记没有连接时只给一句提示；别的笔记的悬空引用不串入 | 通过 | `artifacts/09-empty-links.jpg` |
| 10 | 空大纲 | 没有 Markdown 标题时给「用 ## 起一行小标题」的下一步提示 | 通过 | `artifacts/10-empty-outline.jpg` |
| 11 | 长标签省略与悬停读全 | 标签单行省略，右侧计数固定 44 pt 不被顶走；悬停气泡读全名与计数 | 通过 | `artifacts/11-long-tag-hover.jpg` |
| 12 | 长标题与空搜索计数 | 长标题换行不出界；搜索时计数显示 N 条命中，不搜索时显示范围总量 N 篇 | 通过 | `artifacts/12-long-title-empty-search.jpg` |
| 13 | 引用选区打开 AI | 正文选区自动带进 AI 提问卡片，右栏切到 AI 页 | 通过 | `artifacts/13-ai-quote.jpg` |
| 14 | 宽表撑开时的标题与正文对账 | 宽表把列撑开时，标题左缘与正文左缘对齐 | 通过 | `artifacts/14-wide-table-geometry.jpg` |
| 15 | 关闭列宽上限时的标题与正文对账 | width=off 时正文铺满可用宽，标题与正文左缘仍对齐：列宽 657 pt、两侧留白 28 pt、横滚关；标题左缘 578 px=289 pt，正文左缘 575 px=287.5 pt，差 3 px=1.5 pt（字形侧边距），分隔线左缘 574 px=287 pt = 正文内容左缘 | 通过 | `artifacts/15-width-off-geometry.jpg` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 右栏底色 | #F4F3ED | #F4F3ED（绘制值；截图实测 #F2F1EA，色彩配置偏移） | 已修复 | `artifacts/02-design-pair.jpg` |
| 右栏主文字 | #252C29（12.84∶1） | #252C29（12.84∶1） | 已修复 | `artifacts/02-design-pair.jpg` |
| 右栏次要文字 | #626A62（5.03∶1） | #555D56（6.12∶1） | 待确认 | `artifacts/02-design-pair.jpg` |
| 原文片段竖线 | #B1BAB3（1.79∶1） | #7C9184（3.03∶1） | 待确认 | `artifacts/04-panel-detail.jpg` |
| 强调色（选中页签、下划线、片段、引用的笔记） | #325B45（6.95∶1） | #325B45（6.95∶1） | 已修复 | `artifacts/04-panel-detail.jpg` |
| 右栏页签结构 | 连接／大纲／AI 三页签，选中态下划线 | 三页签，选中态主题色文字 + 2 pt 下划线 + 稍重字重 | 已修复 | `artifacts/01-before-after.jpg` |
| 右栏外壳 | 贴窗口右侧，无卡片圆角与内外留白 | 贴窗口右侧，无卡片圆角与内外留白，1 pt #E1E0D7 分隔 | 已修复 | `artifacts/01-before-after.jpg` |
| 侧栏范围行计数 | 计数靠在范围菜单右侧 | 计数固定最右一格（最小 44 pt、等宽数字）；搜索时改「N 条命中」 | 待确认 | `artifacts/12-long-title-empty-search.jpg` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 深色与其他主题 | 本轮只验默认主题苔绿浅色。精修稿只有浅色一套色值，深色回落旧窗口，未单独取证。 |
| VoiceOver 旁白 | 未跑系统级旁白。范围行与页签的可读说明（scopeDescription、页签 accessibilityLabel）由单测与 AX 属性覆盖，悬停气泡已用真屏幕截图取证。 |
| 真实中文组字与撤销 | 精修稿沿用现有编辑器，换页签/开合右栏不重建 NSTextView。本轮未重跑输入法与撤销用例（既有 EditorUndoStack / IME 用例全量通过）。 |
| AI 页矮窗底部提示条重叠（既有问题） | 矮窗下底部提示条与「提示词」行重叠：原窗口同样存在，本轮不改，已在 docs/设计-新版笔记界面.md 记为既有问题。 |
| Release 运行态 | Release 构建通过（** BUILD SUCCEEDED **）；截图用隔离 Debug App，DEBUG 取证入口只在 Debug 生效。 |
| 宽窗窗口拖拽时的实时对账 | 对账用固定 1280×800 截图；窗口拖动过程中的逐帧对齐由 EditorColumnLayoutTests 与 onViewportWidthChange 覆盖，未逐帧截图。 |

## 复现命令

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' SYMROOT="$PWD/.build/Build/Products" OBJROOT="$PWD/.build/Build/Intermediates.noindex" CODE_SIGNING_ALLOWED=NO test -skip-testing:SilvicsTests/FontInstallScriptTests > /tmp/silvics-test.log 2>&1
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Release -destination 'platform=macOS' SYMROOT="$PWD/.build/Build/Products" OBJROOT="$PWD/.build/Build/Intermediates.noindex" CODE_SIGNING_ALLOWED=NO build
隔离取证：把 Debug 产物拷成独立 bundle id（com.silvics.preview100），SILVICS_DB=/tmp/sandbox/silvics.sqlite SILVICS_VAULT=/tmp/fixture-vault SILVICS_NO_SYNC=1 SILVICS_CAPTURE_FRAME=1 SILVICS_CAPTURE=/tmp/out.png SILVICS_CAPTURE_DELAY=16 SILVICS_REFINED_UI=1 SILVICS_REFINED_PANEL=open|outline|ai SILVICS_WINDOW_SIZE=1280x800 SILVICS_LIST_PANE=1 SILVICS_SELECT=<标题关键字>；宽表对账加 SILVICS_COLUMN_TRACE=1，width=off 加 SILVICS_APPEARANCE=width=off
改前对照：git worktree add /tmp/baseline e86331b && xcodegen generate && 用同一组环境变量运行基线 Debug 构建（同样加 SILVICS_REFINED_UI=1 SILVICS_REFINED_PANEL=open）
悬停气泡：真屏幕区域截图 screencapture -x -R<窗口矩形>，先把窗口设为前台并把光标停在范围行标签上 5 秒
```

## 证据图

### 01 宽窗改前后（右栏与标题列）

<img src="artifacts/01-before-after.jpg" alt="01-宽窗改前后右栏与标题列" width="720">

[原图](artifacts/01-before-after.jpg) · 通过 · 差异 789208 px (19.268%) 区块 12 · 判据 右栏三页签、连接页只列本笔记、标题与正文左缘对齐

改前为基线 e86331b 的 Debug 构建（两页签、卡片式右栏、整库悬空引用、片段带 [[ ]] 语法），改后为本分支 76673ce。同一 fixture、同一 1280×800 窗口、右栏都展开在连接页。

### 02 设计稿并排

<img src="artifacts/02-design-pair.jpg" alt="02-设计稿并排" width="720">

[原图](artifacts/02-design-pair.jpg) · 待确认 · 判据 三页签、侧栏范围行、正文列与右栏位置和取色一致

概念稿取自 docs/images/note-window-design.jpg 的宽窗部分，缩放到 2560×1600 以便同尺寸比较；实现是同一篇 216 字笔记。两图内容、示例数据与系统工具栏不同，差异按待确认处理。

### 03 设计稿差异热图

<img src="artifacts/03-design-diff.jpg" alt="03-设计稿差异热图" width="720">

[原图](artifacts/03-design-diff.jpg) · 待确认 · 差异 739466 px (18.053%) 区块 12 · 已对齐位移 2,-2 · 判据 差异集中在示例内容与系统工具栏；布局与右栏结构可对位

差异热图

### 04 右栏 4 倍细节

<img src="artifacts/04-panel-detail.jpg" alt="04-右栏-4-倍细节" width="546">

[原图](artifacts/04-panel-detail.jpg) · 通过 · 判据 页签选中态字重与 2 pt 下划线、分组标题、片段竖线与取色一致

细节放大 2 块 x4

### 05 宽窗三页签

<img src="artifacts/05-wide-tabs.jpg" alt="05-宽窗三页签" width="720">

[原图](artifacts/05-wide-tabs.jpg) · 通过 · 判据 三个页签各自内容正确；切页签不改正文、插入点与滚动位置

同一篇 216 字笔记、同一 1280×800 窗口。连接页列反向链接与未链接提及，大纲页列两条标题，AI 页是会话面板。切页签由 AISettings.PanelTab 记录，不重建编辑器。

### 06 900 pt 窄窗三页签

<img src="artifacts/06-narrow-tabs.jpg" alt="06-900-pt-窄窗三页签" width="720">

[原图](artifacts/06-narrow-tabs.jpg) · 通过 · 判据 窄窗用 302×400 浮层承载同一份右栏，三页签都可切换

900×600 内容窗口：宽窗固定栏改为锚在「N 处引用」上的原生浮层；三个页签内容与宽窗一致。浮层是独立窗口，图为应用自绘的浮层本身。

### 07 窄窗 Esc 收起浮层

<img src="artifacts/07-narrow-escape.jpg" alt="07-窄窗-Esc-收起浮层" width="720">

[原图](artifacts/07-narrow-escape.jpg) · 通过 · 判据 Esc 关掉浮层，键盘焦点回到正文编辑器

SILVICS_SELFTEST=refined-panel 实测日志：按 Esc 前「浮层窗口=1」，按 Esc 后「浮层窗口=0 第一响应者=EditorTextView 判定=通过」。

### 08 大纲点标题跳转

<img src="artifacts/08-outline-jump.jpg" alt="08-大纲点标题跳转" width="720">

[原图](artifacts/08-outline-jump.jpg) · 通过 · 判据 点一条标题后插入点落在标题起点，键盘焦点回到正文

实测日志：大纲=[先说结论，再补条件@67, 整理旧笔记@157]；点「整理旧笔记」后 插入点=157、第一响应者=EditorTextView、判定=通过。跳转走与点击同一个 onJump 闭包（SILVICS_REFINED_OUTLINE_JUMP）。

### 09 空连接（本笔记口径）

<img src="artifacts/09-empty-links.jpg" alt="09-空连接本笔记口径" width="640">

[原图](artifacts/09-empty-links.jpg) · 通过 · 判据 本笔记没有连接时只给一句提示；别的笔记的悬空引用不串入

同一篇 d109（无 [[ ]]、无标题）。按整库 danglingTargets 的旧实现会在「悬空引用」列出别的笔记的「还没写完的复盘」；改成本笔记 outgoing 未解析项后为空态提示。单测 testDanglingLinksIgnoreOtherNotesDangling 覆盖这条口径。

### 10 空大纲

<img src="artifacts/10-empty-outline.jpg" alt="10-空大纲" width="640">

[原图](artifacts/10-empty-outline.jpg) · 通过 · 判据 没有 Markdown 标题时给「用 ## 起一行小标题」的下一步提示

同一篇 d109。大纲解析与编辑区同一份 EditorStylePlan；空态不渲染空列表。

### 11 长标签省略与悬停读全

<img src="artifacts/11-long-tag-hover.jpg" alt="11-长标签省略与悬停读全" width="720">

[原图](artifacts/11-long-tag-hover.jpg) · 通过 · 判据 标签单行省略，右侧计数固定 44 pt 不被顶走；悬停气泡读全名与计数

悬停气泡原文：筛选范围与标签（当前 #这是一个非常非常长的标签名字用来检查侧栏那一行会不会把计数顶出去，1 篇）。标签与计数是同一行：标签拿到剩余宽并省略，计数最小 44 pt、等宽数字、靠右对齐。悬停图为真屏幕区域截图（前台窗口 + 系统 tooltip）。

### 12 长标题与空搜索计数

<img src="artifacts/12-long-title-empty-search.jpg" alt="12-长标题与空搜索计数" width="720">

[原图](artifacts/12-long-title-empty-search.jpg) · 通过 · 判据 长标题换行不出界；搜索时计数显示 N 条命中，不搜索时显示范围总量 N 篇

左：标题 35 字，三行换行仍完整；元数据行与引用入口不错位。右：搜索「不存在的词」，范围行显示「全部 0 条命中」、列表「没有命中」。计数语义：搜索时右侧那格数的是命中数（0 条），不是范围总量（不搜索时为 11 篇）；两者混用会看起来像搜索没生效。

### 13 引用选区打开 AI

<img src="artifacts/13-ai-quote.jpg" alt="13-引用选区打开-AI" width="720">

[原图](artifacts/13-ai-quote.jpg) · 通过 · 判据 正文选区自动带进 AI 提问卡片，右栏切到 AI 页

选中正文前 10 字后，右栏 AI 页出现引用卡片（引用 · 能被引用的笔记标题会说清一个判断 / 用「阅读笔记」做标题）。实测日志：选中 {0,10} 共 10 字；aiQuote=《能被引用的笔记标题会说清一个判断》10 字 截断=false；面板=ai。

### 14 宽表撑开时的标题与正文对账

<img src="artifacts/14-wide-table-geometry.jpg" alt="14-宽表撑开时的标题与正文对账" width="720">

[原图](artifacts/14-wide-table-geometry.jpg) · 通过 · 差异 894061 px (21.828%) 区块 12 · 判据 宽表把列撑开时，标题左缘与正文左缘对齐

同一篇 16 列宽表、同一 1280×800 窗口、右栏展开；正文列宽 771 pt、容器 781 pt、可见宽 706 pt、横滚开。截图像素（2×）与窗口点：改前标题左缘 674 px=337 pt，正文左缘 575 px=287.5 pt，差 99 px=49.5 pt；改后标题 578 px=289 pt，正文 575 px=287.5 pt，差 3 px=1.5 pt（字形侧边距）。分隔线是纯几何、没有字形侧边距：改前 670 px=335 pt（跟标题），改后 574 px=287 pt（= 正文内容左缘，33 pt 内缩）。

### 15 关闭列宽上限时的标题与正文对账

<img src="artifacts/15-width-off-geometry.jpg" alt="15-关闭列宽上限时的标题与正文对账" width="640">

[原图](artifacts/15-width-off-geometry.jpg) · 通过 · 判据 width=off 时正文铺满可用宽，标题与正文左缘仍对齐：列宽 657 pt、两侧留白 28 pt、横滚关；标题左缘 578 px=289 pt，正文左缘 575 px=287.5 pt，差 3 px=1.5 pt（字形侧边距），分隔线左缘 574 px=287 pt = 正文内容左缘

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-before-after.jpg` | 改前为基线 e86331b 的 Debug 构建（两页签、卡片式右栏、整库悬空引用、片段带 [[ ]] 语法），改后为本分支 76673ce。同一 fixture、同一 1280×800 窗口、右栏都展开在连接页。 | 差异 789208 px (19.268%) 区块 12 |
| `artifacts/02-design-pair.jpg` | 概念稿取自 docs/images/note-window-design.jpg 的宽窗部分，缩放到 2560×1600 以便同尺寸比较；实现是同一篇 216 字笔记。两图内容、示例数据与系统工具栏不同，差异按待确认处理。 | — |
| `artifacts/03-design-diff.jpg` | 差异热图 | 差异 739466 px (18.053%) 区块 12 · 已对齐位移 2,-2 |
| `artifacts/04-panel-detail.jpg` | 细节放大 2 块 x4 | — |
| `artifacts/05-wide-tabs.jpg` | 同一篇 216 字笔记、同一 1280×800 窗口。连接页列反向链接与未链接提及，大纲页列两条标题，AI 页是会话面板。切页签由 AISettings.PanelTab 记录，不重建编辑器。 | — |
| `artifacts/06-narrow-tabs.jpg` | 900×600 内容窗口：宽窗固定栏改为锚在「N 处引用」上的原生浮层；三个页签内容与宽窗一致。浮层是独立窗口，图为应用自绘的浮层本身。 | — |
| `artifacts/07-narrow-escape.jpg` | SILVICS_SELFTEST=refined-panel 实测日志：按 Esc 前「浮层窗口=1」，按 Esc 后「浮层窗口=0 第一响应者=EditorTextView 判定=通过」。 | — |
| `artifacts/08-outline-jump.jpg` | 实测日志：大纲=[先说结论，再补条件@67, 整理旧笔记@157]；点「整理旧笔记」后 插入点=157、第一响应者=EditorTextView、判定=通过。跳转走与点击同一个 onJump 闭包（SILVICS_REFINED_OUTLINE_JUMP）。 | — |
| `artifacts/09-empty-links.jpg` | 同一篇 d109（无 [[ ]]、无标题）。按整库 danglingTargets 的旧实现会在「悬空引用」列出别的笔记的「还没写完的复盘」；改成本笔记 outgoing 未解析项后为空态提示。单测 testDanglingLinksIgnoreOtherNotesDangling 覆盖这条口径。 | — |
| `artifacts/10-empty-outline.jpg` | 同一篇 d109。大纲解析与编辑区同一份 EditorStylePlan；空态不渲染空列表。 | — |
| `artifacts/11-long-tag-hover.jpg` | 悬停气泡原文：筛选范围与标签（当前 #这是一个非常非常长的标签名字用来检查侧栏那一行会不会把计数顶出去，1 篇）。标签与计数是同一行：标签拿到剩余宽并省略，计数最小 44 pt、等宽数字、靠右对齐。悬停图为真屏幕区域截图（前台窗口 + 系统 tooltip）。 | — |
| `artifacts/12-long-title-empty-search.jpg` | 左：标题 35 字，三行换行仍完整；元数据行与引用入口不错位。右：搜索「不存在的词」，范围行显示「全部 0 条命中」、列表「没有命中」。计数语义：搜索时右侧那格数的是命中数（0 条），不是范围总量（不搜索时为 11 篇）；两者混用会看起来像搜索没生效。 | — |
| `artifacts/13-ai-quote.jpg` | 选中正文前 10 字后，右栏 AI 页出现引用卡片（引用 · 能被引用的笔记标题会说清一个判断 / 用「阅读笔记」做标题）。实测日志：选中 {0,10} 共 10 字；aiQuote=《能被引用的笔记标题会说清一个判断》10 字 截断=false；面板=ai。 | — |
| `artifacts/14-wide-table-geometry.jpg` | 同一篇 16 列宽表、同一 1280×800 窗口、右栏展开；正文列宽 771 pt、容器 781 pt、可见宽 706 pt、横滚开。截图像素（2×）与窗口点：改前标题左缘 674 px=337 pt，正文左缘 575 px=287.5 pt，差 99 px=49.5 pt；改后标题 578 px=289 pt，正文 575 px=287.5 pt，差 3 px=1.5 pt（字形侧边距）。分隔线是纯几何、没有字形侧边距：改前 670 px=335 pt（跟标题），改后 574 px=287 pt（= 正文内容左缘，33 pt 内缩）。 | 差异 894061 px (21.828%) 区块 12 |
| `artifacts/15-width-off-geometry.jpg` | 细节放大 1 块 x2 | — |

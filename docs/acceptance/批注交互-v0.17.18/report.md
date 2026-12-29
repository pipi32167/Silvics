# Silvics · feat/issue-121-interaction 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | a16d291（基线 2c357d5） |
| 验收时间 | 2026-12-29 12:44 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / 2560x1600 @2x（1280x800 主窗、900x600 窄窗）/ 默认主题（苔绿浅色） |
| 数据 | DEBUG 夹具与真实自检：基线 2c357d5 与新版 a16d291 各拷贝副本并独立重签（com.silvics.app.capture121base / com.silvics.app.capture121），按自己的 pid 启停；每场景独立 /tmp 沙箱，SILVICS_DB + SILVICS_VAULT + SILVICS_NO_SYNC=1 三项齐全；不碰真实库/vault/偏好/钥匙串/用户正在运行的 Silvics；不发 AI 请求 |
| 缓存版本 | 不适用（macOS 原生应用） |
| 验收人 | agent |

## 结论

通过 8 项，不通过 0 项，待确认 3 项，未覆盖 7 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 基线与新版：正文高亮与右栏（1280×800） | 同一 annotation-demo 夹具与 1280×800：正文三处高亮位置、文字与右栏 3 条批注一致，不遮字；逐像素差仅 144 px（@x=640,y=800 32×32）= 纯高亮左缘线，见 02。两版右侧 4 页签「连接/大纲/批注/AI」完整 | 通过 | `artifacts/01-正文高亮-基线vs新版-1280.png` |
| 02 | 关键细节 2x：纯高亮与有文字批注可区分 | 第 4 段纯高亮（把难记的内容拆小…）新版只有淡绿底、无左缘线；第 2/3 段有文字批注保留淡绿底 + 左缘 2pt 深绿标记；两组同屏可区分、不遮正文第一字；基线第 4 段亦有左缘线（与新版差 144 px）。功能满足 issue R04，但视觉规范未同步（纯高亮例外），见偏差待确认 | 待确认 | `artifacts/02-纯高亮与批注左缘-细节2x.png` |
| 03 | 拖选工具栏：正文选区旁出现四项，不抢焦点、不改阅读位置 | 真实选区 {26,9} 后合成 mouseUp：浮层出现（面板高 40 pt），firstResponder 仍为 EditorTextView，滚动 origin 不变；工具栏 292×40 pt，四项图标+文案完整、分隔线正常；主菜单含「添加批注…」⌥⌘B 与「高亮所选」。900×600 同一自测也通过（同面板高 40） | 通过 | `artifacts/03-拖选工具栏-正文.png` |
| 04 | 真实自测链：保存、Esc 草稿恢复、Enter 换行、首句标题、重开重叠 | 日志逐项断言：初始批注 0；打开输入框自动聚焦 AnnotationComposerTextView；Esc 收起并保留草稿「临时草稿」、库仍 0；重开恢复草稿；Enter 仅在末尾新增一个换行（18 字→「…\n」）；第二行保留 [[自测目标]] #自测标签；⌘↩ 保存→1 条、标题「第一句自测标题」、锚点引文/位置 26、原文未改、草稿清、落 vault annotations/<id>.md；重开同选区为空输入→第二条 ID 不同；高亮所选→3 条、纯高亮 1 条；切走再回 marks=3（纯=1）。取消/失败重试断言见 Issue121EditorPopoverTests / Issue121IntegrationTests | 通过 | `artifacts/04-真实自测-保存与重开.png` |
| 05 | 搜索命中上下文：命中来源 / 命中引文含关键词 | 同一 annotation-search 夹具（5 条批注、搜「笔记」）：两版均 4 条命中、纯高亮不混入；新版每条副信息先保留「命中来源/命中引文」，下面各给一行上下文且都含关键词：来源「…被删除的原文笔记」「…被改写的原文笔记」，引文「合上笔记，先试着自己讲一遍」「…更有效：合上笔记，先试着…」；无截断到看不到关键词。命中来源行 meta 与上下文行重复来源前缀，见偏差待确认 | 待确认 | `artifacts/05-搜索命中上下文-基线vs新版.png` |
| 06 | 自测搜索：唯一词命中正文并带上下文（主区选中未跟随，待确认） | 保存后于批注模块搜「集成唯一词121」：行数=1、正文上下文「…测标题。正文集成唯一词121 第二行 [[自测目标]] #自测标签」、字段=命中正文；纯高亮不混入；可见摘要与搜索行一致（日志断言）。图中左栏 1 条命中与上下文清晰；自测只设查询词未点选结果，主区仍停在上一条纯高亮（不在命中内），见偏差待确认 | 待确认 | `artifacts/06-自测搜索唯一词上下文-2x.png` |
| 07 | 重叠批注列表与 900×600 右栏滚动视口 | 自测真实保存的两条批注锚定同一引文「被选中的文字在这里」（重叠）+ 一条纯高亮「另一段可高亮的文字」：1280×800 右栏三条完整（含纯高亮占位「写批注…（留空即纯高亮）」）；900×600 右栏浮层同宽 328 pt、可滚动视口，仅前两条完整可见，第三条在下方（ScrollView 生效）。点击左缘标记列出全部重叠的查看浮层见测试，未拍像素 | 通过 | `artifacts/07-重叠批注与900右栏滚动.png` |
| 08 | 重新关联：右栏待重新定位提示与「重新关联」入口 | 打开失锚原文笔记（annotation-demo 夹具预置后被改写引文），右栏批注页该行显示橙色提示「引文失锚：在原文选中新文字后可重新关联」+ 主题色「重新关联」按钮 + 待重新定位胶囊；引文「会被改掉的引文」与正文保留，不静默改锚点；独立批注页待重定位来源条同样显示「会被改写的原文笔记 · 待重新定位」+ 回到原文。点击后的成功/拒绝/歧义不自动错挂由测试覆盖 | 通过 | `artifacts/08-重新关联-右栏待重定位-2x.png` |
| 09 | 按来源导出 Markdown：模块底部入口（基线 vs 新版） | 批注模块「全部 5 篇」列表、选中态与副信息两版一致（逐像素差 3504 px 全部在左下导出入口区域）；新版底部固定「导出批注 Markdown…」按钮，图标+文案完整不折行、不挤压列表。导出内容按来源分组、含纯高亮标记/长引文/多行正文/已删除来源；取消不写、拒绝意外覆盖由测试覆盖 | 通过 | `artifacts/09-导出入口与模块列表-基线vs新版.png` |
| 10 | 只读剪藏阅读版：基线与新版逐像素一致，无回归 | clips-reading-demo 的「三档阅读演示」阅读版：标题、三档控件、正文、列表、引用、表格与两版一致；全窗 1280×800 与 900×600 各自 diff=0 px；裁剪区域亦一致。只读拖选保持有效并弹同一工具栏、剪藏 Markdown 档共用入口、批注不改剪藏正文均由合成事件测试覆盖 | 通过 | `artifacts/10-只读剪藏-基线vs新版.png` |
| 11 | 900×600 最小窗主窗口：布局不重排（基线 vs 新版） | 900×600 主窗侧栏收起、标题与正文列不重排、三处高亮仍在；与基线逐像素差 144 px（@x=320,y=800）= 纯高亮左缘线（同 02）。右栏浮层 900×600 版式两版一致（逐像素差 518 px 均在时间戳 x=544,y=384/736）；1280×800 见 01/07 | 通过 | `artifacts/11-900x600主窗-基线vs新版.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 纯高亮的左缘 2pt 标记 | docs/设计-视觉规范.md「批注高亮」写按锚点画底色与左缘 2pt 主题色标记；新加的选区批注浮层节也说高亮底色/左缘标记见上表，未写纯高亮例外 | 新版按 issue #121 R04 区分：纯高亮只有底色、不画左缘；有文字的批注才画左缘 2pt（与基线差 144 px；code: EditorView.drawAnnotationHighlights if !mark.isPureHighlight） | 待确认 | `artifacts/02-纯高亮与批注左缘-细节2x.png` |
| 自测搜索后的主区选中项 | R06：全文搜索结果优先展示含关键词的上下文；列表显示 1 条命中 | 自测只设 searchQuery 不点选结果时，主区仍显示切换模块时自动选中的上一条纯高亮（不在 1 条命中内）；列表命中/上下文正确；专用 annotation-search 场景选中的是命中项（05） | 待确认 | `artifacts/06-自测搜索唯一词上下文-2x.png` |
| 搜索命中来源行的重复信息 | R06 搜索结果优先展示关键词上下文，行副信息精简 | 命中来源行 meta 已有「来源：已被…」（截断），上下文行再给完整「来源：…被删除的原文笔记」；命中引文行同样 meta 带来源、上下文给引文；关键词清晰但同一行重复来源前缀 | 待确认 | `artifacts/05-搜索命中上下文-基线vs新版.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 就地输入框像素态（空内容禁用保存、取消按钮、展开/收起、保存失败/冲突提示与重试） | 取证通道不合成系统级鼠标/键盘（Accessibility=false，不碰 TCC），无法停在输入框打开态拍图；自测以真实 NSTextView/合成 keyDown 断言自动聚焦、Esc 保留草稿并重开恢复、Enter 只换行、⌘↩ 保存与清草稿；取消不写/同文重试/右栏重试由 Issue121EditorPopoverTests、Issue121EditorInteractionTests、Issue121IntegrationTests 与 Issue121StorageTests 覆盖（full-final.log 通过） |
| 只读剪藏/剪藏 Markdown 档上的选区工具栏像素 | 静态只读剪藏阅读版已验证与基线 0 差异；自测场景只覆盖正文 EditorTextView，系统级拖选无法注入；桥接与只读拖选/保存由 Issue121IntegrationTests.testR04R05ReadOnlyClipSharesSelectionBridgeAndKeepsClipBody 与 Issue121EditorInteractionTests.testClipMarkdownAndReadonlyShareEntryButAIBubbleExcluded 覆盖 |
| 重叠批注的查看浮层、悬停 tooltip、右键菜单、只读单击查看 | 同样缺真实点击/右键注入；07 只拍到右栏重叠列表与正文重叠标记；交互由 Issue121EditorInteractionTests.testMarkerClickOpensViewerListingAllOverlappingMarks / testHoverTooltipShowsAnnotationSummaryAndKind / testRightClickOnMarkerOffersViewEditAndOpen / testReadonlyClickOpensViewerButDragKeepsSelection 覆盖 |
| 重新关联点击后的成功/拒绝/歧义提示 | 08 拍到入口与待重定位态；点击重关联需系统级鼠标；成功保留 ID/正文/标题/链接/标签、歧义与跨来源拒绝、删除来源保留由 Issue121StorageTests.testR05Relocate* 与 Issue121IntegrationTests.testR05Relocate* 覆盖 |
| 导出保存面板、取消与写入后的提示 | 09 拍到导出入口；NSSavePanel 需点击；按来源分组/纯高亮/长引文/多行/已删除来源、取消不写、拒绝覆盖由 Issue121OrganizeExportTests 覆盖 |
| 右栏滚动到目标的自动滚动动画 | 07 拍到 900×600 右栏仅露前两条、可滚动视口；定位请求先 scrollTo 再聚焦由 Issue121StorageTests.testR05FocusRequestIsExplicitAndConsumedOnlyForMatchingToken 与 RefinedAnnotationsPage.scheduleFocus 实现覆盖，无法在不点击/不改源码下拍滚动前后 |
| 中文 IME 组字期间隐藏高亮/不弹浮层、深色与其它主题 | 取证通道不能驱动真实中文输入法组字；组字隐藏高亮与输入法按键让路由 Issue121EditorInteractionTests.testComposerImeDoesNotInterceptKeys / Issue121IntegrationTests.testR03CompositionHidesHighlightsAndBlocksToolbarUntilEnded 覆盖。深色与其它主题按 AGENTS 只验默认主题 |

## 复现命令

```bash
# 1) 基线（2c357d5）与新版（a16d291）Debug 产物：新版在 worktree .build/Build/Products/Debug/Silvics.app；基线用 git worktree add --detach /tmp/silvics-121-baseline-wt 2c357d5 后 xcodebuild build（DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer）
# 2) 拷贝并改 CFBundleName/Executable/Identifier 独立重签；每个场景独立 /tmp/silvics-121-accept 沙箱（SILVICS_DB、SILVICS_VAULT、SILVICS_NO_SYNC=1），按 pid kill；不改真实库/vault/偏好
env SILVICS_DB=/tmp/silvics-121-accept/scenes/new-flow/silvics.sqlite SILVICS_VAULT=/tmp/silvics-121-accept/scenes/new-flow/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=annotation-flow-demo SILVICS_SELFTEST=annotation SILVICS_WINDOW_SIZE=1280x800 SILVICS_CAPTURE_FRAME=1 SILVICS_CAPTURE=/tmp/silvics-121-accept/raw/N-flow.png /tmp/silvics-121-accept/capture/SilvicsCapture121.app/Contents/MacOS/SilvicsCapture121 > /tmp/silvics-121-accept/logs/new-flow.log 2>&1 &  # 等 /tmp/silvics-debug.log 出现「判定=」，按 pid kill
env SILVICS_DB=<scene>/silvics.sqlite SILVICS_VAULT=<scene>/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=annotation-demo|annotation-search|module-annotation|annotation-pending|clips-reading-demo SILVICS_WINDOW_SIZE=1280x800|900x600 SILVICS_CAPTURE_FRAME=1 SILVICS_REFINED_PANEL=annotations SILVICS_CAPTURE=<raw>/<tag>.png <副本可执行>  # 逐场景新建沙箱，按 pid kill
env ... SILVICS_SELECT=选区批注交互自测原文|会被改写 SILVICS_REFINED_PANEL=annotations SILVICS_CAPTURE_DELAY=3.2 SILVICS_CAPTURE=<raw>/<tag>.png <副本可执行>  # 复用自测/夹具场景二次启动，清副本 defaults
~/.local/bin/shot-compare pair|grid|crop|deviation|uncovered|repro --dir /Volumes/WD_BLACK_2T/tmp/reports/silvics-feat-issue-121-interaction ...; ~/.local/bin/shot-compare finish --dir /Volumes/WD_BLACK_2T/tmp/reports/silvics-feat-issue-121-interaction
```

## 证据图

### 01 基线与新版：正文高亮与右栏（1280×800）

<img src="artifacts/01-正文高亮-基线vs新版-1280.png" alt="01-基线与新版正文高亮与右栏1280800" width="720">

[原图](artifacts/01-正文高亮-基线vs新版-1280.png) · 通过 · 判据 同一 annotation-demo 夹具与 1280×800：正文三处高亮位置、文字与右栏 3 条批注一致，不遮字；逐像素差仅 144 px（@x=640,y=800 32×32）= 纯高亮左缘线，见 02。两版右侧 4 页签「连接/大纲/批注/AI」完整

静态截图（DEBUG 夹具，独立沙箱；默认主题苔绿浅色）；左基线、右新版。对比命令 shot-compare diff --tolerance 4：144 px (0.003%)，区块 x=640 y=800 w=32 h=32。

### 02 关键细节 2x：纯高亮与有文字批注可区分

<img src="artifacts/02-纯高亮与批注左缘-细节2x.png" alt="02-关键细节-2x纯高亮与有文字批注可区分" width="720">

[原图](artifacts/02-纯高亮与批注左缘-细节2x.png) · 待确认 · 判据 第 4 段纯高亮（把难记的内容拆小…）新版只有淡绿底、无左缘线；第 2/3 段有文字批注保留淡绿底 + 左缘 2pt 深绿标记；两组同屏可区分、不遮正文第一字；基线第 4 段亦有左缘线（与新版差 144 px）。功能满足 issue R04，但视觉规范未同步（纯高亮例外），见偏差待确认

2x 原像素细节（从 2560×1600 捕获裁 540,430,1400,500，左右并排）。新版实现见 EditorView.drawAnnotationHighlights：仅 !isPureHighlight 画左缘条；视觉规范第 27 行仍写所有批注高亮都有左缘，记入偏差待确认。

### 03 拖选工具栏：正文选区旁出现四项，不抢焦点、不改阅读位置

<img src="artifacts/03-拖选工具栏-正文.png" alt="03-拖选工具栏正文选区旁出现四项不抢焦点不改阅读位置" width="640">

[原图](artifacts/03-拖选工具栏-正文.png) · 通过 · 判据 真实选区 {26,9} 后合成 mouseUp：浮层出现（面板高 40 pt），firstResponder 仍为 EditorTextView，滚动 origin 不变；工具栏 292×40 pt，四项图标+文案完整、分隔线正常；主菜单含「添加批注…」⌥⌘B 与「高亮所选」。900×600 同一自测也通过（同面板高 40）

合成事件：真实 EditorTextView.setSelectedRange + NSEvent mouseUp 走 EditorTextView.mouseUp，随后真实右键菜单 action addAnnotation: / highlightSelection:；不是系统级鼠标注入；本报告未注入任何系统级真实鼠标/键盘点击。自测日志 46/46 项通过；900×600 自测亦全过（/tmp/silvics-121-accept/logs/new-flow-900-annotation.log）。

### 04 真实自测链：保存、Esc 草稿恢复、Enter 换行、首句标题、重开重叠

<img src="artifacts/04-真实自测-保存与重开.png" alt="04-真实自测链保存Esc-草稿恢复Enter-换行首句标题重开重叠" width="720">

[原图](artifacts/04-真实自测-保存与重开.png) · 通过 · 判据 日志逐项断言：初始批注 0；打开输入框自动聚焦 AnnotationComposerTextView；Esc 收起并保留草稿「临时草稿」、库仍 0；重开恢复草稿；Enter 仅在末尾新增一个换行（18 字→「…\n」）；第二行保留 [[自测目标]] #自测标签；⌘↩ 保存→1 条、标题「第一句自测标题」、锚点引文/位置 26、原文未改、草稿清、落 vault annotations/<id>.md；重开同选区为空输入→第二条 ID 不同；高亮所选→3 条、纯高亮 1 条；切走再回 marks=3（纯=1）。取消/失败重试断言见 Issue121EditorPopoverTests / Issue121IntegrationTests

合成事件（真实 NSTextView 委托 + 合成 keyDown/右键菜单 action），文件 /tmp/silvics-121-accept/logs/new-flow-annotation.log 判定=通过 全部检查通过。取消不产生记录在自测日志「打开/取消/暂存不建记录=通过 条数=0」；显式取消按钮、保存失败保留同文重试、右栏重试由测试覆盖（未拍输入框/失败态像素，见未覆盖）。

### 05 搜索命中上下文：命中来源 / 命中引文含关键词

<img src="artifacts/05-搜索命中上下文-基线vs新版.png" alt="05-搜索命中上下文命中来源-命中引文含关键词" width="631">

[原图](artifacts/05-搜索命中上下文-基线vs新版.png) · 待确认 · 判据 同一 annotation-search 夹具（5 条批注、搜「笔记」）：两版均 4 条命中、纯高亮不混入；新版每条副信息先保留「命中来源/命中引文」，下面各给一行上下文且都含关键词：来源「…被删除的原文笔记」「…被改写的原文笔记」，引文「合上笔记，先试着自己讲一遍」「…更有效：合上笔记，先试着…」；无截断到看不到关键词。命中来源行 meta 与上下文行重复来源前缀，见偏差待确认

静态截图（独立沙箱，默认主题）；2x 侧栏裁剪 x=0,120,508,980。断言由 Issue121OrganizeSearchTests（引文/来源/正文/短查询/标签/正文末）与 Issue121IntegrationTests.testR06SearchContextsAndExportAfterBridgeSave 在 full-final.log 通过。观察：来源命中行 meta 内已有截断的来源，上下文行再给完整来源，略显重复（见偏差/待确认说明）。

### 06 自测搜索：唯一词命中正文并带上下文（主区选中未跟随，待确认）

<img src="artifacts/06-自测搜索唯一词上下文-2x.png" alt="06-自测搜索唯一词命中正文并带上下文主区选中未跟随待确认" width="357">

[原图](artifacts/06-自测搜索唯一词上下文-2x.png) · 待确认 · 判据 保存后于批注模块搜「集成唯一词121」：行数=1、正文上下文「…测标题。正文集成唯一词121 第二行 [[自测目标]] #自测标签」、字段=命中正文；纯高亮不混入；可见摘要与搜索行一致（日志断言）。图中左栏 1 条命中与上下文清晰；自测只设查询词未点选结果，主区仍停在上一条纯高亮（不在命中内），见偏差待确认

细节放大 1 块 x2

### 07 重叠批注列表与 900×600 右栏滚动视口

<img src="artifacts/07-重叠批注与900右栏滚动.png" alt="07-重叠批注列表与-900600-右栏滚动视口" width="613">

[原图](artifacts/07-重叠批注与900右栏滚动.png) · 通过 · 判据 自测真实保存的两条批注锚定同一引文「被选中的文字在这里」（重叠）+ 一条纯高亮「另一段可高亮的文字」：1280×800 右栏三条完整（含纯高亮占位「写批注…（留空即纯高亮）」）；900×600 右栏浮层同宽 328 pt、可滚动视口，仅前两条完整可见，第三条在下方（ScrollView 生效）。点击左缘标记列出全部重叠的查看浮层见测试，未拍像素

状态由真实自测生成（场景 new-flow 重开：SILVICS_SELECT=选区批注交互自测原文 + SILVICS_REFINED_PANEL=annotations 复拍）；右图为同一次自测的 900×600 浮层窗口单独捕获。重叠查看/悬停/右键由 Issue121EditorInteractionTests（testMarkerClickOpensViewerListingAllOverlappingMarks 等）覆盖，见未覆盖。

### 08 重新关联：右栏待重新定位提示与「重新关联」入口

<img src="artifacts/08-重新关联-右栏待重定位-2x.png" alt="08-重新关联右栏待重新定位提示与重新关联入口" width="399">

[原图](artifacts/08-重新关联-右栏待重定位-2x.png) · 通过 · 判据 打开失锚原文笔记（annotation-demo 夹具预置后被改写引文），右栏批注页该行显示橙色提示「引文失锚：在原文选中新文字后可重新关联」+ 主题色「重新关联」按钮 + 待重新定位胶囊；引文「会被改掉的引文」与正文保留，不静默改锚点；独立批注页待重定位来源条同样显示「会被改写的原文笔记 · 待重新定位」+ 回到原文。点击后的成功/拒绝/歧义不自动错挂由测试覆盖

细节放大 1 块 x2

### 09 按来源导出 Markdown：模块底部入口（基线 vs 新版）

<img src="artifacts/09-导出入口与模块列表-基线vs新版.png" alt="09-按来源导出-Markdown模块底部入口基线-vs-新版" width="416">

[原图](artifacts/09-导出入口与模块列表-基线vs新版.png) · 通过 · 判据 批注模块「全部 5 篇」列表、选中态与副信息两版一致（逐像素差 3504 px 全部在左下导出入口区域）；新版底部固定「导出批注 Markdown…」按钮，图标+文案完整不折行、不挤压列表。导出内容按来源分组、含纯高亮标记/长引文/多行正文/已删除来源；取消不写、拒绝意外覆盖由测试覆盖

静态截图（module-annotation 夹具，1280×800）；左侧栏 2x 裁图 x=0,80,508,1520。导出动作测试：Issue121OrganizeExportTests.testR06ExportGroupsBySource... / testR06ExportDeletedSource... / testR06ExportCancelWritesNothing... / testR06ExportRefusesAccidentalOverwrite... 在 full-final.log 通过。系统 NSSavePanel 与点击后提示未拍像素（见未覆盖）。

### 10 只读剪藏阅读版：基线与新版逐像素一致，无回归

<img src="artifacts/10-只读剪藏-基线vs新版.png" alt="10-只读剪藏阅读版基线与新版逐像素一致无回归" width="720">

[原图](artifacts/10-只读剪藏-基线vs新版.png) · 通过 · 判据 clips-reading-demo 的「三档阅读演示」阅读版：标题、三档控件、正文、列表、引用、表格与两版一致；全窗 1280×800 与 900×600 各自 diff=0 px；裁剪区域亦一致。只读拖选保持有效并弹同一工具栏、剪藏 Markdown 档共用入口、批注不改剪藏正文均由合成事件测试覆盖

静态截图（独立沙箱，默认主题）；2x 正文裁剪 x=560,80,2000,820。全窗 diff：1280×800 为 0 px，900×600 为 0 px。只读剪藏上的选区工具栏未拍像素（取证通道仅正文自测能合成 mouseUp，见未覆盖）；Issue121IntegrationTests.testR04R05ReadOnlyClipSharesSelectionBridgeAndKeepsClipBody 与 Issue121EditorInteractionTests.testClipMarkdownAndReadonlyShareEntryButAIBubbleExcluded 在 full-final.log 通过。

### 11 900×600 最小窗主窗口：布局不重排（基线 vs 新版）

<img src="artifacts/11-900x600主窗-基线vs新版.png" alt="11-900600-最小窗主窗口布局不重排基线-vs-新版" width="720">

[原图](artifacts/11-900x600主窗-基线vs新版.png) · 通过 · 判据 900×600 主窗侧栏收起、标题与正文列不重排、三处高亮仍在；与基线逐像素差 144 px（@x=320,y=800）= 纯高亮左缘线（同 02）。右栏浮层 900×600 版式两版一致（逐像素差 518 px 均在时间戳 x=544,y=384/736）；1280×800 见 01/07

静态截图（annotation-demo + SILVICS_REFINED_PANEL=annotations，独立沙箱）。900×600 右栏浮层另由 07 展示；基线版本浮层对照保存在 /tmp/silvics-121-accept/raw/B-annotation-demo-900-1.png（差仅时间戳）。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-正文高亮-基线vs新版-1280.png` | 静态截图（DEBUG 夹具，独立沙箱；默认主题苔绿浅色）；左基线、右新版。对比命令 shot-compare diff --tolerance 4：144 px (0.003%)，区块 x=640 y=800 w=32 h=32。 | — |
| `artifacts/02-纯高亮与批注左缘-细节2x.png` | 2x 原像素细节（从 2560×1600 捕获裁 540,430,1400,500，左右并排）。新版实现见 EditorView.drawAnnotationHighlights：仅 !isPureHighlight 画左缘条；视觉规范第 27 行仍写所有批注高亮都有左缘，记入偏差待确认。 | — |
| `artifacts/03-拖选工具栏-正文.png` | 合成事件：真实 EditorTextView.setSelectedRange + NSEvent mouseUp 走 EditorTextView.mouseUp，随后真实右键菜单 action addAnnotation: / highlightSelection:；不是系统级鼠标注入；本报告未注入任何系统级真实鼠标/键盘点击。自测日志 46/46 项通过；900×600 自测亦全过（/tmp/silvics-121-accept/logs/new-flow-900-annotation.log）。 | — |
| `artifacts/04-真实自测-保存与重开.png` | 合成事件（真实 NSTextView 委托 + 合成 keyDown/右键菜单 action），文件 /tmp/silvics-121-accept/logs/new-flow-annotation.log 判定=通过 全部检查通过。取消不产生记录在自测日志「打开/取消/暂存不建记录=通过 条数=0」；显式取消按钮、保存失败保留同文重试、右栏重试由测试覆盖（未拍输入框/失败态像素，见未覆盖）。 | — |
| `artifacts/05-搜索命中上下文-基线vs新版.png` | 静态截图（独立沙箱，默认主题）；2x 侧栏裁剪 x=0,120,508,980。断言由 Issue121OrganizeSearchTests（引文/来源/正文/短查询/标签/正文末）与 Issue121IntegrationTests.testR06SearchContextsAndExportAfterBridgeSave 在 full-final.log 通过。观察：来源命中行 meta 内已有截断的来源，上下文行再给完整来源，略显重复（见偏差/待确认说明）。 | — |
| `artifacts/06-自测搜索唯一词上下文-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/07-重叠批注与900右栏滚动.png` | 状态由真实自测生成（场景 new-flow 重开：SILVICS_SELECT=选区批注交互自测原文 + SILVICS_REFINED_PANEL=annotations 复拍）；右图为同一次自测的 900×600 浮层窗口单独捕获。重叠查看/悬停/右键由 Issue121EditorInteractionTests（testMarkerClickOpensViewerListingAllOverlappingMarks 等）覆盖，见未覆盖。 | — |
| `artifacts/08-重新关联-右栏待重定位-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/09-导出入口与模块列表-基线vs新版.png` | 静态截图（module-annotation 夹具，1280×800）；左侧栏 2x 裁图 x=0,80,508,1520。导出动作测试：Issue121OrganizeExportTests.testR06ExportGroupsBySource... / testR06ExportDeletedSource... / testR06ExportCancelWritesNothing... / testR06ExportRefusesAccidentalOverwrite... 在 full-final.log 通过。系统 NSSavePanel 与点击后提示未拍像素（见未覆盖）。 | — |
| `artifacts/10-只读剪藏-基线vs新版.png` | 静态截图（独立沙箱，默认主题）；2x 正文裁剪 x=560,80,2000,820。全窗 diff：1280×800 为 0 px，900×600 为 0 px。只读剪藏上的选区工具栏未拍像素（取证通道仅正文自测能合成 mouseUp，见未覆盖）；Issue121IntegrationTests.testR04R05ReadOnlyClipSharesSelectionBridgeAndKeepsClipBody 与 Issue121EditorInteractionTests.testClipMarkdownAndReadonlyShareEntryButAIBubbleExcluded 在 full-final.log 通过。 | — |
| `artifacts/11-900x600主窗-基线vs新版.png` | 静态截图（annotation-demo + SILVICS_REFINED_PANEL=annotations，独立沙箱）。900×600 右栏浮层另由 07 展示；基线版本浮层对照保存在 /tmp/silvics-121-accept/raw/B-annotation-demo-900-1.png（差仅时间戳）。 | — |

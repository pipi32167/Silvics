# Silvics · feat/issue-121-interaction 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | b6f0828（验收提交）· 基线 2c357d5 · 旧报告 a16d291 |
| 验收时间 | 2026-12-29 23:17 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / 2560x1600 @2x（1280×800 主窗、900×600 窄窗）/ 默认主题（苔绿浅色） |
| 数据 | b6f0828 UI 证据：独立副本 SilvicsCapture121.app（com.silvics.app.capture121，独立 /tmp 三沙箱）跑 annotation-flow-demo @1280×800、@900×600 与 annotation-search @1280×800 三场景一次，SILVICS_DB + SILVICS_VAULT + SILVICS_NO_SYNC=1 齐全，产出 35 张图；沿用既有验收目录的基线 2c357d5 / 旧版 a16d291 raw 原图与未改界面证据（raw 保留在 artifacts/raw/，旧报告归档 archive-a16d291/）。全量 Debug 测试（b6f0828，内部盘）：Executed 2226 tests, with 0 failures (0 unexpected) in 378.093 (379.183) seconds，** TEST SUCCEEDED **。不碰真实库/vault/偏好/钥匙串/用户运行中的 Silvics；不发 AI 请求。 |
| 缓存版本 | 不适用（macOS 原生应用） |
| 验收人 | agent |

## 结论

通过 16 项，不通过 0 项，待确认 0 项，未覆盖 11 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 基线与新版：正文高亮与右栏（1280×800，a16d291 证据） | 同一 annotation-demo 夹具 1280×800：正文三处高亮位置、文字与右栏 3 条批注一致、不遮字；逐像素差 144 px（@x=640,y=800 32×32）= 纯高亮左缘线（见 02）；右栏 4 页签「连接/大纲/批注/AI」完整。b6f0828 未改本夹具涉及的绘制与列表行（改动只在搜索命中行去重与上下文行数），沿用 a16d291 raw 原图重新生成对照 | 通过 | `artifacts/01-正文高亮与右栏-基线2c357d5-vs-新版a16d291-1280.png` |
| 02 | 关键细节 2x：纯高亮只画底色，有文字批注加左缘 2pt（决定已落实） | 决定：纯高亮只画底色，有文字的批注加左缘竖线。a16d291 第 4 段纯高亮（把难记的内容拆小…）只有淡绿底、无左缘；第 2/3 段有文字批注为淡绿底 + 左缘 2pt 深绿标记，两组同屏可区分、不遮首字；基线第 4 段仍有左缘线（差 144 px）。b6f0828 已在 docs/设计-视觉规范.md 同步该口径（批注高亮行：纯高亮只画底色，有文字另加左缘 2pt），并在 05（重开图 1280/900 原图）同屏复现同一区分。原待确认偏差已按决定关闭 | 通过 | `artifacts/02-纯高亮只画底色-有文字批注加左缘-细节2x.png` |
| 03 | 拖选工具栏：正文选区旁四项，不抢焦点、不改阅读位置（b6f0828 1280×800） | EditorTextView.setSelectedRange {26,9} 后合成 NSEvent.mouseUp 走 EditorTextView.mouseUp：浮层出现、面板高 40 pt、firstResponder 仍为 EditorTextView、滚动 origin (0,0) 不变；工具栏 292×40 pt 四项「高亮｜批注｜问 AI｜复制」图标+文案完整；主菜单「添加批注…」⌥⌘B 与「高亮所选」存在；900×600 同一自测同过。全部为 AppKit 进程内合成事件，非系统级鼠标 | 通过 | `artifacts/03-拖选工具栏-b6f0828-1280.png` |
| 04 | 就地输入框三态：空态禁用保存 / 填入两行保存可用 / 展开（b6f0828 1280×800） | 空态：内容为空、可保存=false、保存按钮置灰，占位「写批注… 支持 Markdown、[[双链]]、#标签」，面板 340×154 pt；填入两行「第一句自测标题。正文集成唯一词121 / 第二行 [[自测目标]] #自测标签」后可保存=true、保存按钮变为可用主题色；toggleExpanded() 后 340×300 pt、左下按钮由「展开」变「收起」，收起回 154 后 ⌘↩ 保存成功。日志「输入框自动聚焦/输入框空态/空态禁用保存/输入框紧凑尺寸/输入两行后保存可用/输入框可展开/输入框收起回紧凑高度/⌘↩ 保存成功并收起」均通过 | 通过 | `artifacts/04-输入框-空态-填入两行-展开-b6f0828-1280.png` |
| 05 | 保存 / 切换 / 重开后重画 2 条重叠批注 + 1 条纯高亮（b6f0828 1280×800） | 自测链：⌘↩ 保存→条数 1、首句标题「第一句自测标题」、锚点引文「被选中的文字在这里」位置 26、原文未改、落 vault、marks=1；同选区再写第二条（ID 不同）与「高亮所选」纯高亮→条数 3（纯高亮 1、引文「另一段可高亮的文字」）；切到另一篇再切回 marks=3（纯=1）、原文不变，底部提示「已添加高亮。」。图：右图第二段有文字批注带左缘竖线、第三段纯高亮只有底色，与 02 的决定一致；900×600 同一自测同过（原图 capture-annotation-07-reopened.png，裁剪 artifacts/raw/b6-reopened-900.png） | 通过 | `artifacts/05-保存与重开-3条标记-b6f0828-1280.png` |
| 06 | 搜索命中与选择：输入不自动切走，选择后打开实际命中项（b6f0828 宽/窄两尺寸） | 决定：搜索输入不自动切换阅读项，选择后打开实际命中。日志：设查询词「集成唯一词121」后「搜索不自动切走正在读的笔记=通过（搜索前后均为另一段可高亮的文字，选中不变）」；行数=1、正文上下文「…题。正文集成唯一词121 第二行 [[自测目标]] #自测标签」、字段=命中正文、纯高亮不混入；再经 RefinedSelection.step 上下键落到命中项后「上下键按命中列表选择=通过」「结果选择后左栏与主区一致=通过（主区=左栏=第一句自测标题）」「主区打开实际命中项正文=通过 正文含唯一词=true」。图：1280 左栏搜索「集成唯一词121」全部 1 条命中、该行勾选，主区标题/正文/来源条即该命中；900 窄窗按规则隐藏左栏，主区同样打开命中项（左栏数据由日志断言） | 通过 | `artifacts/06-搜索命中与选择-宽窄两尺寸-b6f0828.png` |
| 07 | 搜索命中来源：不重复显示来源、上下文两行完整（基线 / a16d291 / b6f0828 三版对比） | 决定：命中来源不重复显示来源。b6f0828 命中来源行 meta 只留「命中来源 · 原文已删除」「命中来源 · 待重新定位」，不再重复截断来源；上下文行给完整「来源：…被删除的原文笔记」「来源：…被改写的原文笔记」；命中引文行 meta 仍保留来源、上下文给「引文：…」；第 4 条引文上下文折两行后整词可见「…更有效：合上笔记，先试着自己讲一遍」（lineLimit(2)）；纯高亮不混入、共 4 条命中。三版同夹具同尺寸：基线只有结果行，a16d291 增上下文但 meta 重复来源，b6f0828 去重 + 两行上下文 | 通过 | `artifacts/07-搜索命中来源去重-三版对比-2x.png` |
| 08 | 重叠批注查看浮层：点左缘 2pt 标记列出全部重叠批注（b6f0828 宽/窄两尺寸） | 自测构造 NSEvent leftMouseDown/leftMouseUp 直接交给 EditorTextView 点左缘标记（标记 {{302.25,96},{7,20}}）后：「点左缘标记查看重叠批注=通过 浮层=显示 条数=2」。图：标题「批注（2）」列出同一引文「被选中的文字在这里」的两条批注（第一句自测标题 / 第二条自测批注），各带引文、正文与「编辑 / 独立打开 / 右栏定位」；1280×800 与 900×600 浮层尺寸一致（680×444 px @2x）；主窗对应帧 capture-annotation-08-viewer-0.png 显示点选前的主窗状态 | 通过 | `artifacts/08-重叠批注查看浮层-宽窄两尺寸-b6f0828.png` |
| 09 | 只读剪藏阅读版选区工具栏：四项完整、正文未改写（b6f0828 1280×800） | 只读剪藏「选区批注自测只读剪藏」阅读版：setSelectedRange {20,11} + 合成 mouseUp 弹工具栏，引文=只读剪藏里可拖选的文字，四项「高亮｜批注｜问 AI｜复制」完整、工具栏 292×40 pt；「只读剪藏选区弹工具栏=通过」「只读剪藏正文未被改写=通过」；900×600 同一自测同过（见 16）。仅覆盖阅读版，不覆盖剪藏异步重入（另一任务并行处理，见未覆盖） | 通过 | `artifacts/09-只读剪藏选区工具栏-b6f0828-1280.png` |
| 10 | 只读剪藏阅读版：基线与新版逐像素一致、无回归（a16d291 证据，b6f0828 未改阅读版绘制） | clips-reading-demo「三档阅读演示」阅读版：标题、三档控件、正文、列表、引用、表格与基线完全一致；全窗 1280×800 与 900×600 各自 diff=0 px，裁剪区域亦一致。b6f0828 未改剪藏阅读版渲染（仅改搜索命中行与取证自测），沿用既有 raw 原图重新生成对照 | 通过 | `artifacts/10-只读剪藏阅读版-基线2c357d5-vs-a16d291.png` |
| 11 | 按来源导出 Markdown：模块底部入口与模块列表（a16d291 证据，b6f0828 未改） | 批注模块「全部 5 篇」列表、选中态与副信息两版一致（逐像素差 3504 px 全部在左下导出入口区域）；新版底部固定「导出批注 Markdown…」按钮，图标+文案完整不折行、不挤列表。导出按来源分组、含纯高亮标记/长引文/多行正文/已删除来源，取消不写、拒绝覆盖由 Issue121OrganizeExportTests 覆盖。b6f0828 仅改搜索命中行，模块列表未变 | 通过 | `artifacts/11-导出入口与模块列表-基线2c357d5-vs-a16d291.png` |
| 12 | 右栏批注页：重叠两条 + 纯高亮一条、900×600 可滚动视口（a16d291 证据） | 自测真实保存的两条批注锚定同一引文（重叠）+ 一条纯高亮：1280×800 右栏批注页三条完整（含纯高亮占位「写批注…（留空即纯高亮）」，动作「独立打开/回到原文/转为笔记/删除」）；900×600 右栏浮层同宽 328 pt、可滚动，仅前两条完整可见。HEAD 代码核对同文案/按钮（RefinedReferencePanel.swift）。像素证据版本为 a16d291：b6f0828 重构右栏草稿落盘与重新关联候选并重排该行，文案未变但本线未重拍 | 通过 | `artifacts/12-重叠批注右栏列表与900滚动-a16d291.png` |
| 13 | 重新关联：右栏失锚提示、重新关联按钮与待重新定位胶囊（a16d291 证据） | 打开失锚原文（annotation-demo 夹具预置后被改写引文）：右栏批注页该行显示橙色提示「引文失锚：在原文选中新文字后可重新关联」+ 主题色「重新关联」按钮 + 待重新定位胶囊；引文「会被改掉的引文」与正文保留、不静默改锚；独立批注页待重定位来源条显示「会被改写的原文笔记 · 待重新定位」+ 回到原文。HEAD 代码核对该行文案/按钮/样式未变（RefinedReferencePanel.relocationRow）；点击后的成功/拒绝/歧义由 Issue121AnchorFixTests 与 Issue121StorageTests.testR05Relocate* 覆盖。像素为 a16d291 旧证据，b6f0828 未重拍右栏 | 通过 | `artifacts/13-重新关联右栏待重定位-a16d291.png` |
| 14 | 900×600 最小窗主窗口：布局不重排（基线 2c357d5 vs a16d291，b6f0828 未改） | 900×600 主窗侧栏收起、标题与正文列不重排、三处高亮仍在；与基线逐像素差 144 px（@x=320,y=800）= 纯高亮左缘线（同 02）。b6f0828 的 900×600 新状态见 06、15、16 | 通过 | `artifacts/14-900x600主窗-基线2c357d5-vs-a16d291.png` |
| 15 | 900×600 窄窗：输入框三态与重叠查看浮层（b6f0828） | 同一自测在 900×600 跑第二遍，日志 47 项检查全过、数值与 1280×800 一致：空态 340×154 保存禁用、两行保存可用、展开 340×300 底栏变「收起」、点左缘标记查看浮层 2 条（680×444 px @2x）；窄窗左栏按规则隐藏，正文列不重排 | 通过 | `artifacts/15-900x600浮层-空态-填入两行-展开-重叠查看-b6f0828.png` |
| 16 | 900×600 窄窗：只读剪藏选区与工具栏（b6f0828） | 900×600 下只读剪藏「选区批注自测只读剪藏」阅读版（左栏隐藏）选中「只读剪藏里可拖选的文字」弹同一工具栏，四项完整（584×80 px @2x = 292×40 pt）；日志「只读剪藏选区弹工具栏=通过 选区={20,11}」「只读剪藏正文未被改写=通过」 | 通过 | `artifacts/16-900x600只读剪藏选区与工具栏-b6f0828.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 纯高亮的左缘 2pt 标记 | 决定：纯高亮只画底色；有文字的批注加左缘竖线（2pt 主题色）。旧规范未写例外 | 实现按决定：EditorView.drawAnnotationHighlights 仅 !isPureHighlight 画左缘；b6f0828 已同步 docs/设计-视觉规范.md「批注高亮」行为「纯高亮只画底色；有文字的批注另加左缘 2 pt」。b6f0828 重开图 1280/900 同屏复现（05、15） | 已修复 | `artifacts/02-纯高亮只画底色-有文字批注加左缘-细节2x.png` |
| 搜索输入后的主区选中项 | 决定：搜索输入不自动切换阅读项；选择后打开实际命中 | b6f0828 输入查询不改选中/主区（日志「搜索不自动切走正在读的笔记=通过」）；选择走 RefinedSelection.step + app.select（与侧栏行/上下键同一入口），测后左栏与主区一致、主区正文含唯一词（06、07） | 已修复 | `artifacts/06-搜索命中与选择-宽窄两尺寸-b6f0828.png` |
| 搜索命中来源行的重复信息 | 决定：命中来源不重复显示来源（上下文行已给完整来源） | b6f0828 AnnotationBrowse.searchDetail：命中来源行 meta 只留「命中来源 · 原文已删除 / 待重新定位」，上下文行给「来源：…」；命中引文/正文且来源不命中时 meta 仍保留来源；第 4 条上下文折两行整词可见（07） | 已修复 | `artifacts/07-搜索命中来源去重-三版对比-2x.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 系统级真实键鼠/菜单/拖选与中文输入法组字 | 本轮点击、键盘与输入全部是 AppKit 进程内合成事件 / 直接 API：setSelectedRange 设选区、构造 NSEvent.leftMouseUp/rightMouseDown 后直接交 EditorTextView、NSApp.sendAction 触发 addAnnotation:/highlightSelection:、构造 keyEvent 后直接交输入框、composer.insertText、popover.toggleExpanded()、RefinedSelection.step + app.select；未用 CGEvent/osascript/System Events/辅助功能/录屏，未做系统级点击。真实拖选、真实右键菜单点击、真实 Esc/Enter/⌘↩、真点展开/收起、真点左缘标记、真点剪藏选区未覆盖。组字期间隐藏高亮/不抢按键由 Issue121IntegrationTests 与 Issue121EditorInteractionTests 覆盖 |
| 剪藏异步重入风险（另一任务并行处理） | 同一时间有另一任务处理剪藏异步重入/剪藏编辑态校验。本报告截图只覆盖只读剪藏阅读版选区工具栏（09、16）与阅读版无回归（10），未验证该异步重入风险，不能据此认为该风险已在截图中验过 |
| 输入框保存失败/冲突提示与重试、显式取消动作的像素 | 本轮补拍空态、填入两行、展开/收起三态（04、15）；失败/冲突态需要真实保存失败，未拍。保存失败保留同文重试、冲突「载入最新」、取消不写由 Issue121EditorPopoverTests、Issue121IntegrationTests、Issue121AnchorFixTests、Issue121DraftFixTests 覆盖（全量 2226 项通过） |
| b6f0828 右栏批注页像素（重叠列表、900 滚动、待重新定位入口） | 12、13 沿用 a16d291 旧证据（raw 与 2x 图归档保留）：b6f0828（0b6a348/97b695d）重构右栏草稿停笔落盘与重新关联候选并重排该行。HEAD 代码核对提示/按钮文案与样式未变（RefinedReferencePanel.relocationRow、actions），但本线受保护取证通道只覆盖自测流程，未重拍右栏；b6f0828 新拍的重叠证据为 08 查看浮层与 05 主窗重开标记 |
| 重新关联点击后的成功/拒绝/歧义提示 | 13 仅拍到入口与待重定位态；点击需系统级鼠标。保留 ID/正文/标题/链接/标签、歧义与跨来源拒绝、删除来源保留、重叠引文候选由 Issue121AnchorFixTests 与 Issue121StorageTests.testR05Relocate* 覆盖（全量） |
| 导出保存面板、取消与写入后的提示 | 11 仅拍到模块底部导出入口；系统 NSSavePanel 需点击。按来源分组/纯高亮/长引文/多行/已删除来源、取消不写、拒绝覆盖由 Issue121OrganizeExportTests 覆盖（全量） |
| 右栏滚动到目标的自动滚动动画 | 12 拍到 900×600 右栏仅露前两条的可滚动视口；定位请求先 scrollTo 再聚焦由 Issue121StorageTests.testR05FocusRequestIsExplicitAndConsumedOnlyForMatchingToken 与 RefinedAnnotationsPage.scheduleFocus 覆盖 |
| 深色与其它主题、Release 构建 | 按 AGENTS 验收只出默认主题（苔绿浅色）截图；未测深色/其它主题，未跑 Release 测试（Release 下 @testable import 无法解析） |
| 主窗与浮层叠合的单帧截图 | SILVICS_CAPTURE_FRAME=1 自绘捕获按窗口输出：主窗 -0、独立浮层面板 -1 为分窗多张，03/04/05/08/09/15/16 为 shot-compare 拼接后的证据；未用 screencapture 录屏叠合 |
| 剪藏「原版 / Markdown」档的选区工具栏 | 09、16 只拍只读剪藏阅读版；原版 HTML 与 Markdown 档共用入口与排除 AI 气泡由 Issue121IntegrationTests.testR04R05ReadOnlyClipSharesSelectionBridgeAndKeepsClipBody / testClipMarkdownAndReadonlyShareEntryButAIBubbleExcluded 覆盖 |
| 900×600 窄窗左栏命中列表像素 | 窄窗按规则自动隐藏左栏（06 下图、16）；左栏数据一致性由自测日志「结果选择后左栏与主区一致=通过」断言，左栏像素覆盖以 1280×800 的 06 上图与 07 为准 |

## 复现命令

```bash
# 1) 全量（内置盘已跑，记录在 /private/tmp/silvics-121-internal.P3TJmfW0/logs/full-reviewed.log，本轮未重跑）：xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' ... test → Executed 2226 tests, with 0 failures (0 unexpected) in 378.093 (379.183) seconds；** TEST SUCCEEDED **
# 2) b6f0828 三场景取证（内置盘；取证副本 SilvicsCapture121.app，独立 /tmp 沙箱；脚本 /private/tmp/silvics-121-internal.P3TJmfW0/logs/shots/run-scene.sh）：
R=/private/tmp/silvics-121-internal.P3TJmfW0; "$R/logs/shots/run-scene.sh" annotation-flow-demo-1280x800 annotation-flow-demo annotation 1280x800; "$R/logs/shots/run-scene.sh" annotation-flow-demo-900x600 annotation-flow-demo annotation 900x600; "$R/logs/shots/run-scene.sh" annotation-search-1280x800 annotation-search "" 1280x800  # 启动参数 SILVICS_DB+SILVICS_VAULT+SILVICS_NO_SYNC=1+SILVICS_NO_UPDATE=1，SILVICS_CAPTURE_FRAME=1；每场景只跑一次
# 3) 报告输入：b6f0828 新图在 /Volumes/WD_BLACK_2T/tmp/reports/silvics-121/internal-b6f0828/shots/（35 张）；输入裁剪只对原图裁矩形（PIL crop，不拼图）写入 artifacts/raw/b6-*.png；基线 2c357d5 与 a16d291 raw 原图沿用 artifacts/raw/（旧报告归档 archive-a16d291/）
SC=~/.local/bin/shot-compare; D=/Volumes/WD_BLACK_2T/tmp/reports/silvics-feat-issue-121-interaction; N=/Volumes/WD_BLACK_2T/tmp/reports/silvics-121/internal-b6f0828/shots; R=$D/artifacts/raw  # 4) 全部证据图由 shot-compare 生成（未手写/手拼）：init --project Silvics --branch feat/issue-121-interaction --commit ...；随后 pair/grid --report 生成 01..16（如 $SC grid $N/annotation-flow-demo-1280x800/capture-annotation-02-composer-empty-1.png $N/annotation-flow-demo-1280x800/capture-annotation-03-composer-filled-1.png $N/annotation-flow-demo-1280x800/capture-annotation-04-composer-expanded-1.png --cols 3 --dir $D --out 04-输入框-空态-填入两行-展开-b6f0828-1280.png --report ...）；diff --tolerance 4 只在 /tmp/sc-scratch-121 取数，不写入报告；deviation --verdict 已修复 ×3；uncovered ×11；repro ×5；finish
sips -Z 1024 <归档图>（11/12/13 再 -Z 900，07 另用 256 色量化减小体积，视觉核对无碍）；cp report.md + artifacts/*.png → docs/acceptance/批注交互-v0.17.18/；整份 ≤ 2MB；只 git add docs/acceptance/批注交互-v0.17.18/ 并提交 [issue-121]
/Users/million/.local/bin/shot-compare finish --dir 
```

## 证据图

### 01 基线与新版：正文高亮与右栏（1280×800，a16d291 证据）

<img src="artifacts/01-正文高亮与右栏-基线2c357d5-vs-新版a16d291-1280.png" alt="01-基线与新版正文高亮与右栏1280800a16d291-证据" width="720">

[原图](artifacts/01-正文高亮与右栏-基线2c357d5-vs-新版a16d291-1280.png) · 通过 · 判据 同一 annotation-demo 夹具 1280×800：正文三处高亮位置、文字与右栏 3 条批注一致、不遮字；逐像素差 144 px（@x=640,y=800 32×32）= 纯高亮左缘线（见 02）；右栏 4 页签「连接/大纲/批注/AI」完整。b6f0828 未改本夹具涉及的绘制与列表行（改动只在搜索命中行去重与上下文行数），沿用 a16d291 raw 原图重新生成对照

静态截图（DEBUG 夹具，独立沙箱，默认主题苔绿浅色）：左 基线 2c357d5、右 新版 a16d291（b6f0828 未改此界面；raw 原图沿用既有验收目录 artifacts/raw/01-a-*、01-b-*）。shot-compare diff --tolerance 4：144 px (0.003%)。

### 02 关键细节 2x：纯高亮只画底色，有文字批注加左缘 2pt（决定已落实）

<img src="artifacts/02-纯高亮只画底色-有文字批注加左缘-细节2x.png" alt="02-关键细节-2x纯高亮只画底色有文字批注加左缘-2pt决定已落实" width="720">

[原图](artifacts/02-纯高亮只画底色-有文字批注加左缘-细节2x.png) · 通过 · 判据 决定：纯高亮只画底色，有文字的批注加左缘竖线。a16d291 第 4 段纯高亮（把难记的内容拆小…）只有淡绿底、无左缘；第 2/3 段有文字批注为淡绿底 + 左缘 2pt 深绿标记，两组同屏可区分、不遮首字；基线第 4 段仍有左缘线（差 144 px）。b6f0828 已在 docs/设计-视觉规范.md 同步该口径（批注高亮行：纯高亮只画底色，有文字另加左缘 2pt），并在 05（重开图 1280/900 原图）同屏复现同一区分。原待确认偏差已按决定关闭

2x 原像素细节（从 2560×1600 捕获裁 540,430,1400,500，左右并排；raw 沿用 artifacts/raw/02-a-pc-*、02-b-pc-*）。新版实现 EditorView.drawAnnotationHighlights：仅 !isPureHighlight 画左缘条；diff --tolerance 4：144 px (0.021%) 区块 x=128 y=384 32×32。

### 03 拖选工具栏：正文选区旁四项，不抢焦点、不改阅读位置（b6f0828 1280×800）

<img src="artifacts/03-拖选工具栏-b6f0828-1280.png" alt="03-拖选工具栏正文选区旁四项不抢焦点不改阅读位置b6f0828-1280800" width="640">

[原图](artifacts/03-拖选工具栏-b6f0828-1280.png) · 通过 · 判据 EditorTextView.setSelectedRange {26,9} 后合成 NSEvent.mouseUp 走 EditorTextView.mouseUp：浮层出现、面板高 40 pt、firstResponder 仍为 EditorTextView、滚动 origin (0,0) 不变；工具栏 292×40 pt 四项「高亮｜批注｜问 AI｜复制」图标+文案完整；主菜单「添加批注…」⌥⌘B 与「高亮所选」存在；900×600 同一自测同过。全部为 AppKit 进程内合成事件，非系统级鼠标

AppKit 合成事件（直接调 mouseUp 与 NSApp.sendAction 右键菜单 action），非系统级输入。左：b6f0828 主窗裁剪 artifacts/raw/b6-sel-1280.png（来自 capture-annotation-01-toolbar-0.png，裁剪 x=560,y=375,w=1740,h=420）；右：capture-annotation-01-toolbar-1.png（584×80 px @2x）。自测日志 53 行、47 项检查全过、判定=通过 全部检查通过。

### 04 就地输入框三态：空态禁用保存 / 填入两行保存可用 / 展开（b6f0828 1280×800）

<img src="artifacts/04-输入框-空态-填入两行-展开-b6f0828-1280.png" alt="04-就地输入框三态空态禁用保存-填入两行保存可用-展开b6f0828-1280800" width="720">

[原图](artifacts/04-输入框-空态-填入两行-展开-b6f0828-1280.png) · 通过 · 判据 空态：内容为空、可保存=false、保存按钮置灰，占位「写批注… 支持 Markdown、[[双链]]、#标签」，面板 340×154 pt；填入两行「第一句自测标题。正文集成唯一词121 / 第二行 [[自测目标]] #自测标签」后可保存=true、保存按钮变为可用主题色；toggleExpanded() 后 340×300 pt、左下按钮由「展开」变「收起」，收起回 154 后 ⌘↩ 保存成功。日志「输入框自动聚焦/输入框空态/空态禁用保存/输入框紧凑尺寸/输入两行后保存可用/输入框可展开/输入框收起回紧凑高度/⌘↩ 保存成功并收起」均通过

三张均为 b6f0828 独立浮层面板窗口（同一受保护自测通道 captureAll：主窗 -0、面板 -1）；面板 680×308、680×308、680×600 px @2x。操作来自直接 API（insertText、toggleExpanded）与合成 keyDown（Esc/Enter/⌘↩），非系统级键鼠/中文输入法。取消按钮像素可见；保存失败/冲突提示未拍（见未覆盖）。

### 05 保存 / 切换 / 重开后重画 2 条重叠批注 + 1 条纯高亮（b6f0828 1280×800）

<img src="artifacts/05-保存与重开-3条标记-b6f0828-1280.png" alt="05-保存-切换-重开后重画-2-条重叠批注--1-条纯高亮b6f0828-1280800" width="720">

[原图](artifacts/05-保存与重开-3条标记-b6f0828-1280.png) · 通过 · 判据 自测链：⌘↩ 保存→条数 1、首句标题「第一句自测标题」、锚点引文「被选中的文字在这里」位置 26、原文未改、落 vault、marks=1；同选区再写第二条（ID 不同）与「高亮所选」纯高亮→条数 3（纯高亮 1、引文「另一段可高亮的文字」）；切到另一篇再切回 marks=3（纯=1）、原文不变，底部提示「已添加高亮。」。图：右图第二段有文字批注带左缘竖线、第三段纯高亮只有底色，与 02 的决定一致；900×600 同一自测同过（原图 capture-annotation-07-reopened.png，裁剪 artifacts/raw/b6-reopened-900.png）

b6f0828 主窗内容区裁剪（artifacts/raw/b6-saved-1280.png、b6-reopened-1280.png，x=560,y=100,w=1700,h=1500 @2x，来自 capture-annotation-05-saved.png 与 capture-annotation-07-reopened.png）。切换后的另一篇见原图 capture-annotation-06-switched.png。AppKit 合成事件/直接 API。

### 06 搜索命中与选择：输入不自动切走，选择后打开实际命中项（b6f0828 宽/窄两尺寸）

<img src="artifacts/06-搜索命中与选择-宽窄两尺寸-b6f0828.png" alt="06-搜索命中与选择输入不自动切走选择后打开实际命中项b6f0828-宽-窄两尺寸" width="489">

[原图](artifacts/06-搜索命中与选择-宽窄两尺寸-b6f0828.png) · 通过 · 判据 决定：搜索输入不自动切换阅读项，选择后打开实际命中。日志：设查询词「集成唯一词121」后「搜索不自动切走正在读的笔记=通过（搜索前后均为另一段可高亮的文字，选中不变）」；行数=1、正文上下文「…题。正文集成唯一词121 第二行 [[自测目标]] #自测标签」、字段=命中正文、纯高亮不混入；再经 RefinedSelection.step 上下键落到命中项后「上下键按命中列表选择=通过」「结果选择后左栏与主区一致=通过（主区=左栏=第一句自测标题）」「主区打开实际命中项正文=通过 正文含唯一词=true」。图：1280 左栏搜索「集成唯一词121」全部 1 条命中、该行勾选，主区标题/正文/来源条即该命中；900 窄窗按规则隐藏左栏，主区同样打开命中项（左栏数据由日志断言）

b6f0828 两张完整主窗：上 1280×800（capture-annotation-10-search.png，2560×1600 @2x）、下 900×600（1800×1200 @2x）。查询词由直接 API 设置，选择走 RefinedSelection.step + app.select（与侧栏行点击、上下键同一入口），非系统级键盘事件。原「主区选中未跟随」偏差已按决定关闭，见偏差清单。

### 07 搜索命中来源：不重复显示来源、上下文两行完整（基线 / a16d291 / b6f0828 三版对比）

<img src="artifacts/07-搜索命中来源去重-三版对比-2x.png" alt="07-搜索命中来源不重复显示来源上下文两行完整基线-a16d291-b6f0828-三版对比" width="640">

[原图](artifacts/07-搜索命中来源去重-三版对比-2x.png) · 通过 · 判据 决定：命中来源不重复显示来源。b6f0828 命中来源行 meta 只留「命中来源 · 原文已删除」「命中来源 · 待重新定位」，不再重复截断来源；上下文行给完整「来源：…被删除的原文笔记」「来源：…被改写的原文笔记」；命中引文行 meta 仍保留来源、上下文给「引文：…」；第 4 条引文上下文折两行后整词可见「…更有效：合上笔记，先试着自己讲一遍」（lineLimit(2)）；纯高亮不混入、共 4 条命中。三版同夹具同尺寸：基线只有结果行，a16d291 增上下文但 meta 重复来源，b6f0828 去重 + 两行上下文

侧栏 2x 裁剪 x=0,120,508,980。左 基线 2c357d5 与中 a16d291 沿用旧证据 raw（artifacts/raw/05-g1-pc-B-search.png、05-g2-pc-N-search.png）；右 b6f0828 由 annotation-search-1280x800/capture.png（2560×1600）裁出 artifacts/raw/b6-search-sidebar.png。原「重复来源」偏差已按决定关闭，见偏差清单。

### 08 重叠批注查看浮层：点左缘 2pt 标记列出全部重叠批注（b6f0828 宽/窄两尺寸）

<img src="artifacts/08-重叠批注查看浮层-宽窄两尺寸-b6f0828.png" alt="08-重叠批注查看浮层点左缘-2pt-标记列出全部重叠批注b6f0828-宽-窄两尺寸" width="720">

[原图](artifacts/08-重叠批注查看浮层-宽窄两尺寸-b6f0828.png) · 通过 · 判据 自测构造 NSEvent leftMouseDown/leftMouseUp 直接交给 EditorTextView 点左缘标记（标记 {{302.25,96},{7,20}}）后：「点左缘标记查看重叠批注=通过 浮层=显示 条数=2」。图：标题「批注（2）」列出同一引文「被选中的文字在这里」的两条批注（第一句自测标题 / 第二条自测批注），各带引文、正文与「编辑 / 独立打开 / 右栏定位」；1280×800 与 900×600 浮层尺寸一致（680×444 px @2x）；主窗对应帧 capture-annotation-08-viewer-0.png 显示点选前的主窗状态

b6f0828 独立查看浮层窗口：左 1280×800、右 900×600（各 capture-annotation-08-viewer-1.png）。AppKit 合成 mouseDown/mouseUp，直接调 EditorTextView，非系统级点击。主窗右栏列表见 12。

### 09 只读剪藏阅读版选区工具栏：四项完整、正文未改写（b6f0828 1280×800）

<img src="artifacts/09-只读剪藏选区工具栏-b6f0828-1280.png" alt="09-只读剪藏阅读版选区工具栏四项完整正文未改写b6f0828-1280800" width="640">

[原图](artifacts/09-只读剪藏选区工具栏-b6f0828-1280.png) · 通过 · 判据 只读剪藏「选区批注自测只读剪藏」阅读版：setSelectedRange {20,11} + 合成 mouseUp 弹工具栏，引文=只读剪藏里可拖选的文字，四项「高亮｜批注｜问 AI｜复制」完整、工具栏 292×40 pt；「只读剪藏选区弹工具栏=通过」「只读剪藏正文未被改写=通过」；900×600 同一自测同过（见 16）。仅覆盖阅读版，不覆盖剪藏异步重入（另一任务并行处理，见未覆盖）

AppKit 合成事件：上为 b6f0828 1280×800 主窗内容区裁剪 artifacts/raw/b6-clip-1280.png（来自 capture-annotation-09-clip-toolbar-0.png，x=560,y=340,w=1740,h=420；完整原图左栏「剪藏 › 1 篇」可见），下为工具栏独立窗口 capture-annotation-09-clip-toolbar-1.png（584×80 px @2x）。

### 10 只读剪藏阅读版：基线与新版逐像素一致、无回归（a16d291 证据，b6f0828 未改阅读版绘制）

<img src="artifacts/10-只读剪藏阅读版-基线2c357d5-vs-a16d291.png" alt="10-只读剪藏阅读版基线与新版逐像素一致无回归a16d291-证据b6f0828-未改阅读版绘制" width="720">

[原图](artifacts/10-只读剪藏阅读版-基线2c357d5-vs-a16d291.png) · 通过 · 判据 clips-reading-demo「三档阅读演示」阅读版：标题、三档控件、正文、列表、引用、表格与基线完全一致；全窗 1280×800 与 900×600 各自 diff=0 px，裁剪区域亦一致。b6f0828 未改剪藏阅读版渲染（仅改搜索命中行与取证自测），沿用既有 raw 原图重新生成对照

静态截图（独立沙箱，默认主题）；2x 正文裁剪 x=560,80,2000,820（raw 沿用 artifacts/raw/10-a-pc-B-clip.png、10-b-pc-N-clip.png）。diff --tolerance 4：0 px (0.000%)。只读剪藏选区工具栏的新版像素见 09/16。

### 11 按来源导出 Markdown：模块底部入口与模块列表（a16d291 证据，b6f0828 未改）

<img src="artifacts/11-导出入口与模块列表-基线2c357d5-vs-a16d291.png" alt="11-按来源导出-Markdown模块底部入口与模块列表a16d291-证据b6f0828-未改" width="416">

[原图](artifacts/11-导出入口与模块列表-基线2c357d5-vs-a16d291.png) · 通过 · 判据 批注模块「全部 5 篇」列表、选中态与副信息两版一致（逐像素差 3504 px 全部在左下导出入口区域）；新版底部固定「导出批注 Markdown…」按钮，图标+文案完整不折行、不挤列表。导出按来源分组、含纯高亮标记/长引文/多行正文/已删除来源，取消不写、拒绝覆盖由 Issue121OrganizeExportTests 覆盖。b6f0828 仅改搜索命中行，模块列表未变

静态截图（module-annotation 夹具，1280×800）；左侧栏 2x 裁图 x=0,80,508,1520（raw 沿用 artifacts/raw/09-g1-pc-B-module.png、09-g2-pc-N-module.png）。diff --tolerance 4：3504 px (0.454%)，3 区块均在 x=0 y=1440 起的左下导出入口。系统 NSSavePanel 与点击后提示未拍（见未覆盖）。

### 12 右栏批注页：重叠两条 + 纯高亮一条、900×600 可滚动视口（a16d291 证据）

<img src="artifacts/12-重叠批注右栏列表与900滚动-a16d291.png" alt="12-右栏批注页重叠两条--纯高亮一条900600-可滚动视口a16d291-证据" width="613">

[原图](artifacts/12-重叠批注右栏列表与900滚动-a16d291.png) · 通过 · 判据 自测真实保存的两条批注锚定同一引文（重叠）+ 一条纯高亮：1280×800 右栏批注页三条完整（含纯高亮占位「写批注…（留空即纯高亮）」，动作「独立打开/回到原文/转为笔记/删除」）；900×600 右栏浮层同宽 328 pt、可滚动，仅前两条完整可见。HEAD 代码核对同文案/按钮（RefinedReferencePanel.swift）。像素证据版本为 a16d291：b6f0828 重构右栏草稿落盘与重新关联候选并重排该行，文案未变但本线未重拍

a16d291 旧证据 raw 原图（artifacts/raw/07-g1-pc-N-flow-panel-full.png 620×1320、07-g2-N-flow-panel-900-1.png 656×852），状态由 a16d291 自测重开生成、独立浮层窗口捕获。b6f0828 新拍的重叠证据见 08（查看浮层）与 05（主窗重开标记）。

### 13 重新关联：右栏失锚提示、重新关联按钮与待重新定位胶囊（a16d291 证据）

<img src="artifacts/13-重新关联右栏待重定位-a16d291.png" alt="13-重新关联右栏失锚提示重新关联按钮与待重新定位胶囊a16d291-证据" width="386">

[原图](artifacts/13-重新关联右栏待重定位-a16d291.png) · 通过 · 判据 打开失锚原文（annotation-demo 夹具预置后被改写引文）：右栏批注页该行显示橙色提示「引文失锚：在原文选中新文字后可重新关联」+ 主题色「重新关联」按钮 + 待重新定位胶囊；引文「会被改掉的引文」与正文保留、不静默改锚；独立批注页待重定位来源条显示「会被改写的原文笔记 · 待重新定位」+ 回到原文。HEAD 代码核对该行文案/按钮/样式未变（RefinedReferencePanel.relocationRow）；点击后的成功/拒绝/歧义由 Issue121AnchorFixTests 与 Issue121StorageTests.testR05Relocate* 覆盖。像素为 a16d291 旧证据，b6f0828 未重拍右栏

沿用旧报告 2x 细节图（归档在 archive-a16d291/artifacts/08-重新关联-右栏待重定位-2x.png），经 shot-compare grid 重新封装以保留原有覆盖并标清版本。

### 14 900×600 最小窗主窗口：布局不重排（基线 2c357d5 vs a16d291，b6f0828 未改）

<img src="artifacts/14-900x600主窗-基线2c357d5-vs-a16d291.png" alt="14-900600-最小窗主窗口布局不重排基线-2c357d5-vs-a16d291b6f0828-未改" width="720">

[原图](artifacts/14-900x600主窗-基线2c357d5-vs-a16d291.png) · 通过 · 判据 900×600 主窗侧栏收起、标题与正文列不重排、三处高亮仍在；与基线逐像素差 144 px（@x=320,y=800）= 纯高亮左缘线（同 02）。b6f0828 的 900×600 新状态见 06、15、16

静态截图（annotation-demo + SILVICS_REFINED_PANEL=annotations，独立沙箱；raw 沿用 artifacts/raw/11-a-B-annotation-demo-900-0.png、11-b-N-annotation-demo-900-0.png）。diff --tolerance 4：144 px (0.007%) 区块 x=320 y=800 w=32 h=64。右栏浮层对照见 12（a16d291 旧证据）。

### 15 900×600 窄窗：输入框三态与重叠查看浮层（b6f0828）

<img src="artifacts/15-900x600浮层-空态-填入两行-展开-重叠查看-b6f0828.png" alt="15-900600-窄窗输入框三态与重叠查看浮层b6f0828" width="720">

[原图](artifacts/15-900x600浮层-空态-填入两行-展开-重叠查看-b6f0828.png) · 通过 · 判据 同一自测在 900×600 跑第二遍，日志 47 项检查全过、数值与 1280×800 一致：空态 340×154 保存禁用、两行保存可用、展开 340×300 底栏变「收起」、点左缘标记查看浮层 2 条（680×444 px @2x）；窄窗左栏按规则隐藏，正文列不重排

b6f0828 900×600 独立浮层窗口四张（capture-annotation-02-composer-empty-1 / -03-composer-filled-1 / -04-composer-expanded-1 / -08-viewer-1）。日志 annotation-flow-demo-900x600.annotation.log 53 行、「判定=通过 全部检查通过」。AppKit 合成事件/直接 API。

### 16 900×600 窄窗：只读剪藏选区与工具栏（b6f0828）

<img src="artifacts/16-900x600只读剪藏选区与工具栏-b6f0828.png" alt="16-900600-窄窗只读剪藏选区与工具栏b6f0828" width="720">

[原图](artifacts/16-900x600只读剪藏选区与工具栏-b6f0828.png) · 通过 · 判据 900×600 下只读剪藏「选区批注自测只读剪藏」阅读版（左栏隐藏）选中「只读剪藏里可拖选的文字」弹同一工具栏，四项完整（584×80 px @2x = 292×40 pt）；日志「只读剪藏选区弹工具栏=通过 选区={20,11}」「只读剪藏正文未被改写=通过」

b6f0828 900×600：左 主窗内容裁剪 artifacts/raw/b6-clip-900.png（来自 capture-annotation-09-clip-toolbar-0.png，x=260,y=100,w=1360,h=760），右 工具栏独立窗口 capture-annotation-09-clip-toolbar-1.png。只覆盖阅读版选区工具栏。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-正文高亮与右栏-基线2c357d5-vs-新版a16d291-1280.png` | 静态截图（DEBUG 夹具，独立沙箱，默认主题苔绿浅色）：左 基线 2c357d5、右 新版 a16d291（b6f0828 未改此界面；raw 原图沿用既有验收目录 artifacts/raw/01-a-*、01-b-*）。shot-compare diff --tolerance 4：144 px (0.003%)。 | — |
| `artifacts/02-纯高亮只画底色-有文字批注加左缘-细节2x.png` | 2x 原像素细节（从 2560×1600 捕获裁 540,430,1400,500，左右并排；raw 沿用 artifacts/raw/02-a-pc-*、02-b-pc-*）。新版实现 EditorView.drawAnnotationHighlights：仅 !isPureHighlight 画左缘条；diff --tolerance 4：144 px (0.021%) 区块 x=128 y=384 32×32。 | — |
| `artifacts/03-拖选工具栏-b6f0828-1280.png` | AppKit 合成事件（直接调 mouseUp 与 NSApp.sendAction 右键菜单 action），非系统级输入。左：b6f0828 主窗裁剪 artifacts/raw/b6-sel-1280.png（来自 capture-annotation-01-toolbar-0.png，裁剪 x=560,y=375,w=1740,h=420）；右：capture-annotation-01-toolbar-1.png（584×80 px @2x）。自测日志 53 行、47 项检查全过、判定=通过 全部检查通过。 | — |
| `artifacts/04-输入框-空态-填入两行-展开-b6f0828-1280.png` | 三张均为 b6f0828 独立浮层面板窗口（同一受保护自测通道 captureAll：主窗 -0、面板 -1）；面板 680×308、680×308、680×600 px @2x。操作来自直接 API（insertText、toggleExpanded）与合成 keyDown（Esc/Enter/⌘↩），非系统级键鼠/中文输入法。取消按钮像素可见；保存失败/冲突提示未拍（见未覆盖）。 | — |
| `artifacts/05-保存与重开-3条标记-b6f0828-1280.png` | b6f0828 主窗内容区裁剪（artifacts/raw/b6-saved-1280.png、b6-reopened-1280.png，x=560,y=100,w=1700,h=1500 @2x，来自 capture-annotation-05-saved.png 与 capture-annotation-07-reopened.png）。切换后的另一篇见原图 capture-annotation-06-switched.png。AppKit 合成事件/直接 API。 | — |
| `artifacts/06-搜索命中与选择-宽窄两尺寸-b6f0828.png` | b6f0828 两张完整主窗：上 1280×800（capture-annotation-10-search.png，2560×1600 @2x）、下 900×600（1800×1200 @2x）。查询词由直接 API 设置，选择走 RefinedSelection.step + app.select（与侧栏行点击、上下键同一入口），非系统级键盘事件。原「主区选中未跟随」偏差已按决定关闭，见偏差清单。 | — |
| `artifacts/07-搜索命中来源去重-三版对比-2x.png` | 侧栏 2x 裁剪 x=0,120,508,980。左 基线 2c357d5 与中 a16d291 沿用旧证据 raw（artifacts/raw/05-g1-pc-B-search.png、05-g2-pc-N-search.png）；右 b6f0828 由 annotation-search-1280x800/capture.png（2560×1600）裁出 artifacts/raw/b6-search-sidebar.png。原「重复来源」偏差已按决定关闭，见偏差清单。 | — |
| `artifacts/08-重叠批注查看浮层-宽窄两尺寸-b6f0828.png` | b6f0828 独立查看浮层窗口：左 1280×800、右 900×600（各 capture-annotation-08-viewer-1.png）。AppKit 合成 mouseDown/mouseUp，直接调 EditorTextView，非系统级点击。主窗右栏列表见 12。 | — |
| `artifacts/09-只读剪藏选区工具栏-b6f0828-1280.png` | AppKit 合成事件：上为 b6f0828 1280×800 主窗内容区裁剪 artifacts/raw/b6-clip-1280.png（来自 capture-annotation-09-clip-toolbar-0.png，x=560,y=340,w=1740,h=420；完整原图左栏「剪藏 › 1 篇」可见），下为工具栏独立窗口 capture-annotation-09-clip-toolbar-1.png（584×80 px @2x）。 | — |
| `artifacts/10-只读剪藏阅读版-基线2c357d5-vs-a16d291.png` | 静态截图（独立沙箱，默认主题）；2x 正文裁剪 x=560,80,2000,820（raw 沿用 artifacts/raw/10-a-pc-B-clip.png、10-b-pc-N-clip.png）。diff --tolerance 4：0 px (0.000%)。只读剪藏选区工具栏的新版像素见 09/16。 | — |
| `artifacts/11-导出入口与模块列表-基线2c357d5-vs-a16d291.png` | 静态截图（module-annotation 夹具，1280×800）；左侧栏 2x 裁图 x=0,80,508,1520（raw 沿用 artifacts/raw/09-g1-pc-B-module.png、09-g2-pc-N-module.png）。diff --tolerance 4：3504 px (0.454%)，3 区块均在 x=0 y=1440 起的左下导出入口。系统 NSSavePanel 与点击后提示未拍（见未覆盖）。 | — |
| `artifacts/12-重叠批注右栏列表与900滚动-a16d291.png` | a16d291 旧证据 raw 原图（artifacts/raw/07-g1-pc-N-flow-panel-full.png 620×1320、07-g2-N-flow-panel-900-1.png 656×852），状态由 a16d291 自测重开生成、独立浮层窗口捕获。b6f0828 新拍的重叠证据见 08（查看浮层）与 05（主窗重开标记）。 | — |
| `artifacts/13-重新关联右栏待重定位-a16d291.png` | 沿用旧报告 2x 细节图（归档在 archive-a16d291/artifacts/08-重新关联-右栏待重定位-2x.png），经 shot-compare grid 重新封装以保留原有覆盖并标清版本。 | — |
| `artifacts/14-900x600主窗-基线2c357d5-vs-a16d291.png` | 静态截图（annotation-demo + SILVICS_REFINED_PANEL=annotations，独立沙箱；raw 沿用 artifacts/raw/11-a-B-annotation-demo-900-0.png、11-b-N-annotation-demo-900-0.png）。diff --tolerance 4：144 px (0.007%) 区块 x=320 y=800 w=32 h=64。右栏浮层对照见 12（a16d291 旧证据）。 | — |
| `artifacts/15-900x600浮层-空态-填入两行-展开-重叠查看-b6f0828.png` | b6f0828 900×600 独立浮层窗口四张（capture-annotation-02-composer-empty-1 / -03-composer-filled-1 / -04-composer-expanded-1 / -08-viewer-1）。日志 annotation-flow-demo-900x600.annotation.log 53 行、「判定=通过 全部检查通过」。AppKit 合成事件/直接 API。 | — |
| `artifacts/16-900x600只读剪藏选区与工具栏-b6f0828.png` | b6f0828 900×600：左 主窗内容裁剪 artifacts/raw/b6-clip-900.png（来自 capture-annotation-09-clip-toolbar-0.png，x=260,y=100,w=1360,h=760），右 工具栏独立窗口 capture-annotation-09-clip-toolbar-1.png。只覆盖阅读版选区工具栏。 | — |

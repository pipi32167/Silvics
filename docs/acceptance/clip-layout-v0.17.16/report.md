# silvics · feat/issue-119-clip-layout 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | c037878bb971c2717cd40b28da9429dcf47280eb |
| 验收时间 | 2026-12-25 16:43 CST |
| 环境 | macOS 27.2.1 / Xcode 27.2 / Swift 6.4 / Debug 2x（2560×1600 px = 1280×800 pt 窗口；设置窗 1360×1200 px = 680×600 pt） |
| 数据 | DEBUG 夹具：SILVICS_SHOW=clips-reading-demo（2 篇剪藏：有离线快照/无快照）；rich-vault 自造夹具（长标题/嵌套列表/代码块/表格/内联 data URI 图快照）；每场景独立 /tmp 沙箱（SILVICS_DB、SILVICS_VAULT、SILVICS_NO_SYNC=1），改名重签副本 bundle id com.silvics.app.qa119 + 独立偏好域；默认主题苔绿浅色（深色仅边界补充） |
| 缓存版本 | 不适用（macOS 原生应用） |
| 验收人 | ios-worker |

## 结论

通过 13 项，不通过 0 项，待确认 1 项，未覆盖 10 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 三档阅读 1280×800（同篇：阅读版 / 原版 / Markdown） | 同一篇剪藏切换三档：阅读版渲染 Markdown 标题/列表/引用/表格；原版用离线快照按原站样式渲染（1 pt 边框卡片）；Markdown 露源文（##、- 、反引号、围栏）并在正文列左缘上方显示「只读，可选中复制」；选中档为底色+2 pt 下划线+稍重字重 | 通过 | `artifacts/01-three-modes-1280.png` |
| 02 | 三档阅读窄窗 900×560 | 窄窗下三档控件换到来源行第二行、与「原文」「编辑正文」不挤位；原版档快照不溢出且「编辑正文」置灰（原版只读）；Markdown 提示行与源文列左缘对齐、不遮挡正文 | 通过 | `artifacts/02-three-modes-900x560.png` |
| 03 | 原版档：有快照渲染 vs 无快照可操作提示卡 | 有快照渲染离线原站（h1/h2/引用/列表）；无快照不白屏，显示「还没有原版快照」+原因句+「先补抓原版」「切到阅读版」两个入口+「正文没有丢…」说明 | 通过 | `artifacts/03-original-nosnapshot-pair.png` |
| 04 | 原版档深色边界（补充） | 深色外观下原站白底快照与深色纸面之间有清晰边界、正文未被反色破坏；主验收仍以默认苔绿浅色为准 | 通过 | `artifacts/04-original-dark-boundary.png` |
| 05 | 丰富夹具三档：长标题 / 嵌套列表 / 代码块 / 表格 / 内联图快照 | 长标题两行不裁切；阅读版渲染三级嵌套列表、Swift 代码块（语法着色）、表格；原版显示快照内联 data URI 图（figure+图注）与 pre/table 原站样式；Markdown 档露出围栏反引号、嵌套「- 」与表格 pipe，提示行仍对齐正文左缘 | 通过 | `artifacts/05-rich-fixture-three-modes.png` |
| 06 | 设置页：默认阅读模式 / 原版快照三开关 / 同步原版快照默认关 | 剪藏设置「阅读」组含默认阅读模式=阅读版与说明；「原版快照」组含保存原版快照(开)/下载文章图片(开)/保留网页字体(关，默认回退系统字体)+footer；同步页「剪藏」组含同步剪藏(开)、同步原版快照(默认关)与「默认关：快照大，不一定想上传」说明+footer | 通过 | `artifacts/06-settings-clips-and-sync.png` |
| 07 | 同步页「同步原版快照」两态：默认关 / 受同步剪藏总开关约束 | 同步剪藏开时同步原版快照默关闭，说明「默认关：快照大，不一定想上传」，计数「已纳入同步」；同步剪藏关时同步原版快照变灰禁用，说明「先把「同步剪藏」打开才能同步原版快照：关掉同步剪藏时它跟着一起排除」，计数「未纳入同步」 | 通过 | `artifacts/07-sync-snapshot-state-pair.png` |
| 08 | Markdown 档编辑会话：编辑中 → 完成编辑落库 | 进入编辑后提示行变「编辑中」、右上按钮变「完成编辑」，真实 insertText 追加可见；结束时日志 before/after/db 一致且 saved=true，界面回到「只读，可选中复制」/「编辑正文」 | 通过 | `artifacts/08-edit-session-pair.png` |
| 09 | 编辑前后差异热图（留档） | 同窗口同滚动位置前后两帧；tolerance 0 下全页出现重影，说明编辑态切换引起纵向位移/字体抗锯齿变化（非像素可判），编辑是否生效以 08 的界面与 selftest 日志+单测为准 | 待确认 | `artifacts/09-edit-before-after-diff.png` |
| 10 | 旧窗口（四栏骨架）三档阅读 | 旧窗口来源条（ClipReaderMetaBar）宽版一行：来源/日期 + 三档控件 + 原文/编辑正文；三档内容与精修稿一致（阅读渲染 / 离线快照 / 源文+提示行），右栏资料面板不受影响 | 通过 | `artifacts/10-old-window-three-modes.png` |
| 11 | 旧窗口来源条窄版（320 pt）折两行 | 宽版一行放下来源/日期+三档+原文/编辑正文；900×560 窗口、导航收成图标栏、列表 360 pt 时编辑栏约 320 pt，来源条折两行（第一行来源与日期，第二行三档+原文+编辑正文），文字不裁切不重叠 | 通过 | `artifacts/11-old-320-two-rows-pair.png` |
| 12 | 旧窗口左大纲打开时 Markdown 提示行几何 | 大纲在左时编辑器整体右移，提示行「只读，可选中复制」左缘跟随正文列（大纲栏宽+分隔线+正文内缩），不再贴窗口左缘；提示行宽度与正文一致不挤成 0 宽 | 通过 | `artifacts/12-old-left-outline-markdown.png` |
| 13 | 320 pt 来源条两行细节（2x 放大） | 放大后第二行「阅读版(选中下划线)|原版|Markdown」与「原文」「编辑正文」完整可见、未越出编辑栏右缘；第一行来源与日期单行显示 | 通过 | `artifacts/13-old-320-metabar-zoom.png` |
| 14 | 旧窗口窄窗 900×560 阅读版 / Markdown | 旧窗口 900×560：阅读版与 Markdown 都能正常显示正文与提示行，来源条一行或两行自适应、不裁切；切档不丢正文 | 通过 | `artifacts/14-old-narrow-modes.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 组字中切档（IME）极端时序 | 切档后属性补排立即生效 | 取消组字后主队列回调前立刻再次组字时，属性补排可能延后到下次重排；无正文丢失（主路径单测通过） | 待确认 | `artifacts/p2-notes.txt` |
| 旧窗口 320 pt 编辑栏 + 面板字号 18 pt | 第二行档位+动作完整不裁切 | 默认面板字号 13.5 pt 已验证两行完整（见 11/13）；面板字号 18 pt 时第二行仍可能超出或裁切 | 待确认 | `artifacts/p2-notes.txt` |
| 旧窗口 900×560 工具条窗口标题 | 标题完整显示 | 窄编辑栏下顶栏标题被省略为「…」（原生截断，非剪藏来源条内容） | 设计稿未覆盖 | `artifacts/13-old-320-metabar-zoom.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 键盘 / AX 交互走查（Tab 到三档、Return 切换、旁白朗读选中值） | 本机进程无可辅助功能权限：自写 AXUIElement 工具 AXUIElementCopyAttributeValue 返回 -25211，osascript System Events 报 -1728 assistive access；三档控件的 accessibilityIdentifier/accessibilityLabel/accessibilityValue/.isSelected 由 Issue119ReadingModeTests.testModeControlCopyAndIdentifiers 与 testOriginalIdentifiersAndCopyAreStable 单测+代码核对，未做 AX 树/真按键取证 |
| 旧版 0.17.14（issue #119 之前）同夹具改前截图 | 不启动用户运行中的真实 /Applications/Silvics.app，且未保留可运行旧版 Debug 产物；上轮 49bdb33 的 raw 图因旧偏好域残留 width=off 不具可比性，未造旧图。改前行为见复核记录，改后修复 5 项由 c037878 提交与 Issue119ReadingModeTests 25→37 条对照 |
| 原版档加载中占位 / 读盘失败提示卡 / 补抓中原版一行状态 / 补抓失败保留旧快照 / 补抓成功重读 | 无真实外网且不连网；这些态由单测覆盖：Issue119ReadingModeTests.testOriginalStatusLineOnlyWhenSomethingHappened、testLoaderReportsFailureWithReasonForBrokenSnapshot、testLoaderReportsFailureWhenReadThrows、testLoaderRereadsAfterRefreshCompletes、testStaleLoadDoesNotOverwriteNewerNote，及 ClipWiringTests 刷新链路；UI 仅拍了无快照提示卡 |
| 编辑中直接切原版（保存正文并禁用编辑）与切篇回默认模式不串 | 单测覆盖：testEnteringOriginalEndsEditingSessionAndSaves、testEnteringOriginalWithoutChangesDoesNotWrite、testEnterReadingModeOnlyAffectsCurrentClipAndNeverWritesSettings、ClipWiringTests.testReadingModeInitialisesFromSettingsWhenOpeningAClip / testReadingModeResetsForNonClipAndSurvivesExternalReload；本轮 UI 只拍 Markdown 编辑中→完成编辑 |
| ⌘/ 在剪藏三档间切换与中文组字中切档的真实按键 | 单测覆盖：testCommandSlashRoutesToClipModeSwitchInsteadOfLocalToggle、testCommandSlashMapsBetweenReaderAndMarkdown、testCommandSlashKeepsLocalToggleForPlainNotes、testCommandSlashIgnoredWhenSourceControlledWithoutRequest、testReaderSwitchedDuringCompositionAppliesAfterCancel、testSourceModeSwitchedDuringCompositionAppliesAfterCancel；无按键注入走查 |
| 切回阅读版时插入点在折叠前缀内的选区吸附（# / - / 引用 / 待办） | 单测覆盖：testSwitchingBackToReaderSnapsCaretOutOfHeadingPrefix / testSwitchingBackToReaderSnapsCaretOutOfListPrefix / testSwitchingBackToReaderSnapsSelectionInsidePrefix；无真实键鼠交互截图 |
| 新剪藏抓取编排、保存/不保存快照、下载图片/保留网页字体开关的实际抓取效果与旧剪藏「补抓原版」 | 本机禁止真实外抓（仅回环），未在 UI 走完整抓取；由 ClipWiringTests 33 项与 ClipSnapshotCaptureTests/ClipSnapshotHTMLTests 覆盖；设置页只验默认值、两态禁用与文案 |
| 其它主题（靛蓝/藕荷/墨褐/石墨）与深色下的普通阅读/设置页 | 按 AGENTS 验收只出默认主题（苔绿浅色），深色仅拍原版档边界；三档控件对比度由 testModeControlPaletteMeetsContrastForEveryThemeAndAppearance 覆盖全部主题×深浅 |
| 编辑中切换档位后的撤销栈、选区保留与中文组字输入的真实输入法流程 | 单测覆盖：testSourceModeKeepsUndoStack、testReaderAndMarkdownKeepEditingSession、testSourceModeRevealsMarkersWithoutTouchingBody、testSourceModeIsSelectableAndReadsRawMarkdown；未跑真实输入法走查 |
| 原版快照相对资源缺失时降级（非内联相对路径图只显示 alt） | 真实快照由 ClipSnapshotCapture 内联后自包含；第一版手写夹具用相对图时只显示 alt（离线不取文件），最终夹具改为内联 data URI 以代表真实快照。相对资源降级由 ClipSnapshotHTMLTests.testDegradesWhenResourceMissingOrTooLarge 与 ClipSnapshotView 隔离规则覆盖，未单独截图 |

## 复现命令

```bash
# 全量测试（最终 HEAD c037878）：结果 Executed 2057 tests, with 0 failures (0 unexpected) in 348.751 (349.958) seconds / TEST EXECUTE SUCCEEDED
xcodebuild -project /Volumes/WD_BLACK_2T/work/dev/Silvics-issue-119/Silvics.xcodeproj -scheme Silvics -configuration Debug -destination platform=macOS -derivedDataPath /Volumes/WD_BLACK_2T/tmp/silvics-119-qa/derived -resultBundlePath /Volumes/WD_BLACK_2T/tmp/silvics-119-qa/results-final.xcresult CODE_SIGNING_ALLOWED=NO OBJROOT=/Volumes/WD_BLACK_2T/tmp/silvics-119-qa/derived/obj SYMROOT=/Volumes/WD_BLACK_2T/tmp/silvics-119-qa/derived/sym -quiet -jobs 2 test
# 逐条日志：同参数 test-without-building 去掉 -quiet，exit 0；逐条结果 logs/final-test-cases.txt（2057 Passed）
# 截图：同 derived/sym/Debug/Silvics.app 复制为改名重签副本 com.silvics.app.qa119，每次独立 /tmp 沙箱
cp -R derived/sym/Debug/Silvics.app qa/SilvicsQA119.app && mv …/Silvics …/SilvicsQA119 && PlistBuddy Set CFBundleIdentifier com.silvics.app.qa119 && codesign --force --deep --sign - --identifier com.silvics.app.qa119 qa/SilvicsQA119.app
SILVICS_DB=/tmp/silvics-119-qa-sandbox/<tag>/silvics.sqlite SILVICS_VAULT=/tmp/silvics-119-qa-sandbox/<tag>/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=clips-reading-demo SILVICS_CLIP_MODE=reader|original|markdown SILVICS_WINDOW_SIZE=1280x800|900x560 SILVICS_CAPTURE_FRAME=1 SILVICS_CAPTURE=…/raw2/<tag>.png qa/SilvicsQA119.app/Contents/MacOS/SilvicsQA119  # 拍完按本次 PID kill
# 旧窗口/左大纲：隔离 QA 偏好域 defaults write com.silvics.app.qa119 silvics.editor.refinedNoteWindow -bool NO / silvics.editor.outlineVisible -bool YES / silvics.appearance.settings -data <{"outlineSide":"left"} hex>；用完 defaults delete com.silvics.app.qa119 并 rm ~/Library/Preferences/com.silvics.app.qa119.plist
# 报告生成：~/.local/bin/shot-compare init/grid/pair/diff/crop --report … deviation/uncovered/repro … finish --dir /Volumes/WD_BLACK_2T/tmp/reports/silvics-119-clip-layout
# 测试结果包：/Volumes/WD_BLACK_2T/tmp/silvics-119-qa/results-final.xcresult（xcresulttool summary：totalTestCount 2057, passedTests 2057, failedTests 0, skippedTests 0, Passed）；逐条包 results-final-verbatim.xcresult；日志 logs/final-summary.json、logs/final-test-cases.txt、logs/final-verbatim-summary.txt
# 截图原始单图：/Volumes/WD_BLACK_2T/tmp/reports/silvics-119-clip-layout-src/（27 张 2x 原图）；报告拼接图与 artifacts/raw 在 /Volumes/WD_BLACK_2T/tmp/reports/silvics-119-clip-layout
```

## 证据图

### 01 三档阅读 1280×800（同篇：阅读版 / 原版 / Markdown）

<img src="artifacts/01-three-modes-1280.png" alt="01-三档阅读-1280800同篇阅读版-原版-Markdown" width="720">

[原图](artifacts/01-three-modes-1280.png) · 通过 · 判据 同一篇剪藏切换三档：阅读版渲染 Markdown 标题/列表/引用/表格；原版用离线快照按原站样式渲染（1 pt 边框卡片）；Markdown 露源文（##、- 、反引号、围栏）并在正文列左缘上方显示「只读，可选中复制」；选中档为底色+2 pt 下划线+稍重字重

默认苔绿浅色、1280×800 pt 窗口（2560×1600 px @2x）；标题块来源行内「阅读版|原版|Markdown」与「原文 ↗ / 编辑正文」同一行。夹具 SILVICS_SHOW=clips-reading-demo 带快照那篇，SILVICS_CLIP_MODE=reader|original|markdown。

### 02 三档阅读窄窗 900×560

<img src="artifacts/02-three-modes-900x560.png" alt="02-三档阅读窄窗-900560" width="720">

[原图](artifacts/02-three-modes-900x560.png) · 通过 · 判据 窄窗下三档控件换到来源行第二行、与「原文」「编辑正文」不挤位；原版档快照不溢出且「编辑正文」置灰（原版只读）；Markdown 提示行与源文列左缘对齐、不遮挡正文

同一篇剪藏、同一夹具；窗口内容尺寸 900×560 pt（1800×1200 px @2x）。

### 03 原版档：有快照渲染 vs 无快照可操作提示卡

<img src="artifacts/03-original-nosnapshot-pair.png" alt="03-原版档有快照渲染-vs-无快照可操作提示卡" width="720">

[原图](artifacts/03-original-nosnapshot-pair.png) · 通过 · 判据 有快照渲染离线原站（h1/h2/引用/列表）；无快照不白屏，显示「还没有原版快照」+原因句+「先补抓原版」「切到阅读版」两个入口+「正文没有丢…」说明

左：clips-reading-demo 带快照篇；右：SILVICS_SELECT_CLIP=没有原版快照 选第二篇，SILVICS_CLIP_MODE=original。同尺寸 1280×800。

### 04 原版档深色边界（补充）

<img src="artifacts/04-original-dark-boundary.png" alt="04-原版档深色边界补充" width="720">

[原图](artifacts/04-original-dark-boundary.png) · 通过 · 判据 深色外观下原站白底快照与深色纸面之间有清晰边界、正文未被反色破坏；主验收仍以默认苔绿浅色为准

左为默认苔绿浅色；右为 SILVICS_DARK=1 同篇同档。深色仅作边界补充，不替代默认主题结论。

### 05 丰富夹具三档：长标题 / 嵌套列表 / 代码块 / 表格 / 内联图快照

<img src="artifacts/05-rich-fixture-three-modes.png" alt="05-丰富夹具三档长标题-嵌套列表-代码块-表格-内联图快照" width="720">

[原图](artifacts/05-rich-fixture-three-modes.png) · 通过 · 判据 长标题两行不裁切；阅读版渲染三级嵌套列表、Swift 代码块（语法着色）、表格；原版显示快照内联 data URI 图（figure+图注）与 pre/table 原站样式；Markdown 档露出围栏反引号、嵌套「- 」与表格 pipe，提示行仍对齐正文左缘

夹具 rich-vault（由 clips-reading-demo 剪藏改写：标题加长为 2 行，正文含嵌套列表/代码围栏/表格/图片，快照 HTML 内联 PNG data URI）；SILVICS_SELECT_CLIP=网页正文怎样。

### 06 设置页：默认阅读模式 / 原版快照三开关 / 同步原版快照默认关

<img src="artifacts/06-settings-clips-and-sync.png" alt="06-设置页默认阅读模式-原版快照三开关-同步原版快照默认关" width="720">

[原图](artifacts/06-settings-clips-and-sync.png) · 通过 · 判据 剪藏设置「阅读」组含默认阅读模式=阅读版与说明；「原版快照」组含保存原版快照(开)/下载文章图片(开)/保留网页字体(关，默认回退系统字体)+footer；同步页「剪藏」组含同步剪藏(开)、同步原版快照(默认关)与「默认关：快照大，不一定想上传」说明+footer

左：SILVICS_SHOW=settings-clips，SETTINGS_SCROLL=0.80；右：SILVICS_SHOW=sync，SETTINGS_SCROLL=0.72。设置窗 680×600 pt @2x（1360×1200 px）。

### 07 同步页「同步原版快照」两态：默认关 / 受同步剪藏总开关约束

<img src="artifacts/07-sync-snapshot-state-pair.png" alt="07-同步页同步原版快照两态默认关-受同步剪藏总开关约束" width="720">

[原图](artifacts/07-sync-snapshot-state-pair.png) · 通过 · 判据 同步剪藏开时同步原版快照默关闭，说明「默认关：快照大，不一定想上传」，计数「已纳入同步」；同步剪藏关时同步原版快照变灰禁用，说明「先把「同步剪藏」打开才能同步原版快照：关掉同步剪藏时它跟着一起排除」，计数「未纳入同步」

左为 QA 偏好域默认（syncClips=true，syncClipSnapshots 缺省=false）；右为隔离 QA 偏好域预置 syncClips=false 后重拍同位置。两图同尺寸 1360×1200。

### 08 Markdown 档编辑会话：编辑中 → 完成编辑落库

<img src="artifacts/08-edit-session-pair.png" alt="08-Markdown-档编辑会话编辑中--完成编辑落库" width="720">

[原图](artifacts/08-edit-session-pair.png) · 通过 · 判据 进入编辑后提示行变「编辑中」、右上按钮变「完成编辑」，真实 insertText 追加可见；结束时日志 before/after/db 一致且 saved=true，界面回到「只读，可选中复制」/「编辑正文」

SILVICS_SELFTEST=clip-edit（真实链路 beginClipBodyEdit → EditorTextView.insertText → endClipBodyEdit → 读库复核）；日志 [clip-edit] 编辑中 可编辑=true，before/after/db 尾一致 saved=true。

### 09 编辑前后差异热图（留档）

<img src="artifacts/09-edit-before-after-diff.png" alt="09-编辑前后差异热图留档" width="720">

[原图](artifacts/09-edit-before-after-diff.png) · 待确认 · 差异 156706 px (3.826%) 区块 12 · 判据 同窗口同滚动位置前后两帧；tolerance 0 下全页出现重影，说明编辑态切换引起纵向位移/字体抗锯齿变化（非像素可判），编辑是否生效以 08 的界面与 selftest 日志+单测为准

差异热图

### 10 旧窗口（四栏骨架）三档阅读

<img src="artifacts/10-old-window-three-modes.png" alt="10-旧窗口四栏骨架三档阅读" width="720">

[原图](artifacts/10-old-window-three-modes.png) · 通过 · 判据 旧窗口来源条（ClipReaderMetaBar）宽版一行：来源/日期 + 三档控件 + 原文/编辑正文；三档内容与精修稿一致（阅读渲染 / 离线快照 / 源文+提示行），右栏资料面板不受影响

在 QA 偏好域写 silvics.editor.refinedNoteWindow=false 切旧窗口（隔离域，不影响真实偏好）；1280×800，SILVICS_SHOW=clips-reading-demo，SILVICS_NAV_COLLAPSED=1 仅用于 12/13 章节，本组未传。

### 11 旧窗口来源条窄版（320 pt）折两行

<img src="artifacts/11-old-320-two-rows-pair.png" alt="11-旧窗口来源条窄版320-pt折两行" width="720">

[原图](artifacts/11-old-320-two-rows-pair.png) · 通过 · 判据 宽版一行放下来源/日期+三档+原文/编辑正文；900×560 窗口、导航收成图标栏、列表 360 pt 时编辑栏约 320 pt，来源条折两行（第一行来源与日期，第二行三档+原文+编辑正文），文字不裁切不重叠

右图窗口 900×560 pt（1800×1200 px @2x），SILVICS_NAV_COLLAPSED=1、SILVICS_LIST_PANE=1、SILVICS_LIST_WIDTH=360；旧窗口最小 320 pt 编辑栏即此形态。

### 12 旧窗口左大纲打开时 Markdown 提示行几何

<img src="artifacts/12-old-left-outline-markdown.png" alt="12-旧窗口左大纲打开时-Markdown-提示行几何" width="720">

[原图](artifacts/12-old-left-outline-markdown.png) · 通过 · 判据 大纲在左时编辑器整体右移，提示行「只读，可选中复制」左缘跟随正文列（大纲栏宽+分隔线+正文内缩），不再贴窗口左缘；提示行宽度与正文一致不挤成 0 宽

QA 偏好域设 silvics.editor.outlineVisible=true、外观 JSON {outlineSide:left}；1280×800，SILVICS_CLIP_MODE=markdown。右图可见左侧「大纲」栏（一、阅读版与 Markdown / 二、原版）。

### 13 320 pt 来源条两行细节（2x 放大）

<img src="artifacts/13-old-320-metabar-zoom.png" alt="13-320-pt-来源条两行细节2x-放大" width="640">

[原图](artifacts/13-old-320-metabar-zoom.png) · 通过 · 判据 放大后第二行「阅读版(选中下划线)|原版|Markdown」与「原文」「编辑正文」完整可见、未越出编辑栏右缘；第一行来源与日期单行显示

细节放大 1 块 x2

### 14 旧窗口窄窗 900×560 阅读版 / Markdown

<img src="artifacts/14-old-narrow-modes.png" alt="14-旧窗口窄窗-900560-阅读版-Markdown" width="720">

[原图](artifacts/14-old-narrow-modes.png) · 通过 · 判据 旧窗口 900×560：阅读版与 Markdown 都能正常显示正文与提示行，来源条一行或两行自适应、不裁切；切档不丢正文

旧窗口（refinedNoteWindow=false），900×560，SILVICS_LIST_PANE=1、SILVICS_LIST_WIDTH=360（与 11 同配置的阅读/源码对照）。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-three-modes-1280.png` | 默认苔绿浅色、1280×800 pt 窗口（2560×1600 px @2x）；标题块来源行内「阅读版|原版|Markdown」与「原文 ↗ / 编辑正文」同一行。夹具 SILVICS_SHOW=clips-reading-demo 带快照那篇，SILVICS_CLIP_MODE=reader|original|markdown。 | — |
| `artifacts/02-three-modes-900x560.png` | 同一篇剪藏、同一夹具；窗口内容尺寸 900×560 pt（1800×1200 px @2x）。 | — |
| `artifacts/03-original-nosnapshot-pair.png` | 左：clips-reading-demo 带快照篇；右：SILVICS_SELECT_CLIP=没有原版快照 选第二篇，SILVICS_CLIP_MODE=original。同尺寸 1280×800。 | — |
| `artifacts/04-original-dark-boundary.png` | 左为默认苔绿浅色；右为 SILVICS_DARK=1 同篇同档。深色仅作边界补充，不替代默认主题结论。 | — |
| `artifacts/05-rich-fixture-three-modes.png` | 夹具 rich-vault（由 clips-reading-demo 剪藏改写：标题加长为 2 行，正文含嵌套列表/代码围栏/表格/图片，快照 HTML 内联 PNG data URI）；SILVICS_SELECT_CLIP=网页正文怎样。 | — |
| `artifacts/06-settings-clips-and-sync.png` | 左：SILVICS_SHOW=settings-clips，SETTINGS_SCROLL=0.80；右：SILVICS_SHOW=sync，SETTINGS_SCROLL=0.72。设置窗 680×600 pt @2x（1360×1200 px）。 | — |
| `artifacts/07-sync-snapshot-state-pair.png` | 左为 QA 偏好域默认（syncClips=true，syncClipSnapshots 缺省=false）；右为隔离 QA 偏好域预置 syncClips=false 后重拍同位置。两图同尺寸 1360×1200。 | — |
| `artifacts/08-edit-session-pair.png` | SILVICS_SELFTEST=clip-edit（真实链路 beginClipBodyEdit → EditorTextView.insertText → endClipBodyEdit → 读库复核）；日志 [clip-edit] 编辑中 可编辑=true，before/after/db 尾一致 saved=true。 | — |
| `artifacts/09-edit-before-after-diff.png` | 差异热图 | 差异 156706 px (3.826%) 区块 12 |
| `artifacts/10-old-window-three-modes.png` | 在 QA 偏好域写 silvics.editor.refinedNoteWindow=false 切旧窗口（隔离域，不影响真实偏好）；1280×800，SILVICS_SHOW=clips-reading-demo，SILVICS_NAV_COLLAPSED=1 仅用于 12/13 章节，本组未传。 | — |
| `artifacts/11-old-320-two-rows-pair.png` | 右图窗口 900×560 pt（1800×1200 px @2x），SILVICS_NAV_COLLAPSED=1、SILVICS_LIST_PANE=1、SILVICS_LIST_WIDTH=360；旧窗口最小 320 pt 编辑栏即此形态。 | — |
| `artifacts/12-old-left-outline-markdown.png` | QA 偏好域设 silvics.editor.outlineVisible=true、外观 JSON {outlineSide:left}；1280×800，SILVICS_CLIP_MODE=markdown。右图可见左侧「大纲」栏（一、阅读版与 Markdown / 二、原版）。 | — |
| `artifacts/13-old-320-metabar-zoom.png` | 细节放大 1 块 x2 | — |
| `artifacts/14-old-narrow-modes.png` | 旧窗口（refinedNoteWindow=false），900×560，SILVICS_LIST_PANE=1、SILVICS_LIST_WIDTH=360（与 11 同配置的阅读/源码对照）。 | — |

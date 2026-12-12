# Silvics · fix/issue-102-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 32e2ff1 + worktree 未提交改动（issue #102 第 1–8 条） |
| 验收时间 | 2026-12-11 23:57 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / Debug / App Sandbox 关 / 默认主题 |
| 数据 | 每态独立沙箱：SILVICS_DB + SILVICS_VAULT 在 /tmp/silvics102i8/sandbox-<状态>/，SILVICS_NO_SYNC=1；HOME/CFFIXED_USER_HOME=/tmp/silvics102i8/home-<状态>/；测试包重新标识 com.silvics.app.capture102i8 并重签 |
| 缓存版本 | 复用 worktree SourcePackages；补标题在取证进程里走进程内桩，不发真实网络 |
| 验收人 | pi |

## 结论

通过 3 项，不通过 0 项，待确认 0 项，未覆盖 5 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 粘贴链接七态：空标题 / 标题补上 / 留空 / 选区 / 手改 / 撤销 / 代码 | 单条 http(s) 地址粘贴后立即是 Markdown 链接；标题异步补且只补空槽；手改、撤销、代码与非法落点一律不覆盖/不转换 | 通过 | `artifacts/01-粘贴链接七态状态矩阵.png` |
| 02 | 同一次粘贴：空方括号先落笔，标题回来并进同一步撤销 | 无选区先写空方括号、光标停在括号之间；标题只填空槽；一次 ⌘Z 连标题一起退 | 通过 | `artifacts/02-空标题到补上标题.png` |
| 03 | 选区当标题 / 手打标题不被覆盖 | 有选区时用选中文字当标题；用户在方括号里打的字永不被晚到标题改写 | 通过 | `artifacts/03-选区与手改.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 有选区时的光标落点 | 用户规则只规定「用选中文字当标题」，没规定光标落哪 | 光标落在整条链接末尾（与原生粘贴替换选区后的行为一致） | 设计稿未覆盖 | `artifacts/03-选区与手改.png` |
| 空标题的渲染态 | 方括号与地址在渲染态是压宽的语法标记 | 标签空着时整条 `[](地址)` 在渲染态不可见；光标进段才露源码（附图③） | 设计稿未覆盖 | `artifacts/01-粘贴链接七态状态矩阵.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 真实网页抓取标题 | 按要求只用本地 HTTP 桩（ClipFetchPageTitleTests）与进程内标题桩，不发真实网络、不登录任何站点 |
| 输入法组字期间标题到达 | 实现直接丢弃晚到标题（不延迟、不打断组字），只有单测；取证进程没有驱动系统拼音 |
| 菜单点击「粘贴」与 ⇧⌘V 粘贴并匹配样式 | 两者分别走 paste: 与 pasteAsPlainText:；取证只注入 paste:，⇧⌘V 不拦（走原生），无截图 |
| 深色外观 / 其他主题 | 按要求只取默认主题（苔绿浅色） |
| 已有链接的方括号标签槽里粘贴地址 | 复查修正（无截图）：用户规则只点名「地址槽」，但标签里粘贴会套出坏链接（`[参[](地址)考](旧)`，外层整条失效），已改为退回原生粘贴。判据见 `PasteLinkConverterTests` 三条（标签 / `]` 与 `(` 之间 / 图片说明与自动链接）+ `PasteLinkEditorTests.testCaretInsideExistingLinkLabelFallsBackToNativePaste`；紧贴整条链接前后的插入点照转 |

## 复现命令

```bash
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO -only-testing:SilvicsTests/PasteLinkConverterTests -only-testing:SilvicsTests/EditorUndoStackAmendTests -only-testing:SilvicsTests/ClipFetchPageTitleTests -only-testing:SilvicsTests/PasteLinkEditorTests test
BASE=/tmp/silvics102i8; CAP=$BASE/app/SilvicsCapture102i8.app; for st in initial titled missing selected override undo code; do H=$BASE/home-$st; S=$BASE/sandbox-$st; env HOME=$H CFFIXED_USER_HOME=$H SILVICS_DB=$S/silvics.sqlite SILVICS_VAULT=$S/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=issue102-paste-link SILVICS_SELFTEST=issue102-paste-link SILVICS_PASTE_STATE=$st SILVICS_WINDOW_SIZE=1440x900 SILVICS_CAPTURE=$BASE/shots/$st.png SILVICS_CAPTURE_DELAY=60 SILVICS_QUIT_AFTER_SELFTEST=1 "$CAP/Contents/MacOS/SilvicsCapture102i8"; done
```

## 证据图

### 01 粘贴链接七态：空标题 / 标题补上 / 留空 / 选区 / 手改 / 撤销 / 代码

<img src="artifacts/01-粘贴链接七态状态矩阵.png" alt="01-粘贴链接七态空标题-标题补上-留空-选区-手改-撤销-代码" width="900">

[原图](artifacts/01-粘贴链接七态状态矩阵.png) · 通过 · 判据 单条 http(s) 地址粘贴后立即是 Markdown 链接；标题异步补且只补空槽；手改、撤销、代码与非法落点一律不覆盖/不转换

每态独立沙箱与进程；①③ 的空方括号与 ⑤ 的手写标题是这一条的关键对照

### 02 同一次粘贴：空方括号先落笔，标题回来并进同一步撤销

<img src="artifacts/02-空标题到补上标题.png" alt="02-同一次粘贴空方括号先落笔标题回来并进同一步撤销" width="900">

[原图](artifacts/02-空标题到补上标题.png) · 通过 · 判据 无选区先写空方括号、光标停在括号之间；标题只填空槽；一次 ⌘Z 连标题一起退

标题走进程内桩；真实抓取由 ClipFetchPageTitleTests 的本地 HTTP 桩覆盖

### 03 选区当标题 / 手打标题不被覆盖

<img src="artifacts/03-选区与手改.png" alt="03-选区当标题-手打标题不被覆盖" width="900">

[原图](artifacts/03-选区与手改.png) · 通过 · 判据 有选区时用选中文字当标题；用户在方括号里打的字永不被晚到标题改写

两态各自独立进程与沙箱

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-粘贴链接七态状态矩阵.png` | 每态独立沙箱与进程；①③ 的空方括号与 ⑤ 的手写标题是这一条的关键对照 | — |
| `artifacts/02-空标题到补上标题.png` | 标题走进程内桩；真实抓取由 ClipFetchPageTitleTests 的本地 HTTP 桩覆盖 | — |
| `artifacts/03-选区与手改.png` | 两态各自独立进程与沙箱 | — |

## 附：用例与 XCTest 对照

| 行为 | XCTest |
| --- | --- |
| 无选区：`[](地址)`、光标在方括号之间、空标题槽与整条链接的 UTF-16 区间 | `PasteLinkConverterTests.testNoSelectionInsertsEmptyTitleAndPutsCaretInsideBrackets` |
| 有选区：选中文字当标题、光标在链接末尾 | `PasteLinkConverterTests.testSelectionUsesSelectedTextAsTitleAndPutsCaretAfterLink` |
| 标签 `[` `]` `\` 转义 | `PasteLinkConverterTests.testLabelBracketsAndBackslashAreEscaped` |
| 地址 `(` `)` 转义后仍被自己的 Markdown 解析认成链接、地址本身不变 | `PasteLinkConverterTests.testDestinationParenthesesAreEscapedAndStylerFindsTheLink` |
| 中文 + emoji 选区的 UTF-16 落点 | `PasteLinkConverterTests.testChineseAndEmojiSelectionKeepsUTF16Ranges` |
| 整段 / 多行 / 已是 Markdown 链接 / 自动链接的剪贴板不转 | `PasteLinkConverterTests.testMixedMultilineOrMarkdownClipboardIsNotConverted` |
| 无主机名 / 非法地址不转（`https://`、`https:///path`、带空格） | `PasteLinkConverterTests.testInvalidOrHostlessAddressesAreRejected` |
| 围栏代码块 / 行内代码里不转（选区压上也一样） | `PasteLinkConverterTests.testCaretInsideFencedCodeOrInlineCodeIsNotConverted` |
| 已有链接的地址档 `]( … )` 里不转、闭合 `)` 之后照转、转义与括号配对 | `PasteLinkConverterTests.testCaretInsideExistingLinkDestinationIsNotConverted` / `testLinkDestinationRangeIsEscapeAndParenthesisAware` |
| 选区本身是链接 / 自动链接 / 跨行时不转 | `PasteLinkConverterTests.testMarkdownLookalikeOrMultilineSelectionIsNotConverted` |
| 网页标题空白压成单空格并转义 | `PasteLinkConverterTests.testTitleLabelCollapsesWhitespaceAndEscapesBrackets` |
| 标题并入粘贴那一步（`amendLast` 只改 after、不新增一步） | `EditorUndoStackAmendTests`（2 项） |
| 只取标题：og:title → `<title>`；无标题、PDF、404、超大、网络失败一律 nil | `ClipFetchPageTitleTests`（5 项） |
| 真 `paste:` 动作（⌘V 与菜单同 selector）转链接、一次 ⌘Z 退回 | `PasteLinkEditorTests.testPasteActionConvertsEmptyLabelAndUndoesInOneStep` |
| 标题回来并进同一步撤销、手改优先 | `PasteLinkEditorTests.testPageTitleFillsEmptyLabelAndPastePlusTitleIsOneUndoStep` / `testManualEditInLabelBlocksTheLateTitle` |
| 撤销 / 外部替换 / 换笔记（同正文不同版本号）后晚到标题作废 | `PasteLinkEditorTests.testTitleIsDroppedAfterUndo` / `testTitleIsDroppedAfterExternalReplace` / `testTitleIsDroppedWhenTheDocumentVersionChangesEvenWithSameText` |
| 光标在别处时补标题、光标跟着偏移；无标题留空 | `PasteLinkEditorTests.testTitleFillsWhileCaretIsElsewhereAndKeepsCaretOffset` / `testMissingTitleLeavesTheLabelBlank` |
| 后续键入不被粘贴那一步吃掉 | `PasteLinkEditorTests.testLaterTypingKeepsItsOwnUndoStepAfterTitleWasMerged` |
| 异步抓取真的会填进方括号 | `PasteLinkEditorTests.testAsyncFetchFillsTheLabel` |
| 代码上下文退回原生粘贴 | `PasteLinkEditorTests.testCodeContextFallsBackToNativePaste` |
| ⌘K 语义不变（三条分支 + 真 keyDown） | `Issue58LinkInsertTests`（8 项，未改实现，回归通过） |

## 附：实现边界（评审用）

- 纯函数在 `EditorKit/PasteLinkConverter.swift`：判定（剪贴板 / 主机名 / 代码 / 地址档 / 选区形态）与转义、UTF-16 区间全在这里，不碰 AppKit；`EditorKit` 只 import Foundation。
- 编辑区只在 `EditorTextView.paste(_:)` 拦一次；`onPasteLink` 返回 false 一律 `super.paste`。⌘K 的 `MarkdownLinkInserter` 一字未改。
- 补标题的六道闸：token 还在且编号一致 → 正文还是粘贴完那一份 → 粘贴步骤仍在撤销栈顶 → 同正文版本号 → `[]` 仍空 → 整条 `[](地址)` 一字未动；组字中与只读直接放弃。每次粘贴带一个 UUID：连续粘两次时，前一次晚到的标题按编号丢弃，不会写进后一次的空槽。
- 已有链接的判定读解析区间（`MarkdownStyler.analyze` 的 `markdownLinks + images`，含 `<url>` 自动链接与图片说明），不用 `](` 猜：边界按严格内部判，紧贴整条链接前后的插入点照转。地址档的显式守卫（`isInsideLinkDestination`，管 ⌘K 刚造出的 `[]()`）保留。
- 标题抽取复用 `ClipExtractor.pageTitle(in:)`（og:title → `<title>`，没有正文兜底）；抓取复用 `ClipFetchService.request(for:timeout:)` 的地址校验与 `ClipExtractor.decode`，只收 HTML。5 MB 上限真的截断传输：`fetchPageTitle` 走 `session.bytes(for:)` 与 `ClipFetchService.PageTitleReader` 边读边判 —— head 读完且拿到标题即停，超上限即放弃（`data(for:)` 收完再比长度只限内存、不限下载量）。
- 取证进程的标题是进程内桩；真实抓取只在 `ClipFetchPageTitleTests` 的本地 HTTP 桩（`PasteTitleStubURLProtocol`）里跑。

附：逐态运行日志见 [artifacts/run-states.log](artifacts/run-states.log)（选区位置、粘贴前后片段、撤销后是否恢复），XCTest 结果见 [artifacts/xctest.log](artifacts/xctest.log)。

# issue #117 剪藏抽取优化与粘贴换行修复

分支：`feat/issue-117-clip-extract`
提交：`b7590a9` `[issue-117] 优化剪藏抽取（微信、JSON-LD、噪点、去重）并归一粘贴换行`

## 结论

- 剪藏抽取层 5 项已全部落地：微信公众号页面（隐藏样式预处理、脚本元信息、UI 行与文末推广清理）、JSON-LD 元信息与正文兜底、噪点/正文提示词扩充、响应式重复段落去重、粘贴正文换行归一。
- 两篇真实微信页抽取结果达到预期：站点分别为 `BioArt`、`科技导报`，日期均为 `2026-03-11`，第二篇作者 `翦知湣、俞恂等`；正文不再含「在小说阅读器读本章」「去阅读」「点击识别文末阅读原文」「点击识别二维码」「作者简介」「创刊于1980」等模板噪声。
- 全量测试最终通过：`Executed 1897 tests, with 0 failures (0 unexpected) in 207.509 (208.042) seconds`，`** TEST SUCCEEDED **`。

## 改动表

| 文件 | 改动 |
| --- | --- |
| `Sources/Silvics/Core/ClipExtractor.swift` | 微信：剥离 `js_content` 的 `visibility:hidden/opacity:0`（保留其他 style）；全局只按 `hidden` 属性与 `display:none` 剪枝（**不按 visibility/opacity 剪**）；`nickname`/`author`/`ct` 脚本元信息兜底、meta 优先；微信 UI 行清理与文末作者简介/期刊简介/版权推广段截断。JSON-LD：识别大小写/带属性的 `application/ld+json`，支持顶层对象/数组/`@graph`/`mainEntity`，识别 `Article/NewsArticle/BlogPosting/ScholarlyArticle/Report`，标题/作者（Person 优先）/日期/站点/`articleBody` 兜底（坏 JSON 静默忽略）。噪点词与正文提示词扩充。连续 ≥2 段、总字数 ≥40 的重复段落去重（单段复述与短列表保留）。 |
| `Sources/Silvics/Core/ClipIngest.swift` | 新增 `normalizedPastedText`：CRLF / CR / U+2028 / U+2029 归一到 `\n`（`U+2029 → \n\n`），`draft(fromText:)` 使用。 |
| `Tests/SilvicsTests/ClipExtractEnhancementTests.swift` | 新增 23 项单测：微信元信息/隐藏样式/非微信不误删、`opacity:0` 包裹正文不误剪、JSON-LD 各形态与 `articleBody` 三种兜底及短正文不覆盖、噪点块与 contentHints、重复段落去重、粘贴换行 draft→落库→vault→阅读编辑器链路。 |

### Review 后修正
1. `HTMLTree.isHidden(_:)` 去掉 `visibility: hidden/collapse` 与 `opacity <= 0`，仅保留 `hidden` 属性与 `display: none`；补 `testOpacityHiddenElementIsNotPruned` 证明 `style="opacity: 0"` / `visibility:hidden;opacity:0` 包住的正文仍抽出，微信 `testWeChatPageStripsHiddenStyleAndReadsScriptMetadata` 仍通过。
2. JSON-LD `articleBody` 在 `body` 非空且 `!looksLikeArticleBody(body)` 时，额外要求 `structuredBody.count >= 200 && structuredBody.count > body.count`；补 `testJSONLDShortBodyDoesNotReplaceUnlikableExtractedBody`（120 字短段正文 vs 56 字 articleBody，不被覆盖）。

## 测试结果

- 新增用例（23 项）：
  - `ClipExtractorEnhancementTests`（20 项）：`testAddedContentHintsSelectBodyContainer`、`testDuplicateConsecutiveParagraphsAreRemoved`、`testJSONLDArrayAndPersonAuthorPreference`、`testJSONLDArticleBodyDoesNotReplaceLongEnoughBody`、`testJSONLDArticleBodyFillsEmptyExtractedBody`、`testJSONLDArticleBodyIsUsedWhenExtractedBodyIsShort`、`testJSONLDArticleBodyReplacesObviouslyShortBody`、`testJSONLDGraphAndStringAuthor`、`testJSONLDMainEntityArticleIsUnwrapped`、`testJSONLDScholarlyArticleAndReportTypesAreRecognized`、`testJSONLDShortBodyDoesNotReplaceUnlikableExtractedBody`、`testJSONLDSingleObjectSuppliesMetadataAndTitleFallback`、`testMalformedJSONLDIsIgnored`、`testNoiseBlocksArePrunedAndEntryContentIsChosen`、`testOGTitleStillWinsOverJSONLDTitle`、`testOpacityHiddenElementIsNotPruned`、`testSingleParagraphRepeatAndShortListAreKept`、`testWeChatMetaTakesPrecedenceOverScript`、`testWeChatPageStripsHiddenStyleAndReadsScriptMetadata`、`testWeChatRulesDoNotApplyToNormalSite`
  - `ClipPasteNewlineTests`（3 项）：`testDraftFromTextNormalizesLineBreakVariantsAndKeepsBlankLines`、`testPastedBodySurvivesSaveAndVaultRoundTrip`、`testReaderEditorKeepsPastedNewlines`
- 全量测试（最终代码）：
  - 首次全量：`Executed 1897 tests, with 1 failure (1 unexpected) in 232.048 (232.952) seconds`，失败为 `AppUpdateStagerTests.testProcessToolsDrainLargeOutputPromptly`（`staging("/bin/ps 超过 5 秒没有结束")`，发生在 8.0 秒），与本 issue 改动无关的时序/负载抖动。
  - 单独跑该用例确认：`testProcessToolsDrainLargeOutputPromptly passed (0.162 seconds)`，`** TEST SUCCEEDED **`。
  - 重跑全量：`Executed 1897 tests, with 0 failures (0 unexpected) in 207.509 (208.042) seconds`，`** TEST SUCCEEDED **`。
- 已执行 `~/.local/bin/xctest-cache-clean.sh -y`：0 KB，已删 0 个，剩余 0B。
- 构建/测试使用的唯一派生目录为 `/tmp/silvics-117-dd`（避免与并行构建争 `/Volumes/WD_BLACK_2T/tmp/Xcode` 的 build.db）；跑完已清理。

## 真实页面前后对比

抓取时带 Safari 浏览器 UA；HTML 已清掉，只留输出摘录于 `artifacts/before-*.txt` / `artifacts/after-*.txt`。

### 微信一篇 `https://mp.weixin.qq.com/s/am57NMeg6iXuHpkWj4zUZg`

| 字段 | 改动前 | 改动后 |
| --- | --- | --- |
| TITLE | 从量子计算到mRNA疗法，2026年值得关注的七项技术 | 从量子计算到mRNA疗法，2026年值得关注的七项技术 |
| SITE | 微信公众平台 | **BioArt** |
| AUTHOR | Nature Portfolio | Nature Portfolio |
| PUBLISHED | 空 | **2026-03-11** |
| BODY_LEN | 10136 | 8575 |
| 噪声 | 含「在小说阅读器读本章」「去阅读」「点击识别二维码」「© 2026 Springer Nature Limited…」，文末带《自然》技术特写推广段 | 上述 UI/推广/版权行均不再出现 |
| 正文开头 200 字 | — | `## 从量子计算到mRNA疗法，2026年值得关注的七项技术 / BioArt / 以下文章来源于自然系列 / ，作者Nature Portfolio / NATURE / TECHNOLOGY / FEATURES / 位于智利的薇拉·鲁宾天文台…每年` |
| 正文结尾 200 字 | — | `… - Place, A. P. M. et al. Nature Commun. 12, 1779 (2021). - Bland, M. P. et al. Nature 647, 343–348 (2025). - Bluvstein, D. et al. Nature649, 39–46 (2026). - Chiu, N.-C. et al. Nature646, 1075–1080 (2025).` |

### 微信二篇 `https://mp.weixin.qq.com/s/8vgLK798aKDU9NGS-lpF8A`

| 字段 | 改动前 | 改动后 |
| --- | --- | --- |
| TITLE | 深海科技前沿探索与展望 | 深海科技前沿探索与展望 |
| SITE | 微信公众平台 | **科技导报** |
| AUTHOR | 翦知湣、俞恂等 | 翦知湣、俞恂等 |
| PUBLISHED | 空 | **2026-03-11** |
| BODY_LEN | 13117 | 12796 |
| 噪声 | 含「在小说阅读器读本章」「去阅读」「作者简介」「创刊于1980」 | 均不再出现 |
| 正文开头 200 字 | — | `## 深海科技前沿探索与展望 / 翦知湣、俞恂等 / 科技导报 / 原文发表于《科技导报》2026年第3期《深海科技前沿探索与展望》 / 深海是生命的秘境、资源的宝库和国家安全的屏障…` |
| 正文结尾 200 字 | — | `…才能解锁深海这一“地球最后边疆”的潜力。 / 中国的海洋事业正在经历着黄金时期，国内正值科教兴国的高潮，国际恰逢世界经济发展放慢，为中国“弯道超车”提供了机遇。… / 本文作者：翦知湣，俞恂，汪品先` |

### JSON-LD 一：少数派 `https://sspai.com/post/103948`

| 字段 | 改动前 | 改动后 |
| --- | --- | --- |
| TITLE | NotebookLM 重磅更新：Deep Research 好用吗？ - 少数派 | 同左 |
| SITE | 少数派 - 高品质数字消费指南 | 同左 |
| AUTHOR | 空 | **玉树芝兰**（JSON-LD `author.name`） |
| PUBLISHED | 空 | **2025-11-19**（JSON-LD `datePublished` 前 10 位） |
| BODY_LEN | 2819 | 2819 |

### JSON-LD 二：Nature `https://www.nature.com/articles/s41586-024-07337-9`

| 字段 | 改动前 | 改动后 |
| --- | --- | --- |
| TITLE | Biogeographic response of marine plankton to Cenozoic environmental changes - Nature | 同左（`og:title` 优先） |
| SITE | Nature | Nature |
| AUTHOR | 空 | **Anshuman Swain、Adam Woodhouse、William F. Fagan、Andrew J. Fraass、Christopher M. Lowery**（`mainEntity` 内 ScholarlyArticle 的 `author`） |
| PUBLISHED | 空 | **2024-04-17**（`datePublished`） |
| BODY_LEN | 24213 | 23257（少掉的为 `Similar content being viewed by others` 推荐块等噪声） |

## 粘贴正文丢换行：根因证据与修法

- **LF 路径未复现丢失**：按 AGENTS 沙箱规范启动（`SILVICS_DB`/`SILVICS_VAULT` 指向临时目录、`SILVICS_NO_SYNC=1`、`SILVICS_SHOW=new-clip`、`SILVICS_CLIP_PASTE=<含单换行与空行文件>`、`SILVICS_CLIP_AUTOSAVE=1`）后，落库正文 hex 含 `0A` 换行、vault 文件保留换行；`ClipReaderView`/`NoteEditorView` 截图显示单换行与空行正常分行（`after-paste.png`、`crlf.png`、`cr.png`、`u2028.png`）。独立的 SwiftUI `TextEditor`（含 `.sheet`）贴入多行文本后 binding 也保留 `\n`。
- **找到并修复的 Core 缺口**：`ClipIngest.draft(fromText:)` 此前原样保存粘贴文本，CRLF / CR / U+2028 / U+2029 不归一到 `\n`，而下游 Markdown 行扫描只认 `\n`。现统一经 `normalizedPastedText` 归一（U+2029 视为空行），并补 draft → `createClip` → vault 写读 → 阅读编辑器保留换行的回归测试。
- **风险说明**：若用户实际剪贴板来源仍导致丢换行，需要提供原始剪贴板文本样本复核；当前已覆盖 CrLf/CR/Unicode 分隔符与普通 LF 路径。

## 未覆盖 / 风险

- **微信页之外的 `visibility` / `opacity` 不做剪枝**：全局只剪 `hidden` 属性与 `display:none`，避免误删 AOS 等滚动动画包裹的正常正文。
- **粘贴换行**：普通 LF 路径未复现用户所述丢失；修复的是换行符变体归一，如仍有问题需来源样本。
- 未做 `isArticle` 列表页判定、模型嵌入、UI 改动、PDF 流程（按 issue 范围）。
- `docs/研究-webxtract.md` 在本 worktree / main 均不存在，本次依据 issue #117 正文与任务说明实现。
- 真实页抓取时 `articleBody` 兜底仅用单测验证（少数派/Nature 的 JSON-LD 无 `articleBody` 字段）；JSON-LD `mainEntity` 为额外兼容（Nature 使用）。
- 首次全量出现 1 次与本改动无关的 `AppUpdateStagerTests` 时序失败，单独跑与重跑全量均通过。

## 证据图

粘贴换行路径（沙箱启动 `SILVICS_CLIP_PASTE` + `SILVICS_CLIP_AUTOSAVE=1`，落库与阅读视图）：

- `artifacts/after-paste.png`：多行粘贴保存后阅读视图
- `artifacts/crlf.png`：CRLF 输入归一后
- `artifacts/cr.png`：CR 输入归一后
- `artifacts/u2028.png`：U+2028 分隔符归一后

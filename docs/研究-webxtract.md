# webxtract 研究与剪藏接入评估

对象：<https://github.com/taehnkim/webxtract>（MIT，0.0.3，2026-12 快照）。

## 结论

1. 它把「网页 → 标题 / 作者 / 日期 / 正文」做成一个小的机器学习管线：先切块，再给每一块打分，最后只留高分块拼正文。不是 Readability 那种「找一个正文容器」的思路。
2. 对 Silvics 剪藏有直接帮助的地方有三类：
   - 规则层可以直接抄进 `ClipExtractor`：JSON-LD 元信息、正文类名 / 噪点类名词表、链接密度、重复卡片去重。
   - 抽取质量比现有实现更稳，尤其是正文里混评论 / 相关阅读时的块级取舍。
   - 作者和日期能从 JSON-LD 与候选排名里拿到，现有实现只读 4 个 meta 标签。
3. 直接整体嵌入 Swift 的代价：需要 JavaScriptCore + 一层适配（剪掉顶层 `await`、补 `TextEncoder` / `atob` / `DecompressionStream`），并且中文效果没有基准数据。建议先抄规则，不整体嵌入。

## 1. 管线

源码三份实现：`packages/dom-extractor/src/*.js`（Node / 浏览器，esbuild 打包后用 `htmlparser2`）、`webxtract/`（Python 运行时，依赖 numpy）、`eng_universe/extraction/v2/`（Python 特征与候选，对应 JS 的 `candidates.js` / `author-text.js`）。

JS 路线（可嵌入的那份）的 6 个阶段：

1. **剪页**（`prune.js`）：解析前先删 `script/style/svg/nav/footer/noscript/form/aside`，另处理 React 流式渲染的 `$RC/$RS` 占位段。
2. **建树并切块**（`html-tree.js`，1175 行）：手写 HTML5 树，按块级元素切成原子块 `AtomicBlock`（正文文字、字数、链接字数、DOM 深度、祖先类名标志、是否隐藏等），同时修 HTML 的隐式闭合（`<li>`、`<p>`、`<tr>` 等）。
3. **页面上下文**（`candidates.js` 的 `buildPageContext`）：算正文段落范围、最佳标题块、重复卡片检测（同一结构连续出现 ≥2 次）、页面级特征。
4. **特征**：
   - 正文块：69 维。标签种类、长度与标点、链接密度、所在结构（`article/main/nav/aside/...`）、类名噪点标志（`comment/related/share/subscribe/sidebar/footer/pagination` 等）、类名正文标志（`entry-content/post-content/article-body/prose` 等）、相对位置（距最佳标题块的距离）、前后 3 块窗口的均值和链接密度、是否与标题相似（token F1）、是否含日期 / 署名 / 版权 / 订阅 / 分享话术。
   - 标题候选：44 维。来自 `h1/h2`、`og:title`、`<title>`、JSON-LD `headline`；特征是候选与 `og:title` / 页面标题的 token F1、是否在 `article/main`、是否位于标题块附近、字数、是否全大写等。
   - 日期候选：52 维。来自 `time`、`meta`、JSON-LD、URL 路径、正文日期串；区分「发布」与「修改」。
   - 作者候选：80 维，两阶段。候选来自 `rel=author`、`itemprop=author`、`data-*` 里的 author/byline、`class/id` 含 author/byline、JSON-LD `author`、`meta` 作者字段；第二阶段再算「相对排名」（与第一名差、与第二名差、附近是否有同人、重复出现次数、是否和同页其他候选同姓）。
5. **模型**（`compact-core.js`，二进制 `tiny.bin`，33.9 KB）：10 个梯度提升森林（GBDT），分别是页面是否文章、标题排序、日期、正文块、短篇专判、表格专判、作者一阶段、作者二阶段、作者存在、边界跨度。叶子值量化成 16 位阈值，`parseWeights` 约 60 行。
6. **后处理**（`selection.js`、`engine.js`）：
   - 正文块阈值 0.5，再加「跨度」阈值（把与主区域隔开 >16 块的碎片丢掉）。
   - 评论区与相关阅读若自己分数高，只有在「剩下的正文区域不足 100 字」时才一起保留。
   - 重复段落按原文去重（响应式页面会送两份布局）；「小标题 + 段落」成对重复的卡片折叠一份。
   - 非文章页直接返回 `isArticle=false`，不返回正文。
   - 正文太短时用 JSON-LD 的 `articleBody` 兜底。

## 2. 与 Silvics `ClipExtractor` 的对照

现有实现在 `Sources/Silvics/Core/ClipExtractor.swift`（864 行）：

| 能力 | Silvics 现状 | webxtract |
| --- | --- | --- |
| 解码 | UTF-8 → GB18030 → Latin-1 | 输入已是字符串，不负责 |
| 去噪 | 删固定标签 + 类名词表 + 链接农场 | 剪页 + 块级打分 + 类名标志 |
| 正文选择 | 选一个容器（类名提示 → `article/main/body` → 最长 `div`） | 逐块打分后拼接，可跨容器 |
| 标题 | `og:title` → `<title>` | 候选排序，融合同 5 类来源 |
| 作者 | 只读 `article:author` / `author` meta | 候选加权 + 两阶段排序 + 作者存在判定 |
| 日期 | 只读 `article:published_time` meta | 多来源候选 + 区分发布 / 修改 |
| JSON-LD | 不读 | 读 Article / BlogPosting，正文兜底 |
| 兜底 | 正文不像文章时用 `description` | JSON-LD `articleBody` |

差距最大的两项是作者和日期：设计文档的 `clip.author` / `clip.published` 现在只能从 meta 填，中文站点常把这两项写在 JSON-LD 或正文署名里。

## 3. 可以单独抄的规则

这些改动都在现有纯 Swift 实现内，不引入依赖，也不引入模型：

1. **读 JSON-LD**：取 `<script type="application/ld+json">`，支持数组与 `@graph`，取 `headline`、`author[].name`、`datePublished`、`articleBody`、`publisher.name`。对剪藏的 `sourceTitle` / `author` / `published` 直接有用。
2. **扩展类名噪点与正文提示**：现有 `noiseTokens` / `contentHints` 已覆盖常见词；可补 `comment/related/recommend/share/subscribe/newsletter/promo/breadcrumb/pagination/cookie/modal` 与 `entry-content/post-content/article-body/prose`。
3. **重复段落去重**：响应式页面常送两份正文，按连续 3 块以上原文相同、累计字数 ≥35 丢弃后一份。
4. **正文过短时的第二兜底**：先试 `articleBody`（JSON-LD），再试 `description`。
5. **`isArticle` 判定**：正文块少于阈值时提示「这可能是列表页」。剪藏输入是用户给的 URL，只需提示，不必拦截。

## 4. 整体接入的三条路线

| 路线 | 做法 | 代价 | 判断 |
| --- | --- | --- | --- |
| A. 抄规则 | 把第 3 节的规则加进 `ClipExtractor` | 1 天内，纯 Swift，可单测 | 推荐先做 |
| B. 嵌 JS 核心 | JavaScriptCore 加载 `webxtract.browser.mjs` + `tiny.bin` | 需处理 3 个浏览器 API 差异（见下），约 1 天；每次多 ~200 KB 资源 | 可控，质量未经中文验证 |
| C. 移植模型到 Swift | 搬 `candidates.js` / `author-text.js` / `metadata.js` / `dates.js` 的特征提取，GBDT 推理约 60 行 | 特征代码约 6000 行，需逐特征对拍 | 不建议 |

路线 B 的实测（本机，macOS 27）：

- `swiftc` 不是问题，`JavaScriptCore` 已支持 `Intl.Segmenter`、正则后行断言、`??=`、`v` 标志。
- 浏览器包有三处要改：
  1. 顶层 `await`（模块语法），`JSContext.evaluateScript` 按脚本解析会报 `Unexpected keyword 'new'`。需要把内嵌的字典数据改为普通表达式，或走 `JSEvaluateScript` 的模块模式。
  2. 顶层用了 `new TextEncoder()`，JSC 没有，要补 20 行 shim。
  3. 内嵌实体表用 `atob` + `DecompressionStream("deflate")` 解码，JSC 没有 `DecompressionStream`；需离线解好或改用 Node 版 `dist/index.js`（它只用 `Buffer`，同样要 shim）。
- `tiny.bin` 与实体表随包分发，运行期无网络、无子进程、无沙箱外访问。

## 5. 实测

本机 Node 20 跑 `packages/dom-extractor/dist/index.js`：

| 样本 | 结果 | 耗时 |
| --- | --- | --- |
| 仓库英文样本 6 篇 | 全部 `isArticle=true`；5 篇拿到作者；日期 4 篇正确 | 首次 316 ms，后续 9 至 30 ms |
| 阮一峰周刊一篇（139 KB，中文） | 标题、日期正确，作者空（正文署名「作者：阮一峰」没认出来）；正文 7417 字，保留「上一篇」导航行与文末「往年回顾」链接 | 首次 2.4 s，后续 0.3 至 0.5 s |
| 少数派文章 | 抓到 5 KB 拦截页，`isArticle=false` | 1 ms |

中文慢的原因是 `engine.js` 对无空格文字用 `Intl.Segmenter` 逐块分词。剪藏一次抓取 0.5 s 可接受。

## 6. 未验证与风险

1. 基准集是 WCXB 与 AndyTheFactory，都是英文；中文准确率没有数据。实测作者字段在中文页面失效。
2. 模型对页面结构过拟合的风险无法在本地评估，只能拿本应用常剪站点做抽查。
3. 包里含 `webxtract.browser.mjs` 顶层代码，直接嵌入需维护一份改过的副本；上游更新要重新打补丁。
4. 体积：`dist/index.js` 175 KB（gzip 71 KB）+ `tiny.bin` 34 KB。

## 7. 建议

1. 先做路线 A：JSON-LD 元信息、噪点词扩充、重复段落去重、`articleBody` 兜底。改动小，直接提升剪藏的标题 / 作者 / 日期。
2. 如果之后正文质量仍不满意，再评估路线 B，并先用 20 篇中文样本和现实现做并排对比，再决定是否花时间嵌 JSC。

## 8. 微信公众号文章实测

样本：两篇 `mp.weixin.qq.com/s/` 页面，约 4.2 MB（UTF-8，无 JSON-LD，无 `article:published_time`）。

| 项 | Silvics `ClipExtractor` | webxtract |
| --- | --- | --- |
| 标题 | 正确（`og:title`） | 正确（置信度 0.38） |
| 作者（来源「Nature Portfolio」） | `Nature Portfolio` | 空（未认出） |
| 作者（来源「科技导报」） | `翦知湣、俞恂等` | `翦知湣、俞恂等` |
| 发布日期 | 空 | 空 |
| 站点 | `微信公众平台`（`og:site_name`，不是公众号名） | 不返回 |
| 正文（第一篇，Nature 译文） | 10136 字 | 99 字，失败 |
| 正文（第二篇，深海科技） | 13117 字 | 12815 字 |

结论：

1. **webxtract 在微信页面会整篇失败。** 微信把 `id="js_content"` 的样式写成 `visibility: hidden; opacity: 0`，等 JS 显示。webxtract 把这种块判为隐藏后丢掉。第二篇能成功，是因为它的内层 `section` 自带 `visibility: visible`。把该样式改成 `visibility: visible` 后，第一篇恢复为 9873 字。接入前必须先去这个 hidden 样式。
2. **webxtract 正文更干净。** 第二篇它直接从首段开始，去掉了微信页头「在小说阅读器读本章 / 去阅读」、文末「作者简介」、期刊简介与二维码；Silvics 这几段都留在正文里。
3. **两边的日期都是空。** 微信发布日只在脚本变量 `var ct = "1773189065"` 里。要填 `clip.published`，需单独认 `var ct` 或 `publish_time`。
4. **两边都没拿到公众号名。** 微信 `og:site_name` 固定是「微信公众平台」，真实账号名在 `var nickname = htmlDecode("科技导报")`。站点名也需要单独认。
5. 两篇页面都是 4.2 MB，接近 Silvics 的 5 MB 抓取上限。

对微信文章的落地建议：

1. 抓回后先去掉 `js_content` 上的 `visibility: hidden; opacity: 0`。
2. 额外读 3 个微信脚本变量：`nickname`（站点）、`ct`（发布日期）、`author`（作者兜底）。
3. 正文抽取改块级取舍，或至少删掉微信 UI 行（「在小说阅读器读本章」「去阅读」「点击文末阅读原文」）与文末作者简介。

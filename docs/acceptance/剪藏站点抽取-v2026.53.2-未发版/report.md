# Silvics · feat/issue-123-integration 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | a61a22b（合入 cabcdda / 主线 2026.53.1）；截图与早先测试采集于 2d675c4（同一 NewClipSheet 预览与文案，主合并只改了剪贴板隔离/测试自动保存接线与微信样本容器） |
| 验收时间 | 2026-12-31 14:35 CST（报告校正 2026-12-31 15:2x CST，未重跑取证） |
| 环境 | macOS 27 / Xcode 27.2 / 默认主题（苔绿浅色）/ 窗口 900x600 与 1280x800 @2x |
| 数据 | DEBUG 固定样本（NewClipSheet SILVICS_CLIP_STATE）与隔离无登录态的实际 X 样例；旧版与新版分别在各自独立的 /private/tmp 沙箱（SILVICS_DB、SILVICS_VAULT、SILVICS_NO_SYNC=1、WKWebsiteDataStore.nonPersistent）运行，不共享会话、不写真实库、vault、UserDefaults；副本 bundle id com.silvics.app.run123base / run123new |
| 缓存版本 | 不适用（macOS 原生应用） |
| 验收人 | agent |
| 目标版本 | 2026.53.2（未发版；主线年周编号规则，当前 tag v2026.53.1 同周 minor+1） |
| 测试版本 | 合并前全量 2301 条全绿：2d675c4（full-tests-final.xcresult）；合并 cabcdda 后局部 234 条全绿：a61a22b（merge115-tests-final.xcresult，13 个受主线影响的剪藏交叉测试类） |

## 结论

通过 8 项，不通过 0 项，待确认 0 项，未覆盖 7 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 正常正文检查页：旧版与新版对照（默认折叠 + 字数段落统计） | 检查剪藏页新增「正文预览」：正常正文默认折叠，显示「字数 · 段数」和「展开正文」；旧版（0864c25）没有正文预览与质量提示，正文长度只混在来源行里 | 通过 | `artifacts/01-正常正文-旧版与新版.png` |
| 02 | 网址失败态：保留原网址 + 重试 + 改用粘贴补充（旧版只有错误文案） | 网址抓取失败时保留已填网址与输入；错误下方提供「重试」与「改用粘贴补充」；旧版 0864c25 只有一行错误文案，没有重试/补充入口 | 通过 | `artifacts/02-网址失败态-旧版与新版.png` |
| 03 | 用户样例 X 帖（隔离无登录态实测）：旧版取不到正文 vs 新版抽到 2599 字 · 18 段 | 旧版（0864c25）与新版（集成）分别在各自独立的隔离沙箱（各自 SILVICS_DB / SILVICS_VAULT / SILVICS_NO_SYNC=1、WKWebsiteDataStore.nonPersistent、均无登录态）打开同一 URL https://x.com/noahatwhere/status/2138227345550901429：旧版提示「没有取到正文，请改用粘贴正文」；新版进入检查剪藏，预览统计为 2599 字 · 18 段，可见真实首段「在知乎上看到一个非常不错的帖子…」。本截图只核对真实开头与字数/段落统计，真实末段未核对（见未覆盖） | 通过 | `artifacts/03-实际样例X-无登录隔离-旧版与新版.png` |
| 04 | 四类内容质量状态矩阵：短帖 / 正常 / 疑似截断 / 仅摘要 | 短帖不弹截断或登录墙警告；正常正文默认折叠；疑似截断与仅摘要默认展开、带警示图标与「已跳过自动整理」文案、自动整理只留「保存当前内容」，且不使用「已完整」说法 | 通过 | `artifacts/04-质量状态矩阵-短帖-正常-截断-摘要.png` |
| 05 | 错误后改用粘贴补充：保留原网址与已填内容，可显式断开 | 从失败态明确点「改用粘贴补充」才把原网址记在粘贴正文上：提示「正在补充这个网址的正文：<原网址>。保存时仍会记在这个网址下。」，并提供「改为手动粘贴（不关联网址）」；标题与正文输入框保留 | 通过 | `artifacts/05-错误恢复与粘贴补充保留来源.png` |
| 06 | 既有 PDF 文件导入与扫描件兜底回归 | 有文字层的 PDF（250 字）仍进入检查剪藏预览，标题取文档属性、不伪造原页快照；无文字层/扫描件按既有文案提示手动粘贴 | 通过 | `artifacts/06-PDF导入与快照回归.png` |
| 07 | 窄窗 900x600 + 长文（18 段）展开预览：内容区滚动、底栏固定 | 900x600 最小窗口下打开检查剪藏，长正文展开后在外层内容区滚动，底栏「返回 / 保存当前内容」始终留在窗口内不被挤出 | 通过 | `artifacts/07-窄窗900x600长文展开.png` |
| 08 | 新建剪藏输入态回归：网址/粘贴正文分段与入口不变 | 网址/粘贴正文分段、网页地址占位、从剪贴板读取、选择文件…、拖入提示、底栏取消/抓取并整理（禁用）与旧版一致 | 通过 | `artifacts/08-输入态-旧版与新版.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 检查剪藏页正文可见性与质量提示（旧版 vs 新版） | 检查剪藏页在标题下方展示正文预览：正常正文与已验证短帖默认折叠（显示字数·段数与展开正文）；疑似截断与仅摘要默认展开并提示已跳过自动整理 | 已修复：旧版 0864c25 没有正文预览与质量提示；新版按设计实现，字数统计与段落统计正确（142 字·4 段 / 28 字·1 段 / 565 字·18 段 / 29 字·1 段） | 已修复 | `artifacts/01-正常正文-旧版与新版.png` |
| 失败态恢复与粘贴补充保留原网址 | 网址失败保留原网址与已填输入，错误下方给重试与改用粘贴补充；粘贴补充明确提示原网址并允许断开 | 已修复：旧版失败态只有一行错误文案且没有重试/补充入口；新版显示原网址 + 错误 + 重试/改用粘贴补充，补充态固定原网址并可改为手动粘贴 | 已修复 | `artifacts/02-网址失败态-旧版与新版.png` |
| 实际 X 样例（无登录隔离） | 样例 https://x.com/noahatwhere/status/2138227345550901429 目标帖正文 2599 字 18 段，从「在知乎上看到」到「数学界最常见的工作模式。」 | 已修复：旧版与新版各自在独立隔离无登录态环境实测同一 URL（不共享沙箱/会话）；旧版只给出「没有取到正文，请改用粘贴正文」，新版抽到 2599 字 · 18 段，可见真实首段「在知乎上看到一个非常不错的帖子…」；真实末段「数学界最常见的工作模式。」未在真实页面上核对（折叠预览未滚动，见未覆盖） | 已修复 | `artifacts/03-实际样例X-无登录隔离-旧版与新版.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 展开态正文尾部（第 18 段与「数学界最常见的工作模式。」）截图 | SILVICS_CAPTURE 把窗口画成 PNG，不合成滚动手势。模拟文章 5 段样本（ClipSiteExtractionTests）只证明模拟首尾并能断言「数学界最常见的工作模式。」；真实 X 样例截图（03）只核对真实开头、2599 字与 18 段统计，真实末段未在真实页面上核对。展开/折叠与字数段落统计另由 ClipSitePreviewTests 覆盖 |
| 取消关闭/返回输入态时真正中止在跑抓取、旧请求不写 warnings | 取证通道不点击 footer 按钮也不定格在跑状态；由新增 ClipIngestCancellationTests（4 条：取消即停、重开取消旧任务、取消不连带取消保存、取消后不再探测静态页）与 ClipSiteCaptureTests 的取消传播用例覆盖，并在旧行为（仅代次作废）上验证会红 |
| 重试 / 改用粘贴补充 / 改为手动粘贴 / 展开正文 等按钮点击回路 | 取证通道不合成鼠标点击；按钮存在性与规则由 02/04/05 截图与 ClipSitePreviewTests（19 条）覆盖 |
| 原页快照查看与补抓原版面板、已有快照剪藏界面 | issue #123 未改快照保存/查看逻辑；本次由全量测试（ClipSnapshotCaptureTests / ClipSnapshotHTMLTests / ClipSnapshotStoreTests / ClipWiringTests）与实际样例中「原版快照有 1 个资源没拿到」提示验证抓取快照路径，不单独截查看面板 |
| 微信公众号 / 知乎的真实网络页面 | 遵守不碰真实账号与登录墙、并按网络限流只对 X 样例实测一次：微信与知乎仅用固定样本与本机回环 WKWebView 模拟页（ClipSiteExtractionTests + ClipSiteCaptureTests 共 43 条）验证，未访问真实站点 |
| 深色与其它主题、真实模型调用 | 只验默认主题（苔绿浅色）；未配置模型，截图显示「未配置模型，正文先保存」，不触发任何真实模型请求 |
| 合并 cabcdda（主线 issue-115）后的全量测试 | 全量 2301 条全绿记录对应合并前的 2d675c4（/private/tmp/silvics-run.Nkjj6ER1/full-tests-final.xcresult，2301 passed / 0 failed / 0 skipped）；合入 cabcdda 并解决 NewClipSheet 冲突后，按主审要求只重跑受主线影响的剪藏交叉路径 13 个测试类共 234 条（a61a22b，merge115-tests-final.xcresult，234 passed / 0 failed / 0 skipped），合并后未重跑全量 |

## 复现命令

```bash
RUN=/private/tmp/silvics-run.Nkjj6ER1；源码：git archive HEAD project.yml Sources Tests scripts | tar -x -C $RUN/src（复用已有的 build/SourcePackages），xcodegen generate
cd $RUN/src && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath $RUN/build/DerivedData -clonedSourcePackagesDirPath $RUN/build/SourcePackages SYMROOT=$RUN/build/Build/Products OBJROOT=$RUN/build/Build/Intermediates.noindex BUILD_DIR=$RUN/build/Build/Products DSTROOT=$RUN/build/dst SHARED_PRECOMPS_DIR=$RUN/build/Build/Intermediates.noindex/PrecompiledHeaders CODE_SIGNING_ALLOWED=NO test  # 合并前（2d675c4）：Executed 2301 tests, with 0 failures；日志/结果包 $RUN/full-tests-final.xcresult
取证：复制 $RUN/build/Build/Products/Debug/Silvics.app → $RUN/app-copy/Silvics-new-123.app（baseline 构建另存 $RUN/basebuild），改 CFBundleName/Executable/Identifier 并 codesign --force --deep --sign -；每场景独立 /private/tmp 沙箱 + SILVICS_NO_SYNC=1 + SILVICS_SHOW=new-clip + SILVICS_CLIP_STATE=<状态> + SILVICS_CAPTURE=<png> + SILVICS_CAPTURE_DELAY=4，按自身 pid 结束；脚本见 $RUN/shots/run-scenes.sh
合并后（a61a22b）：cd $RUN/src && xcodebuild ... -only-testing:SilvicsTests/Issue115ClipImageTests -only-testing:SilvicsTests/Issue115ReaderTests -only-testing:SilvicsTests/ClipWiringTests -only-testing:SilvicsTests/ClipSiteCaptureTests -only-testing:SilvicsTests/ClipSitePreviewTests -only-testing:SilvicsTests/ClipIngestCancellationTests -only-testing:SilvicsTests/ClipSiteExtractionTests -only-testing:SilvicsTests/ClipPasteNewlineTests -only-testing:SilvicsTests/ClipMarkdownTests -only-testing:SilvicsTests/ClipExtractorTests -only-testing:SilvicsTests/ClipExtractorEnhancementTests -only-testing:SilvicsTests/ClipSnapshotHTMLTests -only-testing:SilvicsTests/ClipSnapshotStoreTests test  # Executed 234 tests, with 0 failures；结果包 $RUN/merge115-tests-final.xcresult
```

## 证据图

### 01 正常正文检查页：旧版与新版对照（默认折叠 + 字数段落统计）

<img src="artifacts/01-正常正文-旧版与新版.png" alt="01-正常正文检查页旧版与新版对照默认折叠--字数段落统计" width="720">

[原图](artifacts/01-正常正文-旧版与新版.png) · 通过 · 判据 检查剪藏页新增「正文预览」：正常正文默认折叠，显示「字数 · 段数」和「展开正文」；旧版（0864c25）没有正文预览与质量提示，正文长度只混在来源行里

修复前（0864c25） / 修复后（集成）

### 02 网址失败态：保留原网址 + 重试 + 改用粘贴补充（旧版只有错误文案）

<img src="artifacts/02-网址失败态-旧版与新版.png" alt="02-网址失败态保留原网址--重试--改用粘贴补充旧版只有错误文案" width="720">

[原图](artifacts/02-网址失败态-旧版与新版.png) · 通过 · 判据 网址抓取失败时保留已填网址与输入；错误下方提供「重试」与「改用粘贴补充」；旧版 0864c25 只有一行错误文案，没有重试/补充入口

修复前（0864c25） / 修复后（集成）

### 03 用户样例 X 帖（隔离无登录态实测）：旧版取不到正文 vs 新版抽到 2599 字 · 18 段

<img src="artifacts/03-实际样例X-无登录隔离-旧版与新版.png" alt="03-用户样例-X-帖隔离无登录态实测旧版取不到正文-vs-新版抽到-2599-字--18-段" width="720">

[原图](artifacts/03-实际样例X-无登录隔离-旧版与新版.png) · 通过 · 判据 旧版（0864c25）与新版（集成）分别在各自独立的隔离沙箱（各自 SILVICS_DB / SILVICS_VAULT / SILVICS_NO_SYNC=1、WKWebsiteDataStore.nonPersistent、均无登录态）打开同一 URL https://x.com/noahatwhere/status/2138227345550901429：旧版提示「没有取到正文，请改用粘贴正文」；新版进入检查剪藏，预览统计为 2599 字 · 18 段，可见真实首段「在知乎上看到一个非常不错的帖子…」。本截图只核对真实开头与字数/段落统计，真实末段未核对（见未覆盖）

修复前（0864c25，隔离无登录态） / 修复后（集成，隔离无登录态）

### 04 四类内容质量状态矩阵：短帖 / 正常 / 疑似截断 / 仅摘要

<img src="artifacts/04-质量状态矩阵-短帖-正常-截断-摘要.png" alt="04-四类内容质量状态矩阵短帖-正常-疑似截断-仅摘要" width="640">

[原图](artifacts/04-质量状态矩阵-短帖-正常-截断-摘要.png) · 通过 · 判据 短帖不弹截断或登录墙警告；正常正文默认折叠；疑似截断与仅摘要默认展开、带警示图标与「已跳过自动整理」文案、自动整理只留「保存当前内容」，且不使用「已完整」说法

状态矩阵 已验证短帖（verifiedShort，不误警） / 正常正文（normal，默认折叠） / 疑似截断（suspectedTruncation，默认展开+提示） / 仅摘要（summaryOnly，默认展开+提示）

### 05 错误后改用粘贴补充：保留原网址与已填内容，可显式断开

<img src="artifacts/05-错误恢复与粘贴补充保留来源.png" alt="05-错误后改用粘贴补充保留原网址与已填内容可显式断开" width="720">

[原图](artifacts/05-错误恢复与粘贴补充保留来源.png) · 通过 · 判据 从失败态明确点「改用粘贴补充」才把原网址记在粘贴正文上：提示「正在补充这个网址的正文：<原网址>。保存时仍会记在这个网址下。」，并提供「改为手动粘贴（不关联网址）」；标题与正文输入框保留

状态矩阵 网址失败：保留原网址 + 重试 / 改用粘贴补充 / 改用粘贴补充：固定原网址 + 改为手动粘贴（不关联网址）

### 06 既有 PDF 文件导入与扫描件兜底回归

<img src="artifacts/06-PDF导入与快照回归.png" alt="06-既有-PDF-文件导入与扫描件兜底回归" width="720">

[原图](artifacts/06-PDF导入与快照回归.png) · 通过 · 判据 有文字层的 PDF（250 字）仍进入检查剪藏预览，标题取文档属性、不伪造原页快照；无文字层/扫描件按既有文案提示手动粘贴

状态矩阵 PDF 文字层导入 → 检查剪藏预览 / 扫描件 / 无文字层 PDF → 错误并引导粘贴

### 07 窄窗 900x600 + 长文（18 段）展开预览：内容区滚动、底栏固定

<img src="artifacts/07-窄窗900x600长文展开.png" alt="07-窄窗-900x600--长文18-段展开预览内容区滚动底栏固定" width="720">

[原图](artifacts/07-窄窗900x600长文展开.png) · 通过 · 判据 900x600 最小窗口下打开检查剪藏，长正文展开后在外层内容区滚动，底栏「返回 / 保存当前内容」始终留在窗口内不被挤出

状态矩阵 900x600 主窗口（最小窗口） / 同一场景的检查剪藏面板（18 段长文展开）

### 08 新建剪藏输入态回归：网址/粘贴正文分段与入口不变

<img src="artifacts/08-输入态-旧版与新版.png" alt="08-新建剪藏输入态回归网址-粘贴正文分段与入口不变" width="720">

[原图](artifacts/08-输入态-旧版与新版.png) · 通过 · 判据 网址/粘贴正文分段、网页地址占位、从剪贴板读取、选择文件…、拖入提示、底栏取消/抓取并整理（禁用）与旧版一致

修复前（0864c25） / 修复后（集成）

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-正常正文-旧版与新版.png` | 修复前（0864c25） / 修复后（集成） | — |
| `artifacts/02-网址失败态-旧版与新版.png` | 修复前（0864c25） / 修复后（集成） | — |
| `artifacts/03-实际样例X-无登录隔离-旧版与新版.png` | 修复前（0864c25，隔离无登录态） / 修复后（集成，隔离无登录态） | — |
| `artifacts/04-质量状态矩阵-短帖-正常-截断-摘要.png` | 状态矩阵 已验证短帖（verifiedShort，不误警） / 正常正文（normal，默认折叠） / 疑似截断（suspectedTruncation，默认展开+提示） / 仅摘要（summaryOnly，默认展开+提示） | — |
| `artifacts/05-错误恢复与粘贴补充保留来源.png` | 状态矩阵 网址失败：保留原网址 + 重试 / 改用粘贴补充 / 改用粘贴补充：固定原网址 + 改为手动粘贴（不关联网址） | — |
| `artifacts/06-PDF导入与快照回归.png` | 状态矩阵 PDF 文字层导入 → 检查剪藏预览 / 扫描件 / 无文字层 PDF → 错误并引导粘贴 | — |
| `artifacts/07-窄窗900x600长文展开.png` | 状态矩阵 900x600 主窗口（最小窗口） / 同一场景的检查剪藏面板（18 段长文展开） | — |
| `artifacts/08-输入态-旧版与新版.png` | 修复前（0864c25） / 修复后（集成） | — |

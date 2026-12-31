# Silvics · feat/issue-123-integration 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 发布提交 5aff0b3（chore(release): 2026.53.2，tag v2026.53.2 → 5aff0b3，父提交 7de6670）；最终验收 HEAD e226cb5（代码 4ac21e1，前轮 e07cbbb）；全量测试在 e226cb5 源码上跑，其后只提交：本报告文档（7de6670）与版本号提交（5aff0b3，只改 project.yml 的 CFBundleShortVersionString / CFBundleVersion），无代码改动；截图与早先测试采集于 2d675c4，后续合入 cabcdda 与两轮修复未重跑 UI 取证（同一 NewClipSheet 预览与文案；后续改动只涉及剪贴板隔离/测试自动保存接线、微信样本容器与站点抽取判定） |
| 验收时间 | 2026-12-31 14:35 CST（报告校正 15:2x；评审返工 e07cbbb 记录 16:5x；本轮 P2 修复 4ac21e1 记录 17:4x CST；最终验收与合入前全量 17:36–17:47 CST，最终记录 17:50 CST；三轮均未重跑 UI 取证） |
| 环境 | macOS 27 / Xcode 27.2 / 默认主题（苔绿浅色）/ 窗口 900x600 与 1280x800 @2x |
| 数据 | DEBUG 固定样本（NewClipSheet SILVICS_CLIP_STATE）与隔离无登录态的实际 X 样例；旧版与新版分别在各自独立的 /private/tmp 沙箱（SILVICS_DB、SILVICS_VAULT、SILVICS_NO_SYNC=1、WKWebsiteDataStore.nonPersistent）运行，不共享会话、不写真实库、vault、UserDefaults；副本 bundle id com.silvics.app.run123base / run123new |
| 缓存版本 | 不适用（macOS 原生应用） |
| 验收人 | agent |
| 目标版本 | 2026.53.2（已发布 2026-12-31T10:20:03Z；tag v2026.53.2 → 5aff0b3；GitHub Release https://github.com/pipi32167/Silvics/releases/tag/v2026.53.2；构建号 484；主线年周编号规则，上一版 v2026.53.1 同周 minor+1） |
| 测试版本 | 合并前全量 2301 条全绿：2d675c4（$RUN/full-tests-final.xcresult）；合并 cabcdda 后局部 234 条全绿：a61a22b（merge115-tests-final.xcresult，13 个受主线影响的剪藏交叉测试类）；评审返工 e07cbbb：聚焦 56 条全绿（green-f1f5-focused.xcresult），同一批 13 类 246 条全绿（green-f1f5-clips.xcresult），新用例在旧 e793227 源码上红测 14 个方法 / 25 条断言失败（red-f1f5-final.xcresult，failedTests=14）；本轮 P2 修复 4ac21e1：聚焦 65 条全绿（green-p2b.xcresult：ClipSiteExtractionTests 29 + ClipSiteCaptureTests 35 + Issue115ReaderTests 1），9 条新用例里的 7 个方法在 6611a8d 源码上红（red-p2b.xcresult，failedTests=7 / 11 条断言失败）；两轮后均未重跑全量；本轮另跑四类 109 条（ClipSiteExtractionTests + ClipSiteCaptureTests + Issue115ReaderTests + Issue115ClipImageTests）：green-p2-wide2.xcresult 109 passed / 0 failed 全绿；同命令首次 green-p2-wide.xcresult 为 108 过 1 败 —— Issue115ReaderTests/testPastedPlainTextKeepsNewlinesAndReopens 等 6 s 自动保存超时，单跑即过（zz-paste-single2.log，4.5 s），是这条用例的偶发超时，与本轮改动无调用关系；最终合入前全量（e226cb5，代码 4ac21e1，pi_ios_xcodebuild macOS Debug）：Executed 2398 tests, with 0 failures (0 unexpected) in 658.854 (659.495) seconds，退出码 0，2398 passed / 0 failed / 0 skipped（17:36–17:47 CST；xcresult $RUN/full-tests-e226cb5.xcresult，摘要 $RUN/logs/full-tests-e226cb5-summary.json；已归档保留在 /Volumes/WD_BLACK_2T/tmp/reports/Silvics-issue-123-integration/evidence/）；测试后 ~/.local/bin/xctest-cache-clean.sh -y --kill-orphans 退出 0 |
| 本轮说明 | 最终验收与发布：在 e226cb5（代码 4ac21e1）上按内置盘路径与显式构建变量跑一次全量宿主测试，2398 条全绿；之后提交本报告文档（7de6670）并合入 main，再由 scripts/release.sh 2026.53.2 --skip-tests 在 /private/tmp 的一次性干净 clone 里完成版本号写入、xcodegen、Release 构建（arm64）、ad-hoc 签名、DMG 打包与校验、commit 5aff0b3、annotated tag v2026.53.2、push origin main + tag、gh release create 并上传 DMG 与 install.sh。跳过重复全量测试的原因：7de6670 → 5aff0b3 只改 project.yml 的版本号，代码与已跑过 2398 条全绿的 e226cb5/4ac21e1 逐字节相同（git diff 7de6670..5aff0b3 只有 project.yml 两行）。发版未重拍 UI 截图，未改代码。发版前仍待：真实公开 X /i/article/<id> 与真实公众号页面各采样一次（见未覆盖）。 |
| 发布 | Silvics 2026.53.2 已发布：main 5aff0b3（ff 自 7de6670），tag v2026.53.2（annotated → 5aff0b3），Release https://github.com/pipi32167/Silvics/releases/tag/v2026.53.2（Draft=false / Prerelease=false）；资产 2 个：Silvics-2026.53.2.dmg 8113299 字节（sha256 d54400242f0ef6bb4553ae1ed2753bd15228b00941cfa9272304b8a7a3b6b7d7，与 release notes 里 sha256 一致；已下载回来比对、hdiutil verify 通过、挂载核对 Info.plist 2026.53.2/484 与 codesign --verify --strict adhoc 通过）、install.sh 19056 字节（bash -n 通过）；一行安装 curl -fsSL https://github.com/pipi32167/Silvics/releases/download/v2026.53.2/install.sh | bash；版本号只由 scripts/release.sh 写入 project.yml，本报告与 tag 指向的 5aff0b3 除打包版本号外无代码差异 |

## 结论

通过 7 项，不通过 0 项，待确认 0 项，未覆盖 10 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 正常正文检查页：旧版与新版对照（默认折叠 + 字数段落统计） | 检查剪藏页新增「正文预览」：正常正文默认折叠，显示「字数 · 段数」和「展开正文」；旧版（0864c25）没有正文预览与质量提示，正文长度只混在来源行里 | 通过 | `artifacts/01-正常正文-旧版与新版.png` |
| 02 | 网址失败态：保留原网址 + 重试 + 改用粘贴补充（旧版只有错误文案） | 网址抓取失败时保留已填网址与输入；错误下方提供「重试」与「改用粘贴补充」；旧版 0864c25 只有一行错误文案，没有重试/补充入口 | 通过 | `artifacts/02-网址失败态-旧版与新版.png` |
| 03 | 用户样例 X 帖（隔离无登录态实测）：旧版取不到正文 vs 新版抽到 2599 字 · 18 段 | 旧版（0864c25）与新版（集成）分别在各自独立的隔离沙箱（各自 SILVICS_DB / SILVICS_VAULT / SILVICS_NO_SYNC=1、WKWebsiteDataStore.nonPersistent、均无登录态）打开同一 URL https://x.com/noahatwhere/status/2138227345550901429：旧版提示「没有取到正文，请改用粘贴正文」；新版进入检查剪藏，预览统计为 2599 字 · 18 段，可见真实首段「在知乎上看到一个非常不错的帖子…」。本截图只核对真实开头与字数/段落统计，真实末段未核对（见未覆盖） | 通过 | `artifacts/03-实际样例X-无登录隔离-旧版与新版.png` |
| 04 | 四类内容质量状态矩阵：短帖 / 正常 / 疑似截断 / 仅摘要 | 短帖不弹截断或登录墙警告；正常正文默认折叠；疑似截断与仅摘要默认展开、带警示图标与「已跳过自动整理」文案、自动整理只留「保存当前内容」，且不使用「已完整」说法 | 通过 | `artifacts/04-质量状态矩阵-短帖-正常-截断-摘要.png` |
| 05 | 错误后改用粘贴补充：保留原网址与已填内容，可显式断开 | 从失败态明确点「改用粘贴补充」才把原网址记在粘贴正文上：提示「正在补充这个网址的正文：<原网址>。保存时仍会记在这个网址下。」，并提供「改为手动粘贴（不关联网址）」；标题与正文输入框保留 | 通过 | `artifacts/05-错误恢复与粘贴补充保留来源.png` |
| 06 | 既有 PDF 文件导入与扫描件兜底回归 | 有文字层的 PDF（250 字）仍进入检查剪藏预览，标题取文档属性、不伪造原页快照；无文字层/扫描件按既有文案提示手动粘贴 | 通过 | `artifacts/06-PDF导入与快照回归.png` |
| 07 | 窄窗 900x600 + 长文（18 段）展开预览：内容区滚动、底栏固定 | 900x600 最小窗口下打开检查剪藏，长正文展开后在外层内容区滚动，底栏「返回 / 保存当前内容」始终留在窗口内不被挤出 | 受限（未覆盖同框） | `artifacts/07-窄窗900x600长文展开.png` |
| 08 | 新建剪藏输入态回归：网址/粘贴正文分段与入口不变 | 网址/粘贴正文分段、网页地址占位、从剪贴板读取、选择文件…、拖入提示、底栏取消/抓取并整理（禁用）与旧版一致 | 通过 | `artifacts/08-输入态-旧版与新版.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 检查剪藏页正文可见性与质量提示（旧版 vs 新版） | 检查剪藏页在标题下方展示正文预览：正常正文与已验证短帖默认折叠（显示字数·段数与展开正文）；疑似截断与仅摘要默认展开并提示已跳过自动整理 | 已修复：旧版 0864c25 没有正文预览与质量提示；新版按设计实现，字数统计与段落统计正确（142 字·4 段 / 28 字·1 段 / 565 字·18 段 / 29 字·1 段） | 已修复 | `artifacts/01-正常正文-旧版与新版.png` |
| 失败态恢复与粘贴补充保留原网址 | 网址失败保留原网址与已填输入，错误下方给重试与改用粘贴补充；粘贴补充明确提示原网址并允许断开 | 已修复：旧版失败态只有一行错误文案且没有重试/补充入口；新版显示原网址 + 错误 + 重试/改用粘贴补充，补充态固定原网址并可改为手动粘贴 | 已修复 | `artifacts/02-网址失败态-旧版与新版.png` |
| 实际 X 样例（无登录隔离） | 样例 https://x.com/noahatwhere/status/2138227345550901429 目标帖正文 2599 字 18 段，从「在知乎上看到」到「数学界最常见的工作模式。」 | 已修复：旧版与新版各自在独立隔离无登录态环境实测同一 URL（不共享沙箱/会话）；旧版只给出「没有取到正文，请改用粘贴正文」，新版抽到 2599 字 · 18 段，可见真实首段「在知乎上看到一个非常不错的帖子…」；真实末段「数学界最常见的工作模式。」未在真实页面上核对（折叠预览未滚动，见未覆盖） | 已修复 | `artifacts/03-实际样例X-无登录隔离-旧版与新版.png` |
| 既有主线测试样本 `Tests/SilvicsTests/Issue115ClipImageTests.swift` | 主线合入样本原样通过 | 合入 cabcdda 时为满足 issue #123「微信页必须核验 `js_content`」规则，只给主线既有测试 `testExtractorKeepsWeChatLazyImageWhenSrcIsPlaceholder` 的样本补 `<div id="js_content">` 容器；原有「`src` 是占位、真实地址在 `data-src`」断言未放宽，随后该用例通过（记录见 $RUN/logs/merge115-notes.md 与 $RUN/merge115-clipimage.xcresult，该证据在报告目录外，故证据列显示缺） | 已修正测试样本（理由见左） | 缺 |
| 07 窄窗证据 | 900x600 最小主窗下检查剪藏面板长文展开，内容区滚动、底栏固定 | 现有 07 图左半是 900x600 空主窗（「选一篇剪藏，或按 ⌘V 收一篇」），右半是同一场景的独立检查剪藏面板（620 宽）；没有「最小主窗 + 面板同框」画面，不能把单面板图写成已证明最小主窗同框 | 受限（未覆盖同框） | `artifacts/07-窄窗900x600长文展开.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 展开态正文尾部（第 18 段与「数学界最常见的工作模式。」）截图 | SILVICS_CAPTURE 把窗口画成 PNG，不合成滚动手势。模拟文章 5 段样本（ClipSiteExtractionTests）只证明模拟首尾并能断言「数学界最常见的工作模式。」；真实 X 样例截图（03）只核对真实开头、2599 字与 18 段统计，真实末段未在真实页面上核对。展开/折叠与字数段落统计另由 ClipSitePreviewTests 覆盖 |
| 取消关闭/返回输入态时真正中止在跑抓取、旧请求不写 warnings | 取证通道不点击 footer 按钮也不定格在跑状态；由新增 ClipIngestCancellationTests（4 条：取消即停、重开取消旧任务、取消不连带取消保存、取消后不再探测静态页）与 ClipSiteCaptureTests 的取消传播用例覆盖，并在旧行为（仅代次作废）上验证会红 |
| 重试 / 改用粘贴补充 / 改为手动粘贴 / 展开正文 等按钮点击回路 | 取证通道不合成鼠标点击；按钮存在性与规则由 02/04/05 截图与 ClipSitePreviewTests（19 条）覆盖 |
| 原页快照查看与补抓原版面板、已有快照剪藏界面 | issue #123 未改快照保存/查看逻辑；本次由全量测试（ClipSnapshotCaptureTests / ClipSnapshotHTMLTests / ClipSnapshotStoreTests / ClipWiringTests）与实际样例中「原版快照有 1 个资源没拿到」提示验证抓取快照路径，不单独截查看面板 |
| 微信公众号 / 知乎的真实网络页面 | 遵守不碰真实账号与登录墙、并按网络限流只对 X 样例实测一次：微信与知乎仅用固定样本与本机回环 WKWebView 模拟页验证，未访问真实站点；clip 站点两类用例本轮 P2 后共 64 条（ClipSiteExtractionTests 29 + ClipSiteCaptureTests 35，全部是固定样本或本机回环页面） |
| 深色与其它主题、真实模型调用 | 只验默认主题（苔绿浅色）；未配置模型，截图显示「未配置模型，正文先保存」，不触发任何真实模型请求 |
| 07 窄窗图缺「900x600 最小主窗 + 检查剪藏面板同框」证据 | `artifacts/07-窄窗900x600长文展开.png` 左半是 900x600 空主窗、右半是单独面板（620 宽）；在不动 UI/不伪装的前提下，本次没有补到主窗与面板同框的真实截图。该图只能证明独立面板在 18 段展开时底栏留在面板内；最小主窗与面板同框下底栏不被挤出仍记为受限/未覆盖。面板自身 620 宽在 900x600 窗口下的滚动与底栏布局由 `ClipSheetState`/`ClipSitePreviewTests` 与本图部分支持，不当作同框证据 |
| 评审返工与本轮 P2 修复后的 UI 截图重采 | 截图证据采集于 2d675c4；e07cbbb 只改站点抽取判定、剪贴板隔离与测试，本轮 4ac21e1 只改站点证据范围与测试，均不改 NewClipSheet 文案与视觉，但两轮都没有重拍 UI 截图。现有 01–08 图只证明 2d675c4 的界面状态，不宣称覆盖返工后的界面重采；返工影响由聚焦测试覆盖（e07cbbb 56 条、本轮 65 条，见元信息）；最终全量 2398 条测试（e226cb5）不含 UI 截图重采 |
| X 长文登录墙与微信公众号异常页的真实页面样本（P2-2 / P2-3） | 本轮未访问真实站点。P2-2 把 X 登录/拦截证据限定在正文区域（去掉 nav/header/footer 与 navigation/banner/contentinfo 外壳，HTMLTree 解析已丢弃脚本）、P2-3 把微信错误壳词表改到解析树里壳自身的可见文字，两者都只按固定样本与本机回环 WKWebView 页面验证（red-p2b.xcresult / green-p2b.xcresult）。真实公开 X `/i/article/<id>` 页面（无登录）与真实公众号长文/验证页各采样一次仍待发版前完成；在此之前不宣称真实页面已覆盖，也不排除 X 的非语义侧栏登录文案仍需继续收紧 |
| X 长文无任何文章 ID 证据时的回落行为（P2-5，保留的设计选择） | P2-5 本轮特意保留：页面里没有任何目标文章 ID 证据时，`extractXArticle` 仍按 longform 优先 / 最长容器回落选，若页面只有一条长回复，它仍可能被当作 X 长文保存。`ClipSiteExtractor` 类注释「找不到就抛出错误，绝不拿同页其它内容替代」在无任何 ID 证据时并不严格成立；现有 F1 用例只锁带 other 证据的分支，未加测试锁这条回落，作为已知风险记录，未在轮内另加功能或改动判定口径 |

## 复现命令

```bash
RUN=/private/tmp/silvics-run.Nkjj6ER1；源码：git archive HEAD project.yml Sources Tests scripts | tar -x -C $RUN/src（复用已有的 build/SourcePackages），xcodegen generate
cd $RUN/src && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath $RUN/build/DerivedData -clonedSourcePackagesDirPath $RUN/build/SourcePackages SYMROOT=$RUN/build/Build/Products OBJROOT=$RUN/build/Build/Intermediates.noindex BUILD_DIR=$RUN/build/Build/Products DSTROOT=$RUN/build/dst SHARED_PRECOMPS_DIR=$RUN/build/Build/Intermediates.noindex/PrecompiledHeaders CODE_SIGNING_ALLOWED=NO test  # 合并前（2d675c4）：Executed 2301 tests, with 0 failures；日志/结果包 $RUN/full-tests-final.xcresult
取证：复制 $RUN/build/Build/Products/Debug/Silvics.app → $RUN/app-copy/Silvics-new-123.app（baseline 构建另存 $RUN/basebuild），改 CFBundleName/Executable/Identifier 并 codesign --force --deep --sign -；每场景独立 /private/tmp 沙箱 + SILVICS_NO_SYNC=1 + SILVICS_SHOW=new-clip + SILVICS_CLIP_STATE=<状态> + SILVICS_CAPTURE=<png> + SILVICS_CAPTURE_DELAY=4，按自身 pid 结束；脚本见 $RUN/shots/run-scenes.sh
合并后（a61a22b）：cd $RUN/src && xcodebuild ... -only-testing:SilvicsTests/Issue115ClipImageTests -only-testing:SilvicsTests/Issue115ReaderTests -only-testing:SilvicsTests/ClipWiringTests -only-testing:SilvicsTests/ClipSiteCaptureTests -only-testing:SilvicsTests/ClipSitePreviewTests -only-testing:SilvicsTests/ClipIngestCancellationTests -only-testing:SilvicsTests/ClipSiteExtractionTests -only-testing:SilvicsTests/ClipPasteNewlineTests -only-testing:SilvicsTests/ClipMarkdownTests -only-testing:SilvicsTests/ClipExtractorTests -only-testing:SilvicsTests/ClipExtractorEnhancementTests -only-testing:SilvicsTests/ClipSnapshotHTMLTests -only-testing:SilvicsTests/ClipSnapshotStoreTests test  # Executed 234 tests, with 0 failures；结果包 $RUN/merge115-tests-final.xcresult
评审返工（e07cbbb，源码同步到 $RUN/src，串行复用同一 DerivedData / SourcePackages）：先以 e793227 旧源码 + 新用例跑红（-only-testing:SilvicsTests/ClipSiteExtractionTests -only-testing:SilvicsTests/ClipSiteCaptureTests -only-testing:SilvicsTests/Issue115ReaderTests/testNewClipSheetSkipsSystemPasteboardInTestsAndCapture）→ Executed 56 tests, with 25 failures (1 unexpected)，即 14 个测试方法失败 / 25 条断言失败（$RUN/red-f1f5-final.xcresult，failedTests=14；$RUN/logs/red-f1f5-final.log）；恢复 e07cbbb 源码后同命令绿灯 56/0（$RUN/green-f1f5-focused.xcresult），再跑 13 个剪藏交叉测试类 Executed 246 tests, with 0 failures（$RUN/green-f1f5-clips.xcresult）；日志见 $RUN/logs/green-f1f5-focused.log、green-f1f5-clips.log；测试后 xctest-cache-clean.sh -y --kill-orphans 退出 0（$RUN/logs/xctest-cache-clean-f1f5.log）
本轮 P2 红测（6611a8d 旧源码 + 新用例）：cd $RUN/src && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath $RUN/build/DerivedData -clonedSourcePackagesDirPath $RUN/build/SourcePackages SYMROOT=$RUN/build/Build/Products OBJROOT=$RUN/build/Build/Intermediates.noindex BUILD_DIR=$RUN/build/Build/Products DSTROOT=$RUN/build/dst SHARED_PRECOMPS_DIR=$RUN/build/Build/Intermediates.noindex/PrecompiledHeaders CODE_SIGNING_ALLOWED=NO -only-testing:SilvicsTests/ClipSiteExtractionTests -only-testing:SilvicsTests/ClipSiteCaptureTests -only-testing:SilvicsTests/Issue115ReaderTests/testNewClipSheetSkipsSystemPasteboardInTestsAndCapture test  # Executed 65 tests, with 11 failures (2 unexpected)；结果包 $RUN/red-p2b.xcresult、日志 $RUN/logs/red-p2b.log
本轮 P2 修后绿灯（4ac21e1）：同命令 → Executed 65 tests, with 0 failures；结果包 $RUN/green-p2b.xcresult、日志 $RUN/logs/green-p2b.log；测试后 ~/.local/bin/xctest-cache-clean.sh -y --kill-orphans 退出 0（$RUN/logs/xctest-cache-clean-p2.log）
最终合入前全量（e226cb5，代码 4ac21e1，pi_ios_xcodebuild macOS Debug）：cd $RUN/src && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath $RUN/build/DerivedData -clonedSourcePackagesDirPath $RUN/build/SourcePackages SYMROOT=$RUN/build/Build/Products OBJROOT=$RUN/build/Build/Intermediates.noindex BUILD_DIR=$RUN/build/Build/Products DSTROOT=$RUN/build/dst SHARED_PRECOMPS_DIR=$RUN/build/Build/Intermediates.noindex/PrecompiledHeaders CODE_SIGNING_ALLOWED=NO -resultBundlePath $RUN/full-tests-e226cb5.xcresult test  # Executed 2398 tests, with 0 failures (0 unexpected) in 658.854 (659.495) seconds；退出码 0；摘要 $RUN/logs/full-tests-e226cb5-summary.json（passedTests=2398 / failedTests=0 / skippedTests=0）与结果包已归档 /Volumes/WD_BLACK_2T/tmp/reports/Silvics-issue-123-integration/evidence/；测试后 ~/.local/bin/xctest-cache-clean.sh -y --kill-orphans 退出 0（$RUN/logs/xctest-cache-clean-full-e226cb5.log）；RUN 已清理，归档目录为准
发布（2026.53.2）：在 /private/tmp/silvics-release-2026.53.2.FYGd77Xn（git clone 本地 main 后把 origin 指向 git@github.com:pipi32167/Silvics.git）里，TMPDIR=<内置盘临时目录> XCODE_XCCONFIG_FILE=<内置盘 xcconfig，SHARED_PRECOMPS_DIR 指到 clone/.build/.../PrecompiledHeaders> SILVICS_SPM_PROXY=http://127.0.0.1:7890 RELEASE_SUMMARY="剪藏支持按网址定位 X 长帖、长文章、微信公众号和知乎正文，增加正文预览、质量提示、失败重试和粘贴补充。" scripts/release.sh 2026.53.2 --skip-tests → 退出码 0：写入 project.yml 2026.53.2 / 484；Release 构建 arm64；ad-hoc 签名校验通过；dist/Silvics-2026.53.2.dmg 7.7M；commit 5aff0b3；push cabcdda..5aff0b3 HEAD -> main 与 [new tag] v2026.53.2；https://github.com/pipi32167/Silvics/releases/tag/v2026.53.2。xcodebuild -showBuildSettings 与 Release 构建日志里 /Volumes/ 路径出现 0 次（SRCROOT/BUILD_DIR/SYMROOT/OBJROOT/SHARED_PRECOMPS_DIR/DERIVED_DATA 全在内置盘 /private/tmp 下）。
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

[原图](artifacts/07-窄窗900x600长文展开.png) · 受限（未覆盖同框） · 判据 900x600 最小窗口下打开检查剪藏，长正文展开后在外层内容区滚动，底栏「返回 / 保存当前内容」始终留在窗口内不被挤出

状态矩阵 900x600 空主窗口（最小窗口） / 同一场景的独立检查剪藏面板（18 段长文展开）；不能视为最小主窗与面板同框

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
| `artifacts/07-窄窗900x600长文展开.png` | 状态矩阵 900x600 空主窗口（最小窗口） / 同一场景的独立检查剪藏面板（18 段长文展开）；不能视为最小主窗与面板同框 | — |
| `artifacts/08-输入态-旧版与新版.png` | 修复前（0864c25） / 修复后（集成） | — |

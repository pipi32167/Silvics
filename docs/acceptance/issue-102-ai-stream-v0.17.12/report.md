# silvics · fix/issue-102-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 32e2ff1 |
| 验收时间 | 2026-12-11 18:27 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / Debug / App Sandbox 关 |
| 数据 | SILVICS_DB + SILVICS_VAULT 在 /tmp/silvics102i3 下的独立沙箱，SILVICS_NO_SYNC=1 不跑后台同步；HOME / CFFIXED_USER_HOME 指向同一沙箱，字体目录软链回 ~/Library/Fonts 以保住默认外观；状态全部由 SILVICS_SHOW=issue102-stream + SILVICS_STREAM_STATE 摆出，不联网。注意：SILVICS_VAULT 仍会把路径写进真实 silvics.sync.settings，取证后已改回 ~/Documents/Silvics Vault |
| 缓存版本 | SPM SourcePackages 复用本 worktree .build/SourcePackages |
| 验收人 | pi |

## 结论

通过 5 项，不通过 0 项，待确认 0 项，未覆盖 5 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 动态输出的六态：开始 / 流到一半 / 收尾 / 停止 / 失败 / 切走 | 等第一个字只有「正在生成」；流到一半工具卡片在文字上面、正文停在半句；收尾后工具卡片仍在上、回答完整且模型名在；停止后只剩提问；失败给原因与「重试」；切到另一篇时右栏只有那一篇自己的会话，没有草稿、没有「正在生成」、没有停止按钮 | 通过 | `artifacts/01-六态状态矩阵.png` |
| 02 | 切到另一篇：请求继续跑、另一篇不显示草稿/工具/失败 | 左：工具卡片与半截回答都在。右：切过去后只看到《跑步记录》自己的会话，没有草稿、没有「正在生成」、没有停止按钮、没有失败条；提问与回答都不受影响 | 通过 | `artifacts/02-切笔记-另一篇什么都不露.png` |
| 03 | 面板细节：工具调用在文字上面（流式中） | 顺序是「提问 → 工具调用 3 步 → AI 半截回答 → 正在生成/停止」；回答停在半句上，没有提前补全 | 通过 | `artifacts/03-面板细节-工具在上-流式文字在下.png` |
| 04 | 面板细节：收尾后工具调用仍在文字上面 | 顺序不变（提问 → 工具卡片 → 回答），回答完整、带模型名；「正在生成/停止」换成「发送」，说明这一轮已结束且只保存了这一份 | 通过 | `artifacts/04-面板细节-工具在上-完整回答在下.png` |
| 05 | 失败：原因 + 重试，草稿丢弃 | 失败条跟着这一条提问出现，带「重试」；没有半截回答，提问还在原地（重试的前提） | 通过 | `artifacts/05-失败条与重试.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 左栏 vibrancy 在自绘截图里透明 | 整窗截图包含左侧导航栏 | cacheDisplay 拍不到 vibrancy，最左 140 pt 全透明（不是界面缺陷）；报告图按透明列裁掉，正文与右栏一字未改 | 设计稿未覆盖 | `artifacts/01-六态状态矩阵.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 三家真实服务商的流式 | 没有真实 Key：取证的六态全部由 fixture 摆出，端到端流式由 Issue102StreamAppTests 的假通道驱动（同一份 ChatStreamParser / ChatClient 代码）。真机只验 UI 状态，不验网络 |
| 深色外观 / 其他主题 | 只取默认主题（苔绿浅色）；本条改的是文字何时出现与挂在哪，与配色无关 |
| Anthropic / Gemini 忽略 stream 的退路 | 退路代码共用一条（整段 JSON 交给 parseAgentResponse），用例只对 OpenAI 兼容写法验了整段回退；另两家只在 SSE 路径上有用例 |
| 工具卡片的展开态截图 | 只拍折叠态「工具调用 3 步」；展开态是既有控件（第 2 项已验），顺序不受展开影响 |
| 长输出收起 / 展开（issue #102 第 4 项） | 不在本条范围：本条只做动态输出 |

## 复现命令

```bash
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages CODE_SIGNING_ALLOWED=NO -only-testing:SilvicsTests/Issue102StreamParserTests -only-testing:SilvicsTests/Issue102StreamRequestTests -only-testing:SilvicsTests/Issue102StreamDraftTests -only-testing:SilvicsTests/Issue102StreamClientTests -only-testing:SilvicsTests/Issue102StreamAppTests test
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages CODE_SIGNING_ALLOWED=NO build
SANDBOX=/tmp/silvics102i3/sandbox-mid; rm -rf "$SANDBOX"; mkdir -p "$SANDBOX"; SILVICS_DB=$SANDBOX/silvics.sqlite SILVICS_VAULT=$SANDBOX/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=issue102-stream SILVICS_STREAM_STATE=mid SILVICS_WINDOW_SIZE=1440x900 SILVICS_CAPTURE=/tmp/silvics102i3/shots/mid.png /Volumes/WD_BLACK_2T/tmp/Xcode/Build/Products/Debug/Silvics.app/Contents/MacOS/Silvics
# 六个状态：SILVICS_STREAM_STATE=begin|mid|final|stop|fail|switch，其余同上一行
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build -clonedSourcePackagesDirPath .build/SourcePackages CODE_SIGNING_ALLOWED=NO -test-timeouts-enabled YES test   # 全量：Executed 1776 tests, with 0 failures
```

## 证据图

### 01 动态输出的六态：开始 / 流到一半 / 收尾 / 停止 / 失败 / 切走

<img src="artifacts/01-六态状态矩阵.png" alt="01-动态输出的六态开始-流到一半-收尾-停止-失败-切走" width="720">

[原图](artifacts/01-六态状态矩阵.png) · 通过 · 判据 等第一个字只有「正在生成」；流到一半工具卡片在文字上面、正文停在半句；收尾后工具卡片仍在上、回答完整且模型名在；停止后只剩提问；失败给原因与「重试」；切到另一篇时右栏只有那一篇自己的会话，没有草稿、没有「正在生成」、没有停止按钮

同一份会话、同一窗口尺寸，只换 SILVICS_STREAM_STATE

### 02 切到另一篇：请求继续跑、另一篇不显示草稿/工具/失败

<img src="artifacts/02-切笔记-另一篇什么都不露.png" alt="02-切到另一篇请求继续跑另一篇不显示草稿-工具-失败" width="720">

[原图](artifacts/02-切笔记-另一篇什么都不露.png) · 通过 · 判据 左：工具卡片与半截回答都在。右：切过去后只看到《跑步记录》自己的会话，没有草稿、没有「正在生成」、没有停止按钮、没有失败条；提问与回答都不受影响

同一时刻的两篇：左侧的请求没有被取消（单测断言它跑完并写回左边，且全局会话也不会多出一份）

### 03 面板细节：工具调用在文字上面（流式中）

<img src="artifacts/03-面板细节-工具在上-流式文字在下.png" alt="03-面板细节工具调用在文字上面流式中" width="212">

[原图](artifacts/03-面板细节-工具在上-流式文字在下.png) · 通过 · 判据 顺序是「提问 → 工具调用 3 步 → AI 半截回答 → 正在生成/停止」；回答停在半句上，没有提前补全

细节放大 1 块 x2

### 04 面板细节：收尾后工具调用仍在文字上面

<img src="artifacts/04-面板细节-工具在上-完整回答在下.png" alt="04-面板细节收尾后工具调用仍在文字上面" width="251">

[原图](artifacts/04-面板细节-工具在上-完整回答在下.png) · 通过 · 判据 顺序不变（提问 → 工具卡片 → 回答），回答完整、带模型名；「正在生成/停止」换成「发送」，说明这一轮已结束且只保存了这一份

细节放大 1 块 x2

### 05 失败：原因 + 重试，草稿丢弃

<img src="artifacts/05-失败条与重试.png" alt="05-失败原因--重试草稿丢弃" width="321">

[原图](artifacts/05-失败条与重试.png) · 通过 · 判据 失败条跟着这一条提问出现，带「重试」；没有半截回答，提问还在原地（重试的前提）

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-六态状态矩阵.png` | 同一份会话、同一窗口尺寸，只换 SILVICS_STREAM_STATE | — |
| `artifacts/02-切笔记-另一篇什么都不露.png` | 同一时刻的两篇：左侧的请求没有被取消（单测断言它跑完并写回左边，且全局会话也不会多出一份） | — |
| `artifacts/03-面板细节-工具在上-流式文字在下.png` | 细节放大 1 块 x2 | — |
| `artifacts/04-面板细节-工具在上-完整回答在下.png` | 细节放大 1 块 x2 | — |
| `artifacts/05-失败条与重试.png` | 细节放大 1 块 x2 | — |

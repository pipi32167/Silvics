# Silvics · feat/issue-99-websearch 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 8cb5972 + 未提交改动（issue #99 第 3 期） |
| 验收时间 | 2026-12-09 14:13 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug 构建 / 苔绿浅色默认主题 / SILVICS_CAPTURE 自绘（无需 TCC） |
| 数据 | 沙箱库 + 沙箱 vault：/tmp/silvics-issue99-sandbox；SILVICS_NO_SYNC=1；SILVICS_SHOW=websearch-demo + SILVICS_WEBSEARCH_PROBE=1 真打一次 Exa |
| 缓存版本 | .build |
| 验收人 | worker agent |

## 结论

通过 3 项，不通过 0 项，待确认 0 项，未覆盖 6 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 设置 → AI 提问 → 网页检索：未探测 / 探测后 | 左：开关默认开、结果条数 5 条、单通道超时 20 秒、状态行「还没试过（会用「macOS 笔记应用」检索一次）。」+「试一次检索」按钮；右：同一位置状态行变「Exa 返回 5 条」，下面列出前 3 条真实标题 | 通过 | `artifacts/01-idle-vs-probe.png` |
| 02 | 探测后的状态行与结果区（2x） | 状态行「Exa 返回 5 条」（不是错误色），下面列出前 3 条结果的真实标题，右侧按钮回到「试一次检索」可用态 | 通过 | `artifacts/02-probe-status-2x.png` |
| 03 | 未探测时的三行设置与状态行（2x） | 「启用网页检索」默认开；结果条数默认 5 条；单通道超时默认 20 秒；状态行「还没试过（会用「macOS 笔记应用」检索一次）。」把点下去会发的请求先说清 | 通过 | `artifacts/03-idle-controls-2x.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 429 限流与降级到 DuckDuckGo / degoog | 本轮共真打 7 次探测（1 次取证 + 3 次间隔约 90 秒 + 3 次间隔 4–5 秒连打），7 次都命中 Exa、都没有 429，DuckDuckGo 与 degoog 两条兜底通道因此没在真实网络里走到过；降级顺序、两条通道的解析与「逐通道失败原因」由 WebSearchTests 注入 transport 覆盖（零网络） |
| 通道可达性依赖网络 | 本机到 mcp.exa.ai 直连可用（curl 200 / 约 1 s），本轮启动命令未挂代理；换到只能走代理的网络时要在启动命令上加 --env HTTPS_PROXY=http://127.0.0.1:7890 --env HTTP_PROXY=http://127.0.0.1:7890，否则三条通道都连不上、图上会显示逐通道失败原因 |
| 「检索中…」中间态 | Exa 2–3 秒就回，SILVICS_WEBSEARCH_PROBE 只在结果落地后 1 s 截图，没抓到 running 那一帧；该态由 AISettingsPane 的 isProbing 分支渲染，本轮图未覆盖 |
| 真实鼠标点击「试一次检索」 | 探测走 app.probeWebSearch()——按钮 action 里的同一个入口——没有模拟鼠标事件（要辅助功能授权）；按钮的可用 / 禁用态由 isProbing 决定，本轮只拍到可用态 |
| 模型侧 search_web 工具调用 | 本轮只验设置页探测；工具表是否随开关增减、工具循环里的调用与结果裁剪由 AgentTests / WebSearchAppTests 覆盖 |
| 深色与其他主题 | 按项目约定，本轮只出默认苔绿浅色主题 |

## 复现命令

```bash
cp ~/Library/Preferences/com.silvics.app.plist /tmp/prefs-backup-issue99.plist   # 先备份真实 UserDefaults；收尾要 defaults import 还原
curl -s -o /dev/null -w "%{http_code} %{time_total}s\n" --max-time 25 -X POST "https://mcp.exa.ai/mcp?tools=web_search_exa" -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"web_search_exa\",\"arguments\":{\"query\":\"macOS 笔记应用\",\"numResults\":5}}}"   # 通道可达性：200 / 约 1 s，直连可用，本轮未挂代理
SANDBOX=/tmp/silvics-issue99-sandbox; rm -rf "$SANDBOX"; mkdir -p "$SANDBOX"; SILVICS_DB="$SANDBOX/silvics.sqlite" SILVICS_VAULT="$SANDBOX/vault" SILVICS_NO_SYNC=1 SILVICS_CAPTURE=/tmp/reports/silvics-issue99-websearch/artifacts/raw/01-websearch-idle.png SILVICS_SHOW=websearch-demo SILVICS_SETTINGS_SIZE=680x780 SILVICS_SETTINGS_SCROLL=0.85 SILVICS_WINDOW=1000x700 SILVICS_NAV_HIDDEN=1 .build/Build/Products/Debug/Silvics.app/Contents/MacOS/Silvics   # 01 探测前：设置窗 680x780，只把网页检索这一节滚进视野
SANDBOX=/tmp/silvics-issue99-sandbox; SILVICS_DB="$SANDBOX/silvics.sqlite" SILVICS_VAULT="$SANDBOX/vault" SILVICS_NO_SYNC=1 SILVICS_CAPTURE=/tmp/reports/silvics-issue99-websearch/artifacts/raw/02-websearch-probe.png SILVICS_SHOW=websearch-demo SILVICS_SETTINGS_SIZE=680x780 SILVICS_SETTINGS_SCROLL=0.85 SILVICS_WINDOW=1000x700 SILVICS_NAV_HIDDEN=1 SILVICS_WEBSEARCH_PROBE=1 .build/Build/Products/Debug/Silvics.app/Contents/MacOS/Silvics   # 02 探测后：stdout 打印命中通道 / 条数 / 前 5 条标题，截图在结果落地后 1 s 拍；同一命令连跑可复现 429 观察
defaults import com.silvics.app /tmp/prefs-backup-issue99.plist   # 取证后还原真实 UserDefaults，再逐键核对
git -C "$HOME/Documents/Silvics Vault" status --short; git -C "$HOME/Documents/Silvics Vault" log --oneline -1   # 真实 vault 无新改动 / 无新提交
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test -only-testing:SilvicsTests/AgentProtocolTests -only-testing:SilvicsTests/AgentKnowledgeStoreTests -only-testing:SilvicsTests/AgentVaultPathTests -only-testing:SilvicsTests/AgentToolsTests -only-testing:SilvicsTests/AgentLoopTests -only-testing:SilvicsTests/AgentBackgroundReviewTests -only-testing:SilvicsTests/AgentContextInjectionTests -only-testing:SilvicsTests/WebSearchParserTests -only-testing:SilvicsTests/WebSearchClientTests -only-testing:SilvicsTests/WebSearchToolTests -only-testing:SilvicsTests/WebSearchSettingsTests -only-testing:SilvicsTests/WebSearchAppStateTests -only-testing:SilvicsTests/DebugCaptureFlagsTests -only-testing:SilvicsTests/LaunchVaultOverrideTests > /tmp/silvics-test.log 2>&1; grep -E "Executed [0-9]+ tests" /tmp/silvics-test.log | tail -1
```

## 证据图

### 01 设置 → AI 提问 → 网页检索：未探测 / 探测后

<img src="artifacts/01-idle-vs-probe.png" alt="01-设置--AI-提问--网页检索未探测-探测后" width="640">

[原图](artifacts/01-idle-vs-probe.png) · 通过 · 判据 左：开关默认开、结果条数 5 条、单通道超时 20 秒、状态行「还没试过（会用「macOS 笔记应用」检索一次）。」+「试一次检索」按钮；右：同一位置状态行变「Exa 返回 5 条」，下面列出前 3 条真实标题

左 = SILVICS_SHOW=websearch-demo（680x780 窗口，SILVICS_SETTINGS_SCROLL=0.85 滚到该节）；右 = 同一命令加 SILVICS_WEBSEARCH_PROBE=1，真实 Exa 检索跑完后再截

### 02 探测后的状态行与结果区（2x）

<img src="artifacts/02-probe-status-2x.png" alt="02-探测后的状态行与结果区2x" width="640">

[原图](artifacts/02-probe-status-2x.png) · 通过 · 判据 状态行「Exa 返回 5 条」（不是错误色），下面列出前 3 条结果的真实标题，右侧按钮回到「试一次检索」可用态

细节放大 1 块 x2

### 03 未探测时的三行设置与状态行（2x）

<img src="artifacts/03-idle-controls-2x.png" alt="03-未探测时的三行设置与状态行2x" width="640">

[原图](artifacts/03-idle-controls-2x.png) · 通过 · 判据 「启用网页检索」默认开；结果条数默认 5 条；单通道超时默认 20 秒；状态行「还没试过（会用「macOS 笔记应用」检索一次）。」把点下去会发的请求先说清

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-idle-vs-probe.png` | 左 = SILVICS_SHOW=websearch-demo（680x780 窗口，SILVICS_SETTINGS_SCROLL=0.85 滚到该节）；右 = 同一命令加 SILVICS_WEBSEARCH_PROBE=1，真实 Exa 检索跑完后再截 | — |
| `artifacts/02-probe-status-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/03-idle-controls-2x.png` | 细节放大 1 块 x2 | — |

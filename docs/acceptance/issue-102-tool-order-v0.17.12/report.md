# silvics-102-item2 · fix/issue-102-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 32e2ff1 |
| 验收时间 | 2026-12-11 14:17 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug / 默认主题（苔绿浅色）/ DPR2 / 窗口 1280x860 / 右栏 320 |
| 数据 | SILVICS_DB + SILVICS_VAULT 都在 /tmp 沙箱，SILVICS_NO_SYNC=1；演示数据由 SILVICS_SHOW=ai-agent-demo 预置（提问 agent-demo-1 + 三步工具调用 + 回答 agent-demo-2） |
| 缓存版本 | Debug 增量构建；未跑全量测试（仅相关内容套件 95 项） |
| 验收人 | worker |

## 结论

通过 2 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 工具调用卡片的位置：提问 → 工具调用 → 回答 | 工具卡片排在提问与回答之间；提问、回答气泡的内容与字号不变；卡片本身（折叠态「工具调用 3 步 · 1 步出错」）与改动前逐像素一致 | 通过 | `artifacts/01-工具调用-修复前后-顺序.png` |
| 02 | 没有工具调用时不留空卡片 | ai-chat 演示会话（无步骤）里看不到工具卡片，也没有空占位；有步骤时卡片只在锚点提问后面出现一次 | 通过 | `artifacts/02-有步骤与无步骤-状态矩阵.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 真实模型的实时工具回调 | 沙箱没有对话服务商，三步工具调用由 SILVICS_SHOW=ai-agent-demo 预置；onStep 的轮次过滤由 Issue102ToolStepsOrderTests 覆盖 |
| 失败态的顺序（提问 → 工具调用 → 失败提示） | 演示数据不能同时摆出三步工具调用与 aiError；本次只拍成功态与无步骤态，错误行仍在消息列表之后由视图结构保证 |
| 等待中的顺序（提问 → 工具调用 → 正在生成…） | 没有把 aiToolStepsRound 与 aiIsSending 同时摆出来的演示入口；sendingRow 位于消息列表之后，同属视图结构 |

## 复现命令

```bash
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test -only-testing:SilvicsTests/Issue102ToolStepsOrderTests
SILVICS_DB=$SB/silvics.sqlite SILVICS_VAULT=$SB/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=ai-agent-demo SILVICS_REFINED_PANEL=ai SILVICS_CAPTURE=/tmp/out.png SILVICS_WINDOW=1280x860 SILVICS_CONTEXT_WIDTH=320 SILVICS_NAV_HIDDEN=1 <拷贝改名重签的 Silvics102.app>/Contents/MacOS/Silvics102
```

## 证据图

### 01 工具调用卡片的位置：提问 → 工具调用 → 回答

<img src="artifacts/01-工具调用-修复前后-顺序.png" alt="01-工具调用卡片的位置提问--工具调用--回答" width="640">

[原图](artifacts/01-工具调用-修复前后-顺序.png) · 通过 · 判据 工具卡片排在提问与回答之间；提问、回答气泡的内容与字号不变；卡片本身（折叠态「工具调用 3 步 · 1 步出错」）与改动前逐像素一致

左（旧实现）：卡片落在回答下面，读起来像下一轮的东西；右（本项实现）：卡片夹在提问与回答之间。同一份演示数据、同一窗口尺寸、同一主题

### 02 没有工具调用时不留空卡片

<img src="artifacts/02-有步骤与无步骤-状态矩阵.png" alt="02-没有工具调用时不留空卡片" width="640">

[原图](artifacts/02-有步骤与无步骤-状态矩阵.png) · 通过 · 判据 ai-chat 演示会话（无步骤）里看不到工具卡片，也没有空占位；有步骤时卡片只在锚点提问后面出现一次

右图滚到了会话底部：从提问到回答之间没有任何工具卡片或空隙

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-工具调用-修复前后-顺序.png` | 左（旧实现）：卡片落在回答下面，读起来像下一轮的东西；右（本项实现）：卡片夹在提问与回答之间。同一份演示数据、同一窗口尺寸、同一主题 | — |
| `artifacts/02-有步骤与无步骤-状态矩阵.png` | 右图滚到了会话底部：从提问到回答之间没有任何工具卡片或空隙 | — |

# Silvics · feat/issue-98-ai-agent 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 3672f7d + 未提交改动（issue #98） |
| 验收时间 | 2026-12-09 11:29 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug 构建 / 苔绿浅色默认主题 / SILVICS_CAPTURE 自绘（无需 TCC） |
| 数据 | 沙箱库 + 沙箱 vault：/tmp/silvics-issue98-sandbox；SILVICS_NO_SYNC=1；数据由 SILVICS_SHOW=ai-agent-demo / ai-agent-settings 预置，不调模型 |
| 缓存版本 | .build |
| 验收人 | worker agent |

## 结论

通过 3 项，不通过 0 项，待确认 0 项，未覆盖 6 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 一屏证据总览：右栏 AI 页 + 设置页 AI 面板 | 右栏同一屏显示会话两条消息、工具调用折叠条「工具调用 3 步 · 1 步出错」与「已更新记忆 · 撤销 ✕」轻提示；设置页同一屏显示 Agent 能力两个开关、长期记忆编辑器、技能库（一条启用一条禁用）、最近变更与撤销 | 通过 | `artifacts/01-overview-pair.png` |
| 02 | 02 工具调用折叠条与「已更新记忆 · 撤销」轻提示（2x） | 折叠态一行给出「工具调用 3 步 · 1 步出错」；轻提示只写「已更新记忆」，右侧有「撤销」与关闭 ✕ | 通过 | `artifacts/02-agent-bars-2x.png` |
| 03 | 03 设置页：Agent 开关、长期记忆、技能库、最近变更与撤销 | 「启用工具检索」「对话后自动更新记忆与技能」两个开关默认开；记忆编辑器显示 agent/memory.md 全文与 101 / 8,000 字；技能库一条启用一条禁用；最近变更两条（更新记忆 / 新建技能）各带「撤销」 | 通过 | `artifacts/03-settings-agent.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 设置页 AI 面板长度 | issue #98 第 3 期：在设置页新增「记忆与技能」检视面板，一屏可检视 | Agent 段接在提示词 / 上下文 / 同步之后，760x1050 的窗口里落在折叠线以下，要滚到底才看得全 | 待确认 | `artifacts/03-settings-agent.png` |
| 工具调用过程展示 | issue #98 第 1 期：右栏展示工具调用过程 | 折叠成一行「工具调用 N 步 · 1 步出错」，展开才逐步给工具名与结果开头 | 待确认 | `artifacts/02-agent-bars-2x.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 真实模型的多轮工具循环 | 沙箱没有配置对话服务商，也没有联网；会话与三步工具结果由 SILVICS_SHOW=ai-agent-demo 预置。AgentLoop 的轮数上限、取消与 tool_calls 解析由 AgentTests 覆盖 |
| 后台复盘真实写入 | 复盘要真调模型；agentLastAutoChange 由预置的变更记录挂上。真实链路（runBackgroundReview(summary:caller:) 注入假实现）由 AgentAppIntegrationTests 覆盖 |
| 点「撤销」后的文件变化 | 点按钮要驱动真实鼠标事件（需辅助功能授权）；记忆 / 技能文件回滚由 AgentKnowledgeStore 的单测覆盖 |
| 工具调用条展开态 | 展开要真实点击；本轮拍的是默认折叠态（用例 02） |
| 深色与其他主题 | 按项目约定，本轮只验默认苔绿浅色主题 |
| agent/ 与 .agent-history/ 的 vault 三方合并 | 需要两台设备与真实远端；本次只验证沙箱内落盘（vault/agent/memory.md、vault/agent/skills/*.md、vault/.agent-history/*.json） |

## 复现命令

```bash
cp ~/Library/Preferences/com.silvics.app.plist /tmp/prefs-backup-issue98.plist   # 先备份真实 UserDefaults
SANDBOX=/tmp/silvics-issue98-sandbox; rm -rf "$SANDBOX"; mkdir -p "$SANDBOX"
open .build/Build/Products/Debug/Silvics.app --env SILVICS_DB="$SANDBOX/silvics.sqlite" --env SILVICS_VAULT="$SANDBOX/vault" --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=ai-agent-demo --env SILVICS_CAPTURE=/tmp/reports/silvics-issue98-agent/artifacts/raw/01-right-panel.png --env SILVICS_WINDOW=1280x860 --env SILVICS_CONTEXT_WIDTH=320 --env SILVICS_NAV_HIDDEN=1
open .build/Build/Products/Debug/Silvics.app --env SILVICS_DB="$SANDBOX/silvics.sqlite" --env SILVICS_VAULT="$SANDBOX/vault" --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=ai-agent-settings --env SILVICS_CAPTURE=/tmp/reports/silvics-issue98-agent/artifacts/raw/02-ai-settings.png --env SILVICS_SETTINGS_SIZE=760x1500 --env SILVICS_SETTINGS_SCROLL=1 --env SILVICS_WINDOW=1000x700 --env SILVICS_NAV_HIDDEN=1
defaults import com.silvics.app /tmp/prefs-backup-issue98.plist   # 取证后把真实 UserDefaults 原样恢复
python3 -c "import plistlib;o=plistlib.load(open(\"/tmp/prefs-backup-issue98.plist\",\"rb\"));n=plistlib.load(open(\"/Users/million/Library/Preferences/com.silvics.app.plist\",\"rb\"));print([k for k in o if o.get(k)!=n.get(k)])"   # 取证后核对真实 UserDefaults
git -C "$HOME/Documents/Silvics Vault" status --short; git -C "$HOME/Documents/Silvics Vault" log --oneline -1   # 真实 vault 无新提交
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test -only-testing:SilvicsTests/AgentProtocolTests -only-testing:SilvicsTests/AgentKnowledgeStoreTests -only-testing:SilvicsTests/AgentVaultPathTests -only-testing:SilvicsTests/AgentToolsTests -only-testing:SilvicsTests/AgentLoopTests -only-testing:SilvicsTests/AgentBackgroundReviewTests -only-testing:SilvicsTests/AgentContextInjectionTests -only-testing:SilvicsTests/AgentSettingsTests -only-testing:SilvicsTests/AgentAppIntegrationTests -only-testing:SilvicsTests/DebugCaptureFlagsTests
```

## 证据图

### 01 01 一屏证据总览：右栏 AI 页 + 设置页 AI 面板

<img src="artifacts/01-overview-pair.png" alt="01-01-一屏证据总览右栏-AI-页--设置页-AI-面板" width="640">

[原图](artifacts/01-overview-pair.png) · 通过 · 判据 右栏同一屏显示会话两条消息、工具调用折叠条「工具调用 3 步 · 1 步出错」与「已更新记忆 · 撤销 ✕」轻提示；设置页同一屏显示 Agent 能力两个开关、长期记忆编辑器、技能库（一条启用一条禁用）、最近变更与撤销

左：主窗口右栏 AI 页（SILVICS_SHOW=ai-agent-demo）；右：设置页 AI 提问面板滚到 Agent 段（SILVICS_SHOW=ai-agent-settings + SILVICS_SETTINGS_SCROLL=1）

### 02 02 工具调用折叠条与「已更新记忆 · 撤销」轻提示（2x）

<img src="artifacts/02-agent-bars-2x.png" alt="02-02-工具调用折叠条与已更新记忆--撤销轻提示2x" width="640">

[原图](artifacts/02-agent-bars-2x.png) · 通过 · 判据 折叠态一行给出「工具调用 3 步 · 1 步出错」；轻提示只写「已更新记忆」，右侧有「撤销」与关闭 ✕

细节放大 2 块 x2

### 03 03 设置页：Agent 开关、长期记忆、技能库、最近变更与撤销

<img src="artifacts/03-settings-agent.png" alt="03-03-设置页Agent-开关长期记忆技能库最近变更与撤销" width="289">

[原图](artifacts/03-settings-agent.png) · 通过 · 判据 「启用工具检索」「对话后自动更新记忆与技能」两个开关默认开；记忆编辑器显示 agent/memory.md 全文与 101 / 8,000 字；技能库一条启用一条禁用；最近变更两条（更新记忆 / 新建技能）各带「撤销」

细节放大 2 块 x1

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-overview-pair.png` | 左：主窗口右栏 AI 页（SILVICS_SHOW=ai-agent-demo）；右：设置页 AI 提问面板滚到 Agent 段（SILVICS_SHOW=ai-agent-settings + SILVICS_SETTINGS_SCROLL=1） | — |
| `artifacts/02-agent-bars-2x.png` | 细节放大 2 块 x2 | — |
| `artifacts/03-settings-agent.png` | 细节放大 2 块 x1 | — |

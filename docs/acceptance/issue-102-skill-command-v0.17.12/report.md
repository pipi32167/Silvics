# silvics · fix/issue-102-experience 验收报告（第 5 条）

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 32e2ff1 + 本 worktree 未提交改动（issue #102 第 1–4 条 + 本条） |
| 验收时间 | 2026-12-11 19:47–20:15 CST（最终版共 6 个状态重拍一次） |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / Debug / App Sandbox 关 |
| 数据 | 每个状态一份独立沙箱：`SILVICS_DB` + `SILVICS_VAULT` 在 `/tmp/silvics102i5/sandbox-<状态>/`，`SILVICS_NO_SYNC=1` 不跑后台同步；进程 HOME / CFFIXED_USER_HOME 指向 `/tmp/silvics102i5/home-<状态>/`，字体目录软链回 `~/Library/Fonts` 保住默认外观。测试包重新标识并重签（`com.silvics.app.capture102i5`），不复用生产域。取证后核对生产域 `com.silvics.app`：只有生产 App 自己刷新的 `lastSyncedAt` 变了，`vaultPath` / `remoteURL` / 外观 / 导航都没动；测试域已清空。 |
| 缓存版本 | SPM SourcePackages 复用 worktree `.build/SourcePackages` |
| 验收人 | pi |

## 结论

通过 6 项，不通过 0 项，待确认 0 项，未覆盖 5 项（4 项属本条交互，1 项为按要求只取默认主题）。

输入框 `/` 现在按显示名、slug、描述动态筛已启用技能：`/` 列全部，`/skill:复盘` 按显示名命中，↑↓ 换高亮，Return / 点击把规范写法 `/skill:<slug>` 插进草稿（不发送），Esc 收起，无匹配时 Return 走换行。发送时应用按命令词把技能全文读进本轮系统消息（实际请求见 `artifacts/request.log`），会话里保留用户原话、不落技能正文，重试与停用/删除技能都有用例覆盖。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 打开：输入 `/` 出候选 | 列全部 4 条已启用技能；停用的「每周复盘（旧）」不出现；行里给显示名、种类徽标、描述与规范写法 | 通过 | `artifacts/01-候选状态矩阵.png`（①）、`artifacts/04-原始-打开.jpg` |
| 02 | 动态筛选 | `/skill:复盘` 按显示名筛到 1 条；查询为空/`/skill:` 列全部；大小写无关（用例） | 通过 | `artifacts/01-候选状态矩阵.png`（②）、`artifacts/05-原始-筛选.jpg` |
| 03 | 上下键与高亮 | 按两次 ↓ 高亮第三条；候选空时方向键不吞（用例） | 通过 | `artifacts/01-候选状态矩阵.png`（③）、`artifacts/06-原始-选中.jpg` |
| 04 | 选中后插入规范写法 | Return 后草稿只剩 `/skill:spaced-repetition-plan`，候选收起，不发请求；想发还得按 ⌘↩ | 通过 | `artifacts/02-选中到插入.png`、`artifacts/07-原始-插入.jpg` |
| 05 | 无匹配 | `/skill:量子` 给「没有匹配“量子”的技能」与「↩ 换行」；Return 不插命令（用例） | 通过 | `artifacts/01-候选状态矩阵.png`（④）、`artifacts/08-原始-无匹配.jpg` |
| 06 | 发送带技能全文 | 假模型通道下真走发送：系统消息里有「用户这轮用 /skill: 点名了这些技能」与《概念笔记总结》全文；会话里用户消息原样保留 `/skill:concept-note-summary …`，没有技能正文；回答落库 | 通过 | `artifacts/03-发送带技能全文.png`、`artifacts/09-原始-发送.jpg`、`artifacts/request.log` |

### 用例与 XCTest 对照

| 用例 | XCTest |
| --- | --- |
| 词法（边界 / URL / 分数 / 标点 / 词中间光标） | `AIComposerCommandScannerTests.testSlashAtBoundaryIsACommand` / `testSlashInsideURLsFractionsAndWordsIsNotACommand` / `testCommandWordStopsAtPunctuation` / `testQueryRangeCoversTheWholeWordWhenCaretIsInTheMiddle` |
| 筛选（slug / 显示名 / 描述 / 大小写 / 停用 / 前缀优先） | `AIComposerCommandScannerTests.testCandidatesFilterBySlugNameDescriptionAndEnabled` / `testCandidatesPutPrefixMatchesFirst` |
| 发送解析（边界 / 标点 / 最长匹配 / 去重 / 停用与删除） | `AIComposerCommandScannerTests.testResolvedSkillsOnlyAtTokenBoundaries` / `testResolvedSkillsTakeLongestMatchAndDedupe` |
| 提示词拼装与长度上限 | `AIComposerCommandScannerTests.testContextCarriesNamedSkillInstructionsAndCapsTheBody` |
| AppState：出候选、筛选、循环、插入、Esc 抑制、点击选、无匹配 | `Issue102SkillCommandAppTests`（8 项） |
| 发送 / 重试 / 停用技能不阻断 | `Issue102SkillCommandAppTests.testSendLoadsTheNamedSkillBodyIntoTheRequest` / `testRetryRebuildsTheSameSkillRequestWithoutAppendingAUserMessage` / `testRemovedSkillIsIgnoredButTheDraftStillSends` |
| 键盘：Return / ↑↓ / Esc / IME / ⇧↩ / ⌘↩ | `AIComposerCommandKeyTests`（3 项）+ `AIComposerShortcutTests` |
| 长候选 | `artifacts/01` 第 2 行：显示名中段截断、描述两行、规范写法中段截断；悬停给全文（`AICommandCandidateList` 行 `.help`） |

## 偏差清单

| 区域 | 设计 / 期望 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 列表高度 | 参考图是浮层，行数多时在面板内滚 | 候选区最多 300 pt（4 条标准行），再多在列表内滚；窄右栏 302 pt 里不挤掉会话区 | 接受 | `artifacts/01` |
| 命令写法 | 用户描述为 `/skill:<stable slug>` | 落草稿与提示词前缀都是 `/skill:<slug>`；插入、解析、提示词三处共用 `AIComposerCommands.skillPrefix` | 一致 | `artifacts/02`、`artifacts/request.log` |
| 取景窗口里的发送键 | 前台窗口里是主色实心 | 取证进程不是前台 App 时，macOS 把 `borderedProminent` 画成灰态；运行日志里同一次启动写着 `[skills-demo] … canSend=true provider=true`，本条不涉及发送键状态 | 接受 | `artifacts/run-opened.log` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 取证进程里注入真实按键事件（↑↓ / Return / Esc / ⌘↩） | 状态由 `SILVICS_SKILL_STATE` 直接摆出；键位判定在 `AIComposerCommandKeyTests` 里用 `NSEvent` + 真 `NSTextView` 第一响应者覆盖，包含 IME 组字与候选开着时 ⌘↩ 仍发送 |
| 输入法候选窗与本列表同时出现的截图 | 同上，只有单测（组字期间一个键都不拦）；没有在取证进程里驱动系统拼音 |
| 鼠标点击候选行的真机点击 | 点击走 SwiftUI `onTapGesture` → `commitAICommand(id:)`，id 选择由 `testCommitByClickedIDSelectsThatCandidate` 覆盖；取证进程未注入鼠标事件 |
| 超过 4 条候选时的滚动条外观 | 演示数据只有 4 条已启用；用例覆盖筛选与循环，未截 >4 条的滚动 |
| 深色外观 / 其他主题 | 按要求只取默认主题（苔绿浅色） |

## 复现命令

```bash
# 关键用例（每个 class 单独跑，timeout 300，日志落 /tmp/silvics-102-i5-*.log）
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
xcodebuild ... -only-testing:SilvicsTests/AIComposerCommandScannerTests test   # Executed 9 tests, 0 failures
xcodebuild ... -only-testing:SilvicsTests/Issue102SkillCommandAppTests test     # Executed 8 tests, 0 failures
xcodebuild ... -only-testing:SilvicsTests/AIComposerCommandKeyTests -only-testing:SilvicsTests/AIComposerShortcutTests test  # Executed 4 tests, 0 failures
xcodebuild ... -only-testing:SilvicsTests/AIContextBuilderTests -only-testing:SilvicsTests/AgentContextInjectionTests test     # Executed 14 tests, 0 failures
xcodebuild ... -only-testing:SilvicsTests/Issue102StreamAppTests test           # Executed 8 tests, 0 failures
xcodebuild ... -only-testing:SilvicsTests/AgentAppIntegrationTests test         # Executed 11 tests, 0 failures
xcodebuild ... -only-testing:SilvicsTests/DebugCaptureFlagsTests test           # Executed 10 tests, 0 failures

# 取证：重新标识并重签的测试包，每个状态独立 prefs/DB/vault
BASE=/tmp/silvics102i5; CAP=$BASE/app/SilvicsCapture.app
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.silvics.app.capture102i5" "$CAP/Contents/Info.plist"
codesign --force --deep --sign - --identifier com.silvics.app.capture102i5 "$CAP"
H=$BASE/home-opened; S=$BASE/sandbox-opened
env HOME=$H CFFIXED_USER_HOME=$H SILVICS_DB=$S/silvics.sqlite SILVICS_VAULT=$S/vault SILVICS_NO_SYNC=1 \
  SILVICS_SHOW=issue102-skills SILVICS_SKILL_STATE=opened \
  SILVICS_REFINED_PANEL=ai SILVICS_WINDOW_SIZE=1440x900 SILVICS_CAPTURE=$BASE/shots/opened.png \
  "$CAP/Contents/MacOS/SilvicsCapture102i5"
# 其余状态：SILVICS_SKILL_STATE=filtered|selected|inserted|nomatch|send
# send 额外：SILVICS_SKILL_LOG=$BASE/shots/request.log SILVICS_CAPTURE_DELAY=4.5
```

## 证据图

### 01 候选状态矩阵（打开 / 筛选 / 选中 / 无匹配）

<img src="artifacts/01-候选状态矩阵.png" alt="候选状态矩阵" width="900">

[原图](artifacts/01-候选状态矩阵.png) · 通过 · 默认主题（苔绿浅色），右栏 302 pt，2880×1800 原图裁切

### 02 Return 选中到插入

<img src="artifacts/02-选中到插入.png" alt="选中到插入" width="900">

[原图](artifacts/02-选中到插入.png) · 通过 · 左：第三条高亮；右：草稿只剩 `/skill:spaced-repetition-plan`，列表收起

### 03 发送：原话进会话，技能全文进系统消息

<img src="artifacts/03-发送带技能全文.png" alt="发送带技能全文" width="1100">

[原图](artifacts/03-发送带技能全文.png) · 通过 · 左：会话；右：实际请求的 system 消息节选（完整见 [request.log](artifacts/request.log)）

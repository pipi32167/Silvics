# silvics · fix/issue-102-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 32e2ff1 + 本 worktree 未提交改动（issue #102 第 1–7 条） |
| 验收时间 | 2026-12-11 23:23 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / Debug / App Sandbox 关 |
| 数据 | 每个状态一份独立沙箱：SILVICS_DB + SILVICS_VAULT 在 /tmp/silvics102i67/sandbox-<状态>/，SILVICS_NO_SYNC=1 不跑后台同步；进程 HOME / CFFIXED_USER_HOME 指向 /tmp/silvics102i67/home-<状态>/，字体目录软链回 ~/Library/Fonts；测试包重新标识并重签为 com.silvics.app.capture102i67，不复用生产域。截图走窗口 ID 抓屏（screencapture -l），避开 PDF 通道把侧栏材质画成黑块的问题。取证后核对生产域 com.silvics.app 与生产库 / vault 均未被写。 |
| 缓存版本 | SPM SourcePackages 复用 worktree .build/SourcePackages |
| 验收人 | pi |

## 结论

通过 6 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

第 6 条：日记的「待办总览」子栏连同它的页面、导航项、右栏文案与计数一起删掉了。日记只剩今天 / 全部日记 / 模板；行内待办归待办模块的「行内待办」范围（同一份 `repo.todoOverview()` 数据，`⌘⇧T` 仍进「未完成」）。旧版本存下的 `journal:todos` 不会落在空页面上：启动还原时换成待办模块的行内待办，并顺手把快照改写成 `tasks` + `task:inline` + `journal:today`；旧取证入口名 `SILVICS_SHOW=journal-todos` / `journal-todo` 也改走同一处。

第 7 条：「进行中」的状态图形从 `🔄` 换成 `🚧`，只改 `TaskStatus.emoji` 这一个共享来源，标签仍是「进行中」；列表、详情状态控件、正文任务行三处同时跟着变。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 日记模块没有「待办总览」子栏 | 日记模块的范围列只有 今天 / 全部日记 / 模板 三项，没有「待办总览」；模块菜单、日记列表与正文照常 | 通过 | `artifacts/01-日记模块整窗.png` |
| 02 | 日记模块没有「待办总览」子栏（范围列 2x） | 2x 放大：范围列只有 今天 / 全部日记 / 模板 三项，计数照常（1 / 1 / 0），没有「待办总览」 | 通过 | `artifacts/02-日记范围列-2x.png` |
| 03 | 旧的「待办总览」入口迁到待办·行内待办 | 旧快照里 journal:todos 存的「待办总览」启动后落在待办模块「行内待办」，列出同一批日记行内待办；旧 SILVICS_SHOW=journal-todos 也落在同一处；都不崩、都不停在空页面；启动时快照被改写成 tasks + task:inline + journal:today | 通过 | `artifacts/03-迁移-两条旧入口落到行内待办.png` |
| 04 | 🚧 出现在待办列表 | 进行中组的行首图形是 🚧，同列的 ⏳ / ⬜ / 🧪 不受影响；行高与到期列不变 | 通过 | `artifacts/04-待办列表-进行中-2x.png` |
| 05 | 🚧 出现在待办详情状态控件 | 详情顶部状态控件显示「🚧 进行中」，标签仍写「进行中」，到期日与清除按钮照常 | 通过 | `artifacts/05-待办详情-状态控件-2x.png` |
| 06 | 🚧 出现在日记任务行行首 | 日记里「排查导出超时」这一行的行首是 🚧；其余状态仍是空框 / ⏳ / ✓ / 🧪，正文一字不改 | 通过 | `artifacts/06-日记任务行-进行中-2x.png` |

### 用例与 XCTest 对照

| 用例 | XCTest |
| --- | --- |
| 删掉的范围不再能从存盘字符串读回来（`todos` / `journal:todos` → nil，其余三个照旧） | `Issue102JournalTodosRemovalTests.testJournalTodosScopeIsNoLongerDecodable` |
| 旧快照 `journal:todos` → 待办模块行内待办，并把快照改写回新写法 | `Issue102JournalTodosRemovalTests.testLegacyTodosSnapshotLandsOnTaskInlineScope` |
| 只是记着这个范围、当时停在别的模块：不动当前模块 | `Issue102JournalTodosRemovalTests.testLegacyTodosSnapshotDoesNotStealAnotherModule` |
| 待办模块的行内待办范围照旧可用（`⌘⇧T` 仍进「未完成」，行内待办无任务分组） | `Issue102JournalTodosRemovalTests.testTaskInlineScopeStillListsJournalTodos` / `TaskBoardTests.testOpenTaskBoardEntersTasksModuleOpenScope` |
| 日记模块只剩三个范围，日记列表照常出行 | `Issue102JournalTodosRemovalTests.testJournalModuleKeepsItsThreeScopes` |
| 🚧 是「进行中」的图形，六个 emoji 互不相同 | `Issue102JournalTodosRemovalTests.testWorkInProgressGlyphIsBarrier` / `TaskTests.testTaskStatusEmojiDistinctAndNonEmpty` |
| 详情状态菜单六项文案（含「🚧 进行中」） | `TaskDetailTests.testStatusMenuHasSixItemsInWeightOrder` / `testStatusMenuMarksTheCurrentItem` |
| 正文任务行的四种 emoji 图形（含 🚧） | `TaskRowEditorTests.testStatusGraphicPerStatus` |
| 导航快照四模块还原 / 认不出退回默认（未改动，回归） | `Issue94NavigationStateTests` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 待办列表的状态图形（refined 窗口） | 计划 §10.3：列表行主要内容是 状态 emoji、标题、完成于、到期 | refined 窗口的侧栏任务行走 RefinedListRow，只画标题与副信息，不画状态 emoji（只靠组标题「进行中」）；四栏骨架的列表栏仍画 emoji | 待确认 | `artifacts/04-待办列表-进行中-2x.png` |
| 日记范围列的取景 | 验收要求：默认主题下拍「日记子栏列表没有待办总览」 | refined 窗口把范围收在 NSMenu 里，内容抓屏抓不到菜单；取证改用四栏骨架的模块栏（范围列以行列出），并配 2x 裁切 | 设计稿未覆盖 | `artifacts/02-日记范围列-2x.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| refined 窗口范围菜单展开态 | 范围是 SwiftUI Menu（NSMenu），本机 osascript 未获辅助功能授权，无法点开；内容抓屏也不含 NSMenu 窗口。菜单项由 XCTest Issue102JournalTodosRemovalTests.testJournalTodosScopeIsNoLongerDecodable 与 scopeEntries 代码路径覆盖。 |
| 真实旧版本二进制升级到本版本 | 没有上一版可安装包；迁移用「手写旧格式快照 + 旧 SILVICS_SHOW 入口名」两种输入复现，等于旧版本写出的字节。 |
| 深色外观 / 其他主题 | 按要求只取默认主题（苔绿浅色）。 |

## 复现命令

```bash
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
timeout 300 xcodebuild ... -only-testing:SilvicsTests/Issue102JournalTodosRemovalTests test   # Executed 6 tests, 0 failures（日志 /tmp/silvics-102-i67-newclass.log）
timeout 300 xcodebuild ... -only-testing:SilvicsTests/Issue94NavigationStateTests -only-testing:SilvicsTests/NavigationTests -only-testing:SilvicsTests/DebugCaptureFlagsTests test   # Executed 39 tests, 0 failures（/tmp/silvics-102-i67-nav.log）
timeout 300 xcodebuild ... -only-testing:SilvicsTests/TaskBoardTests -only-testing:SilvicsTests/TaskTests -only-testing:SilvicsTests/TaskDetailTests -only-testing:SilvicsTests/TaskRowEditorTests test   # Executed 60 tests, 0 failures（/tmp/silvics-102-i67-task.log）
timeout 300 xcodebuild ... -only-testing:SilvicsTests/JournalSurfaceTests -only-testing:SilvicsTests/RefinedNoteWindowTests -only-testing:SilvicsTests/ModuleNavRowMetricsTests -only-testing:SilvicsTests/ListRowMetricsTests test   # Executed 33 tests, 0 failures（/tmp/silvics-102-i67-journal.log）
timeout 300 xcodebuild ... -only-testing:SilvicsTests/DebugCaptureFlagsTests -only-testing:SilvicsTests/TaskDetailTests test   # Executed 21 tests, 0 failures（/tmp/silvics-102-i67-capture-flag.log）
BASE=/tmp/silvics102i67; CAP=$BASE/app/SilvicsCapture.app   # 拷 .build 产物后改 CFBundleIdentifier/CFBundleName/CFBundleExecutable 为 *capture102i67，再 codesign --force --deep --sign - --identifier com.silvics.app.capture102i67
open "$CAP" --env HOME=$BASE/home-<状态> --env CFFIXED_USER_HOME=$BASE/home-<状态> --env SILVICS_DB=$BASE/sandbox-<状态>/silvics.sqlite --env SILVICS_VAULT=$BASE/sandbox-<状态>/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=<场景> --env SILVICS_WINDOW_SIZE=1400x900; screencapture -x -o -l$(wininfo <pid> | awk "{print \$1}") out.png
defaults write com.silvics.app.capture102i67 silvics.nav.lastState -data <旧快照 JSON 的 hex>   # {"active":"journal","modules":{...,"journal":{"scope":"journal:todos"},...}}；启动后读回已被改写成 tasks + task:inline + journal:today
```

## 证据图

### 01 日记模块没有「待办总览」子栏

<img src="artifacts/01-日记模块整窗.png" alt="01-日记模块没有待办总览子栏" width="640">

[原图](artifacts/01-日记模块整窗.png) · 通过 · 判据 日记模块的范围列只有 今天 / 全部日记 / 模板 三项，没有「待办总览」；模块菜单、日记列表与正文照常

状态矩阵 日记模块：范围列只剩今天 / 全部日记 / 模板

### 02 日记模块没有「待办总览」子栏（范围列 2x）

<img src="artifacts/02-日记范围列-2x.png" alt="02-日记模块没有待办总览子栏范围列-2x" width="376">

[原图](artifacts/02-日记范围列-2x.png) · 通过 · 判据 2x 放大：范围列只有 今天 / 全部日记 / 模板 三项，计数照常（1 / 1 / 0），没有「待办总览」

细节放大 1 块 x2

### 03 旧的「待办总览」入口迁到待办·行内待办

<img src="artifacts/03-迁移-两条旧入口落到行内待办.png" alt="03-旧的待办总览入口迁到待办行内待办" width="720">

[原图](artifacts/03-迁移-两条旧入口落到行内待办.png) · 通过 · 判据 旧快照里 journal:todos 存的「待办总览」启动后落在待办模块「行内待办」，列出同一批日记行内待办；旧 SILVICS_SHOW=journal-todos 也落在同一处；都不崩、都不停在空页面；启动时快照被改写成 tasks + task:inline + journal:today

旧导航快照 journal:todos / 旧 SILVICS_SHOW=journal-todos

### 04 🚧 出现在待办列表

<img src="artifacts/04-待办列表-进行中-2x.png" alt="04--出现在待办列表" width="640">

[原图](artifacts/04-待办列表-进行中-2x.png) · 通过 · 判据 进行中组的行首图形是 🚧，同列的 ⏳ / ⬜ / 🧪 不受影响；行高与到期列不变

细节放大 1 块 x2

### 05 🚧 出现在待办详情状态控件

<img src="artifacts/05-待办详情-状态控件-2x.png" alt="05--出现在待办详情状态控件" width="640">

[原图](artifacts/05-待办详情-状态控件-2x.png) · 通过 · 判据 详情顶部状态控件显示「🚧 进行中」，标签仍写「进行中」，到期日与清除按钮照常

细节放大 1 块 x2

### 06 🚧 出现在日记任务行行首

<img src="artifacts/06-日记任务行-进行中-2x.png" alt="06--出现在日记任务行行首" width="368">

[原图](artifacts/06-日记任务行-进行中-2x.png) · 通过 · 判据 日记里「排查导出超时」这一行的行首是 🚧；其余状态仍是空框 / ⏳ / ✓ / 🧪，正文一字不改

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-日记模块整窗.png` | 状态矩阵 日记模块：范围列只剩今天 / 全部日记 / 模板 | — |
| `artifacts/02-日记范围列-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/03-迁移-两条旧入口落到行内待办.png` | 旧导航快照 journal:todos / 旧 SILVICS_SHOW=journal-todos | — |
| `artifacts/04-待办列表-进行中-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/05-待办详情-状态控件-2x.png` | 细节放大 1 块 x2 | — |
| `artifacts/06-日记任务行-进行中-2x.png` | 细节放大 1 块 x2 | — |

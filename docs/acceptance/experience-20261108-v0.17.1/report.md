# silvics · issue-94-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 81f4703 |
| 验收时间 | 2026-12-08 21:48 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug / 苔绿浅色 / 屏幕锁定下离屏渲染 |
| 数据 | 沙箱库 + 沙箱 vault，SILVICS_NO_SYNC=1 |
| 缓存版本 | 待确认 |
| 验收人 | agent |

## 结论

通过 7 项，不通过 0 项，待确认 0 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 待办列表状态图标 | 六种状态在列表行图标槽里用 emoji 表达，互不相同；行高不变 | 通过 | `artifacts/01-tasks-list.png` |
| 02 | 02 日记任务行行尾状态 | 进行中/测试中 行尾显示「🔄 进行中」「🧪 测试中」；正文一字不改 | 通过 | `artifacts/02-journal-task-row.png` |
| 03 | 03 退出重开回到上次页面 | 同一沙箱两次启动：模块、范围、选中的待办都不变；两张图逐字节一致 | 通过 | `artifacts/03-restart-same-page.png` |
| 04 | 04 重开还原的对照 | 没有存储时回到默认（笔记模块）；有存储时才回到待办模块，说明还原确实生效而不是巧合 | 通过 | `artifacts/04-restart-control.png` |
| 05 | 05 新建笔记后链接样式当场刷新 | 同一份正文、同一个新建动作：旧代码 [[test]] 停在 danglingText，修复后当场是 linkText；两者与「切页后」逐字节比对 | 通过 | `artifacts/05-link-restyle.png` |
| 06 | 06 待办列表 emoji 细节 3x | ⏳ 待整理 / ⬜ 待办 / 🔄 进行中 / 🧪 测试中 四个 emoji 在 16 pt 图标槽内居中、不撑高行、四个互不相同 | 通过 | `artifacts/06-tasks-emoji-zoom.png` |
| 07 | 07 详情状态控件 4x | 状态控件显示「emoji + 中文名」，与列表、正文行尾同一份 TaskStatus.emoji | 通过 | `artifacts/07-status-control-zoom.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 01 待办列表「待办」组的图标槽 | 计划 §5 原定 square(ink2) 图形 | ⬜ emoji（自带颜色的空方框，浅灰） | 待确认 | `artifacts/06-tasks-emoji-zoom.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 08 深色与其他主题 | 本轮只验默认苔绿浅色主题（项目约定：无特别要求不额外取证） |
| 09 状态菜单展开态 | 菜单是 NSMenu 弹出层，离屏渲染抓不到；控件本身的 emoji + 中文名已在用例 07 拍到 |
| 10 FontInstallScriptTests | 屏幕锁定（IOConsoleLocked=Yes）时该用例卡在 scripts/install-fonts.sh 的 open() 上，HEAD 同样复现，与本次改动无关；已用 -skip-testing 跑完其余 1405 项 |
| 11 补全新建与转为待办入口 | 与用例 05 共用同一条 updateNSView → syncEditorState 路径，只做了代码走查，未各拍一张 |

## 复现命令

```bash
open .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=/tmp/sb/silvics.sqlite --env SILVICS_VAULT=/tmp/sb/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=tasks --env SILVICS_CAPTURE=/tmp/out/tasks.png
open .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=/tmp/sb/silvics.sqlite --env SILVICS_VAULT=/tmp/sb/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=issue94-demo --env SILVICS_94_STEP=panel --env SILVICS_CAPTURE=/tmp/out/link.png
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test -skip-testing:SilvicsTests/FontInstallScriptTests
```

## 证据图

### 01 01 待办列表状态图标

<img src="artifacts/01-tasks-list.png" alt="01-01-待办列表状态图标" width="720">

[原图](artifacts/01-tasks-list.png) · 通过 · 差异 5198 px (0.065%) 区块 9 · 判据 六种状态在列表行图标槽里用 emoji 表达，互不相同；行高不变

左：circle.dashed / square / circle.lefthalf.filled / circle.dotted；右：⏳ ⬜ 🔄 🧪

### 02 02 日记任务行行尾状态

<img src="artifacts/02-journal-task-row.png" alt="02-02-日记任务行行尾状态" width="720">

[原图](artifacts/02-journal-task-row.png) · 通过 · 差异 2235 px (0.028%) 区块 4 · 判据 进行中/测试中 行尾显示「🔄 进行中」「🧪 测试中」；正文一字不改

两行任务行：排查导出超时、重跑回归用例

### 03 03 退出重开回到上次页面

<img src="artifacts/03-restart-same-page.png" alt="03-03-退出重开回到上次页面" width="720">

[原图](artifacts/03-restart-same-page.png) · 通过 · 差异 0 px (0.000%) 区块 0 · 判据 同一沙箱两次启动：模块、范围、选中的待办都不变；两张图逐字节一致

md5 均为 75d68fe6；左图 status bar 无差别

### 04 04 重开还原的对照

<img src="artifacts/04-restart-control.png" alt="04-04-重开还原的对照" width="720">

[原图](artifacts/04-restart-control.png) · 通过 · 差异 4549022 px (56.412%) 区块 12 · 判据 没有存储时回到默认（笔记模块）；有存储时才回到待办模块，说明还原确实生效而不是巧合

左：笔记模块、0 条笔记；右：待办模块、选中补一个回滚脚本

### 05 05 新建笔记后链接样式当场刷新

<img src="artifacts/05-link-restyle.png" alt="05-05-新建笔记后链接样式当场刷新" width="720">

[原图](artifacts/05-link-restyle.png) · 通过 · 差异 642 px (0.008%) 区块 1 · 判据 同一份正文、同一个新建动作：旧代码 [[test]] 停在 danglingText，修复后当场是 linkText；两者与「切页后」逐字节比对

像素：旧 (111,111,121)；修复后 (24,96,63)

### 06 06 待办列表 emoji 细节 3x

<img src="artifacts/06-tasks-emoji-zoom.png" alt="06-06-待办列表-emoji-细节-3x" width="362">

[原图](artifacts/06-tasks-emoji-zoom.png) · 通过 · 判据 ⏳ 待整理 / ⬜ 待办 / 🔄 进行中 / 🧪 测试中 四个 emoji 在 16 pt 图标槽内居中、不撑高行、四个互不相同

细节放大 1 块 x3

### 07 07 详情状态控件 4x

<img src="artifacts/07-status-control-zoom.png" alt="07-07-详情状态控件-4x" width="720">

[原图](artifacts/07-status-control-zoom.png) · 通过 · 判据 状态控件显示「emoji + 中文名」，与列表、正文行尾同一份 TaskStatus.emoji

细节放大 1 块 x4

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-tasks-list.png` | 左：circle.dashed / square / circle.lefthalf.filled / circle.dotted；右：⏳ ⬜ 🔄 🧪 | 差异 5198 px (0.065%) 区块 9 |
| `artifacts/02-journal-task-row.png` | 两行任务行：排查导出超时、重跑回归用例 | 差异 2235 px (0.028%) 区块 4 |
| `artifacts/03-restart-same-page.png` | md5 均为 75d68fe6；左图 status bar 无差别 | 差异 0 px (0.000%) 区块 0 |
| `artifacts/04-restart-control.png` | 左：笔记模块、0 条笔记；右：待办模块、选中补一个回滚脚本 | 差异 4549022 px (56.412%) 区块 12 |
| `artifacts/05-link-restyle.png` | 像素：旧 (111,111,121)；修复后 (24,96,63) | 差异 642 px (0.008%) 区块 1 |
| `artifacts/06-tasks-emoji-zoom.png` | 细节放大 1 块 x3 | — |
| `artifacts/07-status-control-zoom.png` | 细节放大 1 块 x4 | — |

# silvics · feat/issue-90-create 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | ac3bfcb |
| 验收时间 | 2026-12-08 11:29 CST |
| 环境 | macOS 27 / Xcode 27.2 / 苔绿浅色 / 480 宽面板 |
| 数据 | 沙箱库 + 沙箱 vault（模板演示） |
| 缓存版本 | 待确认 |
| 验收人 | agent |

## 结论

通过 6 项，不通过 0 项，待确认 0 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 新建待办面板：改前 vs 改后 | 改后多出类型分段控件、状态与到期；模板下拉保留；无结构性错位 | 通过 | `artifacts/01-panel-before-after.png` |
| 02 | 02 新建待办面板：默认值 vs 全部选项 | 默认是空白模板 + 待办 + 未设到期；选模板、状态、到期后三项都显示当前值 | 通过 | `artifacts/02-panel-task-defaults.png` |
| 03 | 03 新建面板：笔记默认 vs 待办默认 | 从笔记侧打开默认笔记、只有标题；从待办侧打开默认待办、多出模板/状态/到期 | 通过 | `artifacts/03-panel-note-vs-task.png` |
| 04 | 04 日记待办行入口：面板与确认后的行内效果 | 面板标题预填该行链接文字并给上下文提示；确认后这一行原地变成带复选框的待办行，不跳走 | 通过 | `artifacts/04-row-entry-result.png` |
| 05 | 05 状态与到期（3x 放大） | 状态菜单与到期按钮同一行、右对齐；到期显示 yyyy-MM-dd，与 frontmatter 一致 | 通过 | `artifacts/05-status-due-4x.png` |
| 06 | 06 面板状态矩阵（4 态） | 四种入口的默认值与可用项都不同，且都能建；没有空态、缺失标签或错位 | 通过 | `artifacts/06-state-matrix.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 新建面板的状态选项 | 计划 §5 原写六项；本次已在 §16 写明「新建时只列四个未完成状态」 | 新建面板四个未完成状态；详情页仍是六项 | 已修复 | `artifacts/02-panel-task-defaults.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 07 日期日历浮层 | App 自绘截图通道拍不出 popover 背景，只有两三个数字；只拍按钮态（见 05） |
| 08 面板取消后补 ]] | 浮层收起与补字在同一帧完成，截图通道抓不到中间态；由单测 testC11CancelClosesHalfTypedLinkWithoutCreating 覆盖 |
| 09 批量全部转为待办 | 按 UX-11 保留原路径，不走面板，本次无改动 |
| 10 深色 / 其他主题 | 按项目约定验收只出默认主题（苔绿浅色） |

## 复现命令

```bash
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test
open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=/tmp/silvics-90-sandbox/new-task-panel/silvics.sqlite --env SILVICS_VAULT=/tmp/silvics-90-sandbox/new-task-panel/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=new-task-panel --env SILVICS_CAPTURE=/tmp/reports/issue90/new-task-panel.png --env SILVICS_TASK_TEMPLATE=周会准备 --env SILVICS_TASK_STATUS=work_in_progress --env SILVICS_TASK_DUE=2026-12-06
```

## 证据图

### 01 01 新建待办面板：改前 vs 改后

<img src="artifacts/01-panel-before-after.png" alt="01-01-新建待办面板改前-vs-改后" width="720">

[原图](artifacts/01-panel-before-after.png) · 通过 · 差异 30371 px (17.055%) 区块 9 · 判据 改后多出类型分段控件、状态与到期；模板下拉保留；无结构性错位

改前只有标题与模板；改后同一处多了三项可选项

### 02 02 新建待办面板：默认值 vs 全部选项

<img src="artifacts/02-panel-task-defaults.png" alt="02-02-新建待办面板默认值-vs-全部选项" width="720">

[原图](artifacts/02-panel-task-defaults.png) · 通过 · 判据 默认是空白模板 + 待办 + 未设到期；选模板、状态、到期后三项都显示当前值

同一面板两次拍照，只有选项状态不同

### 03 03 新建面板：笔记默认 vs 待办默认

<img src="artifacts/03-panel-note-vs-task.png" alt="03-03-新建面板笔记默认-vs-待办默认" width="720">

[原图](artifacts/03-panel-note-vs-task.png) · 通过 · 判据 从笔记侧打开默认笔记、只有标题；从待办侧打开默认待办、多出模板/状态/到期

同一个面板，类型不同则选项不同

### 04 04 日记待办行入口：面板与确认后的行内效果

<img src="artifacts/04-row-entry-result.png" alt="04-04-日记待办行入口面板与确认后的行内效果" width="720">

[原图](artifacts/04-row-entry-result.png) · 通过 · 判据 面板标题预填该行链接文字并给上下文提示；确认后这一行原地变成带复选框的待办行，不跳走

左图是面板，右图是确认后同一个日记

### 05 05 状态与到期（3x 放大）

<img src="artifacts/05-status-due-4x.png" alt="05-05-状态与到期3x-放大" width="720">

[原图](artifacts/05-status-due-4x.png) · 通过 · 判据 状态菜单与到期按钮同一行、右对齐；到期显示 yyyy-MM-dd，与 frontmatter 一致

细节放大 1 块 x3

### 06 06 面板状态矩阵（4 态）

<img src="artifacts/06-state-matrix.png" alt="06-06-面板状态矩阵4-态" width="640">

[原图](artifacts/06-state-matrix.png) · 通过 · 判据 四种入口的默认值与可用项都不同，且都能建；没有空态、缺失标签或错位

列数 2×2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-panel-before-after.png` | 改前只有标题与模板；改后同一处多了三项可选项 | 差异 30371 px (17.055%) 区块 9 |
| `artifacts/02-panel-task-defaults.png` | 同一面板两次拍照，只有选项状态不同 | — |
| `artifacts/03-panel-note-vs-task.png` | 同一个面板，类型不同则选项不同 | — |
| `artifacts/04-row-entry-result.png` | 左图是面板，右图是确认后同一个日记 | — |
| `artifacts/05-status-due-4x.png` | 细节放大 1 块 x3 | — |
| `artifacts/06-state-matrix.png` | 列数 2×2 | — |

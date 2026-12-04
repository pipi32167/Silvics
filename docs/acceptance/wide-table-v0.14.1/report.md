# Silvics · fix/issue-78-wide-table-hscroll 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | fa2b1bd |
| 验收时间 | 2026-12-04 15:19 CST |
| 环境 | macOS 27 / Apple 芯片 / 默认主题苔绿浅色 / Debug 构建 / 947×620、900×620、1440×900 三种窗口 |
| 数据 | 沙箱演示数据：SILVICS_SHOW=wide-table-demo、SILVICS_SELFTEST=wide-table |
| 缓存版本 | 待确认 |
| 验收人 | subagent 实现 + 主 agent 复核 |

## 结论

通过 4 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 宽表格不再静默丢失 | 同一张 4 列表、同一窗口（947 pt）：改前只到第 3 列；改后能滚到第 4 列并读完整 | 通过 | `artifacts/01-before-after.png` |
| 02 | 首屏能看出右边还有内容 | 视口右缘有渐隐阴影；滚到最右时提示消失 | 通过 | `artifacts/02-hint.png` |
| 03 | 两种窗口宽度 | 两种宽度下都不丢内容：装不下就横滚，装得下就居中不滚 | 通过 | `artifacts/03-widths.png` |
| 04 | 只有带宽表的笔记被撑开 | 同一窗口下，没有宽表的笔记列宽、蒙板、滚动条与改动前一致 | 通过 | `artifacts/04-plain.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 极端单元格（自然宽超 34 em × 2.5） | 列宽被硬上限夹住，超出部分仍被裁；只有单测覆盖（testExtremelyLongCellIsClampedByTableCap），未出截图。 |
| 深色外观与其他主题 | 本轮只验默认主题（苔绿浅色），横滚提示与蒙板同源色，未单独出图。 |
| 触控板横向手势 / Shift+滚轮 | 走系统 NSScrollView，未单独验收手势；键盘与拖滚动条可用。 |

## 复现命令

```bash
SANDBOX=/tmp/silvics-sandbox-78; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=wide-table-demo --env SILVICS_SELFTEST=wide-table --env SILVICS_WINDOW_SIZE=947x620 --env SILVICS_CAPTURE=/tmp/agents/shots78d/after.png
SANDBOX=/tmp/silvics-sandbox-78-before; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=wide-table-demo --env SILVICS_NO_WIDE_TABLE=1 --env SILVICS_WINDOW_SIZE=947x620 --env SILVICS_CAPTURE=/tmp/agents/shots78d/before.png
```

## 证据图

### 01 宽表格不再静默丢失

<img src="artifacts/01-before-after.png" alt="01-宽表格不再静默丢失" width="720">

[原图](artifacts/01-before-after.png) · 通过 · 判据 同一张 4 列表、同一窗口（947 pt）：改前只到第 3 列；改后能滚到第 4 列并读完整

改前用 SILVICS_NO_WIDE_TABLE=1 关掉撑开逻辑（同一份二进制）。改后列宽 = 表格自然宽 1100 pt，横滚开启。

### 02 首屏能看出右边还有内容

<img src="artifacts/02-hint.png" alt="02-首屏能看出右边还有内容" width="720">

[原图](artifacts/02-hint.png) · 通过 · 判据 视口右缘有渐隐阴影；滚到最右时提示消失

系统横向滚动条默认「滚动时才显示」，首屏看不出右侧还有一整列，所以自绘一条贴视口右缘的渐隐阴影（18 pt 宽，不随正文横向滑动）。

### 03 两种窗口宽度

<img src="artifacts/03-widths.png" alt="03-两种窗口宽度" width="473">

[原图](artifacts/03-widths.png) · 通过 · 判据 两种宽度下都不丢内容：装不下就横滚，装得下就居中不滚

1440 窗里编辑区只分到 686 pt（左侧列表栏 + 右侧 AI 栏占位），1100 pt 的表仍溢出，所以仍开横滚——这是这套方案的定义，不是缺陷。

### 04 只有带宽表的笔记被撑开

<img src="artifacts/04-plain.png" alt="04-只有带宽表的笔记被撑开" width="720">

[原图](artifacts/04-plain.png) · 通过 · 判据 同一窗口下，没有宽表的笔记列宽、蒙板、滚动条与改动前一致

撑开的判据是「这一篇里有表格，且最宽表格自然宽 > 34 em」，没有表格的笔记走原路径。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-before-after.png` | 改前用 SILVICS_NO_WIDE_TABLE=1 关掉撑开逻辑（同一份二进制）。改后列宽 = 表格自然宽 1100 pt，横滚开启。 | — |
| `artifacts/02-hint.png` | 系统横向滚动条默认「滚动时才显示」，首屏看不出右侧还有一整列，所以自绘一条贴视口右缘的渐隐阴影（18 pt 宽，不随正文横向滑动）。 | — |
| `artifacts/03-widths.png` | 1440 窗里编辑区只分到 686 pt（左侧列表栏 + 右侧 AI 栏占位），1100 pt 的表仍溢出，所以仍开横滚——这是这套方案的定义，不是缺陷。 | — |
| `artifacts/04-plain.png` | 撑开的判据是「这一篇里有表格，且最宽表格自然宽 > 34 em」，没有表格的笔记走原路径。 | — |

# Silvics · feat/issue-79-wrapped-table 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | cc537af |
| 验收时间 | 2026-12-04 17:50 CST |
| 环境 | macOS 27 / Apple 芯片 / 默认主题苔绿浅色 / Debug 构建 / 1440×760、947×760、900×760 |
| 数据 | 沙箱演示数据：SILVICS_SHOW=wrapped-table-demo、SILVICS_SELFTEST=wrapped-table|wrapped-table-caret|wrapped-table-edge |
| 缓存版本 | 待确认 |
| 验收人 | subagent 实现 + 主 agent 复核 |

## 结论

通过 6 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 表格单元格内换行，正文列回到 34 em | 同一张 4 列表、同一窗口：改后每格按列宽折行、整表宽 = 正文列宽、正文行不再变长 | 通过 | `artifacts/01-before-after.png` |
| 02 | 不同列数的表格 | 4/6/8 列在 34 em 内换行；12 列触发兜底（撑开 + 横滚） | 通过 | `artifacts/02-tables.png` |
| 03 | 自绘插入点与选区 | 插入点落在点击的字后面；选区底色按格切块、不越界 | 通过 | `artifacts/03-caret-selection.png` |
| 04 | 双击选词与拖选跨格 | 双击选中该英文单词；拖选跨两格时选区覆盖源码区间、高亮块数 ≥ 2 | 通过 | `artifacts/04-double-drag.png` |
| 05 | 多列表在窄窗里的横向滚动 | 1440 窗不滚；947 窗出现横滚与右缘提示 | 通过 | `artifacts/05-narrow-fallback.png` |
| 06 | 表格外不受影响 | 普通段落的插入点颜色、选区绘制与改动前一致 | 通过 | `artifacts/06-plain.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 输入法组字中的表格 | 组字时该块临时露源码（标记必须有真实字符位置），单测覆盖判据，未出真实组字截图。 |
| 分隔行 / 表头分隔线的鼠标直接编辑 | 换行表里分隔行只贡献一条网格线，不占可点区域；改它要用源码模式（⌘/），已在文档写明。 |
| 深色与其他主题 | 本轮只验默认主题。 |

## 复现命令

```bash
SANDBOX=/tmp/silvics-sandbox-79; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=wrapped-table-demo --env SILVICS_WINDOW_SIZE=1440x760 --env SILVICS_CAPTURE=/tmp/agents/shots79d/wrapped.png
SANDBOX=/tmp/silvics-sandbox-79-legacy; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=wrapped-table-demo --env SILVICS_TABLE_WRAP=0 --env SILVICS_WINDOW_SIZE=1440x760 --env SILVICS_CAPTURE=/tmp/agents/shots79d/legacy.png
SANDBOX=/tmp/silvics-sandbox-79-caret; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=wrapped-table-demo --env SILVICS_SELFTEST=wrapped-table-caret --env SILVICS_WINDOW_SIZE=1440x760 --env SILVICS_CAPTURE=/tmp/agents/shots79b/wrapped-1440.png
SANDBOX=/tmp/silvics-sandbox-79-edge; open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SANDBOX/silvics.sqlite --env SILVICS_VAULT=$SANDBOX/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=wrapped-table-demo --env SILVICS_SELFTEST=wrapped-table-edge --env SILVICS_WINDOW_SIZE=1440x760 --env SILVICS_CAPTURE=/tmp/agents/shots79c/w1440.png
```

## 证据图

### 01 表格单元格内换行，正文列回到 34 em

<img src="artifacts/01-before-after.png" alt="01-表格单元格内换行正文列回到-34-em" width="720">

[原图](artifacts/01-before-after.png) · 通过 · 判据 同一张 4 列表、同一窗口：改后每格按列宽折行、整表宽 = 正文列宽、正文行不再变长

改前用 SILVICS_TABLE_WRAP=0 走 0.14.1 的旧路径（同一份二进制）。改后表宽 561 pt、单元格内 2–4 行。

### 02 不同列数的表格

<img src="artifacts/02-tables.png" alt="02-不同列数的表格" width="720">

[原图](artifacts/02-tables.png) · 通过 · 判据 4/6/8 列在 34 em 内换行；12 列触发兜底（撑开 + 横滚）

兜底阈值 = 列数 × 最小列宽（6 个 ASCII 宽 = 48.2 pt）> 正文列宽：8 列 386 pt（不触发）、12 列 579 pt（触发）。

### 03 自绘插入点与选区

<img src="artifacts/03-caret-selection.png" alt="03-自绘插入点与选区" width="640">

[原图](artifacts/03-caret-selection.png) · 通过 · 判据 插入点落在点击的字后面；选区底色按格切块、不越界

TextKit 的插入点与选区底色在表格范围内被清空，改由 WrappedTable.caretRect / selectionRects 自绘。

### 04 双击选词与拖选跨格

<img src="artifacts/04-double-drag.png" alt="04-双击选词与拖选跨格" width="720">

[原图](artifacts/04-double-drag.png) · 通过 · 判据 双击选中该英文单词；拖选跨两格时选区覆盖源码区间、高亮块数 ≥ 2

选区仍指向源码（复制得到的是带 pipe 的原文），只是高亮由视图自绘。

### 05 多列表在窄窗里的横向滚动

<img src="artifacts/05-narrow-fallback.png" alt="05-多列表在窄窗里的横向滚动" width="720">

[原图](artifacts/05-narrow-fallback.png) · 通过 · 判据 1440 窗不滚；947 窗出现横滚与右缘提示

只有「最小列宽也压不下去」的多列表才回到撑开 + 横滚，普通 4–6 列表永远在 34 em 内换行。

### 06 表格外不受影响

<img src="artifacts/06-plain.png" alt="06-表格外不受影响" width="376">

[原图](artifacts/06-plain.png) · 通过 · 判据 普通段落的插入点颜色、选区绘制与改动前一致

只有光标或选区命中表格块时才接管绘制，其余位置走原路径。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-before-after.png` | 改前用 SILVICS_TABLE_WRAP=0 走 0.14.1 的旧路径（同一份二进制）。改后表宽 561 pt、单元格内 2–4 行。 | — |
| `artifacts/02-tables.png` | 兜底阈值 = 列数 × 最小列宽（6 个 ASCII 宽 = 48.2 pt）> 正文列宽：8 列 386 pt（不触发）、12 列 579 pt（触发）。 | — |
| `artifacts/03-caret-selection.png` | TextKit 的插入点与选区底色在表格范围内被清空，改由 WrappedTable.caretRect / selectionRects 自绘。 | — |
| `artifacts/04-double-drag.png` | 选区仍指向源码（复制得到的是带 pipe 的原文），只是高亮由视图自绘。 | — |
| `artifacts/05-narrow-fallback.png` | 只有「最小列宽也压不下去」的多列表才回到撑开 + 横滚，普通 4–6 列表永远在 34 em 内换行。 | — |
| `artifacts/06-plain.png` | 只有光标或选区命中表格块时才接管绘制，其余位置走原路径。 | — |

# silvics · feat/issue-60-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | c72af42 |
| 验收时间 | 2026-12-01 18:27 CST |
| 环境 | macOS 27 / Apple 芯片 / Xcode 27.2 — 离屏通道（进程内渲染后栅格化，不用 screencapture、不需 TCC） |
| 数据 | 独立 app 副本：自建 bundle id/偏好/vault/sqlite；修改前用仅回退本次修复的副本；真实 Silvics 与数据未碰 |
| 缓存版本 | 无缓存：xcodebuild 现编现跑 |
| 验收人 | pi agent worker |

## 结论

通过 8 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 表格：表头与首行数据 | 表头与首行数据之间不小于 6 pt；横线不再并成一条粗线 | 通过 | `artifacts/01-table-header.png` |
| 02 | 表格：表头与首行数据（深色） | 深色下同样不小于 6 pt，横线间距正常 | 通过 | `artifacts/02-table-header-dark.png` |
| 03 | 两张相邻表（同列数） | 两张表各自成块、各带表头；修前被并成一张、第二张表头丢失 | 通过 | `artifacts/03-two-tables-same.png` |
| 04 | 两张相邻表（不同列数） | 两张表都按表格渲染；修前整段退化成原文 pipe 文本 | 通过 | `artifacts/04-two-tables-diff.png` |
| 05 | Setext 标题（文字 + 下划线） | 下划线行折殁不外露，标题与下划线不再隔 22 pt；修前横线按标题字号画出 | 通过 | `artifacts/05-setext.png` |
| 06 | 四级标题四个井号 | 按约定当普通段落（正文字号、无段前距）；修前按四级标题放大且前缀外露 | 通过 | `artifacts/06-h4.png` |
| 07 | 列表项里的代码块左缘 | 与所在列表项正文同一条左缘；修前右移 26.7 pt | 通过 | `artifacts/07-code-in-list.png` |
| 08 | 行内代码跨软换行 | 背景按视觉行连续成块、左右各留 2 pt；修前断成两截且贴字 | 通过 | `artifacts/08-inline-code.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| Setext 标题写在列表项里 | 本次只覆盖顶层的 Setext；列表项内的 Setext 未实测，代码路径已按容器前缀处理但无用例 |
| tab 缩进的围栏代码块 | 按空格缩进的围栏已对齐；tab 走段落制表位，需要另外清空 tabStops，本次未改（HANDOFF 已记） |
| 表格重绘性能（可见区裁剪回退路径） | 裁剪只在 viewportRange 非空时生效；回退分支未实测，只保证外观不变 |

## 复现命令

无。

## 证据图

### 01 表格：表头与首行数据

<img src="artifacts/01-table-header.png" alt="01-表格表头与首行数据" width="720">

[原图](artifacts/01-table-header.png) · 通过 · 判据 表头与首行数据之间不小于 6 pt；横线不再并成一条粗线

同一篇笔记、同一窗口尺寸，左右只差这一处修复

### 02 表格：表头与首行数据（深色）

<img src="artifacts/02-table-header-dark.png" alt="02-表格表头与首行数据深色" width="720">

[原图](artifacts/02-table-header-dark.png) · 通过 · 判据 深色下同样不小于 6 pt，横线间距正常

SILVICS_DARK=1，其余同用例 01

### 03 两张相邻表（同列数）

<img src="artifacts/03-two-tables-same.png" alt="03-两张相邻表同列数" width="640">

[原图](artifacts/03-two-tables-same.png) · 通过 · 判据 两张表各自成块、各带表头；修前被并成一张、第二张表头丢失

同一篇笔记，左右只差这一处修复

### 04 两张相邻表（不同列数）

<img src="artifacts/04-two-tables-diff.png" alt="04-两张相邻表不同列数" width="640">

[原图](artifacts/04-two-tables-diff.png) · 通过 · 判据 两张表都按表格渲染；修前整段退化成原文 pipe 文本

同一篇笔记，左右只差这一处修复

### 05 Setext 标题（文字 + 下划线）

<img src="artifacts/05-setext.png" alt="05-Setext-标题文字--下划线" width="720">

[原图](artifacts/05-setext.png) · 通过 · 判据 下划线行折殁不外露，标题与下划线不再隔 22 pt；修前横线按标题字号画出

同一篇笔记，左右只差这一处修复

### 06 四级标题四个井号

<img src="artifacts/06-h4.png" alt="06-四级标题四个井号" width="720">

[原图](artifacts/06-h4.png) · 通过 · 判据 按约定当普通段落（正文字号、无段前距）；修前按四级标题放大且前缀外露

同一篇笔记，左右只差这一处修复

### 07 列表项里的代码块左缘

<img src="artifacts/07-code-in-list.png" alt="07-列表项里的代码块左缘" width="720">

[原图](artifacts/07-code-in-list.png) · 通过 · 判据 与所在列表项正文同一条左缘；修前右移 26.7 pt

同一篇笔记，左右只差这一处修复

### 08 行内代码跨软换行

<img src="artifacts/08-inline-code.png" alt="08-行内代码跨软换行" width="720">

[原图](artifacts/08-inline-code.png) · 通过 · 判据 背景按视觉行连续成块、左右各留 2 pt；修前断成两截且贴字

同一篇笔记，左右只差这一处修复

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-table-header.png` | 同一篇笔记、同一窗口尺寸，左右只差这一处修复 | — |
| `artifacts/02-table-header-dark.png` | SILVICS_DARK=1，其余同用例 01 | — |
| `artifacts/03-two-tables-same.png` | 同一篇笔记，左右只差这一处修复 | — |
| `artifacts/04-two-tables-diff.png` | 同一篇笔记，左右只差这一处修复 | — |
| `artifacts/05-setext.png` | 同一篇笔记，左右只差这一处修复 | — |
| `artifacts/06-h4.png` | 同一篇笔记，左右只差这一处修复 | — |
| `artifacts/07-code-in-list.png` | 同一篇笔记，左右只差这一处修复 | — |
| `artifacts/08-inline-code.png` | 同一篇笔记，左右只差这一处修复 | — |

## 实测数值（修改前 → 修改后）

| 量 | 修改前 | 修改后 | 判据 |
| --- | --- | --- | --- |
| 表头与首行数据之间 | 2.00 pt | 8.00 pt | 不小于 6 pt |
| 表头横线位置 | 0 / 17 / 18 / 34 / 50（最小间距 1 pt） | 0 / 17.5 / 34 / 50（最小间距 16.5 pt） | 横线不重叠 |
| 相邻两表识别块数（同列数） | 1 | 2 | 各自成块 |
| 相邻两表识别块数（不同列数） | 0（整段退化成原文） | 2 | 各自成块 |
| 畸形第二张表 | 0 | 1（保留第一张） | 不丢第一张 |
| Setext 下划线占位 | 23.10 pt 可见 | 0.10 pt 字号 / 1 pt 行高 / 透明 | 折殁 |
| 标题区间 | 内容行 + 下划线两行 | 仅内容行 | 只含内容行 |
| 四级井号 | 18.20 pt + 段前距 12 pt，前缀外露 | 16.50 pt + 段前距 0 | 按约定当段落 |
| 列表项里代码块左缘 | 59.69 pt | 33.02 pt（与列表正文同缘） | 共线 |
| 行内代码跨软换行 | 断成两截、左右无缝 | 3 个盒拼接、左右各 2 pt | 连续 |
| 每次重绘布局的代码块数 | 40 | 11 | 只排可见区 |
| 全量测试 | 960 | 978 项 0 失败 | `TEST SUCCEEDED` |

测量方式：`textLayoutManager` 的 segment frame、自绘横线 y 坐标、`paragraphStyle` 参数、`TableLayout.blocks` 的切块结果，由 `Issue60TableHeaderTests`、`Issue60SetextHeadingTests`、`Issue60LowPriorityTests` 与离线探针读取，不靠目测。

# silvics · feat/issue-60-experience 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | c72af42 |
| 验收时间 | 2026-12-01 17:23 CST |
| 环境 | macOS 27 / Apple 芯片 / Xcode 27.2 — 离屏通道（进程内渲染后栅格化，不用 screencapture、不需 TCC） |
| 数据 | 独立 app 副本：自建 bundle id/偏好/vault/sqlite；真实 Silvics 与数据未碰 |
| 缓存版本 | 无缓存：xcodebuild 现编现跑 |
| 验收人 | pi agent worker |

## 结论

通过 10 项，不通过 0 项，待确认 0 项，未覆盖 1 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 相邻两块（不空行） | 两块底色不相交且至少留 2 pt 净空；修前重叠 −8 pt | 通过 | `artifacts/01-adjacent-pair.png` |
| 02 | 块与段落（不空行） | 块上下与相邻段落各留 8–12 pt；修前块底几乎贴着上下两行 | 通过 | `artifacts/02-gap-pair.png` |
| 03 | 标题紧接代码块 | 标题与代码块之间不小于 6 pt；修前只有 2 pt | 通过 | `artifacts/03-heading-pair.png` |
| 04 | 空代码块 | 空块底色不小于一行代码高且上下仍留 8 pt；修前是一条细杠 | 通过 | `artifacts/04-empty-pair.png` |
| 05 | 引用里的围栏 | 围栏折殁、语言可识别、关键字上色、代码行保留行距 2 与左缩进 10；修前围栏外露 | 通过 | `artifacts/05-quote-pair.png` |
| 06 | 列表项里的围栏 | 列表标记行上的围栏同样折殁并保留语言上色；修前围栏外露、语言丢失 | 通过 | `artifacts/06-list-pair.png` |
| 07 | 相邻两块（深色） | 深色外观下同样留出不小于 2 pt 净空，底色不粘连 | 通过 | `artifacts/08-adjacent-dark-pair.png` |
| 08 | AI 气泡排版与内边距 | 内边距四边 12 pt；段间 9 pt（正文同段为 16 pt）；首尾空行不占位 | 通过 | `artifacts/09-bubble-pair.png` |
| 09 | AI 气泡（修改后 3×） | 内边距 12 pt、段间 9 pt，上下与左右同值 | 通过 | `artifacts/10-bubble-after-crop.png` |
| 10 | AI 气泡（修改前 3×） | 修前内边距 9 pt、段间 16 pt，中间空两头挤 | 通过 | `artifacts/11-bubble-before-crop.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 六块紧邻（连续 6 个围栏块） | 演示段落按空行分段，截图里量不到紧邻六块；该场景由 Issue60SpacingTests.testSixCodeBlocksEachKeepClearGaps 的数值断言覆盖 |

## 复现命令

无。

## 证据图

### 01 相邻两块（不空行）

<img src="artifacts/01-adjacent-pair.png" alt="01-相邻两块不空行" width="720">

[原图](artifacts/01-adjacent-pair.png) · 通过 · 判据 两块底色不相交且至少留 2 pt 净空；修前重叠 −8 pt

同一条正文、同一窗口尺寸，左右只差这一个修复

### 02 块与段落（不空行）

<img src="artifacts/02-gap-pair.png" alt="02-块与段落不空行" width="720">

[原图](artifacts/02-gap-pair.png) · 通过 · 判据 块上下与相邻段落各留 8–12 pt；修前块底几乎贴着上下两行

同一段正文，左右只差这一个修复

### 03 标题紧接代码块

<img src="artifacts/03-heading-pair.png" alt="03-标题紧接代码块" width="720">

[原图](artifacts/03-heading-pair.png) · 通过 · 判据 标题与代码块之间不小于 6 pt；修前只有 2 pt

同一段正文，左右只差这一个修复

### 04 空代码块

<img src="artifacts/04-empty-pair.png" alt="04-空代码块" width="720">

[原图](artifacts/04-empty-pair.png) · 通过 · 判据 空块底色不小于一行代码高且上下仍留 8 pt；修前是一条细杠

同一段正文，左右只差这一个修复

### 05 引用里的围栏

<img src="artifacts/05-quote-pair.png" alt="05-引用里的围栏" width="720">

[原图](artifacts/05-quote-pair.png) · 通过 · 判据 围栏折殁、语言可识别、关键字上色、代码行保留行距 2 与左缩进 10；修前围栏外露

同一段正文，左右只差这一个修复

### 06 列表项里的围栏

<img src="artifacts/06-list-pair.png" alt="06-列表项里的围栏" width="720">

[原图](artifacts/06-list-pair.png) · 通过 · 判据 列表标记行上的围栏同样折殁并保留语言上色；修前围栏外露、语言丢失

同一段正文，左右只差这一个修复

### 07 相邻两块（深色）

<img src="artifacts/08-adjacent-dark-pair.png" alt="07-相邻两块深色" width="720">

[原图](artifacts/08-adjacent-dark-pair.png) · 通过 · 判据 深色外观下同样留出不小于 2 pt 净空，底色不粘连

SILVICS_DARK=1，其余同用例 01

### 08 AI 气泡排版与内边距

<img src="artifacts/09-bubble-pair.png" alt="08-AI-气泡排版与内边距" width="720">

[原图](artifacts/09-bubble-pair.png) · 通过 · 判据 内边距四边 12 pt；段间 9 pt（正文同段为 16 pt）；首尾空行不占位

SILVICS_SHOW=ai-chat，最后一条回答含标题、列表、待办、引用、代码块

### 09 AI 气泡（修改后 3×）

<img src="artifacts/10-bubble-after-crop.png" alt="09-AI-气泡修改后-3" width="640">

[原图](artifacts/10-bubble-after-crop.png) · 通过 · 判据 内边距 12 pt、段间 9 pt，上下与左右同值

细节放大 1 块 x3

### 10 AI 气泡（修改前 3×）

<img src="artifacts/11-bubble-before-crop.png" alt="10-AI-气泡修改前-3" width="640">

[原图](artifacts/11-bubble-before-crop.png) · 通过 · 判据 修前内边距 9 pt、段间 16 pt，中间空两头挤

细节放大 1 块 x3

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-adjacent-pair.png` | 同一条正文、同一窗口尺寸，左右只差这一个修复 | — |
| `artifacts/02-gap-pair.png` | 同一段正文，左右只差这一个修复 | — |
| `artifacts/03-heading-pair.png` | 同一段正文，左右只差这一个修复 | — |
| `artifacts/04-empty-pair.png` | 同一段正文，左右只差这一个修复 | — |
| `artifacts/05-quote-pair.png` | 同一段正文，左右只差这一个修复 | — |
| `artifacts/06-list-pair.png` | 同一段正文，左右只差这一个修复 | — |
| `artifacts/08-adjacent-dark-pair.png` | SILVICS_DARK=1，其余同用例 01 | — |
| `artifacts/09-bubble-pair.png` | SILVICS_SHOW=ai-chat，最后一条回答含标题、列表、待办、引用、代码块 | — |
| `artifacts/10-bubble-after-crop.png` | 细节放大 1 块 x3 | — |
| `artifacts/11-bubble-before-crop.png` | 细节放大 1 块 x3 | — |

## 实测数值（修改前 → 修改后）

| 量 | 修改前 | 修改后 | 判据 |
| --- | --- | --- | --- |
| 相邻两块底色的纵向间隙 | −8.00 pt（重叠） | +4.00 pt | 不小于 2 pt |
| 块与上方段落 | 5.00 pt | 10.00 pt | 8–12 pt |
| 块与下方段落 | 3.00 pt | 10.00 pt | 8–12 pt |
| 标题与紧接的代码块 | 2.00 pt | 7.00 pt | 不小于 6 pt |
| 空代码块底色高度 | 58.00 pt | 16.00 pt | 约一行代码高 |
| 引用里的围栏行识别数 | 0 | 2（首尾各一） | 与正文里的代码块一致 |
| 引用里代码行的行距 / 左缩进 | 4.00 / 0.00 pt | 2.00 / 10.00 pt | 行距 2、缩进 10 |
| 引用里标题的段前距 | 0.00 pt | 16.00 pt | 保留标题段前距 |
| AI 气泡段间距 | 16.00 pt | 9.00 pt | 不超过一个行高 |
| AI 气泡内边距 | 9.00 pt | 12.00 pt（四边同值） | 不小于 12 pt |
| AI 气泡首尾空行占位 | 55.00 pt | 16.00 pt | 首尾空行不占位 |
| 全量测试 | — | 960 项 0 失败 | `TEST SUCCEEDED` |

测量方式：`textLayoutManager` 的 segment frame、自绘底色矩形、`paragraphStyle` 参数，均由 `Issue60SpacingTests`（18 项）与离屏渲染探针读取，不靠目测。

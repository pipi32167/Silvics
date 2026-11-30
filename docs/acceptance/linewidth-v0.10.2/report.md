# Silvics · feat/linewidth-issue57 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 159b559 |
| 验收时间 | 2026-11-30 16:51 CST |
| 环境 | macOS 27 / Xcode 27.2 / Swift 6.4 / Debug / Apple 芯片 / 离屏通道 2× 像素 |
| 数据 | SILVICS_DB + SILVICS_VAULT 指向 /tmp 临时库；《纯汉字量尺》= 200 个「甲」；演示库 SILVICS_SEED=1（27 篇，含列表 / 表格 / 代码块 / 剪藏 3 篇） |
| 缓存版本 | 无（离屏通道单进程渲染，不复用任何截图缓存） |
| 验收人 | worker |

## 结论

通过 10 项，不通过 0 项，待确认 0 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 2560×1500 开 / 关 | 开=文字列宽 561 pt、纯汉字首行 34 字；关=铺满 1734 pt（容器宽 = 视图宽 1790 − 2×28） | 通过 | `artifacts/01-2560-on-off.png` |
| 02 | 1280×900 开 / 关（上限不起作用） | 编辑区只有 510 pt，可用文字宽 444 < 上限 561，开与关逐像素一致（差异 0 px） | 通过 | `artifacts/02-1280-on-off.png` |
| 03 | 正文字号 13 / 16.5 / 19（2560 宽，开） | 文字列宽 = 34 em：442 / 561 / 646 pt（TRACE 实录同值），纯汉字首行都是 34 字 | 通过 | `artifacts/03-body-sizes.png` |
| 04 | 块级装饰跟着列宽走：嵌套列表 / 待办 / 引用（2560 宽，开） | 项目符号、复选框、引用竖线都落在列内（正文左缘 1005 pt、列右缘 1566 pt），符号挂在 gutter 里不出列 | 通过 | `artifacts/04-block-decorations.png` |
| 07 | 深色外观（2560 宽，开） | 深色下同为文字列 561 pt / 容器宽 571 pt 居中，正文、引用、链接配色正常 | 通过 | `artifacts/07-dark.png` |
| 08 | 设置 → 外观 →「限制正文行宽」开关（开 / 关） | 「文字」分组末行有开关（accessibilityIdentifier=line-width-toggle）与说明文案；开 / 关两态都截到 | 通过 | `artifacts/08-settings-toggle.png` |
| 09 | AI 气泡正文不被列宽接管（compact + autoHeight） | 气泡内消息正文按气泡宽度排版，标题 / 列表 / 待办 / 引用 / 行内代码照常显示，没有出现 561 pt 的窄列 | 通过 | `artifacts/09-ai-bubble.png` |
| 10 | 剪藏阅读页（回归） | 剪藏阅读页正文正常显示：标题栏、来源行、正文、右栏 AI 提问都在位，没有被列宽逻辑改坏 | 通过 | `artifacts/10-clip-page.png` |
| 11 | 首行字数：34 个汉字（可复核量法） | 文字宽 561 pt 的首行恰好排下 34 个「甲」；SILVICS_COLUMN_TRACE=1 的日志同一口径记 列宽=561 容器宽=571 首行字数=34 | 通过 | `artifacts/11-first-line-34.png` |
| 12 | 长 URL / 长英文单词 / 中英混排 / 宽表格 / 长代码行（2560 宽，开） | 全部留在 561 pt 列内，不折出列外，不出现横向滚动条 | 通过 | `artifacts/12-edge-cases.png` |

## 偏差清单

无。

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 中文输入法组合态（输入中不越界） | 离屏通道只能用现成正文渲染，模拟不出 IME 组合串；组合期 decorate 逻辑本次未改，风险面只在容器宽，已在 04/12 用静态排版覆盖 |
| 行尾光标 / 双击选词 / 跨列拖选 | 选区高亮由 AppKit 按行片段绘制，离屏通道不产生鼠标事件，无法截图；本次没改选区相关代码 |
| 查找栏高亮定位（⌘F） | 查找栏需要真实窗口焦点，离屏通道挂不上；本次没改查找相关代码 |
| 列外空白点击落光标 | issue #57 待决策项，本次未改鼠标命中逻辑；点列外空白按 AppKit 默认行为处理，未单独取证 |

## 复现命令

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
rm -rf /tmp/lw-db && mkdir -p /tmp/lw-db
SILVICS_DB=/tmp/lw-db/s.sqlite SILVICS_VAULT=/tmp/lw-db/vault SILVICS_EDGE_NOTE=1 SILVICS_OFFSCREEN=/tmp/lw-edge-on.png SILVICS_OFFSCREEN_SIZE=2560x1200 SILVICS_OFFSCREEN_NOTE=行宽边界 SILVICS_APPEARANCE=width=on SILVICS_COLUMN_TRACE=1 .build/Build/Products/Debug/Silvics.app/Contents/MacOS/Silvics
# 关掉上限：把 width=on 换成 width=off；1280 宽：把 2560x1200 换成 1280x900；设置页：另加 SILVICS_OFFSCREEN_SHEET=settings
# 产物目录以 `xcodebuild ... -showBuildSettings | grep CONFIGURATION_BUILD_DIR` 为准；本机的 Xcode 偏好把产物放到 /Volumes/WD_BLACK_2T/tmp/Xcode/Build/Products/Debug
```

## 证据图

### 01 2560×1500 开 / 关

<img src="artifacts/01-2560-on-off.png" alt="01-25601500-开-关" width="720">

[原图](artifacts/01-2560-on-off.png) · 通过 · 差异 126032 px (0.821%) 区块 7 · 判据 开=文字列宽 561 pt、纯汉字首行 34 字；关=铺满 1734 pt（容器宽 = 视图宽 1790 − 2×28）

同一篇《纯汉字量尺》（200 个「甲」）、正文 16.5 pt 衬线、2560×1500 pt 画布 2× 像素。像素量：开=墨迹 1005.5→1561.0 pt（555.5 pt，两侧各约 2.75 pt 字形边距，排版宽 561 pt）、首行 34 字；关=墨迹 424.5→2135.0 pt（1710.5 pt，排版宽 1724 pt）、首行 104 字。

### 02 1280×900 开 / 关（上限不起作用）

<img src="artifacts/02-1280-on-off.png" alt="02-1280900-开-关上限不起作用" width="720">

[原图](artifacts/02-1280-on-off.png) · 通过 · 差异 0 px (0.000%) 区块 0 · 判据 编辑区只有 510 pt，可用文字宽 444 < 上限 561，开与关逐像素一致（差异 0 px）

1280×900 pt 画布 2× 像素。TRACE 开与关都是 列宽=444 / 容器宽=454 / 两侧留白=28 / 首行 26 字；两张 PNG 连字节数都相同（259494）。

### 03 正文字号 13 / 16.5 / 19（2560 宽，开）

<img src="artifacts/03-body-sizes.png" alt="03-正文字号-13-16.5-192560-宽开" width="720">

[原图](artifacts/03-body-sizes.png) · 通过 · 判据 文字列宽 = 34 em：442 / 561 / 646 pt（TRACE 实录同值），纯汉字首行都是 34 字

同一篇《纯汉字量尺》，只改 SILVICS_APPEARANCE=body=。像素量首行墨迹 437.5 / 555.5 / 640.0 pt，汉字 34 / 34 / 34 个。

### 04 块级装饰跟着列宽走：嵌套列表 / 待办 / 引用（2560 宽，开）

<img src="artifacts/04-block-decorations.png" alt="04-块级装饰跟着列宽走嵌套列表-待办-引用2560-宽开" width="562">

[原图](artifacts/04-block-decorations.png) · 通过 · 判据 项目符号、复选框、引用竖线都落在列内（正文左缘 1005 pt、列右缘 1566 pt），符号挂在 gutter 里不出列

细节放大 2 块 x2

### 细节放大 1 块 x2

<img src="artifacts/05-table-grid.png" alt="细节放大-1-块-x2" width="640">

[原图](artifacts/05-table-grid.png) · 

### 细节放大 1 块 x2

<img src="artifacts/06-code-block.png" alt="细节放大-1-块-x2" width="640">

[原图](artifacts/06-code-block.png) · 

### 07 深色外观（2560 宽，开）

<img src="artifacts/07-dark.png" alt="07-深色外观2560-宽开" width="720">

[原图](artifacts/07-dark.png) · 通过 · 判据 深色下同为文字列 561 pt / 容器宽 571 pt 居中，正文、引用、链接配色正常

左图《纯汉字量尺》，右图《中文输入是笔记应用的关键路径》。TRACE 两张都是 列宽=561 / 容器宽=571 / 两侧留白=609。

### 08 设置 → 外观 →「限制正文行宽」开关（开 / 关）

<img src="artifacts/08-settings-toggle.png" alt="08-设置--外观-限制正文行宽开关开-关" width="720">

[原图](artifacts/08-settings-toggle.png) · 通过 · 差异 2564 px (0.157%) 区块 2 · 判据 「文字」分组末行有开关（accessibilityIdentifier=line-width-toggle）与说明文案；开 / 关两态都截到

设置窗口 680×600 pt（2× = 1360×1200）。开：绿色、滑块在右；关：灰色、滑块在左。差异热图两块都落在开关本体上，说明这一页其他像素不动。

### 09 AI 气泡正文不被列宽接管（compact + autoHeight）

<img src="artifacts/09-ai-bubble.png" alt="09-AI-气泡正文不被列宽接管compact--autoHeight" width="278">

[原图](artifacts/09-ai-bubble.png) · 通过 · 判据 气泡内消息正文按气泡宽度排版，标题 / 列表 / 待办 / 引用 / 行内代码照常显示，没有出现 561 pt 的窄列

细节放大 1 块 x1

### 10 剪藏阅读页（回归）

<img src="artifacts/10-clip-page.png" alt="10-剪藏阅读页回归" width="640">

[原图](artifacts/10-clip-page.png) · 通过 · 判据 剪藏阅读页正文正常显示：标题栏、来源行、正文、右栏 AI 提问都在位，没有被列宽逻辑改坏

窗口通道 SILVICS_CAPTURE + SILVICS_SELECT_CLIP：离屏通道的 SILVICS_OFFSCREEN_NOTE 只在 summaries 里找，剪藏不在其列，所以这一张走窗口通道（1400×900 窗口，屏幕装得下）。

### 11 首行字数：34 个汉字（可复核量法）

<img src="artifacts/11-first-line-34.png" alt="11-首行字数34-个汉字可复核量法" width="720">

[原图](artifacts/11-first-line-34.png) · 通过 · 判据 文字宽 561 pt 的首行恰好排下 34 个「甲」；SILVICS_COLUMN_TRACE=1 的日志同一口径记 列宽=561 容器宽=571 首行字数=34

细节放大 1 块 x2

### 12 长 URL / 长英文单词 / 中英混排 / 宽表格 / 长代码行（2560 宽，开）

<img src="artifacts/12-edge-cases.png" alt="12-长-URL-长英文单词-中英混排-宽表格-长代码行2560-宽开" width="640">

[原图](artifacts/12-edge-cases.png) · 通过 · 判据 全部留在 561 pt 列内，不折出列外，不出现横向滚动条

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-2560-on-off.png` | 同一篇《纯汉字量尺》（200 个「甲」）、正文 16.5 pt 衬线、2560×1500 pt 画布 2× 像素。像素量：开=墨迹 1005.5→1561.0 pt（555.5 pt，两侧各约 2.75 pt 字形边距，排版宽 561 pt）、首行 34 字；关=墨迹 424.5→2135.0 pt（1710.5 pt，排版宽 1724 pt）、首行 104 字。 | 差异 126032 px (0.821%) 区块 7 |
| `artifacts/02-1280-on-off.png` | 1280×900 pt 画布 2× 像素。TRACE 开与关都是 列宽=444 / 容器宽=454 / 两侧留白=28 / 首行 26 字；两张 PNG 连字节数都相同（259494）。 | 差异 0 px (0.000%) 区块 0 |
| `artifacts/03-body-sizes.png` | 同一篇《纯汉字量尺》，只改 SILVICS_APPEARANCE=body=。像素量首行墨迹 437.5 / 555.5 / 640.0 pt，汉字 34 / 34 / 34 个。 | — |
| `artifacts/04-block-decorations.png` | 细节放大 2 块 x2 | — |
| `artifacts/05-table-grid.png` | 细节放大 1 块 x2 | — |
| `artifacts/06-code-block.png` | 细节放大 1 块 x2 | — |
| `artifacts/07-dark.png` | 左图《纯汉字量尺》，右图《中文输入是笔记应用的关键路径》。TRACE 两张都是 列宽=561 / 容器宽=571 / 两侧留白=609。 | — |
| `artifacts/08-settings-toggle.png` | 设置窗口 680×600 pt（2× = 1360×1200）。开：绿色、滑块在右；关：灰色、滑块在左。差异热图两块都落在开关本体上，说明这一页其他像素不动。 | 差异 2564 px (0.157%) 区块 2 |
| `artifacts/09-ai-bubble.png` | 细节放大 1 块 x1 | — |
| `artifacts/10-clip-page.png` | 窗口通道 SILVICS_CAPTURE + SILVICS_SELECT_CLIP：离屏通道的 SILVICS_OFFSCREEN_NOTE 只在 summaries 里找，剪藏不在其列，所以这一张走窗口通道（1400×900 窗口，屏幕装得下）。 | — |
| `artifacts/11-first-line-34.png` | 细节放大 1 块 x2 | — |
| `artifacts/12-edge-cases.png` | 细节放大 1 块 x2 | — |

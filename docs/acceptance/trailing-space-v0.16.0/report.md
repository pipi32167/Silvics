# Silvics · feat/issue-80-trailing-space 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | a56cc87 |
| 验收时间 | 2026-12-04 18:40 CST |
| 环境 | macOS 27.2 / Debug 构建 / 默认主题 苔绿浅色 / 显示缩放 2x / 窗口 1800×1000、1200×800、900×600 |
| 数据 | 沙箱库与沙箱 vault（SILVICS_DB / SILVICS_VAULT / SILVICS_NO_SYNC=1）。演示笔记四行，行尾分别是 1 个半角空格、2 个半角空格、3 个半角空格、1 个全角空格 |
| 缓存版本 | 无缓存，每轮重建 |
| 验收人 | agent（实现与自查由 subagent 提交，主 agent 复核并出正式证据） |

## 结论

通过 6 项，不通过 0 项，待确认 0 项，未覆盖 3 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 去掉编辑区两侧蒙板（1800×1000） | 改前两侧各约 245 pt 灰色平涂、列缘是硬边；改后两侧与纸面同色，正文列不再被灰块夹住 | 通过 | `artifacts/01-veil.png` |
| 02 | 02 行尾空白四种形态（4x 放大） | 1 个空格 1 个圆点；2 个空格画 1 个回车箭头（硬换行语义）；3 个空格 3 个圆点且圆点之间有缝；全角空格颜色更深一档 | 通过 | `artifacts/02-marks.png` |
| 03 | 03 标记只出现在插入点那一行 | 同一篇四行都有行尾空白，只有插入点所在行出现标记；换行后旧行的标记消失、新行出现 | 通过 | `artifacts/03-caret-line.png` |
| 04 | 04 行尾退格一次删净 | 按一次删除键把行尾 3 个空格整段删掉，不是删一个；drill 日志：行尾空白 3→0、全文长度 26→23 | 通过 | `artifacts/04-backspace.png` |
| 05 | 05 两个行尾空格画回车箭头（硬换行） | 行尾正好 2 个半角空格 = Markdown 硬换行，画一个回车箭头而不是两个圆点；drill 日志：圆点=1 标记=hardBreak | 通过 | `artifacts/05-hardbreak.png` |
| 06 | 06 窄窗 900×600 无回退 | 窄窗下列宽退化成可用宽、改前就没有蒙板；改后布局与行宽一致，没有出现新空白或裁切 | 通过 | `artifacts/06-narrow.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 取证图左侧模块导航栏 | 导航栏应有底色与图标 | 离屏抓取渲成黑底 | 设计稿未覆盖 | `artifacts/01-veil.png` |
| 行尾 3 个空格的圆点间距 | 3 个可数的圆点 | 首版直径 4 pt ≈ 空格推进宽 4.1 pt，三颗粘成一条灰杠 | 已修复 | `artifacts/02-marks.png` |
| 全角空格与普通空格的区分 | 全角空格更深一档 | 首版 alpha 0.55 对 0.32，出图看不出差别 | 已修复 | `artifacts/02-marks.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 深色外观的标记颜色 | 按项目约定本轮只验默认主题（苔绿浅色）。深色下 46%/70% 两档由单测断言取值，未出深色截图。 |
| 软换行行的行尾标记落点 | 标记纵向取 TextKit 2 视觉行片段中线、横向取字符实际 x，几何由单测覆盖；没有造「长行折行 + 行尾空格」的截图夹具。 |
| 行尾退格的撤销与重做 | 删除走 shouldChangeText → replaceCharacters → didChangeText，与折叠前缀删除同一条路；单测只断言改动区间，没在真机按 ⌘Z / ⌘⇧Z 截图。 |

## 复现命令

```bash
cd ~/work/dev/Silvics-issue-80 && export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test 2>&1 | grep -E "Executed [0-9]+ tests|TEST (SUCCEEDED|FAILED)"
SB=/tmp/silvics-sandbox-80; rm -rf $SB; mkdir -p $SB; open -n -a .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=$SB/silvics.sqlite --env SILVICS_VAULT=$SB/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=space-demo --env SILVICS_CARET=三个空格 --env SILVICS_CAPTURE=/tmp/space.png
SB=/tmp/silvics-sandbox-80-drill; rm -rf $SB; mkdir -p $SB; SILVICS_DB=$SB/silvics.sqlite SILVICS_VAULT=$SB/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=space-demo SILVICS_SELFTEST=space-delete SILVICS_CAPTURE=/tmp/drill.png .build/Build/Products/Debug/Silvics.app/Contents/MacOS/Silvics
```

## 证据图

### 01 01 去掉编辑区两侧蒙板（1800×1000）

<img src="artifacts/01-veil.png" alt="01-01-去掉编辑区两侧蒙板18001000" width="720">

[原图](artifacts/01-veil.png) · 通过 · 差异 448625 px (37.687%) 区块 2 · 判据 改前两侧各约 245 pt 灰色平涂、列缘是硬边；改后两侧与纸面同色，正文列不再被灰块夹住

改前：两侧 6% 平涂蒙板 / 改后：去掉蒙板

### 02 02 行尾空白四种形态（4x 放大）

<img src="artifacts/02-marks.png" alt="02-02-行尾空白四种形态4x-放大" width="720">

[原图](artifacts/02-marks.png) · 通过 · 判据 1 个空格 1 个圆点；2 个空格画 1 个回车箭头（硬换行语义）；3 个空格 3 个圆点且圆点之间有缝；全角空格颜色更深一档

状态矩阵 行尾 1 个空格 / 行尾 2 个空格（硬换行） / 行尾 3 个空格 / 行尾 1 个全角空格

### 03 03 标记只出现在插入点那一行

<img src="artifacts/03-caret-line.png" alt="03-03-标记只出现在插入点那一行" width="720">

[原图](artifacts/03-caret-line.png) · 通过 · 判据 同一篇四行都有行尾空白，只有插入点所在行出现标记；换行后旧行的标记消失、新行出现

插入点在第 1 行 / 插入点在第 3 行

### 04 04 行尾退格一次删净

<img src="artifacts/04-backspace.png" alt="04-04-行尾退格一次删净" width="720">

[原图](artifacts/04-backspace.png) · 通过 · 判据 按一次删除键把行尾 3 个空格整段删掉，不是删一个；drill 日志：行尾空白 3→0、全文长度 26→23

退格前：行尾 3 个空格 / 按一次退格后

### 05 05 两个行尾空格画回车箭头（硬换行）

<img src="artifacts/05-hardbreak.png" alt="05-05-两个行尾空格画回车箭头硬换行" width="640">

[原图](artifacts/05-hardbreak.png) · 通过 · 判据 行尾正好 2 个半角空格 = Markdown 硬换行，画一个回车箭头而不是两个圆点；drill 日志：圆点=1 标记=hardBreak

细节放大 1 块 x5

### 06 06 窄窗 900×600 无回退

<img src="artifacts/06-narrow.png" alt="06-06-窄窗-900600-无回退" width="720">

[原图](artifacts/06-narrow.png) · 通过 · 判据 窄窗下列宽退化成可用宽、改前就没有蒙板；改后布局与行宽一致，没有出现新空白或裁切

改前（900×600，本来就没有蒙板） / 改后（900×600）

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-veil.png` | 改前：两侧 6% 平涂蒙板 / 改后：去掉蒙板 | 差异 448625 px (37.687%) 区块 2 |
| `artifacts/02-marks.png` | 状态矩阵 行尾 1 个空格 / 行尾 2 个空格（硬换行） / 行尾 3 个空格 / 行尾 1 个全角空格 | — |
| `artifacts/03-caret-line.png` | 插入点在第 1 行 / 插入点在第 3 行 | — |
| `artifacts/04-backspace.png` | 退格前：行尾 3 个空格 / 按一次退格后 | — |
| `artifacts/05-hardbreak.png` | 细节放大 1 块 x5 | — |
| `artifacts/06-narrow.png` | 改前（900×600，本来就没有蒙板） / 改后（900×600） | — |

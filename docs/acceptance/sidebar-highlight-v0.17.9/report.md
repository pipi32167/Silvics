# Silvics · fix/issue-100-sidebar-highlight 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | a3fb609，计划随 0.17.9 发布 |
| 验收时间 | 2026-12-10 13:34 CST |
| 环境 | macOS 27.2 / Xcode 27.2 / Debug ad-hoc / 1280x800 DPR2 / 苔绿浅色 |
| 数据 | fixture vault 11 篇（/tmp/silvics-issue100-fixture-vault 副本）+ 临时库 |
| 缓存版本 | 无 |
| 验收人 | worker |

## 结论

通过 5 项，不通过 0 项，待确认 1 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 两行标题选中：整窗并排 | 选中行的竖线与标题、上下内边距拉开，列表节奏与其余区域不变 | 通过 | `artifacts/01-pair-2line.png` |
| 02 | 单行标题选中：整窗并排 | 单行标题选中行留白同样拉开，行高不塌、勾与竖线仍可见 | 通过 | `artifacts/02-pair-1line.png` |
| 03 | 两行选中行细节（2x 放大） | 竖线至字 ≥6 pt、底色内上下 9–10 pt、底色与行间细线有间距、内容左缘不变 | 通过 | `artifacts/03-detail-2line.png` |
| 04 | 单行选中行细节（2x 放大） | 同一条留白规则在单行标题上成立 | 通过 | `artifacts/04-detail-1line.png` |
| 05 | 选中/未选中切换的文字位置与行宽稳定 | 同一篇在选中与未选中时标题换行点、片段截断点、左缘一致 | 通过 | `artifacts/05-stability.png` |
| 06 | 与精修稿选中行对照 | 竖线与标题的留白、底色内上下留白对齐设计稿 | 待确认 | `artifacts/06-design-ref.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 选中行左缘竖线高度 | 随标题块伸展（实测约 50 pt） | 固定 26 pt | 待确认 | `artifacts/06-design-ref.png` |
| 选中行底色左右外缩 | 10 pt | 6 pt（竖线贴底色左缘，竖线至字 7 pt） | 待确认 | `artifacts/03-detail-2line.png` |
| 未选中行的可用文字宽 | 行宽不随选中变化 | 一致；两侧各让出约 20 pt 给常驻勾选位 | 已修复 | `artifacts/05-stability.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 深色外观 | 精修稿只有浅色路径；深色外观回落旧界面，本轮不取证 |
| 窄窗（900×560）与搜索态 | 本轮只改行内留白，未重拍窄窗、命中列表与搜索态 |
| 全量 XCTest | 本报告记录界面取证。全量 XCTest 由发布脚本单独运行。 |
| ↑↓ 键盘移动与点击命中区域 | 布局改动不触碰 contentShape 与 Button，命中区域仍为整行；未单独重拍键盘路径 |

## 复现命令

```bash
构建：cd /Volumes/WD_BLACK_2T/work/dev/Silvics-100-sidebar-highlight && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodegen generate && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' SYMROOT=$PWD/.build/Build/Products OBJROOT=$PWD/.build/Build/Intermediates.noindex CODE_SIGNING_ALLOWED=NO build
取证：/tmp/silvics-hl100-shot.sh <改前|改后 app 副本> <输出 png> '能被引用的笔记标题会说清一个判断'（内层 env：SILVICS_DB / SILVICS_VAULT 指向 /tmp/silvics-hl100-sandbox，SILVICS_NO_SYNC=1，SILVICS_REFINED_UI=1，SILVICS_REFINED_PANEL=open，SILVICS_WINDOW_SIZE=1280x800，SILVICS_CAPTURE_FRAME=1）
取证隔离：app 副本改 CFBundleIdentifier（com.silvics.preview100.hlbefore / .hlafter）并重签 ad-hoc；库与 vault 都在 /tmp/silvics-hl100-sandbox；生产库与 ~/Documents/Silvics Vault 未被访问
```

## 证据图

### 01 两行标题选中：整窗并排

<img src="artifacts/01-pair-2line.png" alt="01-两行标题选中整窗并排" width="720">

[原图](artifacts/01-pair-2line.png) · 通过 · 判据 选中行的竖线与标题、上下内边距拉开，列表节奏与其余区域不变

同一 fixture、1280×800、浅色；两行行高 77→81 pt，右栏与正文无变化

### 02 单行标题选中：整窗并排

<img src="artifacts/02-pair-1line.png" alt="02-单行标题选中整窗并排" width="720">

[原图](artifacts/02-pair-1line.png) · 通过 · 判据 单行标题选中行留白同样拉开，行高不塌、勾与竖线仍可见

选中「写作清单」（单行标题 + 片段）；单行行高 57→61 pt

### 03 两行选中行细节（2x 放大）

<img src="artifacts/03-detail-2line.png" alt="03-两行选中行细节2x-放大" width="720">

[原图](artifacts/03-detail-2line.png) · 通过 · 判据 竖线至字 ≥6 pt、底色内上下 9–10 pt、底色与行间细线有间距、内容左缘不变

竖线至字 2.5→7.5 pt；底色内上下 7→9 pt；底色左右外缩 8→6 pt（竖线贴底色左缘）

### 04 单行选中行细节（2x 放大）

<img src="artifacts/04-detail-1line.png" alt="04-单行选中行细节2x-放大" width="720">

[原图](artifacts/04-detail-1line.png) · 通过 · 判据 同一条留白规则在单行标题上成立

竖线与标题的间隔、底色内上下留白与两行行一致

### 05 选中/未选中切换的文字位置与行宽稳定

<img src="artifacts/05-stability.png" alt="05-选中-未选中切换的文字位置与行宽稳定" width="720">

[原图](artifacts/05-stability.png) · 通过 · 判据 同一篇在选中与未选中时标题换行点、片段截断点、左缘一致

改前勾选位只在选中时占宽，片段可用宽差约 25 pt；改后两侧文字右缘同为 350 px

### 06 与精修稿选中行对照

<img src="artifacts/06-design-ref.png" alt="06-与精修稿选中行对照" width="720">

[原图](artifacts/06-design-ref.png) · 待确认 · 判据 竖线与标题的留白、底色内上下留白对齐设计稿

留白已对齐；仍差两处：竖线高度 26 pt（设计约 50 pt）、底色左右外缩 6 pt（设计 10 pt）。本轮只改留白，未动竖线高度

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-pair-2line.png` | 同一 fixture、1280×800、浅色；两行行高 77→81 pt，右栏与正文无变化 | — |
| `artifacts/02-pair-1line.png` | 选中「写作清单」（单行标题 + 片段）；单行行高 57→61 pt | — |
| `artifacts/03-detail-2line.png` | 竖线至字 2.5→7.5 pt；底色内上下 7→9 pt；底色左右外缩 8→6 pt（竖线贴底色左缘） | — |
| `artifacts/04-detail-1line.png` | 竖线与标题的间隔、底色内上下留白与两行行一致 | — |
| `artifacts/05-stability.png` | 改前勾选位只在选中时占宽，片段可用宽差约 25 pt；改后两侧文字右缘同为 350 px | — |
| `artifacts/06-design-ref.png` | 留白已对齐；仍差两处：竖线高度 26 pt（设计约 50 pt）、底色左右外缩 6 pt（设计 10 pt）。本轮只改留白，未动竖线高度 | — |

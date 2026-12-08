# silvics · issue-91-empty-child-list 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 6f55bcf |
| 验收时间 | 2026-12-08 11:27 CST |
| 环境 | macOS 27 / Apple 芯片 / Silvics 0.16.0 Debug（目标版本 0.16.1，未发版） |
| 数据 | SILVICS_SHOW=issue91-demo 演示笔记（父子两行相邻，无空行） |
| 缓存版本 | 待确认 |
| 验收人 | pi |

## 结论

通过 3 项，不通过 1 项，待确认 0 项，未覆盖 2 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 父项字号：父列表项下方有空的子列表行 | 父项「白天」必须与其它列表项同字号（16.5 pt），段高 20 pt | 通过 | `artifacts/01-parent-size.png` |
| 02 | 子列表行键入文字后的对照态 | 键入后父项本就正常，修复前后不应有差异 | 通过 | `artifacts/02-typed-state.png` |
| 03 | 修复前：同一段落两种状态不一致（缺陷本体） | 同一段文字的字号不应随子行有无文字变化 | 不通过 | `artifacts/03-before-inconsistent.png` |
| 06 | 父项字号 3x 细节放大 | 父项字号与同级列表项一致；修复前它比下面那条子项大一档 | 通过 | `artifacts/04-parent-zoom.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 父项「白天」的字号与段高（用例 01 / 04） | 修复前 23.1 pt / 段高 28 pt（按 H2 排字） | 修复后 16.5 pt / 段高 20 pt，与同级列表项一致 | 已修复 | `artifacts/01-parent-size.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 深色主题与其它主题 | 本次只验默认主题（苔绿浅色），按项目约定不额外取证 |
| 列表项里多行正文 + 短划线（#71 既有口径） | 被 #71 的既有口径当成空列表项，属既有行为，本条 issue 不改；新测试第 4 条已锁住现状 |

## 复现命令

```bash
SILVICS_DB=/tmp/silvics-91-sandbox/silvics.sqlite SILVICS_VAULT=/tmp/silvics-91-sandbox/vault SILVICS_NO_SYNC=1 SILVICS_SHOW=issue91-demo SILVICS_SELFTEST=issue91 SILVICS_CAPTURE=/tmp/reports/silvics-91/after.png <已将 Silvics.app 拷贝改名重签，避免与常用实例抢焦点>/Contents/MacOS/Silvics91
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination "platform=macOS" -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test -only-testing:SilvicsTests/Issue91EmptyChildListTests
```

## 证据图

### 01 父项字号：父列表项下方有空的子列表行

<img src="artifacts/01-parent-size.png" alt="01-父项字号父列表项下方有空的子列表行" width="720">

[原图](artifacts/01-parent-size.png) · 通过 · 判据 父项「白天」必须与其它列表项同字号（16.5 pt），段高 20 pt

左：修复前按 H2 排字（23.1 pt / 段高 28 pt）；右：修复后 16.5 pt / 20 pt

### 02 子列表行键入文字后的对照态

<img src="artifacts/02-typed-state.png" alt="02-子列表行键入文字后的对照态" width="720">

[原图](artifacts/02-typed-state.png) · 通过 · 判据 键入后父项本就正常，修复前后不应有差异

证明修复没有改变「子行已有文字」时的渲染

### 03 修复前：同一段落两种状态不一致（缺陷本体）

<img src="artifacts/03-before-inconsistent.png" alt="03-修复前同一段落两种状态不一致缺陷本体" width="720">

[原图](artifacts/03-before-inconsistent.png) · 不通过 · 判据 同一段文字的字号不应随子行有无文字变化

左边父项被当成 H2，右边恢复正常——就是 issue 报的现象

### 细节放大 1 块 x3

<img src="artifacts/raw/before-parent-zoom.png" alt="细节放大-1-块-x3" width="524">

[原图](artifacts/raw/before-parent-zoom.png) · 

### 细节放大 1 块 x3

<img src="artifacts/raw/after-parent-zoom.png" alt="细节放大-1-块-x3" width="524">

[原图](artifacts/raw/after-parent-zoom.png) · 

### 06 父项字号 3x 细节放大

<img src="artifacts/04-parent-zoom.png" alt="06-父项字号-3x-细节放大" width="640">

[原图](artifacts/04-parent-zoom.png) · 通过 · 判据 父项字号与同级列表项一致；修复前它比下面那条子项大一档

3x 放大「日记 / 白天 / 空子行 / 继续优化」四行

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-parent-size.png` | 左：修复前按 H2 排字（23.1 pt / 段高 28 pt）；右：修复后 16.5 pt / 20 pt | — |
| `artifacts/02-typed-state.png` | 证明修复没有改变「子行已有文字」时的渲染 | — |
| `artifacts/03-before-inconsistent.png` | 左边父项被当成 H2，右边恢复正常——就是 issue 报的现象 | — |
| `artifacts/raw/before-parent-zoom.png` | 细节放大 1 块 x3 | — |
| `artifacts/raw/after-parent-zoom.png` | 细节放大 1 块 x3 | — |
| `artifacts/04-parent-zoom.png` | 3x 放大「日记 / 白天 / 空子行 / 继续优化」四行 | — |

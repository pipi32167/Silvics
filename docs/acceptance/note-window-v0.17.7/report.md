# Silvics · feat/issue-100-note-window-preview 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | issue #100，基线 575f55d |
| 验收时间 | 2026-12-10 07:14 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug / 苔绿浅色 / 2× |
| 数据 | 隔离 bundle id、本地测试库与 vault；关闭同步 |
| 缓存版本 | 待确认 |
| 验收人 | Codex |

## 结论

通过 6 项，不通过 0 项，待确认 1 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 宽窗开启试用 | 新版显示单一侧栏、标题和正文，右栏初始收起 | 通过 | `artifacts/01-before-after.png` |
| 02 | 宽窗连接与设计稿对照 | 单一左栏、正文与固定右栏同时可见，右栏显示来源和片段 | 通过 | `artifacts/02-design-pair.png` |
| 03 | 设计稿差异热图 | 确认工具栏、排版与右栏样式差异 | 待确认 | `artifacts/03-design-diff.png` |
| 04 | 引用入口和侧栏控制 | 4 倍放大检查引用入口、侧栏菜单字色、箭头和分组 | 通过 | `artifacts/04-control-detail.png` |
| 05 | 窄窗布局 | 窄窗收起左栏，仍可见正文和标题下方的引用入口 | 通过 | `artifacts/05-narrow.png` |
| 06 | 窄窗的浮层与页签 | 菜单命令打开 AI 浮层，切详情能看到反向链接，回宽窗后独立浮层关闭 | 通过 | `artifacts/06-narrow-popovers.png` |
| 07 | 引用选区打开 AI | 从收起右栏状态，通过菜单把选中的正文带入 AI 输入区 | 通过 | `artifacts/07-ai-quote.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 取色 · 左侧栏 | #202D28 | #1D2824（截图实测） | 待确认 | `artifacts/02-design-pair.png` |
| 取色 · 编辑区底色 | #FFFDF8 | #FFFDF7（截图实测） | 待确认 | `artifacts/02-design-pair.png` |
| 取色 · 右栏正文底色 | #F4F3ED | #FFFFFF（截图实测） | 待确认 | `artifacts/02-design-pair.png` |
| 右栏与工具栏 | 连接、大纲、AI 三页签，深绿侧栏延伸至标题栏 | 现有详情与 AI 两页签，保留系统标题栏 | 待确认 | `artifacts/03-design-diff.png` |
| 内容及排版 | 写作方法筛选，概念稿段落留白及引用位置 | 实际使用全部范围、现有编辑器行距与 Markdown 正文标签 | 待确认 | `artifacts/02-design-pair.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 深色和其他主题 | 首轮以苔绿浅色取证。深色走原版界面。 |
| Release 运行态 | Release 构建通过。运行截图使用隔离 Debug App，以保证真实库、vault 和后台同步隔离。 |
| 真实中文输入、焦点恢复和 VoiceOver | 验证了真实菜单动作与编辑器实例。未执行系统级组字或旁白。 |
| 空搜索、极长标题和外部网络 | 本次取证使用同一篇 216 字笔记，未收集这些状态的视觉证据。 |

## 复现命令

```bash
使用独立 bundle id 运行 Debug App。设置 SILVICS_DB、SILVICS_VAULT 和 SILVICS_NO_SYNC=1。设置 SILVICS_SELFTEST=refined 和 SILVICS_CAPTURE_FRAME=1。
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination platform=macOS -only-testing:SilvicsTests/RefinedNoteWindowTests CODE_SIGNING_ALLOWED=NO test
```

## 证据图

### 01 宽窗开启试用

<img src="artifacts/01-before-after.png" alt="01-宽窗开启试用" width="720">

[原图](artifacts/01-before-after.png) · 通过 · 判据 新版显示单一侧栏、标题和正文，右栏初始收起

同一篇 216 字笔记。以真实窗口菜单启动新版，切换前后当前笔记和正文保持。

### 02 宽窗连接与设计稿对照

<img src="artifacts/02-design-pair.png" alt="02-宽窗连接与设计稿对照" width="720">

[原图](artifacts/02-design-pair.png) · 通过 · 判据 单一左栏、正文与固定右栏同时可见，右栏显示来源和片段

两图同为 2560 × 1600 像素。概念稿裁去窗外留白。实现保留系统工具栏和现有右栏。

### 03 设计稿差异热图

<img src="artifacts/03-design-diff.png" alt="03-设计稿差异热图" width="720">

[原图](artifacts/03-design-diff.png) · 待确认 · 差异 1499325 px (36.605%) 区块 12 · 已对齐位移 2,-2 · 判据 确认工具栏、排版与右栏样式差异

差异热图

### 04 引用入口和侧栏控制

<img src="artifacts/04-control-detail.png" alt="04-引用入口和侧栏控制" width="574">

[原图](artifacts/04-control-detail.png) · 通过 · 判据 4 倍放大检查引用入口、侧栏菜单字色、箭头和分组

细节放大 2 块 x4

### 05 窄窗布局

<img src="artifacts/05-narrow.png" alt="05-窄窗布局" width="720">

[原图](artifacts/05-narrow.png) · 通过 · 判据 窄窗收起左栏，仍可见正文和标题下方的引用入口

900 pt 窗宽，外框图片高 600 pt。应用记录宽转窄前后为同一编辑器实例。

### 06 窄窗的浮层与页签

<img src="artifacts/06-narrow-popovers.png" alt="06-窄窗的浮层与页签" width="640">

[原图](artifacts/06-narrow-popovers.png) · 通过 · 判据 菜单命令打开 AI 浮层，切详情能看到反向链接，回宽窗后独立浮层关闭

应用自绘独立浮层。日志确认请求 0→1，编辑器未重建，回宽窗后只截到主窗口。详情切换来自状态入口。

### 07 引用选区打开 AI

<img src="artifacts/07-ai-quote.png" alt="07-引用选区打开-AI" width="720">

[原图](artifacts/07-ai-quote.png) · 通过 · 判据 从收起右栏状态，通过菜单把选中的正文带入 AI 输入区

应用日志记录请求 1→2，连续三个窗口状态使用同一个编辑器。截图显示 12 字引用。

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-before-after.png` | 同一篇 216 字笔记。以真实窗口菜单启动新版，切换前后当前笔记和正文保持。 | — |
| `artifacts/02-design-pair.png` | 两图同为 2560 × 1600 像素。概念稿裁去窗外留白。实现保留系统工具栏和现有右栏。 | — |
| `artifacts/03-design-diff.png` | 差异热图 | 差异 1499325 px (36.605%) 区块 12 · 已对齐位移 2,-2 |
| `artifacts/04-control-detail.png` | 细节放大 2 块 x4 | — |
| `artifacts/05-narrow.png` | 900 pt 窗宽，外框图片高 600 pt。应用记录宽转窄前后为同一编辑器实例。 | — |
| `artifacts/06-narrow-popovers.png` | 应用自绘独立浮层。日志确认请求 0→1，编辑器未重建，回宽窗后只截到主窗口。详情切换来自状态入口。 | — |
| `artifacts/07-ai-quote.png` | 应用日志记录请求 1→2，连续三个窗口状态使用同一个编辑器。截图显示 12 字引用。 | — |

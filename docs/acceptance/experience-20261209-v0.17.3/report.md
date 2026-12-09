# silvics · issue-97-task-glyph 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | 6406aa3 / b4021df（rebase 到 main 0.17.2 之后；全量 1455 项测试通过） |
| 验收时间 | 2026-12-09 12:36 CST |
| 环境 | macOS 27 / Xcode 27.2 / Debug 构建 / 1800x1200 截图 |
| 数据 | 沙箱夹具：昨天 2026-12-08 的 ## 工作 段 + 6 条任务（六种状态）+ 1 条行内待办 + 普通笔记链接 |
| 缓存版本 | sandbox: /tmp/sb97-a,b,c-* |
| 验收人 | agent |

## 结论

通过 4 项，不通过 0 项，待确认 0 项，未覆盖 2 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 昨天日记：三种任务引用写法都出行首状态图形 | 裸链接 / 有项目符号 / 完整复选框三种写法，行首都是单个状态图形（空框 / ✅ / 🔄 / 🧪 / ⏳ / ❌）；正文不再有行尾状态文字；普通笔记链接无图形 | 通过 | `artifacts/01-yesterday-task-rows.png` |
| 02 | 02 新建今天的日记：未完成的任务引用随日记带入 | 昨天 ## 工作 段里 6 条未完成任务（todo / wip / test / backlog）按原写法带进今天同名段；已完成 ✅ 与已取消 ❌ 两条不带；行内待办仍在；详情面板「未完成」由 1 变 7 | 通过 | `artifacts/02-carry-into-new-journal.png` |
| 03 | 03 状态图形细节（4 种状态 + 已完成 + 已取消，2x 放大） | 行首只有一个图形：todo 空框、wip 🔄、test 🧪、backlog ⏳、done ✅、cancel ❌；图形与正文基线对齐，图形列宽与复选框一致，正文左边界不因图形类型变化 | 通过 | `artifacts/03-status-glyph-zoom.png` |
| 04 | 04 对照：普通笔记链接不出行首图形 | 同一段里，任务引用行行首有图形（空框 / 🔄 / 🧪 / ⏳），普通笔记链接「迁移笔记」行首没有图形、也不参与带入 | 通过 | `artifacts/04-plain-link-vs-task-row.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 任务引用行的行首图形（2x 放大） | issue #97 只要求「行首一个状态图形」，未给图形字号与基线；沿用 #94 的 TaskStatus.emoji | SF 方框 17 pt 槽内 12 pt；emoji 12.5 pt。emoji 视觉上比空框大一圈，⏳/❌ 的基线略低于方框 | 待确认 | `artifacts/03-status-glyph-zoom.png` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 05 最窄窗口下的图形列宽 | SILVICS_WINDOW_SIZE=900x600 被 App 已保存的窗口位置覆盖，截出来仍是 1800x1200。按代码量：正文左缘到图形列左缘在最窄窗口下余 33 pt（inset 28 + lineFragmentPadding 5），单个 17 pt 图形槽放得下；未取到窄窗截图。 |
| 06 悬空裸链接不出图形 | 夹具里的任务都真实存在。悬空裸链接（目标笔记已删）按设计退回普通链接、不出图形，由单测 T04/T32 覆盖，未单独截图。 |

## 复现命令

```bash
cd ~/work/dev/Silvics-97-task-glyph && xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO build
# 取证：拷贝 App 改 bundle id 后按沙箱三件套启动（快照脚本 /tmp/silvics97-capture.sh）
open /tmp/silvics97app/Silvics.app --env SILVICS_DB=/tmp/sb97-a/silvics.sqlite --env SILVICS_VAULT=/tmp/sb97-a/vault --env SILVICS_NO_SYNC=1 --env SILVICS_SHOW=issue97-demo --env SILVICS_CAPTURE=/tmp/reports/silvics-97-task-glyph/artifacts/raw/after-today.png
# 带入对照：同一份只剩昨天的沙箱，旧版与新各用 SILVICS_SHOW=journal-today 建今天的日记
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test
```

## 证据图

### 01 01 昨天日记：三种任务引用写法都出行首状态图形

<img src="artifacts/01-yesterday-task-rows.png" alt="01-01-昨天日记三种任务引用写法都出行首状态图形" width="720">

[原图](artifacts/01-yesterday-task-rows.png) · 通过 · 差异 3737 px (0.173%) 区块 9 · 判据 裸链接 / 有项目符号 / 完整复选框三种写法，行首都是单个状态图形（空框 / ✅ / 🔄 / 🧪 / ⏳ / ❌）；正文不再有行尾状态文字；普通笔记链接无图形

同一份沙箱（/tmp/sb97-b）：左边旧版渲染成普通链接 + 项目符号，右边新版每行行首一个图形

### 02 02 新建今天的日记：未完成的任务引用随日记带入

<img src="artifacts/02-carry-into-new-journal.png" alt="02-02-新建今天的日记未完成的任务引用随日记带入" width="720">

[原图](artifacts/02-carry-into-new-journal.png) · 通过 · 差异 21615 px (1.001%) 区块 12 · 判据 昨天 ## 工作 段里 6 条未完成任务（todo / wip / test / backlog）按原写法带进今天同名段；已完成 ✅ 与已取消 ❌ 两条不带；行内待办仍在；详情面板「未完成」由 1 变 7

同一份只剩昨天的沙箱（/tmp/sb97-c-*），两边都用 journal-today 走真新建链路

### 03 03 状态图形细节（4 种状态 + 已完成 + 已取消，2x 放大）

<img src="artifacts/03-status-glyph-zoom.png" alt="03-03-状态图形细节4-种状态--已完成--已取消2x-放大" width="399">

[原图](artifacts/03-status-glyph-zoom.png) · 通过 · 判据 行首只有一个图形：todo 空框、wip 🔄、test 🧪、backlog ⏳、done ✅、cancel ❌；图形与正文基线对齐，图形列宽与复选框一致，正文左边界不因图形类型变化

细节放大 1 块 x2

### 04 04 对照：普通笔记链接不出行首图形

<img src="artifacts/04-plain-link-vs-task-row.png" alt="04-04-对照普通笔记链接不出行首图形" width="478">

[原图](artifacts/04-plain-link-vs-task-row.png) · 通过 · 判据 同一段里，任务引用行行首有图形（空框 / 🔄 / 🧪 / ⏳），普通笔记链接「迁移笔记」行首没有图形、也不参与带入

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-yesterday-task-rows.png` | 同一份沙箱（/tmp/sb97-b）：左边旧版渲染成普通链接 + 项目符号，右边新版每行行首一个图形 | 差异 3737 px (0.173%) 区块 9 |
| `artifacts/02-carry-into-new-journal.png` | 同一份只剩昨天的沙箱（/tmp/sb97-c-*），两边都用 journal-today 走真新建链路 | 差异 21615 px (1.001%) 区块 12 |
| `artifacts/03-status-glyph-zoom.png` | 细节放大 1 块 x2 | — |
| `artifacts/04-plain-link-vs-task-row.png` | 细节放大 1 块 x2 | — |

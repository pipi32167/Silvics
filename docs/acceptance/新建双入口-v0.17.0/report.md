# Silvics · feat/issue-92-create-note-and-task 验收报告

## 元信息

| 项 | 值 |
| --- | --- |
| commit | f8ce2c1 |
| 验收时间 | 2026-12-08 17:19 CST |
| 环境 | macOS 27 / Xcode 27.2 / 苔绿浅色 / 1800x1200 |
| 数据 | 沙箱库 + 沙箱 vault（/tmp/silvics-sandbox-92） |
| 缓存版本 | 无 |
| 验收人 | agent |

## 结论

通过 5 项，不通过 0 项，待确认 0 项，未覆盖 4 项。

## 覆盖用例

| # | 用例 | 判据 | 结果 | 证据 |
| --- | --- | --- | --- | --- |
| 01 | 01 待办行 `- [ ] [[123` 的补全面板 | 两条新建并列；第 0 条是「新建待办」（C09） | 通过 | `artifacts/01-todo-row-panel.png` |
| 02 | 02 普通段落 `[[123` 的补全面板 | 两条新建并列；第 0 条是「新建笔记」（C10） | 通过 | `artifacts/02-prose-panel.png` |
| 03 | 03 两种插入点的面板顺序 | 待办行待办在前、其他位置笔记在前；两条都在，各占一格（C09 / C10 / C12） | 通过 | `artifacts/03-order-matrix.png` |
| 04 | 04 待办行提交与取消后的正文 | 两边正文都只有一对 `[[ ]]`，不出现 `]]]]`；确认那条「引用出去 1」，取消那条「引用出去 0」（C13 / C14） | 通过 | `artifacts/04-confirm-vs-cancel.png` |
| 05 | 05 补全面板两条（2x） | 「新建待办《123》…」「新建笔记《123》…」两种文案都在，图标 checklist / plus.circle，都是 accentColor | 通过 | `artifacts/05-panel-2x.png` |

## 偏差清单

| 区域 | 设计稿值 | 实现值 | 判定 | 证据 |
| --- | --- | --- | --- | --- |
| 补全面板的条目数 | issue #90：补全里只出一条「新建」，按插入点写成新建笔记或新建待办 | issue #92：笔记与待办两条并列，各占一格，顺序随插入点 | 已修复 | `../../../docs/日记编辑器边界用例.md` |
| 补全条数上限 | 命中项最多 8 条 + 新建 1 条（实际最多 9 行） | 总数仍限 8：命中项最多 6 条 + 两条新建 | 已修复 | `../../../Sources/Silvics/Core/NoteStore.swift` |

## 未覆盖

| 用例 | 原因 |
| --- | --- |
| 中文输入法组字期间弹补全 | 本次没有跑真 IME 组字取证；单测走的是直接 insertText。组字路径与 issue #49 的 IME 用例共用，本次未改 |
| 鼠标点击第二条「新建笔记」 | 取证用真键盘（↓ / ↩）驱动选中与提交，没有单独拍鼠标点击；面板 tap 与键盘走同一个 commit 回调 |
| 候选超过 6 行时的浮层滚动 | 两条新建 + 零条命中只有 2 行；浮层 maxVisible=6 的滚动这次没有造 7 条以上的候选 |
| 深色 / 其他主题 | 按项目约定验收只出默认主题（苔绿浅色） |

## 复现命令

```bash
xcodebuild -project Silvics.xcodeproj -scheme Silvics -configuration Debug -destination 'platform=macOS' -derivedDataPath .build CODE_SIGNING_ALLOWED=NO test
open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=/tmp/silvics-sandbox-92/silvics.sqlite --env SILVICS_VAULT=/tmp/silvics-sandbox-92/vault --env SILVICS_NO_SYNC=1 --env SILVICS_CAPTURE=/tmp/reports/silvics-issue-92/task.png --env SILVICS_SELFTEST=wiki-create --env SILVICS_WIKI_CREATE_QUERY=123 --env SILVICS_WIKI_CREATE_ROW=task
open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=/tmp/silvics-sandbox-92/silvics.sqlite --env SILVICS_VAULT=/tmp/silvics-sandbox-92/vault --env SILVICS_NO_SYNC=1 --env SILVICS_CAPTURE=/tmp/reports/silvics-issue-92/note.png --env SILVICS_SELFTEST=wiki-create --env SILVICS_WIKI_CREATE_QUERY=123 --env SILVICS_WIKI_CREATE_ROW=note
open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=/tmp/silvics-sandbox-92/silvics.sqlite --env SILVICS_VAULT=/tmp/silvics-sandbox-92/vault --env SILVICS_NO_SYNC=1 --env SILVICS_CAPTURE=/tmp/reports/silvics-issue-92/confirm.png --env SILVICS_SELFTEST=wiki-create --env 'SILVICS_WIKI_CREATE_QUERY=确认 PG 版本' --env SILVICS_WIKI_CREATE_ROW=task --env SILVICS_WIKI_CREATE_ACTION=confirm
open -n .build/Build/Products/Debug/Silvics.app --env SILVICS_DB=/tmp/silvics-sandbox-92/silvics.sqlite --env SILVICS_VAULT=/tmp/silvics-sandbox-92/vault --env SILVICS_NO_SYNC=1 --env SILVICS_CAPTURE=/tmp/reports/silvics-issue-92/cancel.png --env SILVICS_SELFTEST=wiki-create --env 'SILVICS_WIKI_CREATE_QUERY=回滚脚本要先写' --env SILVICS_WIKI_CREATE_ROW=task --env SILVICS_WIKI_CREATE_ACTION=cancel
```

## 证据图

### 01 01 待办行 `- [ ] [[123` 的补全面板

<img src="artifacts/01-todo-row-panel.png" alt="01-01-待办行-----123-的补全面板" width="640">

[原图](artifacts/01-todo-row-panel.png) · 通过 · 判据 两条新建并列；第 0 条是「新建待办」（C09）

光标在待办行，自动配对补了 `]]`；面板两条并列，待办那条是默认选中项

### 02 02 普通段落 `[[123` 的补全面板

<img src="artifacts/02-prose-panel.png" alt="02-02-普通段落-123-的补全面板" width="640">

[原图](artifacts/02-prose-panel.png) · 通过 · 判据 两条新建并列；第 0 条是「新建笔记」（C10）

同一段查询在普通段落里笔记在前，顺序随插入点变

### 03 03 两种插入点的面板顺序

<img src="artifacts/03-order-matrix.png" alt="03-03-两种插入点的面板顺序" width="640">

[原图](artifacts/03-order-matrix.png) · 通过 · 判据 待办行待办在前、其他位置笔记在前；两条都在，各占一格（C09 / C10 / C12）

同一段查询 `123`，只是插入点不同

### 04 04 待办行提交与取消后的正文

<img src="artifacts/04-confirm-vs-cancel.png" alt="04-04-待办行提交与取消后的正文" width="452">

[原图](artifacts/04-confirm-vs-cancel.png) · 通过 · 判据 两边正文都只有一对 `[[ ]]`，不出现 `]]]]`；确认那条「引用出去 1」，取消那条「引用出去 0」（C13 / C14）

确认后 toast 报「已新建待办《确认 PG 版本》。」；取消不建任何东西

### 05 05 补全面板两条（2x）

<img src="artifacts/05-panel-2x.png" alt="05-05-补全面板两条2x" width="720">

[原图](artifacts/05-panel-2x.png) · 通过 · 判据 「新建待办《123》…」「新建笔记《123》…」两种文案都在，图标 checklist / plus.circle，都是 accentColor

细节放大 1 块 x2

## 截图清单

| 文件 | 说明 | 差异 |
| --- | --- | --- |
| `artifacts/01-todo-row-panel.png` | 光标在待办行，自动配对补了 `]]`；面板两条并列，待办那条是默认选中项 | — |
| `artifacts/02-prose-panel.png` | 同一段查询在普通段落里笔记在前，顺序随插入点变 | — |
| `artifacts/03-order-matrix.png` | 同一段查询 `123`，只是插入点不同 | — |
| `artifacts/04-confirm-vs-cancel.png` | 确认后 toast 报「已新建待办《确认 PG 版本》。」；取消不建任何东西 | — |
| `artifacts/05-panel-2x.png` | 细节放大 1 块 x2 | — |

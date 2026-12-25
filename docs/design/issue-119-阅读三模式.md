# issue #119 · 剪藏三模式阅读界面 · 开发阶段设计记录

按 `.agents/skills/silvics-ui-design/SKILL.md` 的「先定设计，再改代码」写。

## 1. 任务

给剪藏正文加「阅读版 / 原版 / Markdown」三档切换：

- **阅读版**：原有裁好的 Markdown 渲染阅读正文（现状，不动）。
- **原版**：读 `attachments/<note.id>/original.html`，用 `ClipSnapshotView` 离线只读渲染原站排版。
- **Markdown**：当前正文的 Markdown 源文，可选中复制，编辑沿用现有编辑会话。

另保留「原文」外链（系统浏览器打开来源），与「原版」不混。

## 2. 参考界面

| 参考 | 借什么 |
| --- | --- |
| `RefinedReferencePanel` 页签条（issue #100） | 选中态＝字重 + 2 pt 下划线（不只靠颜色），AX 加 `.isSelected`、给出 `accessibilityIdentifier` |
| `ClipSettingsPane` 的「默认阅读模式」`Picker` | 三档名字与顺序：`阅读版` / `原版` / `Markdown` |
| `ClipSnapshotRefreshControl` | 状态文案口径（进行中 / 失败保留旧快照 / 已更新）、「补抓原版」动作 `refreshClipSnapshot` |
| 精修稿剪藏标题块的元数据行 | 来源在标题下；「原文」与「编辑正文」在同一行，三档开关也放这一行，**不进标题、不压正文** |

## 3. 主要内容与控件

### 新版窗口（`RefinedNoteWindow`）

标题块「来源」行（`clipMeta`）之后、`trailingActions` 之前，插入 `ClipReadingModeControl(refined: true)`：

```text
来源文字…   [阅读版 | 原版 | Markdown]           原文 ↗  编辑正文
```

- `ClipReadingModeControl` 是一个自有分段控件（`Tokens.selectedFill` + `selectedInk` + 稍重字重 + 2 pt 下划线），
  三个按钮各带 `accessibilityLabel`（档位名）、`accessibilityValue`（选中/未选中）、`.isSelected` traits，
  `accessibilityIdentifier("clip-mode-\(rawValue)")`。
- 「原版」按钮 `help`: 「离线原版：保存下来的网页快照，不连网；和「原文」不同——「原文」在浏览器里打开原站。」
  「原文」按钮 `help`: 「在浏览器里打开原文（联网）。离线排版看「原版」。」
- 窄窗（900×560）：分段控件可以换到来源行第二行，不与「原文」「编辑正文」挤在同一行。

### 旧窗口（`ClipReaderView.metaBar`）

来源条左侧来源 / 日期，中间放同一个 `ClipReadingModeControl(refined: false)`，右侧「原文」+「编辑正文」。

### 原版正文区

```
+--------------------------------------------+  <- 1 pt RefinedStyle.hair/panelHair 边界
|  (ClipSnapshotView 全幅，原站样式不动)      |
+--------------------------------------------+
```

- 加载中：`ProgressView` + 「正在读取原版快照…」，`accessibilityIdentifier("clip-original-loading")`。
- 无快照 / 读失败：`ClipSnapshotUnavailable` 提示卡（不是全屏巨大空态）：
  - 标题「还没有原版快照」/「原版快照读不出来」
  - 原因一句（`localizedDescription`）
  - 「先补抓原版」（有网址且非 PDF 时）→ `app.refreshClipSnapshot(id:)`，复用同一动作；
  - 「切到阅读版」→ `app.setClipReadingMode(.reader)`。
  - `accessibilityIdentifier("clip-original-unavailable")` / `clip-original-fetch` / `clip-original-switch-reader`。
- 补抓进行中 / 失败（失败保留旧快照）：原版正文一侧（不在正文里）用 `ClipSnapshotRefreshText` 同口径一行状态
  显示在快照上方，`accessibilityIdentifier("clip-original-status")`。旧快照照常显示；只有**没有**快照时才换成提示卡。
- 深色外观下原站白底：`ClipSnapshotView` 外面套 `RoundedRectangle(cornerRadius: Tokens.Radius.card)` 的 1 pt `hair` 边界，
  白底 WebView 与深色纸面之间有一道清晰边界；**不改** `ClipSnapshotView` 里的 HTML 与样式。

### Markdown 原文区

复用 `NoteEditorView`（`ClipReaderView` 现有那一个）加一个 `showsSource` 开关：

- 进入 Markdown 档：`showsSource = true`（块级标记全部露出来、装饰不画），可选中复制。
- 编辑态由现有会话控制：`isEditingClipBody` 为真才可写，未点「编辑正文」时只读可复制。
- 切到原版前先 `app.endClipBodyEdit()`（保存正文一致，避免组字 / 撤销栈 / 选区打架）。

## 4. 关键状态

| 状态 | 阅读版 | 原版 | Markdown |
| --- | --- | --- | --- |
| 有快照 | 现状 | `ClipSnapshotView` | 源码编辑器 |
| 无快照 | 现状 | 提示卡（补抓 / 切阅读版） | 源码编辑器 |
| 快照读失败（非 UTF-8 / 超大 / id 非法） | 现状 | 提示卡（原因 + 两个入口） | 源码编辑器 |
| 隔离规则失败 | 现状 | `ClipSnapshotView` 自带 unavailable + 「重试」 | 源码编辑器 |
| 补抓中 | 右栏「补抓原版」转圈 | 旧快照 + 一行「正在重新渲染…」 | 同 |
| 补抓失败 | 右栏警示 | 旧快照 + 警示（不误以为正文丢了） | 同 |
| 补抓成功（`completedRevision` +1） | 无变化 | **重读磁盘快照** | 无变化 |
| 编辑中 | 正常 | 切进原版前结束编辑并落库 | 正常编辑；切走也走现有会话保存 |
| 换另一篇 | 按 `clipSettings.defaultReadingMode` 初始化 | 同 | 同 |

## 5. 键盘焦点与辅助功能

- 三个档位是 `Button`，Tab 可达，Return / Space 切换；选中态有字重 + 下划线 + `.isSelected`。
- 原版提示卡里「先补抓原版」「切到阅读版」都是原生按钮，可 Tab 到、Return 触发；Esc 不拦截（无模态）。
- 分段控件 `accessibilityLabel("阅读档位")`；每个按钮 `accessibilityLabel` + `accessibilityValue`（"选中"/"未选中"）。
- Markdown 档编辑器保留现有撤销（`EditorUndoStack`）、选区与中文组字行为；`showsSource` 不改正文。

## 6. 通过条件

1. 选档只影响当前一篇，不改 `clipSettings.defaultReadingMode`，换篇回到设置值（已有 3 条 `ClipWiringTests` 继续绿）。
2. 有快照 → 原版档读到 HTML 并能显示；无快照 / 坏文件 → 提示卡带两个可操作入口，不白屏。
3. 异步读盘结果不串篇：换篇 / 换档后旧响应不覆盖新状态；`completedRevision` 变化重读当前篇。
4. 切进原版前结束编辑会话，正文落库一致（沿用 `endClipBodyEdit`）。
5. Markdown 档 `showsSource = true`：块级标记可见、正文内容不变、可选中复制、撤销栈保留。
6. 浅 / 深色只用 `Tokens` / `RefinedStyle` 语义色，无硬编码颜色影响原版与提示卡；文字 ≥ 4.5:1，图形 ≥ 3:1。
7. 稳定 `accessibilityIdentifier`：`clip-mode-{reader,original,markdown}`、`clip-original-loading`、
   `clip-original-unavailable`、`clip-original-fetch`、`clip-original-switch-reader`、`clip-original-status`。
8. 1280×800 与 900×560 下不裁切、不与「原文」「编辑正文」挤位。

## 7. 独立复核后的修订（第二轮）

| 问题 | 修法 |
| --- | --- |
| Markdown → 阅读版切档后插入点留在压宽前缀里 | `Coordinator.syncSourceMode`：`restyle` 落地后若切回渲染态，补一次 `snapSelectionToCollapsedPrefix()`（只动选区，不改正文 / 撤销栈）；`restyle` 期间 `isApplyingStyles` 让路的那一次由这里补上 |
| 剪藏里 `⌘/` 与三档状态冲突 | `NoteEditorView.showsSource` 改为 `Bool?`（`nil` = 不接管，笔记 / 日记 / 待办照旧本地切）；新增 `onToggleSourceModeRequest`：剪藏把 `⌘/` 接回 `enterClipReadingMode(ClipReadingModeShortcut.toggled(mode))`，档位是唯一真相，下一次 `updateNSView` 不翻回 |
| 组字中切档、取消组字后不重排 | `EditorTextView.wantsRestyleAfterComposition`：`syncSourceMode` 的 `restyle` 因组字未落地时记一笔，`unmarkText` 的 `scheduleRestoreAfterComposition` 消费并回调 `onCompositionEnded` → 补一次 `restyle`（仍不在组字期间改属性） |
| 旧窗口左大纲打开时提示行偏左 | `ClipMarkdownHintGeometry.outlineOffset(outlineVisible:outlineSide:)` 取实际配置 + `EditorOutlineLayout`（与大纲视图 `.frame(width:)` 同源的 156 + 分隔线 1）；左缩加偏移、右缩不加（避免把正文宽的提示行挤成 0 宽） |
| 提示几何读的是落库正文而非草稿 | `visibleBody = app.isEditingClipBody ? app.clipDraftBody : note.body`，编辑中增删宽表提示实时跟随 |
| 旧窗口 320 pt 编辑栏 metaBar 不换行 | 抽出 `ClipReaderMetaBar`：`ViewThatFits(in: .horizontal)` 宽版一行（来源 + 三档 + 原文 / 编辑正文），窄版两行（来源一行；三档 + 动作一行），不按窗口宽硬编码 |

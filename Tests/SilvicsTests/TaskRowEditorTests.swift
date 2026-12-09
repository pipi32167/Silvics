import AppKit
import XCTest
@testable import Silvics

/// issue #70 第 3a 步：任务行勾选分流与方括号命令链路。
///
/// 用例编号对应 `docs/计划-待办任务双链.md` 第 13.2 节 T11–T13、第 13.5 节 T29，
/// 以及 §6.1（方括号是命令）、§6.3（显示按状态）、§6.4（点击分流与命令链路）：
///
/// - 点任务行的复选框只写任务笔记，日记正文一个字节不动。
/// - 用户在源码里手改方括号算一次状态命令；外部写入的正文不解释。
///
/// 全部走真链路：`EditorTextView` + `NoteEditorView.Coordinator` + `AppState`，
/// 后端用临时 vault 的仓储，状态回调落到 `AppState.setTaskStatus`。不碰真实 UserDefaults。
@MainActor
final class TaskRowEditorTests: XCTestCase {

    private var vault: TempVault!
    private var repo: GRDBNoteRepository!
    /// 编辑器回调收到的状态命令（按顺序）。空 = 一次都没写任务。
    private var commands: [(taskId: String, status: TaskStatus)] = []

    override func setUpWithError() throws {
        vault = TempVault("task-row-editor")
        repo = vault.repo(try AppDatabase.makeInMemory())
        commands = []
    }

    override func tearDown() {
        repo = nil
        vault = nil
        commands = []
    }

    // MARK: - 夹具

    /// 建一篇日记。任务行走真的 `[[ ]]` 解析链，所以必须落进库里。
    private func seedDiary(_ body: String) throws -> Note {
        var journal = try repo.journalNote(on: "2026-12-03", using: [])
        journal.body = body
        return try repo.save(journal)
    }

    /// 建一篇日记、让 `AppState` 选中它，再照 `AppState` 的那一套接线造一个真编辑器。
    private func makeEditor(
        _ text: String,
        app: AppState
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: app.resolvedKeys,
            taskTable: app.taskRowTable,
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { [weak app] text in app?.bodyDidChange(text) },
            onTaskStatusChange: { [weak self, weak app] taskId, status in
                self?.commands.append((taskId, status))
                app?.setTaskStatus(id: taskId, status: status)
            },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 行首偏移处画出来的复选框。
    private func checkbox(at location: Int, in editor: EditorTextView) -> TodoCheckbox? {
        editor.subviews.compactMap { $0 as? TodoCheckbox }.first { $0.lineLocation == location }
    }

    /// 任务文件的修改时间。判「有没有写文件」用它：没写就没有新 mtime。
    private func taskFileModifiedAt(_ id: String) throws -> Date? {
        let url = vault.url
            .appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.taskID), isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: id))
        return try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    // MARK: - T11 未完成任务行点复选框 → done

    func testT11ClickingOpenTaskRowWritesDoneAndLeavesDiaryBody() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .workInProgress)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        let box = try XCTUnwrap(checkbox(at: 0, in: editor), "任务行要画出复选框")
        XCTAssertFalse(box.isChecked, "未完成的任务行不勾")
        box.performClick(nil)

        let stored = try XCTUnwrap(try repo.task(id: task.id))
        XCTAssertEqual(stored.taskStatus, .done, "点复选框把任务改成 done")
        XCTAssertNotNil(stored.taskDone, "进入 done 要写 task.done")
        XCTAssertEqual(commands.map(\.status), [.done], "只发一次状态命令")
        XCTAssertEqual(editor.string, body, "日记正文一个字节不动")
        XCTAssertEqual(try repo.note(id: journal.id)?.body, body, "库里日记正文也不动")
    }

    // MARK: - T12 已完成任务行点复选框 → todo

    func testT12ClickingDoneTaskRowReturnsToTodo() throws {
        let created = try repo.createTask(title: "买咖啡豆", status: .todo)
        // `createTask` 只写 `task.status`：`done` 的 `task.done` 走状态写入那一条路。
        let task = try repo.setTaskStatus(id: created.id, status: .done)
        XCTAssertNotNil(task.taskDone, "夹具：done 带 task.done")
        // 正文仍写 `[ ]`：显示按任务状态，不按方括号（§6.3、T10b）。
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        let box = try XCTUnwrap(checkbox(at: 0, in: editor))
        XCTAssertTrue(box.isChecked, "状态是 done 就勾上，哪怕正文写的是 `[ ]`")
        box.performClick(nil)

        let stored = try XCTUnwrap(try repo.task(id: task.id))
        XCTAssertEqual(stored.taskStatus, .todo, "点复选框把已完成的退回 todo")
        XCTAssertNil(stored.taskDone, "离开 done 要删掉 task.done，不留空值")
        XCTAssertEqual(editor.string, body, "日记正文一个字节不动")
    }

    // MARK: - T13 cancel 任务行点复选框 → 什么都不做

    func testT13ClickingCancelTaskRowWritesNothing() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .cancel)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        let box = try XCTUnwrap(checkbox(at: 0, in: editor))
        XCTAssertFalse(box.isChecked, "cancel 不勾")
        let before = try taskFileModifiedAt(task.id)
        box.performClick(nil)

        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .cancel, "状态不变")
        XCTAssertTrue(commands.isEmpty, "cancel 不发状态命令")
        XCTAssertEqual(try taskFileModifiedAt(task.id), before, "没有文件写入")
        XCTAssertEqual(editor.string, body)
    }

    // MARK: - 行内待办仍只改正文（回归）

    func testInlineTodoToggleStillEditsBodyOnly() throws {
        // 同名任务存在：如果这一行被误判成任务行，状态就会被改掉。
        let task = try repo.createTask(title: "甲", status: .todo)
        let body = "- [ ] 甲"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        let box = try XCTUnwrap(checkbox(at: 0, in: editor))
        box.performClick(nil)

        XCTAssertEqual(editor.string, "- [x] 甲", "行内待办勾选只改正文")
        XCTAssertTrue(commands.isEmpty, "行内待办不走任务状态")
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .todo, "任务表不受影响")
    }

    // MARK: - T29 光标进任务行，复选框仍在、点击仍改状态

    func testT29CaretInTaskRowKeepsCheckboxClickable() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, coordinator) = makeEditor(body, app: app)

        // 光标落在这一行里（渲染态下这一段露源码）。
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        coordinator.restyle(force: true)
        editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.string, body, "露源码不改正文")

        let box = try XCTUnwrap(checkbox(at: 0, in: editor), "光标在这一行时复选框也还在")
        box.performClick(nil)

        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .done, "露源码时点击仍改状态")
        XCTAssertEqual(editor.string, body, "点击不改正文")
    }

    // MARK: - issue #97 行首图形：一个图形表达状态，行尾不再挂字

    /// 四种状态各画一份对应的图形，`todo` 空框、`done` 勾选，其余三个画 emoji。
    /// 辅助功能值写 `TaskStatus.label`，`todo` / `done` 仍写「未完成」「已完成」。
    func testStatusGraphicPerStatus() throws {
        let cases: [(title: String, status: TaskStatus, value: String, emoji: String)] = [
            ("待整理的任务", .backlog, "待整理", "⏳"),
            ("进行中的任务", .workInProgress, "进行中", "🔄"),
            ("测试中的任务", .test, "测试中", "🧪"),
            ("已取消的任务", .cancel, "已取消", "❌"),
            ("未完成的任务", .todo, "未完成", ""),
            ("已完成的任务", .done, "已完成", ""),
        ]
        for item in cases {
            _ = try repo.createTask(title: item.title, status: item.status)
            let body = "- [ ] [[\(item.title)]]"
            let journal = try seedDiary(body)
            let app = AppState(repo: repo)
            app.select(journal.id)
            let (editor, _, _) = makeEditor(body, app: app)

            let box = try XCTUnwrap(checkbox(at: 0, in: editor), "\(item.status.rawValue) 要有行首图形")
            XCTAssertEqual(box.accessibilityValue() as? String, item.value, "\(item.status.rawValue) 的辅助功能值")
            XCTAssertEqual(box.attributedTitle.string, item.emoji, "\(item.status.rawValue) 画的 emoji")
            XCTAssertEqual(box.isChecked, item.status == .done)
        }
    }

    /// 渲染态只有一种浮层：行首图形。「新建待办」也是按钮，行尾状态文字那种纯视图已经删了。
    func testNoTrailingStatusTextAnyMore() throws {
        _ = try repo.createTask(title: "排查导出超时", status: .workInProgress)
        let body = "- [ ] [[排查导出超时]] 等运维确认"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        // `NSTextView` 自己挂了三个私有子视图（选区、渲染层、内容视图），它们不算浮层。
        let decorations = editor.subviews.filter { !$0.className.hasPrefix("_NS") }
        XCTAssertEqual(decorations.count, 1, "只有行首那一个图形")
        XCTAssertTrue(decorations.allSatisfy { $0 is NSButton }, "行尾不再挂状态文字（旧实现挂的是纯 NSView）")
    }

    // MARK: - issue #97 裸链接行的行首图形

    /// `[[任务]]` 这种行由 `[[` 补全新建待办后留下：行首图形要有，位置仍在正文左侧。
    func testBareLinkRowDrawsStatusGraphicLeftOfText() throws {
        _ = try repo.createTask(title: "排查导出超时", status: .workInProgress)
        let body = "## 工作\n[[排查导出超时]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        let row = try XCTUnwrap(editor.taskRows.first)
        let box = try XCTUnwrap(checkbox(at: row.markerRange.location, in: editor))
        XCTAssertEqual(box.accessibilityValue() as? String, "进行中")
        XCTAssertTrue(editor.todoCheckboxFrames.contains(box.frame))

        let line = try XCTUnwrap(firstLineFrame(editor, at: row.linkRange.location))
        XCTAssertLessThanOrEqual(box.frame.maxX, line.minX + 0.5, "图形要在正文左侧，不能压住文字")
        XCTAssertEqual(box.frame.width, ListLayout.checkboxSize, accuracy: 0.1)
    }

    /// `- [[任务]]`：有项目符号没有复选框，同样只有**一个**图形 —— 项目符号要让位给状态图形。
    func testBulletRowDrawsStatusGraphic() throws {
        _ = try repo.createTask(title: "重跑回归用例", status: .test)
        let body = "- [[重跑回归用例]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        let row = try XCTUnwrap(editor.taskRows.first)
        let box = try XCTUnwrap(checkbox(at: row.markerRange.location, in: editor))
        XCTAssertEqual(box.accessibilityValue() as? String, "测试中")

        // 这一行仍是列表行（语法没变），但绘制层跳过了它的项目符号：只留一个状态图形。
        let markers = MarkdownStyler.listMarkers(in: body)
        XCTAssertEqual(markers.map(\.kind), [.unordered])
        XCTAssertEqual(
            ListLayout.markersToDraw(markers, taskRowLocations: Set(editor.taskRows.map(\.markerRange.location))).count,
            0,
            "项目符号与状态图形同一列，画两个就叠在一起"
        )
        let decorations = editor.subviews.filter { !$0.className.hasPrefix("_NS") }
        XCTAssertEqual(decorations.count, 1)
    }

    /// 目标是普通笔记的裸链接不是任务引用行：一个图形都没有（与笔记引用长得一样）。
    func testBareLinkToNoteHasNoGraphic() throws {
        _ = try repo.create(title: "迁移笔记")
        let body = "## 其他\n[[迁移笔记]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        XCTAssertTrue(editor.taskRows.isEmpty)
        XCTAssertEqual(editor.todoCheckboxCount, 0)
    }

    /// 裸链接行同样可点：写任务状态，日记正文一个字节不动（§6.4）。
    func testClickingBareLinkGraphicWritesTaskStatus() throws {
        let task = try repo.createTask(title: "确认导出格式", status: .todo)
        let body = "## 工作\n[[确认导出格式]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        let row = try XCTUnwrap(editor.taskRows.first)
        let box = try XCTUnwrap(checkbox(at: row.markerRange.location, in: editor))
        box.performClick(nil)

        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .done)
        XCTAssertEqual(commands.map(\.status), [.done])
        XCTAssertEqual(editor.string, body, "日记正文一个字节不动")
    }

    /// 悬空裸链接不挂图形，也没有「新建待办」：普通引用不该凭空长出任务入口。
    func testDanglingBareLinkHasNoGraphic() throws {
        let body = "## 工作\n[[还没建出来的待办]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        XCTAssertEqual(editor.todoCheckboxCount, 0)
        XCTAssertEqual(editor.newTaskButtonCount, 0)
    }

    /// 某一行第一视觉行的矩形（视图坐标，已含容器原点）。
    private func firstLineFrame(_ editor: EditorTextView, at index: Int) -> NSRect? {
        guard let manager = editor.textLayoutManager else { return nil }
        let ns = editor.string as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: index, length: 0))
        guard let start = manager.location(manager.documentRange.location, offsetBy: paragraph.location),
              let end = manager.location(start, offsetBy: paragraph.length),
              let range = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: range)
        var top: NSRect?
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            if top == nil || frame.minY < top!.minY { top = frame }
            return true
        }
        guard let frame = top else { return nil }
        return frame.offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
    }

    // MARK: - 命令链路：手改方括号 → 状态命令（§6.4 第 5 条）

    func testTypingXInTaskRowWritesDone() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        // 真键入：把方括号里那个空格换成 `x`。方括号在标记里，源码态才允许插入点落进去。
        editor.showsSource = true
        editor.setSelectedRange(NSRange(location: 3, length: 1))
        editor.insertText("x", replacementRange: editor.selectedRange())

        XCTAssertEqual(editor.string, "- [x] [[买咖啡豆]]", "用户自己的编辑当然留在正文里")
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .done, "`[x]` 是 done 命令")
        XCTAssertEqual(commands.map(\.status), [.done])
    }

    func testTypingSpaceInTaskRowWritesTodo() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .workInProgress)
        let body = "- [x] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        editor.showsSource = true
        editor.setSelectedRange(NSRange(location: 3, length: 1))
        editor.insertText(" ", replacementRange: editor.selectedRange())

        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .todo, "`[ ]` 是 todo 命令")
    }

    /// 状态已经是目标值就不写：用户把 `[ ]` 又改回 `[ ]` 之类的往返不该产生文件写入。
    func testCommandDoesNothingWhenStatusAlreadyMatches() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .done)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, _) = makeEditor(body, app: app)

        editor.showsSource = true
        editor.setSelectedRange(NSRange(location: 3, length: 1))
        editor.insertText("x", replacementRange: editor.selectedRange())

        XCTAssertEqual(editor.string, "- [x] [[买咖啡豆]]")
        XCTAssertTrue(commands.isEmpty, "状态已经是 done，不再写一次")
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .done)
    }

    // MARK: - 外部写入的正文不解释（§6.1）

    func testExternalTextBracketIsNotACommand() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, coordinator) = makeEditor(body, app: app)

        // 外部整体替换正文（改名、导入、同步合并都走这一条）。
        coordinator.applyExternalText("- [x] [[买咖啡豆]]", to: editor)

        XCTAssertEqual(editor.string, "- [x] [[买咖啡豆]]")
        XCTAssertTrue(commands.isEmpty, "外部写入的方括号不解释成命令")
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .todo, "远端旧日记不能把状态改回去")
    }

    func testSyncedExternalTextBracketIsNotACommand() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, coordinator) = makeEditor(body, app: app)

        // 走 `updateNSView` 那条外部正文同步：版本号变了才写。
        XCTAssertEqual(coordinator.syncExternalText("- [x] [[买咖啡豆]]", revision: 1), .replaced)

        XCTAssertTrue(commands.isEmpty, "同步进来的正文不解释成命令")
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .todo)
    }

    /// 外部写入之后的第一枚用户键入不能被误判：命令链路的「改之前」要跟着外部正文对齐。
    ///
    /// 不重置快照的话，`[ ]` → `[x]` 这个外部变化会留在快照里，用户在行尾随便补一个字
    /// 就会被当成「刚把方括号改成 `[x]`」，把状态写回 done。
    func testTypingAfterExternalWriteDoesNotReplayExternalBracket() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, coordinator) = makeEditor(body, app: app)

        coordinator.applyExternalText("- [x] [[买咖啡豆]]", to: editor)
        XCTAssertTrue(commands.isEmpty, "外部写入本身不解释")

        // 用户在行尾补一个字：方括号没动。
        editor.showsSource = true
        let end = (editor.string as NSString).length
        editor.setSelectedRange(NSRange(location: end, length: 0))
        editor.insertText("备", replacementRange: editor.selectedRange())

        XCTAssertTrue(commands.isEmpty, "方括号是上一笔外部写入留下的，不能重放成命令")
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .todo)
    }

    /// 撤销重放也不是命令：状态不跟着回退（§11「撤销不覆盖状态变化」）。
    func testUndoOfBracketEditKeepsStatus() throws {
        let task = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = "- [ ] [[买咖啡豆]]"
        let journal = try seedDiary(body)
        let app = AppState(repo: repo)
        app.select(journal.id)
        let (editor, _, coordinator) = makeEditor(body, app: app)

        editor.showsSource = true
        editor.setSelectedRange(NSRange(location: 3, length: 1))
        editor.insertText("x", replacementRange: editor.selectedRange())
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .done)

        XCTAssertTrue(coordinator.performUndo())
        XCTAssertEqual(editor.string, body, "正文退回去了")
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .done, "状态不跟着退")
        XCTAssertEqual(commands.count, 1, "撤销不重新发命令")
    }
}

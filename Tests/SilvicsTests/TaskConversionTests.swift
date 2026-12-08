import AppKit
import XCTest
@testable import Silvics

/// issue #70 第 3b 步：悬空行的「新建待办」、行内待办「转为待办」（单条与批量）。
///
/// 用例编号对应 `docs/计划-待办任务双链.md` 第 13.3 节 T20、T21 与第 13.5 节 T28，
/// 以及 §6.3（悬空行的新建入口）、§6.5（转换动作）：
///
/// - 转换 = 建一条 `status = todo` 的待办 + 把这一行换成 `- [ ] [[文字]]`。
/// - 重名不动正文，只报原因（T21）。
/// - 悬空行点「新建待办」建出待办，刷新后这一行变成任务行（T28）。
/// - 已经是任务行的（含悬空行）、围栏代码块里的，都不参与转换（幂等）。
///
/// 全部走真链路：`AppState` → `GRDBNoteRepository` → 临时 vault；界面部分用真编辑器。
@MainActor
final class TaskConversionTests: XCTestCase {

    private var vault: TempVault!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("task-conversion")
        repo = vault.repo(try AppDatabase.makeInMemory())
    }

    override func tearDown() {
        repo = nil
        vault = nil
    }

    // MARK: - 夹具

    /// 建一篇日记并让 `AppState` 选中它。
    private func makeJournal(_ body: String) throws -> (journal: Note, app: AppState) {
        var journal = try repo.journalNote(on: "2026-12-03", using: [])
        journal.body = body
        journal = try repo.save(journal)
        let app = AppState(repo: repo)
        app.select(journal.id)
        return (journal, app)
    }

    /// 按标题找待办。找不到返回 nil。
    private func task(_ title: String) throws -> Note? {
        let key = TextNormalizer.key(title)
        for summary in try repo.summaries() where summary.type == NoteTypes.taskID {
            if TextNormalizer.key(summary.title) == key { return try repo.task(id: summary.id) }
        }
        return nil
    }

    /// 待办在 `tasks/` 下的文件路径。判「真落盘」用它。
    private func taskFileURL(_ id: String) -> URL {
        vault.url
            .appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.taskID), isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: id))
    }

    private func liveBody(_ id: String) throws -> String {
        try XCTUnwrap(try repo.note(id: id)?.body)
    }

    /// 照 `AppState` 的那一套接线造一个真编辑器。
    private func makeEditor(_ text: String, app: AppState) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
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

        let parent = makeParent(text: text, app: app)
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

    /// 编辑器外壳。`taskTable` 取 `AppState` 当前那一份，与 `RootView` 的接线同一个顺序。
    private func makeParent(text: String, app: AppState) -> NoteEditorView {
        NoteEditorView(
            initialText: text,
            text: text,
            textRevision: app.bodyRevision,
            liveText: { app.current?.body ?? text },
            resolvedKeys: app.resolvedKeys,
            taskTable: app.taskRowTable,
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { [weak app] text in app?.bodyDidChange(text) },
            onTaskStatusChange: { [weak app] id, status in app?.setTaskStatus(id: id, status: status) },
            onNewTask: { [weak app] title in app?.createTaskForTodoTitle(title) },
            onConvertTodoToTask: { [weak app] line in app?.convertTodoToTask(lineIndex: line) },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
    }

    // MARK: - T20 转换一条行内待办

    func testT20ConvertsOneInlineTodoToTask() throws {
        let body = "- [ ] 补一个回滚脚本\n- [ ] 买咖啡豆"
        let (journal, app) = try makeJournal(body)
        let (editor, _, coordinator) = makeEditor(body, app: app)

        app.convertTodoToTask(lineIndex: 0)

        // issue #90 起先开面板，确认后才建（标题已预填）。
        XCTAssertTrue(app.isShowingNewNote)
        XCTAssertEqual(app.newNoteRequest.title, "补一个回滚脚本")
        XCTAssertNil(try task("补一个回滚脚本"), "确认前不建")
        let created = try XCTUnwrap(app.createNote(title: "补一个回滚脚本", isTask: true))

        // 待办建出来了：类型 task、状态 todo、文件落在 tasks/。
        XCTAssertEqual(created.type, NoteTypes.taskID)
        XCTAssertEqual(created.type, NoteTypes.taskID)
        XCTAssertEqual(created.taskStatus, .todo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: taskFileURL(created.id).path), "待办要写进 tasks/")
        XCTAssertEqual(created.body, "", "正文留空，模板在第 5 步接进来")

        // 只有这一行变成任务行，第二行原样。
        let expected = "- [ ] [[补一个回滚脚本]]\n- [ ] 买咖啡豆"
        XCTAssertEqual(try liveBody(journal.id), expected)

        // 编辑器按 `bodyRevision` 接新正文，走的是 `applyExternalText`（§6.5）。
        _ = coordinator.syncExternalText(app.current?.body ?? "", revision: app.bodyRevision)
        XCTAssertEqual(editor.string, expected)
    }

    // MARK: - T21 转换时已有同名待办

    func testT21DuplicateTaskLeavesBodyAndReportsTitle() throws {
        let existing = try repo.createTask(title: "买咖啡豆", status: .workInProgress)
        let body = "- [ ] 买咖啡豆"
        let (journal, app) = try makeJournal(body)

        app.convertTodoToTask(lineIndex: 0)
        // 面板里改回同名再确认：重名拒绝，正文不动。
        XCTAssertNil(app.createNote(title: "买咖啡豆", isTask: true))

        // 正文一个字不动（T21），也不多建一条待办。
        XCTAssertEqual(try liveBody(journal.id), body)
        let tasks = try repo.summaries().filter { $0.type == NoteTypes.taskID }
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.id, existing.id)
        // 提示里带标题，状态栏能说清为什么没转。
        let message = try XCTUnwrap(app.statusMessage)
        XCTAssertTrue(message.contains("买咖啡豆"), "提示里要带标题，实际：\(message)")
    }

    // MARK: - T28 悬空行点「新建待办」

    func testT28NewTaskEntryCreatesTaskAndRowBecomesTaskRow() throws {
        let body = "- [ ] 别的待办\n- [ ] [[给迁移写回归用例]]"
        let (journal, app) = try makeJournal(body)
        let (editor, _, coordinator) = makeEditor(body, app: app)

        // 悬空行有复选框（点了不写状态），行尾多一个「新建待办」。
        XCTAssertEqual(editor.todoCheckboxCount, 2)
        XCTAssertEqual(editor.newTaskButtonCount, 1, "只有悬空那一行挂新建入口")
        let row = try XCTUnwrap(editor.taskRows.first(where: { $0.isDangling }))
        XCTAssertEqual(row.target, "给迁移写回归用例")
        XCTAssertNil(row.status)

        let button = try XCTUnwrap(editor.subviews.compactMap { $0 as? NewTaskButton }.first)
        XCTAssertEqual(button.targetTitle, "给迁移写回归用例")
        button.performClick(nil)

        // issue #90 起按钮只开面板，标题已预填。
        XCTAssertTrue(app.isShowingNewNote)
        XCTAssertEqual(app.newNoteRequest.title, "给迁移写回归用例")
        let created = try XCTUnwrap(app.createNote(title: "给迁移写回归用例", isTask: true))

        // 待办建出来了。
        XCTAssertEqual(created.taskStatus, .todo)
        XCTAssertEqual(created.taskStatus, .todo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: taskFileURL(created.id).path))
        // 这一行不变：靠 `taskRowTable` 刷新接上边。
        XCTAssertEqual(try liveBody(journal.id), "- [ ] 别的待办\n- [ ] [[给迁移写回归用例]]")

        // 树上的刷新链路：`AppState.taskRowTable` 换新 → 编辑器重排（RootView 里同一条判断）。
        XCTAssertNotNil(app.taskRowTable.targets[TextNormalizer.key("给迁移写回归用例")])
        coordinator.parent = makeParent(text: editor.string, app: app)
        coordinator.restyle(force: true)

        XCTAssertEqual(editor.newTaskButtonCount, 0, "接上待办后不再挂新建入口")
        let refreshed = try XCTUnwrap(editor.taskRows.first(where: { $0.target == "给迁移写回归用例" }))
        XCTAssertEqual(refreshed.taskId, created.id)
        XCTAssertEqual(refreshed.status, .todo)
        XCTAssertEqual(editor.todoCheckboxCount, 2, "这一行仍然有复选框")
    }

    // MARK: - 批量转换

    func testBatchConvertsTwoAndSkipsDuplicateAndCodeFence() throws {
        _ = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = """
        - [ ] 补一个回滚脚本
        - [ ] 买咖啡豆
        - [ ] 写周报
        ```
        - [ ] 代码块里的不算
        ```
        """
        let (journal, app) = try makeJournal(body)

        app.convertAllTodosToTasks()

        let expected = """
        - [ ] [[补一个回滚脚本]]
        - [ ] 买咖啡豆
        - [ ] [[写周报]]
        ```
        - [ ] 代码块里的不算
        ```
        """
        XCTAssertEqual(try liveBody(journal.id), expected)
        XCTAssertNotNil(try task("补一个回滚脚本"))
        XCTAssertNotNil(try task("写周报"))
        XCTAssertNil(try task("代码块里的不算"), "围栏代码块里的行不转")
        // 重名的那一条不建第二条、不改正文。
        XCTAssertEqual(try repo.summaries().filter { $0.type == NoteTypes.taskID }.count, 3)
        let message = try XCTUnwrap(app.statusMessage)
        XCTAssertTrue(message.contains("2"), "要报成功条数，实际：\(message)")
        XCTAssertTrue(message.contains("1"), "要报跳过条数，实际：\(message)")
    }

    // MARK: - 幂等：任务行不会被再转一次

    func testTaskRowsAreNotConvertedAgain() throws {
        _ = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = "- [ ] [[买咖啡豆]]\n- [ ] [[还没建的待办]]\n- [ ] 补一个回滚脚本"
        let (journal, app) = try makeJournal(body)

        app.convertAllTodosToTasks()

        // 只有行内待办那一行变了；两条任务行（一条已解析、一条悬空）原样留着。
        XCTAssertEqual(
            try liveBody(journal.id),
            "- [ ] [[买咖啡豆]]\n- [ ] [[还没建的待办]]\n- [ ] [[补一个回滚脚本]]"
        )
        XCTAssertEqual(try repo.summaries().filter { $0.type == NoteTypes.taskID }.count, 2)

        // 单条也一样：光标停在任务行上时不转（幂等）。
        app.convertTodoToTask(lineIndex: 0)
        XCTAssertEqual(
            try liveBody(journal.id),
            "- [ ] [[买咖啡豆]]\n- [ ] [[还没建的待办]]\n- [ ] [[补一个回滚脚本]]"
        )
        XCTAssertEqual(try repo.summaries().filter { $0.type == NoteTypes.taskID }.count, 2)
    }

    // MARK: - 右键菜单入口

    /// 右键菜单第一项是「转为待办」：命中行内待办时可点，命中任务行时置灰。
    func testContextMenuOffersConvertOnInlineTodoOnly() throws {
        _ = try repo.createTask(title: "买咖啡豆", status: .todo)
        let body = "- [ ] 补一个回滚脚本\n- [ ] [[买咖啡豆]]"
        let (_, app) = try makeJournal(body)
        let (editor, window, _) = makeEditor(body, app: app)

        let boxes = editor.todoCheckboxItems.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertEqual(boxes.count, 2)

        func item(for box: NSRect) throws -> NSMenuItem {
            let point = NSPoint(x: box.maxX + 20, y: box.midY + 2)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: editor.convert(point, to: nil),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            ))
            let menu = try XCTUnwrap(editor.menu(for: event))
            return try XCTUnwrap(menu.items.first)
        }

        let onTodo = try item(for: boxes[0].frame)
        XCTAssertEqual(onTodo.title, "转为待办")
        XCTAssertTrue(editor.validateMenuItem(onTodo))

        // 已经是任务行：不再提供转换（幂等）。
        let onTaskRow = try item(for: boxes[1].frame)
        XCTAssertEqual(onTaskRow.title, "转为待办")
        XCTAssertFalse(editor.validateMenuItem(onTaskRow))
    }

    // MARK: - 正文改写（纯函数）

    /// 改写只动文字：缩进、复选框、行尾 `\r` 都留着；不是行内待办的行返回 nil。
    func testWrappingLinkKeepsMarkerIndentAndCarriageReturn() {
        let body = "  - [x] 买咖啡豆\r\n普通段落"
        let rewritten = TodoConversion.wrappingLink(in: body, at: 0, title: "买咖啡豆")
        XCTAssertEqual(rewritten, "  - [x] [[买咖啡豆]]\r\n普通段落")
        XCTAssertNil(TodoConversion.wrappingLink(in: body, at: 1, title: "普通段落"), "不是行内待办的行要返回 nil")
    }

    /// `[[ ]]` 与显示名分隔符包不进去：这类行跳过，不把正文写坏。
    func testUnwrappableTextIsSkipped() throws {
        let body = "- [ ] 看 [[某篇笔记]] 的结论\n- [ ] 用竖线 | 分隔"
        let (journal, app) = try makeJournal(body)

        app.convertAllTodosToTasks()

        XCTAssertEqual(try liveBody(journal.id), body)
        XCTAssertEqual(try repo.summaries().filter { $0.type == NoteTypes.taskID }.count, 0)
        XCTAssertTrue(TodoConversion.isWrappable("买咖啡豆"))
        XCTAssertFalse(TodoConversion.isWrappable("含 [ ] 的文字"))
        XCTAssertFalse(TodoConversion.isWrappable(""))
    }
}

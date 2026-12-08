import AppKit
import XCTest
@testable import Silvics

/// issue #90：建待办只留一条主入口（正文里写 `[[标题]]`），
/// 弹面板里再选类型、模板、状态、到期；另外三个入口收敛到同一面板。
///
/// 用例编号对应 issue #90 的 C 系列，写进 `docs/日记编辑器边界用例.md`。
@MainActor
final class Issue90CreateTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("issue90-create")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 夹具

    private func task(_ title: String) throws -> Note? {
        let key = TextNormalizer.key(title)
        for summary in try repo.summaries() where summary.type == NoteTypes.taskID {
            if TextNormalizer.key(summary.title) == key { return try repo.task(id: summary.id) }
        }
        return nil
    }

    private func makeJournal(_ body: String) throws -> (journal: Note, app: AppState) {
        var journal = try repo.journalNote(on: "2026-12-03", using: [])
        journal.body = body
        journal = try repo.save(journal)
        let app = AppState(repo: repo)
        app.select(journal.id)
        return (journal, app)
    }

    private func taskFileText(_ id: String) throws -> String {
        try String(contentsOf: vault.url.appendingPathComponent("tasks/\(id).md"), encoding: .utf8)
    }

    // MARK: - C01 / C02 默认类型按上下文

    func testC01C02TodoRowCaretWantsTaskOthersWantNote() {
        // 待办行：光标在链接文字里 → 待办。
        XCTAssertTrue(TodoLineSyntax.isTodoRow("- [ ] [[确认 PG 版本]]", caretOffset: 8))
        XCTAssertTrue(TodoLineSyntax.isTodoRow("* [x] [[确认 PG 版本]]", caretOffset: 8))
        XCTAssertTrue(TodoLineSyntax.isTodoRow("    - [ ] [[确认 PG 版本]]", caretOffset: 12), "缩进不影响")
        // 普通段落、无复选框、有序列表、文字后面才有链接：都按笔记。
        XCTAssertFalse(TodoLineSyntax.isTodoRow("今天读 [[确认 PG 版本]]", caretOffset: 6))
        XCTAssertFalse(TodoLineSyntax.isTodoRow("- [[确认 PG 版本]]", caretOffset: 4))
        XCTAssertFalse(TodoLineSyntax.isTodoRow("1. [ ] [[确认 PG 版本]]", caretOffset: 10))
        XCTAssertFalse(TodoLineSyntax.isTodoRow("- [ ] 看 [[确认 PG 版本]]", caretOffset: 12))
    }

    /// C02 的补全侧：待办行里的「新建」要标成待办，浮层文案才写「新建待办」。
    func testC02CompletionMarksCreateItemAsTaskInTodoRow() {
        let note = CompletionItem(
            id: "n1", title: "买咖啡豆", status: .seedling, backlinkCount: 0, isCreate: false
        )
        let create = CompletionItem(
            id: "create:123", title: "123", status: .seedling, backlinkCount: 0, isCreate: true
        )

        let inTaskRow = CompletionItem.markingCreates([note, create], asTask: true)
        XCTAssertFalse(inTaskRow[0].isTaskCreate, "已有条目不动")
        XCTAssertTrue(inTaskRow[1].isTaskCreate)

        let inProse = CompletionItem.markingCreates([note, create], asTask: false)
        XCTAssertFalse(inProse[1].isTaskCreate)
    }

    // MARK: - C05 待办模块 `⌘N` 预选待办

    func testC05NewInTasksModulePreselectsTask() {
        let app = AppState(repo: repo)
        app.selectModule(.tasks)

        app.newInActiveModule()

        XCTAssertTrue(app.isShowingNewNote)
        XCTAssertTrue(app.newNoteRequest.isTask, "待办模块的 ⌘N 预选待办")
        XCTAssertTrue(app.newNoteRequest.opensAfterCreate)
        XCTAssertEqual(app.newNoteRequest.title, "")
    }

    func testC05NotesModulePreselectsNote() {
        let app = AppState(repo: repo)
        app.selectModule(.notes)

        app.newInActiveModule()

        XCTAssertTrue(app.isShowingNewNote)
        XCTAssertFalse(app.newNoteRequest.isTask)
    }

    /// C05 的面板侧：待办模块打开面板后切成「笔记」，建出的是普通笔记，不留空待办。
    func testC05SwitchingToNoteCreatesNoteNotTask() throws {
        let app = AppState(repo: repo)
        app.selectModule(.tasks)
        app.newInActiveModule()

        let created = try XCTUnwrap(app.createNote(title: "稀疏重复优于集中突击", isTask: false))

        XCTAssertEqual(created.type, NoteTypes.noteID)
        XCTAssertEqual(try repo.summaries().filter { $0.type == NoteTypes.taskID }.count, 0)
        XCTAssertFalse(app.isShowingNewNote)
    }

    // MARK: - C06 模板 + 状态 + 到期一次写完

    func testC06TemplateStatusAndDueWrittenInOneGo() throws {
        try JournalTemplates.create(
            name: "周会准备", order: "3", purpose: .task,
            body: "## 议程\n- [ ] 收集上周数据\n", in: vault.url
        )
        let app = AppState(repo: repo)

        let created = try XCTUnwrap(app.createNote(
            title: "周三周会",
            isTask: true,
            template: "周会准备",
            status: .workInProgress,
            due: "2026-12-06"
        ))

        XCTAssertEqual(created.type, NoteTypes.taskID)
        XCTAssertEqual(created.taskStatus, .workInProgress)
        XCTAssertEqual(created.taskDue, "2026-12-06")
        XCTAssertNil(created.taskDone, "新建不可能是终态，`task.done` 不写")
        XCTAssertEqual(created.body, "## 议程\n- [ ] 收集上周数据", "模板正文原样进正文（只裁前后空行）")

        // frontmatter 一次写好：任务段里 status 与 due 都在，且没有 done。
        let text = try taskFileText(created.id)
        XCTAssertTrue(text.contains("status: work_in_progress"))
        XCTAssertTrue(text.contains("due: 2026-12-06"))
        XCTAssertFalse(text.contains("done:"), "`task.done` 不留空值")
    }

    // MARK: - C07 面板里改成重名

    func testC07DuplicateTitleKeepsPanelAndCreatesNothing() throws {
        let existing = try repo.createTask(title: "买咖啡豆", status: .workInProgress)
        let app = AppState(repo: repo)
        app.requestNewNote(title: "买咖啡豆", isTask: true)

        let created = app.createNote(title: "买咖啡豆", isTask: true)

        XCTAssertNil(created, "重名不建")
        XCTAssertTrue(app.isShowingNewNote, "面板不关，用户还在里面改标题")
        let tasks = try repo.summaries().filter { $0.type == NoteTypes.taskID }
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.id, existing.id)
        XCTAssertTrue(app.statusMessage?.contains("买咖啡豆") == true, "提示里要带标题")
    }

    // MARK: - C08 标题校验

    func testC08TitleValidationRejectsShortAndMarkedTitles() {
        XCTAssertNotNil(TextNormalizer.validateTitle("回滚"))
        XCTAssertNotNil(TextNormalizer.validateTitle("补一个 [ ] 回滚脚本"))
        XCTAssertNil(TextNormalizer.validateTitle("补一个回滚脚本"))
    }

    // MARK: - C10 补全链路：面板改了标题，回调拿到最终标题

    func testC10CreatedCallbackReceivesFinalTitle() throws {
        let app = AppState(repo: repo)
        var received: String?
        app.requestNewNote(
            title: "确认 PG 版本",
            isTask: true,
            opensAfterCreate: false,
            onCreated: { received = $0.title }
        )

        _ = app.createNote(title: "确认 PostgreSQL 版本", isTask: true)

        XCTAssertEqual(received, "确认 PostgreSQL 版本", "写回正文的是面板里改后的标题")
    }

    /// 补全链路不跳转：跳走之后原来那一篇就看不见了。
    func testC10CompletionCreationKeepsCurrentNote() throws {
        let (journal, app) = try makeJournal("- [ ] [[确认 PG 版本]]")
        app.requestNewNote(title: "确认 PG 版本", isTask: true, opensAfterCreate: false)

        _ = app.createNote(title: "确认 PG 版本", isTask: true)

        XCTAssertEqual(app.current?.id, journal.id, "停在原日记上")
        XCTAssertEqual(app.selection, journal.id)
    }

    // MARK: - C04 悬空行入口：只开面板，不直接建

    func testC04DanglingNewTaskOpensPanelWithoutCreating() throws {
        let (_, app) = try makeJournal("- [ ] [[给迁移写回归用例]]")

        app.createTaskForTodoTitle("给迁移写回归用例")

        XCTAssertTrue(app.isShowingNewNote)
        XCTAssertEqual(app.newNoteRequest.title, "给迁移写回归用例")
        XCTAssertTrue(app.newNoteRequest.isTask)
        XCTAssertFalse(app.newNoteRequest.opensAfterCreate, "建完停在日记上，这一行原地变样")
        XCTAssertNotNil(app.newNoteRequest.hint)
        XCTAssertNil(try task("给迁移写回归用例"), "面板还没确认，不能建")

        _ = app.createNote(title: "给迁移写回归用例", isTask: true)
        XCTAssertNotNil(try task("给迁移写回归用例"))
    }

    // MARK: - C03 行内待办「转为待办」走面板

    func testC03ConvertOpensPanelThenRewritesLine() throws {
        let (journal, app) = try makeJournal("- [ ] 补一个回滚脚本\n- [ ] 买咖啡豆")

        app.convertTodoToTask(lineIndex: 0)

        XCTAssertTrue(app.isShowingNewNote)
        XCTAssertEqual(app.newNoteRequest.title, "补一个回滚脚本")
        XCTAssertTrue(app.newNoteRequest.isTask)
        XCTAssertEqual(app.newNoteRequest.convertLineIndex, 0)
        XCTAssertNil(try task("补一个回滚脚本"), "确认前不建、不改正文")

        _ = app.createNote(title: "补一个回滚脚本", isTask: true, status: .workInProgress)

        let created = try XCTUnwrap(try task("补一个回滚脚本"))
        XCTAssertEqual(created.taskStatus, .workInProgress, "面板里选的状态要落盘")
        let body = try repo.note(id: journal.id)?.body
        XCTAssertEqual(body, "- [ ] [[补一个回滚脚本]]\n- [ ] 买咖啡豆", "只换这一行，第二行原样")
    }

    /// 光标停在任务行上（不是行内待办）：不面板、不建、不改正文。
    func testC03TaskRowIsNotConvertible() throws {
        _ = try repo.createTask(title: "买咖啡豆", status: .todo)
        let (journal, app) = try makeJournal("- [ ] [[买咖啡豆]]")

        app.convertTodoToTask(lineIndex: 0)

        XCTAssertFalse(app.isShowingNewNote)
        XCTAssertEqual(try repo.note(id: journal.id)?.body, "- [ ] [[买咖啡豆]]")
    }

    // MARK: - C11 取消：半截的 `[[` 要补成悬空链接

    private func makeEditor(_ text: String) -> (EditorTextView, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 320))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 460, height: 320)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        return (textView, coordinator)
    }

    func testC11CancelClosesHalfTypedLinkWithoutCreating() throws {
        let text = "- [ ] [[确认 PG 版本"
        let (textView, coordinator) = makeEditor(text)
        let range = NSRange(location: 6, length: (text as NSString).length - 6)

        coordinator.closePendingLink(replacing: range)

        XCTAssertEqual(textView.string, "- [ ] [[确认 PG 版本]]", "取消后留一条悬空链接，不留半截方括号")
        XCTAssertEqual(textView.selectedRange().location, (textView.string as NSString).length, "光标停在链接后")

        // 已经有 `]]` 的，不重复补。
        coordinator.closePendingLink(replacing: range)
        XCTAssertEqual(textView.string, "- [ ] [[确认 PG 版本]]")
        // 取消不建任何东西。
        XCTAssertEqual(try repo.summaries().filter { $0.type == NoteTypes.taskID }.count, 0)
    }

    /// 面板里改了标题：写回正文的是最终标题，不是补全时那段查询。
    func testC10InsertUsesFinalTitle() throws {
        let text = "- [ ] [[确认 PG"
        let (textView, coordinator) = makeEditor(text)
        let range = NSRange(location: 6, length: (text as NSString).length - 6)

        coordinator.insertLink("确认 PG 版本", replacing: range)

        XCTAssertEqual(textView.string, "- [ ] [[确认 PG 版本]]")
    }

    // MARK: - C12 连按两次只建一条

    func testC12SecondConfirmCannotCreateDuplicate() throws {
        let app = AppState(repo: repo)
        app.requestNewNote(title: "买咖啡豆", isTask: true)
        let first = app.createNote(title: "买咖啡豆", isTask: true)
        XCTAssertNotNil(first)

        // 面板已经关了；再确认一次（旧回调）也只可能是重名拒绝。
        let second = app.createNote(title: "买咖啡豆", isTask: true)
        XCTAssertNil(second)
        XCTAssertEqual(try repo.summaries().filter { $0.type == NoteTypes.taskID }.count, 1)
    }
}

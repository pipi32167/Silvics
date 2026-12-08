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

    /// C02 的补全侧（issue #92 起改成并列两条）：命中的已有条目排在前面，两条新建跟在最后；
    /// 「新建笔记」还是「新建待办」由条目自己带，不再按插入点改写已有条目。
    func testC02CompletionListsHitsBeforeBothCreates() throws {
        _ = try repo.create(title: "买咖啡豆")

        let items = try repo.completionItems(query: "咖啡")

        XCTAssertEqual(items.map(\.isCreate), [false, true, true], "命中项在前，两条新建在后")
        XCTAssertEqual(items.first?.title, "买咖啡豆")
        XCTAssertEqual(items.last?.title, "咖啡", "两条新建的标题都是这段查询")
    }

    // MARK: - C09–C16 补全面板并列「新建笔记」与「新建待办」（issue #92）

    /// 补全链路的编辑器：`completionProvider` 接真库，面板确认 / 取消交给调用方。
    private func makeCompletionEditor(
        _ text: String,
        onRequestNewNote: @escaping (String, Bool, NewNoteLinkActions) -> Void
    ) -> (textView: EditorTextView, window: NSWindow, coordinator: NoteEditorView.Coordinator) {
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

        let store = repo!
        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { query, limit in
                (try? store.completionItems(query: query, limit: limit)) ?? []
            },
            onRequestNewNote: onRequestNewNote,
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    private func type(_ text: String, into textView: NSTextView) {
        for character in text {
            textView.insertText(String(character), replacementRange: textView.selectedRange())
        }
    }

    /// 真按键：`keyDown` → `interpretKeyEvents` → `doCommand(by:)`，与用户按的是同一条路。
    private func pressKey(
        _ characters: String, keyCode: UInt16, in textView: EditorTextView, window: NSWindow
    ) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
        textView.keyDown(with: event)
    }

    private func pressReturn(in textView: EditorTextView, window: NSWindow) throws {
        try pressKey("\r", keyCode: 36, in: textView, window: window)
    }

    private func pressDown(in textView: EditorTextView, window: NSWindow) throws {
        try pressKey("\u{F701}", keyCode: 125, in: textView, window: window)
    }

    /// C09 待办行 `- [ ] [[12`：两条新建都在，第 0 条是「新建待办」，回车提交的就是待办。
    func testC09TodoRowOffersBothCreatesWithTaskFirst() throws {
        let creates = try repo.completionItems(query: "12").filter(\.isCreate)
        XCTAssertEqual(creates.count, 2, "待办行里两条新建都该出现")

        var received: (title: String, isTask: Bool)?
        let (textView, window, _) = makeCompletionEditor("- [ ] ") { title, isTask, _ in
            received = (title, isTask)
        }

        type("[[12", into: textView)
        XCTAssertEqual(textView.string, "- [ ] [[12]]", "自动配对：光标后补了 `]]`")

        try pressReturn(in: textView, window: window)

        XCTAssertEqual(received?.title, "12")
        XCTAssertEqual(received?.isTask, true, "待办行第 0 条是「新建待办」")
    }

    /// C10 普通段落 `[[12`：第 0 条是「新建笔记」；按一下 ↓ 选第 1 条，提交的是待办。
    func testC10ProseOffersBothCreatesWithNoteFirst() throws {
        var received: [(title: String, isTask: Bool)] = []

        let prose = makeCompletionEditor("今天读 ") { title, isTask, _ in received.append((title, isTask)) }
        type("[[12", into: prose.textView)
        try pressReturn(in: prose.textView, window: prose.window)
        XCTAssertEqual(received.last?.title, "12")
        XCTAssertEqual(received.last?.isTask, false, "普通段落第 0 条是「新建笔记」")

        let second = makeCompletionEditor("今天读 ") { title, isTask, _ in received.append((title, isTask)) }
        type("[[12", into: second.textView)
        try pressDown(in: second.textView, window: second.window)
        try pressReturn(in: second.textView, window: second.window)
        XCTAssertEqual(received.last?.isTask, true, "↓ 选到第 1 条「新建待办」")
    }

    /// C11 空查询：自动配对的 `[[]]` 光标居中，一条新建项都不出。
    func testC11EmptyQueryOffersNoCreateItem() throws {
        XCTAssertTrue(try repo.completionItems(query: "").isEmpty, "空查询不查库也不出新建")

        var received: String?
        let (textView, window, _) = makeCompletionEditor("") { title, _, _ in received = title }

        type("[[", into: textView)
        XCTAssertEqual(textView.string, "[[]]", "自动配对，光标停在中间")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 2, length: 0), "光标停在两个 `[[` 之间")

        // 没有新建项可以选，回车只是换行：不建任何东西。
        try pressReturn(in: textView, window: window)
        XCTAssertNil(received, "空查询回车不建任何东西")
        XCTAssertEqual(textView.string, "[[\n]]")
    }

    /// C12 两条新建 id 唯一：`ForEach` 靠 id 认行，撞了会丢一条。
    func testC12TwoCreatesHaveDistinctIds() throws {
        let creates = try repo.completionItems(query: "12").filter(\.isCreate)

        XCTAssertEqual(creates.map(\.id), ["create:note:12", "create:task:12"])
        XCTAssertEqual(Set(creates.map(\.id)).count, 2)
    }

    /// C13 光标后带自动补的 `]]`：替换区间要把它一起吃掉，正文不能写成 `[[标题]]]]`。
    func testC13CommitSwallowsAutoClosedBrackets() throws {
        let text = "今天读 [[12]]"
        let range = NSRange(location: 4, length: 4)
        XCTAssertEqual(
            WikiScanner.commitReplacementRange(range, in: text), NSRange(location: 4, length: 6),
            "补全区间不含 `]]`，提交时替换区间必须覆盖它"
        )

        let prose = makeCompletionEditor("今天读 ") { _, _, actions in actions.insert("确认 PG 版本") }
        type("[[12", into: prose.textView)
        try pressReturn(in: prose.textView, window: prose.window)
        XCTAssertEqual(prose.textView.string, "今天读 [[确认 PG 版本]]", "笔记：不能出现 `[[…]]]]`")

        let task = makeCompletionEditor("- [ ] ") { _, _, actions in actions.insert("确认 PG 版本") }
        type("[[12", into: task.textView)
        try pressReturn(in: task.textView, window: task.window)
        XCTAssertEqual(task.textView.string, "- [ ] [[确认 PG 版本]]", "待办：同样不能多一个 `]]`")
    }

    /// C15 已有同名笔记：两条新建都不出现。
    func testC15ExistingNoteHidesBothCreates() throws {
        _ = try repo.create(title: "12")

        let items = try repo.completionItems(query: "12")

        XCTAssertTrue(items.filter(\.isCreate).isEmpty, "同名已存在就不给新建项")
        XCTAssertEqual(items.count, 1, "命中的那一条还在")
    }

    /// C16 一次补全只占一步撤销：⌘Z 一次回到补全前，正文不留半截。
    func testC16CompletionCommitIsSingleUndoStep() throws {
        let (textView, window, _) = makeCompletionEditor("今天读 ") { _, _, actions in
            actions.insert("确认 PG 版本")
        }
        type("[[12", into: textView)

        try pressReturn(in: textView, window: window)
        XCTAssertEqual(textView.string, "今天读 [[确认 PG 版本]]")

        NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: textView, from: nil)
        XCTAssertEqual(
            textView.string, "今天读 [[]]",
            "查询字与插入同属一步：一次 ⌘Z 连插入和查询一起退掉，不留在 `[[12]]` 这种半截态"
        )
        XCTAssertFalse(textView.string.contains("确认"), "撤销后不留新建的标题")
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

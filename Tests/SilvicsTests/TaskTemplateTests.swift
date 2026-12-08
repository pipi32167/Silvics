import XCTest
@testable import Silvics

/// issue #70 第 6 步：任务模板（`template.for: task`）与新建待办面板。
///
/// 用例编号对应 `docs/计划-待办任务双链.md` 第 13.4 节 T25–T27：
/// - T25 `template.for: task` 的模板建任务，正文按模板注入，`- [ ]` 保留。
/// - T26 没有 `template.for` 的旧模板只出现在日记骨架，不出现待办面板。
/// - T27 模板正文含 `[[尚未存在]]`：注入后是悬空链接，不建笔记。
///
/// 另外守住三件相容的事：`for` 缺省按日记算、`template.for` 在排序与编辑后不丢、
/// frontmatter 的未知键原样保留。
@MainActor
final class TaskTemplateTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("tasktemplate")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 夹具

    private var templatesDir: URL {
        vault.url.appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
    }

    private func templateURL(_ name: String) -> URL {
        templatesDir.appendingPathComponent("\(name).md")
    }

    private func templateText(_ name: String) throws -> String {
        try String(contentsOf: templateURL(name), encoding: .utf8)
    }

    /// 直接写一份模板文件：用来造面板造不出来的写法（未知键、不认识的 `for` 值）。
    private func writeTemplateFile(_ name: String, _ text: String) throws {
        try FileManager.default.createDirectory(at: templatesDir, withIntermediateDirectories: true)
        try text.write(to: templateURL(name), atomically: true, encoding: .utf8)
    }

    private func taskFileText(_ id: String) throws -> String {
        try String(
            contentsOf: vault.url.appendingPathComponent("tasks/\(id).md"),
            encoding: .utf8
        )
    }

    private let meetingBody = """
    ## 议程
    - [ ] 收集上周数据
    - [ ] 列出阻塞项
    """

    // MARK: - T25 任务模板建待办，正文按模板注入

    func testT25TaskTemplateInjectsBodyAndKeepsTodoLines() throws {
        try JournalTemplates.create(
            name: "周会准备", order: "3", purpose: .task, body: meetingBody, in: vault.url
        )
        let app = AppState(repo: repo)
        app.selectModule(.tasks)

        let created = try XCTUnwrap(app.createNote(title: "周三周会", isTask: true, template: "周会准备"))

        XCTAssertEqual(created.type, NoteTypes.taskID)
        XCTAssertEqual(created.taskStatus, .todo, "面板建的是「待办」状态的待办")
        XCTAssertEqual(created.body, meetingBody, "模板正文原样注入：`## 议程` 与 `- [ ]` 都在")
        XCTAssertEqual(
            JournalTodos.openCount(in: created.body), 2,
            "`- [ ] X` 是待办自己的行内待办，不转成任务引用"
        )
        XCTAssertTrue(try repo.taskRows(in: created.body).isEmpty, "正文里没有 `[[ ]]`，一行任务行都没有")
        XCTAssertTrue(try taskFileText(created.id).contains("task:"), "文件落 tasks/，frontmatter 带 task 段")
    }

    /// 任务模板不进 `⌘⇧J` 的骨架：日记侧只认 `.journal` 的那一份。
    func testT25TaskTemplateStaysOutOfJournalSkeleton() throws {
        try JournalTemplates.create(
            name: "周会准备", order: "1", purpose: .task, body: meetingBody, in: vault.url
        )
        try JournalTemplates.create(
            name: "工作", order: "2", body: "- [ ] 写批次 7 的测试", in: vault.url
        )
        let app = AppState(repo: repo)

        XCTAssertEqual(app.taskTemplateChoices().map(\.name), ["周会准备"], "新建待办面板只列任务模板")
        XCTAssertEqual(app.journalTemplateChoices().map(\.name), ["工作"], "「模板…」面板只列日记模板")
        XCTAssertEqual(
            JournalTemplates.skeleton(named: ["周会准备", "工作"], in: vault.url),
            "## 工作\n- [ ] 写批次 7 的测试\n"
        )
        XCTAssertEqual(
            JournalTemplates.newJournalNames(in: vault.url, remembered: ["周会准备"]),
            ["工作"],
            "记忆里留着任务模板也退回默认的日记模板"
        )
    }

    // MARK: - T26 没有 `template.for` 的旧模板只进日记骨架

    func testT26TemplateWithoutForStaysJournalOnly() throws {
        try writeTemplateFile("工作", """
        ---
        template:
          name: 工作
          order: 1
        ---
        - [ ] 写批次 7 的测试
        """)
        let app = AppState(repo: repo)

        XCTAssertEqual(JournalTemplates.load(in: vault.url).map(\.purpose), [.journal], "缺 for 按日记算")
        XCTAssertEqual(JournalTemplates.templates(for: .journal, in: vault.url).map(\.name), ["工作"])
        XCTAssertTrue(app.taskTemplateChoices().isEmpty, "旧模板不进新建待办面板")
        XCTAssertEqual(JournalTemplates.taskBody(named: "工作", in: vault.url), "", "日记模板不注入待办正文")
        XCTAssertEqual(
            JournalTemplates.skeleton(named: ["工作"], in: vault.url),
            "## 工作\n- [ ] 写批次 7 的测试\n",
            "旧模板照旧进日记骨架"
        )
    }

    /// `for` 写了不认识的值：按日记算，不凭空消失一份模板。
    func testT26UnknownForValueFallsBackToJournal() throws {
        try writeTemplateFile("复盘", """
        ---
        template:
          name: 复盘
          order: 1
          for: 剪藏
        ---
        - [ ] 回看本周
        """)

        XCTAssertEqual(JournalTemplates.load(in: vault.url).first?.purpose, .journal)
        XCTAssertTrue(JournalTemplates.templates(for: .task, in: vault.url).isEmpty)
    }

    // MARK: - T27 模板正文里的悬空链接

    func testT27TemplateLinkStaysDanglingAndCreatesNoNote() throws {
        try JournalTemplates.create(
            name: "周会准备", order: "1", purpose: .task,
            body: "## 议程\n- [ ] [[尚未存在]] 的数据",
            in: vault.url
        )
        let app = AppState(repo: repo)
        let before = try repo.summaries().map(\.title)

        let created = try XCTUnwrap(app.createNote(title: "周三周会", isTask: true, template: "周会准备"))

        let after = try repo.summaries().map(\.title)
        XCTAssertEqual(after.count, before.count + 1, "只建了这一条待办")
        XCTAssertFalse(after.contains("尚未存在"), "`[[尚未存在]]` 不建笔记")
        XCTAssertEqual(try repo.danglingTargets(), ["尚未存在"], "注入后是悬空链接")

        let row = try XCTUnwrap(try repo.taskRows(in: created.body).first)
        XCTAssertNil(row.taskId)
        XCTAssertTrue(row.isDangling, "悬空行留给「新建待办」入口")
        XCTAssertEqual(row.target, "尚未存在")
    }

    // MARK: - 没有模板时正文为空

    func testBlankTemplateWritesFrontmatterOnly() throws {
        try JournalTemplates.create(name: "周会准备", order: "1", purpose: .task, body: meetingBody, in: vault.url)
        let app = AppState(repo: repo)

        XCTAssertEqual(app.taskTemplateChoices().map(\.name), ["周会准备"], "夹具：有任务模板可挑")
        let created = try XCTUnwrap(app.createNote(title: "没有模板的待办", isTask: true))

        XCTAssertEqual(created.body, "", "不选模板时正文为空")
        XCTAssertEqual(created.taskStatus, .todo)
        XCTAssertTrue(try taskFileText(created.id).contains("task:"), "只写 frontmatter")
    }

    // MARK: - `template.for` 与未知键不丢

    /// 写文件时的编码：日记模板不写 `for:`（旧文件重编码后字节不变），任务模板写 `for: task`。
    func testEncodeWritesForOnlyForTaskTemplates() {
        XCTAssertFalse(JournalTemplates.encode(name: "工作", order: 1, body: "").contains("for:"))
        XCTAssertTrue(
            JournalTemplates.encode(name: "周会准备", order: 2, purpose: .task, body: "")
                .contains("  for: task")
        )
    }

    /// 排序只改 `order` 那一行：`for` 与别的键（含本版本不认识的）原样留着。
    func testReorderKeepsTemplateForAndUnknownKeys() throws {
        try writeTemplateFile("周会准备", """
        ---
        color: red
        template:
          name: 周会准备
          order: 3
          for: task
          owner: 我
        ---
        ## 议程
        - [ ] 收集上周数据
        """)
        let loaded = try XCTUnwrap(JournalTemplates.load(in: vault.url).first)
        XCTAssertEqual(loaded.purpose, .task)

        _ = try JournalTemplates.reorder([loaded], in: vault.url)

        let text = try templateText("周会准备")
        XCTAssertTrue(text.contains("color: red"), "顶层未知键原样保留")
        XCTAssertTrue(text.contains("for: task"), "`template.for` 不丢")
        XCTAssertTrue(text.contains("owner: 我"), "段里未知键原样保留")
        XCTAssertTrue(text.contains("order: 1"), "排序只换 order 那一行")
        XCTAssertEqual(JournalTemplates.load(in: vault.url).first?.purpose, .task)
        XCTAssertEqual(try JournalTemplates.taskBody(named: "周会准备", in: vault.url), "## 议程\n- [ ] 收集上周数据")
    }

    /// 面板里改正文 / 改顺序：`template.for` 跟着这一份走，不会被写成日记模板。
    func testUpdateKeepsTaskPurpose() throws {
        let created = try JournalTemplates.create(
            name: "周会准备", order: "1", purpose: .task, body: meetingBody, in: vault.url
        )

        let updated = try JournalTemplates.update(
            created, name: "周会准备", order: "2", body: "- [ ] 列出阻塞项", in: vault.url
        )

        XCTAssertEqual(updated.purpose, .task)
        XCTAssertEqual(updated.order, 2)
        XCTAssertTrue(try templateText("周会准备").contains("for: task"))
        XCTAssertEqual(JournalTemplates.templates(for: .task, in: vault.url).map(\.name), ["周会准备"])
    }
}

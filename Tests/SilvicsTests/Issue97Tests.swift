import XCTest
@testable import Silvics

/// issue #97：任务引用行的行首图形 + 新建日记带入未完成的待办任务。
///
/// 用户报的场景：日记 `## 工作` 段里用 `[[` 补全新建待办，正文留下的是裸链接 `[[X]]`。
/// 这种行既不是任务行、也不是行内待办 —— 于是长得和普通笔记引用一模一样，没有任何任务图形；
/// 也完全不被「新建日记带入未完成」的链路处理。两件事一起改。
///
/// 用例编号对应 `docs/计划-待办任务双链.md` §13 的 T10c–T10i（识别）与 T17、T32–T36（带入与计数）。
/// 行首图形的渲染用例在 `TaskRowEditorTests`（要真编辑器与 `AppState`）。
final class Issue97Tests: XCTestCase {

    private let vault = TempVault("issue97")
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        repo = vault.repo(try AppDatabase.makeInMemory())
    }

    override func tearDown() {
        repo = nil
    }

    // MARK: - 夹具

    @discardableResult
    private func task(_ title: String, status: TaskStatus = .todo) throws -> Note {
        try repo.createTask(title: title, status: status)
    }

    @discardableResult
    private func seedJournal(date: String, body: String) throws -> Note {
        var journal = try repo.journalNote(on: date, using: [])
        journal.body = body
        return try repo.save(journal)
    }

    private func refs(_ body: String) throws -> [TaskRowRef] {
        try repo.taskRows(in: body)
    }

    /// 日记正文里出现了几次某段文字。
    private func occurrences(of needle: String, in body: String) -> Int {
        body.components(separatedBy: needle).count - 1
    }

    // MARK: - T32 裸链接：未完成的带过来，形态不变

    func testT32NewJournalCarriesOpenBareTaskRefs() throws {
        let open = try task("确认导出格式", status: .workInProgress)
        _ = try task("对齐 PG 版本", status: .done)
        _ = try task("已经取消的任务", status: .cancel)
        _ = try seedJournal(date: "2026-12-09", body: """
        ## 工作
        [[确认导出格式]]
        [[对齐 PG 版本]]
        [[已经取消的任务]]
        """)

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        XCTAssertTrue(today.body.contains("[[确认导出格式]]"), today.body)
        XCTAssertEqual(
            occurrences(of: "[[确认导出格式]]", in: today.body), 1, "只带一条：\(today.body)"
        )
        XCTAssertFalse(today.body.contains("[[对齐 PG 版本]]"), "done 的不带：\(today.body)")
        XCTAssertFalse(today.body.contains("[[已经取消的任务]]"), "cancel 的不带：\(today.body)")
        XCTAssertEqual(today.metaFields["carryFrom"], "2026-12-09")
        XCTAssertEqual(try repo.task(id: open.id)?.taskStatus, .workInProgress, "任务本身不受影响")
    }

    /// 带过去仍是裸链接：不自己补 `- [ ] `，形态跟来源一致。
    func testT32CarriedBareRefKeepsBareForm() throws {
        _ = try task("排查导出超时")
        _ = try seedJournal(date: "2026-12-09", body: "## 工作\n[[排查导出超时]]\n")

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        XCTAssertTrue(today.body.contains("\n[[排查导出超时]]"), today.body)
        XCTAssertFalse(today.body.contains("- [ ] [[排查导出超时]]"), "形态原样：\(today.body)")
        let row = try XCTUnwrap(try refs(today.body).first { $0.target == "排查导出超时" })
        XCTAssertEqual(row.markerRange.length, 0, "带过来的裸链接仍然没有标记前缀")
    }

    // MARK: - T33 复选框任务行：未完成的带，`[x]` 改写成 `[ ]`

    func testT33CarriedCheckboxRowKeepsItsForm() throws {
        _ = try task("给迁移写回归用例")
        _ = try seedJournal(date: "2026-12-09", body: "## 工作\n- [ ] [[给迁移写回归用例]]\n")

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        XCTAssertTrue(today.body.contains("- [ ] [[给迁移写回归用例]]"), today.body)
    }

    func testT33CheckedBoxForOpenTaskIsCarriedUnchecked() throws {
        _ = try task("重跑回归用例", status: .test)
        _ = try seedJournal(date: "2026-12-09", body: "## 工作\n- [x] [[重跑回归用例]]\n")

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        XCTAssertTrue(today.body.contains("- [ ] [[重跑回归用例]]"), "方括号是命令，搬过去要写回未勾选：\(today.body)")
        XCTAssertFalse(today.body.contains("- [x]"), today.body)
    }

    /// 行尾备注一起带（备注只显示，不算判重的一部分）。
    func testT33CarriedRowKeepsTrailingRemark() throws {
        _ = try task("确认导出格式")
        _ = try seedJournal(date: "2026-12-09", body: "## 工作\n[[确认导出格式]] 等运维确认\n")

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        XCTAssertTrue(today.body.contains("[[确认导出格式]] 等运维确认"), today.body)
    }

    // MARK: - T34 悬空的不搬

    func testT34DanglingRowIsNotCarried() throws {
        _ = try task("确认导出格式")
        _ = try seedJournal(date: "2026-12-09", body: """
        ## 工作
        - [ ] [[还没建出来的待办]]
        [[另一个没建出来的待办]]
        - [ ] 行内待办一
        """)

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        XCTAssertFalse(today.body.contains("还没建出来的待办"), "悬空行不搬：\(today.body)")
        XCTAssertTrue(today.body.contains("- [ ] 行内待办一"), "行内待办照旧：\(today.body)")
    }

    // MARK: - T35 落段：同名段、缺段补标题链

    func testT35CarriedRefLandsInSameHeadingSection() throws {
        _ = try task("确认导出格式")
        _ = seedJournalFixture()
        _ = try seedJournal(date: "2026-12-09", body: """
        ## 工作
        - [ ] 工作里的事
        ## 生活
        [[确认导出格式]]
        """)

        let today = try repo.journalNote(on: "2026-12-10", using: ["骨架"])

        let sections = today.body.components(separatedBy: "\n## ")
        let life = try XCTUnwrap(sections.first { $0.hasPrefix("生活") }, today.body)
        XCTAssertTrue(life.contains("[[确认导出格式]]"), "落到同名段：\(today.body)")
        let work = try XCTUnwrap(sections.first { $0.hasPrefix("工作") }, today.body)
        XCTAssertFalse(work.contains("确认导出格式"), today.body)
    }

    func testT35MissingSectionGetsHeadingChain() throws {
        _ = try task("确认导出格式")
        _ = seedJournalFixture()
        _ = try seedJournal(date: "2026-12-09", body: "## 工作\n### 部署\n[[确认导出格式]]\n")

        let today = try repo.journalNote(on: "2026-12-10", using: ["骨架"])

        XCTAssertTrue(today.body.contains("## 工作"), "缺段按层级补标题链：\(today.body)")
        XCTAssertTrue(today.body.contains("### 部署"), today.body)
        let deploy = try XCTUnwrap(today.body.components(separatedBy: "### 部署").last)
        XCTAssertTrue(deploy.contains("[[确认导出格式]]"), "落在补出来的段里：\(today.body)")
    }

    /// 新日记正文里已经出现指向同一任务的 `[[ ]]` 时不再搬（按链接目标判重，换显示名也算同一个）。
    ///
    /// 判据是三件事一起看：一条都没并入、正文逐字节不变、提示语是「已经在正文里了」
    /// （旧实现走不到这条分支：任务引用行根本不是候选，它只会说「没有未完成项」）。
    @MainActor
    func testT35ExistingRefIsNotDuplicated() throws {
        let task = try repo.createTask(title: "确认导出格式", status: .todo)
        _ = try seedJournal(date: "2026-12-09", body: "## 工作\n[[确认导出格式]]\n")
        let today = try repo.journalNote(on: "2026-12-10", using: [])
        // 今天这篇已经自己写过这个任务的引用（换个显示名）。
        let edited = "## 工作\n- [ ] [[确认导出格式|导出格式]]\n"
        var note = today
        note.body = edited
        _ = try repo.save(note)

        let app = AppState(repo: repo)
        app.select(today.id)
        XCTAssertFalse(app.mergePreviousTodos(), "没有可并入的条目")
        XCTAssertTrue(app.statusMessage?.contains("已经在正文里") ?? false, app.statusMessage ?? "")

        let body = try XCTUnwrap(try repo.note(id: today.id)?.body)
        XCTAssertEqual(body, edited, "正文逐字节不变")
        XCTAssertEqual(occurrences(of: "确认导出格式", in: body), 1, "按链接目标判重：\(body)")
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .todo)
    }

    /// 来源里同一个任务写了两次（一次裸链接、一次换显示名）只搬第一条。
    func testT32DuplicateRefsInSourceCarriedOnce() throws {
        _ = try task("确认导出格式")
        _ = try seedJournal(date: "2026-12-09", body: """
        ## 工作
        [[确认导出格式]]
        [[确认导出格式|导出格式]]
        """)

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        XCTAssertEqual(occurrences(of: "确认导出格式", in: today.body), 1, today.body)
    }

    // MARK: - T36 行内待办与任务引用同时带入，条数相加

    func testT36InlineTodosAndTaskRefsAddUp() throws {
        _ = try task("确认导出格式")
        _ = try task("排查导出超时")
        _ = try seedJournal(date: "2026-12-09", body: """
        ## 工作
        - [ ] 行内待办一
        - [ ] 行内待办二

        [[确认导出格式]]

        - [ ] [[排查导出超时]]
        """)

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        let taskLines = try repo.taskRowLines(in: today.body)
        XCTAssertEqual(
            JournalTodos.openCount(in: today.body, skippingLines: taskLines), 2,
            "行内待办 2 条：\(today.body)"
        )
        XCTAssertEqual(
            try refs(today.body).filter(\.countsAsOpen).count, 2,
            "任务引用 2 条：\(today.body)"
        )
        let entry = try XCTUnwrap(try repo.journalEntries().first { $0.date == "2026-12-10" })
        XCTAssertEqual(entry.openTodoCount, 4, "侧栏未完成数 = 行内 2 + 任务引用 2")
    }

    /// 行内待办的「子块整块搬」会吞掉紧跟其后的裸链接行（CommonMark 的 lazy continuation）：
    /// 这一行随块一起过去，任务引用那一遍再按目标判重跳过。块内内容一个字符不改（issue #48 的规则）。
    func testInlineBlockLazilyContinuesIntoBareLink() throws {
        _ = try task("确认导出格式")
        _ = try seedJournal(date: "2026-12-09", body: """
        ## 工作
        - [ ] 行内待办一
        [[确认导出格式]]
        """)

        let today = try repo.journalNote(on: "2026-12-10", using: [])

        XCTAssertTrue(today.body.contains("- [ ] 行内待办一"), today.body)
        XCTAssertEqual(occurrences(of: "[[确认导出格式]]", in: today.body), 1, "只出现一次：\(today.body)")
    }

    // MARK: - 侧栏计数：裸任务引用算一条，悬空不算

    func testJournalEntryCountsBareTaskRefs() throws {
        _ = try task("未完成的任务", status: .workInProgress)
        _ = try task("已完成的任务", status: .done)
        _ = try seedJournal(date: "2026-12-10", body: """
        - [ ] 行内一
        [[未完成的任务]]
        [[已完成的任务]]
        - [ ] [[还没建出来的待办]]
        [[另一个没建出来的待办]]
        """)

        let entry = try XCTUnwrap(try repo.journalEntries().first { $0.date == "2026-12-10" })
        XCTAssertEqual(entry.openTodoCount, 2, "行内 1 条 + 未完成的裸引用 1 条；done 与悬空不计")
    }

    // MARK: - 补记预演：候选数与真并入数都含任务引用

    @MainActor
    func testBackdatePreviewCountsTaskRefs() throws {
        _ = try task("确认导出格式")
        _ = try seedJournal(date: "2026-12-09", body: """
        ## 工作
        - [ ] 行内待办一

        [[确认导出格式]]
        """)
        let app = AppState(repo: repo)

        let preview = app.backdatePreview(day: "2026-12-10")

        XCTAssertEqual(preview.sourceOpenCount, 2, "行内 1 + 任务引用 1")
        XCTAssertEqual(preview.carryCount, 2, "两件都真并进去了")
        XCTAssertEqual(preview.carryFrom, "2026-12-09")
    }

    // MARK: - 手动「融合上次未完成」同样带任务引用

    @MainActor
    func testMergePreviousTodosCarriesTaskRefs() throws {
        let task = try repo.createTask(title: "确认导出格式", status: .test)
        _ = try seedJournal(date: "2026-12-09", body: "## 工作\n[[确认导出格式]]\n")
        let today = try seedJournal(date: "2026-12-10", body: "## 工作\n\n## 生活\n")
        let app = AppState(repo: repo)
        app.select(today.id)

        XCTAssertTrue(app.mergePreviousTodos())

        let body = try XCTUnwrap(try repo.note(id: today.id)?.body)
        XCTAssertTrue(body.contains("[[确认导出格式]]"), body)
        XCTAssertEqual(try repo.task(id: task.id)?.taskStatus, .test, "只是搬引用，不改状态")
    }

    /// 只有任务引用、没有行内待办时也算「有未完成项」，不能报「没有未完成项」。
    @MainActor
    func testMergePreviousTodosWithoutInlineTodosStillRuns() throws {
        _ = try task("确认导出格式")
        _ = try seedJournal(date: "2026-12-09", body: "## 工作\n[[确认导出格式]]\n")
        let today = try seedJournal(date: "2026-12-10", body: "## 工作\n")
        let app = AppState(repo: repo)
        app.select(today.id)

        XCTAssertTrue(app.mergePreviousTodos(), app.statusMessage ?? "")
        XCTAssertTrue(try repo.note(id: today.id)?.body.contains("[[确认导出格式]]") ?? false)
    }

    // MARK: - 夹具：带骨架的模板

    /// 新日记骨架只有 `## 工作` 与 `## 生活` 两段（`T35` 的落段对照）。
    private func seedJournalFixture() {
        let dir = vault.url.appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? "---\ntemplate:\n  name: 骨架\n  order: 1\n---\n## 工作\n\n## 生活\n\n".write(
            to: dir.appendingPathComponent("骨架.md"),
            atomically: true,
            encoding: .utf8
        )
    }
}

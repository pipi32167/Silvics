import XCTest
@testable import Silvics

/// issue #70 第 2 步：任务行与现有日记逻辑的相容。
///
/// 用例编号对应 `docs/计划-待办任务双链.md` 第 13.3 节 T17–T19：
/// 融合不搬任务行、侧栏未完成数两半相加、「行内待办」总览不含任务行。
final class TaskRowCompatTests: XCTestCase {

    private let vault = TempVault("taskrow-compat")
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        repo = vault.repo(try AppDatabase.makeInMemory())
    }

    override func tearDown() {
        repo = nil
    }

    // MARK: - 夹具

    @discardableResult
    private func seedJournal(date: String, body: String) throws -> Note {
        var journal = try repo.journalNote(on: date, using: [])
        journal.body = body
        return try repo.save(journal)
    }

    // MARK: - T17 新建日记带进行内待办与未完成的任务引用（issue #97 改）

    func testT17NewJournalCarriesInlineTodosAndOpenTaskRefs() throws {
        let open = try repo.createTask(title: "跨天常驻的任务", body: "", status: .workInProgress)
        _ = try repo.createTask(title: "已经做完的任务", body: "", status: .done)
        _ = try repo.createTask(title: "已经取消的任务", body: "", status: .cancel)
        _ = try seedJournal(date: "2026-11-21", body: """
        ## 工作
        - [ ] 行内待办一
        - [ ] [[跨天常驻的任务]]
        [[已经做完的任务]]
        [[已经取消的任务]]
        - [ ] [[还没建出来的待办]]
        """)

        let today = try repo.journalNote(on: "2026-11-24", using: [])

        XCTAssertTrue(today.body.contains("- [ ] 行内待办一"), today.body)
        XCTAssertTrue(today.body.contains("- [ ] [[跨天常驻的任务]]"), "未完成的任务引用要搬：\(today.body)")
        XCTAssertEqual(
            today.body.components(separatedBy: "[[跨天常驻的任务]]").count - 1, 1, "只搬一条：\(today.body)"
        )
        XCTAssertFalse(today.body.contains("[[已经做完的任务]]"), "done 的不搬：\(today.body)")
        XCTAssertFalse(today.body.contains("[[已经取消的任务]]"), "cancel 的不搬：\(today.body)")
        XCTAssertFalse(today.body.contains("还没建出来的待办"), "悬空的不搬：\(today.body)")
        XCTAssertEqual(today.metaFields["carryFrom"], "2026-11-21")
        XCTAssertEqual(
            JournalTodos.openCount(in: today.body, skippingLines: try repo.taskRowLines(in: today.body)), 1,
            "行内待办 1 条"
        )
        XCTAssertEqual(try repo.task(id: open.id)?.taskStatus, .workInProgress, "任务本身不受影响")
    }

    // MARK: - T18 侧栏未完成数 = 行内待办未完成 + 未完成任务行

    func testT18SidebarCountAddsOpenTaskRows() throws {
        _ = try repo.createTask(title: "未完成的任务", body: "", status: .workInProgress)
        _ = try repo.createTask(title: "已完成的任务", body: "", status: .done)
        _ = try seedJournal(date: "2026-11-24", body: """
        - [ ] 行内一
        - [ ] 行内二
        - [ ] [[未完成的任务]]
        - [ ] [[已完成的任务]]
        """)

        let entry = try XCTUnwrap(try repo.journalEntries().first { $0.date == "2026-11-24" })
        XCTAssertEqual(entry.openTodoCount, 3, "2 条行内待办 + 1 条未完成任务行")
    }

    // MARK: - T18 悬空行不计入

    func testT18SidebarCountSkipsDanglingRow() throws {
        _ = try repo.createTask(title: "已建出来的任务", body: "", status: .todo)
        _ = try seedJournal(date: "2026-11-24", body: """
        - [ ] 行内一
        - [ ] [[已建出来的任务]]
        - [ ] [[还没建出来的任务]]
        """)

        let entry = try XCTUnwrap(try repo.journalEntries().first { $0.date == "2026-11-24" })
        XCTAssertEqual(entry.openTodoCount, 2, "1 条行内待办 + 1 条未完成任务行；悬空行不计入")
    }

    // MARK: - T19 「行内待办」总览不含任务行

    func testT19TodoOverviewExcludesTaskRows() throws {
        _ = try repo.createTask(title: "不该出现在总览的任务", body: "", status: .todo)
        _ = try seedJournal(date: "2026-11-24", body: """
        - [ ] 只在总览里的行内待办
        - [ ] [[不该出现在总览的任务]]
        """)

        XCTAssertEqual(try repo.todoOverview().map(\.text), ["只在总览里的行内待办"])
    }
}

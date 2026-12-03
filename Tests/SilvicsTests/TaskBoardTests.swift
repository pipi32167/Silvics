import GRDB
import XCTest
@testable import Silvics

/// issue #70 第 5a 步：待办模块、范围与分组列表。
///
/// 守住四件事：
/// 1. 「未完成」范围只到「测试中」，完成与已取消不出现。
/// 2. 组内顺序：有到期日的按到期升序在前，其余按 `updated` 降序；完成与已取消按 `task.done` 降序。
/// 3. 「行内待办」不出现任务分组（T19 的同一口径）。
/// 4. T31：完成组的副信息取 `task.done` 的日期。
@MainActor
final class TaskBoardTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("taskboard")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 夹具

    private func row(
        _ title: String,
        _ status: TaskStatus?,
        due: String? = nil,
        done: String? = nil,
        updatedAt: Int64 = 0
    ) -> TaskBoardRow {
        TaskBoardRow(
            id: title,
            title: title,
            status: status ?? .todo,
            due: due,
            done: done,
            updatedAt: updatedAt
        )
    }

    // MARK: - 范围（计划 §10.2）

    func testScopeTitles() {
        XCTAssertEqual(TaskScope.open.title, "未完成")
        XCTAssertEqual(TaskScope.all.title, "全部")
        XCTAssertEqual(TaskScope.inline.title, "行内待办")
    }

    func testOpenScopeSkipsFinishedGroups() {
        let rows = [
            row("整理", .backlog),
            row("待办", .todo),
            row("进行", .workInProgress),
            row("测试", .test),
            row("完成", .done, done: "2026-12-04T10:20:00.000Z"),
            row("取消", .cancel, done: "2026-12-05T10:20:00.000Z"),
        ]

        let open = TaskBoard.groups(rows, scope: .open)
        XCTAssertEqual(open.map(\.status), [.backlog, .todo, .workInProgress, .test])
        XCTAssertEqual(TaskBoard.openCount(rows), 4)

        let all = TaskBoard.groups(rows, scope: .all)
        XCTAssertEqual(all.map(\.title), ["待整理", "待办", "进行中", "测试中", "完成", "已取消"])
        XCTAssertEqual(all.map(\.rows.count), [1, 1, 1, 1, 1, 1])
    }

    func testEmptyGroupsAreNotListed() {
        let groups = TaskBoard.groups([row("只有一条", .test)], scope: .all)
        XCTAssertEqual(groups.map(\.status), [.test])
    }

    /// 「行内待办」范围只有日记里的 `- [ ] 文字`（`repo.todoOverview()`），没有任务分组。
    func testInlineScopeHasNoTaskGroups() {
        let rows = [row("任务", .todo)]
        XCTAssertTrue(TaskBoard.groups(rows, scope: .inline).isEmpty)
    }

    // MARK: - 组内顺序（计划 §10.2）

    func testDueRowsComeFirstAndSortByDueAscending() {
        let rows = [
            row("无到期但最近更新", .todo, updatedAt: 900),
            row("到期 12-06", .todo, due: "2026-12-06", updatedAt: 100),
            row("到期 12-04", .todo, due: "2026-12-04", updatedAt: 200),
        ]
        let ordered = TaskBoard.ordered(rows, status: .todo)
        XCTAssertEqual(ordered.map(\.title), ["到期 12-04", "到期 12-06", "无到期但最近更新"])
    }

    func testRowsWithoutDueSortByUpdatedDescending() {
        let rows = [
            row("旧", .test, updatedAt: 100),
            row("新", .test, updatedAt: 500),
            row("中", .test, updatedAt: 300),
        ]
        XCTAssertEqual(TaskBoard.ordered(rows, status: .test).map(\.title), ["新", "中", "旧"])
    }

    func testFinishedGroupsSortByDoneDescending() {
        let rows = [
            row("先完成", .done, done: "2026-12-04T02:20:11.002Z", updatedAt: 900),
            row("后完成", .done, done: "2026-12-06T02:20:11.002Z", updatedAt: 100),
            row("没有完成时间", .done, updatedAt: 500),
        ]
        XCTAssertEqual(
            TaskBoard.ordered(rows, status: .done).map(\.title),
            ["后完成", "先完成", "没有完成时间"]
        )
    }

    /// 不认识的状态值归「待办」（计划 §4 规则 1）：它与「待办」一样未完成，复选框点一下变完成。
    func testUnknownStatusFallsInTodoGroup() throws {
        _ = try repo.createTask(title: "未知状态", status: .todo)
        try db.writer.write { conn in
            try conn.execute(
                sql: "UPDATE note SET meta = ? WHERE title = ?",
                arguments: ["{\"status\":\"doing\"}", "未知状态"]
            )
        }
        let rows = try repo.taskBoard()
        XCTAssertEqual(rows.map(\.status), [.todo])
        XCTAssertEqual(TaskBoard.groups(rows, scope: .open).map(\.status), [.todo])
    }

    // MARK: - T31 完成于列（计划 §13.5）

    func testT31DoneGroupShowsDoneDate() {
        let done = row("对齐 PG 版本", .done, done: "2026-12-04T02:20:11.002Z")
        XCTAssertEqual(TaskBoard.detail(for: done), "完成于 12-04")

        let cancelled = row("旧脚本归档", .cancel, done: "2026-12-05T08:00:00.000Z")
        XCTAssertEqual(TaskBoard.detail(for: cancelled), "完成于 12-05")
    }

    func testOpenRowShowsDueDate() {
        XCTAssertEqual(TaskBoard.detail(for: row("确认版本", .todo, due: "2026-12-06")), "到期 12-06")
        XCTAssertEqual(TaskBoard.detail(for: row("什么都没写", .workInProgress)), "")
    }

    // MARK: - 读库

    func testTaskBoardReadsOneRowPerTaskWithStatusDueAndDone() throws {
        _ = try repo.createTask(title: "普通待办", status: .todo)
        let withDue = try repo.createTask(title: "有到期的", status: .test)
        var due = try XCTUnwrap(try repo.task(id: withDue.id))
        due.mergeMetaFields([TaskFields.due: "2026-12-06"])
        _ = try repo.save(due)
        // `createTask` 只写 `task.status`，`task.done` 只有状态写入链路会写。
        let finished = try repo.createTask(title: "已完成", status: .todo)
        _ = try repo.setTaskStatus(id: finished.id, status: .done)

        let rows = try repo.taskBoard()
        XCTAssertEqual(rows.count, 3, "任务是完整的一张表，一次读完")

        let dueRow = try XCTUnwrap(rows.first { $0.id == withDue.id })
        XCTAssertEqual(dueRow.status, .test)
        XCTAssertEqual(dueRow.due, "2026-12-06")
        XCTAssertNil(dueRow.done)

        let doneRow = try XCTUnwrap(rows.first { $0.id == finished.id })
        XCTAssertEqual(doneRow.status, .done)
        XCTAssertNil(doneRow.due)
        XCTAssertNotNil(doneRow.done, "完成的任务要带 task.done，完成于列才有日期")
        XCTAssertTrue(doneRow.updatedAt > 0)

        // 笔记不进待办列表。
        _ = try repo.create(title: "一篇普通笔记")
        XCTAssertEqual(try repo.taskBoard().count, 3)
    }

    // MARK: - AppState

    func testOpenTaskBoardEntersTasksModuleOpenScope() throws {
        _ = try repo.createTask(title: "还没做的", status: .todo)
        let app = AppState(repo: repo)

        app.openTaskBoard()
        XCTAssertEqual(app.nav.active, .tasks)
        XCTAssertEqual(app.nav.taskScope, .open)
        XCTAssertEqual(app.taskOpenCount, 1)
        XCTAssertEqual(app.taskBoardGroups.map(\.status), [.todo])
    }

    func testOpenTaskBoardSelectsTheFirstTask() throws {
        let task = try repo.createTask(title: "第一条待办", status: .todo)
        let app = AppState(repo: repo)
        app.openTaskBoard()

        XCTAssertEqual(app.selection, task.id, "打开待办模块要落到第一条")
        XCTAssertEqual(app.current?.id, task.id)
    }

    /// 完成与已取消默认折叠，折叠状态只在内存里；其余四组不收起。
    func testFinishedGroupsCollapseByDefault() {
        let app = AppState(repo: repo)
        XCTAssertTrue(app.isTaskGroupCollapsed(.done))
        XCTAssertTrue(app.isTaskGroupCollapsed(.cancel))
        XCTAssertFalse(app.isTaskGroupCollapsed(.todo))

        app.toggleTaskGroup(.done)
        XCTAssertFalse(app.isTaskGroupCollapsed(.done))

        app.toggleTaskGroup(.todo)
        XCTAssertFalse(app.isTaskGroupCollapsed(.todo), "只有完成与已取消能折叠")
    }

    /// ↩ 打开选中的待办：这一步先打开任务笔记本身（详情页下一步做）。
    func testOpenSelectedTaskLoadsTheNote() throws {
        let first = try repo.createTask(title: "先选的", status: .todo)
        let second = try repo.createTask(title: "后选的", status: .todo)
        let app = AppState(repo: repo)
        app.openTaskBoard()

        app.select(second.id)
        app.openSelectedTask()
        XCTAssertEqual(app.current?.id, second.id)
        XCTAssertEqual(app.selection, second.id)
        XCTAssertNotEqual(app.current?.id, first.id)
    }

    /// 状态写入之后列表当场换组：不必重新打开模块。
    func testSetTaskStatusRefreshesBoard() throws {
        let task = try repo.createTask(title: "要完成的", status: .todo)
        let app = AppState(repo: repo)
        app.openTaskBoard()
        XCTAssertEqual(app.taskOpenCount, 1)

        app.setTaskStatus(id: task.id, status: .done)
        XCTAssertEqual(app.taskOpenCount, 0)
        XCTAssertEqual(app.taskBoardGroups.map(\.status), [], "未完成范围里没有完成的任务")

        app.applyScope(.task(.all))
        let finished = try XCTUnwrap(app.taskBoardGroups.first { $0.status == .done })
        XCTAssertEqual(finished.rows.map(\.id), [task.id])
        XCTAssertNotNil(finished.rows.first?.done)
    }

    // MARK: - T30 任务列表首屏预算（计划 §12）

    /// 1000 篇笔记 + 500 篇待办：`repo.taskBoard()` 与首屏分组计算平均 100 ms 内（Debug 放宽到 300 ms，
    /// 与 `testSearchFirstScreenUnderBudgetWithThousandNotes` 同一口径）。
    ///
    /// 直接写库而不走 `repo.save`：这条用例量的是读与分组，不是写文件。
    func testT30TaskBoardUnderBudgetWithThousandNotesAndFiveHundredTasks() throws {
        let statuses: [TaskStatus] = [.backlog, .todo, .workInProgress, .test, .done, .cancel]
        try db.writer.write { conn in
            for i in 0..<1000 {
                var note = Note.draft(title: "第\(i)条关于记忆与写作的断言")
                note.body = "笔记正文第\(i)条。稀疏重复优于集中突击。"
                try note.insert(conn)
            }
            for i in 0..<500 {
                var task = Note.draft(title: "第\(i)条待办")
                task.type = NoteTypes.taskID
                task.setMetaFields([TaskFields.status: statuses[i % statuses.count].rawValue])
                try task.insert(conn)
            }
        }

        let rounds = 10
        let start = CFAbsoluteTimeGetCurrent()
        var firstScreenRows = 0
        for _ in 0..<rounds {
            let rows = try repo.taskBoard()
            firstScreenRows += TaskBoard.groups(rows, scope: .open).reduce(0) { $0 + $1.rows.count }
        }
        let averageMs = (CFAbsoluteTimeGetCurrent() - start) * 1000 / Double(rounds)
        print(String(format: "[TaskBoard] 1000 notes + 500 tasks, avg %.2f ms, first screen rows %d",
                     averageMs, firstScreenRows / rounds))

        // 500 条按六个状态轮流：待整理与待办各 84 条，其余四个状态各 83 条；首屏到「测试中」为止。
        XCTAssertEqual(firstScreenRows / rounds, 334)
        #if DEBUG
        XCTAssertLessThan(averageMs, 300, "Debug 构建预算 300 ms")
        #else
        XCTAssertLessThan(averageMs, 100, "Release 构建预算 100 ms")
        #endif
    }
}

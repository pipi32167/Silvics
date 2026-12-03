import GRDB
import XCTest
@testable import Silvics

/// issue #70 第 5b 步：待办详情页、状态控件与两处列表修正。
///
/// 守住五件事：
/// 1. 状态控件六项：中文名与图形一一对应（计划 §5），当前项带勾选标记。
/// 2. 详情入口改状态：进 `done` 写 `task.done`，切回 `todo` 删掉这个键。
/// 3. 到期写入后列表副信息是「到期 MM-DD」，清空后消失。
/// 4. 「完成于 12-04 10:20」只在完成与已取消时出现。
/// 5. 任务详情工具栏不显示成熟度；待办模块的「未完成」「全部」不再有重复范围头。
@MainActor
final class TaskDetailTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("taskdetail")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 状态控件（计划 §5、§10.4）

    func testStatusMenuHasSixItemsInWeightOrder() {
        let items = TaskStatusMenuItem.items(current: nil)

        XCTAssertEqual(items.map(\.title), ["待整理", "待办", "进行中", "测试中", "完成", "已取消"])
        XCTAssertEqual(items.map(\.symbol), [
            "circle.dashed",
            "square",
            "circle.lefthalf.filled",
            "circle.dotted",
            "checkmark.square.fill",
            "xmark.square",
        ])
        XCTAssertFalse(items.contains { $0.isCurrent }, "不认识的状态一项都不选中，六个已知值仍可选")
    }

    func testStatusMenuMarksTheCurrentItem() {
        let items = TaskStatusMenuItem.items(current: .workInProgress)

        XCTAssertEqual(items.filter { $0.isCurrent }.map(\.status), [.workInProgress])
        XCTAssertEqual(items.filter { $0.isCurrent }.map(\.menuTitle), ["进行中 ✓"])
        XCTAssertEqual(items.first { $0.status == .todo }?.menuTitle, "待办", "非当前项不带标记")
    }

    /// 详情里改状态走 `AppState.setTaskStatus`，与编辑器点复选框同一条路径（计划 §11）。
    func testDetailStatusWriteAddsAndRemovesDone() throws {
        let task = try repo.createTask(title: "详情里改状态", status: .todo)
        let app = AppState(repo: repo)
        app.openTaskBoard()
        app.select(task.id)

        app.setTaskStatus(id: task.id, status: .done)
        var saved = try XCTUnwrap(try repo.task(id: task.id))
        XCTAssertEqual(saved.taskStatus, .done)
        XCTAssertNotNil(saved.taskDone, "进 done 要写 task.done（当天，毫秒时间戳）")
        XCTAssertEqual(app.current?.taskDone, saved.taskDone, "详情换成写入后的版本")

        app.setTaskStatus(id: task.id, status: .todo)
        saved = try XCTUnwrap(try repo.task(id: task.id))
        XCTAssertEqual(saved.taskStatus, .todo)
        XCTAssertNil(saved.taskDone, "离开完成态要删掉 task.done，不留空值")
    }

    // MARK: - 到期（计划 §10.4、§10.3）

    func testDueDateRoundTripsThroughTheFieldFormat() throws {
        let utc = TimeZone(secondsFromGMT: 0)!
        let date = try XCTUnwrap(TaskDate.date(fromDue: "2026-12-06", timeZone: utc))
        XCTAssertEqual(TaskDate.due(from: date, timeZone: utc), "2026-12-06")

        XCTAssertNil(TaskDate.date(fromDue: nil), "没写到期就等于「设置到期日」那一态")
        XCTAssertNil(TaskDate.date(fromDue: ""))
        XCTAssertNil(TaskDate.date(fromDue: "写坏的日期"))
    }

    func testDueShowsInListDetailAndDisappearsWhenCleared() throws {
        let task = try repo.createTask(title: "有到期的待办", status: .workInProgress)
        let app = AppState(repo: repo)
        app.openTaskBoard()

        app.setTaskDue(id: task.id, due: "2026-12-06")
        XCTAssertEqual(try repo.task(id: task.id)?.taskDue, "2026-12-06")
        XCTAssertEqual(app.taskBoardRows.first?.due, "2026-12-06")
        XCTAssertEqual(TaskBoard.detail(for: try XCTUnwrap(app.taskBoardRows.first)), "到期 12-06")

        app.setTaskDue(id: task.id, due: nil)
        XCTAssertNil(try repo.task(id: task.id)?.taskDue, "清空是删键，不留空值")
        XCTAssertEqual(TaskBoard.detail(for: try XCTUnwrap(app.taskBoardRows.first)), "")
    }

    // MARK: - 完成于（计划 §10.4）

    func testFinishedLabelOnlyForFinishedStatuses() {
        let utc = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(
            TaskDate.finishedLabel(status: .done, done: "2026-12-04T02:20:11.002Z", timeZone: utc),
            "完成于 12-04 02:20"
        )
        XCTAssertEqual(
            TaskDate.finishedLabel(status: .cancel, done: "2026-12-05T08:00:00.000Z", timeZone: utc),
            "完成于 12-05 08:00"
        )
        XCTAssertNil(
            TaskDate.finishedLabel(status: .todo, done: "2026-12-04T02:20:11.002Z", timeZone: utc),
            "非完成态不显示"
        )
        XCTAssertNil(
            TaskDate.finishedLabel(status: .done, done: nil, timeZone: utc),
            "终态但没有 task.done 时不编一个时间出来"
        )
        XCTAssertNil(TaskDate.finishedLabel(status: nil, done: "2026-12-04T02:20:11.002Z", timeZone: utc))
    }

    // MARK: - 工具栏（计划 §10.4）

    func testTaskDetailToolbarShowsTaskStatusInsteadOfMaturity() {
        XCTAssertEqual(DetailStatusControl.forType(NoteTypes.taskID), .taskStatus)
        XCTAssertNotEqual(DetailStatusControl.forType(NoteTypes.taskID), .maturity, "任务没有成熟度")

        XCTAssertEqual(DetailStatusControl.forType(NoteTypes.clipID), .clipReading, "剪藏保持原样")
        XCTAssertEqual(DetailStatusControl.forType(NoteTypes.noteID), .maturity)
        XCTAssertEqual(DetailStatusControl.forType(NoteTypes.journalID), .maturity, "日记保持原样")
        XCTAssertEqual(DetailStatusControl.forType("未注册的类型"), .maturity)
    }

    // MARK: - 标题（计划 §10.4）

    /// 重名要拒：改名面板用 `duplicateTitleExists` 拦，绕过面板直接改也要被标题唯一索引拦下。
    func testRenamingTaskToAnExistingTitleIsRejected() throws {
        let first = try repo.createTask(title: "确认 PG 版本", status: .todo)
        let second = try repo.createTask(title: "排查导出超时", status: .todo)
        let app = AppState(repo: repo)
        app.openTaskBoard()
        app.select(second.id)

        XCTAssertTrue(app.duplicateTitleExists("确认 PG 版本"), "面板据此显示「已有同名笔记」并禁用确认")
        XCTAssertNil(TextNormalizer.validateTitle("排查导出超时 v2"), "唯一的问题是重名，不是标题写法")

        XCTAssertNotNil(app.rename(newTitle: "确认 PG 版本"), "绕过面板改也要失败")
        XCTAssertEqual(try repo.task(id: second.id)?.title, "排查导出超时")
        XCTAssertEqual(try repo.task(id: first.id)?.title, "确认 PG 版本")
    }

    // MARK: - 列表范围头（issue #70 第 5b 步）

    func testTaskScopesHideTheDuplicateRangeHeader() throws {
        _ = try repo.createTask(title: "一条待办", status: .todo)
        let app = AppState(repo: repo)

        app.openTaskBoard()
        XCTAssertFalse(app.showsListRangeHeader, "组标题自带条数，页签就在正上方，不再重复一行")

        app.applyScope(.task(.all))
        XCTAssertFalse(app.showsListRangeHeader, "「全部」同样只要分组标题")

        app.applyScope(.task(.inline))
        XCTAssertTrue(app.showsListRangeHeader, "行内待办没有分组标题，这一行要留")

        app.applyScope(.task(.open))
        app.searchQuery = "待办"
        XCTAssertTrue(app.showsListRangeHeader, "搜索时显示「搜索结果」，与页签不重复")

        app.searchQuery = ""
        app.selectModule(.notes)
        XCTAssertTrue(app.showsListRangeHeader, "笔记模块的头部保持原样")
    }

    /// `⌘⇧T` 回归：无论上次停在哪，都回到待办模块的「未完成」（计划 §10.6）。
    func testOpenTaskBoardAlwaysReturnsToOpenScope() throws {
        _ = try repo.createTask(title: "还没做的", status: .todo)
        let app = AppState(repo: repo)
        app.openTaskBoard()
        app.applyScope(.task(.inline))
        app.selectModule(.clips)

        app.openTaskBoard()
        XCTAssertEqual(app.nav.active, .tasks)
        XCTAssertEqual(app.nav.taskScope, .open)
    }

    // MARK: - 中栏空态（issue #70 第 6 步补漏）

    /// 没有选中项时中栏顶部那句话：待办模块说「待办」，其它模块保持「笔记」。
    func testContentPaneEmptyTitleFollowsModule() {
        let app = AppState(repo: repo)

        app.selectModule(.tasks)
        XCTAssertEqual(app.contentPaneEmptyTitle, "没有选中待办")

        for module in [AppModule.notes, .journal, .clips] {
            app.selectModule(module)
            XCTAssertEqual(app.contentPaneEmptyTitle, "没有选中笔记", "\(module) 模块不变")
        }
    }
}

import XCTest
@testable import Silvics

/// issue #70 第 6 步补漏：任务之间的关联。
///
/// 用例编号对应 `docs/计划-待办任务双链.md` 第 13.4 节 T22–T24：
/// - T22 任务正文里 `- [ ] [[另一篇任务]]` 与普通任务行一致，不显示进度。
/// - T23 互引（A 引 B，B 引 A）照常保存，无错误提示。
/// - T24 被引用待办的右栏「被引用」同时列出日记与待办两种来源。
@MainActor
final class TaskRelationTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("taskrelation")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - T22 待办正文里的任务行

    func testT22TaskRowInTaskBodyIsAPlainRowWithoutProgress() throws {
        let other = try repo.createTask(title: "另一篇任务", status: .workInProgress)
        let host = try repo.createTask(title: "写周报", body: "- [ ] [[另一篇任务]]\n", status: .todo)
        let app = AppState(repo: repo)
        app.openTaskBoard()

        let row = try XCTUnwrap(try repo.taskRows(in: host.body).first)
        XCTAssertEqual(row.taskId, other.id)
        XCTAssertEqual(row.target, "另一篇任务")
        XCTAssertEqual(row.status, .workInProgress, "状态取被引用那篇待办，与日记里的任务行同一口径")

        // 不显示进度：两篇各是列表里的一条，引用它的一篇不把对方吞成子项，也不多算一条。
        XCTAssertEqual(app.taskBoardRows.count, 2)
        XCTAssertEqual(app.taskOpenCount, 2)
        let hostRow = try XCTUnwrap(app.taskBoardRows.first { $0.id == host.id })
        XCTAssertEqual(TaskBoard.detail(for: hostRow), "", "待办行不带「2/3」这类进度副信息")
        XCTAssertEqual(TaskBoard.groups(app.taskBoardRows, scope: .open).map(\.rows.count), [1, 1],
                       "各是列表里的一条：「待办」组 1 条、「进行中」组 1 条，不挂成子项")
    }

    // MARK: - T23 互引照常保存

    func testT23MutualReferencesSaveAndResolveBothWays() throws {
        let a = try repo.createTask(title: "甲", status: .todo)
        let b = try repo.createTask(title: "乙", body: "- [ ] [[甲]]\n", status: .todo)

        // 甲 也引 乙：没有树，就不需要环检测，保存不该报错。
        var savedA = try XCTUnwrap(try repo.task(id: a.id))
        savedA.body = "- [ ] [[乙]]\n"
        XCTAssertNoThrow(try repo.save(savedA))

        let storedA = try XCTUnwrap(try repo.task(id: a.id))
        let storedB = try XCTUnwrap(try repo.task(id: b.id))
        XCTAssertEqual(try repo.taskRows(in: storedA.body).first?.taskId, b.id)
        XCTAssertEqual(try repo.taskRows(in: storedB.body).first?.taskId, a.id)
        XCTAssertEqual(try repo.backlinks(to: a.id).map(\.sourceTitle), ["乙"])
        XCTAssertEqual(try repo.backlinks(to: b.id).map(\.sourceTitle), ["甲"])
        XCTAssertEqual(try repo.danglingTargets(), [], "两边的链接都解析到了，不留悬空")

        // 界面上也没有错误提示：状态栏仍是上一条正常消息，不是「保存失败」。
        let app = AppState(repo: repo)
        app.select(a.id)
        app.bodyDidChange("- [ ] [[乙]]\n")
        app.flushPendingSave()
        XCTAssertFalse((app.statusMessage ?? "").contains("失败"), app.statusMessage ?? "")
    }

    // MARK: - T24 被引用同时列出日记与待办

    func testT24BacklinksListJournalAndTaskSources() throws {
        let target = try repo.createTask(title: "确认 PG 版本", status: .todo)
        let referrer = try repo.createTask(title: "写周报", body: "- [ ] [[确认 PG 版本]]\n", status: .todo)

        let journal = try repo.journalNote(on: "2026-12-04")
        var body = journal.body
        body += "- [ ] [[确认 PG 版本]]\n"
        var saved = journal
        saved.body = body
        _ = try repo.save(saved)

        let links = try repo.backlinks(to: target.id)
        XCTAssertEqual(links.map(\.sourceTitle).sorted(), [referrer.title, journal.title].sorted())
        let sourceTypes = try links.map { try XCTUnwrap(repo.note(id: $0.sourceId)).type }
        XCTAssertEqual(Set(sourceTypes), Set([NoteTypes.taskID, NoteTypes.journalID]))

        // 右栏读的是同一个 `backlinks(to:)`：选中待办就同时看到两种来源。
        let app = AppState(repo: repo)
        app.openTaskBoard()
        app.select(target.id)
        XCTAssertEqual(app.backlinks.map(\.sourceTitle).sorted(), [referrer.title, journal.title].sorted())
    }
}

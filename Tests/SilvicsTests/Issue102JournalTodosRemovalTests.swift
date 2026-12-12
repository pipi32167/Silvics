import GRDB
import XCTest
@testable import Silvics

/// issue #102 第 6 / 7 条：
///
/// - 第 6 条：日记的「待办总览」子栏已删。它看的就是日记正文里的 `- [ ]` 行，现在归待办模块的
///   「行内待办」范围。存着旧范围 `journal:todos` 的导航快照，启动时要落到那里，
///   不能崩、也不能停在空页面上。
/// - 第 7 条：「进行中」的状态图形从 `🔄` 换成 `🚧`，标签仍是「进行中」。
///
/// 一个用例一份独立 `UserDefaults` suite（`NavigationSettings.store` 换成它），
/// 真实偏好 `com.silvics.app` 一个字节都不写 —— 与 `Issue94NavigationStateTests` 同一套办法。
@MainActor
final class Issue102JournalTodosRemovalTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUpWithError() throws {
        suiteName = "silvics-issue102-journal-todos-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        NavigationSettings.store = defaults
        vault = TempVault("issue102-journal-todos")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        NavigationSettings.store = .standard
        defaults = nil
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 夹具

    @discardableResult
    private func seedJournal(_ body: String) throws -> Note {
        var journal = try repo.journalNote(on: JournalDate.today(), using: [])
        journal.body = body
        return try repo.save(journal)
    }

    /// 直接写原始字节：旧版本写的范围字符串只能这么造。
    private func writeRaw(_ json: String) {
        defaults.set(Data(json.utf8), forKey: NavigationSettings.key)
    }

    // MARK: - 1. 删掉的范围不再能从存盘字符串读回来

    func testJournalTodosScopeIsNoLongerDecodable() {
        XCTAssertNil(JournalScope(storageValue: "todos"), "删掉的范围不能再从存盘字符串读回来")
        XCTAssertNil(ModuleScope(storageValue: "journal:todos"), "带模块前缀的旧值也读不出来")

        XCTAssertEqual(JournalScope(storageValue: "today"), .today, "其余三个范围照旧")
        XCTAssertEqual(JournalScope(storageValue: "all"), .all)
        XCTAssertEqual(JournalScope(storageValue: "templates"), .templates)
        XCTAssertEqual(ModuleScope(storageValue: "journal:templates"), .journal(.templates))
    }

    // MARK: - 2. 旧快照「停在这一栏」→ 落到待办模块的行内待办

    func testLegacyTodosSnapshotLandsOnTaskInlineScope() throws {
        let journal = try seedJournal("""
        - [ ] 补一版发布说明
        - [x] 已经做完的
        """)
        // 旧版本停在这一栏时，active 是 journal，journal 范围写的是 `journal:todos`。
        writeRaw("""
        {"active":"journal","modules":{
          "notes":{"scope":"note:all"},
          "journal":{"scope":"journal:todos","selection":"\(journal.id)"},
          "clips":{"scope":"clip:unread"},
          "tasks":{"scope":"task:open"}
        }}
        """)

        let app = AppState(repo: repo, persistsNavigation: true)

        XCTAssertEqual(app.nav.active, .tasks, "旧那一栏现在归待办模块，不是日记模块")
        XCTAssertEqual(app.nav.taskScope, .inline, "落到「行内待办」，不能退回「未完成」的空列表")
        XCTAssertEqual(app.nav.journalScope, .today, "日记模块退回默认范围，不留在已删除的取值上")
        XCTAssertEqual(app.todoOverview.map(\.text), ["补一版发布说明"], "迁过去就能看到同一批行内待办")

        // 迁完顺手把新写法写回去：下次启动不必再迁一次。
        let stored = try XCTUnwrap(NavigationSettings.lastState)
        XCTAssertEqual(stored.active, "tasks")
        XCTAssertEqual(stored.modules[AppModule.journal.rawValue]?.scope, "journal:today")
        XCTAssertEqual(stored.modules[AppModule.tasks.rawValue]?.scope, "task:inline")
    }

    /// 只是记着这个范围、当时停在别的模块：不动当前模块，只把那条坏范围退回默认。
    func testLegacyTodosSnapshotDoesNotStealAnotherModule() throws {
        try seedJournal("- [ ] 另一篇日记里的行内待办\n")
        writeRaw("""
        {"active":"notes","modules":{
          "notes":{"scope":"note:orphans"},
          "journal":{"scope":"journal:todos"},
          "clips":{"scope":"clip:unread"},
          "tasks":{"scope":"task:all"}
        }}
        """)

        let app = AppState(repo: repo, persistsNavigation: true)

        XCTAssertEqual(app.nav.active, .notes, "用户没在看那一栏，切过去等于抢走当前页面")
        XCTAssertEqual(app.nav.noteScope, .orphans, "别的模块记住的范围照旧还原")
        XCTAssertEqual(app.nav.journalScope, .today)
        XCTAssertEqual(app.nav.taskScope, .all, "待办模块自己记住的范围不动")
    }

    // MARK: - 3. 待办模块的行内待办范围照旧可用

    func testTaskInlineScopeStillListsJournalTodos() throws {
        try seedJournal("""
        - [ ] 买咖啡豆
        - [ ] 写测试
        - [x] 早睡
        """)
        let app = AppState(repo: repo)

        app.openTaskBoard()
        XCTAssertEqual(app.nav.active, .tasks)
        XCTAssertEqual(app.nav.taskScope, .open, "`⌘⇧T` 仍进「未完成」")

        app.applyScope(.task(.inline))
        XCTAssertEqual(app.nav.active, .tasks)
        XCTAssertEqual(app.nav.taskScope, .inline)
        XCTAssertEqual(app.todoOverview.map(\.text), ["买咖啡豆", "写测试"], "行内待办还在，按最近的未完成状态算")
        XCTAssertEqual(app.taskBoardGroups, [], "行内待办不出现任务分组（T19）")
        XCTAssertEqual(app.nav.scope.title, "行内待办")
    }

    /// 切回日记：范围列表只剩今天 / 全部日记 / 模板这三个，日记列表照常出行。
    func testJournalModuleKeepsItsThreeScopes() throws {
        let journal = try seedJournal("- [ ] 买咖啡豆\n")
        let app = AppState(repo: repo)

        app.selectModule(.journal)
        app.applyScope(.journal(.all))
        XCTAssertEqual(app.nav.journalScope, .all)
        XCTAssertEqual(app.journalEntries.map(\.id), [journal.id], "日记列表照常出行")
        XCTAssertEqual(app.nav.scope.title, "全部日记")
    }

    // MARK: - 4. 「进行中」的图形

    func testWorkInProgressGlyphIsBarrier() {
        XCTAssertEqual(TaskStatus.workInProgress.emoji, "🚧", "issue #102 第 7 条：🔄 换成 🚧")
        XCTAssertEqual(TaskStatus.workInProgress.label, "进行中", "只换图形，标签不动")
        XCTAssertEqual(
            TaskStatus.allCases.map { "\($0.emoji) \($0.label)" },
            ["⏳ 待整理", "⬜ 待办", "🚧 进行中", "🧪 测试中", "✅ 完成", "❌ 已取消"],
            "同一份 emoji 表：列表、正文行首图形、详情菜单都从这里取"
        )
        XCTAssertEqual(Set(TaskStatus.allCases.map(\.emoji)).count, 6, "六个图形仍互不相同")
    }
}

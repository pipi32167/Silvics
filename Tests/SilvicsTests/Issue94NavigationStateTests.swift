import XCTest
@testable import Silvics

/// issue #94 第 3 条：退出 app 重开后回到之前那一页（模块 + 范围 + 选中）。
///
/// 两层用例：
/// - `NavigationSettings.Snapshot`：四模块的范围与选中写进去再读出来相等（含 `tag:名字`）；
///   存储缺失 / 残缺 / 认不出来的字符串退回默认，不崩。
/// - `AppState`：启动还原后的选中与正文一致；选中已删落第一条；标签范围失效退回「全部」；
///   切模块 / 换范围 / 换选中的收尾各写一次。
///
/// 一个用例一份独立 `UserDefaults` suite：`NavigationSettings.store` 换成它，
/// 真实偏好（`com.silvics.app`）一个字节都不写 —— 与 `Issue71NavigationTests` 同一套办法。
@MainActor
final class Issue94NavigationStateTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUpWithError() throws {
        suiteName = "silvics-issue94-nav-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        NavigationSettings.store = defaults
        vault = TempVault("issue94-navigation")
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

    // MARK: - 夹取

    private func makeNote(_ title: String, body: String = "") throws -> Note {
        var note = try repo.create(title: title)
        if !body.isEmpty {
            note.body = body
            note = try repo.save(note)
        }
        return note
    }

    /// 直接写原始字节：残缺、认不出来的字符串只能这么造。
    private func writeRaw(_ json: String) {
        defaults.set(Data(json.utf8), forKey: NavigationSettings.key)
    }

    private func storedSnapshot() throws -> NavigationSettings.Snapshot {
        try XCTUnwrap(NavigationSettings.lastState, "这一步应该已经落盘了")
    }

    /// 默认启动会选中的那一条（「全部」范围的第一篇）。
    private func firstMainListNote() throws -> NoteSummary {
        try XCTUnwrap(repo.summaries().first { NoteTypes.descriptor(for: $0.type).inMainList })
    }

    // MARK: - 1. 四模块各存一份，写进去再读出来相等

    func testSnapshotRoundTripsEveryModuleScopeAndSelection() throws {
        var nav = NavigationState()
        nav.active = .clips
        // 名字里带 `:` 也要原样回来：`tag:` 前缀只剥一次。
        nav.notes = ModuleMemory(scope: .tag("读书:笔记"), selection: "note-a")
        nav.journal = ModuleMemory(scope: .templates, selection: "journal-a")
        nav.clips = ModuleMemory(scope: .tag("读书笔记"), selection: "clip-a")
        nav.tasks = ModuleMemory(scope: .inline, selection: "task-a")
        nav.other = ModuleMemory(scope: .tag("杂项:标签"), selection: "other-a")

        NavigationSettings.lastState = NavigationSettings.Snapshot(nav)

        guard let stored = NavigationSettings.lastState else {
            return XCTFail("写进去的快照要能读出来")
        }
        var restored = NavigationState()
        stored.apply(to: &restored)
        XCTAssertEqual(restored, nav, "五个模块的范围与选中都要一模一样地回来")

        let json = String(data: try XCTUnwrap(defaults.data(forKey: NavigationSettings.key)),
                          encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("note:tag:读书:笔记"), "范围存成稳定字符串，不存枚举序号")
        XCTAssertTrue(json.contains("other:tag:杂项:标签"), "其他模块的范围也写稳定字符串")
        XCTAssertFalse(json.contains("query"), "搜索词不落盘：重启带一个陈旧过滤词像数据丢了")
    }

    // MARK: - 2. 存储缺失 / 残缺 / 不认识的字符串 → 退回默认

    func testMissingStoreMeansFirstLaunch() throws {
        XCTAssertNil(NavigationSettings.lastState, "没存过就是第一次启动")

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.nav, NavigationState(), "行为与现在的第一次启动一致")
        XCTAssertNil(app.selection)
    }

    func testUndecodableStoreFallsBackToDefaults() throws {
        for raw in ["不是 JSON", #"{"active":42}"#, "{}"] {
            writeRaw(raw)
            // 「{}」缺字段：整块丢弃，等于没存过。认不出来的整块一律当第一次启动。
            let app = AppState(repo: repo, persistsNavigation: true)
            XCTAssertEqual(app.nav, NavigationState(), "读不出来要退回默认，不崩：\(raw)")
        }
    }

    func testUnknownModuleAndScopeFallBackToDefaults() throws {
        writeRaw("""
        {"active":"未来模块","modules":{
          "notes":{"scope":"note:不存在的范围","selection":"note-x"},
          "journal":{"scope":"note:all"},
          "clips":{"scope":"clip:all"},
          "tasks":{"scope":"task:all"},
          "other":{"scope":"other:不存在的范围"}
        }}
        """)

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.nav.active, .notes, "认不出的模块退回默认模块")
        XCTAssertEqual(app.nav.noteScope, .all, "认不出的范围退回默认范围")
        XCTAssertNil(app.selection, "范围坏了，跟它一起记住的选中也不再可信")
        XCTAssertEqual(app.nav.journalScope, .today, "范围跟模块对不上（笔记范围塞进日记槽）也要退回默认")
        XCTAssertEqual(app.nav.clipScope, .all)
        XCTAssertEqual(app.nav.taskScope, .all)
        XCTAssertEqual(app.nav.otherScope, .all, "其他模块的坏范围退回默认")
    }

    func testPartialStoreKeepsDefaultsForMissingModules() throws {
        writeRaw("""
        {"active":"clips","modules":{"clips":{"scope":"clip:archived","selection":"clip-x"}}}
        """)

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.nav.active, .clips)
        XCTAssertEqual(app.nav.clipScope, .archived, "存了的那一个模块照旧还原")
        XCTAssertEqual(app.nav.noteScope, .all, "缺的模块回到默认")
        XCTAssertEqual(app.nav.journalScope, .today)
        XCTAssertEqual(app.nav.taskScope, .open)
        XCTAssertEqual(app.nav.otherScope, .all, "旧版本快照没有 other 键，回到默认")
    }

    // MARK: - 3. 选中的条目已经不在 → 落第一条

    func testRestoredSelectionThatIsGoneFallsBackToFirstNote() throws {
        _ = try makeNote("甲")
        _ = try makeNote("乙")
        writeRaw("""
        {"active":"notes","modules":{"notes":{"scope":"note:all","selection":"已经被删掉的-id"}}}
        """)

        let app = AppState(repo: repo, persistsNavigation: true)
        let first = try firstMainListNote()
        XCTAssertEqual(app.selection, first.id, "选中已不在库里：落第一条")
        XCTAssertEqual(app.current?.id, first.id, "正文跟着选中走，不留悬空 id")
    }

    func testRestoredTaskSelectionThatIsGoneFallsBackToFirstTask() throws {
        let one = try repo.createTask(title: "确认 PG 版本", status: .todo)
        let two = try repo.createTask(title: "重跑回归用例", status: .test)
        writeRaw("""
        {"active":"tasks","modules":{"tasks":{"scope":"task:open","selection":"已经被删掉的-id"}}}
        """)

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.nav.active, .tasks)
        XCTAssertNotEqual(app.selection, "已经被删掉的-id")
        XCTAssertTrue([one.id, two.id].contains(app.selection ?? ""), "要落到待办列表里真的存在的一条")
        XCTAssertEqual(app.current?.id, app.selection)
    }

    // MARK: - 4. 标签范围失效 → 回到「全部」

    func testStaleNoteTagScopeFallsBackToAll() throws {
        _ = try makeNote("甲", body: "读了 [[乙]]。\n\n#阅读")
        writeRaw("""
        {"active":"notes","modules":{"notes":{"scope":"note:tag:已经没人用了"}}}
        """)

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.nav.noteScope, .all, "标签没笔记用了：退回「全部」")
        XCTAssertNotNil(app.selection, "「全部」里有笔记就要落一条，不能停在空页面")
        XCTAssertEqual(try storedSnapshot().modules["notes"]?.scope, "note:all", "退回之后也要写回去")
    }

    func testStaleClipTagScopeFallsBackToAll() throws {
        _ = try repo.createClip(ClipDraft(title: "剪藏一篇", body: "正文", tags: ["读书笔记"]))
        writeRaw("""
        {"active":"clips","modules":{"clips":{"scope":"clip:tag:已经没人用的剪藏标签"}}}
        """)

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.nav.active, .clips)
        XCTAssertEqual(app.nav.clipScope, .all, "剪藏标签失效同样退回「全部」")
        XCTAssertNotNil(app.selection)
    }

    // MARK: - 5. 还原后正文 / 列表 / 四模块的选中与默认启动一致

    func testRestoredNotePageShowsBodyOfRestoredSelection() throws {
        _ = try makeNote("甲", body: "甲的正文")
        let target = try makeNote("乙", body: "乙的正文")
        _ = try makeNote("丙", body: "丙的正文")
        var nav = NavigationState()
        nav.notes = ModuleMemory(scope: .all, selection: target.id)
        NavigationSettings.lastState = NavigationSettings.Snapshot(nav)

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.selection, target.id)
        XCTAssertEqual(app.current?.id, target.id)
        XCTAssertEqual(app.current?.body, "乙的正文", "不能出现「选中是乙、正文是甲」")

        let firstLaunch = AppState(repo: repo)
        XCTAssertEqual(
            app.visibleSummaries().map(\.id),
            firstLaunch.visibleSummaries().map(\.id),
            "列表与默认启动一致（还原只换选中，不换筛选）"
        )
    }

    func testRestoredJournalModuleKeepsJournalSelection() throws {
        let day = JournalDate.today()
        let journal = try repo.journalNote(on: day)
        var nav = NavigationState()
        nav.active = .journal
        nav.journal = ModuleMemory(scope: .all, selection: journal.id)
        NavigationSettings.lastState = NavigationSettings.Snapshot(nav)

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.nav.active, .journal)
        XCTAssertEqual(app.selection, journal.id, "日记模块的选中也要还原")
        XCTAssertEqual(app.current?.id, journal.id)
    }

    func testRestoredTaskModuleKeepsTaskSelection() throws {
        _ = try repo.createTask(title: "确认 PG 版本", status: .todo)
        let target = try repo.createTask(title: "重跑回归用例", status: .test)
        var nav = NavigationState()
        nav.active = .tasks
        nav.tasks = ModuleMemory(scope: .open, selection: target.id)
        NavigationSettings.lastState = NavigationSettings.Snapshot(nav)

        let app = AppState(repo: repo, persistsNavigation: true)
        XCTAssertEqual(app.nav.active, .tasks)
        XCTAssertEqual(app.nav.taskScope, .open)
        XCTAssertEqual(app.selection, target.id)
        XCTAssertEqual(app.current?.id, target.id)
    }

    // MARK: - 6. 写：切模块 / 换范围 / 换选中

    func testPersistsOnSelectionScopeAndModuleChange() throws {
        let note = try makeNote("甲", body: "读了 [[乙]]。\n\n#阅读")
        let app = AppState(repo: repo, persistsNavigation: true)

        app.select(note.id)
        XCTAssertEqual(try storedSnapshot().modules["notes"]?.selection, note.id, "换选中就写一次")

        app.applyScope(.note(.orphans))
        XCTAssertEqual(try storedSnapshot().modules["notes"]?.scope, "note:orphans", "换范围就写一次")

        app.applyScope(.note(.tag("阅读")))
        XCTAssertEqual(try storedSnapshot().modules["notes"]?.scope, "note:tag:阅读",
                       "带参范围写成 tag:<名字>")

        app.searchQuery = "甲"
        let json = String(data: try XCTUnwrap(defaults.data(forKey: NavigationSettings.key)),
                          encoding: .utf8) ?? ""
        XCTAssertFalse(json.contains("query"), "按键改搜索词不落盘")

        app.selectModule(.tasks)
        XCTAssertEqual(try storedSnapshot().active, "tasks", "切模块就写一次")
        XCTAssertEqual(try storedSnapshot().modules["notes"]?.scope, "note:tag:阅读",
                       "切走不丢别的模块记住的范围")
    }

    /// 没打开落盘开关的 `AppState`（测试默认）不碰 `NavigationSettings.store`。
    func testTestInitializerDoesNotTouchRealPreferencesByDefault() throws {
        let note = try makeNote("甲")
        let app = AppState(repo: repo)
        app.select(note.id)
        XCTAssertNil(NavigationSettings.lastState, "默认不写本机偏好：测试进程不该碰真实 plist")
    }
}

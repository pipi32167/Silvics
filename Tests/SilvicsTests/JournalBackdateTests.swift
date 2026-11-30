import XCTest
@testable import Silvics

/// 日记补记（issue #59）的核心层。编号对应 `docs/计划-日记补记.md` 第 6 节 B01–B18。
///
/// 补记在核心层就是三步：`JournalBackfill` 决定哪一天 → `journalExists` / `journalDays`
/// 看这一天有没有 → `journalNote(on:using:)` 打开或新建。界面批次（`AppState`）在这三步
/// 之外只加日期校验与状态栏文案，所以 B01 的「返回 nil」由 `isFuture` 加调用方保证。
final class JournalBackdateTests: XCTestCase {

    // 模板记忆与提及开关都在真实 UserDefaults 里，必须换成独立 suite，
    // 否则本机设置会改变新建时的模板与索引行为（见 `JournalTests` 的同类说明）。
    override func setUp() {
        super.setUp()
        JournalMentionSettings.defaults = UserDefaults(suiteName: "silvics.tests.\(UUID().uuidString)") ?? .standard
        JournalTemplateMemory.defaults = UserDefaults(suiteName: "silvics.tests.templates.\(UUID().uuidString)") ?? .standard
    }

    override func tearDown() {
        JournalMentionSettings.defaults = .standard
        JournalTemplateMemory.defaults = .standard
        super.tearDown()
    }

    private let vault = TempVault("journal-backdate")

    /// 用例里的「今天」。全部断言用固定日期，不读当前时间。
    private let today = "2026-11-24"
    private let yesterday = "2026-11-23"

    // MARK: - 夹具

    private func makeRepo(_ vault: TempVault? = nil) throws -> GRDBNoteRepository {
        (vault ?? self.vault).repo(try AppDatabase.makeInMemory())
    }

    private func journalDir(_ vault: TempVault? = nil) -> URL {
        (vault ?? self.vault).url
            .appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.journalID), isDirectory: true)
    }

    private func journalFileURL(_ date: String, in vault: TempVault? = nil) -> URL {
        journalDir(vault).appendingPathComponent(VaultFormat.fileName(for: date))
    }

    private func journalFileNames(in vault: TempVault? = nil) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: journalDir(vault).path)) ?? []).sorted()
    }

    /// 往 vault 里放一份模板。`body` 是 `---` 之后的正文，新建日记时注入骨架。
    private func writeTemplate(
        _ name: String,
        order: Int,
        body: String = "",
        in vault: TempVault? = nil
    ) throws {
        let dir = (vault ?? self.vault).url
            .appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "---\ntemplate:\n  name: \(name)\n  order: \(order)\n---\n\(body)".write(
            to: dir.appendingPathComponent("\(name).md"),
            atomically: true,
            encoding: .utf8
        )
    }

    private func seedJournal(_ repo: GRDBNoteRepository, date: String, body: String) throws -> Note {
        var journal = try repo.journalNote(on: date, using: [])
        journal.body = body
        return try repo.save(journal)
    }

    /// 手工建的日记：id 不是 `j` + 日期。用户手写或旧版本导入都会这样。
    private func seedManualJournal(
        _ repo: GRDBNoteRepository,
        id: String,
        date: String,
        body: String
    ) throws -> Note {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var note = Note(
            id: id,
            title: date,
            titleKey: TextNormalizer.key(date),
            body: body,
            status: .seedling,
            createdAt: now,
            updatedAt: now,
            bodyHash: TextNormalizer.bodyHash(body),
            type: NoteTypes.journalID,
            meta: "{}",
            extra: "{}"
        )
        note.setMetaFields(["date": date])
        return try repo.save(note)
    }

    // MARK: - 缺哪天：默认落在最近的缺失日

    /// B04：昨天已有日记时，默认日期要退到更早的缺失日。
    func testNearestMissingDaySkipsExisting() throws {
        let known: Set<String> = [today, yesterday]
        XCTAssertEqual(JournalBackfill.nearestMissingDay(startingAt: yesterday, known: known), "2026-11-22")

        // start 本身缺就取它，不多退一天。
        XCTAssertEqual(JournalBackfill.nearestMissingDay(startingAt: yesterday, known: [today]), yesterday)

        // 空缺不必连续：中间那段没有日记就停在那里。
        XCTAssertEqual(
            JournalBackfill.nearestMissingDay(startingAt: "2026-11-25", known: ["2026-11-25", today, yesterday]),
            "2026-11-22"
        )

        // 跨月跨年按真实日期退，不做字符串截断。
        XCTAssertEqual(
            JournalBackfill.nearestMissingDay(startingAt: "2026-12-01", known: ["2026-12-01", "2026-11-30"]),
            "2026-11-29"
        )
        XCTAssertEqual(
            JournalBackfill.nearestMissingDay(startingAt: "2026-03-01", known: ["2026-03-01", "2026-02-28"]),
            "2026-02-27"
        )
    }

    /// B04 的边界：回看窗口被占满时返回 nil，调用方退回 start。
    func testNearestMissingDayStopsAtLimit() throws {
        var occupied = Set<String>()
        var day = today
        for _ in 0..<59 {
            occupied.insert(day)
            day = JournalDate.offset(day, by: -1)
        }
        // 11-24 往前 59 天（到 09-27）都有日记：默认回看 60 天，缺的是第 60 天 09-26。
        XCTAssertEqual(JournalBackfill.nearestMissingDay(startingAt: today, known: occupied), "2026-09-26")

        occupied.insert(day) // 第 60 天（09-26）也有日记
        XCTAssertNil(JournalBackfill.nearestMissingDay(startingAt: today, known: occupied), "60 天全占满就返回 nil")
        XCTAssertNil(JournalBackfill.nearestMissingDay(startingAt: today, known: occupied, limit: 3))
        XCTAssertEqual(
            JournalBackfill.nearestMissingDay(startingAt: today, known: occupied, limit: 61),
            "2026-09-25",
            "窗口放大一天就找得到"
        )
        XCTAssertNil(JournalBackfill.nearestMissingDay(startingAt: today, known: [today], limit: 0))
    }

    // MARK: - 时区：本机零点往返

    /// B09：本机零点必须按给定时区算；拿 UTC 零点顶替在负偏移时区会落到前一天。
    func testLocalStartOfDayRoundTripInTwoTimeZones() throws {
        let utcMinus8 = try XCTUnwrap(TimeZone(secondsFromGMT: -8 * 3600))
        let utcPlus9 = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        let days = ["2026-11-24", "2028-02-29", "2026-01-01", "2025-12-31", "2026-03-01"]
        let cases: [(zone: TimeZone, offsetFromUTCMidnight: Double)] = [
            (utcMinus8, 8 * 3600),
            (utcPlus9, -9 * 3600),
        ]

        for testCase in cases {
            for day in days {
                let start = try XCTUnwrap(
                    JournalDate.localStartOfDay(day, timeZone: testCase.zone),
                    "\(day) @ \(testCase.zone)"
                )
                XCTAssertEqual(
                    JournalDate.dayString(start, timeZone: testCase.zone), day,
                    "\(day) @ \(testCase.zone) 往返不一致"
                )
                let utcMidnight = try XCTUnwrap(JournalDate.date(from: day))
                XCTAssertEqual(
                    start.timeIntervalSince(utcMidnight), testCase.offsetFromUTCMidnight,
                    "\(day) @ \(testCase.zone)：本地零点不是 UTC 零点"
                )
            }
        }

        // UTC-8 的 23:30 仍是 11-24，不能因为折成 UTC 就变成 11-25。
        let lateNight = try XCTUnwrap(JournalDate.localStartOfDay("2026-11-24", timeZone: utcMinus8))
            .addingTimeInterval(23 * 3600 + 30 * 60)
        XCTAssertEqual(JournalDate.dayString(lateNight, timeZone: utcMinus8), "2026-11-24")
        XCTAssertEqual(JournalDate.dayString(lateNight, timeZone: utcPlus9), "2026-11-25", "同一时刻在 +9 已是第二天")

        // 非法日期不猜。
        XCTAssertNil(JournalDate.localStartOfDay("2026-02-30", timeZone: utcMinus8))
        XCTAssertNil(JournalDate.localStartOfDay("20261124", timeZone: utcMinus8))
    }

    // MARK: - 未来日期

    /// B01：未来日期由选择器与 `AppState` 挡住，核心层只提供判据。
    func testFutureDayRejected() throws {
        XCTAssertTrue(JournalBackfill.isFuture("2026-11-25", today: today))
        XCTAssertFalse(JournalBackfill.isFuture(today, today: today), "今天可以补，等同 ⌘⇧J")
        XCTAssertFalse(JournalBackfill.isFuture(yesterday, today: today))
        XCTAssertTrue(JournalBackfill.isFuture("2026-12-01", today: "2026-11-30"))
        XCTAssertTrue(JournalBackfill.isFuture("2027-01-01", today: "2026-12-31"), "10 位字符串的字典序即时间序")
        XCTAssertFalse(JournalBackfill.isFuture("2026-12-31", today: "2027-01-01"))

        // 回看只向过去走：默认日期不会落在未来。
        let nearest = try XCTUnwrap(JournalBackfill.nearestMissingDay(startingAt: yesterday, known: []))
        XCTAssertFalse(JournalBackfill.isFuture(nearest, today: today))
    }

    // MARK: - 落盘

    /// B10、B18：闰日可以建，id 由日期派生，只多一个 `journal/<日期>.md`。
    func testBackfillCreatesJournalFile() throws {
        let vault = TempVault("journal-backdate-file")
        let repo = try makeRepo(vault)

        XCTAssertFalse(repo.journalExists(on: "2028-02-29"))
        XCTAssertFalse(repo.journalDays().contains("2028-02-29"))

        let note = try repo.journalNote(on: "2028-02-29", using: [])
        XCTAssertEqual(note.id, "j20280229")
        XCTAssertEqual(note.metaFields["date"], "2028-02-29")

        XCTAssertTrue(repo.journalExists(on: "2028-02-29"))
        XCTAssertTrue(repo.journalDays().contains("2028-02-29"))
        XCTAssertFalse(repo.journalExists(on: "2028-02-28"), "闰日只占它自己那天")

        XCTAssertEqual(journalFileNames(in: vault), ["2028-02-29.md"], "只多一个文件")
        let url = journalFileURL("2028-02-29", in: vault)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path)
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "journal")
        XCTAssertFalse(vault.fileExists("j20280229"), "日记不进 notes/：\(vault.fileURL("j20280229").path)")
    }

    // MARK: - 已有日记

    /// B02、B03：已有日记时只打开，不改正文；手工建的（id 非派生）也算已有。
    func testBackfillExistingDayKeepsBody() throws {
        let vault = TempVault("journal-backdate-existing")
        try writeTemplate("工作", order: 1, in: vault)
        let repo = try makeRepo(vault)

        _ = try seedJournal(repo, date: yesterday, body: "昨天写的正文\n")
        XCTAssertTrue(repo.journalExists(on: yesterday))
        let reopened = try repo.journalNote(on: yesterday, using: ["工作"])
        XCTAssertEqual(reopened.id, "j20261123")
        XCTAssertEqual(reopened.body, "昨天写的正文\n", "已存在时不能按模板重写")

        // B03：id 不是 `j` + 日期的那篇，也是 11-22 的日记。
        _ = try seedManualJournal(repo, id: "manual-2026-11-22", date: "2026-11-22", body: "手工写的正文\n")
        XCTAssertNil(try repo.note(id: "j20261122"), "手工那篇不是派生 id")
        XCTAssertTrue(repo.journalExists(on: "2026-11-22"), "类型段日期相同也算已有")
        XCTAssertTrue(repo.journalDays().contains("2026-11-22"))

        let manual = try repo.journalNote(on: "2026-11-22", using: ["工作"])
        XCTAssertEqual(manual.id, "manual-2026-11-22", "打开手工那篇，不建第二篇")
        XCTAssertEqual(manual.body, "手工写的正文\n")
        XCTAssertNil(try repo.note(id: "j20261122"))
        XCTAssertEqual(
            try repo.journalEntries().filter { $0.date == "2026-11-22" }.count, 1,
            "同一天只能有一篇"
        )
    }

    // MARK: - 承接上一篇未完成项

    /// B05：从「上一个有日记的日子」带入未完成项，`carryFrom` 写进类型段。
    func testBackfillCarriesPreviousOpenTodos() throws {
        let vault = TempVault("journal-backdate-carry")
        try writeTemplate("工作", order: 1, in: vault)
        let repo = try makeRepo(vault)

        _ = try seedJournal(repo, date: "2026-11-21", body: """
        ## 工作
        - [ ] 没写完的 A
        - [x] 已经做完的 C
        - [ ] 没写完的 B
        """)

        XCTAssertEqual(try repo.previousJournal(before: today)?.metaFields["date"], "2026-11-21")

        let note = try repo.journalNote(on: today, using: ["工作"])
        XCTAssertEqual(note.metaFields["carryFrom"], "2026-11-21")
        XCTAssertEqual(JournalTodos.openCount(in: note.body), 2, note.body)
        XCTAssertTrue(note.body.contains("- [ ] 没写完的 A"), note.body)
        XCTAssertTrue(note.body.contains("- [ ] 没写完的 B"), note.body)
        XCTAssertFalse(note.body.contains("已经做完的 C"))
        XCTAssertTrue(note.body.hasPrefix("## 工作\n"), "模板骨架还在：\(note.body)")
    }

    /// B06、B08：最早一天只有模板骨架；vault 里没有模板时建空正文，不报错。
    func testBackfillWithoutPreviousUsesTemplateOnly() throws {
        let vault = TempVault("journal-backdate-first")
        try writeTemplate("工作", order: 1, in: vault)
        let repo = try makeRepo(vault)

        XCTAssertNil(try repo.previousJournal(before: today))
        let first = try repo.journalNote(on: today, using: ["工作"])
        XCTAssertEqual(first.body, "## 工作\n")
        XCTAssertNil(first.metaFields["carryFrom"], "上一篇不存在就不写 carryFrom")

        let bareVault = TempVault("journal-backdate-no-template")
        let bareRepo = try makeRepo(bareVault)
        let names = JournalTemplates.newJournalNames(in: bareVault.url)
        XCTAssertTrue(names.isEmpty, "vault 里没有模板：\(names)")

        let empty = try bareRepo.journalNote(on: today, using: names)
        XCTAssertEqual(empty.body, "")
        XCTAssertNil(empty.metaFields["carryFrom"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalFileURL(today, in: bareVault).path))
    }

    // MARK: - 下一篇不动

    /// B07：面板提示的「下一篇」取最近的，补记它前面那天不改它的正文。
    func testBackfillLeavesNextDayUntouched() throws {
        let vault = TempVault("journal-backdate-next")
        let repo = try makeRepo(vault)

        let seeded = try seedJournal(repo, date: "2026-11-25", body: "明天的正文\n")
        let before = try XCTUnwrap(repo.note(id: seeded.id))

        XCTAssertEqual(try repo.nextJournal(after: yesterday)?.id, "j20261125")
        XCTAssertEqual(try repo.nextJournal(after: today)?.id, "j20261125")
        XCTAssertNil(try repo.nextJournal(after: "2026-11-25"), "最后一篇之后没有下一篇")

        let backfilled = try repo.journalNote(on: today, using: [])
        XCTAssertEqual(backfilled.id, "j20261124")
        XCTAssertEqual(try repo.nextJournal(after: yesterday)?.id, backfilled.id, "补上之后下一篇变成刚建的这篇")

        let after = try XCTUnwrap(repo.note(id: seeded.id))
        XCTAssertEqual(after.body, "明天的正文\n")
        XCTAssertEqual(after.updatedAt, before.updatedAt, "下一篇的 updated 也不能被动过")
    }

    // MARK: - 幂等与跨设备

    /// B13、B12：同一天按两次只建一篇；id 由日期派生，两台设备算出同一个 id。
    func testBackfillIsIdempotent() throws {
        let vault = TempVault("journal-backdate-idem")
        let repo = try makeRepo(vault)

        let first = try repo.journalNote(on: today, using: [])
        let second = try repo.journalNote(on: today, using: [])
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(second.body, first.body)
        XCTAssertEqual(journalFileNames(in: vault), ["2026-11-24.md"], "连按两次不能多出文件")
        XCTAssertEqual(repo.journalDays().filter { $0 == today }.count, 1)

        let otherVault = TempVault("journal-backdate-device-b")
        let otherRepo = try makeRepo(otherVault)
        let other = try otherRepo.journalNote(on: today, using: [])
        XCTAssertEqual(other.id, first.id, "id 只由日期决定，同步后仍是同一篇")
        XCTAssertEqual(otherVault.fileURL(first.id).lastPathComponent, "j20261124.md")
        XCTAssertEqual(try otherRepo.journalDays(), Set([today]))
    }

    // MARK: - 索引当场更新

    /// B17：补记后侧栏、待办总览、搜索当场包含这一篇，不用重启。
    func testBackfillAppearsInEntriesAndTodoOverview() throws {
        let vault = TempVault("journal-backdate-index")
        let repo = try makeRepo(vault)

        XCTAssertTrue(try repo.journalEntries().isEmpty)
        XCTAssertTrue(try repo.todoOverview().isEmpty)

        let note = try repo.journalNote(on: "2026-11-21", using: [])
        var edited = note
        edited.body = "## 工作\n- [ ] 补记那天没做完的事\n- [x] 补记那天做完的事\n"
        _ = try repo.save(edited)

        let entries = try repo.journalEntries()
        XCTAssertEqual(entries.map(\.date), ["2026-11-21"])
        XCTAssertEqual(entries.first?.id, "j20261121")
        XCTAssertEqual(entries.first?.weekday, "周六")
        XCTAssertEqual(entries.first?.openTodoCount, 1)

        let overview = try repo.todoOverview()
        XCTAssertEqual(overview.map(\.text), ["补记那天没做完的事"])
        XCTAssertEqual(overview.first?.lastDate, "2026-11-21")

        let hits = try repo.search("补记那天没做完的事", includeJournal: true)
        XCTAssertTrue(hits.contains { $0.id == note.id }, "搜索应当当场命中：\(hits.map(\.title))")
    }

    // MARK: - 跨年

    /// B11：补 2025-12-31，已有 2026-01-01。两篇各自独立，日期排序正确。
    func testBackfillAcrossYearBoundary() throws {
        let vault = TempVault("journal-backdate-year")
        let repo = try makeRepo(vault)

        let newYear = try seedJournal(repo, date: "2026-01-01", body: "- [ ] 元旦没做完的事\n")

        let eve = try repo.journalNote(on: "2025-12-31", using: [])
        XCTAssertEqual(eve.id, "j20251231")
        XCTAssertNil(eve.metaFields["carryFrom"], "更早一天没有日记，不带入任何东西")
        XCTAssertNil(try repo.previousJournal(before: "2025-12-31"))
        XCTAssertEqual(try repo.nextJournal(after: "2025-12-31")?.id, newYear.id)

        XCTAssertEqual(try repo.journalEntries().map(\.date), ["2026-01-01", "2025-12-31"], "按日期倒序，跨年不断")
        XCTAssertEqual(repo.journalDays(), Set(["2025-12-31", "2026-01-01"]))
        XCTAssertEqual(try repo.note(id: newYear.id)?.body, "- [ ] 元旦没做完的事\n", "补前一天不改后一天的正文")
        XCTAssertEqual(try repo.nextJournal(after: eve.metaFields["date"] ?? "")?.id, newYear.id)
    }

    // MARK: - 面板与提交（AppState）

    // 下面这组走 `AppState` 的真实提交路径：日期校验、状态栏文案、面板关闭时机。
    // 日期全部相对 `JournalDate.today()` 算，不写死常量 —— 写死会在日期过去后变成「未来日」。

    /// 缺失日：建出笔记与 vault 文件，状态栏报「已建」，面板关掉。
    @MainActor
    func testBackfillCreatesAndReportsStatus() throws {
        let vault = TempVault("journal-backdate-app-create")
        try writeTemplate("工作", order: 1, in: vault)
        let repo = try makeRepo(vault)
        let app = AppState(repo: repo)
        app.isShowingBackdateSheet = true

        let day = JournalDate.offset(JournalDate.today(), by: -3)
        XCTAssertFalse(repo.journalExists(on: day))

        let note = app.backfillJournal(on: day)

        XCTAssertEqual(note?.id, NoteTypes.journalID(for: day))
        XCTAssertTrue(repo.journalExists(on: day))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: journalFileURL(day, in: vault).path),
            journalFileURL(day, in: vault).path
        )
        let status = try XCTUnwrap(app.statusMessage)
        XCTAssertTrue(status.contains("已建"), status)
        XCTAssertTrue(status.contains(day), status)
        XCTAssertFalse(app.isShowingBackdateSheet, "建完要关面板")
        XCTAssertNil(app.backdateError)
    }

    /// 已有日记：打开同一篇，正文逐字不变，状态栏报「打开」。
    @MainActor
    func testBackfillExistingDayReportsOpen() throws {
        let vault = TempVault("journal-backdate-app-open")
        try writeTemplate("工作", order: 1, in: vault)
        let repo = try makeRepo(vault)
        let day = JournalDate.offset(JournalDate.today(), by: -3)
        let seeded = try seedJournal(repo, date: day, body: "那天已经写好的正文\n- [ ] 还没做完\n")
        let app = AppState(repo: repo)

        let note = app.backfillJournal(on: day)

        XCTAssertEqual(note?.id, seeded.id, "已有日记只能打开，不能新建第二篇")
        XCTAssertEqual(try repo.journalEntries().filter { $0.date == day }.count, 1)
        let fileText = try String(contentsOf: journalFileURL(day, in: vault), encoding: .utf8)
        XCTAssertTrue(fileText.contains("那天已经写好的正文\n- [ ] 还没做完\n"), "正文逐字不变：\(fileText)")
        let status = try XCTUnwrap(app.statusMessage)
        XCTAssertTrue(status.contains("打开"), status)
        XCTAssertTrue(status.contains(day), status)
    }

    /// B01：未来日期在 `backfillJournal` 里被拦下，状态栏与面板都给原因，不落文件。
    @MainActor
    func testBackfillRejectsFutureDay() throws {
        let vault = TempVault("journal-backdate-app-future")
        try writeTemplate("工作", order: 1, in: vault)
        let repo = try makeRepo(vault)
        let app = AppState(repo: repo)

        let future = JournalDate.offset(JournalDate.today(), by: 1)
        XCTAssertNil(app.backfillJournal(on: future))

        let error = try XCTUnwrap(app.backdateError)
        XCTAssertTrue(error.contains("不能补记"), error)
        XCTAssertEqual(app.statusMessage, error, "面板与状态栏同一句话")
        XCTAssertFalse(repo.journalExists(on: future))
        XCTAssertTrue(journalFileNames(in: vault).isEmpty, "不能落文件：\(journalFileNames(in: vault))")
    }

    /// 非法日期（2 月 30 日）不猜，直接报错返回 nil。
    @MainActor
    func testBackfillRejectsMalformedDay() throws {
        let vault = TempVault("journal-backdate-app-malformed")
        let repo = try makeRepo(vault)
        let app = AppState(repo: repo)

        XCTAssertNil(app.backfillJournal(on: "2026-02-30"))
        XCTAssertNotNil(app.backdateError)
        XCTAssertTrue(journalFileNames(in: vault).isEmpty, "不能落文件：\(journalFileNames(in: vault))")
        XCTAssertTrue(try repo.journalDays().isEmpty)
    }

    /// R1 反例：预演条数必须是**真并入数**，不是上一篇未完成项的条数。
    /// 骨架里已有同名待办的那条会被判重跳过，所以这里只带 1 条进来。
    @MainActor
    func testPreviewCarryCountEqualsActuallyMergedCount() throws {
        let vault = TempVault("journal-backdate-app-carry")
        try writeTemplate("工作", order: 1, body: "- [ ] 骨架里已经有的那条\n", in: vault)
        let repo = try makeRepo(vault)
        let day = JournalDate.offset(JournalDate.today(), by: -2)
        let earlier = JournalDate.offset(day, by: -1)
        _ = try seedJournal(repo, date: earlier, body: """
        ## 工作
        - [ ] 骨架里已经有的那条
        - [ ] 只在上篇有的那条
        """)
        let app = AppState(repo: repo)

        let preview = app.backdatePreview(day: day)
        XCTAssertEqual(preview.sourceOpenCount, 2, "来源有两处未完成项")
        XCTAssertEqual(preview.carryCount, 1, "骨架里已有的那条会被判重跳过，真并入数是 1")
        XCTAssertEqual(preview.carryFrom, earlier)

        // 真建一遍，确认预演数字与实际落盘一致。
        let note = try XCTUnwrap(app.backfillJournal(on: day))
        XCTAssertEqual(JournalTodos.openCount(in: note.body), 2, "骨架 1 条 + 带入 1 条：\(note.body)")
        XCTAssertEqual(
            note.body.components(separatedBy: "骨架里已经有的那条").count - 1, 1,
            "判重跳过的那条不能重复出现：\(note.body)"
        )
        XCTAssertTrue(note.body.contains("只在上篇有的那条"), note.body)
        XCTAssertEqual(note.metaFields["carryFrom"], earlier)
    }

    /// B04：昨天已有日记时，默认日期退到前天。
    @MainActor
    func testDefaultBackdateDayPicksNearestMissing() throws {
        let vault = TempVault("journal-backdate-app-default")
        let repo = try makeRepo(vault)
        let yesterday = JournalDate.offset(JournalDate.today(), by: -1)
        _ = try seedJournal(repo, date: yesterday, body: "昨天的正文\n")
        let app = AppState(repo: repo)

        XCTAssertEqual(app.defaultBackdateDay(), JournalDate.offset(yesterday, by: -1))
        XCTAssertFalse(repo.journalExists(on: app.defaultBackdateDay()), "默认日必须是缺失日")
    }
}

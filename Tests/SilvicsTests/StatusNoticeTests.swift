import XCTest
@testable import Silvics

/// issue #97 第 3 项：底部提示按通知方式呈现 —— 分级、按级取图标、按级自动消失。
///
/// 提示原来是「橙色警告三角 + 只有点 × 才消失」，成功反馈长得像警告。
/// 现在每一处 `notify(_:level:)` 自己说清级别，界面上按级别取图标与颜色，
/// 并按级别排一次自动消失（成功 3.5 s、信息 4 s、警告 6 s、错误 8 s）。
///
/// 自动消失的两条死规定在这里钉住：
/// - 旧消息的定时器不能清掉新消息；
/// - `clearStatus()` 作废的定时器不能再清后来的新消息。
@MainActor
final class StatusNoticeTests: XCTestCase {

    private var vault: TempVault!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("status-notice")
        repo = vault.repo(try AppDatabase.makeInMemory())
    }

    override func tearDown() {
        repo = nil
        vault = nil
    }

    /// 短超时：`info` 0.2 s、其余 5 s。用例靠级别区分「谁该先消失」。
    ///
    /// 测试进程默认不排定时器（见 `AppState.statusNoticeLifetime`），要验消失的用例
    /// 必须自己换掉它。
    private func useShortLifetime(_ app: AppState) {
        app.statusNoticeLifetime = { $0 == .info ? 0.2 : 5 }
    }

    // MARK: - 分级

    /// 新建笔记 / 新建待办是完成反馈：文案不变，级别是 `.success`。
    func testCreatedNoteAndTaskAreSuccess() throws {
        let app = AppState(repo: repo)

        app.requestNewNote(title: "买咖啡豆", isTask: true, opensAfterCreate: false)
        XCTAssertNotNil(app.createNote(title: "买咖啡豆", isTask: true))
        XCTAssertEqual(app.statusMessage, "已新建待办《买咖啡豆》。")
        XCTAssertEqual(app.statusLevel, .success)

        app.requestNewNote(title: "稀疏重复优于集中突击", opensAfterCreate: false)
        XCTAssertNotNil(app.createNote(title: "稀疏重复优于集中突击"))
        XCTAssertEqual(app.statusMessage, "已新建笔记《稀疏重复优于集中突击》。")
        XCTAssertEqual(app.statusLevel, .success)
    }

    /// 失败是 `.error`；前置条件不满足（重名、找不到）是 `.warning`；打开已有日记是 `.info`。
    func testFailuresAreErrorAndPreconditionsAreWarning() throws {
        let app = AppState(repo: repo)

        // 失败：改一条不存在的待办。
        app.setTaskStatus(id: "nope", status: .done)
        XCTAssertTrue(app.statusMessage?.contains("改任务状态失败") == true, app.statusMessage ?? "nil")
        XCTAssertEqual(app.statusLevel, .error)

        // 前置条件：重名不建，不是失败也不是成功。
        app.requestNewNote(title: "买咖啡豆", isTask: true, opensAfterCreate: false)
        XCTAssertNotNil(app.createNote(title: "买咖啡豆", isTask: true))
        XCTAssertNil(app.createNote(title: "买咖啡豆", isTask: true))
        XCTAssertEqual(app.statusMessage, "已有同名待办《买咖啡豆》，没有保存")
        XCTAssertEqual(app.statusLevel, .warning)

        // 中性信息：补记已有日记只是「打开」，不是动作完成。
        let day = JournalDate.offset(JournalDate.today(), by: -3)
        var journal = try repo.journalNote(on: day, using: [])
        journal.body = "那天已经写好的正文\n"
        journal = try repo.save(journal)
        XCTAssertEqual(app.backfillJournal(on: day)?.id, journal.id)
        XCTAssertEqual(app.statusMessage, "打开 \(day) 的日记。")
        XCTAssertEqual(app.statusLevel, .info)
    }

    // MARK: - 自动消失

    /// 超时到了自动消失，不用点 ×。
    func testNoticeDisappearsAfterLifetime() async throws {
        let app = AppState(repo: repo)
        app.statusNoticeLifetime = { _ in 0.2 }

        app.notify("已保存。", level: .success)
        XCTAssertEqual(app.statusMessage, "已保存。")

        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertNil(app.statusMessage, "短超时到了要自动消失")
    }

    /// 连续两次提示：前一条的定时器不会把后一条清掉。
    func testOlderTimerDoesNotClearNewerNotice() async throws {
        let app = AppState(repo: repo)
        useShortLifetime(app)

        app.notify("打开 2026-11-21 的日记。", level: .info)   // 0.2 s 后自己消失
        app.notify("已保存。", level: .success)              // 5 s 后才消失

        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(app.statusMessage, "已保存。", "旧消息的定时器不能清掉新消息")
        XCTAssertEqual(app.statusLevel, .success)
        app.clearStatus()
    }

    /// `clearStatus()` 作废的定时器不能再清后来的新消息。
    func testClearStatusCancelsPendingTimer() async throws {
        let app = AppState(repo: repo)
        useShortLifetime(app)

        app.notify("打开 2026-11-21 的日记。", level: .info)
        app.clearStatus()
        app.notify("已保存。", level: .success)

        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(app.statusMessage, "已保存。", "被 clearStatus 作废的定时器不能再清后来的消息")
        app.clearStatus()
    }

    /// 测试进程里不排定时器：几百条用例会互相踩，不能让后台任务把断言值清成 nil。
    func testTestProcessDoesNotAutoDismiss() async throws {
        XCTAssertTrue(TestEnvironment.isRunningTests())

        let app = AppState(repo: repo)
        XCTAssertNil(app.statusNoticeLifetime(.success), "测试进程不排定时器")
        XCTAssertNil(app.statusNoticeLifetime(.error))

        app.notify("保存失败：磁盘已满。", level: .error)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(app.statusMessage, "保存失败：磁盘已满。")
        XCTAssertEqual(app.statusLevel, .error)
    }
}

import XCTest
@testable import Silvics

/// issue #70 验收取证开关（DEBUG 专用）里的纯函数：窗口尺寸解析、压力数据生成、
/// 启动期 vault 覆盖。
///
/// 都是参数进、值出，不读进程环境——环境变量只在启动时读一次，测试碰不到它。
final class DebugCaptureFlagsTests: XCTestCase {

    func testWindowSizeParsesWidthByHeight() {
        XCTAssertEqual(DebugCapture.windowSize(from: "900x600"), NSSize(width: 900, height: 600))
        XCTAssertEqual(DebugCapture.windowSize(from: "1360X1560"), NSSize(width: 1360, height: 1560),
                       "大写 X 也认")
        XCTAssertEqual(DebugCapture.windowSize(from: " 900x600 "), NSSize(width: 900, height: 600),
                       "首尾空格不算")
    }

    func testWindowSizeRejectsNonSizes() {
        XCTAssertNil(DebugCapture.windowSize(from: nil))
        XCTAssertNil(DebugCapture.windowSize(from: ""))
        XCTAssertNil(DebugCapture.windowSize(from: "900"), "只有一个数不是尺寸")
        XCTAssertNil(DebugCapture.windowSize(from: "900x600x1200"), "三段不猜取前两个")
        XCTAssertNil(DebugCapture.windowSize(from: "900pt600"))
        XCTAssertNil(DebugCapture.windowSize(from: "0x600"), "0 宽没有意义")
    }

    func testStressRowsCycleSixStatuses() {
        let rows = DebugCapture.taskStressRows(count: 500, longTitle: false)

        XCTAssertEqual(rows.count, 500)
        XCTAssertEqual(rows.first?.title, "压力用例 001")
        XCTAssertEqual(rows.last?.title, "压力用例 500")
        XCTAssertEqual(Set(rows.map(\.title)).count, 500, "标题不重名，否则 titleKey 唯一索引会拦下后到的那条")
        XCTAssertEqual(rows.prefix(6).map(\.status), TaskBoard.statusOrder, "六个状态按权重轮流")
        XCTAssertEqual(Set(rows.map(\.status)), Set(TaskStatus.allCases), "六种状态一个不少")
    }

    /// 到期日约 1/6，且摊在六种状态上：直接按 `index % 6` 判会全挤在同一个状态。
    func testStressRowsSpreadDueDatesAcrossStatuses() {
        let rows = DebugCapture.taskStressRows(count: 500, longTitle: false)
        let dueRows = rows.filter { $0.due != nil }

        XCTAssertEqual(dueRows.count, 84, "500 条里 84 条带到期日，约 1/6")
        for status in TaskBoard.statusOrder {
            XCTAssertEqual(dueRows.filter { $0.status == status }.count, 14, "\(status.label) 也要有到期日")
        }
        XCTAssertEqual(rows.first?.due, "2026-12-01", "第一条到期最早，排在「待整理」组第一行")
        XCTAssertTrue(dueRows.allSatisfy { $0.due?.hasPrefix("2026-12-") == true })
    }

    /// 超长标题用例量的是列表两行截断与详情标题：正好 60 个汉字，不带拉丁字母与标点。
    func testLongTaskTitleIsSixtyHanzi() {
        let title = DebugCapture.longTaskTitle
        XCTAssertEqual(title.count, 60)
        XCTAssertTrue(
            title.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) },
            "60 个字全是汉字：字符数与视觉宽度都对得上"
        )
    }

    /// `SILVICS_TASK_LONG=1` 只换第一条，其余照旧是 `压力用例 NNN`。
    func testLongTitleOnlyReplacesFirstStressRow() {
        let rows = DebugCapture.taskStressRows(count: 5, longTitle: true)
        XCTAssertEqual(rows.first?.title, DebugCapture.longTaskTitle)
        XCTAssertEqual(rows.dropFirst().map(\.title),
                       ["压力用例 002", "压力用例 003", "压力用例 004", "压力用例 005"])
    }

    // MARK: - 启动期 vault 覆盖

    func testLaunchOverrideTakesVaultAndRemote() {
        var settings = SyncSettings()
        settings.vaultPath = "~/Documents/Silvics Vault"

        let touched = DebugCapture.applyLaunchVaultOverride(
            &settings,
            environment: [
                "SILVICS_VAULT": "/tmp/silvics-sandbox/vault",
                "SILVICS_REMOTE": "/tmp/silvics-sandbox/remote.git",
            ]
        )

        XCTAssertTrue(touched)
        XCTAssertEqual(settings.vaultPath, "/tmp/silvics-sandbox/vault")
        XCTAssertEqual(settings.remoteURL, "/tmp/silvics-sandbox/remote.git")
    }

    /// 没设变量时一个字段都不动：生产启动必须原样用设置里的目录。
    func testLaunchOverrideLeavesSettingsAloneWithoutEnvironment() {
        var settings = SyncSettings()
        settings.vaultPath = "~/Documents/Silvics Vault"
        settings.remoteURL = "git@github.com:pipi32167/silvics-vault.git"

        XCTAssertFalse(DebugCapture.applyLaunchVaultOverride(&settings, environment: [:]))
        XCTAssertEqual(settings.vaultPath, "~/Documents/Silvics Vault")
        XCTAssertEqual(settings.remoteURL, "git@github.com:pipi32167/silvics-vault.git")
    }

    /// Agent 演示场景会写库与 vault（笔记、会话、`agent/` 下的记忆与技能），
    /// 必须进沙箱白名单：漏登记就等于允许往生产 vault 里写演示数据（issue #70）。
    func testAIAgentDemoPanelsAreGatedAsWrites() {
        XCTAssertTrue(DebugCapture.writingPanels.contains("ai-agent-demo"))
        XCTAssertTrue(DebugCapture.writingPanels.contains("ai-agent-settings"))
    }

    /// 网页检索取证场景（issue #99）也要进同一道闸，不能留「这个不写、那个写」的例外：
    /// 它虽然只开设置窗、只读网络，但验收取证一律在沙箱里跑，白名单多一条比漏判一条便宜。
    func testWebSearchDemoPanelIsGated() {
        XCTAssertTrue(DebugCapture.writingPanels.contains("websearch-demo"))
    }

    /// 「其他」模块的三个取证场景（issue #116）都写演示数据，一个都不能漏白名单。
    func testOtherDemoPanelsAreGatedAsWrites() {
        XCTAssertTrue(DebugCapture.writingPanels.contains("other-demo"))
        XCTAssertTrue(DebugCapture.writingPanels.contains("other-untagged"))
        XCTAssertTrue(DebugCapture.writingPanels.contains("other-tag"))
    }

    /// 批注的取证场景（issue #120）都会播演示数据，一个都不能漏白名单。
    func testAnnotationDemoPanelsAreGatedAsWrites() {
        for panel in ["module-annotation", "annotation-demo", "annotation-by-source", "annotation-pending",
                      "annotation-tag", "annotation-open", "annotation-search"] {
            XCTAssertTrue(DebugCapture.writingPanels.contains(panel), "批注取证场景 \(panel) 没登记进沙箱闸")
        }
    }
}

/// 「库空就从 vault 重建」只能看**覆盖后的** vault。
///
/// issue #70 验收实测过的缺陷：「库空 → 从 vault 重建」跑在 `SILVICS_VAULT` 生效之前，
/// 于是沙箱启动把设置里上一次留下的生产 vault 导进了沙箱库，证据里混进用户笔记。
@MainActor
final class LaunchVaultOverrideTests: XCTestCase {

    private var oldVault: TempVault!
    private var overrideVault: TempVault!
    private var oldDatabaseURL: URL!

    override func setUpWithError() throws {
        oldVault = TempVault("launch-override-old")
        overrideVault = TempVault("launch-override-new")
        oldDatabaseURL = oldVault.url.appendingPathComponent("silvics.sqlite")
    }

    override func tearDown() {
        oldVault = nil
        overrideVault = nil
        oldDatabaseURL = nil
    }

    /// 旧库是空的，覆盖后的 vault 也是空的：一篇都不导入。
    func testEmptyDatabaseAndEmptyOverrideVaultImportsNothing() throws {
        let db = try AppDatabase.makeOnDisk(at: overrideVault.url.appendingPathComponent("silvics.sqlite"))
        let repo = GRDBNoteRepository(db: db, vaultURL: overrideVault.url)

        XCTAssertNil(try repo.repairFromVaultIfNeeded(), "两边都空时不该有自愈动作")
        XCTAssertTrue(try repo.summaries().isEmpty, "覆盖后的 vault 是空的，一篇都不该进来")
        XCTAssertNil(try repo.seedVaultIfNeeded(), "库也空，没什么可播")
    }

    /// 对照：同一份库指向「上一次留下的」vault 时确实会导入两篇。
    /// 这条是上一条的对照组，防「导入链路本来就没跑」这种假绿。
    func testPreviousVaultWouldHaveBeenImported() throws {
        let seeded = GRDBNoteRepository(db: try AppDatabase.makeOnDisk(at: oldDatabaseURL),
                                        vaultURL: oldVault.url)
        _ = try seeded.create(title: "上一轮的笔记甲")
        _ = try seeded.create(title: "上一轮的笔记乙")
        XCTAssertEqual(try seeded.summaries().count, 2)

        let fresh = GRDBNoteRepository(
            db: try AppDatabase.makeOnDisk(at: overrideVault.url.appendingPathComponent("fresh.sqlite")),
            vaultURL: oldVault.url
        )
        XCTAssertNotNil(try fresh.repairFromVaultIfNeeded())
        XCTAssertEqual(try fresh.summaries().count, 2, "指向旧 vault 时确实会导进来")
    }
}

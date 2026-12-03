import XCTest
@testable import Silvics

/// AGENTS.md「开发与测试不得污染生产数据」第 4 条的代码护栏（issue #70 事故）。
///
/// 事故经过：取证时把 vault 指到了 `/tmp`，但库没换、后台同步也没关，
/// 演示数据写进真实库，同步又把演示日记与演示任务推到真实 vault 远端。
/// 这里两道闸各一组用例：
///
/// - 播种前先判沙箱：库、vault、`SILVICS_NO_SYNC` 三样缺一不可（`DebugCapture.sandboxCheck`）。
///   生产库 `~/Library/Application Support/Silvics/silvics.sqlite` 与生产 vault
///   `~/Documents/Silvics Vault` 都落在用户目录下，不在临时目录里。
/// - 判定不放行时真入口一行都不写（`DemoSeeder.seedIfEmpty`）。
///
/// 参数全部由用例传进去，不改进程环境——环境变量只在启动时读一次。
final class DemoSandboxCheckTests: XCTestCase {

    private let home = FileManager.default.homeDirectoryForCurrentUser.path
    private let sandboxDatabase = "/tmp/silvics-sandbox/silvics.sqlite"
    private let sandboxVault = "/tmp/silvics-sandbox/vault"

    private var productionDatabase: String {
        home + "/Library/Application Support/Silvics/silvics.sqlite"
    }

    private var productionVault: String { home + "/Documents/Silvics Vault" }

    func testProductionDatabaseRejected() {
        let reason = DebugCapture.sandboxCheck(
            databasePath: productionDatabase,
            vaultPath: sandboxVault,
            noSync: true
        )
        XCTAssertNotNil(reason, "生产库不能播种")
        XCTAssertEqual(reason, "库不在沙箱（\(productionDatabase)）")
    }

    func testProductionVaultRejected() {
        let reason = DebugCapture.sandboxCheck(
            databasePath: sandboxDatabase,
            vaultPath: productionVault,
            noSync: true
        )
        XCTAssertNotNil(reason, "生产 vault 不能播种")
        XCTAssertEqual(reason, "vault 不在沙箱（\(productionVault)）")
    }

    func testDatabaseOutsideTempRejected() {
        // 用户目录下随便一个路径也不是沙箱：白名单只看临时目录，不做「像临时目录」的猜测。
        XCTAssertNotNil(DebugCapture.sandboxCheck(
            databasePath: home + "/Desktop/silvics.sqlite",
            vaultPath: sandboxVault,
            noSync: true
        ))
    }

    func testMissingNoSyncRejected() {
        // 库与 vault 都在 `/tmp` 里，但后台同步没关：演示数据还是会被推到真实远端。
        let reason = DebugCapture.sandboxCheck(
            databasePath: sandboxDatabase,
            vaultPath: sandboxVault,
            noSync: false
        )
        XCTAssertNotNil(reason, "没设 SILVICS_NO_SYNC=1 就不许播种")
        XCTAssertTrue(reason?.contains("SILVICS_NO_SYNC") == true, reason ?? "")
    }

    func testSandboxPathsWithNoSyncAllowed() {
        XCTAssertNil(DebugCapture.sandboxCheck(
            databasePath: sandboxDatabase,
            vaultPath: sandboxVault,
            noSync: true
        ))
    }

    func testTemporaryDirectoryAndPrivateTmpCountAsSandbox() {
        let tmp = NSTemporaryDirectory()
        XCTAssertTrue(DebugCapture.isTemporaryLocation(tmp + "silvics-sandbox/silvics.sqlite"),
                      "NSTemporaryDirectory() 就是临时目录")
        XCTAssertTrue(DebugCapture.isTemporaryLocation("/private/tmp/silvics-sandbox/silvics.sqlite"),
                      "/private/tmp 与 /tmp 是同一处")
        XCTAssertTrue(DebugCapture.isTemporaryLocation("~/../../tmp/silvics-sandbox/vault"),
                      "`..` 归一化之后仍在 /tmp 里")
    }

    func testPrefixWithoutSeparatorIsNotSandbox() {
        // `/tmpfoo` 不是 `/tmp` 下的路径：前缀必须落在目录分隔符上。
        XCTAssertFalse(DebugCapture.isTemporaryLocation("/tmpfoo/silvics.sqlite"))
        XCTAssertFalse(DebugCapture.isTemporaryLocation(""))
    }
}

/// 播种真入口：判定不放行时库里一行都没多，放行时照常播种（后者防「闸门写死成永远拒绝」）。
@MainActor
final class DemoSeederSandboxTests: XCTestCase {

    private var vault: TempVault!
    private var databaseURL: URL!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("demo-sandbox")
        databaseURL = vault.url.appendingPathComponent("silvics.sqlite")
        repo = GRDBNoteRepository(db: try AppDatabase.makeOnDisk(at: databaseURL), vaultURL: vault.url)
    }

    override func tearDown() {
        repo = nil
        vault = nil
        databaseURL = nil
    }

    /// 库在临时目录里，但 vault 是生产 vault：照拒，且一行都不写。
    func testSeedSkippedWhenVaultIsNotSandboxed() throws {
        let app = AppState(repo: repo)
        let productionVault = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Silvics Vault", isDirectory: true)
        let sandbox = DebugCapture.Sandbox(
            databasePath: databaseURL.path,
            vaultPath: productionVault.path,
            noSync: true
        )

        let seeded = DemoSeeder.seedIfEmpty(app, requested: true, sandbox: sandbox)

        XCTAssertEqual(seeded, 0, "被拒时不播种")
        XCTAssertTrue(try repo.summaries().isEmpty, "被拒时库里一行都不能多")
        XCTAssertTrue(app.summaries.isEmpty)
    }

    /// 库与 vault 都在临时目录里，但没设 `SILVICS_NO_SYNC=1`：同样整条拒掉。
    func testSeedSkippedWithoutNoSync() throws {
        let app = AppState(repo: repo)
        let sandbox = DebugCapture.Sandbox(
            databasePath: databaseURL.path,
            vaultPath: vault.url.path,
            noSync: false
        )

        let seeded = DemoSeeder.seedIfEmpty(app, requested: true, sandbox: sandbox)

        XCTAssertEqual(seeded, 0, "没关后台同步就不播种")
        XCTAssertTrue(try repo.summaries().isEmpty, "被拒时库里一行都不能多")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.notesURL.path),
                       "vault 里也不该多出笔记文件")
    }

    /// 三样都齐时照常播种：闸门不能把沙箱取证也一起挡了。
    func testSeedRunsInsideSandbox() throws {
        let app = AppState(repo: repo)
        let sandbox = DebugCapture.Sandbox(
            databasePath: databaseURL.path,
            vaultPath: vault.url.path,
            noSync: true
        )

        let seeded = DemoSeeder.seedIfEmpty(app, requested: true, sandbox: sandbox)

        XCTAssertGreaterThan(seeded, 0, "沙箱里应该正常播种")
        XCTAssertGreaterThan(try repo.summaries().count, seeded, "日记与剪藏也会进库")
    }
}

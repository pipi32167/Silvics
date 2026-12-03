import XCTest
@testable import Silvics

/// issue #70：测试进程不得读也不得写用户的真实 vault 与真实库。
///
/// 本机 `~/Documents` 卡成 iCloud 占位目录时，测试宿主 `AppState.init` 数 vault 会挂在
/// `open()` 上，`xcodebuild test` 报「test runner hung before establishing connection」。
final class TestEnvironmentTests: XCTestCase {

    /// 假的「跑在 XCTest 里」环境，不碰进程环境。
    private let xctest = ["XCTestConfigurationFilePath": "/tmp/Silvics.xctestconfiguration"]

    private var fixtureRoot: URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("silvics-tests-fixture", isDirectory: true)
    }

    // MARK: - 判定

    func testDetectsXCTestProcess() {
        XCTAssertTrue(TestEnvironment.isRunningTests(environment: xctest))
        // Xcode 27 的 app 宿主测试里这个变量是空串：只看在不在，不看值。
        XCTAssertTrue(
            TestEnvironment.isRunningTests(environment: ["XCTestConfigurationFilePath": ""])
        )
    }

    func testMissingConfigurationMeansNotTests() {
        XCTAssertFalse(TestEnvironment.isRunningTests(environment: [:]))
        XCTAssertFalse(TestEnvironment.isRunningTests(environment: ["SILVICS_NO_SYNC": "1"]))
    }

    // MARK: - 路径

    /// 命中时 vault 与库都落临时目录、互不相同、同一进程内稳定。
    func testVaultAndDatabaseFallUnderProcessTempDirectory() throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let processRoot = TestEnvironment.rootDirectory(processID: pid)
        let vault = try XCTUnwrap(TestEnvironment.vaultURL(environment: xctest, root: processRoot))
        let database = try XCTUnwrap(TestEnvironment.databaseURL(environment: xctest, root: processRoot))

        XCTAssertEqual(vault.deletingLastPathComponent().path, processRoot.path)
        XCTAssertEqual(database.deletingLastPathComponent().path, processRoot.path)
        XCTAssertTrue(processRoot.path.contains("silvics-tests-\(pid)"), "每个测试进程一份独立子目录")
        XCTAssertNotEqual(vault.path, database.path, "vault 与库不能是同一个路径")
        XCTAssertNotEqual(vault.path, SyncSettings.defaultVaultURL.path, "不能落真实 vault")

        // 默认参数取真实环境与真实 pid：同一进程内反复调用稳定。
        XCTAssertEqual(TestEnvironment.vaultURL(), vault)
        XCTAssertEqual(TestEnvironment.databaseURL(), database)
    }

    /// 本进程确实被判成测试进程：上一条的稳定不是靠传参凑出来的。
    func testCurrentProcessIsTreatedAsTests() throws {
        XCTAssertTrue(TestEnvironment.isRunningTests())
        let vault = try XCTUnwrap(TestEnvironment.vaultURL())
        XCTAssertEqual(vault.deletingLastPathComponent().path, TestEnvironment.defaultRoot.path)
    }

    /// 显式 `SILVICS_DB` / `SILVICS_VAULT` 仍然优先：取证要能把库与 vault 指到指定沙箱。
    func testExplicitEnvironmentOverridesWin() throws {
        var env = xctest
        env["SILVICS_VAULT"] = "/tmp/silvics-sandbox/vault"
        env["SILVICS_DB"] = "/tmp/silvics-sandbox/silvics.sqlite"

        XCTAssertEqual(
            try XCTUnwrap(TestEnvironment.vaultURL(environment: env, root: fixtureRoot)).path,
            "/tmp/silvics-sandbox/vault"
        )
        XCTAssertEqual(
            try XCTUnwrap(TestEnvironment.databaseURL(environment: env, root: fixtureRoot)).path,
            "/tmp/silvics-sandbox/silvics.sqlite"
        )
    }

    /// 不是测试进程时，显式 `SILVICS_DB` 照样生效；两样都没有才用生产位置。
    func testNoOverrideOutsideTestsUsesProductionPaths() throws {
        XCTAssertNil(TestEnvironment.vaultURL(environment: [:], root: fixtureRoot))
        XCTAssertNil(TestEnvironment.databaseURL(environment: [:], root: fixtureRoot))
        XCTAssertEqual(
            try XCTUnwrap(TestEnvironment.databaseURL(
                environment: ["SILVICS_DB": "/tmp/silvics-sandbox/silvics.sqlite"],
                root: fixtureRoot
            )).path,
            "/tmp/silvics-sandbox/silvics.sqlite"
        )
    }
}

/// 测试进程里启动期只在本进程内存里换 vault，不改写 `silvics.sync.settings`。
final class LaunchSyncSettingsTests: XCTestCase {

    /// 假的「跑在 XCTest 里」环境。
    private let xctest = ["XCTestConfigurationFilePath": "/tmp/Silvics.xctestconfiguration"]

    /// 读前后 `SyncSettings.load()` 一致：设置读出来什么样就保持什么样。
    func testTestProcessDoesNotPersistLaunchOverride() throws {
        let before = SyncSettings.load()
        let launch = DebugCapture.launchSyncSettings(before, environment: xctest)

        XCTAssertTrue(launch.touched)
        XCTAssertFalse(launch.persist, "测试进程不写 UserDefaults")
        XCTAssertEqual(
            launch.settings.vaultPath,
            try XCTUnwrap(TestEnvironment.vaultURL(environment: xctest)).path
        )
        XCTAssertEqual(SyncSettings.load(), before, "读完不该有任何东西落盘")
    }

    /// 宿主启动真的没写：要是把临时 vault 落进了设置，这条会红。
    func testHostLaunchDidNotPersistTempVault() {
        XCTAssertFalse(
            SyncSettings.load().vaultPath.contains("silvics-tests-"),
            "测试宿主的启动把临时 vault 写进了 UserDefaults"
        )
    }

    /// 取证启动（不是测试进程）照旧落盘，面板里看得见。
    func testNonTestLaunchWithOverridePersists() {
        var settings = SyncSettings()
        settings.vaultPath = "~/Documents/Silvics Vault"

        let launch = DebugCapture.launchSyncSettings(
            settings,
            environment: ["SILVICS_VAULT": "/tmp/silvics-sandbox/vault"]
        )

        XCTAssertTrue(launch.touched)
        XCTAssertTrue(launch.persist, "取证启动不是测试进程，要落盘")
        XCTAssertEqual(launch.settings.vaultPath, "/tmp/silvics-sandbox/vault")
    }

    /// 生产启动：一句都不动。
    func testNoOverrideLeavesSettingsAlone() {
        var settings = SyncSettings()
        settings.vaultPath = "~/Documents/Silvics Vault"

        let launch = DebugCapture.launchSyncSettings(settings, environment: [:])

        XCTAssertFalse(launch.touched)
        XCTAssertFalse(launch.persist)
        XCTAssertEqual(launch.settings, settings)
    }

    /// 后台同步在测试进程里一律不跑：判定沿用 `SyncScheduler.shouldRun` 的 `suppressed`，
    /// 不另写一套开关。
    func testTestProcessSuppressesBackgroundSync() {
        XCTAssertTrue(SyncScheduler.isSuppressed)
        XCTAssertFalse(
            SyncScheduler.shouldRun(
                now: Date(timeIntervalSince1970: 1_000_000),
                startedAt: Date(timeIntervalSince1970: 1_000_000),
                lastAttempt: nil,
                consecutiveFailures: 0,
                enabled: true,
                intervalMinutes: 15,
                isSyncing: false,
                hasConflicts: false,
                suppressed: SyncScheduler.isSuppressed
            ),
            "测试进程启动后到点也不跑后台同步"
        )
    }
}

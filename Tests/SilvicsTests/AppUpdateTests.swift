import XCTest
@testable import Silvics

// MARK: - Fixtures

private let testSHA = String(repeating: "a", count: 64)

private func makeRelease(
    version: String = "0.18.0",
    sha: String = testSHA,
    size: Int64 = 6,
    assetURL: String? = nil
) -> AppUpdateRelease {
    let parsed = AppUpdateVersion(version)!
    let name = AppUpdateChannel.assetName(version: parsed)
    let url = URL(string: assetURL
        ?? "https://github.com/pipi32167/Silvics/releases/download/v\(version)/\(name)")!
    return AppUpdateRelease(
        version: parsed,
        tag: "v\(version)",
        name: "Silvics \(version)",
        notes: "更新内容\n\nsha256: \(sha)",
        pageURL: URL(string: "https://github.com/pipi32167/Silvics/releases/tag/v\(version)")!,
        asset: AppUpdateAsset(name: name, size: size, downloadURL: url),
        sha256: sha,
        publishedAt: nil
    )
}

private func feedJSON(
    version: String = "0.18.0",
    tag: String? = nil,
    draft: Bool = false,
    prerelease: Bool = false,
    assetName: String? = nil,
    downloadURL: String? = nil,
    body: String? = nil,
    extraAssets: [[String: Any]] = []
) -> Data {
    let parsed = AppUpdateVersion(version)!
    let name = assetName ?? AppUpdateChannel.assetName(version: parsed)
    let url = downloadURL
        ?? "https://github.com/pipi32167/Silvics/releases/download/v\(version)/\(name)"
    var assets: [[String: Any]] = [[
        "name": name,
        "size": 6,
        "browser_download_url": url,
    ]]
    assets.append(contentsOf: extraAssets)
    let object: [String: Any] = [
        "tag_name": tag ?? "v\(version)",
        "name": "Silvics \(version)",
        "body": body ?? "发布说明\n\nsha256: \(testSHA)",
        "draft": draft,
        "prerelease": prerelease,
        "published_at": "2026-01-02T03:04:05Z",
        "assets": assets,
    ]
    return try! JSONSerialization.data(withJSONObject: object)
}

private func httpResponse(_ status: Int, url: URL = AppUpdateChannel.latestReleaseURL) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
}

private func makeStaged(_ release: AppUpdateRelease, root: URL) -> AppUpdateStaged {
    AppUpdateStaged(
        release: release,
        appURL: root.appendingPathComponent("Silvics.app", isDirectory: true),
        workspace: root
    )
}

private func makePlan(_ release: AppUpdateRelease) -> AppUpdateInstallPlan {
    AppUpdateInstallPlan(
        stagedAppPath: "/tmp/Updates/stage-fixture/Silvics.app",
        stagedExecutablePath: "/tmp/Updates/stage-fixture/Silvics.app/Contents/MacOS/Silvics",
        targetAppPath: "/Applications/Silvics.app",
        backupAppPath: "/Applications/.Silvics-backup-\(release.version)-fixture.app",
        workspacePath: "/tmp/Updates/stage-fixture",
        logPath: "/tmp/Updates/stage-fixture/install.log",
        expectedVersion: release.version.description,
        expectedBundleID: AppUpdateChannel.bundleID,
        relaunch: true
    )
}

// MARK: - 版本

final class AppUpdateVersionTests: XCTestCase {

    func testParsesTagAndPlainVersion() {
        XCTAssertEqual(AppUpdateVersion("v0.17.10")?.description, "0.17.10")
        XCTAssertEqual(AppUpdateVersion("0.17.10")?.description, "0.17.10")
        XCTAssertEqual(AppUpdateVersion("  v1.0.0 ")?.description, "1.0.0")
    }

    func testOrderingIsNumericNotLexicographic() {
        let older = AppUpdateVersion("0.17.9")!
        let newerPatch = AppUpdateVersion("0.17.10")!
        let newerMinor = AppUpdateVersion("0.18.0")!
        XCTAssertLessThan(older, newerPatch)
        XCTAssertLessThan(newerPatch, newerMinor)
        XCTAssertFalse(newerPatch < newerPatch)
        XCTAssertTrue(newerMinor > newerPatch)
    }

    func testRejectsPrereleaseAndMalformed() {
        for raw in ["0.18.0-beta.1", "2026.48.1-beta.1", "v0.18", "0.18.0.1", "", "0.18.x", "0..0"] {
            XCTAssertNil(AppUpdateVersion(raw), raw)
        }
    }

    func testParsesYearWeekMinorFormat() {
        XCTAssertEqual(AppUpdateVersion("v2026.07.1")?.description, "2026.07.1")
        XCTAssertEqual(AppUpdateVersion("2026.48.1")?.description, "2026.48.1")
        XCTAssertEqual(AppUpdateVersion(" v2026.53.12 ")?.description, "2026.53.12")
        XCTAssertEqual(AppUpdateVersion("v2026.7.1")?.description, "2026.07.1", "ISO 周号补零到两位")
    }

    func testYearWeekOrderingUsesWeekBeforeMinor() {
        // 跨年周：第 53 周后是下一 ISO 年的第 1 周，不是第 54 周。
        XCTAssertLessThan(AppUpdateVersion("2026.53.2")!, AppUpdateVersion("2027.01.1")!)
        XCTAssertLessThan(AppUpdateVersion("2026.52.9")!, AppUpdateVersion("2026.53.1")!)
        XCTAssertLessThan(AppUpdateVersion("2026.01.1")!, AppUpdateVersion("2026.53.1")!)
    }

    func testSameWeekMinorOrderingIsNumeric() {
        let first = AppUpdateVersion("2026.48.1")!
        let second = AppUpdateVersion("2026.48.2")!
        let tenth = AppUpdateVersion("2026.48.10")!
        XCTAssertLessThan(first, second)
        XCTAssertLessThan(second, tenth, "同周 minor 按数值比，不按字符串")
        XCTAssertFalse(second < second)
        XCTAssertTrue(tenth > second)
    }

    func testYearWeekVersionIsNewerThanLegacyVersions() {
        let legacy = AppUpdateVersion("0.17.20")!
        let yearWeek = AppUpdateVersion("2026.01.1")!
        XCTAssertLessThan(legacy, yearWeek)
        XCTAssertTrue(yearWeek > legacy)
    }

    func testDescriptionPadsWeekOnlyForYearWeekVersions() {
        XCTAssertEqual(AppUpdateVersion("v2026.07.1")?.description, "2026.07.1")
        XCTAssertEqual(AppUpdateVersion("v2026.7.1")?.description, "2026.07.1")
        XCTAssertEqual(AppUpdateVersion("v0.17.10")?.description, "0.17.10", "旧版本保持不补零")
        XCTAssertEqual(AppUpdateVersion("v1.0.0")?.description, "1.0.0")
    }
}

// MARK: - 发布解析与信任

final class AppUpdateFeedTests: XCTestCase {

    func testParsesOfficialReleaseAndChecksum() throws {
        let release = try AppUpdateFeed.parse(data: feedJSON(version: "0.18.0"))
        XCTAssertEqual(release.version.description, "0.18.0")
        XCTAssertEqual(release.tag, "v0.18.0")
        XCTAssertEqual(release.asset.name, "Silvics-0.18.0.dmg")
        XCTAssertEqual(release.sha256, testSHA)
        XCTAssertEqual(release.pageURL.absoluteString,
                       "https://github.com/pipi32167/Silvics/releases/tag/v0.18.0")
    }

    func testRejectsPrereleaseAndDraft() {
        XCTAssertThrowsError(try AppUpdateFeed.parse(data: feedJSON(prerelease: true))) { error in
            guard case AppUpdateError.notStable = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try AppUpdateFeed.parse(data: feedJSON(draft: true))) { error in
            guard case AppUpdateError.notStable = error else { return XCTFail("\(error)") }
        }
    }

    func testRejectsWrongAssetName() {
        XCTAssertThrowsError(try AppUpdateFeed.parse(data: feedJSON(assetName: "Silvics.dmg"))) { error in
            guard case AppUpdateError.missingAsset("Silvics-0.18.0.dmg") = error else {
                return XCTFail("\(error)")
            }
        }
    }

    func testRejectsUntrustedDownloadHostOrPath() {
        for url in [
            "https://evil.example/Silvics-0.18.0.dmg",
            "https://github.com/other/repo/releases/download/v0.18.0/Silvics-0.18.0.dmg",
            "http://github.com/pipi32167/Silvics/releases/download/v0.18.0/Silvics-0.18.0.dmg",
            "https://github.com/pipi32167/Silvics/releases/download/v0.18.1/Silvics-0.18.0.dmg",
        ] {
            XCTAssertThrowsError(try AppUpdateFeed.parse(data: feedJSON(downloadURL: url)), url) { error in
                guard case AppUpdateError.untrustedAsset = error else { return XCTFail("\(url): \(error)") }
            }
        }
    }

    func testRejectsMissingOrAmbiguousChecksum() {
        XCTAssertThrowsError(try AppUpdateFeed.parse(data: feedJSON(body: "没有校验和"))) { error in
            guard case AppUpdateError.missingChecksum = error else { return XCTFail("\(error)") }
        }
        let conflicting = "sha256: \(testSHA)\nsha256: \(String(repeating: "b", count: 64))"
        XCTAssertThrowsError(try AppUpdateFeed.parse(data: feedJSON(body: conflicting))) { error in
            guard case AppUpdateError.missingChecksum = error else { return XCTFail("\(error)") }
        }
    }

    func testRejectsTagThatDoesNotMatchVersionShape() {
        XCTAssertThrowsError(try AppUpdateFeed.parse(data: feedJSON(tag: "nightly"))) { error in
            guard case AppUpdateError.unexpectedTag("nightly") = error else { return XCTFail("\(error)") }
        }
    }

    func testHTTPFailureMapsToMessage() async {
        let feed = AppUpdateFeed(transport: { request in
            (Data(#"{"message":"API rate limit exceeded"}"#.utf8), httpResponse(403, url: request.url!))
        })
        guard case .failure(.http(let status, let message)) = await feed.fetchLatest() else {
            return XCTFail("应返回 HTTP 失败")
        }
        XCTAssertEqual(status, 403)
        XCTAssertTrue(message.contains("rate limit"), message)
    }

    func testNetworkFailureIsReported() async {
        let feed = AppUpdateFeed(transport: { _ in throw URLError(.notConnectedToInternet) })
        guard case .failure(.network(let message)) = await feed.fetchLatest() else {
            return XCTFail("应返回网络失败")
        }
        XCTAssertFalse(message.isEmpty)
    }

    func testChecksumHelperMatchesKnownVector() {
        XCTAssertEqual(
            AppUpdateChecksum.sha256Hex(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }
}

// MARK: - 定时

final class AppUpdateSchedulerTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testFirstCheckWaitsForStartupDelay() {
        XCTAssertFalse(AppUpdateScheduler.shouldCheck(
            now: start.addingTimeInterval(5), startedAt: start, lastCheck: nil, isBusy: false
        ))
        XCTAssertTrue(AppUpdateScheduler.shouldCheck(
            now: start.addingTimeInterval(11), startedAt: start, lastCheck: nil, isBusy: false
        ))
    }

    func testChecksEveryTenMinutes() {
        XCTAssertFalse(AppUpdateScheduler.shouldCheck(
            now: start.addingTimeInterval(599), startedAt: start,
            lastCheck: start, isBusy: false
        ))
        XCTAssertTrue(AppUpdateScheduler.shouldCheck(
            now: start.addingTimeInterval(600), startedAt: start,
            lastCheck: start, isBusy: false
        ))
    }

    func testBusyAndSuppressedNeverCheck() {
        let later = start.addingTimeInterval(10_000)
        XCTAssertFalse(AppUpdateScheduler.shouldCheck(
            now: later, startedAt: start, lastCheck: start, isBusy: true
        ))
        XCTAssertFalse(AppUpdateScheduler.shouldCheck(
            now: later, startedAt: start, lastCheck: nil, isBusy: false, suppressed: true
        ))
    }
}

final class AppUpdateSettingsTests: XCTestCase {

    func testDefaultsToOffAndSurvivesRoundTrip() throws {
        let suite = "silvics.tests.updates.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(AppUpdateSettings.load(from: defaults).autoUpdateEnabled)
        var settings = AppUpdateSettings()
        settings.autoUpdateEnabled = true
        settings.save(to: defaults)
        XCTAssertTrue(AppUpdateSettings.load(from: defaults).autoUpdateEnabled)
    }
}

// MARK: - 协调者

@MainActor
final class AppUpdateCoordinatorTests: XCTestCase {

    private final class StubFeed: AppUpdateChecking {
        var result: Result<AppUpdateRelease, AppUpdateError>
        var delay: UInt64
        private(set) var calls = 0

        init(result: Result<AppUpdateRelease, AppUpdateError>, delay: UInt64 = 0) {
            self.result = result
            self.delay = delay
        }

        func fetchLatest() async -> Result<AppUpdateRelease, AppUpdateError> {
            calls += 1
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            return result
        }
    }

    private final class StubStager: AppUpdateStaging {
        var results: [Result<AppUpdateStaged, AppUpdateError>]
        var delay: UInt64
        private(set) var calls = 0
        private(set) var discarded: [AppUpdateStaged] = []

        init(results: [Result<AppUpdateStaged, AppUpdateError>], delay: UInt64 = 0) {
            self.results = results
            self.delay = delay
        }

        func stage(
            _ release: AppUpdateRelease,
            onStage: @escaping (AppUpdateStagingStage) -> Void,
            progress: @escaping (Int64, Int64) -> Void
        ) async throws -> AppUpdateStaged {
            calls += 1
            if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            let result = results[min(calls - 1, results.count - 1)]
            switch result {
            case .success(let staged):
                progress(release.asset.size, release.asset.size)
                return staged
            case .failure(let error):
                throw error
            }
        }

        func discard(_ staged: AppUpdateStaged) {
            discarded.append(staged)
        }
    }

    /// 下载可以挂住不返回：用来把「取消之后旧任务才醒来」这个时序摆出来。
    private final class GatedStager: AppUpdateStaging {
        private var pending: [(AppUpdateRelease, CheckedContinuation<AppUpdateStaged, Error>)] = []
        private(set) var calls = 0
        private(set) var discarded: [AppUpdateStaged] = []

        func stage(
            _ release: AppUpdateRelease,
            onStage: @escaping (AppUpdateStagingStage) -> Void,
            progress: @escaping (Int64, Int64) -> Void
        ) async throws -> AppUpdateStaged {
            calls += 1
            return try await withCheckedThrowingContinuation { continuation in
                pending.append((release, continuation))
            }
        }

        var pendingCount: Int { pending.count }

        func finish(_ index: Int, staged: AppUpdateStaged) {
            pending[index].1.resume(returning: staged)
        }

        func fail(_ index: Int, error: AppUpdateError) {
            pending[index].1.resume(throwing: error)
        }

        func discard(_ staged: AppUpdateStaged) {
            discarded.append(staged)
        }
    }

    /// 让脚本化的暂存桩停在两个阶段之间，测试检查完当前状态再放行。
    @MainActor
    private final class StepGate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        /// 已经停到这个闸的次数：测试据此确认任务真到了下一步。
        private(set) var arrivals = 0

        func wait() async {
            arrivals += 1
            await withCheckedContinuation { continuation in
                waiting.append(continuation)
            }
        }

        func open() {
            let pending = waiting
            waiting.removeAll()
            for continuation in pending { continuation.resume() }
        }
    }

    /// 按测试给的脚本报阶段、报进度、在任意一步停住或抛错。
    private final class ScriptedStager: AppUpdateStaging {
        typealias Body = (
            _ call: Int,
            _ release: AppUpdateRelease,
            _ onStage: @escaping (AppUpdateStagingStage) -> Void,
            _ progress: @escaping (Int64, Int64) -> Void
        ) async throws -> AppUpdateStaged

        var body: Body
        private(set) var calls = 0
        private(set) var discarded: [AppUpdateStaged] = []

        init(body: @escaping Body) { self.body = body }

        func stage(
            _ release: AppUpdateRelease,
            onStage: @escaping (AppUpdateStagingStage) -> Void,
            progress: @escaping (Int64, Int64) -> Void
        ) async throws -> AppUpdateStaged {
            calls += 1
            return try await body(calls, release, onStage, progress)
        }

        func discard(_ staged: AppUpdateStaged) {
            discarded.append(staged)
        }
    }

    private final class StubInstaller: AppUpdateInstalling {
        var prepareError: AppUpdateError?
        var launchError: AppUpdateError?
        private(set) var prepareCalls = 0
        private(set) var launchCalls = 0
        private(set) var plans: [AppUpdateInstallPlan] = []

        func prepareInstall(
            staged: AppUpdateStaged,
            release: AppUpdateRelease,
            relaunch: Bool
        ) throws -> AppUpdateInstallPlan {
            prepareCalls += 1
            if let prepareError { throw prepareError }
            var plan = makePlan(release)
            plan.relaunch = relaunch
            plan.stagedAppPath = staged.appURL.path
            plans.append(plan)
            return plan
        }

        func launchHelper(_ plan: AppUpdateInstallPlan) throws {
            launchCalls += 1
            if let launchError { throw launchError }
        }
    }

    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-update-coord-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func makeCoordinator(
        auto: Bool,
        feed: StubFeed,
        stager: AppUpdateStaging,
        installer: StubInstaller = StubInstaller()
    ) -> (AppUpdateCoordinator, StubInstaller) {
        var settings = AppUpdateSettings()
        settings.autoUpdateEnabled = auto
        let coordinator = AppUpdateCoordinator(
            currentVersion: AppUpdateVersion("0.17.9")!,
            feed: feed,
            stager: stager,
            installer: installer,
            settings: settings,
            schedule: AppUpdateSchedule(suppressed: true),
            persistSettings: { _ in }
        )
        return (coordinator, installer)
    }

    private func waitUntil(
        timeout: TimeInterval = 3,
        _ predicate: () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(predicate(), "等待更新状态超时")
    }

    func testRepeatedChecksShareOneRequest() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release), delay: 100_000_000)
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, _) = makeCoordinator(auto: false, feed: feed, stager: stager)

        async let first: Void = coordinator.check()
        async let second: Void = coordinator.check()
        _ = await (first, second)

        XCTAssertEqual(feed.calls, 1, "重复请求只能落一次网络")
        XCTAssertEqual(coordinator.phase, .available(release))
        XCTAssertEqual(stager.calls, 0, "自动更新关闭时不下载")
    }

    func testAutoDisabledManualCheckFindsUpdateButDoesNotDownload() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, _) = makeCoordinator(auto: false, feed: feed, stager: stager)

        await coordinator.check()

        XCTAssertEqual(coordinator.phase, .available(release))
        XCTAssertEqual(stager.calls, 0)
        XCTAssertTrue(coordinator.canUpdate)
    }

    func testUpToDateAndOlderReleasesDoNotDownload() async {
        for version in ["0.17.9", "0.17.8"] {
            let release = makeRelease(version: version)
            let feed = StubFeed(result: .success(release))
            let stager = StubStager(results: [.success(makeStaged(release, root: root))])
            let (coordinator, _) = makeCoordinator(auto: true, feed: feed, stager: stager)

            await coordinator.check()

            XCTAssertEqual(coordinator.phase, .upToDate(AppUpdateVersion(version)!), version)
            XCTAssertEqual(stager.calls, 0, version)
        }
    }

    func testAutoEnabledDownloadsAndBecomesReadyForQuit() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, installer) = makeCoordinator(auto: true, feed: feed, stager: stager)

        await coordinator.check()
        await waitUntil { coordinator.phase == .ready(release, automatic: true) }

        XCTAssertEqual(stager.calls, 1)
        XCTAssertTrue(coordinator.autoUpdateEnabled)
        coordinator.installAutomaticUpdateOnQuit(saved: true)
        XCTAssertEqual(installer.prepareCalls, 1)
        XCTAssertEqual(installer.launchCalls, 1)
        XCTAssertFalse(installer.plans.first?.relaunch ?? true, "自动安装不在退出时重启")
    }

    func testDisablingAutoMidDownloadCancelsQueuedAutomaticInstall() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))], delay: 200_000_000)
        let (coordinator, installer) = makeCoordinator(auto: true, feed: feed, stager: stager)

        await coordinator.check()
        XCTAssertEqual(coordinator.phase, .downloading(release))

        coordinator.setAutoUpdateEnabled(false)
        await waitUntil { coordinator.phase == .available(release) }

        coordinator.installAutomaticUpdateOnQuit(saved: true)
        XCTAssertEqual(installer.prepareCalls, 0, "关掉自动更新后，排队中的自动安装必须作废")
        coordinator.installAutomaticUpdateOnQuit(saved: false)
        XCTAssertEqual(installer.prepareCalls, 0)
    }

    func testAutoDisabledAfterReadyDoesNotInstallOnQuit() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, installer) = makeCoordinator(auto: true, feed: feed, stager: stager)

        await coordinator.check()
        await waitUntil { coordinator.phase == .ready(release, automatic: true) }
        coordinator.setAutoUpdateEnabled(false)
        XCTAssertEqual(coordinator.phase, .ready(release, automatic: false))

        coordinator.installAutomaticUpdateOnQuit(saved: true)
        XCTAssertEqual(installer.prepareCalls, 0)
    }

    func testManualUpdateSavesBeforeInstallingAndTerminates() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, installer) = makeCoordinator(auto: false, feed: feed, stager: stager)
        await coordinator.check()

        var saves = 0
        var terminated = 0
        coordinator.savePendingEdits = {
            saves += 1
            return true
        }
        coordinator.requestTermination = { terminated += 1 }
        coordinator.installNow()
        await waitUntil { coordinator.isInstalling }

        XCTAssertEqual(saves, 1)
        XCTAssertEqual(installer.prepareCalls, 1)
        XCTAssertEqual(installer.launchCalls, 1)
        XCTAssertEqual(terminated, 1)
        XCTAssertTrue(installer.plans.first?.relaunch ?? false, "手动安装要重新启动")
    }

    func testSaveFailureStopsInstallAndKeepsCurrentVersion() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, installer) = makeCoordinator(auto: false, feed: feed, stager: stager)
        await coordinator.check()

        var terminated = 0
        coordinator.savePendingEdits = { false }
        coordinator.requestTermination = { terminated += 1 }
        coordinator.installNow()
        await waitUntil {
            if case .failed = coordinator.phase { return true }
            return false
        }

        XCTAssertEqual(installer.prepareCalls, 0)
        XCTAssertEqual(installer.launchCalls, 0)
        XCTAssertEqual(terminated, 0)
        guard case .failed(let failure) = coordinator.phase else { return XCTFail("应停在失败状态") }
        XCTAssertTrue(failure.message.contains("保存失败"), failure.message)
    }

    func testRepeatedInstallClicksOnlyLaunchOnce() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, installer) = makeCoordinator(auto: false, feed: feed, stager: stager)
        await coordinator.check()

        coordinator.savePendingEdits = { true }
        coordinator.requestTermination = {}
        coordinator.installNow()
        await waitUntil { coordinator.isInstalling }
        coordinator.installNow()
        coordinator.installNow()

        XCTAssertEqual(installer.prepareCalls, 1)
        XCTAssertEqual(installer.launchCalls, 1)
    }

    func testDownloadFailureCanBeRetried() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let error = AppUpdateError.network("连接超时")
        let stager = StubStager(results: [
            .failure(error),
            .success(makeStaged(release, root: root)),
        ])
        let (coordinator, installer) = makeCoordinator(auto: false, feed: feed, stager: stager)
        await coordinator.check()

        coordinator.installNow()
        await waitUntil {
            if case .failed = coordinator.phase { return true }
            return false
        }
        XCTAssertEqual(stager.calls, 1)

        coordinator.savePendingEdits = { true }
        coordinator.requestTermination = {}
        coordinator.installNow()
        await waitUntil { coordinator.isInstalling }

        XCTAssertEqual(stager.calls, 2, "失败后再次点击要重新下载")
        XCTAssertEqual(installer.launchCalls, 1)
    }

    func testFailedCheckCanBeRetried() async {
        let release = makeRelease()
        let feed = StubFeed(result: .failure(.network("断网")))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, _) = makeCoordinator(auto: false, feed: feed, stager: stager)

        await coordinator.check()
        guard case .failed(let first) = coordinator.phase else { return XCTFail("应失败") }
        XCTAssertNil(first.release)

        feed.result = .success(release)
        await coordinator.check()
        XCTAssertEqual(coordinator.phase, .available(release))
        XCTAssertEqual(feed.calls, 2)
    }

    // MARK: - 取消与重启的竞态

    /// 取消时不能只把句柄清掉：旧任务晚一步醒过来，会把新一代任务的 phase / 进度 / 句柄覆盖掉。
    func testCancelledDownloadCannotClobberNewerTask() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let gated = GatedStager()
        let (coordinator, _) = makeCoordinator(auto: true, feed: feed, stager: gated)

        await coordinator.check()
        await waitUntil { gated.calls == 1 }
        XCTAssertEqual(coordinator.phase, .downloading(release))
        XCTAssertEqual(coordinator.downloadProgress, 0)

        coordinator.setAutoUpdateEnabled(false)
        XCTAssertEqual(coordinator.phase, .available(release))
        XCTAssertFalse(coordinator.isBusy, "取消后要立刻能开下一次下载，不必等旧任务退出")

        coordinator.setAutoUpdateEnabled(true)
        await waitUntil { gated.calls == 2 }
        XCTAssertEqual(coordinator.phase, .downloading(release))
        XCTAssertTrue(coordinator.isBusy)

        // 新一代先跑完。
        let fresh = makeStaged(release, root: root)
        gated.finish(1, staged: fresh)
        await waitUntil { coordinator.phase == .ready(release, automatic: true) }

        // 旧任务现在才醒：它的结果已经作废。
        let stale = makeStaged(release, root: root.appendingPathComponent("stale", isDirectory: true))
        gated.finish(0, staged: stale)
        await waitUntil { gated.discarded == [stale] }

        XCTAssertEqual(coordinator.phase, .ready(release, automatic: true), "旧任务不能把状态改回「待下载」")
        XCTAssertFalse(coordinator.isBusy)
        XCTAssertEqual(gated.calls, 2, "取消再开只允许一次新的下载")
    }

    /// `stop()` 取消下载后，手动更新要能重新起一次，而不是被旧句柄挡住。
    func testStopCancelsDownloadAndManualRestartStillWorks() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let gated = GatedStager()
        let (coordinator, installer) = makeCoordinator(auto: true, feed: feed, stager: gated)

        await coordinator.check()
        await waitUntil { gated.calls == 1 }
        coordinator.stop()
        XCTAssertEqual(coordinator.phase, .available(release))
        XCTAssertFalse(coordinator.isBusy)

        coordinator.savePendingEdits = { true }
        coordinator.installNow()
        XCTAssertEqual(coordinator.phase, .downloading(release))
        await waitUntil { gated.calls == 2 }

        gated.finish(1, staged: makeStaged(release, root: root))
        await waitUntil { coordinator.isInstalling }
        XCTAssertEqual(installer.launchCalls, 1)

        // 被取消的那次再醒也不能把「正在安装」改掉。
        gated.fail(0, error: .cancelled)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(coordinator.isInstalling)
    }

    /// 快速关→开→关→开：每轮只许有一个活的任务，状态不能停在半路。
    func testRapidToggleKeepsOnlyTheNewestDownload() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let gated = GatedStager()
        let (coordinator, _) = makeCoordinator(auto: true, feed: feed, stager: gated)

        await coordinator.check()
        // 每次开启后都等任务真的走到 stager 再关：否则取消会赶在任务开始之前，
        // 这里就没有「旧任务晚一步醒过来」可测了。
        await waitUntil { gated.pendingCount == 1 }
        for expected in 2...3 {
            coordinator.setAutoUpdateEnabled(false)
            XCTAssertEqual(coordinator.phase, .available(release))
            coordinator.setAutoUpdateEnabled(true)
            XCTAssertEqual(coordinator.phase, .downloading(release))
            await waitUntil { gated.pendingCount == expected }
        }
        XCTAssertEqual(gated.calls, 3, "三次开启各开一次下载，没有重复启动")

        gated.finish(2, staged: makeStaged(release, root: root))
        await waitUntil { coordinator.phase == .ready(release, automatic: true) }

        gated.finish(0, staged: makeStaged(release, root: root.appendingPathComponent("old-0")))
        gated.finish(1, staged: makeStaged(release, root: root.appendingPathComponent("old-1")))
        await waitUntil { gated.discarded.count == 2 }
        XCTAssertEqual(coordinator.phase, .ready(release, automatic: true))
        XCTAssertFalse(coordinator.isBusy)
    }

    /// 复用暂存包认整套载荷身份：同版本但校验和变了，必须重下。
    func testChangedChecksumForcesFreshDownload() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let stager = StubStager(results: [.success(makeStaged(release, root: root))])
        let (coordinator, installer) = makeCoordinator(auto: true, feed: feed, stager: stager)

        await coordinator.check()
        await waitUntil { coordinator.phase == .ready(release, automatic: true) }

        // 同一个版本号，但发布方重新打了包（SHA-256 变了）。
        let republished = makeRelease(sha: String(repeating: "b", count: 64))
        feed.result = .success(republished)
        coordinator.setAutoUpdateEnabled(false)
        await coordinator.check()
        XCTAssertEqual(coordinator.phase, .available(republished))

        coordinator.savePendingEdits = { true }
        coordinator.installNow()
        XCTAssertEqual(installer.prepareCalls, 0, "指纹对不上的暂存包不能拿去装")
        await waitUntil { stager.calls == 2 }

    }

    /// 新的发布把旧的暂存包顶掉时，旧目录要删掉，不能一直占磁盘。
    func testSupersededStagedPayloadIsDiscarded() async {
        let older = makeRelease()
        let feed = StubFeed(result: .success(older))
        let stager = StubStager(results: [.success(makeStaged(older, root: root))])
        let (coordinator, _) = makeCoordinator(auto: true, feed: feed, stager: stager)

        await coordinator.check()
        await waitUntil { coordinator.phase == .ready(older, automatic: true) }

        let newer = makeRelease(version: "0.19.0")
        feed.result = .success(newer)
        coordinator.setAutoUpdateEnabled(false)
        await coordinator.check()

        XCTAssertEqual(coordinator.phase, .available(newer))
        XCTAssertEqual(stager.discarded.count, 1, "旧版本的暂存目录要清掉")
        XCTAssertEqual(stager.discarded.first?.release.version, older.version)
    }

    // MARK: - 下载 → 校验 → 准备

    /// 字节下完（100%）就离开「正在下载」，按校验、准备的顺序推进，百分比不再显示。
    func testLeavesDownloadingAtFullProgressAndAdvancesToPreparing() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let gate = StepGate()
        let staged = makeStaged(release, root: root)
        let stager = ScriptedStager { _, release, onStage, progress in
            onStage(.downloading)
            progress(0, release.asset.size)
            progress(release.asset.size, release.asset.size)
            await gate.wait()
            onStage(.verifying)
            await gate.wait()
            onStage(.preparing)
            await gate.wait()
            return staged
        }
        let (coordinator, installer) = makeCoordinator(auto: true, feed: feed, stager: stager)
        defer { gate.open() }

        await coordinator.check()
        await waitUntil { gate.arrivals == 1 }

        XCTAssertEqual(coordinator.phase, .verifying(release), "100% 后不能停在「正在下载」")
        XCTAssertNil(coordinator.downloadProgress, "百分比只在下载阶段显示")
        XCTAssertTrue(coordinator.isBusy)
        XCTAssertFalse(coordinator.canCheck)
        XCTAssertFalse(coordinator.canUpdate)
        XCTAssertEqual(coordinator.primaryActionTitle, "正在校验…")

        gate.open()
        await waitUntil { gate.arrivals == 2 }
        XCTAssertEqual(coordinator.phase, .verifying(release))
        XCTAssertNil(coordinator.downloadProgress)

        gate.open()
        await waitUntil { gate.arrivals == 3 }
        XCTAssertEqual(coordinator.phase, .preparing(release))
        XCTAssertNil(coordinator.downloadProgress)
        XCTAssertTrue(coordinator.isBusy)
        XCTAssertFalse(coordinator.canCheck)
        XCTAssertFalse(coordinator.canUpdate)
        XCTAssertEqual(coordinator.primaryActionTitle, "正在准备…")

        gate.open()
        await waitUntil { coordinator.phase == .ready(release, automatic: true) }
        XCTAssertFalse(coordinator.isBusy)
        XCTAssertEqual(installer.prepareCalls, 0, "就绪但未点安装/未退出，不能自己去装")
    }

    /// 准备阶段（挂载/拷贝/验签）失败：保留原因，能重试；重试成功后进入安装。
    func testPreparingFailureKeepsMessageAndRetrySucceeds() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let gate = StepGate()
        let staged = makeStaged(release, root: root)
        let stager = ScriptedStager { call, release, onStage, progress in
            onStage(.downloading)
            progress(release.asset.size, release.asset.size)
            onStage(.verifying)
            onStage(.preparing)
            if call == 1 {
                await gate.wait()
                throw AppUpdateError.staging("验签失败：签名无效")
            }
            return staged
        }
        let (coordinator, installer) = makeCoordinator(auto: false, feed: feed, stager: stager)
        defer { gate.open() }

        await coordinator.check()
        coordinator.installNow()
        await waitUntil { gate.arrivals == 1 }
        XCTAssertEqual(coordinator.phase, .preparing(release))
        XCTAssertEqual(coordinator.primaryActionTitle, "正在准备…")

        gate.open()
        await waitUntil {
            if case .failed = coordinator.phase { return true }
            return false
        }
        guard case .failed(let failure) = coordinator.phase else {
            return XCTFail("准备阶段失败应落到 failed，实际 \(coordinator.phase)")
        }
        XCTAssertEqual(failure.release, release)
        XCTAssertTrue(failure.message.contains("验签失败"), failure.message)
        XCTAssertFalse(coordinator.isBusy, "失败后不能把界面卡在忙态")
        XCTAssertTrue(coordinator.canUpdate, "失败后要能重试")
        XCTAssertEqual(coordinator.primaryActionTitle, "重试")
        XCTAssertNil(coordinator.downloadProgress)

        coordinator.savePendingEdits = { true }
        coordinator.requestTermination = {}
        coordinator.installNow()
        await waitUntil { coordinator.isInstalling }
        XCTAssertEqual(stager.calls, 2, "重试要重新下载并走完阶段")
        XCTAssertEqual(installer.launchCalls, 1)
    }

    /// 准备阶段关掉自动更新：取消下载，状态回到发现新版本，不留失败文案。
    func testCancellingDuringPreparingFallsBackToAvailable() async {
        let release = makeRelease()
        let feed = StubFeed(result: .success(release))
        let gate = StepGate()
        let staged = makeStaged(release, root: root)
        let stager = ScriptedStager { _, release, onStage, progress in
            onStage(.downloading)
            progress(release.asset.size, release.asset.size)
            onStage(.verifying)
            onStage(.preparing)
            await gate.wait()
            if Task.isCancelled { throw AppUpdateError.cancelled }
            return staged
        }
        let (coordinator, installer) = makeCoordinator(auto: true, feed: feed, stager: stager)
        defer { gate.open() }

        await coordinator.check()
        await waitUntil { gate.arrivals == 1 }
        XCTAssertEqual(coordinator.phase, .preparing(release))
        XCTAssertTrue(coordinator.isBusy)

        coordinator.setAutoUpdateEnabled(false)
        XCTAssertEqual(coordinator.phase, .available(release), "取消后回到待下载，不保留进度")
        XCTAssertFalse(coordinator.isBusy)
        XCTAssertTrue(coordinator.canUpdate)
        XCTAssertEqual(coordinator.primaryActionTitle, "下载并更新")

        gate.open()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(coordinator.phase, .available(release), "被取消的旧任务醒来后不能覆盖状态")
        XCTAssertFalse(coordinator.isBusy)
        XCTAssertEqual(stager.discarded, [])
        XCTAssertEqual(installer.prepareCalls, 0)
    }
}

// MARK: - App 夹具

/// 造一个最小但完整的 `.app`：Info.plist + 可执行文件。
/// 安装链路读的是这几项，变体（错版本、错 bundle id、签名）都在调用处改。
private func writeFixtureApp(
    at url: URL,
    version: String,
    bundleID: String = AppUpdateChannel.bundleID,
    executableName: String = "Silvics"
) throws {
    let contents = url.appendingPathComponent("Contents", isDirectory: true)
    let macos = contents.appendingPathComponent("MacOS", isDirectory: true)
    try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
    let plist: [String: Any] = [
        "CFBundleIdentifier": bundleID,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": version.replacingOccurrences(of: ".", with: ""),
        "CFBundleExecutable": executableName,
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contents.appendingPathComponent("Info.plist"))
    let executable = macos.appendingPathComponent(executableName)
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
}

/// ad-hoc 签名夹具，让 `codesign --verify --strict` 能过（模拟发布包只有完整性证明）。
@discardableResult
private func adHocSign(_ url: URL) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    process.arguments = ["--force", "--sign", "-", url.path]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

// MARK: - 暂存与校验

final class AppUpdateStagerTests: XCTestCase {

    private final class StubExtractor: AppUpdateDiskImageExtracting {
        private(set) var calls = 0
        var version = "0.18.0"
        var bundleID = AppUpdateChannel.bundleID

        func extractApp(from diskImage: URL, to destination: URL) throws -> URL {
            calls += 1
            let app = destination.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
            try writeFixtureApp(at: app, version: version, bundleID: bundleID)
            return app
        }
    }

    /// 记录包体检查发生在哪个线程：hdiutil / ditto / codesign 都是同步子进程，
    /// 校验必须留在后台队列上，不能回主队列。
    private final class RecordingInspector: AppUpdateBundleInspecting {
        var bundle: AppUpdateBundle?
        var error: Error?
        private(set) var inspected: [URL] = []
        private(set) var ranOffMainThread = false

        func inspect(_ appURL: URL) throws -> AppUpdateBundle {
            inspected.append(appURL)
            ranOffMainThread = !Thread.isMainThread
            if let error { throw error }
            guard let bundle else { throw AppUpdateError.install("夹具没有配置 bundle") }
            return bundle
        }
    }

    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-update-stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func makeStager(
        data: Data,
        release: AppUpdateRelease,
        status: Int = 200,
        extractor: StubExtractor = StubExtractor(),
        inspector: RecordingInspector
    ) -> AppUpdateStager {
        AppUpdateStager(
            transport: { _ in (data, httpResponse(status, url: release.asset.downloadURL)) },
            extractor: extractor,
            inspector: inspector,
            workspaceRoot: root
        )
    }

    private func matchingInspector(_ release: AppUpdateRelease) -> RecordingInspector {
        let inspector = RecordingInspector()
        inspector.bundle = AppUpdateBundle(
            bundleID: AppUpdateChannel.bundleID,
            version: release.version,
            build: "1",
            executableName: "Silvics"
        )
        return inspector
    }

    private func leftovers() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    }

    func testStagesVerifiedData() async throws {
        let data = Data("payload".utf8)
        let sha = AppUpdateChecksum.sha256Hex(data)
        let release = makeRelease(sha: sha, size: Int64(data.count))
        let extractor = StubExtractor()
        let inspector = matchingInspector(release)
        let stager = makeStager(data: data, release: release, extractor: extractor, inspector: inspector)

        let staged = try await stager.stage(release, onStage: { _ in }) { _, _ in }

        XCTAssertEqual(extractor.calls, 1)
        XCTAssertEqual(
            inspector.inspected.map(\.standardizedFileURL.path),
            [staged.appURL.standardizedFileURL.path],
            "取包之后立刻验一次身份，不留到退出时才验"
        )
        XCTAssertTrue(inspector.ranOffMainThread, "包体校验不能在主队列上做")
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.appURL.path))
        XCTAssertEqual(staged.release, release)
        XCTAssertTrue(staged.matches(release))
        XCTAssertTrue(staged.workspace.lastPathComponent.hasPrefix("stage-"))
        XCTAssertEqual(
            staged.workspace.deletingLastPathComponent().standardizedFileURL.path,
            root.standardizedFileURL.path
        )
    }

    func testReportsDownloadingVerifyingPreparingInOrder() async throws {
        let data = Data("payload".utf8)
        let sha = AppUpdateChecksum.sha256Hex(data)
        let release = makeRelease(sha: sha, size: Int64(data.count))
        let extractor = StubExtractor()
        let inspector = matchingInspector(release)
        let stager = makeStager(data: data, release: release, extractor: extractor, inspector: inspector)

        var stages: [AppUpdateStagingStage] = []
        var progress: [(Int64, Int64)] = []
        _ = try await stager.stage(
            release,
            onStage: { stages.append($0) },
            progress: { progress.append(($0, $1)) }
        )

        XCTAssertEqual(stages, [.downloading, .verifying, .preparing], "下载→校验→准备三段都要报")
        XCTAssertEqual(progress.first?.0, 0)
        XCTAssertEqual(progress.last?.0, release.asset.size, "下载结束要报满 100%")
        XCTAssertEqual(progress.last?.1, release.asset.size)
    }

    func testRejectsStagedAppWithWrongVersion() async {
        let data = Data("payload".utf8)
        let sha = AppUpdateChecksum.sha256Hex(data)
        let release = makeRelease(version: "0.18.0", sha: sha, size: Int64(data.count))
        let inspector = RecordingInspector()
        inspector.bundle = AppUpdateBundle(
            bundleID: AppUpdateChannel.bundleID,
            version: AppUpdateVersion("0.17.9")!,
            build: "1",
            executableName: "Silvics"
        )
        let stager = makeStager(data: data, release: release, inspector: inspector)

        do {
            _ = try await stager.stage(release, onStage: { _ in }) { _, _ in }
            XCTFail("版本不对的包必须在暂存阶段就被拒")
        } catch {
            guard case AppUpdateError.staging(let message) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(message.contains("版本"), message)
        }
        XCTAssertTrue(leftovers().isEmpty, "失败后不能留下暂存目录：\(leftovers())")
    }

    func testRejectsStagedAppWithWrongBundleID() async {
        let data = Data("payload".utf8)
        let sha = AppUpdateChecksum.sha256Hex(data)
        let release = makeRelease(sha: sha, size: Int64(data.count))
        let inspector = RecordingInspector()
        inspector.bundle = AppUpdateBundle(
            bundleID: "com.example.other",
            version: release.version,
            build: "1",
            executableName: "Silvics"
        )
        let stager = makeStager(data: data, release: release, inspector: inspector)

        do {
            _ = try await stager.stage(release, onStage: { _ in }) { _, _ in }
            XCTFail("bundle id 不对的包必须在暂存阶段就被拒")
        } catch {
            guard case AppUpdateError.staging(let message) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(message.contains("bundle id"), message)
        }
        XCTAssertTrue(leftovers().isEmpty, "失败后不能留下暂存目录：\(leftovers())")
    }

    func testRejectsStagedAppWithoutExecutable() async {
        let data = Data("payload".utf8)
        let sha = AppUpdateChecksum.sha256Hex(data)
        let release = makeRelease(sha: sha, size: Int64(data.count))
        let inspector = RecordingInspector()
        inspector.bundle = AppUpdateBundle(
            bundleID: AppUpdateChannel.bundleID,
            version: release.version,
            build: "1",
            executableName: "Missing"
        )
        let stager = makeStager(data: data, release: release, inspector: inspector)

        do {
            _ = try await stager.stage(release, onStage: { _ in }) { _, _ in }
            XCTFail("没有可执行文件的包不能算就绪")
        } catch {
            guard case AppUpdateError.staging(let message) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(message.contains("可执行文件"), message)
        }
    }

    func testChecksumMismatchLeavesNoStagedApp() async {
        let data = Data("tampered".utf8)
        let release = makeRelease(size: Int64(data.count))
        let extractor = StubExtractor()
        let stager = makeStager(
            data: data,
            release: release,
            extractor: extractor,
            inspector: matchingInspector(release)
        )

        do {
            _ = try await stager.stage(release, onStage: { _ in }) { _, _ in }
            XCTFail("sha256 不符必须失败")
        } catch {
            guard case AppUpdateError.checksumMismatch = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(extractor.calls, 0)
        XCTAssertTrue(leftovers().isEmpty, "失败后不能留下暂存目录：\(leftovers())")
    }

    func testDiscardRemovesOnlyItsOwnStageDirectory() throws {
        let release = makeRelease()
        let stage = root.appendingPathComponent("stage-fixture", isDirectory: true)
        let keep = root.appendingPathComponent("keep", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
        let stager = AppUpdateStager(workspaceRoot: root)

        stager.discard(AppUpdateStaged(release: release, appURL: stage, workspace: stage))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))

        stager.discard(AppUpdateStaged(release: release, appURL: keep, workspace: keep))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path), "不叫 stage-* 的目录不许碰")

        let outside = root.deletingLastPathComponent()
        stager.discard(AppUpdateStaged(release: release, appURL: outside, workspace: outside))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testProcessToolsDrainLargeOutputPromptly() throws {
        let started = Date()
        let result = try AppUpdateProcessTools().run(
            "/bin/ps", ["-ww", "-Ao", "pid=,command="], timeout: 5
        )
        XCTAssertEqual(result.status, 0)
        XCTAssertFalse(result.raw.isEmpty)
        XCTAssertLessThan(
            Date().timeIntervalSince(started), 2,
            "ps 输出超过管道容量时也必须边跑边读，不能等退出再读"
        )
    }

    func testHTTPFailureIsReported() async {
        let data = Data("oops".utf8)
        let release = makeRelease(size: Int64(data.count))
        let stager = makeStager(
            data: data,
            release: release,
            status: 500,
            inspector: matchingInspector(release)
        )
        do {
            _ = try await stager.stage(release, onStage: { _ in }) { _, _ in }
            XCTFail("HTTP 500 必须失败")
        } catch {
            guard case AppUpdateError.http(500, _) = error else { return XCTFail("\(error)") }
        }
    }
}

// MARK: - 安装与回滚

final class AppUpdateInstallerTests: XCTestCase {

    private final class FixtureInspector: AppUpdateBundleInspecting {
        var failure: ((URL) -> Error?)?

        func inspect(_ appURL: URL) throws -> AppUpdateBundle {
            if let failure, let error = failure(appURL) { throw error }
            let plist = appURL.appendingPathComponent("Contents/Info.plist")
            let data = try Data(contentsOf: plist)
            let object = try PropertyListSerialization.propertyList(from: data, format: nil)
            guard let info = object as? [String: Any],
                  let bundleID = info["CFBundleIdentifier"] as? String,
                  let version = AppUpdateVersion(info["CFBundleShortVersionString"] as? String ?? "")
            else {
                throw AppUpdateError.install("fixture plist 不合法")
            }
            return AppUpdateBundle(
                bundleID: bundleID,
                version: version,
                build: info["CFBundleVersion"] as? String ?? "1",
                executableName: info["CFBundleExecutable"] as? String ?? "Silvics"
            )
        }
    }

    private final class StubProcesses: AppUpdateProcessListing {
        var paths: [Int32: String]? = [:]
        func executablePaths() -> [Int32: String]? { paths }
    }

    /// 记录真正执行了哪些命令，其余照旧交给系统工具。
    private final class RecordingTools: AppUpdateToolRunning {
        struct Call: Equatable {
            let tool: String
            let arguments: [String]
        }

        private let base = AppUpdateProcessTools()
        private(set) var calls: [Call] = []

        func run(
            _ tool: String,
            _ arguments: [String],
            timeout: TimeInterval
        ) throws -> AppUpdateProcessTools.Output {
            calls.append(Call(tool: tool, arguments: arguments))
            return try base.run(tool, arguments, timeout: timeout)
        }
    }

    private var root: URL!
    private var updatesRoot: URL!
    private var installRoot: URL!
    private var target: URL!
    private let processes = StubProcesses()

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-update-install-\(UUID().uuidString)", isDirectory: true)
        updatesRoot = root.appendingPathComponent("Updates", isDirectory: true)
        installRoot = root.appendingPathComponent("Applications", isDirectory: true)
        target = installRoot.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
        try FileManager.default.createDirectory(at: updatesRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: installRoot, withIntermediateDirectories: true)
        try writeFixtureApp(at: target, version: "0.17.9")
        processes.paths = [:]
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func makeInstaller(
        inspector: AppUpdateBundleInspecting = FixtureInspector(),
        userID: uid_t = 501,
        targetURL: URL? = nil
    ) -> AppUpdateInstaller {
        AppUpdateInstaller(
            installRoot: installRoot,
            targetAppURL: targetURL ?? target,
            updatesRoot: updatesRoot,
            fileManager: .default,
            inspector: inspector,
            processes: processes,
            effectiveUserID: { userID },
            currentProcessID: { 42 }
        )
    }

    /// 暂存包一律落在 `updatesRoot/stage-*/Silvics.app`，和真实 stager 造的形状一致。
    @discardableResult
    private func makeStagedApp(version: String, workspace: String = "stage-fixture") throws -> AppUpdateStaged {
        let directory = updatesRoot.appendingPathComponent(workspace, isDirectory: true)
        let app = directory.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
        try writeFixtureApp(at: app, version: version)
        return AppUpdateStaged(release: makeRelease(version: version), appURL: app, workspace: directory)
    }

    private func version(at url: URL) throws -> String {
        let data = try Data(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        let object = try PropertyListSerialization.propertyList(from: data, format: nil)
        return (object as? [String: Any])?["CFBundleShortVersionString"] as? String ?? ""
    }

    private func installRootNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: installRoot.path)) ?? []).sorted()
    }

    private func assertNoTemporaryCopyLeft(_ message: String = "") {
        let leftovers = installRootNames().filter { $0.hasPrefix(AppUpdateInstaller.newCopyPrefix) }
        XCTAssertTrue(leftovers.isEmpty, "临时拷贝没有收尾：\(leftovers) \(message)")
    }

    // MARK: 目标与环境

    func testPrepareRejectsNonApplicationsTarget() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let elsewhere = root.appendingPathComponent("Elsewhere/Silvics.app", isDirectory: true)
        try writeFixtureApp(at: elsewhere, version: "0.17.9")
        let installer = makeInstaller(targetURL: elsewhere)
        XCTAssertThrowsError(try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.unsupportedEnvironment = error else { return XCTFail("\(error)") }
        }
    }

    /// 改过名的副本（`/Applications/Silvics 2.app`）也不接管：替换目标只有那一个确切路径。
    func testPrepareRejectsRenamedCopy() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let renamed = installRoot.appendingPathComponent("Silvics 2.app", isDirectory: true)
        try writeFixtureApp(at: renamed, version: "0.17.9")
        let installer = makeInstaller(targetURL: renamed)
        XCTAssertThrowsError(try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.unsupportedEnvironment = error else { return XCTFail("\(error)") }
        }
    }

    func testPrepareRejectsRootAndWrongBundleID() throws {
        let staged = try makeStagedApp(version: "0.18.0")

        XCTAssertThrowsError(try makeInstaller(userID: 0).prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.unsupportedEnvironment = error else { return XCTFail("\(error)") }
        }

        try FileManager.default.removeItem(at: target)
        try writeFixtureApp(at: target, version: "0.17.9", bundleID: "com.example.other")
        XCTAssertThrowsError(try makeInstaller().prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.unsupportedEnvironment = error else { return XCTFail("\(error)") }
        }
    }

    func testPrepareRejectsStagedVersionMismatch() throws {
        let staged = try makeStagedApp(version: "0.17.9")
        let release = makeRelease(version: "0.18.0")
        XCTAssertThrowsError(try makeInstaller().prepareInstall(
            staged: staged,
            release: release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.install = error else { return XCTFail("\(error)") }
        }
    }

    func testPrepareRejectsStagedAppOutsideUpdatesRoot() throws {
        let outside = root.appendingPathComponent("Downloads/stage-x/Silvics.app", isDirectory: true)
        try writeFixtureApp(at: outside, version: "0.18.0")
        let release = makeRelease(version: "0.18.0")
        let staged = AppUpdateStaged(
            release: release,
            appURL: outside,
            workspace: outside.deletingLastPathComponent()
        )
        XCTAssertThrowsError(try makeInstaller().prepareInstall(
            staged: staged,
            release: release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.install = error else { return XCTFail("\(error)") }
        }
    }

    func testOtherRunningInstanceBlocksPrepare() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        processes.paths = [777: target.appendingPathComponent("Contents/MacOS/Silvics").path]
        XCTAssertThrowsError(try makeInstaller().prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.unsupportedEnvironment = error else { return XCTFail("\(error)") }
        }
    }

    /// 读不到进程表就不装：看不到别的实例等于不知道，不知道就不动目标。
    func testUnreadableProcessListFailsClosed() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        processes.paths = nil
        XCTAssertThrowsError(try makeInstaller().prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.unsupportedEnvironment = error else { return XCTFail("\(error)") }
        }
    }

    /// 进程表按可执行文件全路径比对：路径里带空格不会被拆错。
    func testOtherRunningInstanceMatchToleratesSpacesInPath() throws {
        let spaced = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics update spaced \(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: spaced) }
        let applications = spaced.appendingPathComponent("Applications", isDirectory: true)
        let updates = spaced.appendingPathComponent("Updates", isDirectory: true)
        let spacedTarget = applications.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: updates, withIntermediateDirectories: true)
        try writeFixtureApp(at: spacedTarget, version: "0.17.9")
        let workspace = updates.appendingPathComponent("stage-spaced", isDirectory: true)
        let stagedApp = workspace.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
        try writeFixtureApp(at: stagedApp, version: "0.18.0")

        let localProcesses = StubProcesses()
        localProcesses.paths = [778: spacedTarget.appendingPathComponent("Contents/MacOS/Silvics").path]
        let installer = AppUpdateInstaller(
            installRoot: applications,
            targetAppURL: spacedTarget,
            updatesRoot: updates,
            inspector: FixtureInspector(),
            processes: localProcesses,
            effectiveUserID: { 501 },
            currentProcessID: { 42 }
        )
        let release = makeRelease(version: "0.18.0")
        XCTAssertThrowsError(try installer.prepareInstall(
            staged: AppUpdateStaged(release: release, appURL: stagedApp, workspace: workspace),
            release: release,
            relaunch: true
        )) { error in
            guard case AppUpdateError.unsupportedEnvironment(let message) = error else {
                return XCTFail("\(error)")
            }
            XCTAssertTrue(message.contains("778"), message)
        }
    }

    // MARK: 替换

    func testApplyReplacesTargetAndKeepsRecoveryBackup() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        try installer.apply(plan)

        XCTAssertEqual(try version(at: target), "0.18.0")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: plan.backupAppPath),
            "恢复备份要留到新版本真的起来一次，安装那一刻还不能删"
        )
        XCTAssertEqual(try version(at: URL(fileURLWithPath: plan.backupAppPath)), "0.17.9")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: plan.workspacePath),
            "暂存目录装完就清掉"
        )
        assertNoTemporaryCopyLeft()
    }

    func testApplyRollsBackWhenNewTargetFailsVerification() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let inspector = FixtureInspector()
        inspector.failure = { url in
            guard url.standardizedFileURL.path == self.target.standardizedFileURL.path,
                  (try? self.version(at: url)) == "0.18.0"
            else { return nil }
            return AppUpdateError.install("模拟替换后校验失败")
        }
        let installer = makeInstaller(inspector: inspector)
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )

        XCTAssertThrowsError(try installer.apply(plan))
        XCTAssertEqual(try version(at: target), "0.17.9", "失败后必须恢复旧版本")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.backupAppPath))
        assertNoTemporaryCopyLeft()
    }

    func testApplyDoesNotDowngradeAlreadyNewerTarget() throws {
        try FileManager.default.removeItem(at: target)
        try writeFixtureApp(at: target, version: "0.19.0")
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        try installer.apply(plan)

        XCTAssertEqual(try version(at: target), "0.19.0", "不能降级")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.backupAppPath))
        assertNoTemporaryCopyLeft()
    }

    /// 计划 JSON 是可变的：每一项路径都必须按已知根重新推导，对不上就整体拒绝。
    /// 尤其是 `workspacePath` / `backupAppPath`——后面要递归删它们。
    func testApplyRejectsPlanPathsOutsideKnownRoots() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        let good = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )

        let watched = root.appendingPathComponent("watched", isDirectory: true)
        try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: watched.appendingPathComponent("keep.txt"))

        let mutations: [(String, (inout AppUpdateInstallPlan) -> Void)] = [
            ("workspacePath", { $0.workspacePath = watched.path }),
            ("logPath", { $0.logPath = watched.appendingPathComponent("install.log").path }),
            ("backupAppPath", { $0.backupAppPath = watched.appendingPathComponent(".Silvics-backup-x.app").path }),
            ("stagedAppPath", { $0.stagedAppPath = watched.appendingPathComponent(AppUpdateChannel.appName).path }),
            ("targetAppPath", { $0.targetAppPath = watched.appendingPathComponent(AppUpdateChannel.appName).path }),
        ]
        for (name, mutate) in mutations {
            var plan = good
            mutate(&plan)
            XCTAssertThrowsError(try installer.apply(plan), name) { error in
                guard case AppUpdateError.install = error else { return XCTFail("\(name): \(error)") }
            }
            XCTAssertEqual(
                try? Data(contentsOf: watched.appendingPathComponent("keep.txt")),
                Data("keep".utf8),
                "\(name)：不许删计划里写的目录"
            )
            XCTAssertEqual(try version(at: target), "0.17.9", name)
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: staged.appURL.path),
                "\(name)：暂存包不该被删"
            )
        }
    }

    func testApplyRejectsPlanFileOutsideStagingWorkspace() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        let foreign = root.appendingPathComponent("install-plan.json")
        try JSONEncoder().encode(plan).write(to: foreign)

        XCTAssertThrowsError(try installer.apply(plan, planURL: foreign)) { error in
            guard case AppUpdateError.install = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try version(at: target), "0.17.9")
    }

    /// 计划写完之后旧 App 才退出：这一段时间里可能又开了一份，替换前必须重查。
    func testApplyRechecksRunningInstanceBeforeReplacement() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        processes.paths = [777: target.appendingPathComponent("Contents/MacOS/Silvics").path]

        XCTAssertThrowsError(try installer.apply(plan)) { error in
            guard case AppUpdateError.unsupportedEnvironment = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try version(at: target), "0.17.9")
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.backupAppPath))
        assertNoTemporaryCopyLeft()
    }

    func testApplyRechecksTargetSymlinkBeforeReplacement() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        let movedAway = root.appendingPathComponent("moved-away.app", isDirectory: true)
        try FileManager.default.moveItem(at: target, to: movedAway)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: movedAway)

        XCTAssertThrowsError(try installer.apply(plan)) { error in
            guard case AppUpdateError.unsupportedEnvironment = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try version(at: movedAway), "0.17.9", "符号链接目标不能被替换")
        assertNoTemporaryCopyLeft()
    }

    func testApplyRejectsExistingBackupPath() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        try FileManager.default.createDirectory(
            at: URL(fileURLWithPath: plan.backupAppPath),
            withIntermediateDirectories: true
        )

        XCTAssertThrowsError(try installer.apply(plan))
        XCTAssertEqual(try version(at: target), "0.17.9")
        assertNoTemporaryCopyLeft()
    }

    // MARK: 重启验收后清备份

    func testRecoveryBackupsAreRemovedOnlyWhenTheNewAppRuns() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        try installer.apply(plan)
        XCTAssertTrue(FileManager.default.fileExists(atPath: plan.backupAppPath))

        let unrelated = installRoot.appendingPathComponent("Notes.app", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        let lookalike = installRoot.appendingPathComponent(".Silvics-backup-not-app.txt")
        try Data("keep".utf8).write(to: lookalike)

        // 新版本起来了：这时才轮到备份退场。
        let removed = AppUpdateInstaller.removeSettledRecoveryBackups(around: target)
        XCTAssertEqual(removed.map(\.lastPathComponent), [URL(fileURLWithPath: plan.backupAppPath).lastPathComponent])
        XCTAssertFalse(FileManager.default.fileExists(atPath: plan.backupAppPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path), "无关目录一个都不能删")
        XCTAssertTrue(FileManager.default.fileExists(atPath: lookalike.path))
    }

    // MARK: 真实交接

    /// 安装计划走一遍真实通道：写 JSON → 命令行解析 → codesign 校验 → ditto → 原子交换。
    /// 全部在临时根里跑，不碰 `/Applications`，也不执行任何下载来的代码。
    func testApplyFromCommandLineHandoffWithSignedFixture() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        XCTAssertEqual(try adHocSign(staged.appURL), 0, "夹具签名失败，签名通道就验不到了")
        XCTAssertEqual(try adHocSign(target), 0)

        let installer = makeInstaller(inspector: AppUpdateBundleInspector())
        let plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        let planPath = staged.workspace
            .appendingPathComponent(AppUpdateInstaller.planName)
            .path
        XCTAssertEqual(
            AppUpdateInstaller.applyPlanPath(from: ["Silvics", "--apply-update", planPath]),
            planPath,
            "命令行入口要能取出带空格的路径"
        )

        let code = AppUpdateInstaller.applyFromCommandLine(planPath: planPath, installer: installer)

        XCTAssertEqual(code, 0, "真实交接必须走通")
        XCTAssertEqual(try version(at: target), "0.18.0")
        XCTAssertEqual(try version(at: URL(fileURLWithPath: plan.backupAppPath)), "0.17.9")
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.workspace.path), "暂存目录要清掉")
        assertNoTemporaryCopyLeft()
    }

    func testApplyFromCommandLineRejectsForeignPlanWithoutWritingThere() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()
        var plan = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        plan.workspacePath = root.path

        let foreign = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        let planURL = foreign.appendingPathComponent(AppUpdateInstaller.planName)
        try JSONEncoder().encode(plan).write(to: planURL)

        let code = AppUpdateInstaller.applyFromCommandLine(planPath: planURL.path, installer: installer)

        XCTAssertEqual(code, 1)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: foreign.path),
            "命令行给的目录不能被递归删"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: foreign.appendingPathComponent(AppUpdateInstaller.logName).path),
            "不认识的目录里也不许写日志"
        )
        XCTAssertEqual(try version(at: target), "0.17.9")
    }

    /// 重新启动走 `open -n <目标>`，目标路径只当一个参数传：带空格也不会被拆开。
    func testApplyRelaunchOpensExactTargetPathWithSpaces() throws {
        let spaced = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics update relaunch \(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: spaced) }
        let applications = spaced.appendingPathComponent("Applications", isDirectory: true)
        let updates = spaced.appendingPathComponent("Updates", isDirectory: true)
        let spacedTarget = applications.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: updates, withIntermediateDirectories: true)
        try writeFixtureApp(at: spacedTarget, version: "0.17.9")
        let workspace = updates.appendingPathComponent("stage-relaunch", isDirectory: true)
        let stagedApp = workspace.appendingPathComponent(AppUpdateChannel.appName, isDirectory: true)
        try writeFixtureApp(at: stagedApp, version: "0.18.0")

        let recorder = RecordingTools()
        let installer = AppUpdateInstaller(
            installRoot: applications,
            targetAppURL: spacedTarget,
            updatesRoot: updates,
            inspector: FixtureInspector(),
            tools: recorder,
            processes: StubProcesses(),
            effectiveUserID: { 501 },
            currentProcessID: { 42 }
        )
        let release = makeRelease(version: "0.18.0")
        let plan = try installer.prepareInstall(
            staged: AppUpdateStaged(release: release, appURL: stagedApp, workspace: workspace),
            release: release,
            relaunch: true
        )
        try installer.apply(plan)

        XCTAssertEqual(try version(at: spacedTarget), "0.18.0")
        let openCall = recorder.calls.first { $0.tool == "/usr/bin/open" }
        XCTAssertEqual(openCall?.arguments, ["-n", spacedTarget.path], "路径带空格也只能是一个参数")
        XCTAssertEqual(
            recorder.calls.first { $0.tool == "/usr/bin/ditto" }?.arguments.count,
            2,
            "ditto 的源与目标各自是一个参数"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: plan.backupAppPath),
            "重启那一刻还不删恢复备份，等新版本真的起来"
        )
    }

    func testPrepareInstallCompletesPromptly() throws {
        let staged = try makeStagedApp(version: "0.18.0")
        let installer = makeInstaller()

        let started = Date()
        _ = try installer.prepareInstall(
            staged: staged,
            release: staged.release,
            relaunch: false
        )
        XCTAssertLessThan(
            Date().timeIntervalSince(started), 2,
            "准备安装只该读 plist 与进程表，撞 120 秒超时说明哪里在同步等"
        )
    }

    func testApplyPlanArgumentParsing() {
        XCTAssertEqual(
            AppUpdateInstaller.applyPlanPath(from: ["Silvics", "--apply-update", "/tmp/plan.json"]),
            "/tmp/plan.json"
        )
        XCTAssertNil(AppUpdateInstaller.applyPlanPath(from: ["Silvics"]))
        XCTAssertNil(AppUpdateInstaller.applyPlanPath(from: ["Silvics", "--apply-update"]))
    }
}

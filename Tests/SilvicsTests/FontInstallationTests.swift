import XCTest
@testable import Silvics

/// 字体安装的 Swift 侧：命令构造、状态机、可用性刷新。
///
/// 进程全部注入 `StubFontRunner`，一个用例都不联网也不写 `~/Library/Fonts`：
/// 下载路径的真实行为由 `FontInstallScriptTests` 用 file:// 夹具覆盖。
@MainActor
final class FontInstallationTests: XCTestCase {

    override func tearDown() {
        Theme.setInstalledFonts([:])
        super.tearDown()
    }

    // MARK: - 命令构造

    private let script = URL(fileURLWithPath: "/repo/scripts/install-fonts.sh")
    private let destination = URL(fileURLWithPath: "/tmp/silvics-fonts")

    func testCheckCommandUsesSystemBashAndKeepsInheritedEnvironment() {
        let command = FontInstallCommand.make(
            action: .check,
            script: script,
            destination: destination,
            baseEnvironment: ["HOME": "/Users/someone", "HTTPS_PROXY": "http://127.0.0.1:7890"]
        )

        XCTAssertEqual(command.executable.path, "/bin/bash", "不依赖用户默认 shell")
        XCTAssertEqual(command.arguments, [
            "/repo/scripts/install-fonts.sh", "--check", "--json", "--dest", "/tmp/silvics-fonts",
        ])
        XCTAssertEqual(command.environment["PATH"], "/usr/bin:/bin", "PATH 只留系统目录")
        XCTAssertEqual(command.environment["HOME"], "/Users/someone")
        XCTAssertEqual(command.environment["HTTPS_PROXY"], "http://127.0.0.1:7890",
                       "代理变量原样带进子进程，不在代码里写死")
    }

    func testWenKaiCommandUsesDownloadAction() {
        let command = FontInstallCommand.make(
            action: .downloadWenKai,
            script: script,
            destination: destination,
            baseEnvironment: [:]
        )
        XCTAssertEqual(command.arguments, [
            "/repo/scripts/install-fonts.sh", "--wenkai", "--json", "--dest", "/tmp/silvics-fonts",
        ])
    }

    func testFileCommandPassesSelectedPath() {
        let command = FontInstallCommand.make(
            action: .installFile("/Users/someone/下载/HYKongShanKai.ttf"),
            script: script,
            destination: destination,
            baseEnvironment: [:]
        )
        XCTAssertEqual(command.arguments, [
            "/repo/scripts/install-fonts.sh",
            "--from", "/Users/someone/下载/HYKongShanKai.ttf",
            "--json", "--dest", "/tmp/silvics-fonts",
        ])
    }

    func testScriptResolverFindsBundledOrRepositoryCopy() throws {
        let url = try XCTUnwrap(FontInstallScript.resolve(), "脚本必须能找到：Bundle 资源或仓库路径")
        XCTAssertEqual(url.lastPathComponent, "install-fonts.sh")
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: url.path), url.path)
    }

    func testFontBookAndHanyiLinks() throws {
        let fontBook = try XCTUnwrap(FontInstallLinks.fontBookApplication())
        XCTAssertEqual(fontBook.lastPathComponent, "Font Book.app")
        XCTAssertEqual(FontInstallLinks.hanyiProductPage.host, "www.hanyi.com.cn")
        XCTAssertTrue(FontInstallLinks.hanyiProductPage.absoluteString.contains("id=9024"))
    }

    // MARK: - 报告解析

    func testReportDecodesScriptJSONAndCollectsInstalledPaths() throws {
        let report = try XCTUnwrap(FontInstallReport.decode(Self.wenKaiInstalledJSON))
        XCTAssertTrue(report.ok)
        XCTAssertEqual(report.action, "check")
        XCTAssertEqual(report.dest, "/tmp/silvics-fonts")
        XCTAssertFalse(report.allInstalled)
        XCTAssertEqual(report.family("wenKai")?.postscript, "LXGWWenKai-Regular")
        XCTAssertEqual(report.family("kongshanKai")?.installed, false)
        XCTAssertEqual(report.installedPaths.map(\.path), ["/tmp/silvics-fonts/LXGWWenKai-Regular.ttf"])
    }

    func testReportToleratesNonJSONOutput() {
        XCTAssertNil(FontInstallReport.decode("bash: /bin/bash: No such file or directory"))
    }

    // MARK: - 状态机

    func testCheckStoresReportWithoutNotifyingOnFirstRun() async {
        let runner = StubFontRunner(results: [.ok(Self.wenKaiInstalledJSON)])
        let registrar = RecordingRegistrar()
        var notifications = 0
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { registrar.record($0) }
        )
        installer.onAvailabilityChange = { notifications += 1 }

        await installer.check()

        XCTAssertEqual(installer.phase, .idle)
        XCTAssertTrue(installer.isInstalled(.wenKai))
        XCTAssertFalse(installer.isInstalled(.kongshanKai))
        XCTAssertEqual(registrar.paths, ["/tmp/silvics-fonts/LXGWWenKai-Regular.ttf"],
                       "检查发现已装的字体也要注册进进程（临时安装目录靠这一步才生效）")
        XCTAssertEqual(notifications, 0, "第一次检查只记基线，不让编辑区白重排")
        XCTAssertEqual(runner.commands.first?.arguments.first, script.path)
    }

    func testSuccessfulInstallRegistersFontAndNotifiesAvailability() async {
        let runner = StubFontRunner(results: [
            .ok(Self.missingJSON),
            .ok(Self.wenKaiInstalledJSON),
        ])
        let registrar = RecordingRegistrar()
        var notifications = 0
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { registrar.record($0) }
        )
        installer.onAvailabilityChange = { notifications += 1 }

        await installer.check()
        let installed = await installer.installWenKai()

        XCTAssertTrue(installed)
        XCTAssertEqual(installer.phase, .succeeded("已安装 霞鹜文楷（LXGWWenKai-Regular）"))
        XCTAssertEqual(runner.commands.last?.arguments[1], "--wenkai")
        XCTAssertEqual(registrar.paths.last, "/tmp/silvics-fonts/LXGWWenKai-Regular.ttf")
        XCTAssertEqual(notifications, 1, "装完必须通知界面刷新字体")
        XCTAssertTrue(installer.isInstalled(.wenKai))
    }

    func testInstallFailureCarriesStderrIntoMessage() async {
        let runner = StubFontRunner(results: [
            .failed(status: 1, stdout: "", stderr: "错误：下载失败：HTTP 404。检查网络或代理环境变量。"),
        ])
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { _ in }
        )

        let installed = await installer.installWenKai()

        XCTAssertFalse(installed)
        guard case .failed(let message) = installer.phase else {
            return XCTFail("失败必须落到 .failed，实际是 \(installer.phase)")
        }
        XCTAssertTrue(message.contains("退出码 1"), message)
        XCTAssertTrue(message.contains("HTTP 404"), "stderr 要进失败原因：\(message)")
    }

    func testInstallFailureUsesScriptMessageWhenAvailable() async {
        let runner = StubFontRunner(results: [
            .failed(status: 1, stdout: Self.refusedNonFontJSON, stderr: "错误：不是字体文件"),
        ])
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { _ in }
        )

        let installed = await installer.installFromFile(
            URL(fileURLWithPath: "/tmp/notes.txt"),
            family: .kongshanKai
        )

        XCTAssertFalse(installed)
        guard case .failed(let message) = installer.phase else {
            return XCTFail("实际是 \(installer.phase)")
        }
        XCTAssertTrue(message.contains("不是字体文件"), message)
    }

    func testInstallFailureSurvivesTheCheckThatFollowsIt() async {
        // 设置页装失败之后紧接着跑一次 refreshFontAvailability：那句红字不能被这次检查抹掉，
        // 否则用户只看到按钮恢复可用，看不到「不是字体文件」这种唯一线索。
        let runner = StubFontRunner(results: [
            .failed(status: 1, stdout: Self.refusedNonFontJSON, stderr: "错误：不是字体文件"),
            .ok(Self.missingJSON),
        ])
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { _ in }
        )

        let installed = await installer.installFromFile(
            URL(fileURLWithPath: "/tmp/notes.txt"),
            family: .wenKai
        )
        await installer.check()

        XCTAssertFalse(installed)
        guard case .failed(let message) = installer.phase else {
            return XCTFail("装失败的原因必须留在界面上，实际是 \(installer.phase)")
        }
        XCTAssertTrue(message.contains("不是字体文件"), message)
    }

    func testCheckClearsItsOwnPreviousFailure() async {
        // 上一次检查自己没跑通（脚本退出码非 0、stdout 不是 JSON），这次跑通了就清掉。
        let runner = StubFontRunner(results: [
            .failed(status: 2, stdout: "", stderr: "用法错误"),
            .ok(Self.missingJSON),
        ])
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { _ in }
        )

        await installer.check()
        guard case .failed = installer.phase else {
            return XCTFail("第一次检查失败要落到 .failed，实际是 \(installer.phase)")
        }

        await installer.check()
        XCTAssertEqual(installer.phase, .idle, "检查自己失败过，下一次检查跑通就清掉")
    }

    func testInstallFromFileForWrongFamilyExplainsWhy() async {
        // 文件装成功了，但装的是霞鹜文楷，而用户选的是汉仪空山楷。
        let runner = StubFontRunner(results: [.ok(Self.wenKaiInstalledJSON)])
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { _ in }
        )

        let installed = await installer.installFromFile(
            URL(fileURLWithPath: "/tmp/LXGWWenKai-Regular.ttf"),
            family: .kongshanKai
        )

        XCTAssertFalse(installed)
        guard case .failed(let message) = installer.phase else {
            return XCTFail("实际是 \(installer.phase)")
        }
        XCTAssertTrue(message.contains("汉仪空山楷"), message)
        XCTAssertTrue(message.contains("/tmp/silvics-fonts"), message)
        XCTAssertEqual(runner.commands.first?.arguments[1], "--from")
        XCTAssertEqual(runner.commands.first?.arguments[2], "/tmp/LXGWWenKai-Regular.ttf")
    }

    func testInstallFromFileSucceedsForMatchingFamily() async {
        let kongshanJSON = Self.reportJSON(
            action: "from",
            families: [
                ("wenKai", false, nil),
                ("kongshanKai", true, "/tmp/silvics-fonts/HYKongShanKai.ttf"),
            ],
            allInstalled: false
        )
        let runner = StubFontRunner(results: [.ok(kongshanJSON)])
        var registered: [URL] = []
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { registered = $0 }
        )

        let installed = await installer.installFromFile(
            URL(fileURLWithPath: "/tmp/HYKongShanKai.ttf"),
            family: .kongshanKai
        )

        XCTAssertTrue(installed)
        XCTAssertEqual(registered.map(\.path), ["/tmp/silvics-fonts/HYKongShanKai.ttf"])
        guard case .succeeded(let message) = installer.phase else {
            return XCTFail("实际是 \(installer.phase)")
        }
        XCTAssertTrue(message.contains("汉仪空山楷"), message)
    }

    func testMissingScriptFailsWithoutRunningAnything() async {
        let runner = StubFontRunner(results: [])
        let installer = FontInstaller(
            scriptURL: nil,
            destination: destination,
            runner: runner,
            register: { _ in }
        )

        await installer.check()

        XCTAssertTrue(runner.commands.isEmpty)
        guard case .failed(let message) = installer.phase else {
            return XCTFail("实际是 \(installer.phase)")
        }
        XCTAssertTrue(message.contains("install-fonts.sh"), message)
    }

    func testProcessRegistrarIgnoresMissingFile() {
        XCTAssertEqual(ProcessFontRegistrar.register([URL(fileURLWithPath: "/tmp/没有这个字体.ttf")]), 0)
    }

    // MARK: - 判定只有一份：脚本输出 → Swift

    func testReportBuildsInstalledFontNamesForTheme() throws {
        let report = try XCTUnwrap(FontInstallReport.decode(Self.wenKaiInstalledJSON))
        let names = report.installedFontNames
        XCTAssertEqual(Set(names.keys), [.wenKai])
        XCTAssertEqual(names[.wenKai]?.family, "LXGW WenKai")
        XCTAssertEqual(names[.wenKai]?.postscript, "LXGWWenKai-Regular")
        XCTAssertEqual(names[.wenKai]?.weight, "Regular")
        XCTAssertEqual(names[.wenKai]?.displayName, "LXGW WenKai · Regular")
    }

    func testThemeResolvesFontFromReportedNamesOnly() throws {
        // 没有检查结果时按未安装处理（回退衬线）。
        XCTAssertNil(Theme.installedFont(for: .wenKai, size: 14))

        // 用系统里真实存在的字体名验证「报告名字 → NSFont」这一段：名字来自报告，不来自 Swift 里的清单。
        let available = try XCTUnwrap(NSFontManager.shared.availableFonts.first)
        Theme.setInstalledFonts([
            .wenKai: InstalledFontNames(family: "Some Family", postscript: available, weight: "Regular", weights: ["Regular"]),
        ])
        let font = try XCTUnwrap(Theme.installedFont(for: .wenKai, size: 14))
        XCTAssertEqual(font.fontName, available)
        XCTAssertEqual(font.pointSize, 14)
    }

    /// 同一份夹具：脚本判成已安装，Swift 侧读报告也是已安装；脚本判未安装，Swift 也没有名字。
    func testScriptAndSwiftAgreeOnSameFixture() throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-font-agree-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let dest = sandbox.appendingPathComponent("fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let fixture = dest.appendingPathComponent("LXGWWenKai-Regular.ttf")
        try FontFixture.font(FontFixture.standard(family: "LXGW WenKai", postscript: "LXGWWenKai-Regular"))
            .write(to: fixture)

        let script = try XCTUnwrap(FontInstallScript.resolve())
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/usr/bin:/bin"
        environment["HOME"] = sandbox.path
        let command = FontInstallCommand.make(
            action: .check,
            script: script,
            destination: dest,
            baseEnvironment: environment
        )
        let result = ShellFontCommandRunner.execute(command)
        let report = try XCTUnwrap(FontInstallReport.decode(result.stdout), result.stderr)

        XCTAssertEqual(report.family("wenKai")?.installed, true)
        XCTAssertEqual(report.installedFontNames[.wenKai]?.postscript, "LXGWWenKai-Regular",
                       "Swift 只读脚本报的名字，不另写一份清单")
        XCTAssertNil(report.installedFontNames[.kongshanKai])

        // 再验一遍未安装侧：挪走夹具后两边都判未安装。
        try FileManager.default.removeItem(at: fixture)
        let removed = ShellFontCommandRunner.execute(command)
        let missing = try XCTUnwrap(FontInstallReport.decode(removed.stdout), removed.stderr)
        XCTAssertEqual(missing.family("wenKai")?.installed, false)
        XCTAssertTrue(missing.installedFontNames.isEmpty)
    }

    // MARK: - 已安装时不出现下载入口

    func testInstalledFamilyOffersNoDownloadAction() {
        for family in AppearanceSettings.FontFamily.allCases where family.requiresInstalledFont {
            let actions = FontInstallActions.actions(for: family, installed: true)
            XCTAssertEqual(actions, [.revealInFontBook], "\(family) 已安装时只留「在字体册中显示」")
            XCTAssertFalse(actions.contains(.downloadWenKai), "已安装不能再出现下载入口，避免重复下载 25 MB")
            XCTAssertFalse(actions.contains(.installFromFile))
        }
    }

    func testMissingFamilyOffersInstallActions() {
        XCTAssertEqual(
            FontInstallActions.actions(for: .wenKai, installed: false),
            [.downloadWenKai, .installFromFile, .openFontBook]
        )
        XCTAssertEqual(
            FontInstallActions.actions(for: .kongshanKai, installed: false),
            [.watchHanyiDownload, .installFromFile, .openFontBook, .openHanyiPage],
            "汉仪空山楷是专有字体：不给下载入口，给一步「获取并安装」+ 官方页面"
        )
    }

    // MARK: - --hanyi：一步安装

    func testHanyiWatchCommandBuildsArguments() {
        let command = FontInstallCommand.make(
            action: .watchHanyi,
            script: script,
            destination: destination,
            baseEnvironment: [:]
        )
        XCTAssertEqual(command.arguments, [
            "/repo/scripts/install-fonts.sh", "--hanyi", "--json", "--dest", "/tmp/silvics-fonts",
        ])
    }

    func testHanyiWatchCommandPassesWatchDirectoryWhenGiven() {
        let command = FontInstallCommand.make(
            action: .watchHanyi,
            script: script,
            destination: destination,
            watchDirectory: URL(fileURLWithPath: "/tmp/下载"),
            baseEnvironment: [:]
        )
        XCTAssertEqual(command.arguments, [
            "/repo/scripts/install-fonts.sh",
            "--hanyi", "--watch", "/tmp/下载",
            "--json", "--dest", "/tmp/silvics-fonts",
        ])
    }

    func testHanyiWatchStatesMapToPaneText() throws {
        let waiting = FontWatchEvent(state: "waiting", path: nil, family: nil,
                                     message: "正在等待你下载汉仪空山楷到 /tmp/x（最长 300 秒）…")
        XCTAssertEqual(FontInstaller.progressText(for: waiting), waiting.message,
                       "waiting 直接显示脚本报的目录与时长")

        let found = FontWatchEvent(state: "found", path: "/tmp/x/HYKongShanKai.zip",
                                   family: nil, message: "发现新文件：HYKongShanKai.zip（1 字节）")
        XCTAssertEqual(FontInstaller.progressText(for: found), "发现新文件：HYKongShanKai.zip，正在校验…")

        let rejected = FontWatchEvent(state: "rejected", path: "/tmp/x/some-sans.ttf",
                                      family: "Other Sans", message: "没装")
        XCTAssertEqual(FontInstaller.progressText(for: rejected),
                       "已跳过 some-sans.ttf：不是汉仪空山楷（读到 Other Sans）。继续等待…")

        let rejectedWithoutFamily = FontWatchEvent(state: "rejected", path: "/tmp/x/x.ttf",
                                                   family: nil, message: "没装")
        XCTAssertEqual(FontInstaller.progressText(for: rejectedWithoutFamily),
                       "已跳过 x.ttf：不是汉仪空山楷。继续等待…")

        for state in ["installed", "timeout", "cancelled"] {
            XCTAssertNil(
                FontInstaller.progressText(for: FontWatchEvent(state: state, path: nil, family: nil, message: nil)),
                "\(state) 是收尾状态，由脚本最后那份报告统一渲染"
            )
        }
    }

    func testHanyiWatchForwardsProgressAndReportsSuccess() async {
        let kongshanJSON = Self.reportJSON(
            action: "hanyi",
            families: [
                ("wenKai", false, nil),
                ("kongshanKai", true, "/tmp/silvics-fonts/HYKongShanKai_J.ttf"),
            ],
            allInstalled: false,
            state: "installed",
            message: "已安装到 /tmp/silvics-fonts/HYKongShanKai_J.ttf"
        )
        let runner = StubFontRunner(results: [.ok(kongshanJSON)])
        runner.events = [
            FontWatchEvent(state: "waiting", path: nil, family: nil, message: "正在等待…"),
            FontWatchEvent(state: "found", path: "/tmp/x/HYKongShanKai_J.ttf", family: nil, message: nil),
        ]
        var registered: [URL] = []
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { registered = $0 }
        )

        let installed = await installer.watchHanyiDownload()

        XCTAssertTrue(installed)
        XCTAssertEqual(runner.commands.last?.arguments[1], "--hanyi")
        XCTAssertEqual(installer.watchEvents.map(\.state), ["waiting", "found"],
                       "脚本每报一个状态就要能被界面看到")
        XCTAssertEqual(registered.map(\.path), ["/tmp/silvics-fonts/HYKongShanKai_J.ttf"])
        guard case .succeeded(let message) = installer.phase else {
            return XCTFail("实际是 \(installer.phase)")
        }
        XCTAssertTrue(message.contains("汉仪空山楷"), message)
    }

    func testHanyiWatchTimeoutSurfacesPageURL() async {
        let timeoutJSON = Self.reportJSON(
            action: "hanyi",
            families: [("wenKai", false, nil), ("kongshanKai", false, nil)],
            allInstalled: false,
            ok: false,
            state: "timeout",
            message: "等了 300 秒，/tmp/下载 里没有出现新的汉仪空山楷字体文件。请在这个页面注册后下载：https://www.hanyi.com.cn/productdetail?id=9024&type=0"
        )
        let runner = StubFontRunner(results: [
            .failed(status: 1, stdout: timeoutJSON, stderr: "{\"state\":\"timeout\"}"),
        ])
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { _ in }
        )

        let installed = await installer.watchHanyiDownload()

        XCTAssertFalse(installed)
        guard case .failed(let message) = installer.phase else {
            return XCTFail("实际是 \(installer.phase)")
        }
        XCTAssertTrue(message.contains("www.hanyi.com.cn/productdetail?id=9024"), message)
        XCTAssertFalse(installer.isWatchingHanyi)
    }

    func testRealRunnerStreamsWatchEventsOffline() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-font-stream-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let watch = sandbox.appendingPathComponent("watch", isDirectory: true)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)

        let script = try XCTUnwrap(FontInstallScript.resolve())
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/usr/bin:/bin"
        environment["HOME"] = sandbox.path
        // 离线：不拉浏览器、不联网。
        environment["SILVICS_FONT_OPEN"] = "/usr/bin/true"
        var command = FontInstallCommand.make(
            action: .watchHanyi,
            script: script,
            destination: sandbox.appendingPathComponent("fonts", isDirectory: true),
            watchDirectory: watch,
            baseEnvironment: environment
        )
        // App 不发 --wait（默认 300 s）；这里只把等待改成 2 s，其余参数与 App 一字不差。
        command.arguments.insert(contentsOf: ["--wait", "2"], at: 2)

        let collector = WatchEventCollector()
        let started = Date()
        let result = await ShellFontCommandRunner().run(command) { event in
            collector.append(event, at: Date().timeIntervalSince(started))
        }

        XCTAssertEqual(result.status, 1, result.stderr)
        XCTAssertEqual(collector.states, ["waiting", "timeout"],
                       "stderr 的状态要逐行解出来，不是退出后一次性给：\(result.stderr)")
        XCTAssertLessThan(collector.firstDelay, 1.5,
                          "waiting 应该在进程还活着时就到了（--wait 2）")
    }

    /// 取消要真的把盯目录的进程停掉：stub 验的是调用，这条验的是进程。
    func testRealRunnerCancelTerminatesTheWaitingScript() async throws {
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-font-cancel-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let watch = sandbox.appendingPathComponent("watch", isDirectory: true)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/usr/bin:/bin"
        environment["HOME"] = sandbox.path
        environment["SILVICS_FONT_OPEN"] = "/usr/bin/true"
        let script = try XCTUnwrap(FontInstallScript.resolve())
        let command = FontInstallCommand.make(
            action: .watchHanyi,
            script: script,
            destination: sandbox.appendingPathComponent("fonts", isDirectory: true),
            watchDirectory: watch,
            baseEnvironment: environment
        )

        let runner = ShellFontCommandRunner()
        let started = Date()
        let task = Task { await runner.run(command) { _ in } }
        try await Task.sleep(nanoseconds: 800_000_000)
        runner.cancel()
        let result = await task.value

        XCTAssertLessThan(Date().timeIntervalSince(started), 20, "取消后脚本要尽快退出，不能被 300 秒的超时拖住")
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stderr.contains("取消"), "取消要留下说明：\(result.stderr)")
    }

    func testCancelHanyiWatchStopsTheProcessAndReturnsToIdle() async throws {        let runner = HangingFontRunner(stdout: Self.reportJSON(
            action: "hanyi",
            families: [("wenKai", false, nil), ("kongshanKai", false, nil)],
            allInstalled: false,
            ok: false,
            state: "cancelled",
            message: "已取消等待汉仪空山楷，没有装任何文件。"
        ))
        let installer = FontInstaller(
            scriptURL: script,
            destination: destination,
            runner: runner,
            register: { _ in }
        )

        let task = Task { await installer.watchHanyiDownload() }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(installer.isWatchingHanyi, "等待期间界面要能显示进度")

        installer.cancelHanyiWatch()
        let installed = await task.value

        XCTAssertFalse(installed)
        XCTAssertEqual(runner.cancelCount, 1, "取消要真的把进程停掉，不留盯目录的进程")
        XCTAssertEqual(installer.phase, .idle, "取消不是失败：不该留红字")
        XCTAssertFalse(installer.isWatchingHanyi)
    }

    // MARK: - 夹具

    static let missingJSON = reportJSON(
        action: "check",
        families: [("wenKai", false, nil), ("kongshanKai", false, nil)],
        allInstalled: false,
        message: "还有字体族没装。"
    )

    static let wenKaiInstalledJSON = reportJSON(
        action: "check",
        families: [
            ("wenKai", true, "/tmp/silvics-fonts/LXGWWenKai-Regular.ttf"),
            ("kongshanKai", false, nil),
        ],
        allInstalled: false,
        message: "还有字体族没装。"
    )

    static let refusedNonFontJSON = reportJSON(
        action: "from",
        families: [("wenKai", false, nil), ("kongshanKai", false, nil)],
        allInstalled: false,
        message: "/tmp/notes.txt 不是字体文件（.ttf / .otf / .ttc 的文件头都不对）。请选字体文件，不要选压缩包或网页。"
    )

    /// 与脚本输出字段一一对应。手写 JSON 比再写一套编码器更能钉住契约。
    static func reportJSON(
        action: String,
        families: [(id: String, installed: Bool, path: String?)],
        allInstalled: Bool,
        ok: Bool = true,
        state: String? = nil,
        message: String? = nil
    ) -> String {
        let titles = ["wenKai": "霞鹜文楷", "kongshanKai": "汉仪空山楷"]
        let entries = families.map { family -> String in
            let title = titles[family.id] ?? family.id
            let familyName: String
            let postscript: String
            switch family.id {
            case "wenKai":
                familyName = "LXGW WenKai"
                postscript = "LXGWWenKai-Regular"
            case "kongshanKai":
                familyName = "HYKongShanKai"
                postscript = "HYKongShanKai"
            default:
                familyName = family.id
                postscript = family.id
            }
            let path = family.path.map { "\"\($0)\"" } ?? "null"
            let weight = family.installed ? "\"Regular\"" : "null"
            let weights = family.installed ? "[\"Regular\"]" : "[]"
            return """
            {"id":"\(family.id)","title":"\(title)","installed":\(family.installed),\
            "family":\(family.installed ? "\"\(familyName)\"" : "null"),\
            "postscript":\(family.installed ? "\"\(postscript)\"" : "null"),\
            "weight":\(weight),"weights":\(weights),"path":\(path)}
            """
        }
        let messageValue = message.map { "\"\($0)\"" } ?? "null"
        let stateValue = state.map { "\"\($0)\"" } ?? "null"
        return """
        {"ok":\(ok),"action":"\(action)","state":\(stateValue),"dest":"/tmp/silvics-fonts","version":"v1.530",\
        "allInstalled":\(allInstalled),"families":[\(entries.joined(separator: ","))],"message":\(messageValue)}
        """
    }
}

// MARK: - 假进程

/// 按顺序吐出预设结果，并记下每次收到的命令。
private final class StubFontRunner: FontCommandRunning, @unchecked Sendable {
    struct Result {
        var result: FontCommandResult

        static func ok(_ stdout: String) -> Result {
            Result(result: FontCommandResult(status: 0, stdout: stdout, stderr: ""))
        }

        static func failed(status: Int32, stdout: String, stderr: String) -> Result {
            Result(result: FontCommandResult(status: status, stdout: stdout, stderr: stderr))
        }
    }

    /// 跑之前先「报」给调用方的进度事件（模拟 --hanyi 往 stderr 写的那几行）。
    var events: [FontWatchEvent] = []

    private let queue = DispatchQueue(label: "silvics.tests.stub-font-runner")
    private var pending: [Result]
    private var recorded: [FontInstallCommand] = []
    private var cancels = 0

    init(results: [Result]) {
        pending = results
    }

    var commands: [FontInstallCommand] {
        queue.sync { recorded }
    }

    var cancelCount: Int {
        queue.sync { cancels }
    }

    func run(
        _ command: FontInstallCommand,
        onEvent: @Sendable (FontWatchEvent) -> Void
    ) async -> FontCommandResult {
        for event in events {
            onEvent(event)
        }
        return queue.sync {
            recorded.append(command)
            return pending.isEmpty ? nil : pending.removeFirst()
        }?.result ?? FontCommandResult(status: 90, stdout: "", stderr: "没有预设结果")
    }

    func cancel() {
        queue.sync { cancels += 1 }
    }
}

/// 真进程跑出来的进度事件：先后顺序与到达时间（用来区分「边跑边到」与「退出后一次性给」）。
private final class WatchEventCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(state: String, delay: TimeInterval)] = []

    func append(_ event: FontWatchEvent, at delay: TimeInterval) {
        lock.lock()
        recorded.append((event.state, delay))
        lock.unlock()
    }

    var states: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded.map(\.state)
    }

    var firstDelay: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return recorded.first?.delay ?? .infinity
    }
}

/// 一直挂着不返回，直到被 cancel：用来验「取消能把盯目录的进程停掉」。
private final class HangingFontRunner: FontCommandRunning, @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let queue = DispatchQueue(label: "silvics.tests.hanging-font-runner")
    private var cancels = 0
    private let stdout: String

    init(stdout: String) {
        self.stdout = stdout
    }

    var cancelCount: Int {
        queue.sync { cancels }
    }

    func run(
        _ command: FontInstallCommand,
        onEvent: @Sendable (FontWatchEvent) -> Void
    ) async -> FontCommandResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                self.semaphore.wait()
                continuation.resume(returning: FontCommandResult(status: 1, stdout: self.stdout, stderr: ""))
            }
        }
    }

    func cancel() {
        queue.sync { cancels += 1 }
        semaphore.signal()
    }
}

private final class RecordingRegistrar: @unchecked Sendable {
    private let queue = DispatchQueue(label: "silvics.tests.font-registrar")
    private var recorded: [URL] = []

    var paths: [String] {
        queue.sync { recorded.map(\.path) }
    }

    func record(_ urls: [URL]) {
        queue.sync { recorded.append(contentsOf: urls) }
    }
}

import XCTest
@testable import Silvics

/// `scripts/install-fonts.sh` 的契约测试。
///
/// 全部用临时 HOME + 临时 `--dest`，不碰真实的 `~/Library/Fonts`。
/// **一条都不联网**：`--wenkai` 的下载路径用 `--url file://…` 指向本地夹具，
/// 真正的官方 URL 只在手工验收时跑，这里不请求 github.com。
///
/// 夹具是 `FontFixture` 造的「只有 name 表」的最小 sfnt：脚本按 sfnt 偏移表读 name 表，
/// 所以族名、字重、PostScript 名都是真的从文件里解析出来的，不是猜的。
///
/// `--hanyi` 那条路会打开汉仪字库页面：测试把 `SILVICS_FONT_OPEN` 换成正直退出的 `/usr/bin/true`，
/// 既不联网也不拉起用户的浏览器。
final class FontInstallScriptTests: XCTestCase {

    private var sandbox: URL!
    private var scriptPath: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("silvics-font-script-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        scriptPath = try XCTUnwrap(Self.scriptURL()).path
    }

    override func tearDownWithError() throws {
        if let sandbox { try? FileManager.default.removeItem(at: sandbox) }
        try super.tearDownWithError()
    }

    /// 仓库里的脚本。测试不依赖 App Bundle，直接从源码目录上溯。
    private static func scriptURL() -> URL? {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // SilvicsTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // 仓库根
        let url = repoRoot.appendingPathComponent("scripts/install-fonts.sh")
        return FileManager.default.isReadableFile(atPath: url.path) ? url : nil
    }

    // MARK: - 运行脚本

    private struct ScriptRun {
        var status: Int32
        var stdout: String
        var stderr: String
    }

    private func environment(home: URL) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = home.path
        environment["PATH"] = "/usr/bin:/bin"
        // 离线：--hanyi 会「打开页面」，测试里换成立刻成功退出的命令，不联网、不拉浏览器。
        environment["SILVICS_FONT_OPEN"] = "/usr/bin/true"
        return environment
    }

    /// 用隔离的 HOME 跑脚本；PATH 收成 /usr/bin:/bin，和 App 里调用时一致。
    private func run(_ arguments: [String], home: URL? = nil) throws -> ScriptRun {
        let homeDir = home ?? sandbox.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptPath] + arguments
        process.environment = environment(home: homeDir)
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ScriptRun(
            status: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    /// 起一个还活着的脚本：`--hanyi` 要等下载，不能在辅助方法里同步等它结束。
    private func start(_ arguments: [String]) throws -> RunningScript {
        let homeDir = sandbox.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptPath] + arguments
        process.environment = environment(home: homeDir)
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        return RunningScript(process: process, stdout: out, stderr: err)
    }

    private struct RunningScript {
        var process: Process
        var stdout: Pipe
        var stderr: Pipe
    }

    /// 等一个 `--hanyi` 跑完并收齐两条管道。超时就杀掉，不让用例挂住整轮测试。
    private func finish(_ running: RunningScript, timeout: TimeInterval = 90) throws -> ScriptRun {
        let deadline = Date().addingTimeInterval(timeout)
        while running.process.isRunning && Date() < deadline {
            usleep(100_000)
        }
        if running.process.isRunning {
            running.process.terminate()
            XCTFail("脚本在 \(Int(timeout)) 秒内没退出")
        }
        let outData = running.stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = running.stderr.fileHandleForReading.readDataToEndOfFile()
        return ScriptRun(
            status: running.process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    private func json(_ stdout: String) throws -> [String: Any] {
        let data = Data(stdout.utf8)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func families(_ object: [String: Any]) throws -> [String: [String: Any]] {
        let list = try XCTUnwrap(object["families"] as? [[String: Any]])
        var result: [String: [String: Any]] = [:]
        for entry in list {
            result[try XCTUnwrap(entry["id"] as? String)] = entry
        }
        return result
    }

    // MARK: - 夹具

    /// 霞鹜文楷 Regular：family `LXGW WenKai`，PostScript `LXGWWenKai-Regular`。
    private var wenKaiRegular: [FontFixture.NameEntry] {
        FontFixture.standard(family: "LXGW WenKai", postscript: "LXGWWenKai-Regular")
    }

    /// 汉仪空山楷的 W 字重：中文族名，PostScript 带 `_J` 后缀（简繁命名不统一，检测不能只认一个名字）。
    private var kongshanW: [FontFixture.NameEntry] {
        FontFixture.standard(family: "汉仪空山楷 W", postscript: "HYKongShanKai_J", weight: "W")
    }

    @discardableResult
    private func writeFont(
        at url: URL,
        entries: [FontFixture.NameEntry],
        padding: Int = 0
    ) throws -> URL {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FontFixture.font(entries, padding: padding).write(to: url)
        return url
    }

    private var destination: URL { sandbox.appendingPathComponent("fonts", isDirectory: true) }

    /// 霞鹜文楷下载件的本地替身：> 5 MB、TrueType 头、name 表里是霞鹜文楷。
    private func makeWenKaiDownload() throws -> URL {
        try writeFont(
            at: sandbox.appendingPathComponent("download/LXGWWenKai-Regular.ttf"),
            entries: wenKaiRegular,
            padding: 6 * 1024 * 1024
        )
    }

    // MARK: - --check

    func testCheckReportsMissingFamiliesAndExitsOne() throws {
        let run = try run(["--check", "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 1, "两个字体族都没装时 --check 必须退 1")
        let object = try json(run.stdout)
        XCTAssertEqual(object["ok"] as? Bool, true, "--check 本身跑成功就是 ok")
        XCTAssertEqual(object["allInstalled"] as? Bool, false)
        XCTAssertEqual(object["dest"] as? String, destination.path)

        let byID = try families(object)
        XCTAssertEqual(Set(byID.keys), ["wenKai", "kongshanKai"])
        XCTAssertEqual(byID["wenKai"]?["installed"] as? Bool, false)
        XCTAssertEqual(byID["wenKai"]?["family"] as? NSNull, NSNull(), "没装时 family 是 null")
        XCTAssertEqual(byID["wenKai"]?["title"] as? String, "霞鹜文楷")
        XCTAssertEqual(byID["kongshanKai"]?["title"] as? String, "汉仪空山楷")
    }

    func testCheckResolvesFamilyWeightAndPostScriptWhenInstalled() throws {
        try writeFont(at: destination.appendingPathComponent("LXGWWenKai-Regular.ttf"), entries: wenKaiRegular)
        try writeFont(at: destination.appendingPathComponent("HYKongShanKai_J.ttf"), entries: kongshanW)

        let run = try run(["--check", "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 0, "两个字体族都在时 --check 退 0")
        let object = try json(run.stdout)
        XCTAssertEqual(object["allInstalled"] as? Bool, true)

        let byID = try families(object)
        let wenKai = try XCTUnwrap(byID["wenKai"])
        XCTAssertEqual(wenKai["installed"] as? Bool, true)
        XCTAssertEqual(wenKai["family"] as? String, "LXGW WenKai")
        XCTAssertEqual(wenKai["weight"] as? String, "Regular")
        XCTAssertEqual(wenKai["postscript"] as? String, "LXGWWenKai-Regular")
        XCTAssertEqual(wenKai["weights"] as? [String], ["Regular"])
        XCTAssertEqual(wenKai["path"] as? String,
                       destination.appendingPathComponent("LXGWWenKai-Regular.ttf").path)

        let kongshan = try XCTUnwrap(byID["kongshanKai"])
        XCTAssertEqual(kongshan["installed"] as? Bool, true, "PostScript 带 _J 后缀也要认")
        XCTAssertEqual(kongshan["family"] as? String, "汉仪空山楷 W")
        XCTAssertEqual(kongshan["weight"] as? String, "W")
        XCTAssertEqual(kongshan["postscript"] as? String, "HYKongShanKai_J")
    }

    /// 只装了 Light 也要算已安装，并且报告的就是 Light 的 PostScript 名。
    func testOnlyLightWeightStillCountsAsInstalled() throws {
        try writeFont(
            at: destination.appendingPathComponent("LXGWWenKai-Light.ttf"),
            entries: FontFixture.standard(family: "LXGW WenKai", postscript: "LXGWWenKai-Light", weight: "Light")
        )
        let run = try run(["--check", "--json", "--dest", destination.path])
        let byID = try families(try json(run.stdout))
        XCTAssertEqual(byID["wenKai"]?["installed"] as? Bool, true)
        XCTAssertEqual(byID["wenKai"]?["postscript"] as? String, "LXGWWenKai-Light")
        XCTAssertEqual(byID["wenKai"]?["weight"] as? String, "Light")
    }

    /// 装了多个字重时：代表取 Regular，字重清单给全。
    func testMultipleWeightsAreListedAndRegularIsPreferred() throws {
        try writeFont(
            at: destination.appendingPathComponent("LXGWWenKai-Light.ttf"),
            entries: FontFixture.standard(family: "LXGW WenKai", postscript: "LXGWWenKai-Light", weight: "Light")
        )
        try writeFont(
            at: destination.appendingPathComponent("LXGWWenKai-Regular.ttf"),
            entries: wenKaiRegular
        )
        let run = try run(["--check", "--json", "--dest", destination.path])
        let wenKai = try XCTUnwrap(try families(try json(run.stdout))["wenKai"])
        XCTAssertEqual(wenKai["postscript"] as? String, "LXGWWenKai-Regular")
        XCTAssertEqual(Set(try XCTUnwrap(wenKai["weights"] as? [String])), ["Regular", "Light"])
    }

    /// 简繁两套族名：族名用繁体写法也要认（字体里 nameID 1 与 16 常常不一致）。
    func testTraditionalChineseFamilyNameIsRecognised() throws {
        var entries: [FontFixture.NameEntry] = [
            .family("霞鶩文楷"),
            .subfamily("Regular"),
            .postscript("LXGWWenKai-Regular"),
        ]
        entries.append(.typographicFamily("霞鶩文楷"))
        try writeFont(at: destination.appendingPathComponent("wenkai-tc.ttf"), entries: entries)
        let run = try run(["--check", "--json", "--dest", destination.path])
        XCTAssertEqual(try families(try json(run.stdout))["wenKai"]?["installed"] as? Bool, true)
    }

    func testCheckExitsOneWhenOnlyOneFamilyIsInstalled() throws {
        try writeFont(at: destination.appendingPathComponent("LXGWWenKai-Regular.ttf"), entries: wenKaiRegular)
        let run = try run(["--check", "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 1)
        let byID = try families(try json(run.stdout))
        XCTAssertEqual(byID["wenKai"]?["installed"] as? Bool, true)
        XCTAssertEqual(byID["kongshanKai"]?["installed"] as? Bool, false)
    }

    func testDefaultDestinationIsHomeLibraryFonts() throws {
        let home = sandbox.appendingPathComponent("home2", isDirectory: true)
        try writeFont(
            at: home.appendingPathComponent("Library/Fonts/LXGWWenKai-Regular.ttf"),
            entries: wenKaiRegular
        )
        let run = try run(["--check", "--json"], home: home)
        let object = try json(run.stdout)
        XCTAssertEqual(object["dest"] as? String, home.appendingPathComponent("Library/Fonts").path)
        let byID = try families(object)
        XCTAssertEqual(byID["wenKai"]?["installed"] as? Bool, true, "不传 --dest 时要扫 ~/Library/Fonts")
    }

    func testHumanReadableCheckNamesBothFamilies() throws {
        let run = try run(["--check", "--dest", destination.path])
        XCTAssertEqual(run.status, 1)
        XCTAssertTrue(run.stdout.contains("霞鹜文楷"), run.stdout)
        XCTAssertTrue(run.stdout.contains("汉仪空山楷"), run.stdout)
        XCTAssertTrue(run.stdout.contains("未安装"), run.stdout)
        XCTAssertFalse(run.stdout.contains("\"families\""), "不带 --json 时不该输出 JSON")
    }

    // MARK: - --from

    func testFromFileInstallsAndSecondRunIsIdempotent() throws {
        let source = try writeFont(
            at: sandbox.appendingPathComponent("src/HYKongShanKai_J.ttf"),
            entries: kongshanW
        )

        let first = try run(["--from", source.path, "--json", "--dest", destination.path])
        XCTAssertEqual(first.status, 0, first.stderr)
        let installed = destination.appendingPathComponent("HYKongShanKai_J.ttf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path))
        XCTAssertEqual(try Data(contentsOf: installed), try Data(contentsOf: source))
        let firstObject = try json(first.stdout)
        XCTAssertEqual(firstObject["ok"] as? Bool, true)
        XCTAssertEqual(firstObject["action"] as? String, "from")
        let kongshan = try families(firstObject)["kongshanKai"]
        XCTAssertEqual(kongshan?["installed"] as? Bool, true)
        XCTAssertEqual(kongshan?["weight"] as? String, "W")

        let second = try run(["--from", source.path, "--json", "--dest", destination.path])
        XCTAssertEqual(second.status, 0, "重复安装同一份文件要成功且不改内容")
        XCTAssertEqual(try Data(contentsOf: installed), try Data(contentsOf: source))
        let message = try XCTUnwrap(try json(second.stdout)["message"] as? String)
        XCTAssertTrue(message.contains("跳过"), message)
    }

    func testFromFileRefusesNonFontFile() throws {
        let notFont = sandbox.appendingPathComponent("src/notes.txt")
        try FileManager.default.createDirectory(at: notFont.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("这不是字体".utf8).write(to: notFont)

        let run = try run(["--from", notFont.path, "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 1)
        let object = try json(run.stdout)
        XCTAssertEqual(object["ok"] as? Bool, false)
        let message = try XCTUnwrap(object["message"] as? String)
        XCTAssertTrue(message.contains("不是字体文件"), message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path),
                       "拒收时连安装目录都不该建")
    }

    func testFromFileRefusesExistingDifferentFile() throws {
        let first = try writeFont(
            at: sandbox.appendingPathComponent("src/a/HYKongShanKai.ttf"),
            entries: kongshanW
        )
        XCTAssertEqual(try run(["--from", first.path, "--dest", destination.path]).status, 0)

        let second = try writeFont(
            at: sandbox.appendingPathComponent("src/b/HYKongShanKai.ttf"),
            entries: FontFixture.standard(family: "别的字体", postscript: "Other-Regular")
        )
        let run = try run(["--from", second.path, "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 1, "同名但内容不同时不能静默覆盖")
        XCTAssertTrue(try XCTUnwrap(try json(run.stdout)["message"] as? String).contains("已经存在"))
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("HYKongShanKai.ttf")),
                       try Data(contentsOf: first))
    }

    func testRefusesSystemLibraryDestination() throws {
        let source = try writeFont(
            at: sandbox.appendingPathComponent("src/HYKongShanKai_J.ttf"),
            entries: kongshanW
        )
        let run = try run(["--from", source.path, "--dest", "/Library/Fonts"])
        XCTAssertEqual(run.status, 2, "系统目录一律拒收")
        XCTAssertTrue(run.stderr.contains("不往"), run.stderr)
    }

    func testAcceptsTTCCollection() throws {
        let source = sandbox.appendingPathComponent("src/bundle.ttc")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FontFixture.collection(kongshanW).write(to: source)

        let run = try run(["--from", source.path, "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 0, run.stderr)
        let kongshan = try families(try json(run.stdout))["kongshanKai"]
        XCTAssertEqual(kongshan?["installed"] as? Bool, true, "ttcf 取第一个 face")
        XCTAssertEqual(kongshan?["postscript"] as? String, "HYKongShanKai_J")
    }

    // MARK: - --wenkai（file:// 夹具，不联网）

    func testWenkaiInstallFromLocalFixtureSkipsNetwork() throws {
        let download = try makeWenKaiDownload()
        let url = "file://" + download.path

        let first = try run(["--wenkai", "--json", "--dest", destination.path, "--url", url])
        XCTAssertEqual(first.status, 0, first.stderr)
        let installed = destination.appendingPathComponent("LXGWWenKai-Regular.ttf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path))
        let object = try json(first.stdout)
        XCTAssertEqual(object["action"] as? String, "wenkai")
        XCTAssertEqual(object["ok"] as? Bool, true)
        XCTAssertEqual(try families(object)["wenKai"]?["installed"] as? Bool, true)

        // 第二次：安装目录里已有同样的文件，跳过下载与写入。
        let second = try run(["--wenkai", "--json", "--dest", destination.path, "--url", url])
        XCTAssertEqual(second.status, 0)
        XCTAssertTrue(try XCTUnwrap(try json(second.stdout)["message"] as? String).contains("跳过下载"))
    }

    func testWenkaiRejectsDownloadWithoutExpectedFontName() throws {
        let wrong = try writeFont(
            at: sandbox.appendingPathComponent("download/wrong.ttf"),
            entries: FontFixture.standard(family: "Other Font", postscript: "Other-Regular"),
            padding: 6 * 1024 * 1024
        )
        let run = try run(["--wenkai", "--json", "--dest", destination.path, "--url", "file://" + wrong.path])
        XCTAssertEqual(run.status, 1)
        let message = try XCTUnwrap(try json(run.stdout)["message"] as? String)
        XCTAssertTrue(message.contains("LXGW"), message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("wrong.ttf").path),
                       "校验不过的下载件不能进安装目录")
    }

    func testWenkaiRejectsTooSmallDownload() throws {
        let tiny = try writeFont(
            at: sandbox.appendingPathComponent("download/tiny.ttf"),
            entries: wenKaiRegular,
            padding: 4096
        )
        let run = try run(["--wenkai", "--json", "--dest", destination.path, "--url", "file://" + tiny.path])
        XCTAssertEqual(run.status, 1)
        XCTAssertTrue(try XCTUnwrap(try json(run.stdout)["message"] as? String).contains("字节"))
    }

    // MARK: - --from 收压缩包

    /// 用户从汉仪字库拿到的常常是压缩包：--from 要能直接吃下去。
    func testFromZipInstallsTheSingleFontInside() throws {
        let zip = sandbox.appendingPathComponent("src/HYKongShanKai.zip")
        try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FontFixture.zip([("HYKongShanKai_J.ttf", FontFixture.font(kongshanW))]).write(to: zip)

        let run = try run(["--from", zip.path, "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 0, run.stderr)
        let installed = destination.appendingPathComponent("HYKongShanKai_J.ttf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path), run.stdout)
        XCTAssertEqual(try Data(contentsOf: installed), FontFixture.font(kongshanW))
        XCTAssertEqual(try families(try json(run.stdout))["kongshanKai"]?["installed"] as? Bool, true)
    }

    /// 压缩包里的条目名不能带 `..`，也不能是绝对路径：解压前先看条目清单，命中就整体拒绝。
    func testFromZipRefusesUnsafeEntryNames() throws {
        let unsafeNames = ["../evil.ttf", "fonts/../../evil.ttf", "/etc/evil.ttf"]
        for (index, name) in unsafeNames.enumerated() {
            let zip = sandbox.appendingPathComponent("src/unsafe-\(index).zip")
            try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try FontFixture.zip([(name, FontFixture.font(kongshanW))]).write(to: zip)

            let run = try run(["--from", zip.path, "--json", "--dest", destination.path])
            XCTAssertEqual(run.status, 1, "条目 \(name) 必须被拒绝：\(run.stdout)")
            let message = try XCTUnwrap(try json(run.stdout)["message"] as? String)
            XCTAssertTrue(message.contains("压缩包"), message)
            XCTAssertTrue(message.contains("evil.ttf"), "拒收理由要写出是哪个条目：\(message)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path),
                           "拒收时连安装目录都不该建")
            XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.appendingPathComponent("evil.ttf").path))
        }
    }

    /// 一个压缩包里有两个字体时不做选择：列出来让用户自己决定。
    func testFromZipWithTwoFontsListsBothNames() throws {
        let zip = sandbox.appendingPathComponent("src/two.zip")
        try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let entries: [(name: String, data: Data)] = [
            ("HYKongShanKai_J.ttf", FontFixture.font(kongshanW)),
            ("HYKongShanKai_W.otf", FontFixture.font(kongshanW)),
        ]
        try FontFixture.zip(entries).write(to: zip)

        let run = try run(["--from", zip.path, "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 1, run.stdout)
        let message = try XCTUnwrap(try json(run.stdout)["message"] as? String)
        XCTAssertTrue(message.contains("HYKongShanKai_J.ttf"), message)
        XCTAssertTrue(message.contains("HYKongShanKai_W.otf"), message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    /// `__MACOSX/._x.ttf` 这类 AppleDouble 不是字体，不能算成「第二个候选」。
    func testFromZipIgnoresAppleDoubleEntries() throws {
        let zip = sandbox.appendingPathComponent("src/mac.zip")
        try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let entries: [(name: String, data: Data)] = [
            ("fonts/HYKongShanKai_J.ttf", FontFixture.font(kongshanW)),
            ("__MACOSX/fonts/._HYKongShanKai_J.ttf", Data(count: 8)),
        ]
        try FontFixture.zip(entries).write(to: zip)

        let run = try run(["--from", zip.path, "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 0, run.stderr)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: destination.appendingPathComponent("HYKongShanKai_J.ttf").path))
    }

    func testFromZipWithoutFontIsRejected() throws {
        let zip = sandbox.appendingPathComponent("src/readme.zip")
        try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FontFixture.zip([("说明.txt", Data("里面没有字体".utf8))]).write(to: zip)

        let run = try run(["--from", zip.path, "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 1)
        let message = try XCTUnwrap(try json(run.stdout)["message"] as? String)
        XCTAssertTrue(message.contains("没有字体"), message)
    }

    // MARK: - --hanyi（盯下载目录，离线）

    /// 先出现一个不是汉仪空山楷的字体：拒收、继续等；随后出现的正品被装进安装目录。
    func testWatchRejectsWrongFamilyThenInstallsTheMatchingFile() throws {
        let watch = sandbox.appendingPathComponent("watch", isDirectory: true)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)
        let running = try start(["--hanyi", "--watch", watch.path, "--wait", "60",
                                 "--json", "--dest", destination.path])

        Thread.sleep(forTimeInterval: 2)
        let wrong = try writeFont(
            at: watch.appendingPathComponent("some-sans.ttf"),
            entries: FontFixture.standard(family: "Other Sans", postscript: "OtherSans-Regular")
        )
        Thread.sleep(forTimeInterval: 4)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: destination.appendingPathComponent("some-sans.ttf").path),
            "不是汉仪空山楷的文件不能进安装目录")

        let right = try writeFont(at: watch.appendingPathComponent("HYKongShanKai_J.ttf"), entries: kongshanW)
        let run = try finish(running)

        XCTAssertEqual(run.status, 0, run.stderr)
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("HYKongShanKai_J.ttf")),
                       try Data(contentsOf: right))

        // stderr 是逐行的状态 JSON：App 靠它画进度。
        XCTAssertTrue(run.stderr.contains("\"state\":\"waiting\""), run.stderr)
        XCTAssertTrue(run.stderr.contains("\"state\":\"found\""), run.stderr)
        XCTAssertTrue(run.stderr.contains("\"state\":\"rejected\""), run.stderr)
        XCTAssertTrue(run.stderr.contains("\"state\":\"installed\""), run.stderr)
        XCTAssertTrue(run.stderr.contains("Other Sans"), "拒收理由要写清读到的是什么：\(run.stderr)")
        XCTAssertTrue(run.stderr.contains(wrong.lastPathComponent), "拒收理由要写出是哪个文件：\(run.stderr)")

        let object = try json(run.stdout)
        XCTAssertEqual(object["action"] as? String, "hanyi")
        XCTAssertEqual(object["state"] as? String, "installed")
        XCTAssertEqual(object["ok"] as? Bool, true)
        XCTAssertEqual(try families(object)["kongshanKai"]?["installed"] as? Bool, true)
    }

    /// 超时：退 1，理由里必须有脚本打开的那个页面地址。
    func testWatchTimesOutAndNamesThePage() throws {
        let watch = sandbox.appendingPathComponent("watch", isDirectory: true)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)

        let run = try run(["--hanyi", "--watch", watch.path, "--wait", "3",
                           "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 1, run.stdout)
        let object = try json(run.stdout)
        XCTAssertEqual(object["ok"] as? Bool, false)
        XCTAssertEqual(object["state"] as? String, "timeout")
        let message = try XCTUnwrap(object["message"] as? String)
        XCTAssertTrue(message.contains("https://www.hanyi.com.cn/productdetail?id=9024&type=0"), message)
        XCTAssertTrue(run.stderr.contains("\"state\":\"timeout\""), run.stderr)
    }

    /// 命令启动前就在目录里的文件不算「新下载」；`.crdownload` 这类半截文件也不算。
    func testWatchIgnoresPreexistingAndPartialFiles() throws {
        let watch = sandbox.appendingPathComponent("watch", isDirectory: true)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)
        try writeFont(at: watch.appendingPathComponent("HYKongShanKai_old.ttf"), entries: kongshanW)

        let running = try start(["--hanyi", "--watch", watch.path, "--wait", "5",
                                 "--json", "--dest", destination.path])
        Thread.sleep(forTimeInterval: 1)
        try writeFont(at: watch.appendingPathComponent("HYKongShanKai_J.ttf.crdownload"), entries: kongshanW)

        let run = try finish(running)
        XCTAssertEqual(run.status, 1, "两个都不该被当成目标：\(run.stdout)")
        XCTAssertEqual(try json(run.stdout)["state"] as? String, "timeout")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: destination.appendingPathComponent("HYKongShanKai_old.ttf").path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: destination.appendingPathComponent("HYKongShanKai_J.ttf").path))
    }

    /// 已经装好时不再开页面、也不等：直接报已安装。
    func testWatchSkipsWhenFamilyIsAlreadyInstalled() throws {
        try writeFont(at: destination.appendingPathComponent("HYKongShanKai_J.ttf"), entries: kongshanW)
        let watch = sandbox.appendingPathComponent("watch", isDirectory: true)
        try FileManager.default.createDirectory(at: watch, withIntermediateDirectories: true)

        let run = try run(["--hanyi", "--watch", watch.path, "--wait", "30",
                           "--json", "--dest", destination.path])
        XCTAssertEqual(run.status, 0, run.stderr)
        XCTAssertEqual(try json(run.stdout)["state"] as? String, "installed")
    }

    func testWatchDirectoryMustExist() throws {
        let run = try run(["--hanyi", "--watch", sandbox.appendingPathComponent("没有这个目录").path,
                           "--dest", destination.path])
        XCTAssertEqual(run.status, 2)
        XCTAssertTrue(run.stderr.contains("下载目录不存在"), run.stderr)
    }

    func testUnknownArgumentIsUsageError() throws {
        let run = try run(["--nonsense"])
        XCTAssertEqual(run.status, 2)
        XCTAssertTrue(run.stderr.contains("不认识的参数"), run.stderr)
    }
}

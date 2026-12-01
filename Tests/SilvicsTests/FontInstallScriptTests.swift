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

    /// 用隔离的 HOME 跑脚本；PATH 收成 /usr/bin:/bin，和 App 里调用时一致。
    private func run(_ arguments: [String], home: URL? = nil) throws -> ScriptRun {
        let homeDir = home ?? sandbox.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptPath] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = homeDir.path
        environment["PATH"] = "/usr/bin:/bin"
        process.environment = environment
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

    func testUnknownArgumentIsUsageError() throws {
        let run = try run(["--nonsense"])
        XCTAssertEqual(run.status, 2)
        XCTAssertTrue(run.stderr.contains("不认识的参数"), run.stderr)
    }
}

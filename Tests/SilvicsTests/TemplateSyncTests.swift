import XCTest
@testable import Silvics

/// 日记模板跨设备同步（issue #73）。
///
/// 模板不是库里的行，真相是 vault 里的 `templates/<名字>.md`。
/// 这里用 bare 仓库 + 两个 vault 目录模拟两台设备，只断言磁盘上的结果：
/// 面板读的就是磁盘（`JournalTemplates.load`），所以磁盘对就是同步对。
final class TemplateSyncTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("silvics-tpl-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - 夹具

    private func makeBareRepo() throws -> URL {
        let url = root.appendingPathComponent("remote.git", isDirectory: true)
        try git(at: root, ["init", "--bare", "-q", "-b", "main", url.path])
        return url
    }

    @discardableResult
    private func git(at dir: URL, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_AUTHOR_NAME"] = "测试"
        env["GIT_AUTHOR_EMAIL"] = "t@example.com"
        env["GIT_COMMITTER_NAME"] = "测试"
        env["GIT_COMMITTER_EMAIL"] = "t@example.com"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        if p.terminationStatus != 0 {
            throw NSError(domain: "git", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: out])
        }
        return out
    }

    private struct Device {
        var repo: GRDBNoteRepository
        var sync: VaultSync
        var vault: URL
    }

    private func makeDevice(_ name: String, remote: URL) throws -> Device {
        let vault = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let repo = GRDBNoteRepository(db: try AppDatabase.makeInMemory(), vaultURL: vault)
        var settings = SyncSettings()
        settings.vaultPath = vault.path
        settings.remoteURL = remote.path
        settings.authorName = name
        settings.authorEmail = "\(name)@example.com"
        return Device(repo: repo, sync: VaultSync(repo: repo, settings: settings), vault: vault)
    }

    private func template(named name: String, on device: Device) -> JournalTemplate? {
        JournalTemplates.load(in: device.vault).first { $0.name == name }
    }

    /// 模板正文。文件末尾的换行是文件格式的一部分，语义比较先裁掉。
    private func body(named name: String, on device: Device) -> String? {
        template(named: name, on: device)?.body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func templatePath(_ name: String, on device: Device) -> URL {
        device.vault
            .appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
            .appendingPathComponent("\(name).md")
    }

    private func templateNames(on device: Device) -> [String] {
        JournalTemplates.load(in: device.vault).map(\.name).sorted()
    }

    // MARK: - 用例

    /// A 建的模板要能到 B。B 拉完再推一次，A 那份不能因此消失。
    ///
    /// 后半段是回归点：合并用 `git merge -s ours`，树取我方；
    /// 只在远端存在的模板不会自动进工作区，B 推回去就把远端那份删了。
    func testTemplateCreatedOnOneDeviceArrivesOnOtherAndSurvivesSecondRound() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)

        _ = try JournalTemplates.create(name: "工作", order: "1", body: "- [ ] 写测试", in: a.vault)
        _ = try a.sync.sync()

        let reportB = try b.sync.sync()
        let pulled = try XCTUnwrap(template(named: "工作", on: b), "B 没收到模板。同步报告：\(reportB.summary)")
        XCTAssertEqual(pulled.order, 1)
        XCTAssertEqual(pulled.body, "- [ ] 写测试\n")
        XCTAssertEqual(reportB.templatesSynced, 1, reportB.summary)

        // 拉进来的字节要和远端一致，否则 B 一推回去就是「有改动」，每次同步都产生一次空提交。
        let dirty = try git(at: b.vault, ["status", "--porcelain", "--", "templates"])
        XCTAssertEqual(dirty.trimmingCharacters(in: .whitespacesAndNewlines), "")

        // B 推回去，A 再拉一次：模板在两边都还在，内容不变。
        _ = try b.sync.sync()
        _ = try a.sync.sync()

        XCTAssertEqual(templateNames(on: a), ["工作"])
        XCTAssertEqual(templateNames(on: b), ["工作"])
        XCTAssertEqual(body(named: "工作", on: a), "- [ ] 写测试")
        XCTAssertEqual(body(named: "工作", on: b), "- [ ] 写测试")
    }

    func testTemplateBodyEditArrivesOnOtherDevice() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)

        _ = try JournalTemplates.create(name: "复盘", order: "1", body: "- [ ] 老内容", in: a.vault)
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        let onB = try XCTUnwrap(template(named: "复盘", on: b))
        _ = try JournalTemplates.update(onB, name: "复盘", order: "1", body: "- [ ] 新内容", in: b.vault)
        _ = try b.sync.sync()
        _ = try a.sync.sync()

        XCTAssertEqual(body(named: "复盘", on: a), "- [ ] 新内容")
    }

    /// 两边改不同的行：直接合并，两边内容一致，不报冲突。
    func testDisjointTemplateEditsMergeCleanly() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)

        let base = "- [ ] 一\n- [ ] 二\n- [ ] 三"
        _ = try JournalTemplates.create(name: "工作", order: "1", body: base, in: a.vault)
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        _ = try JournalTemplates.update(
            try XCTUnwrap(template(named: "工作", on: a)), name: "工作", order: "1",
            body: "- [ ] 一改\n- [ ] 二\n- [ ] 三", in: a.vault
        )
        _ = try JournalTemplates.update(
            try XCTUnwrap(template(named: "工作", on: b)), name: "工作", order: "1",
            body: "- [ ] 一\n- [ ] 二\n- [ ] 三改", in: b.vault
        )
        _ = try a.sync.sync()
        let report = try b.sync.sync()
        _ = try a.sync.sync()

        XCTAssertTrue(report.conflicts.isEmpty, "不该有冲突：\(report.conflicts)")
        let expected = "- [ ] 一改\n- [ ] 二\n- [ ] 三改"
        XCTAssertEqual(body(named: "工作", on: a), expected)
        XCTAssertEqual(body(named: "工作", on: b), expected)

        // 合并结果只多一个结尾换行，不叠出空行。
        let text = try String(contentsOf: templatePath("工作", on: b), encoding: .utf8)
        XCTAssertTrue(text.hasSuffix("三改\n"), text)
        XCTAssertFalse(text.hasSuffix("\n\n"), text)
    }

    /// 两边改同一行：保留本地、留档两份、报冲突，且不往文件里写 `<<<<<<<`。
    func testSameLineTemplateConflictKeepsLocalAndArchives() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)

        _ = try JournalTemplates.create(name: "复盘", order: "1", body: "今天做了甲", in: a.vault)
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        _ = try JournalTemplates.update(
            try XCTUnwrap(template(named: "复盘", on: a)), name: "复盘", order: "1",
            body: "今天做了乙", in: a.vault
        )
        _ = try JournalTemplates.update(
            try XCTUnwrap(template(named: "复盘", on: b)), name: "复盘", order: "1",
            body: "今天做了丙", in: b.vault
        )
        _ = try a.sync.sync()
        let report = try b.sync.sync()

        XCTAssertEqual(report.conflicts.count, 1, "应当报 1 处冲突：\(report.conflicts)")
        XCTAssertEqual(body(named: "复盘", on: b), "今天做了丙")

        let archived = try FileManager.default.contentsOfDirectory(
            atPath: b.vault.appendingPathComponent(VaultFormat.conflictsDir, isDirectory: true).path
        )
        XCTAssertTrue(archived.contains { $0.contains("local") && $0.hasSuffix(".md") }, "\(archived)")
        XCTAssertTrue(archived.contains { $0.contains("remote") && $0.hasSuffix(".md") }, "\(archived)")

        let text = try String(contentsOf: templatePath("复盘", on: b), encoding: .utf8)
        XCTAssertFalse(text.contains("<<<<<<<"))
    }

    /// 远端删、本地没改：本地跟着删。
    func testRemoteTemplateDeleteRemovesUnchangedLocal() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)

        _ = try JournalTemplates.create(name: "临时", order: "2", body: "用完就删", in: a.vault)
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        XCTAssertTrue(FileManager.default.fileExists(atPath: templatePath("临时", on: b).path))

        try JournalTemplates.delete(try XCTUnwrap(template(named: "临时", on: a)), in: a.vault)
        _ = try a.sync.sync()
        let report = try b.sync.sync()

        XCTAssertTrue(report.conflicts.isEmpty, "\(report.conflicts)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: templatePath("临时", on: b).path))
        XCTAssertEqual(templateNames(on: b), [])
    }

    /// 远端删、本地改过：保留本地并报冲突。
    func testRemoteTemplateDeleteKeepsLocallyEditedCopy() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)

        _ = try JournalTemplates.create(name: "临时", order: "2", body: "原始", in: a.vault)
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        _ = try JournalTemplates.update(
            try XCTUnwrap(template(named: "临时", on: b)), name: "临时", order: "2",
            body: "本机改过", in: b.vault
        )
        try JournalTemplates.delete(try XCTUnwrap(template(named: "临时", on: a)), in: a.vault)
        _ = try a.sync.sync()
        let report = try b.sync.sync()

        XCTAssertEqual(report.conflicts.count, 1, "\(report.conflicts)")
        XCTAssertEqual(body(named: "临时", on: b), "本机改过")
    }

    /// 改名（写新文件 + 删旧文件）也要两端一致。
    func testTemplateRenameArrivesOnOtherDevice() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)

        _ = try JournalTemplates.create(name: "旧名", order: "1", body: "- [ ] 事项", in: a.vault)
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        _ = try JournalTemplates.update(
            try XCTUnwrap(template(named: "旧名", on: a)), name: "新名", order: "1",
            body: "- [ ] 事项", in: a.vault
        )
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        XCTAssertEqual(templateNames(on: b), ["新名"])
        XCTAssertEqual(body(named: "新名", on: b), "- [ ] 事项")
        XCTAssertEqual(templateNames(on: a), ["新名"])
    }

    /// manifest 要带模板：条数与整篇哈希。schema 已经升到 4。
    func testManifestCarriesTemplates() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        _ = try JournalTemplates.create(name: "工作", order: "1", body: "- [ ] 一", in: a.vault)
        _ = try a.sync.sync()

        let data = try Data(contentsOf: a.vault.appendingPathComponent(VaultFormat.manifestName))
        let manifest = try XCTUnwrap(VaultFormat.decodeManifest(data))
        XCTAssertEqual(manifest.schema, VaultFormat.manifestSchema)
        XCTAssertEqual(manifest.templates.map(\.name), ["工作.md"])
        let text = try String(contentsOf: templatePath("工作", on: a), encoding: .utf8)
        XCTAssertEqual(manifest.templates.first?.hash, VaultFormat.templateHash(text))
    }

    /// 校验要能查出模板缺失、多出与哈希不一致。
    func testVerifyReportsTemplateProblems() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        _ = try JournalTemplates.create(name: "工作", order: "1", body: "- [ ] 一", in: a.vault)
        _ = try a.sync.sync()
        let clean = try a.sync.verify()
        XCTAssertTrue(clean.ok, "\(clean.problems)")

        try FileManager.default.removeItem(at: templatePath("工作", on: a))
        let missing = try a.sync.verify()
        XCTAssertFalse(missing.ok)
        XCTAssertTrue(missing.problems.contains { $0.contains("模板") }, "\(missing.problems)")

        _ = try JournalTemplates.create(name: "多出来的", order: "2", body: "", in: a.vault)
        let extra = try a.sync.verify()
        XCTAssertTrue(extra.problems.contains { $0.contains("模板") }, "\(extra.problems)")
    }
}

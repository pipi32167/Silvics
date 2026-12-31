import XCTest
@testable import Silvics

/// issue #115: Mac 同步层与 iOS/另一台 Mac 的文件兼容与保护。
final class Issue115SyncCompatibilityTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("silvics-115-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private struct Device {
        var repo: GRDBNoteRepository
        var sync: VaultSync
        var vault: URL
    }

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

    private func makeDevice(_ name: String, remote: URL, syncClips: Bool = true) throws -> Device {
        let vault = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let repo = GRDBNoteRepository(db: try AppDatabase.makeInMemory(), vaultURL: vault)
        var settings = SyncSettings()
        settings.vaultPath = vault.path
        settings.remoteURL = remote.path
        settings.authorName = name
        settings.authorEmail = "\(name)@example.com"
        settings.syncClips = syncClips
        return Device(repo: repo, sync: VaultSync(repo: repo, settings: settings), vault: vault)
    }

    private func remoteHead(_ remote: URL) throws -> String {
        try git(at: root, ["--git-dir", remote.path, "rev-parse", "refs/heads/main"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func remoteFile(_ remote: URL, _ path: String) throws -> Data? {
        let result = runGitData(at: root, ["--git-dir", remote.path, "show", "refs/heads/main:\(path)"])
        return result.status == 0 ? result.data : nil
    }

    private func remoteTree(_ remote: URL) throws -> [String] {
        try git(at: root, ["--git-dir", remote.path, "ls-tree", "-r", "--name-only", "refs/heads/main"])
            .split(separator: "\n").map(String.init)
    }

    private struct GitDataResult {
        var status: Int32
        var data: Data
    }

    private func runGitData(at dir: URL, _ args: [String]) -> GitDataResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = dir
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return GitDataResult(status: -1, data: Data()) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return GitDataResult(status: p.terminationStatus, data: data)
    }

    private func writeVaultFile(_ device: Device, _ relative: String, _ data: Data) throws {
        let url = device.vault.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func readVaultFile(_ device: Device, _ relative: String) throws -> Data? {
        let url = device.vault.appendingPathComponent(relative)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    private func conflictArchiveContents(_ device: Device) throws -> [Data] {
        let dir = device.vault.appendingPathComponent(VaultFormat.conflictsDir, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return try names.compactMap { name in
            try? Data(contentsOf: dir.appendingPathComponent(name))
        }
    }

    private func mergeBase(_ device: Device) throws -> String {
        try git(at: device.vault, ["merge-base", "HEAD", "origin/main"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func baseData(_ device: Device, id: String) throws -> Data? {
        let url = device.vault.appendingPathComponent(VaultFormat.baseDir, isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: id))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    private func editBody(_ device: Device, id: String, body: String) throws {
        guard var note = try device.repo.note(id: id) else {
            XCTFail("missing note \(id)")
            return
        }
        note.body = body
        _ = try device.repo.save(note)
    }

    // MARK: - 附件与未识别文件

    func testRemoteNewAndModifiedBinaryAttachmentsAndUnknownFilesSurviveMergeAndPush() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "附件与未识别文件同步基线")
        try writeVaultFile(a, "attachments/base/keep.bin", Data([1, 2, 3]))
        try writeVaultFile(a, "misc/opaque.dat", Data([0, 255, 10, 13]))
        try writeVaultFile(a, "agent/memory.md", Data("记忆 v1\n".utf8))
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        XCTAssertEqual(try readVaultFile(b, "attachments/base/keep.bin"), Data([1, 2, 3]))

        let baseV2 = Data([9, 0, 255, 1, 2])
        try writeVaultFile(a, "attachments/base/keep.bin", baseV2)
        try writeVaultFile(a, "attachments/new/pic.png", Data([0x89, 0x50, 0x4E, 0x47, 0, 255]))
        try writeVaultFile(a, "misc/opaque.dat", Data([7, 0, 8]))
        try writeVaultFile(a, "misc/新文件.bin", Data([42, 0, 43]))
        _ = try a.sync.sync()

        try editBody(b, id: note.id, body: "B 本地正文，触发合并推送")
        let report = try b.sync.sync()
        XCTAssertTrue(report.conflicts.isEmpty, report.conflicts.joined(separator: " / "))
        XCTAssertTrue(report.pushed, report.summary)
        XCTAssertEqual(try readVaultFile(b, "attachments/base/keep.bin"), baseV2)
        XCTAssertEqual(try readVaultFile(b, "attachments/new/pic.png"), Data([0x89, 0x50, 0x4E, 0x47, 0, 255]))
        XCTAssertEqual(try readVaultFile(b, "misc/opaque.dat"), Data([7, 0, 8]))
        XCTAssertEqual(try readVaultFile(b, "misc/新文件.bin"), Data([42, 0, 43]))
        XCTAssertEqual(try remoteFile(remote, "attachments/base/keep.bin"), baseV2)
        XCTAssertEqual(try remoteFile(remote, "attachments/new/pic.png"), Data([0x89, 0x50, 0x4E, 0x47, 0, 255]))
        XCTAssertEqual(try remoteFile(remote, "misc/opaque.dat"), Data([7, 0, 8]))
        XCTAssertEqual(try remoteFile(remote, "misc/新文件.bin"), Data([42, 0, 43]))

        // 第二次同步不丢、也不产生额外提交。
        let head = try remoteHead(remote)
        let again = try b.sync.sync()
        XCTAssertFalse(again.pushed, again.summary)
        XCTAssertEqual(try remoteHead(remote), head)
        XCTAssertEqual(try remoteFile(remote, "attachments/new/pic.png"), Data([0x89, 0x50, 0x4E, 0x47, 0, 255]))
    }

    func testRemoteDeletedUnknownFileRemovesUnchangedLocalAndBlocksLocalEdit() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        _ = try a.repo.create(title: "未识别文件删除基线")
        try writeVaultFile(a, "misc/remove.bin", Data([1, 1]))
        try writeVaultFile(a, "misc/edited.bin", Data([2, 2]))
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        try FileManager.default.removeItem(at: a.vault.appendingPathComponent("misc/remove.bin"))
        try FileManager.default.removeItem(at: a.vault.appendingPathComponent("misc/edited.bin"))
        _ = try a.sync.sync()
        try writeVaultFile(b, "misc/edited.bin", Data([3, 3]))
        let report = try b.sync.sync()

        XCTAssertTrue(report.conflicts.contains { $0.contains("misc/edited.bin") }, report.conflicts.joined(separator: " / "))
        XCTAssertFalse(report.pushed)
        let remoteBefore = try remoteHead(remote)
        XCTAssertEqual(try readVaultFile(b, "misc/edited.bin"), Data([3, 3]), "本机改过要保留")
        XCTAssertEqual(try readVaultFile(b, "misc/remove.bin"), Data([1, 1]), "有冲突时整轮不写回")
        XCTAssertNil(try remoteFile(remote, "misc/remove.bin"))
        XCTAssertNil(try remoteFile(remote, "misc/edited.bin"), "冲突阻断时不能把本机版本推上去")

        let again = try VaultSync(repo: b.repo, settings: b.sync.settings).sync()
        XCTAssertEqual(again.conflicts.count, report.conflicts.count)
        XCTAssertFalse(again.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteBefore)

        try writeVaultFile(b, "misc/edited.bin", Data([3, 3, 4]))
        XCTAssertTrue(try b.sync.acknowledgeConflictResolution(filePath: "misc/edited.bin"))
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, resolved.conflicts.joined(separator: " / "))
        XCTAssertTrue(resolved.pushed)
        XCTAssertNil(try readVaultFile(b, "misc/remove.bin"), "冲突解决后本机没改的删除跟随远端")
        XCTAssertEqual(try readVaultFile(b, "misc/edited.bin"), Data([3, 3, 4]))
        XCTAssertEqual(try remoteFile(remote, "misc/edited.bin"), Data([3, 3, 4]))
        XCTAssertNil(try remoteFile(remote, "misc/remove.bin"))
    }

    func testUnsafeRemotePathsAndLocalSymlinksBlockSyncWithoutWritingOutsideVault() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "不安全路径阻断基线")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        // A 用强制暂存把一个内部目录路径塞进远端（模拟恶意/异常仓库）。
        try writeVaultFile(a, ".base/poison.md", Data("poison\n".utf8))
        try git(at: a.vault, ["add", "-f", ".base/poison.md"])
        try git(at: a.vault, ["commit", "-q", "-m", "poison path"])
        try git(at: a.vault, ["push", "-q", "origin", "main"])
        let poisonHead = try remoteHead(remote)
        try editBody(b, id: note.id, body: "B 本地修改不能推")

        XCTAssertThrowsError(try b.sync.sync(), "内部目录路径必须阻断同步")
        XCTAssertFalse(FileManager.default.fileExists(atPath: b.vault.appendingPathComponent(".base/poison.md").path))
        XCTAssertEqual(try remoteHead(remote), poisonHead, "不安全路径不能触发推送")
        XCTAssertEqual(try b.repo.note(id: note.id)?.body, "B 本地修改不能推")

        // 本地符号链接指向 vault 外：远端往该路径写文件必须被拦住。
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: b.vault.appendingPathComponent("misc"), withDestinationURL: outside
        )
        try writeVaultFile(a, "misc/escape.bin", Data([0, 255]))
        _ = try a.sync.sync()
        let beforeSymlink = try remoteHead(remote)
        XCTAssertThrowsError(try b.sync.sync(), "符号链接父目录不能被远端写入")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("escape.bin").path))
        XCTAssertEqual(try remoteHead(remote), beforeSymlink)
    }

    // MARK: - 冲突阻断与恢复

    func testConflictBlocksPushKeepsBaseProtectedAcrossRepeatsAndResolves() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "冲突需阻断且可解决")
        try editBody(a, id: note.id, body: "a\nb\nc\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        let originalBase = try XCTUnwrap(try baseData(b, id: note.id))

        try editBody(a, id: note.id, body: "a\nA 改\nc\n")
        _ = try a.sync.sync()
        let remoteAtConflict = try remoteHead(remote)
        let mergeBaseAtConflict = try mergeBase(b)

        try editBody(b, id: note.id, body: "a\nB 改\nc\n")
        let first = try b.sync.sync()
        XCTAssertEqual(first.conflicts.count, 1, first.summary)
        XCTAssertFalse(first.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteAtConflict, "冲突不得推送")
        XCTAssertEqual(try mergeBase(b), mergeBaseAtConflict, "冲突不得前移共同基线")
        XCTAssertEqual(try baseData(b, id: note.id), originalBase, ".base 不得前移")
        XCTAssertEqual(try b.repo.note(id: note.id)?.body, "a\nB 改\nc\n")
        let archives = try conflictArchiveContents(b)
        XCTAssertEqual(archives.count, 2)
        XCTAssertTrue(archives.contains { String(data: $0, encoding: .utf8)?.contains("A 改") == true })
        XCTAssertTrue(archives.contains { String(data: $0, encoding: .utf8)?.contains("B 改") == true })
        let headAfterFirst = try git(at: b.vault, ["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)

        let secondSync = VaultSync(repo: b.repo, settings: b.sync.settings)
        let second = try secondSync.sync()
        XCTAssertEqual(second.conflicts.count, 1, "重复同步仍受保护")
        XCTAssertFalse(second.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteAtConflict)
        XCTAssertEqual(try mergeBase(b), mergeBaseAtConflict)
        XCTAssertEqual(try baseData(b, id: note.id), originalBase)
        XCTAssertEqual(try conflictArchiveContents(b).count, 2, "重复同步不重复堆归档")
        XCTAssertEqual(try git(at: b.vault, ["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines), headAfterFirst)
        let oldConflict = try XCTUnwrap(secondSync.lastConflicts.first)

        // 普通再编辑（改元数据/时间戳）不能当成已解决，仍必须阻断。
        var metadataEdit = try XCTUnwrap(try b.repo.note(id: note.id))
        metadataEdit.status = .evergreen
        _ = try b.repo.save(metadataEdit)
        let metadataReport = try b.sync.sync()
        XCTAssertEqual(metadataReport.conflicts.count, 1, "只改元数据不能解除冲突：\(metadataReport.conflicts)")
        XCTAssertFalse(metadataReport.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteAtConflict)
        XCTAssertEqual(try b.repo.note(id: note.id)?.status, .evergreen)

        // 普通再编辑正文不能当成已解决，仍必须阻断。
        try editBody(b, id: note.id, body: "a\nB 普通再编辑\nc\n")
        let ordinary = try b.sync.sync()
        XCTAssertEqual(ordinary.conflicts.count, 1, "普通编辑不能解除冲突：\(ordinary.conflicts)")
        XCTAssertFalse(ordinary.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteAtConflict)
        XCTAssertEqual(try mergeBase(b), mergeBaseAtConflict)
        XCTAssertEqual(try baseData(b, id: note.id), originalBase)
        XCTAssertEqual(try b.repo.note(id: note.id)?.body, "a\nB 普通再编辑\nc\n")
        let ordinaryConflict = try XCTUnwrap(b.sync.lastConflicts.first)

        // 用现有冲突面板的动作：把合并后正文保存到本地笔记，显式确认后再同步。
        let mergedBody = "a\nA 改 + B 改\nc\n"
        try editBody(b, id: note.id, body: mergedBody)
        XCTAssertFalse(try b.sync.acknowledgeConflictResolution(oldConflict, resolvedBody: mergedBody),
                       "旧版本的成功冲突凭据不能解除新冲突")
        XCTAssertTrue(try b.sync.acknowledgeConflictResolution(ordinaryConflict, resolvedBody: mergedBody))
        XCTAssertFalse(try b.sync.acknowledgeConflictResolution(ordinaryConflict, resolvedBody: "a\n改坏了\nc\n"),
                       "确认文本必须与实际保存结果一致")
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, resolved.conflicts.joined(separator: " / "))
        XCTAssertTrue(resolved.pushed, resolved.summary)
        XCTAssertEqual(try remoteFile(remote, "notes/\(note.id).md"), try readVaultFile(b, "notes/\(note.id).md"))
        XCTAssertEqual(
            String(data: try XCTUnwrap(try remoteFile(remote, "notes/\(note.id).md")), encoding: .utf8)?.contains("A 改 + B 改"),
            true
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: b.vault.appendingPathComponent(".base/.pending-conflicts.json").path))

        _ = try a.sync.sync()
        XCTAssertEqual(try a.repo.note(id: note.id)?.body, "a\nA 改 + B 改\nc\n")
        _ = try b.sync.sync()
        let noop = try b.sync.sync()
        XCTAssertTrue(noop.conflicts.isEmpty)
        XCTAssertFalse(noop.pushed, noop.summary)
    }

    func testConflictBlocksAllRemoteWritesAndRemoteRechangeRequiresNewResolution() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let conflictNote = try a.repo.create(title: "冲突笔记一")
        let otherNote = try a.repo.create(title: "可自动合并笔记二")
        try editBody(a, id: conflictNote.id, body: "a\nb\nc\n")
        try editBody(a, id: otherNote.id, body: "原正文\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        try editBody(a, id: conflictNote.id, body: "a\nA1\nc\n")
        try editBody(a, id: otherNote.id, body: "原正文\nA 追加\n")
        _ = try a.sync.sync()
        let remoteAfterA = try remoteHead(remote)
        let otherBaseBefore = try XCTUnwrap(try baseData(b, id: otherNote.id))

        try editBody(b, id: conflictNote.id, body: "a\nB1\nc\n")
        let report = try b.sync.sync()
        XCTAssertEqual(report.conflicts.count, 1)
        let firstConflict = try XCTUnwrap(b.sync.lastConflicts.first)
        XCTAssertFalse(report.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteAfterA)
        XCTAssertEqual(try b.repo.note(id: otherNote.id)?.body, "原正文\n", "有冲突时不能部分应用其它远端改动")
        XCTAssertEqual(try baseData(b, id: otherNote.id), otherBaseBefore, "其它笔记的 base 也不能前移")

        // 远端在冲突后又改了一次：本地旧冲突解决作废，重新阻断。
        try editBody(a, id: conflictNote.id, body: "a\nA2\nc\n")
        _ = try a.sync.sync()
        let remoteAfterA2 = try remoteHead(remote)
        try editBody(b, id: conflictNote.id, body: "a\nA1 + B1\nc\n")
        let stale = try b.sync.sync()
        XCTAssertEqual(stale.conflicts.count, 1)
        XCTAssertFalse(try b.sync.acknowledgeConflictResolution(firstConflict, resolvedBody: "a\nA1 + B1\nc\n"),
                       "旧版本冲突不能解除远端已更新的冲突")
        let staleConflict = try XCTUnwrap(b.sync.lastConflicts.first)
        XCTAssertFalse(stale.pushed, "远端又改过时不能直接采用旧合并结果")
        XCTAssertEqual(try remoteHead(remote), remoteAfterA2)
        XCTAssertEqual(try b.repo.note(id: otherNote.id)?.body, "原正文\n")

        let finalBody = "a\nA2 + B1\nc\n"
        try editBody(b, id: conflictNote.id, body: finalBody)
        XCTAssertTrue(try b.sync.acknowledgeConflictResolution(staleConflict, resolvedBody: finalBody))
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, resolved.conflicts.joined(separator: " / "))
        XCTAssertTrue(resolved.pushed)
        XCTAssertEqual(try b.repo.note(id: otherNote.id)?.body, "原正文\nA 追加\n")
        _ = try a.sync.sync()
        XCTAssertEqual(try a.repo.note(id: conflictNote.id)?.body, "a\nA2 + B1\nc\n")
        XCTAssertEqual(try a.repo.note(id: otherNote.id)?.body, "原正文\nA 追加\n")
    }

    func testBinaryFileConflictBlocksPushArchivesBytesAndResolvesByLocalChoice() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        _ = try a.repo.create(title: "二进制冲突基线")
        let original = Data([0, 1, 255])
        try writeVaultFile(a, "attachments/shared/blob.bin", original)
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        let remoteBytes = Data([10, 0, 20, 255])
        try writeVaultFile(a, "attachments/shared/blob.bin", remoteBytes)
        _ = try a.sync.sync()
        let remoteHeadBefore = try remoteHead(remote)
        let localBytes = Data([30, 0, 40, 255])
        try writeVaultFile(b, "attachments/shared/blob.bin", localBytes)

        let report = try b.sync.sync()
        XCTAssertEqual(report.conflicts.count, 1, report.conflicts.joined(separator: " / "))
        XCTAssertFalse(report.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteHeadBefore)
        XCTAssertEqual(try readVaultFile(b, "attachments/shared/blob.bin"), localBytes)
        let archived = try conflictArchiveContents(b)
        XCTAssertTrue(archived.contains(localBytes))
        XCTAssertTrue(archived.contains(remoteBytes))

        let again = try b.sync.sync()
        XCTAssertEqual(again.conflicts.count, 1)
        XCTAssertFalse(again.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteHeadBefore)

        let resolvedBytes = Data([50, 0, 60, 255])
        try writeVaultFile(b, "attachments/shared/blob.bin", resolvedBytes)
        XCTAssertTrue(try b.sync.acknowledgeConflictResolution(filePath: "attachments/shared/blob.bin"))
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, resolved.conflicts.joined(separator: " / "))
        XCTAssertTrue(resolved.pushed)
        XCTAssertEqual(try remoteFile(remote, "attachments/shared/blob.bin"), resolvedBytes)
        _ = try a.sync.sync()
        XCTAssertEqual(try readVaultFile(a, "attachments/shared/blob.bin"), resolvedBytes)
    }

    func testCorruptPendingConflictStateStopsSyncWithoutOverwriting() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "损坏冲突状态保护")
        try editBody(a, id: note.id, body: "x\ny\nz\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        try editBody(a, id: note.id, body: "x\nA\nz\n")
        _ = try a.sync.sync()
        try editBody(b, id: note.id, body: "x\nB\nz\n")
        _ = try b.sync.sync()
        let remoteBefore = try remoteHead(remote)

        let pendingURL = b.vault.appendingPathComponent(VaultFormat.baseDir, isDirectory: true)
            .appendingPathComponent(".pending-conflicts.json")
        try Data("not-json".utf8).write(to: pendingURL, options: .atomic)
        let baseBefore = try baseData(b, id: note.id)
        XCTAssertThrowsError(try b.sync.sync())
        XCTAssertEqual(try remoteHead(remote), remoteBefore)
        XCTAssertEqual(try b.repo.note(id: note.id)?.body, "x\nB\nz\n")
        XCTAssertEqual(try baseData(b, id: note.id), baseBefore)
        XCTAssertEqual(try Data(contentsOf: pendingURL), Data("not-json".utf8), "损坏记录不能被静默清掉")
    }

    // MARK: - 剪藏开关

    func testClipSyncDisabledPreservesRemoteAndReenableDoesNotSilentlyOverwrite() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "剪藏开关普通笔记")
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/issue115", title: "剪藏开关样本", body: "剪藏初始正文"
        ))
        let clipPath = VaultFormat.relativePath(id: clip.id, type: NoteTypes.clipID)
        try writeVaultFile(a, "attachments/\(clip.id)/image.bin", Data([1, 2]))
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        b.sync.settings.syncClips = false
        _ = try b.repo.updateClipBody(id: clip.id, body: "剪藏初始正文\nB 本地编辑")
        try writeVaultFile(b, "attachments/\(clip.id)/b-local.bin", Data([8, 8]))
        try editBody(b, id: note.id, body: "普通正文\nB 编辑")
        let offReport = try b.sync.sync()
        XCTAssertTrue(offReport.pushed)
        XCTAssertEqual(try remoteFile(remote, clipPath), try readVaultFile(a, clipPath))
        XCTAssertNil(try remoteFile(remote, "attachments/\(clip.id)/b-local.bin"))
        XCTAssertTrue(try readVaultFile(b, clipPath).flatMap { String(data: $0, encoding: .utf8) }?.contains("B 本地编辑") == true)

        _ = try a.repo.updateClipBody(id: clip.id, body: "剪藏初始正文\nA 远端编辑")
        try writeVaultFile(a, "attachments/\(clip.id)/a-remote.bin", Data([9, 9]))
        _ = try a.sync.sync()

        let pullOff = try b.sync.sync()
        XCTAssertTrue(pullOff.conflicts.isEmpty, pullOff.conflicts.joined(separator: " / "))
        XCTAssertTrue(try readVaultFile(b, clipPath).flatMap { String(data: $0, encoding: .utf8) }?.contains("B 本地编辑") == true,
                      "关闭时不能覆盖本地剪藏编辑")
        XCTAssertNil(try readVaultFile(b, "attachments/\(clip.id)/a-remote.bin"), "关闭时远端附件不能写进本机")
        XCTAssertEqual(try readVaultFile(b, "attachments/\(clip.id)/b-local.bin"), Data([8, 8]))
        XCTAssertNil(try remoteFile(remote, "attachments/\(clip.id)/b-local.bin"))
        XCTAssertEqual(try remoteFile(remote, "attachments/\(clip.id)/a-remote.bin"), Data([9, 9]))
        XCTAssertTrue(
            String(data: try XCTUnwrap(try remoteFile(remote, clipPath)), encoding: .utf8)?.contains("A 远端编辑") == true,
            "关闭开关的 B 推送不能把远端剪藏改回去"
        )

        // 恢复开关：远端与本地剪藏都改过，必须阻断，不能静默覆盖任何一边。
        b.sync.settings.syncClips = true
        let reopen = try b.sync.sync()
        XCTAssertEqual(reopen.conflicts.count, 1, reopen.conflicts.joined(separator: " / "))
        XCTAssertFalse(reopen.pushed)
        XCTAssertTrue(try readVaultFile(b, clipPath).flatMap { String(data: $0, encoding: .utf8) }?.contains("B 本地编辑") == true)
        XCTAssertTrue(
            String(data: try XCTUnwrap(try remoteFile(remote, clipPath)), encoding: .utf8)?.contains("A 远端编辑") == true
        )
        XCTAssertNil(try remoteFile(remote, "attachments/\(clip.id)/b-local.bin"))
        let remoteDuringConflict = try remoteHead(remote)
        let repeatReport = try b.sync.sync()
        XCTAssertEqual(repeatReport.conflicts.count, 1)
        XCTAssertFalse(repeatReport.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteDuringConflict)

        let clipConflict = try XCTUnwrap(b.sync.lastConflicts.first)
        let mergedClipBody = "剪藏初始正文\nA 远端编辑\nB 本地编辑"
        _ = try b.repo.updateClipBody(id: clip.id, body: mergedClipBody)
        XCTAssertTrue(try b.sync.acknowledgeConflictResolution(clipConflict, resolvedBody: mergedClipBody))
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, resolved.conflicts.joined(separator: " / "))
        XCTAssertTrue(resolved.pushed, resolved.summary)
        _ = try a.sync.sync()
        let finalClip = try XCTUnwrap(try a.repo.note(id: clip.id))
        XCTAssertTrue(finalClip.body.contains("A 远端编辑") && finalClip.body.contains("B 本地编辑"))
        XCTAssertEqual(try readVaultFile(a, "attachments/\(clip.id)/b-local.bin"), Data([8, 8]))
        XCTAssertEqual(try readVaultFile(a, "attachments/\(clip.id)/a-remote.bin"), Data([9, 9]))
    }

    func testReenableClipSyncPullsRemoteWhenLocalUnchangedInsteadOfOverwritingIt() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        _ = try a.repo.create(title: "恢复剪藏同步普通笔记")
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/issue115-restore", title: "恢复剪藏样本", body: "剪藏 v1"
        ))
        let clipPath = VaultFormat.relativePath(id: clip.id, type: NoteTypes.clipID)
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        b.sync.settings.syncClips = false
        _ = try a.repo.updateClipBody(id: clip.id, body: "剪藏 v2")
        try writeVaultFile(a, "attachments/\(clip.id)/a.bin", Data([1, 3]))
        _ = try a.sync.sync()
        let off = try b.sync.sync()
        XCTAssertTrue(off.conflicts.isEmpty)
        XCTAssertTrue(
            String(data: try XCTUnwrap(try readVaultFile(b, clipPath)), encoding: .utf8)?.contains("剪藏 v1") == true,
            "关闭时本机剪藏原样保留"
        )
        XCTAssertNil(try readVaultFile(b, "attachments/\(clip.id)/a.bin"))
        XCTAssertTrue(String(data: try XCTUnwrap(try remoteFile(remote, clipPath)), encoding: .utf8)?.contains("剪藏 v2") == true)

        b.sync.settings.syncClips = true
        let restore = try b.sync.sync()
        XCTAssertTrue(restore.conflicts.isEmpty, restore.conflicts.joined(separator: " / "))
        let localFile = try XCTUnwrap(try readVaultFile(b, clipPath))
        XCTAssertTrue(String(data: localFile, encoding: .utf8)?.contains("剪藏 v2") == true, "恢复时本地没改应拉入远端，而不是覆盖远端")
        XCTAssertEqual(try b.repo.note(id: clip.id)?.body, "剪藏 v2")
        XCTAssertEqual(try readVaultFile(b, "attachments/\(clip.id)/a.bin"), Data([1, 3]))
        XCTAssertTrue(String(data: try XCTUnwrap(try remoteFile(remote, clipPath)), encoding: .utf8)?.contains("剪藏 v2") == true)
        XCTAssertEqual(try remoteFile(remote, "attachments/\(clip.id)/a.bin"), Data([1, 3]))
    }
    // MARK: - 删除与元数据编辑

    func testRemoteDeleteWithLocalMetadataOnlyEditBlocksAndKeepsLocal() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "远端删本地只改元数据")
        try editBody(a, id: note.id, body: "共同正文\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        var local = try XCTUnwrap(try b.repo.note(id: note.id))
        local.status = .evergreen
        _ = try b.repo.save(local)
        try a.repo.delete(id: note.id)
        try a.sync.removeFromVault(id: note.id)
        _ = try a.sync.sync()
        let remoteAfterDelete = try remoteHead(remote)

        let report = try b.sync.sync()
        XCTAssertTrue(report.conflicts.contains { $0.contains("远端已删除") }, report.conflicts.joined(separator: " / "))
        XCTAssertFalse(report.pushed)
        XCTAssertEqual(try remoteHead(remote), remoteAfterDelete)
        XCTAssertEqual(try b.repo.note(id: note.id)?.status, .evergreen, "只改元数据也要保留本机")
        XCTAssertEqual(try b.repo.note(id: note.id)?.body, "共同正文\n")
        XCTAssertNil(try remoteFile(remote, "notes/\(note.id).md"), "冲突阻断时不能把本地推回去")

        XCTAssertTrue(try b.sync.acknowledgeConflictResolution(noteID: note.id))
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, resolved.conflicts.joined(separator: " / "))
        XCTAssertTrue(resolved.pushed)
        let restored = try VaultFormat.decode(
            String(decoding: try XCTUnwrap(try remoteFile(remote, "notes/\(note.id).md")), as: UTF8.self)
        )
        XCTAssertEqual(restored.status, .evergreen)
        _ = try a.sync.sync()
        XCTAssertEqual(try a.repo.note(id: note.id)?.status, .evergreen)
    }

    func testLocalDeleteWithRemoteMetadataOnlyEditResurrectsRemoteInsteadOfLosingEdit() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "本地删远端只改元数据")
        try editBody(a, id: note.id, body: "共同正文\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        var remoteNote = try XCTUnwrap(try a.repo.note(id: note.id))
        remoteNote.status = .evergreen
        _ = try a.repo.save(remoteNote)
        _ = try a.sync.sync()

        try b.repo.delete(id: note.id)
        try b.sync.removeFromVault(id: note.id)
        let report = try b.sync.sync()
        XCTAssertTrue(report.conflicts.isEmpty, report.conflicts.joined(separator: " / "))
        XCTAssertEqual(try b.repo.note(id: note.id)?.status, .evergreen, "远端只改元数据也要复活，不能按正文相同尊重删除")
        XCTAssertNotNil(try remoteFile(remote, "notes/\(note.id).md"))
        _ = try a.sync.sync()
        XCTAssertEqual(try a.repo.note(id: note.id)?.status, .evergreen)
    }
    func testConflictResolvesWhenLocalContentBecomesIdenticalToRemote() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "两端内容一致可直接解除")
        try editBody(a, id: note.id, body: "1\n2\n3\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        try editBody(a, id: note.id, body: "1\nA\n3\n")
        _ = try a.sync.sync()
        try editBody(b, id: note.id, body: "1\nB\n3\n")
        let conflict = try b.sync.sync()
        XCTAssertEqual(conflict.conflicts.count, 1)

        try editBody(b, id: note.id, body: "1\nA\n3\n")
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, resolved.conflicts.joined(separator: " / "))
        XCTAssertEqual(try b.repo.note(id: note.id)?.body, "1\nA\n3\n")
        XCTAssertTrue(
            String(data: try XCTUnwrap(try remoteFile(remote, "notes/\(note.id).md")), encoding: .utf8)?
                .contains("1\nA\n3\n") == true
        )
        let again = try b.sync.sync()
        XCTAssertTrue(again.conflicts.isEmpty)
        XCTAssertFalse(again.pushed, again.summary)
    }
}

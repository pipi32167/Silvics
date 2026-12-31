import XCTest
@testable import Silvics

/// issue #115：Mac 同步冲突的「显式采用结果」接线与暂停状态。
///
/// 用真实 `VaultSync` + `AppState.applyConflictResolution` / `performSyncWork` 走完整链路：
/// - 显式采用合并结果后要确认 pending 冲突，随后同步才能推送；
/// - 冲突后普通编辑不算已解决，旧面板不能覆盖后来改的本地正文；
/// - 远端冲突版本变了导致确认失败时不能清掉冲突、不能提交，本地正文保留；
/// - 任何冲突（含没有「采用结果」按钮的模板 / 附件 / 删除 / 元数据）都让同步暂停：
///   不推进成功时间、不自动重试，校验 / 导出不误清，手动同步仍可复核。
@MainActor
final class Issue115ConflictResolutionTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("silvics-115-app-conflict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private struct Device {
        var repo: GRDBNoteRepository
        var settings: SyncSettings
        var sync: VaultSync
        var vault: URL
    }

    private func makeBareRepo(_ name: String = "remote") throws -> URL {
        let url = root.appendingPathComponent("\(name).git", isDirectory: true)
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

    private func makeDevice(_ name: String, remote: URL) throws -> Device {
        let vault = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let repo = GRDBNoteRepository(db: try AppDatabase.makeInMemory(), vaultURL: vault)
        var settings = SyncSettings()
        settings.vaultPath = vault.path
        settings.remoteURL = remote.path
        settings.authorName = name
        settings.authorEmail = "\(name)@example.com"
        return Device(repo: repo, settings: settings, sync: VaultSync(repo: repo, settings: settings), vault: vault)
    }

    private func editBody(_ device: Device, id: String, body: String) throws {
        var note = try XCTUnwrap(try device.repo.note(id: id))
        note.body = body
        _ = try device.repo.save(note)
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

    private func remoteBody(_ remote: URL, noteID: String) throws -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["--git-dir", remote.path, "show", "refs/heads/main:notes/\(noteID).md"]
        p.currentDirectoryURL = root
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else { return nil }
        return try VaultFormat.decode(text).body
    }

    private func waitUntil(
        _ label: String,
        timeout: TimeInterval = 5,
        _ condition: () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("等待超时：\(label)", file: file, line: line)
    }

    /// 建好两台设备与一篇冲突笔记。返回 B 的冲突与 B 侧 AppState。
    private func makeConflict(
        remote: URL
    ) throws -> (a: Device, b: Device, noteID: String, conflict: VaultConflict, app: AppState) {
        let a = try makeDevice("device-a", remote: remote)
        let b = try makeDevice("device-b", remote: remote)
        let note = try a.repo.create(title: "冲突笔记")
        // 与仓库既有同步夹具一致：先有共同基线正文，再两边改同一段。
        try editBody(a, id: note.id, body: "a\nb\nc\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        try editBody(a, id: note.id, body: "a\nA 改\nc\n")
        _ = try a.sync.sync()
        try editBody(b, id: note.id, body: "a\nB 改\nc\n")
        let report = try b.sync.sync()
        XCTAssertEqual(report.conflicts.count, 1, "两改同一段要报冲突：\(report.conflicts)")
        XCTAssertFalse(report.pushed)
        let conflict = try XCTUnwrap(b.sync.lastConflicts.first)

        let app = AppState(repo: b.repo, appearance: AppearanceSettings())
        app.debugSetSyncSettings(b.settings)
        app.debugSetConflicts(b.sync.lastConflicts)
        return (a, b, note.id, conflict, app)
    }

    // MARK: - 显式解决后能推送

    func testApplyConflictResolutionAcknowledgesPendingAndPushes() async throws {
        let remote = try makeBareRepo()
        let (_, b, noteID, conflict, app) = try makeConflict(remote: remote)
        let merged = "a\nA 改 + B 改\nc\n"

        XCTAssertNil(
            app.applyConflictResolution(conflict, body: merged),
            "显式采用合并结果是合法解决动作"
        )
        XCTAssertTrue(app.syncConflicts.isEmpty, "确认成功后界面冲突列表清掉")
        XCTAssertFalse(app.isSyncPaused, "没有别的阻断就不再暂停")
        await waitUntil("后台提交完成") {
            ((try? self.git(at: b.vault, ["log", "-1", "--oneline"])) ?? "").contains("resolve:")
        }

        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, "确认过的冲突不再阻断：\(resolved.conflicts)")
        XCTAssertTrue(resolved.pushed, resolved.summary)
        XCTAssertEqual(try remoteBody(remote, noteID: noteID), merged)
    }

    // MARK: - 普通编辑与旧面板

    func testOrdinaryEditAfterConflictIsNotResolvedAndOldPanelCannotOverwrite() async throws {
        let remote = try makeBareRepo()
        let (_, b, noteID, oldConflict, app) = try makeConflict(remote: remote)

        // 冲突后普通编辑正文（没有走「采用结果」）。
        let ordinary = "a\nB 普通再编辑\nc\n"
        try editBody(b, id: noteID, body: ordinary)
        let report = try b.sync.sync()
        XCTAssertEqual(report.conflicts.count, 1, "普通编辑不能当成已解决")
        XCTAssertFalse(report.pushed)
        let latest = try XCTUnwrap(b.sync.lastConflicts.first)
        app.debugSetConflicts([latest])
        let headBefore = try git(at: b.vault, ["rev-parse", "HEAD"])

        // 旧面板拿着冲突前的 ours 来覆盖：必须拒绝，正文保持普通编辑后的内容。
        let error = app.applyConflictResolution(oldConflict, body: "a\nA 改 + B 改\nc\n")
        XCTAssertNotNil(error, "旧冲突面板不能覆盖冲突后改过的本地正文")
        XCTAssertEqual(try b.repo.note(id: noteID)?.body, ordinary, "本地正文不能被旧结果覆盖")
        XCTAssertEqual(app.syncConflicts.count, 1, "确认失败不能误清冲突")
        XCTAssertEqual(try git(at: b.vault, ["rev-parse", "HEAD"]), headBefore, "失败不应产生解决提交")
        let still = try b.sync.sync()
        XCTAssertEqual(still.conflicts.count, 1, "未显式采用前同步继续阻断")
        XCTAssertFalse(still.pushed)

        // 用最新冲突再显式采用，才能解决并推送。
        let latestAgain = try XCTUnwrap(b.sync.lastConflicts.first)
        app.debugSetConflicts([latestAgain])
        let merged = "a\nA 改 + B 普通再编辑\nc\n"
        XCTAssertNil(app.applyConflictResolution(latestAgain, body: merged))
        await waitUntil("后台提交完成") {
            ((try? self.git(at: b.vault, ["log", "-1", "--oneline"])) ?? "").contains("resolve:")
        }
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, "\(resolved.conflicts)")
        XCTAssertTrue(resolved.pushed, resolved.summary)
        XCTAssertEqual(try remoteBody(remote, noteID: noteID), merged)
    }

    // MARK: - 确认失败（远端版本变了）

    func testStaleConflictAcknowledgementFailureKeepsConflictAndLocalBody() async throws {
        let remote = try makeBareRepo()
        let (a, b, noteID, oldConflict, app) = try makeConflict(remote: remote)

        // 远端在冲突后又改了一次，B 再拉一次得到新冲突。
        try editBody(a, id: noteID, body: "a\nA2 改\nc\n")
        _ = try a.sync.sync()
        let staleReport = try b.sync.sync()
        XCTAssertEqual(staleReport.conflicts.count, 1, "远端再改要继续阻断")
        XCTAssertFalse(staleReport.pushed)
        let latest = try XCTUnwrap(b.sync.lastConflicts.first)
        app.debugSetConflicts([latest])
        let headBefore = try git(at: b.vault, ["rev-parse", "HEAD"])
        let bodyBefore = try XCTUnwrap(try b.repo.note(id: noteID)).body

        let staleMerged = "a\nA 改 + B 改\nc\n"
        let error = app.applyConflictResolution(oldConflict, body: staleMerged)
        XCTAssertNotNil(error, "旧冲突对象的确认要失败")
        XCTAssertEqual(try b.repo.note(id: noteID)?.body, bodyBefore, "确认失败要回滚，不留下旧合并结果")
        XCTAssertEqual(app.syncConflicts.count, 1, "确认失败不能误清冲突")
        XCTAssertEqual(try git(at: b.vault, ["rev-parse", "HEAD"]), headBefore, "确认失败不能提交")
        let still = try b.sync.sync()
        XCTAssertEqual(still.conflicts.count, 1, "确认失败后同步仍阻断")
        XCTAssertFalse(still.pushed)

        // 用最新冲突对象 + 最新合并结果才能确认并推送。
        let finalBody = "a\nA2 改 + B 改\nc\n"
        let latestAgain = try XCTUnwrap(b.sync.lastConflicts.first)
        app.debugSetConflicts([latestAgain])
        XCTAssertNil(app.applyConflictResolution(latestAgain, body: finalBody))
        await waitUntil("后台提交完成") {
            ((try? self.git(at: b.vault, ["log", "-1", "--oneline"])) ?? "").contains("resolve:")
        }
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, "\(resolved.conflicts)")
        XCTAssertTrue(resolved.pushed, resolved.summary)
        XCTAssertEqual(try remoteBody(remote, noteID: noteID), finalBody)
    }

    // MARK: - 冲突即暂停：不推进成功时间、不自动重试、校验导出不误清

    func testNoteConflictPausesSyncAndVerifyDoesNotClearIt() async throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("pause-a", remote: remote)
        let b = try makeDevice("pause-b", remote: remote)
        let note = try a.repo.create(title: "暂停状态笔记")
        try editBody(a, id: note.id, body: "a\nb\nc\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        try editBody(a, id: note.id, body: "a\nA 改\nc\n")
        _ = try a.sync.sync()
        try editBody(b, id: note.id, body: "a\nB 改\nc\n")

        let app = AppState(repo: b.repo, appearance: AppearanceSettings())
        app.debugSetSyncSettings(b.settings)
        XCTAssertEqual(app.syncSettings.lastSyncedAt, 0)

        app.syncNow()
        await waitUntil("同步因冲突暂停") { !app.isSyncing && app.isSyncPaused }
        XCTAssertEqual(app.syncConflicts.count, 1, "笔记正文冲突要进冲突面板：\(app.syncPauseReasons)")
        XCTAssertEqual(app.syncSettings.lastSyncedAt, 0, "有冲突不推进成功时间")
        XCTAssertTrue(app.syncStatusLine.hasPrefix("同步已暂停："), app.syncStatusLine)
        XCTAssertTrue(app.syncStatusLine.contains("正文两边都改了"), app.syncStatusLine)
        XCTAssertTrue(app.syncSettings.lastMessage.hasPrefix("已暂停："), app.syncSettings.lastMessage)
        XCTAssertFalse(app.hasManualOnlyBlockers, "正文冲突有「采用结果」，不算只能手动的阻断")
        XCTAssertFalse(
            app.shouldRunBackgroundSync(lastAttempt: Date(), enabled: true, intervalMinutes: 15, suppressed: false),
            "暂停期间后台定时 / 失焦不自动重试"
        )

        // 校验走同一个 performSyncWork：不能清掉暂停状态，也不能推进成功时间。
        let blockersBefore = app.syncBlockers
        var verified = false
        app.performSyncWork({ sync in [try sync.verify().summary] }, done: { _ in verified = true })
        await waitUntil("校验结束") { verified }
        XCTAssertEqual(app.syncBlockers, blockersBefore, "校验不能清掉暂停与原因")
        XCTAssertEqual(app.syncSettings.lastSyncedAt, 0, "校验不推进上次同步")
        XCTAssertTrue(app.syncStatusLine.hasPrefix("同步已暂停："), app.syncStatusLine)
        XCTAssertFalse(app.isSyncing)
    }

    func testAttachmentConflictPausesWithoutAdoptButtonAndManualRecheckResumes() async throws {
        let remote = try makeBareRepo("remote-attachment")
        let a = try makeDevice("attach-a", remote: remote)
        let b = try makeDevice("attach-b", remote: remote)
        _ = try a.repo.create(title: "附件冲突基线")
        try writeVaultFile(a, "attachments/shared/blob.bin", Data([0, 1, 255]))
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        try writeVaultFile(a, "attachments/shared/blob.bin", Data([10, 0, 20, 255]))
        _ = try a.sync.sync()
        let localBytes = Data([30, 0, 40, 255])
        try writeVaultFile(b, "attachments/shared/blob.bin", localBytes)

        let app = AppState(repo: b.repo, appearance: AppearanceSettings())
        app.debugSetSyncSettings(b.settings)

        app.syncNow()
        await waitUntil("同步因附件冲突暂停") { !app.isSyncing && app.isSyncPaused }
        XCTAssertTrue(app.syncConflicts.isEmpty, "二进制附件冲突不进「采用结果」面板：\(app.syncPauseReasons)")
        XCTAssertTrue(app.hasManualOnlyBlockers, "附件冲突没有对应按钮")
        XCTAssertTrue(app.syncBlockers.allSatisfy { $0.conflict == nil }, "二进制内容不能变成交给模型的冲突对象")
        XCTAssertTrue(app.syncBlockers.contains { $0.kind == .attachment }, "\(app.syncBlockers)")
        XCTAssertTrue(
            app.syncPauseReasons.contains { $0.contains("blob.bin") && $0.contains("两边有不同改动") },
            "\(app.syncPauseReasons)"
        )
        XCTAssertEqual(app.syncSettings.lastSyncedAt, 0, "有冲突不推进成功时间")
        XCTAssertTrue(app.syncStatusLine.hasPrefix("同步已暂停："), app.syncStatusLine)
        XCTAssertFalse(
            app.shouldRunBackgroundSync(lastAttempt: Date(), enabled: true, intervalMinutes: 15, suppressed: false),
            "暂停期间后台定时 / 失焦不自动重试"
        )
        XCTAssertEqual(try readVaultFile(b, "attachments/shared/blob.bin"), localBytes, "保留本机附件")

        // 校验与导出都不误清暂停状态。
        let blockersBefore = app.syncBlockers
        var verified = false
        app.performSyncWork({ sync in [try sync.verify().summary] }, done: { _ in verified = true })
        await waitUntil("校验结束") { verified }
        XCTAssertEqual(app.syncBlockers, blockersBefore, "校验不能清掉暂停与原因")
        XCTAssertEqual(app.syncSettings.lastSyncedAt, 0, "校验不推进上次同步")

        var exported = false
        app.performSyncWork({ sync in ["写出 \(try sync.exportAll()) 个文件"] }, done: { _ in exported = true })
        await waitUntil("导出结束") { exported }
        XCTAssertEqual(app.syncBlockers, blockersBefore, "导出不能清掉暂停与原因")
        XCTAssertEqual(app.syncSettings.lastSyncedAt, 0, "导出不推进上次同步")
        XCTAssertTrue(app.syncStatusLine.hasPrefix("同步已暂停："), app.syncStatusLine)

        // 手动仍可复核：确认本机版本后手动同步恢复成功并推进时间。
        XCTAssertTrue(try b.sync.acknowledgeConflictResolution(filePath: "attachments/shared/blob.bin"))
        app.syncNow()
        await waitUntil("手动同步恢复") { !app.isSyncing && !app.isSyncPaused }
        XCTAssertTrue(app.syncConflicts.isEmpty)
        XCTAssertTrue(app.syncBlockers.isEmpty)
        XCTAssertGreaterThan(app.syncSettings.lastSyncedAt, 0, "恢复后推进成功时间")
        XCTAssertTrue(app.syncStatusLine.hasPrefix("已同步 "), app.syncStatusLine)
        XCTAssertEqual(try readVaultFile(b, "attachments/shared/blob.bin"), localBytes)
    }

    // MARK: - 阻断种类：元数据 / 删除 / 模板都没有「采用结果」

    func testMetadataConflictProducesNonAdoptableBlocker() throws {
        let remote = try makeBareRepo("remote-meta")
        let a = try makeDevice("meta-a", remote: remote)
        let b = try makeDevice("meta-b", remote: remote)
        let note = try a.repo.create(title: "元数据冲突笔记")
        try editBody(a, id: note.id, body: "正文相同\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        // 元数据：两边把状态改成不同值（正文相同）。
        var aNote = try XCTUnwrap(try a.repo.note(id: note.id))
        aNote.status = .evergreen
        _ = try a.repo.save(aNote)
        var bNote = try XCTUnwrap(try b.repo.note(id: note.id))
        bNote.status = .budding
        _ = try b.repo.save(bNote)
        _ = try a.sync.sync()
        let meta = try b.sync.sync()
        XCTAssertFalse(meta.conflicts.isEmpty, "元数据两边都改要阻断")
        XCTAssertEqual(try b.sync.lastBlockers.count, meta.conflicts.count, "每条阻断原因都要有对应记录")
        let metaBlocker = try XCTUnwrap(b.sync.lastBlockers.first { $0.kind == .metadata }, "\(b.sync.lastBlockers)")
        XCTAssertFalse(metaBlocker.isAdoptable, "元数据冲突没有「采用结果」按钮，不能交给模型")
        XCTAssertNil(metaBlocker.conflict)
        XCTAssertTrue(metaBlocker.reason.contains("状态两边都改了"), metaBlocker.reason)
        XCTAssertEqual(metaBlocker.key, "note:\(note.id)")
    }

    func testDeletionConflictProducesNonAdoptableBlocker() throws {
        let remote = try makeBareRepo("remote-delete")
        let a = try makeDevice("del-a", remote: remote)
        let b = try makeDevice("del-b", remote: remote)
        let note = try a.repo.create(title: "远端删本地改")
        try editBody(a, id: note.id, body: "共同正文\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        // 删除：远端删、本机只改了元数据，保留本机并阻断。
        var local = try XCTUnwrap(try b.repo.note(id: note.id))
        local.status = .evergreen
        _ = try b.repo.save(local)
        try a.repo.delete(id: note.id)
        try a.sync.removeFromVault(id: note.id)
        _ = try a.sync.sync()
        let report = try b.sync.sync()
        XCTAssertTrue(report.conflicts.contains { $0.contains("远端已删除") }, report.conflicts.joined(separator: " / "))
        XCTAssertFalse(report.pushed)
        let blocker = try XCTUnwrap(b.sync.lastBlockers.first { $0.kind == .deletion }, "\(b.sync.lastBlockers)")
        XCTAssertFalse(blocker.isAdoptable, "删除冲突没有「采用结果」按钮")
        XCTAssertNil(blocker.conflict)
        XCTAssertEqual(blocker.key, "note:\(note.id)")
        XCTAssertEqual(try b.repo.note(id: note.id)?.status, .evergreen, "保留本机笔记")
    }

    func testTemplateConflictProducesNonAdoptableBlocker() throws {
        let remote = try makeBareRepo("remote-template")
        let a = try makeDevice("tpl-a", remote: remote)
        let b = try makeDevice("tpl-b", remote: remote)
        _ = try a.repo.create(title: "模板冲突基线笔记")
        _ = try JournalTemplates.create(name: "复盘", order: "1", body: "今天做了甲", in: a.vault)
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        let onB = try XCTUnwrap(JournalTemplates.load(in: b.vault).first { $0.name == "复盘" }, "模板基线要拉到本机")

        _ = try JournalTemplates.update(
            try XCTUnwrap(JournalTemplates.load(in: a.vault).first { $0.name == "复盘" }),
            name: "复盘", order: "1", body: "今天做了乙", in: a.vault
        )
        _ = try JournalTemplates.update(onB, name: "复盘", order: "1", body: "今天做了丙", in: b.vault)
        _ = try a.sync.sync()
        let report = try b.sync.sync()
        XCTAssertEqual(report.conflicts.count, 1, "模板两边改同一行要阻断：\(report.conflicts)")
        XCTAssertFalse(report.pushed)
        let blocker = try XCTUnwrap(b.sync.lastBlockers.first { $0.kind == .template }, "\(b.sync.lastBlockers)")
        XCTAssertFalse(blocker.isAdoptable, "模板冲突没有「采用结果」按钮")
        XCTAssertNil(blocker.conflict)
        XCTAssertTrue(blocker.reason.contains("模板《复盘》"), blocker.reason)
        XCTAssertEqual(blocker.key, "template:复盘.md")

        // 显式确认本机模板后同步才继续。
        XCTAssertTrue(try b.sync.acknowledgeConflictResolution(template: "复盘.md"))
        let resolved = try b.sync.sync()
        XCTAssertTrue(resolved.conflicts.isEmpty, resolved.conflicts.joined(separator: " / "))
        XCTAssertTrue(resolved.pushed, resolved.summary)
    }

    // MARK: - 未落盘草稿 / 同步中：不能覆盖

    func testApplyConflictResolutionRejectsWhileSyncingAndWithUnsavedDraft() async throws {
        let remote = try makeBareRepo()
        let (_, b, noteID, conflict, app) = try makeConflict(remote: remote)
        let merged = "a\nA 改 + B 改\nc\n"

        // 同步进行中：拒绝，不动正文。
        app.syncNow()
        XCTAssertTrue(app.isSyncing, "同步已经开始")
        let busyError = app.applyConflictResolution(conflict, body: merged)
        XCTAssertNotNil(busyError, "正在同步时不能采用结果")
        XCTAssertEqual(try b.repo.note(id: noteID)?.body, "a\nB 改\nc\n", "同步中拒绝时正文不动")
        await waitUntil("同步结束") { !app.isSyncing && app.isSyncPaused }
        XCTAssertEqual(app.syncConflicts.count, 1)

        // 编辑器敲了字、500 ms 防抖还没到：草稿只在内存里，采用结果要拒绝且不冲掉草稿。
        app.select(noteID)
        XCTAssertEqual(app.current?.id, noteID)
        let draft = "a\nB 刚敲的草稿\nc\n"
        app.bodyDidChange(draft)
        XCTAssertEqual(app.current?.body, draft)
        XCTAssertNotEqual(app.lastSavedBody, draft, "防抖未到，库里还是旧正文")
        let headBefore = try git(at: b.vault, ["rev-parse", "HEAD"])
        let draftError = app.applyConflictResolution(conflict, body: merged)
        XCTAssertNotNil(draftError, "还有没落盘的草稿时不能采用结果")
        XCTAssertEqual(app.current?.body, draft, "草稿不能被冲掉")
        XCTAssertEqual(try b.repo.note(id: noteID)?.body, "a\nB 改\nc\n", "库里正文未被覆盖")
        XCTAssertEqual(app.syncConflicts.count, 1, "被拒绝不能误清冲突")
        XCTAssertEqual(try git(at: b.vault, ["rev-parse", "HEAD"]), headBefore, "被拒绝不能产生提交")

        // 草稿落库后，这份旧面板的 ours 已经过期：仍拒绝，草稿保留；重新同步拿最新冲突才可采纳。
        XCTAssertTrue(app.flushPendingSave())
        let staleError = app.applyConflictResolution(conflict, body: merged)
        XCTAssertNotNil(staleError, "旧面板不能覆盖已落库的草稿")
        XCTAssertEqual(try b.repo.note(id: noteID)?.body, draft)
        XCTAssertEqual(app.syncConflicts.count, 1)

        let report = try b.sync.sync()
        XCTAssertEqual(report.conflicts.count, 1, "普通编辑后继续阻断")
        let latest = try XCTUnwrap(b.sync.lastConflicts.first)
        app.debugSetConflicts([latest])
        let mergedDraft = "a\nA 改 + B 刚敲的草稿\nc\n"
        XCTAssertNil(app.applyConflictResolution(latest, body: mergedDraft), "按最新冲突才能采用")
        XCTAssertEqual(app.current?.body, mergedDraft, "采用后当前笔记换成合并结果")
        XCTAssertTrue(app.syncConflicts.isEmpty)
        await waitUntil("后台提交完成") {
            ((try? self.git(at: b.vault, ["log", "-1", "--oneline"])) ?? "").contains("resolve:")
        }
    }

    // MARK: - 同步抛错时保留已知冲突

    func testFailedSyncDoesNotClearKnownConflicts() async throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("fail-a", remote: remote)
        let b = try makeDevice("fail-b", remote: remote)
        let note = try a.repo.create(title: "失败不清冲突")
        try editBody(a, id: note.id, body: "a\nb\nc\n")
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        try editBody(a, id: note.id, body: "a\nA 改\nc\n")
        _ = try a.sync.sync()
        try editBody(b, id: note.id, body: "a\nB 改\nc\n")

        let app = AppState(repo: b.repo, appearance: AppearanceSettings())
        app.debugSetSyncSettings(b.settings)
        app.syncNow()
        await waitUntil("同步因冲突暂停") { !app.isSyncing && app.isSyncPaused }
        let known = app.syncBlockers
        XCTAssertEqual(known.count, 1, "\(known)")
        XCTAssertEqual(app.syncSettings.lastSyncedAt, 0)

        // 远端地址换成一个不存在的位置：fetch 抛错，这次算不出任何新阻断。
        var broken = b.settings
        broken.remoteURL = root.appendingPathComponent("missing-remote.git").path
        app.debugSetSyncSettings(broken)
        app.syncNow()
        await waitUntil("失败结束") { !app.isSyncing && app.syncStatusLine.hasPrefix("同步失败") }
        XCTAssertEqual(app.syncBlockers, known, "同步抛错且没算出新阻断时不能清掉已知冲突")
        XCTAssertFalse(app.syncConflicts.isEmpty, "冲突仍在面板里")
        XCTAssertEqual(app.syncSettings.lastSyncedAt, 0, "失败也不推进成功时间")
        XCTAssertTrue(app.isSyncPaused)
    }

    // MARK: - 后台导出 / 提交：失败不提交，且与同步串行

    func testApplyConflictResolutionExportFailureSkipsCommitAndReports() async throws {
        let remote = try makeBareRepo("remote-export-fail")
        let (_, b, noteID, conflict, app) = try makeConflict(remote: remote)
        // 导出会在 vault 根下建 `ai/` 目录：先用同名文件占位，让 exportAll 抛错。
        let aiDir = b.vault.appendingPathComponent(VaultFormat.aiDir)
        if FileManager.default.fileExists(atPath: aiDir.path) {
            try FileManager.default.removeItem(at: aiDir)
        }
        try Data("占位".utf8).write(to: aiDir, options: .atomic)
        let headBefore = try git(at: b.vault, ["rev-parse", "HEAD"])

        let merged = "a\nA 改 + B 改\nc\n"
        XCTAssertNil(app.applyConflictResolution(conflict, body: merged), "确认本身成功，失败在导出")
        await waitUntil("导出失败提示") { app.statusMessage?.contains("导出失败") == true }
        XCTAssertEqual(try git(at: b.vault, ["rev-parse", "HEAD"]), headBefore, "导出失败不能提交")
        let log = try git(at: b.vault, ["log", "-1", "--oneline"])
        XCTAssertFalse(log.contains("resolve:"), "导出失败不能产生解决提交：\(log)")
        XCTAssertEqual(try b.repo.note(id: noteID)?.body, merged, "合并结果留在本机")
        XCTAssertTrue(app.syncConflicts.isEmpty, "确认已生效，不回到暂停")
    }

    func testAdoptThenImmediateSyncIsSerializedAndPushes() async throws {
        let remote = try makeBareRepo("remote-serial")
        let (_, b, noteID, conflict, app) = try makeConflict(remote: remote)
        let merged = "a\nA 改 + B 改\nc\n"

        // 采用结果后不等后台提交，立刻手动同步：两处 vault 操作必须串行。
        XCTAssertNil(app.applyConflictResolution(conflict, body: merged))
        app.syncNow()
        await waitUntil("手动同步结束") { !app.isSyncing && !app.isSyncPaused }
        let log = try git(at: b.vault, ["log", "--oneline", "-3"])
        XCTAssertTrue(log.contains("resolve:"), "解决提交要在：\(log)")
        XCTAssertEqual(
            try git(at: b.vault, ["status", "--porcelain"]).trimmingCharacters(in: .whitespacesAndNewlines),
            "", "工作区要干净"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: b.vault.appendingPathComponent(".git/index.lock").path),
            "不能留下 index.lock"
        )
        XCTAssertEqual(try remoteBody(remote, noteID: noteID), merged, "合并结果要推到远端")
        XCTAssertTrue(app.syncBlockers.isEmpty)
        XCTAssertGreaterThan(app.syncSettings.lastSyncedAt, 0)
    }
}

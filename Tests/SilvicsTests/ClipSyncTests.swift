import XCTest
@testable import Silvics

final class ClipSyncTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!

    override func setUpWithError() throws {
        vault = TempVault("clip-sync")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    private func settings(syncClips: Bool, syncClipSnapshots: Bool = false) -> SyncSettings {
        var settings = SyncSettings()
        settings.vaultPath = vault.url.path
        settings.syncClips = syncClips
        settings.syncClipSnapshots = syncClipSnapshots
        return settings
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

    private func makeBareRepo() throws -> URL {
        let url = vault.url.appendingPathComponent("remote.git", isDirectory: true)
        try git(at: vault.url, ["init", "--bare", "-q", "-b", "main", url.path])
        return url
    }

    private func makeDevice(
        _ name: String,
        remote: URL,
        syncClips: Bool,
        syncClipSnapshots: Bool = false
    ) throws -> (repo: GRDBNoteRepository, sync: VaultSync) {
        let dir = vault.url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let deviceRepo = GRDBNoteRepository(db: try AppDatabase.makeInMemory(), vaultURL: dir)
        var settings = SyncSettings()
        settings.vaultPath = dir.path
        settings.remoteURL = remote.path
        settings.authorName = name
        settings.authorEmail = "\(name)@example.com"
        settings.syncClips = syncClips
        settings.syncClipSnapshots = syncClipSnapshots
        return (deviceRepo, VaultSync(repo: deviceRepo, settings: settings))
    }

    private func makeClipAndNote() throws -> (clip: Note, note: Note) {
        let note = try repo.create(title: "间隔重复对抗遗忘")
        var withBody = note
        withBody.body = "参考 [[稀疏重复优于集中突击]]。"
        _ = try repo.save(withBody)
        let clip = try repo.createClip(ClipDraft(
            url: "https://example.com/a",
            title: "稀疏重复优于集中突击",
            sourceTitle: "稀疏重复优于集中突击",
            site: "少数派",
            body: "剪藏正文。",
            tags: ["记忆"],
            aiState: .done
        ))
        return (clip, note)
    }

    func testSyncSettingsDefaultsToSyncingClips() throws {
        let json = #"{"remoteURL":""}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SyncSettings.self, from: json)
        XCTAssertTrue(decoded.syncClips)
    }

    func testExportSkipsClipsWhenDisabled() throws {
        let (clip, _) = try makeClipAndNote()
        // 建剪藏时保存链路已经写过一份文件；清掉它，验证的是「同步导出」这一步。
        let clipsDir = vault.url.appendingPathComponent("clips", isDirectory: true)
        try? FileManager.default.removeItem(at: clipsDir)

        let sync = VaultSync(repo: repo, settings: settings(syncClips: false))
        let written = try sync.exportAll()

        let files = (try? FileManager.default.contentsOfDirectory(atPath: clipsDir.path)) ?? []
        XCTAssertTrue(files.filter { $0.hasSuffix(".md") }.isEmpty)
        XCTAssertEqual(written, 1, "只写出概念笔记")
        XCTAssertNotNil(try repo.clip(id: clip.id))
    }

    func testExportWritesClipsWhenEnabled() throws {
        let (clip, _) = try makeClipAndNote()
        let sync = VaultSync(repo: repo, settings: settings(syncClips: true))
        _ = try sync.exportAll()

        let file = vault.url
            .appendingPathComponent("clips", isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: clip.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testManifestHashCoversClipMetadata() throws {
        let (clip, _) = try makeClipAndNote()
        let sync = VaultSync(repo: repo, settings: settings(syncClips: true))
        _ = try sync.exportAll()

        let manifestURL = vault.url.appendingPathComponent(VaultFormat.manifestName)
        let first = try XCTUnwrap(VaultFormat.decodeManifest(try Data(contentsOf: manifestURL)))
        XCTAssertEqual(first.schema, VaultFormat.manifestSchema)

        _ = try repo.updateClipStatus(id: clip.id, status: .read)
        _ = try sync.exportAll()
        let second = try XCTUnwrap(VaultFormat.decodeManifest(try Data(contentsOf: manifestURL)))
        let before = first.notes.first { $0.id == clip.id }
        let after = second.notes.first { $0.id == clip.id }
        XCTAssertNotEqual(before?.hash, after?.hash, "只改阅读状态，manifest 哈希也要变")
    }

    func testExportMarkdownKeepsFrontmatterAndTags() throws {
        let (clip, _) = try makeClipAndNote()
        let note = try XCTUnwrap(try repo.clip(id: clip.id))
        let text = ClipExport.markdown(note)
        XCTAssertTrue(text.contains("type: clip"))
        XCTAssertTrue(text.contains("tags:"))
        XCTAssertTrue(text.contains("  - 记忆"))
        XCTAssertTrue(text.contains("clip:"))
        XCTAssertTrue(text.contains("url: https://example.com/a"))
    }

    func testImportAllSkipsClipsWhenDisabled() throws {
        let (clip, _) = try makeClipAndNote()
        // 模拟「vault 里有剪藏、库里没有」：导出后直接删库里的剪藏，再从 vault 恢复。
        let syncEnabled = VaultSync(repo: repo, settings: settings(syncClips: true))
        _ = try syncEnabled.exportAll()
        try repo.delete(id: clip.id)
        XCTAssertNil(try repo.clip(id: clip.id))

        let syncDisabled = VaultSync(repo: repo, settings: settings(syncClips: false))
        let report = try syncDisabled.importAll()
        XCTAssertEqual(report.inserted, 0)
        XCTAssertNil(try repo.clip(id: clip.id), "关掉同步剪藏时，从 vault 恢复也不能拉回剪藏")

        let syncOn = VaultSync(repo: repo, settings: settings(syncClips: true))
        _ = try syncOn.importAll()
        XCTAssertNotNil(try repo.clip(id: clip.id))
    }

    func testVerifyIgnoresClipFilesWhenDisabled() throws {
        try makeClipAndNote()
        let sync = VaultSync(repo: repo, settings: settings(syncClips: false))
        _ = try sync.exportAll()

        // clips/ 里仍有剪藏文件（保存链路写的），关闭同步时 verify 不能把它报成「不在 manifest 里」。
        let result = try sync.verify()
        XCTAssertFalse(
            result.problems.contains { $0.contains("不在 manifest") },
            "关闭同步剪藏后，遗留的剪藏文件不应算漂移：\(result.problems)"
        )
    }

    func testGitStageExcludesClipsWhenDisabled() throws {
        let git = GitClient(workDir: vault.url, authorName: "test", authorEmail: "test@localhost")
        try git.run(["init", "-q"])
        _ = try repo.create(title: "间隔重复对抗遗忘")
        try git.stageAll()
        try git.commit("init")
        let clipsDir = vault.url.appendingPathComponent("clips", isDirectory: true)
        try FileManager.default.createDirectory(at: clipsDir, withIntermediateDirectories: true)
        try "剪藏".write(to: clipsDir.appendingPathComponent("x.md"), atomically: true, encoding: .utf8)

        XCTAssertTrue(git.hasLocalChanges())
        XCTAssertFalse(git.hasLocalChanges(excluding: ["clips"]), "只有剪藏变化时不应触发提交")

        try git.stageAll(excluding: ["clips"])
        XCTAssertFalse(git.stagedChangesExist(), "剪藏不能进暂存区")
    }

    func testClipRenameAllowsDateLikeLongTitle() throws {
        let (clip, _) = try makeClipAndNote()
        let longDateTitle = "2026-11-24 的剪藏：间隔重复为什么有效以及它和生活的关系"
        XCTAssertNoThrow(try repo.rename(noteId: clip.id, newTitle: longDateTitle))
        XCTAssertEqual(try repo.clip(id: clip.id)?.title, longDateTitle)
    }

    func testResetAllClearsClipSettings() throws {
        let suite = "clip-reset-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previousClipDefaults = ClipSettings.defaults
        ClipSettings.defaults = defaults
        defer {
            ClipSettings.defaults = previousClipDefaults
            defaults.removePersistentDomain(forName: suite)
        }

        var settings = ClipSettings()
        settings.autoSummarize = false
        settings.save()
        XCTAssertFalse(ClipSettings.load().autoSummarize)

        let providerDefaults = UserDefaults(suiteName: "provider-\(UUID().uuidString)")!
        let service = ProviderService(secrets: InMemorySecretStore(), defaults: providerDefaults)
        service.resetAll(alsoAppearance: true)

        XCTAssertTrue(ClipSettings.load().autoSummarize, "全局恢复要清剪藏设置")
    }

    @MainActor
    func testDeletingClipRemovesVaultFileAndDoesNotResurrect() throws {
        let clip = try repo.createClip(ClipDraft(
            url: "https://example.com/delete-me",
            title: "要删掉的剪藏",
            body: "正文。"
        ))
        let file = vault.url
            .appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.clipID), isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: clip.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        let app = AppState(repo: repo)
        app.deleteClip(id: clip.id)

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "删除剪藏要同步删 vault 文件")
        XCTAssertNil(try repo.clip(id: clip.id))
        _ = try VaultSync(repo: repo, settings: settings(syncClips: true)).importAll()
        XCTAssertNil(try repo.clip(id: clip.id), "从 vault 恢复不能把删掉的剪藏拉回来")
    }

    @MainActor
    func testRemoteDeletionOfClipRemovesLocalFileAndDoesNotResurrect() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true)

        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/shared",
            title: "两台设备都有的剪藏",
            body: "这段正文会先同步到 B，再从 A 删除。"
        ))
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        XCTAssertNotNil(try b.repo.clip(id: clip.id))

        let bClipFile = b.sync.vaultURL
            .appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.clipID), isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: clip.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bClipFile.path))

        // A 删除并同步：删除要传播到远端。
        let appA = AppState(repo: a.repo)
        appA.deleteClip(id: clip.id)
        _ = try a.sync.sync()

        // B 拉取远端删除：库里与文件都要消失，且再次同步不能复活。
        _ = try b.sync.sync()
        XCTAssertNil(try b.repo.clip(id: clip.id), "远端删除后 B 的库应清掉剪藏")
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: bClipFile.path),
            "远端删除后 B 的 vault 文件也要删，否则会被下一次提交推回去"
        )

        _ = try b.sync.sync()
        XCTAssertNil(try b.repo.clip(id: clip.id), "再次同步不能复活")
        _ = try a.sync.sync()
        XCTAssertNil(try a.repo.clip(id: clip.id), "A 也不应被 B 推回来的文件复活")
    }

    func testVerifyRightAfterDisablingClipsDoesNotReportCountMismatch() throws {
        try makeClipAndNote()
        // 先在开启状态导出一次，manifest 里含剪藏。
        _ = try VaultSync(repo: repo, settings: settings(syncClips: true)).exportAll()

        // 直接关掉开关，不重新导出，立刻校验。
        let disabled = VaultSync(repo: repo, settings: settings(syncClips: false))
        let result = try disabled.verify()
        XCTAssertFalse(
            result.problems.contains { $0.contains("篇，vault 里") },
            "关闭同步剪藏后不应因 manifest 里还留着剪藏而报篇数不一致：\(result.problems)"
        )
    }

    func testBehindMergeNeverCommitsClipsWhenDisabled() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: false)

        _ = try a.repo.create(title: "第一篇来自 A 的笔记")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        // A 再推一篇，让 B 处于落后状态，进入合并分支。
        _ = try a.repo.create(title: "第二篇来自 A 的笔记")
        _ = try a.sync.sync()

        // B 本地有一篇剪藏（关闭同步后仍然会写 clips/）。
        _ = try b.repo.createClip(ClipDraft(
            url: "https://example.com/local-only",
            title: "只应留在本机的剪藏",
            body: "这段正文不该被推到远端。"
        ))
        _ = try b.sync.sync()

        let tree = try git(at: remote, ["ls-tree", "-r", "--name-only", "main"])
        XCTAssertFalse(tree.contains("clips/"), "关闭同步剪藏时，落后合并也不能把 clips/ 提交推送。实际：\(tree)")
        XCTAssertEqual(try b.repo.clipSummaries().count, 1, "剪藏要留在本机")
    }

    func testAttachmentsAreNotPushedWhenClipSyncIsDisabled() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: false)

        _ = try a.repo.create(title: "第一篇来自 A 的笔记")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        // B 本机有剪藏，它的图片也落在 vault 的 attachments/ 下。
        let clip = try b.repo.createClip(ClipDraft(
            url: "https://example.com/with-image",
            title: "带图的剪藏只留在本机",
            body: "![image](attachments/\(UUID().uuidString)/x.png)"
        ))
        let dir = b.sync.vaultURL
            .appendingPathComponent(ClipAttachments.dirName, isDirectory: true)
            .appendingPathComponent(clip.id, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: dir.appendingPathComponent("x.png"))
        _ = try b.sync.sync()

        let tree = try git(at: remote, ["ls-tree", "-r", "--name-only", "main"])
        XCTAssertFalse(tree.contains("clips/"), "剪藏文件不该推上去：\(tree)")
        XCTAssertFalse(tree.contains("attachments/"), "剪藏的附件跟着「同步剪藏」开关走：\(tree)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("x.png").path))
    }

    func testExportAllWritesOneFilePerClip() throws {
        try makeClipAndNote()
        let dir = vault.url.appendingPathComponent("export", isDirectory: true)
        let count = try VaultSync(repo: repo, settings: settings(syncClips: true)).exportAll()
        XCTAssertGreaterThan(count, 0)

        let note = try XCTUnwrap(try repo.clipSummaries().first)
        let url = try ClipExport.write(try XCTUnwrap(try repo.clip(id: note.id)), to: dir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - 原页快照的同步边界

    private let snapshotV1 = "<!doctype html><html><body><h1>原页</h1><p>第一版</p></body></html>"
    private let snapshotV2 = "<!doctype html><html><body><h1>原页</h1><p>第二版</p></body></html>"

    private func remoteTree(_ remote: URL) throws -> String {
        try git(at: remote, ["ls-tree", "-r", "--name-only", "main"])
    }

    private func remoteFile(_ remote: URL, _ path: String) throws -> String {
        try git(at: remote, ["show", "main:\(path)"])
    }

    private func remoteHead(_ remote: URL) throws -> String {
        try git(at: remote, ["rev-parse", "main"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func headSHA(_ sync: VaultSync) throws -> String {
        try git(at: sync.vaultURL, ["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func writeImage(noteID: String, vaultURL: URL, name: String, bytes: Data) throws {
        let dir = ClipAttachments.directory(noteID: noteID, vaultURL: vaultURL)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try bytes.write(to: dir.appendingPathComponent(name))
    }

    /// 关闭「同步原页快照」：快照不入仓，剪藏笔记与普通图片照常同步。
    func testSnapshotSwitchOffSkipsSnapshotButStillSyncsClipAndImages() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: false)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-off", title: "带原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        try writeImage(
            noteID: clip.id, vaultURL: a.sync.vaultURL, name: "9f8c1a.png", bytes: Data([0x89, 0x50, 0x4E, 0x47])
        )

        _ = try a.sync.sync()

        let tree = try remoteTree(remote)
        XCTAssertTrue(tree.contains("clips/\(clip.id).md"), "剪藏笔记照常同步：\(tree)")
        XCTAssertTrue(tree.contains("attachments/\(clip.id)/9f8c1a.png"), "普通图片不受快照开关影响：\(tree)")
        XCTAssertFalse(tree.contains("original.html"), "关闭快照同步不得提交原页快照：\(tree)")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: a.sync.vaultURL), snapshotV1, "快照留在本机"
        )
    }

    /// 打开「同步原页快照」：快照跟剪藏一起进仓。
    func testSnapshotIsCommittedWhenSwitchIsOn() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-on", title: "要推原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)

        _ = try a.sync.sync()

        let path = "attachments/\(clip.id)/original.html"
        XCTAssertTrue(try remoteTree(remote).contains(path))
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
    }

    /// 关闭「同步剪藏」：就算快照开关开着，剪藏、快照、图片一律不提交。
    func testClipSyncOffExcludesSnapshotAndImagesEvenWithSnapshotSwitchOn() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: false, syncClipSnapshots: true)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/clip-off", title: "只留本机的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        try writeImage(
            noteID: clip.id, vaultURL: a.sync.vaultURL, name: "9f8c1a.png", bytes: Data([0x89, 0x50])
        )

        _ = try a.sync.sync()

        let tree = try remoteTree(remote)
        XCTAssertFalse(tree.contains("clips/"), "剪藏不提交：\(tree)")
        XCTAssertFalse(tree.contains("attachments/"), "剪藏的图片与快照一起排除：\(tree)")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: a.sync.vaultURL), snapshotV1, "本机快照不动"
        )
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: ClipAttachments.directory(noteID: clip.id, vaultURL: a.sync.vaultURL)
                .appendingPathComponent("9f8c1a.png").path
        ))
    }

    /// 已经跟踪的快照：关掉开关后本机改动不提交、远端那份不动；普通图片的改动照常同步。
    func testTrackedSnapshotModificationIsIgnoredWhenSwitchIsOff() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-tracked", title: "已推过快照的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()

        let path = "attachments/\(clip.id)/original.html"
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1, "先在远端有一份已跟踪的快照")

        // 关掉开关，只改本机快照。
        a.sync.settings.syncClipSnapshots = false
        try ClipSnapshotStore.save(html: snapshotV2, noteID: clip.id, vaultURL: a.sync.vaultURL)
        let before = try headSHA(a.sync)
        _ = try a.sync.sync()

        XCTAssertEqual(try headSHA(a.sync), before, "只有快照改动时不产生提交")
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1, "已推上去的远端快照原样保留")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: a.sync.vaultURL), snapshotV2, "本机改动还在"
        )
        let status = try git(at: a.sync.vaultURL, ["status", "--porcelain"])
        XCTAssertTrue(
            status.contains("attachments/\(clip.id)/original.html"),
            "本机 git 仍能看到未提交的改动（只是同步不提交它）：\(status)"
        )

        // 普通图片不受影响：快照开关关着，新增图片照常提交并推送。
        try writeImage(
            noteID: clip.id, vaultURL: a.sync.vaultURL, name: "9f8c1a.png", bytes: Data([0x89, 0x50])
        )
        _ = try a.sync.sync()
        XCTAssertNotEqual(try headSHA(a.sync), before)
        XCTAssertTrue(
            try remoteTree(remote).contains("attachments/\(clip.id)/9f8c1a.png"), "普通图片照常推送"
        )
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1, "快照仍没被推")
    }

    /// 已经跟踪的快照被删：关着开关时不提交；重新打开后删除才提交并推到远端。
    func testTrackedSnapshotDeletionIsIgnoredWhenOffThenCommittedWhenReenabled() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-delete", title: "要删原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()

        let path = "attachments/\(clip.id)/original.html"
        XCTAssertTrue(try remoteTree(remote).contains(path))

        a.sync.settings.syncClipSnapshots = false
        XCTAssertTrue(try ClipSnapshotStore.delete(noteID: clip.id, vaultURL: a.sync.vaultURL))
        let before = try headSHA(a.sync)
        _ = try a.sync.sync()

        XCTAssertEqual(try headSHA(a.sync), before, "关闭时删除快照也不提交")
        XCTAssertTrue(try remoteTree(remote).contains(path), "远端那份不动")
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
        XCTAssertNil(try ClipSnapshotStore.load(noteID: clip.id, vaultURL: a.sync.vaultURL))

        // 重新打开：积下的删除这时才提交并推上去。
        a.sync.settings.syncClipSnapshots = true
        _ = try a.sync.sync()
        XCTAssertNotEqual(try headSHA(a.sync), before, "重新启用后提交删除")
        XCTAssertFalse(try remoteTree(remote).contains(path), "删除传播到远端")
        XCTAssertNil(try ClipSnapshotStore.load(noteID: clip.id, vaultURL: a.sync.vaultURL))
    }

    /// 已经跟踪的快照改了：关着不提交，重新打开后补推。
    func testReenabledSnapshotSyncPushesPendingModification() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-reenable", title: "改过原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        let path = "attachments/\(clip.id)/original.html"

        a.sync.settings.syncClipSnapshots = false
        try ClipSnapshotStore.save(html: snapshotV2, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1, "关着时新版本不推")

        a.sync.settings.syncClipSnapshots = true
        _ = try a.sync.sync()
        XCTAssertEqual(try remoteFile(remote, path), snapshotV2, "重新打开后补推新版本")
    }

    /// 旧版本或手工 `git add` 把快照塞进暂存区：关闭时也要先撤下来，别跟着这次提交出去。
    func testStagedSnapshotIsUnstagedWhenSwitchIsOff() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: false)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-staged", title: "暂存区里有快照的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)

        try a.sync.git.initialize(remote: remote.path, branch: "main")
        try a.sync.git.stageAll()
        XCTAssertTrue(
            try git(at: a.sync.vaultURL, ["diff", "--cached", "--name-only"]).contains("original.html")
        )

        _ = try a.sync.sync()

        let tree = try remoteTree(remote)
        XCTAssertTrue(tree.contains("clips/\(clip.id).md"), "剪藏正文照常提交：\(tree)")
        XCTAssertFalse(tree.contains("original.html"), "暂存区里残留的快照要先撤下来：\(tree)")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: a.sync.vaultURL), snapshotV1, "撤暂存不删文件"
        )
    }

    /// 排除格局只命中 `attachments/<单层 id>/original.html`：同目录图片、深层同名文件、別的名字都不受影响。
    func testSnapshotExclusionOnlyMatchesSnapshotFiles() throws {
        let git = GitClient(workDir: vault.url, authorName: "test", authorEmail: "test@localhost")
        try git.run(["init", "-q"])
        let dir = vault.url.appendingPathComponent("attachments/n1", isDirectory: true)
        let deep = dir.appendingPathComponent("deep", isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try Data("<!doctype html>".utf8).write(to: dir.appendingPathComponent("original.html"))
        try Data("<!doctype html>".utf8).write(to: deep.appendingPathComponent("original.html"))
        try Data([0x89, 0x50]).write(to: dir.appendingPathComponent("x.png"))
        try Data("bak".utf8).write(to: dir.appendingPathComponent("original.html.bak"))
        try Data("note".utf8).write(to: dir.appendingPathComponent("notes.md"))

        let exclude = [ClipSnapshotStore.gitExcludePathspec]
        XCTAssertTrue(git.hasLocalChanges(excluding: exclude), "除快照以外的文件仍是改动")
        try git.stageAll(excluding: exclude)
        let staged = (try git.run(["diff", "--cached", "--name-only"]))
            .split(separator: "\n").map(String.init)
        XCTAssertFalse(staged.contains("attachments/n1/original.html"), "快照本身不入暂存：\(staged)")
        XCTAssertTrue(staged.contains("attachments/n1/x.png"), "同目录图片照旧：\(staged)")
        XCTAssertTrue(staged.contains("attachments/n1/deep/original.html"), "深层同名文件不在排除范围：\(staged)")
        XCTAssertTrue(staged.contains("attachments/n1/original.html.bak"), "名字不是 original.html 就不排除：\(staged)")
        XCTAssertTrue(staged.contains("attachments/n1/notes.md"), "其它文件照旧：\(staged)")
    }

    /// 快照不进 manifest，校验不该报漂移。
    func testVerifyIgnoresSnapshotFiles() throws {
        let clip = try repo.createClip(ClipDraft(
            url: "https://example.com/snap-verify", title: "带原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: vault.url)
        let sync = VaultSync(repo: repo, settings: settings(syncClips: true, syncClipSnapshots: true))
        _ = try sync.exportAll()

        let result = try sync.verify()
        XCTAssertTrue(result.problems.isEmpty, "快照不进 manifest，校验不该报漂移：\(result.problems)")
    }

    // MARK: - 远端快照在合并中的保留

    private let snapshotV3 = "<!doctype html><html><body><h1>原页</h1><p>第三版</p></body></html>"

    private func conflictFiles(_ sync: VaultSync, matching text: String) -> [(name: String, text: String)] {
        let dir = sync.conflictsURL
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.sorted().compactMap { name in
            guard name.contains(text),
                  let body = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            else { return nil }
            return (name, body)
        }
    }

    /// 开着快照同步：A 推上去的快照，落后的 B 同步后能读到；接着再同步不丢。
    func testRemoteSnapshotArrivesOnEnabledSecondDeviceAndSurvivesNextSync() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: true)

        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-arrive", title: "带原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        let path = "attachments/\(clip.id)/original.html"
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)

        let reportB = try b.sync.sync()
        XCTAssertEqual(reportB.snapshotsSynced, 1, "B 把远端原页快照拉下来：\(reportB.summary)")
        XCTAssertEqual(reportB.conflicts, [])
        XCTAssertEqual(try b.repo.clip(id: clip.id)?.title, "带原页的剪藏")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL), snapshotV1,
            "B 能读到 A 的快照"
        )
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1, "B 推送不能把远端快照删掉")

        // 两边再各同步一轮：快照仍在，不报冲突。
        let again = try b.sync.sync()
        XCTAssertEqual(again.conflicts, [])
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
        _ = try a.sync.sync()
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: clip.id, vaultURL: a.sync.vaultURL), snapshotV1)
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
    }

    /// 关闭快照同步的 B：推自己的正文时不能把远端独有的快照从远端最新树里删掉，后续同步也不丢。
    func testDisabledDevicePushKeepsRemoteOnlySnapshot() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: false)

        // 先把两边同步到同一个起点。
        _ = try a.repo.create(title: "起点")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/remote-only-snap", title: "远端独有原页", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        let path = "attachments/\(clip.id)/original.html"
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)

        // B 落后，又写了一篇本地正文需要推：会走合并 + 推送。
        _ = try b.repo.create(title: "B 本地的正文")
        let report = try b.sync.sync()
        XCTAssertTrue(report.pushed, report.summary)
        XCTAssertEqual(report.conflicts, [], "不该报冲突：\(report.conflicts)")
        let treeAfterB = try remoteTree(remote)
        XCTAssertTrue(treeAfterB.contains("clips/\(clip.id).md"), "B 拿到剪藏正文")
        XCTAssertTrue(
            treeAfterB.contains(path),
            "关闭快照同步的 B 推正文不能删掉远端快照：\(treeAfterB)"
        )
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
        XCTAssertNil(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL),
            "关闭快照同步时只把远端那一份留在 git 索引里，不往本机写快照文件"
        )

        // 后续同步（再次落后、再合并推送）仍保留远端快照。
        _ = try b.sync.sync()
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
        _ = try a.repo.create(title: "A 再写一篇")
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        let treeAfterNext = try remoteTree(remote)
        XCTAssertTrue(treeAfterNext.contains(path), "后续同步仍保留远端快照：\(treeAfterNext)")
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
    }

    /// 关闭快照同步 + 同路径本地与远端内容不同：本地文件原样不动，远端树保住远端那一份，正文照常推。
    func testDisabledDeviceWithDifferentLocalSnapshotKeepsLocalFileAndRemoteTree() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: false)

        _ = try a.repo.create(title: "起点")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/same-path-diff", title: "同路径不同内容", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        let path = "attachments/\(clip.id)/original.html"
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)

        // B 同路径有一份不同的本地快照（未同步），且关着快照同步。
        try ClipSnapshotStore.save(html: snapshotV2, noteID: clip.id, vaultURL: b.sync.vaultURL)
        _ = try b.repo.create(title: "B 的正文")
        let report = try b.sync.sync()

        XCTAssertTrue(report.pushed, report.summary)
        XCTAssertEqual(report.conflicts, [])
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL), snapshotV2,
            "关闭时本地快照文件一个字节都不动"
        )
        XCTAssertEqual(
            try remoteFile(remote, path), snapshotV1,
            "索引里放的是远端那一份，不能被本地内容或 ours 冲掉"
        )

        // 后续同步仍保留。
        _ = try b.sync.sync()
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL), snapshotV2)

        // 重新打开后，本地这份才被推上去。
        b.sync.settings.syncClipSnapshots = true
        _ = try b.sync.sync()
        XCTAssertEqual(try remoteFile(remote, path), snapshotV2, "重新启用后本地版本才同步")
    }

    /// 关闭快照同步 + 远端删了快照：远端树保持没有它，本机文件原样不动，正文照常推。
    func testDisabledDeviceRemoteSnapshotDeletionLeavesLocalFileAndRemoteTree() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: false)
        _ = try a.repo.create(title: "起点")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/off-remote-delete", title: "远端删原页", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        let path = "attachments/\(clip.id)/original.html"
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1)
        XCTAssertNil(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL),
            "关闭快照同步时 B 不在本机落快照文件"
        )

        // B 本机自己存了一份不同的快照（未同步），A 删掉快照并推上去。
        try ClipSnapshotStore.save(html: snapshotV2, noteID: clip.id, vaultURL: b.sync.vaultURL)
        XCTAssertTrue(try ClipSnapshotStore.delete(noteID: clip.id, vaultURL: a.sync.vaultURL))
        _ = try a.sync.sync()
        XCTAssertFalse(try remoteTree(remote).contains(path), "A 的删除已推到远端")

        // B 推自己的正文：远端树跟着没有快照，本机那份原样留着。
        _ = try b.repo.create(title: "B 的正文")
        let report = try b.sync.sync()
        XCTAssertTrue(report.pushed, report.summary)
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL), snapshotV2,
            "关闭时本机快照文件不动"
        )
        let treeAfterB = try remoteTree(remote)
        XCTAssertFalse(treeAfterB.contains(path), "远端删掉的快照不被 B 推回去：\(treeAfterB)")

        // 重新启用后，本机这份才被同步上去。
        b.sync.settings.syncClipSnapshots = true
        _ = try b.sync.sync()
        XCTAssertEqual(try remoteFile(remote, path), snapshotV2)
    }

    /// git 读取失败不能当成「文件不存在」：同步里那等于把对面当成删了文件。
    func testGitFileReadDistinguishesMissingFromError() throws {
        let git = GitClient(workDir: vault.url, authorName: "test", authorEmail: "test@localhost")
        try git.run(["init", "-q"])
        let dir = vault.url.appendingPathComponent("attachments/n1", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("v1".utf8).write(to: dir.appendingPathComponent("original.html"))
        try git.stageAll()
        try git.commit("init")

        XCTAssertEqual(try git.fileData(path: "attachments/n1/original.html", ref: "HEAD"), Data("v1".utf8))
        XCTAssertNil(try git.fileData(path: "attachments/n1/missing.html", ref: "HEAD"), "路径不存在才是 nil")
        XCTAssertNil(try git.fileEntry(path: "attachments/n1/missing.html", ref: "HEAD"))
        let entry = try XCTUnwrap(try git.fileEntry(path: "attachments/n1/original.html", ref: "HEAD"))
        XCTAssertEqual(entry.mode, "100644")
        XCTAssertEqual(
            entry.sha,
            try git.run(["rev-parse", "HEAD:attachments/n1/original.html"]),
            "entry.sha 要是那个 blob 的 id，供索引直接取用"
        )

        XCTAssertThrowsError(
            try git.fileData(path: "attachments/n1/original.html", ref: "no-such-ref"),
            "git 读失败要抛错，不能当成删除"
        )
        XCTAssertThrowsError(
            try git.fileEntry(path: "attachments/n1/original.html", ref: "no-such-ref"),
            "查不到 ref 也是错误，不是「不存在」"
        )
    }

    /// 开启快照同步时，写回远端快照失败要中止同步：不能留个缺快照的树继续推送。
    func testSnapshotWriteFailureAbortsSyncBeforePush() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: true)
        _ = try a.repo.create(title: "起点")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-write-fail", title: "写盘失败的原页", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        let path = "attachments/\(clip.id)/original.html"
        let remoteHeadBefore = try remoteHead(remote)

        // B 落后，本机目录不可写：合并时写回远端快照必然失败。
        _ = try b.repo.create(title: "B 的正文")
        let dir = ClipAttachments.directory(noteID: clip.id, vaultURL: b.sync.vaultURL)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }

        XCTAssertThrowsError(try b.sync.sync(), "写回快照失败要中止同步")
        XCTAssertEqual(
            try remoteHead(remote), remoteHeadBefore,
            "失败时不能推送"
        )
        XCTAssertEqual(try remoteFile(remote, path), snapshotV1, "远端快照仍在")
    }

    /// 开启快照同步时，冲突留档失败要中止同步：不能吞掉错误后继续推送。
    func testSnapshotConflictArchiveFailureAbortsSyncBeforePush() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: true)
        _ = try a.repo.create(title: "起点")
        _ = try a.sync.sync()
        _ = try b.sync.sync()

        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-archive-fail", title: "留档失败的原页", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        let path = "attachments/\(clip.id)/original.html"

        // A 改成 v2 并推上去；B 也改成 v3，但 `.conflicts/` 不可写。
        try ClipSnapshotStore.save(html: snapshotV2, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        XCTAssertEqual(try remoteFile(remote, path), snapshotV2)
        try ClipSnapshotStore.save(html: snapshotV3, noteID: clip.id, vaultURL: b.sync.vaultURL)
        let conflictsDir = b.sync.conflictsURL
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: conflictsDir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: conflictsDir.path) }
        let remoteHeadBefore = try remoteHead(remote)

        XCTAssertThrowsError(try b.sync.sync(), "留档失败要中止同步，不能吞掉后继续推送")
        XCTAssertEqual(try remoteHead(remote), remoteHeadBefore)
        XCTAssertEqual(try remoteFile(remote, path), snapshotV2, "远端版本不能被覆盖或删掉")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL), snapshotV3,
            "本地版本原样"
        )
    }

    /// 远端删了快照：本机没改就跟着删，且 B 推送不能把删除撤销。
    func testRemoteSnapshotDeletionPropagatesWhenLocalUnchanged() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: true)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-remote-delete", title: "要删原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        let path = "attachments/\(clip.id)/original.html"
        XCTAssertEqual(try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL), snapshotV1)

        XCTAssertTrue(try ClipSnapshotStore.delete(noteID: clip.id, vaultURL: a.sync.vaultURL))
        _ = try a.sync.sync()
        XCTAssertFalse(try remoteTree(remote).contains(path), "A 的删除已推到远端")

        let report = try b.sync.sync()
        XCTAssertEqual(report.conflicts, [], "本机没改，不该报冲突：\(report.conflicts)")
        XCTAssertNil(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL),
            "远端删了，本机没改就跟着删"
        )
        XCTAssertFalse(try remoteTree(remote).contains(path), "B 推送不能把远端删除撤销")
    }

    /// 远端删了快照、本机改过：保留本机并报冲突，不覆盖未同步的本地文件。
    func testRemoteSnapshotDeletionKeepsLocallyModifiedSnapshot() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: true)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-local-edit", title: "本机改过原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        let path = "attachments/\(clip.id)/original.html"

        XCTAssertTrue(try ClipSnapshotStore.delete(noteID: clip.id, vaultURL: a.sync.vaultURL))
        _ = try a.sync.sync()
        XCTAssertFalse(try remoteTree(remote).contains(path))

        try ClipSnapshotStore.save(html: snapshotV2, noteID: clip.id, vaultURL: b.sync.vaultURL)
        let report = try b.sync.sync()

        XCTAssertEqual(report.conflicts.count, 1, "要明确提示冲突：\(report.conflicts)")
        XCTAssertTrue(report.conflicts[0].contains("原页快照"))
        XCTAssertFalse(report.pushed, "冲突阻断推送：\(report.summary)")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL), snapshotV2,
            "不能覆盖本机未同步的快照"
        )
        XCTAssertFalse(conflictFiles(b.sync, matching: "snapshot-\(clip.id)").isEmpty, "本机版本要留档")
        XCTAssertFalse(try remoteTree(remote).contains(path), "冲突未解决时不能把本机版本推上去覆盖远端删除")
    }

    /// 两边都改同一条快照：保留本机，远端那份写进 `.conflicts/` 并报冲突。
    func testConcurrentSnapshotEditsKeepLocalAndArchiveRemote() throws {
        let remote = try makeBareRepo()
        let a = try makeDevice("device-a", remote: remote, syncClips: true, syncClipSnapshots: true)
        let b = try makeDevice("device-b", remote: remote, syncClips: true, syncClipSnapshots: true)
        let clip = try a.repo.createClip(ClipDraft(
            url: "https://example.com/snap-both-edit", title: "两边都改过原页的剪藏", body: "正文。"
        ))
        try ClipSnapshotStore.save(html: snapshotV1, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        _ = try b.sync.sync()
        let path = "attachments/\(clip.id)/original.html"

        try ClipSnapshotStore.save(html: snapshotV2, noteID: clip.id, vaultURL: a.sync.vaultURL)
        _ = try a.sync.sync()
        XCTAssertEqual(try remoteFile(remote, path), snapshotV2, "A 的新版本已经在远端")

        try ClipSnapshotStore.save(html: snapshotV3, noteID: clip.id, vaultURL: b.sync.vaultURL)
        let report = try b.sync.sync()

        XCTAssertEqual(report.conflicts.count, 1, "两边都改要报冲突：\(report.conflicts)")
        XCTAssertTrue(report.conflicts[0].contains("原页快照"))
        XCTAssertFalse(report.pushed, "冲突阻断推送：\(report.summary)")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: b.sync.vaultURL), snapshotV3,
            "保留本机改过的快照，不覆盖"
        )
        let remoteArchives = conflictFiles(b.sync, matching: "snapshot-\(clip.id)")
            .filter { $0.name.hasSuffix(".remote.html") }
        XCTAssertEqual(remoteArchives.count, 1, "远端那份要留档")
        XCTAssertEqual(remoteArchives.first?.text, snapshotV2, "留档的是远端的正文")
        XCTAssertEqual(remoteArchives.first?.name.hasPrefix("snapshot-\(clip.id)."), true)
        XCTAssertEqual(try remoteFile(remote, path), snapshotV2, "冲突未解决时远端保持原版本")
    }
}

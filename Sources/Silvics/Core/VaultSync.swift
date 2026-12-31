import Foundation

/// 本机持久化的待处理冲突快照。只用于判断用户是否已经修改本地来解除冲突；
/// 存在 `.base/.pending-conflicts.json`，不进 git，也不改 vault 文件格式。
private struct SyncPendingConflict: Codable, Equatable {
    var local: Data?
    var remote: Data?
    /// 仅由明确的解决动作写入（Core API）。普通编辑不会设置它。
    var resolvedLocal: Data?
    var resolvedDeleted = false

    init(local: Data?, remote: Data?, resolvedLocal: Data? = nil, resolvedDeleted: Bool = false) {
        self.local = local
        self.remote = remote
        self.resolvedLocal = resolvedLocal
        self.resolvedDeleted = resolvedDeleted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        local = try c.decodeIfPresent(Data.self, forKey: .local)
        remote = try c.decodeIfPresent(Data.self, forKey: .remote)
        resolvedLocal = try c.decodeIfPresent(Data.self, forKey: .resolvedLocal)
        resolvedDeleted = try c.decodeIfPresent(Bool.self, forKey: .resolvedDeleted) ?? false
    }
}

private struct SyncConflictTracker {
    let pending: [String: SyncPendingConflict]
    var current: [String: SyncPendingConflict] = [:]

    /// 只有明确的解决动作绑定了这一份冲突版本，且本地内容正是当时确认的结果，才放行。
    /// 普通编辑（标题、时间戳、正文）都不算解决。
    mutating func resolved(key: String, local: Data?, remote: Data?) -> Bool {
        guard let previous = pending[key], previous.remote == remote else { return false }
        if previous.resolvedDeleted { return local == nil }
        guard let resolvedLocal = previous.resolvedLocal else { return false }
        return local == resolvedLocal
    }

    mutating func record(key: String, local: Data?, remote: Data?) {
        current[key] = SyncPendingConflict(local: local, remote: remote)
    }

    var mergedPending: [String: SyncPendingConflict] {
        var result = pending
        for (key, value) in current { result[key] = value }
        return result
    }
}

/// 一处让同步停下来的冲突。
///
/// 只有带 `conflict` 的才能在冲突面板里「采用结果」；模板、附件、原页快照、删除、
/// 元数据、标题这些没有一键采用的入口，界面只展示 `reason` 与安全指引。
/// 二进制内容永远不进 `conflict`，不会被交给模型。
struct SyncBlocker: Equatable, Identifiable {
    enum Kind: String, Equatable {
        /// 笔记正文两边都改了，`LineMerge` 合不干净。
        case note
        /// 标题 / 标题键归属冲突。
        case title
        /// 类型、状态、未知键等元数据两边不同。
        case metadata
        /// `templates/*.md`。
        case template
        /// 剪藏原页快照。
        case snapshot
        /// 附件与其他未识别文件。
        case attachment
        /// 一边删除、另一边改过。
        case deletion
        /// 重新打开剪藏同步时发现两边都改过。
        case reenable
    }

    /// 待处理清单里的键：`note:<id>` / `template:<名字>` / `file:<路径>`。
    var key: String
    var kind: Kind
    /// 给人看的原因（与 `Report.conflicts` 同一句话）。
    var reason: String
    /// 只有笔记正文冲突带它，才在冲突面板里有「采用结果」。
    var conflict: VaultConflict?

    var id: String { key + "|" + reason }

    /// 能否在冲突面板里点「采用结果」。
    var isAdoptable: Bool { conflict != nil }
}

/// 一轮远端合并先算出完整计划；只要还有冲突，就一个字节都不写回、不提交、不推送。
private struct SyncDisabledBaseEntry: Codable, Equatable {
    var path: String
    var baseSha: String?
}

private struct SyncDisabledState: Codable, Equatable {
    var entries: [SyncDisabledBaseEntry] = []
}

private struct SyncReenablePlan {
    var fileWrites: [(path: String, data: Data)] = []
    var fileDeletions: [String] = []
    var noteImports: [VaultFormat.Note] = []
    var noteDeletions: [String] = []
    var noteTrash: [VaultFormat.Note] = []
    var conflicts: [String] = []
    var notes: [String] = []
    var lastConflicts: [VaultConflict] = []
    var blockers: [SyncBlocker] = []
}

private struct SyncRemotePlan {
    var imports: [VaultFormat.Note] = []
    var imported = 0
    var removed = 0
    var noteTrash: [VaultFormat.Note] = []
    var noteDeletions: [String] = []
    var templateWrites: [(url: URL, data: Data)] = []
    var templateDeletions: [URL] = []
    var templateCount = 0
    var snapshotWrites: [(url: URL, data: Data)] = []
    var snapshotDeletions: [URL] = []
    var snapshotCount = 0
    var fileWrites: [(path: String, data: Data)] = []
    var fileDeletions: [String] = []
    var staged: Set<String> = []
    var conversationWrites: [(noteID: String, messages: [AIMessage])] = []
    var indexUpdates: [(path: String, mode: String?, sha: String?)] = []
    var conflicts: [String] = []
    var notes: [String] = []
    var blockers: [SyncBlocker] = []
}

/// vault 的导出、恢复、校验，以及基于 git 的双向同步。
///
/// 分工：git 只负责搬字节；合并由这里自己算。
/// 绝不让 git 做 merge —— 它会把 `<<<<<<<` 写进正文。
final class VaultSync {

    let repo: NoteRepository
    var settings: SyncSettings
    /// 最近一次同步里无法自动合并的正文冲突。由 `sync()` 重置。
    private(set) var lastConflicts: [VaultConflict] = []
    /// 最近一次同步里**全部**阻断同步的冲突（含模板 / 附件 / 原页快照 / 删除 / 元数据 / 标题）。
    /// 由 `sync()` 重置；`verify()` / `exportAll()` / `importAll()` 都不碰它。
    private(set) var lastBlockers: [SyncBlocker] = []
    /// 最近一次 `sync()` 的报表。校验、导出、导入不写它 —— 界面靠它区分
    /// 「这次真的跑了同步」与「只做了别的 vault 操作」，免得校验时把冲突状态误清。
    private(set) var lastSyncReport: Report?

    init(repo: NoteRepository, settings: SyncSettings) {
        self.repo = repo
        self.settings = settings
    }

    // MARK: - 路径

    var vaultURL: URL { settings.vaultURL }
    var notesURL: URL { vaultURL.appendingPathComponent(VaultFormat.notesDir, isDirectory: true) }
    var baseURL: URL { vaultURL.appendingPathComponent(VaultFormat.baseDir, isDirectory: true) }
    var conflictsURL: URL { vaultURL.appendingPathComponent(VaultFormat.conflictsDir, isDirectory: true) }
    private var pendingConflictsURL: URL { baseURL.appendingPathComponent(".pending-conflicts.json") }
    private var disabledStateURL: URL { baseURL.appendingPathComponent(".disabled-sync-bases.json") }
    var trashURL: URL { vaultURL.appendingPathComponent(VaultFormat.trashDir, isDirectory: true) }
    /// 日记模板目录。模板没有 id、不进库，真相就是这个目录里的文件。
    var templatesURL: URL { vaultURL.appendingPathComponent(VaultFormat.templatesDir, isDirectory: true) }

    /// 某个类型目录的完整 URL。
    func noteDirURL(_ dir: String) -> URL {
        vaultURL.appendingPathComponent(dir, isDirectory: true)
    }

    /// 所有已知笔记目录。`notes/` 一定在第一个。
    var noteDirURLs: [URL] { VaultFormat.noteDirs.map(noteDirURL) }

    var git: GitClient {
        GitClient(
            workDir: vaultURL,
            sshKeyPath: settings.effectiveSSHKeyPath,
            authorName: settings.authorName,
            authorEmail: settings.authorEmail
        )
    }

    func prepareDirectories() throws {
        let fm = FileManager.default
        for dir in [vaultURL, baseURL, conflictsURL, trashURL, templatesURL] + noteDirURLs {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        // AI 会话目录。它在 vault 根下，和 notes/ 平级，跟着 git 同步。
        try fm.createDirectory(
            at: vaultURL.appendingPathComponent(VaultFormat.aiDir, isDirectory: true),
            withIntermediateDirectories: true
        )
        let ignore = vaultURL.appendingPathComponent(".gitignore")
        try VaultFormat.writeAtomic(Data(VaultFormat.gitignore.utf8), to: ignore)
    }

    /// 某类型是否纳入同步。剪藏可以单独关掉，避免把长正文推上 git。
    ///
    /// 只按类型判：批注（`annotation`）不是剪藏，即使 `sourceId` 指向一篇剪藏，
    /// 关掉「同步剪藏」时批注照常同步（正文与锚点留在 git，不会因源剪藏不同步而丢）。
    private func shouldSync(type: String) -> Bool {
        settings.syncClips || type != NoteTypes.clipID
    }

    /// git 状态判断与暂存要排除的 pathspec（`:(exclude)` 形态）。
    ///
    /// - 关闭「同步剪藏」：`clips/` 与整个 `attachments/`（剪藏图片 + 原页快照）都不进提交。
    /// - 开着「同步剪藏」但关闭「同步原页快照」：只排除 `attachments/<id>/original.html`，
    ///   同目录的普通图片照旧提交。
    ///
    /// 开关只决定**本机**暂存与「有没有改动」的判断：关掉后本机改、删快照不产生提交，
    /// 重新打开才把积下的改动补推上去；已经推上去的快照不会从远端历史里被撤回。
    /// 远端独有/改过的快照由 `resolveSnapshots` 逐个三方合并（无论开关都要保住远端最新树里那一份）。
    /// 普通图片等其它附件文件不在这个处理范围：落后的设备做合并推送时走 `merge -s ours`，
    /// 树取我方，远端新增而本机没落盘的附件文件会从远端最新提交上消失（旧提交仍可取回）。
    static func gitExcludes(for settings: SyncSettings) -> [String] {
        guard settings.syncClips else {
            return [VaultFormat.noteDir(for: NoteTypes.clipID), ClipAttachments.dirName]
        }
        guard !settings.syncClipSnapshots else { return [] }
        return [ClipSnapshotStore.gitExcludePathspec]
    }

    /// 撤出暂存区用的正面 pathspec，与 `gitExcludes(for:)` 成对。
    ///
    /// 不能用排除形态：`git reset -- ':(exclude)…'` 的意思是「除它以外全部撤掉」。
    static func gitUnstagePaths(for settings: SyncSettings) -> [String] {
        guard settings.syncClips else {
            return [VaultFormat.noteDir(for: NoteTypes.clipID), ClipAttachments.dirName]
        }
        guard !settings.syncClipSnapshots else { return [] }
        return [ClipSnapshotStore.gitPathspec]
    }

    private var gitExcludes: [String] { Self.gitExcludes(for: settings) }
    private var unstagePaths: [String] { Self.gitUnstagePaths(for: settings) }

    // MARK: - 导出

    /// 把库写成 vault。返回真正改动的文件数（幂等：内容没变一个字节都不碰）。
    ///
    /// **导出只写不删。** 库空了（换机器、库文件丢了）不能连带把 vault 清空 ——
    /// 那样一次误操作就把备份也干掉。删除只走 `removeFromVault`，由用户动作触发。
    @discardableResult
    func exportAll() throws -> Int {
        try prepareDirectories()
        let snapshot = try repo.vaultNotes().filter { shouldSync(type: $0.type) }
        var written = 0
        var live = Set<String>()

        for note in snapshot {
            live.insert(note.id)
            let data = Data(VaultFormat.encode(note).utf8)
            let url = noteDirURL(VaultFormat.noteDir(for: note.type))
                .appendingPathComponent(VaultFormat.noteFileName(id: note.id, type: note.type))
            if try VaultFormat.writeAtomic(data, to: url) { written += 1 }
        }

        _ = live
        let conversations = exportConversations()
        written += conversations.written
        let manifest = VaultFormat.makeManifest(
            snapshot,
            conversations: conversations.entries,
            templates: readTemplateFiles()
        )
        if try VaultFormat.writeAtomic(
            VaultFormat.encodeManifest(manifest),
            to: vaultURL.appendingPathComponent(VaultFormat.manifestName)
        ) {
            written += 1
        }
        return written
    }

    /// 读 `templates/*.md`。读不出来的（目录不在、编码不对）跳过，不抛错。
    ///
    /// 模板只存磁盘：`exportAll` 不写它们，manifest 与校验都从这里取。
    private func readTemplateFiles() -> [(name: String, text: String)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: templatesURL.path)) ?? []
        var out: [(name: String, text: String)] = []
        for name in names.sorted() where name.hasSuffix(".md") {
            guard let text = try? String(contentsOf: templatesURL.appendingPathComponent(name), encoding: .utf8)
            else { continue }
            out.append((name, text))
        }
        return out
    }

    /// 把 `ai/*.jsonl` 写进 vault。只写不删，和笔记一致。
    ///
    /// 会话本来就是在 vault 目录里读写的，这里再写一次是为了两件事：
    /// 库外的旧会话能在换目录时被收拢，以及 manifest 拿到一致的条目。
    @discardableResult
    func exportConversations() -> (written: Int, entries: [(id: String, text: String, updated: Int64)]) {
        let store = AIConversationStore(vaultURL: vaultURL)
        var written = 0
        var entries: [(id: String, text: String, updated: Int64)] = []
        for (noteID, messages) in store.loadAll().sorted(by: { $0.key < $1.key }) {
            let kept = AIConversation.trim(messages)
            guard !kept.isEmpty else { continue }
            let text = AIConversation.encode(kept)
            if (try? store.save(kept, noteID: noteID)) == true { written += 1 }
            entries.append((noteID, text, kept.last?.at ?? 0))
        }
        return (written, entries)
    }

    /// 笔记被删掉时同步删掉 vault 里的文件。只有用户主动删除才调用。
    func removeFromVault(id: String) throws {
        let fm = FileManager.default
        // 类型可能已经被改过，逐个目录找，不让旧目录里的文件变成孤儿。
        // 日记的文件名是日期，不是 id，所以两种名字都要试。
        var names = [VaultFormat.fileName(for: id)]
        if let date = VaultFormat.journalDate(fromID: id) {
            names.append(VaultFormat.fileName(for: date))
        }
        for dir in noteDirURLs {
            for name in names {
                let file = dir.appendingPathComponent(name)
                if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
            }
        }
        let base = baseFileURL(id)
        if fm.fileExists(atPath: base.path) { try fm.removeItem(at: base) }
    }

    // MARK: - 读取 vault

    func readVaultNotes() throws -> [VaultFormat.Note] {
        var entries: [(dir: String, note: VaultFormat.Note)] = []
        for dir in VaultFormat.noteDirs {
            let base = noteDirURL(dir)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
            for name in names.sorted() where name.hasSuffix(".md") {
                let url = base.appendingPathComponent(name)
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                guard let note = try? VaultFormat.decode(text) else { continue }
                entries.append((dir, note))
            }
        }
        return VaultFormat.dedupe(entries)
    }

    /// 从 vault 全量恢复（新机器、或库被清空）。返回报告。
    @discardableResult
    func importAll() throws -> VaultImportReport {
        // 关闭「同步剪藏」时，从 vault 恢复也不能把剪藏拉回库。
        let notes = try readVaultNotes().filter { shouldSync(type: $0.type) }
        return try repo.importVaultNotes(notes)
    }

    // MARK: - 校验

    struct VerifyResult {
        var ok: Bool
        var problems: [String]
        var summary: String
    }

    func verify() throws -> VerifyResult {
        var problems: [String] = []
        let fm = FileManager.default

        if !fm.fileExists(atPath: vaultURL.path) {
            return VerifyResult(ok: false, problems: ["vault 目录不存在"], summary: "未初始化")
        }

        let manifestURL = vaultURL.appendingPathComponent(VaultFormat.manifestName)
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = VaultFormat.decodeManifest(data)
        else {
            return VerifyResult(ok: false, problems: ["manifest.json 缺失或损坏"], summary: "未初始化")
        }

        var fileIds = Set<String>()
        for dir in noteDirURLs {
            let files = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in files where name.hasSuffix(".md") {
                guard let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8),
                      let note = try? VaultFormat.decode(text)
                else { continue }
                guard shouldSync(type: note.type) else { continue }
                fileIds.insert(note.id)
            }
        }
        let enabledDirs = Set(VaultFormat.noteDirs.filter { settings.syncClips || $0 != VaultFormat.noteDir(for: NoteTypes.clipID) })
        let manifestIds = Set(manifest.notes
            .filter { enabledDirs.contains($0.dir ?? VaultFormat.notesDir) }
            .map(\.id))

        if fileIds != manifestIds {
            let missing = manifestIds.subtracting(fileIds)
            let extra = fileIds.subtracting(manifestIds)
            if !missing.isEmpty { problems.append("manifest 里有 \(missing.count) 篇文件不存在") }
            if !extra.isEmpty { problems.append("有 \(extra.count) 篇文件不在 manifest 里") }
        }
        if manifest.count != manifest.notes.count {
            problems.append("manifest.count 与条目数不符")
        }

        if manifest.schema < VaultFormat.manifestSchema {
            problems.append("manifest 是旧版本（schema \(manifest.schema)），下次同步会按整篇重写")
        } else {
            var hashMismatch = 0
            for entry in manifest.notes where enabledDirs.contains(entry.dir ?? VaultFormat.notesDir) {
                let dir = entry.dir ?? VaultFormat.notesDir
                let file = entry.file ?? VaultFormat.fileName(for: entry.id)
                let url = noteDirURL(dir).appendingPathComponent(file)
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    hashMismatch += 1
                    continue
                }
                guard let note = try? VaultFormat.decode(text) else {
                    problems.append("\(entry.id) 解析失败")
                    continue
                }
                if VaultFormat.contentHash(note) != entry.hash { hashMismatch += 1 }
            }
            if hashMismatch > 0 { problems.append("\(hashMismatch) 篇整篇哈希与 manifest 不一致") }
        }

        // 会话文件校验。旧 manifest 没有这个字段，按空数组对待，不报错。
        let aiDirURL = vaultURL.appendingPathComponent(VaultFormat.aiDir, isDirectory: true)
        let aiFiles = (try? fm.contentsOfDirectory(atPath: aiDirURL.path)) ?? []
        var diskConversations: [String: String] = [:]
        for name in aiFiles where name.hasSuffix("." + AIConversation.fileExtension) {
            guard let noteID = AIConversation.noteID(fromFileName: name),
                  let text = try? String(contentsOf: aiDirURL.appendingPathComponent(name), encoding: .utf8)
            else { continue }
            diskConversations[noteID] = text
        }
        let manifestConversations = Dictionary(
            manifest.conversations.map { ($0.id, $0.hash) },
            uniquingKeysWith: { first, _ in first }
        )
        let missingConversations = Set(manifestConversations.keys).subtracting(diskConversations.keys)
        let extraConversations = Set(diskConversations.keys).subtracting(manifestConversations.keys)
        if !missingConversations.isEmpty {
            problems.append("\(missingConversations.count) 个会话在 manifest 里有、文件不存在")
        }
        if !extraConversations.isEmpty {
            problems.append("\(extraConversations.count) 个会话文件不在 manifest 里，下次同步会补上")
        }
        var conversationMismatch = 0
        for (noteID, text) in diskConversations {
            guard let expected = manifestConversations[noteID] else { continue }
            if VaultFormat.conversationHash(text) != expected { conversationMismatch += 1 }
        }
        if conversationMismatch > 0 {
            problems.append("\(conversationMismatch) 个会话文件哈希与 manifest 不一致")
        }

        // 模板校验。旧 manifest 没这个字段，按空数组对待；缺失、多出、被改过都报出来。
        var diskTemplateHashes: [String: String] = [:]
        for entry in readTemplateFiles() {
            diskTemplateHashes[entry.name] = VaultFormat.templateHash(entry.text)
        }
        let manifestTemplateHashes = Dictionary(
            manifest.templates.map { ($0.name, $0.hash) },
            uniquingKeysWith: { first, _ in first }
        )
        let missingTemplates = Set(manifestTemplateHashes.keys).subtracting(diskTemplateHashes.keys)
        let extraTemplates = Set(diskTemplateHashes.keys).subtracting(manifestTemplateHashes.keys)
        if !missingTemplates.isEmpty {
            problems.append("manifest 里有 \(missingTemplates.count) 份模板文件不存在")
        }
        if !extraTemplates.isEmpty {
            problems.append("有 \(extraTemplates.count) 份模板不在 manifest 里，下次同步会补上")
        }
        var templateMismatch = 0
        for (name, hash) in diskTemplateHashes {
            guard let expected = manifestTemplateHashes[name] else { continue }
            if hash != expected { templateMismatch += 1 }
        }
        if templateMismatch > 0 {
            problems.append("\(templateMismatch) 份模板哈希与 manifest 不一致")
        }

        let local = try repo.vaultNotes().filter { shouldSync(type: $0.type) }
        let enabledManifestCount = manifest.notes
            .filter { enabledDirs.contains($0.dir ?? VaultFormat.notesDir) }
            .count
        if local.count != enabledManifestCount {
            problems.append("库里 \(local.count) 篇，vault 里 \(enabledManifestCount) 篇")
        }

        let git = self.git
        if git.isRepository() {
            let branch = (try? git.currentBranch()) ?? settings.branch
            if git.remoteURL() == nil { problems.append("没有配置远端") }
            let ab = git.aheadBehind(branch: branch)
            if ab.ahead > 0 || ab.behind > 0 {
                problems.append("与远端不同步：领先 \(ab.ahead)，落后 \(ab.behind)")
            }
        }

        let ok = problems.isEmpty
        let summary = ok
            ? "\(manifest.count) 篇，哈希一致"
            : "\(problems.count) 个问题"
        return VerifyResult(ok: ok, problems: problems, summary: summary)
    }

    // MARK: - 同步

    struct Report {
        var exportedFiles = 0
        var importedNotes = 0
        var removedNotes = 0
        var templatesSynced = 0
        /// 按三方合并写回 / 删除的原页快照份数。
        var snapshotsSynced = 0
        var pushed = false
        var conflicts: [String] = []
        var notes: [String] = []

        var summary: String {
            var parts: [String] = []
            if importedNotes > 0 { parts.append("拉入 \(importedNotes) 篇") }
            if removedNotes > 0 { parts.append("远端删除 \(removedNotes) 篇") }
            if templatesSynced > 0 { parts.append("模板 \(templatesSynced) 份") }
            if snapshotsSynced > 0 { parts.append("原页快照 \(snapshotsSynced) 份") }
            if exportedFiles > 0 { parts.append("写出 \(exportedFiles) 个文件") }
            if pushed { parts.append("已推送") }
            if !conflicts.isEmpty { parts.append("\(conflicts.count) 处冲突待处理") }
            return parts.isEmpty ? "无变化" : parts.joined(separator: "，")
        }
    }

    /// 双向同步。失败抛错，调用方负责提示。
    func sync() throws -> Report {
        lastConflicts = []
        lastBlockers = []
        var report = Report()
        // 抛错也记下这次同步跑过：界面据此更新冲突状态，而不是停在旧的一份。
        defer { lastSyncReport = report }

        // 重新打开「同步剪藏」后，先把关闭期间远端留下的剪藏/附件与本地基线逐项核对：
        // 本地没改才取远端，只有一边改才保留那一边，两边都改则阻断并留档，绝不静默覆盖。
        if settings.syncClips {
            let disabled = try loadDisabledState()
            if !disabled.entries.isEmpty {
                let earlyGit = self.git
                if earlyGit.isRepository(), settings.isConfigured {
                    if earlyGit.remoteURL() != settings.remoteURL {
                        try earlyGit.setRemote(settings.remoteURL)
                    }
                    try earlyGit.fetch()
                    let branch = (try? earlyGit.currentBranch()) ?? settings.branch
                    if earlyGit.remoteBranchExists(branch) {
                        let early = try reconcileReenabledClipPaths(git: earlyGit, branch: branch)
                        if !early.conflicts.isEmpty {
                            report.conflicts += early.conflicts
                            report.notes += early.notes
                            lastConflicts += early.lastConflicts
                            lastBlockers += early.blockers
                            return report
                        }
                        report.notes += early.notes
                    }
                }
            }
        }

        // 先补齐「vault 里有、库里没有」的笔记。
        // 换机器、库文件丢了、库被清空，都靠这一步自动恢复 —— 用户不需要先点「从 vault 恢复」。
        report.importedNotes += try reconcileWithDisk()

        report.exportedFiles = try exportAll()

        let git = self.git
        if !git.isRepository() {
            guard settings.isConfigured else {
                throw SyncError.notConfigured
            }
            try git.initialize(remote: settings.remoteURL, branch: settings.branch)
        } else if settings.isConfigured, git.remoteURL() != settings.remoteURL {
            try git.setRemote(settings.remoteURL)
        }

        // 关闭「同步剪藏」或「同步原页快照」时，对应路径既不进暂存，也不参与「有没有改动」的判断。
        // 暂存区里可能残留旧版本或手工 `git add` 留下的文件，先撤下来。
        let excludes = gitExcludes
        if !unstagePaths.isEmpty { git.unstage(unstagePaths) }
        if git.hasLocalChanges(excluding: excludes) {
            try git.stageAll(excluding: excludes)
            if git.stagedChangesExist() {
                try git.commit(commitMessage())
            }
        }

        try git.fetch()
        let branch = (try? git.currentBranch()) ?? settings.branch

        if !git.remoteBranchExists(branch) {
            try git.push(branch: branch, setUpstream: true)
            report.pushed = true
            try writeBaseFiles()
            clearPendingConflicts()
            if settings.syncClips { clearDisabledState() }
            return report
        }

        var attempt = 0
        while true {
            attempt += 1
            let ab = git.aheadBehind(branch: branch)
            if ab.behind > 0 {
                let resolution = try resolveRemote(branch: branch)
                report.importedNotes += resolution.imported
                report.removedNotes += resolution.removed
                report.templatesSynced += resolution.templates
                report.snapshotsSynced += resolution.snapshots
                report.conflicts += resolution.conflicts
                report.notes += resolution.notes
                lastBlockers += resolution.blockers
                if !resolution.conflicts.isEmpty {
                    // 冲突时 resolveRemote 只写了归档与待处理清单；不写回、不提交、不合并、不推送，
                    // 也不调用 writeBaseFiles()，共同基线停在冲突前。
                    return report
                }

                // 顺序很重要：先把合并结果提交成普通提交，工作区干净了才能让 git 记录合并。
                // 反过来的话，`git merge` 会因为暂存区有改动而失败，历史里就没有远端那个父提交。
                report.exportedFiles += try exportAll()
                try git.stageAll(excluding: gitExcludes)
                let message = "merge: 同步 \(deviceShortId()) \(timestamp())"
                if git.stagedChangesExist() {
                    try git.commit(message)
                }
                if git.mergeBase("origin/\(branch)") != nil {
                    git.beginMergeKeepingOurs("origin/\(branch)")
                    try git.commit(message, allowEmpty: true)
                } else if git.isTreeEqual(to: "origin/\(branch)") {
                    // 没有共同祖先，且内容已经一致：直接采纳远端历史，别制造分叉。
                    git.resetHard("origin/\(branch)")
                } else {
                    git.beginMergeKeepingOurs("origin/\(branch)", allowUnrelated: true)
                    try git.commit(message, allowEmpty: true)
                }
            }

            do {
                if git.aheadBehind(branch: branch).ahead > 0 || !git.remoteBranchExists(branch) {
                    try git.push(branch: branch)
                    report.pushed = true
                }
                break
            } catch {
                // 多设备并发推送会被拒。重拉一次再解一次，第二次还失败就报错。
                if attempt >= 2 { throw error }
                try git.fetch()
            }
        }

        try writeBaseFiles()
        clearPendingConflicts()
        if settings.syncClips { clearDisabledState() }
        return report
    }

    enum SyncError: LocalizedError {
        case notConfigured
        case badRemote(String)
        case unsafePath(String)
        case invalidConflictState
        case titleConflict([String])

        var errorDescription: String? {
            switch self {
            case .notConfigured: return "还没配置远端仓库地址"
            case .badRemote(let url): return "远端地址不像是 git 仓库：\(url)"
            case .unsafePath(let path): return "远端仓库含有不安全的路径，已停止同步：\(path)"
            case .invalidConflictState: return "本机待处理冲突记录无法读取，已保留本机与远端内容并停止同步。"
            case .titleConflict(let conflicts): return conflicts.joined(separator: "；")
            }
        }
    }

    /// 磁盘上有、库里没有的笔记，直接收进库。返回收进来的篇数。
    ///
    /// 删除笔记会同时删掉 vault 文件（`removeFromVault`），所以「文件在而库里没有」
    /// 只可能是库丢了。
    @discardableResult
    func reconcileWithDisk() throws -> Int {
        let disk = try readVaultNotes()
        guard !disk.isEmpty else { return 0 }
        let known = Set(try repo.vaultNotes().map(\.id))
        let missing = disk.filter { !known.contains($0.id) && shouldSync(type: $0.type) }
        guard !missing.isEmpty else { return 0 }
        let report = try repo.importVaultNotes(missing)
        return report.inserted + report.updated
    }

    // MARK: - AI 会话合并

    /// 把远端改过的 `ai/*.jsonl` 与本地的三方合并，结果写回本地。
    ///
    /// base 取 merge-base 那一版，所以两边各自追加的消息会并到一起，
    /// 清空标记也按时间生效。返回合并过的会话数。
    @discardableResult
    func mergeRemoteConversations(
        git: GitClient,
        baseRev: String,
        branch: String,
        changed: [String]
    ) -> Int {
        let store = AIConversationStore(vaultURL: vaultURL)
        var merged = 0
        for path in changed {
            guard path.hasPrefix(VaultFormat.aiDir + "/") else { continue }
            guard let name = path.split(separator: "/").last.map(String.init),
                  let noteID = AIConversation.noteID(fromFileName: name)
            else { continue }

            let remoteText = git.fileContent(path: path, ref: "origin/\(branch)") ?? ""
            let baseText = git.fileContent(path: path, ref: baseRev) ?? ""
            let local = store.load(noteID: noteID).messages
            let remote = AIConversation.decode(remoteText).messages
            let base = AIConversation.decode(baseText).messages

            let result = AIConversation.merge(base: base, local: local, remote: remote)
            guard !result.isEmpty, result != local else { continue }
            if (try? store.save(result, noteID: noteID)) != nil { merged += 1 }
        }
        return merged
    }

    // MARK: - 冲突解决

    private struct Resolution {
        var imported = 0
        var removed = 0
        var templates = 0
        var snapshots = 0
        var conflicts: [String] = []
        var notes: [String] = []
        var blockers: [SyncBlocker] = []
    }

    private func resolveRemote(branch: String) throws -> Resolution {
        var result = Resolution()
        let git = self.git
        let remoteRef = "origin/\(branch)"
        let baseRev = git.mergeBase(remoteRef) ?? "HEAD"
        let changed = git.changedPaths(from: baseRev, to: remoteRef)
        let changedNoRenames = git.changedPaths(from: baseRev, to: remoteRef, noRenames: true)

        // 远端路径先过安全校验，再决定是否读写本机或索引。
        for path in Set(changed).union(changedNoRenames).sorted()
        where path != VaultFormat.manifestName && path != ".gitignore" {
            guard isSafeVaultRelativePath(path) else { throw SyncError.unsafePath(path) }
        }

        var tracker = SyncConflictTracker(pending: try loadPendingConflicts())
        var plan = SyncRemotePlan()

        // 关闭「同步剪藏」时，远端已有 clips/ 与 attachments/ 条目必须原样留在推送树里，
        // 但一个字节都不能写进本机工作区，也不能让本机被排除的改动混进远端。
        let disabledPaths: [String]
        if settings.syncClips {
            disabledPaths = []
        } else {
            disabledPaths = changedNoRenames.filter { isDisabledClipSyncPath($0) }
        }
        let disabledSet = Set(disabledPaths)
        if !disabledPaths.isEmpty {
            plan.indexUpdates += try remoteIndexUpdates(git: git, branch: branch, baseRev: baseRev, paths: disabledPaths)
        }

        // AI 会话按消息 id 三方合并（只生成计划，冲突时不写本机）。
        planConversationMerges(
            git: git, baseRev: baseRev, branch: branch,
            changed: changedNoRenames.filter { !disabledSet.contains($0) }, plan: &plan
        )

        // 模板按行三方合并。
        planTemplates(
            git: git, branch: branch,
            changed: changedNoRenames.filter { VaultFormat.isTemplatePath($0) && !disabledSet.contains($0) },
            tracker: &tracker, plan: &plan
        )

        // 原页快照按字节三方合并；关闭快照同步时只在索引里保留远端版本。
        try planSnapshots(
            git: git, branch: branch, baseRev: baseRev,
            changed: changedNoRenames, disabled: disabledSet,
            tracker: &tracker, plan: &plan
        )

        // 其余附件与未识别文件按原始字节三方保留。
        try planGenericFiles(
            git: git, branch: branch, baseRev: baseRev,
            changed: changedNoRenames, disabled: disabledSet,
            tracker: &tracker, plan: &plan
        )

        // 笔记按 id 合并。
        try planNotes(
            git: git, branch: branch, baseRev: baseRev,
            changed: changed, disabled: disabledSet,
            tracker: &tracker, plan: &plan
        )

        if !plan.conflicts.isEmpty {
            // 归档已写、待处理清单落盘；本机笔记/附件/模板正文和基线都不动。
            try savePendingConflicts(tracker.mergedPending)
            result.conflicts = plan.conflicts
            result.notes = plan.notes
            result.blockers = plan.blockers
            return result
        }

        // 没有冲突：按计划写回本机，随后由 sync() 正常提交、合并、推送。
        if !disabledPaths.isEmpty {
            var state = try loadDisabledState()
            var known = Set(state.entries.map(\.path))
            for path in disabledPaths.sorted() where !known.contains(path) {
                let baseEntry = try git.fileEntry(path: path, ref: baseRev)
                state.entries.append(SyncDisabledBaseEntry(path: path, baseSha: baseEntry?.sha))
                known.insert(path)
            }
            try saveDisabledState(state)
        }
        try applyRemotePlan(plan, git: git)
        result.imported = plan.imported
        result.removed = plan.removed
        result.templates = plan.templateCount
        result.snapshots = plan.snapshotCount
        result.notes = plan.notes
        return result
    }

    // MARK: - 冲突与路径辅助

    private func loadPendingConflicts() throws -> [String: SyncPendingConflict] {
        let url = pendingConflictsURL
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode([String: SyncPendingConflict].self, from: data)
        } catch {
            throw SyncError.invalidConflictState
        }
    }

    private func savePendingConflicts(_ pending: [String: SyncPendingConflict]) throws {
        guard !pending.isEmpty else {
            clearPendingConflicts()
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(pending)
            _ = try VaultFormat.writeAtomic(data, to: pendingConflictsURL)
        } catch {
            throw SyncError.invalidConflictState
        }
    }

    private func clearPendingConflicts() {
        guard FileManager.default.fileExists(atPath: pendingConflictsURL.path) else { return }
        try? FileManager.default.removeItem(at: pendingConflictsURL)
    }

    // MARK: - 明确的冲突解决确认（供 AppState 在“采用结果”后接线）

    /// 只核对不写盘：这份冲突仍是待处理冲突里的那一份（本机 / 远端版本都对得上），
    /// 且当前本机笔记正文正好是 `currentBody`。
    ///
    /// `applyConflictResolution` 写库前先问它：过期面板 / 远端又改过在这里就拦住，不动正文。
    func validateConflictResolution(_ conflict: VaultConflict, currentBody: String) throws -> Bool {
        let pending = try loadPendingConflicts()
        let key = "note:\(conflict.noteId)"
        guard let entry = pending[key] else { return false }
        guard let localNote = entry.local.flatMap({ String(data: $0, encoding: .utf8) })
                .flatMap({ try? VaultFormat.decode($0) }),
              localNote.title == conflict.title,
              localNote.body == conflict.ours else { return false }
        let remoteBody: String
        if let remoteData = entry.remote {
            guard let text = String(data: remoteData, encoding: .utf8),
                  let remoteNote = try? VaultFormat.decode(text) else { return false }
            remoteBody = remoteNote.body
        } else {
            remoteBody = ""
        }
        guard remoteBody == conflict.theirs else { return false }
        guard let current = try vaultNotesForResolution().first(where: { $0.id == conflict.noteId }),
              current.body == currentBody else { return false }
        return true
    }

    /// 记录一次显式的笔记冲突解决。必须在写入合并结果后调用。
    /// 只接受与当前待处理冲突的本地/远端版本一致的 `VaultConflict`，并绑定刚保存的 `resolvedBody`。
    @discardableResult
    func acknowledgeConflictResolution(_ conflict: VaultConflict, resolvedBody: String) throws -> Bool {
        guard try validateConflictResolution(conflict, currentBody: resolvedBody) else { return false }
        var pending = try loadPendingConflicts()
        let key = "note:\(conflict.noteId)"
        guard let entry = pending[key],
              let current = try vaultNotesForResolution().first(where: { $0.id == conflict.noteId }) else {
            return false
        }
        pending[key] = SyncPendingConflict(
            local: entry.local, remote: entry.remote,
            resolvedLocal: Data(VaultFormat.encode(current).utf8), resolvedDeleted: false
        )
        try savePendingConflicts(pending)
        return true
    }

    /// 不依赖旧 `VaultConflict` 的显式解决：把当前本机笔记（或当前删除）记为已确认结果。
    @discardableResult
    func acknowledgeConflictResolution(noteID: String) throws -> Bool {
        var pending = try loadPendingConflicts()
        let key = "note:\(noteID)"
        guard let entry = pending[key] else { return false }
        let current = try vaultNotesForResolution().first(where: { $0.id == noteID })
        pending[key] = SyncPendingConflict(
            local: entry.local, remote: entry.remote,
            resolvedLocal: current.map { Data(VaultFormat.encode($0).utf8) },
            resolvedDeleted: current == nil
        )
        try savePendingConflicts(pending)
        return true
    }

    /// 显式确认一个普通文件/附件的冲突解决：把当前本机字节（或当前删除）记为已确认结果。
    @discardableResult
    func acknowledgeConflictResolution(filePath: String) throws -> Bool {
        var pending = try loadPendingConflicts()
        let key = "file:\(filePath)"
        guard let entry = pending[key] else { return false }
        let data = try readWorkingFile(try safeVaultURL(for: filePath))
        pending[key] = SyncPendingConflict(
            local: entry.local, remote: entry.remote,
            resolvedLocal: data, resolvedDeleted: data == nil
        )
        try savePendingConflicts(pending)
        return true
    }

    /// 显式确认一个模板冲突的解决。
    @discardableResult
    func acknowledgeConflictResolution(template fileName: String) throws -> Bool {
        var pending = try loadPendingConflicts()
        let key = "template:\(fileName)"
        guard let entry = pending[key] else { return false }
        let url = templatesURL.appendingPathComponent(fileName)
        let data = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        pending[key] = SyncPendingConflict(
            local: entry.local, remote: entry.remote,
            resolvedLocal: data, resolvedDeleted: data == nil
        )
        try savePendingConflicts(pending)
        return true
    }

    private func vaultNotesForResolution() throws -> [VaultFormat.Note] {
        try repo.vaultNotes()
    }

    private func loadDisabledState() throws -> SyncDisabledState {
        let url = disabledStateURL
        guard FileManager.default.fileExists(atPath: url.path) else { return SyncDisabledState() }
        do {
            return try JSONDecoder().decode(SyncDisabledState.self, from: Data(contentsOf: url))
        } catch {
            throw SyncError.invalidConflictState
        }
    }

    private func saveDisabledState(_ state: SyncDisabledState) throws {
        guard !state.entries.isEmpty else {
            clearDisabledState()
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            _ = try VaultFormat.writeAtomic(try encoder.encode(state), to: disabledStateURL)
        } catch {
            throw SyncError.invalidConflictState
        }
    }

    private func clearDisabledState() {
        guard FileManager.default.fileExists(atPath: disabledStateURL.path) else { return }
        try? FileManager.default.removeItem(at: disabledStateURL)
    }

    /// 重新启用「同步剪藏」时，关闭期间保留在索引/历史里的远端剪藏与附件要按旧的 base 做三方判定。
    private func reconcileReenabledClipPaths(git: GitClient, branch: String) throws -> SyncReenablePlan {
        var plan = SyncReenablePlan()
        let state = try loadDisabledState()
        guard !state.entries.isEmpty else { return plan }
        var tracker = SyncConflictTracker(pending: try loadPendingConflicts())
        let clipsPrefix = VaultFormat.noteDir(for: NoteTypes.clipID) + "/"
        let remoteRef = "origin/\(branch)"
        let repoById = Dictionary(uniqueKeysWithValues: try repo.vaultNotes().map { ($0.id, $0) })

        func decodeNote(_ data: Data?) -> VaultFormat.Note? {
            guard let data, let text = String(data: data, encoding: .utf8) else { return nil }
            return try? VaultFormat.decode(text)
        }

        for entry in state.entries.sorted(by: { $0.path < $1.path }) {
            let path = entry.path
            guard isSafeVaultRelativePath(path) else { throw SyncError.unsafePath(path) }
            let localURL = try safeVaultURL(for: path)
            let local = try readWorkingFile(localURL)
            let remote = try git.fileData(path: path, ref: remoteRef)
            let base: Data?
            if let sha = entry.baseSha {
                base = try git.blobData(sha: sha)
            } else {
                base = nil
            }
            let isClipNote = VaultFormat.isNotePath(path) && path.hasPrefix(clipsPrefix)
            let localNote = decodeNote(local)
            let remoteNote = decodeNote(remote)
            let baseNote = decodeNote(base)
            let key: String
            if isClipNote {
                let noteID = localNote?.id ?? remoteNote?.id
                    ?? VaultFormat.noteID(fromFileName: (path as NSString).lastPathComponent) ?? path
                key = "note:\(noteID)"
            } else {
                key = "file:\(path)"
            }

            func refreshLocalClipInRepo() {
                guard isClipNote, let localNote else { return }
                if let existing = repoById[localNote.id],
                   Data(VaultFormat.encode(existing).utf8) == local {
                    return
                }
                plan.noteImports.append(localNote)
            }

            if local == remote {
                refreshLocalClipInRepo()
                continue
            }
            if local == base {
                // 本地没改：跟随远端（含远端删除）。
                if let remote {
                    if isClipNote, let remoteNote { plan.noteImports.append(remoteNote) }
                    plan.fileWrites.append((path, remote))
                    plan.notes.append("恢复剪藏同步：拉入远端 \(path)")
                } else {
                    if isClipNote, let localNote {
                        plan.noteTrash.append(localNote)
                        plan.noteDeletions.append(localNote.id)
                    }
                    plan.fileDeletions.append(path)
                    plan.notes.append("恢复剪藏同步：跟随远端删除 \(path)")
                }
                continue
            }
            if remote == base {
                // 只有本地改了：保留本地，随后正常同步推送。
                refreshLocalClipInRepo()
                plan.notes.append("恢复剪藏同步：保留本地 \(path)")
                continue
            }
            // 两边都改（或两边各自新建）：先看是否为已解决冲突后的本地修改。
            if tracker.resolved(key: key, local: local, remote: remote) {
                refreshLocalClipInRepo()
                plan.notes.append("恢复剪藏同步：采用已解决的本地 \(path)")
                continue
            }
            tracker.record(key: key, local: local, remote: remote)
            let reenableReason = "《\(path)》恢复剪藏同步时本地与远端都有改动，已保留本机，远端版本已留档"
            plan.conflicts.append(reenableReason)
            var reenableConflict: VaultConflict?
            if isClipNote, (localNote != nil || remoteNote != nil) {
                archiveConflict(localNote, remote: remoteNote, id: localNote?.id ?? remoteNote?.id ?? path)
                if let localNote, let remoteNote {
                    let conflict = VaultConflict(
                        noteId: localNote.id, title: localNote.title,
                        base: baseNote?.body ?? "", ours: localNote.body, theirs: remoteNote.body
                    )
                    reenableConflict = conflict
                    plan.lastConflicts.append(conflict)
                }
            } else {
                try archiveFileConflict(path: path, local: local, remote: remote)
            }
            plan.blockers.append(SyncBlocker(
                key: key, kind: .reenable, reason: reenableReason, conflict: reenableConflict
            ))
        }

        let titleConflicts = try previewImportTitleConflicts(plan.noteImports)
        if !titleConflicts.isEmpty {
            plan.conflicts.append(contentsOf: titleConflicts)
            plan.blockers += titleConflicts.map {
                SyncBlocker(key: "title", kind: .title, reason: $0, conflict: nil)
            }
        }
        if !plan.conflicts.isEmpty {
            try savePendingConflicts(tracker.mergedPending)
            return plan
        }

        for action in plan.fileWrites {
            let url = try safeVaultURL(for: action.path)
            _ = try VaultFormat.writeAtomic(action.data, to: url)
        }
        for path in plan.fileDeletions {
            let url = try safeVaultURL(for: path)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        for note in plan.noteTrash {
            archiveToTrash(note, reason: "remote-deleted")
        }
        if !plan.noteImports.isEmpty {
            let report = try repo.importVaultNotes(plan.noteImports)
            if !report.titleConflicts.isEmpty { throw SyncError.titleConflict(report.titleConflicts) }
        }
        for id in plan.noteDeletions {
            try? repo.delete(id: id)
            try? removeFromVault(id: id)
        }
        return plan
    }

    private func isDisabledClipSyncPath(_ path: String) -> Bool {
        guard !settings.syncClips else { return false }
        let clips = VaultFormat.noteDir(for: NoteTypes.clipID)
        let attachments = ClipAttachments.dirName
        return path == clips || path.hasPrefix(clips + "/")
            || path == attachments || path.hasPrefix(attachments + "/")
    }

    private func isConversationPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard parts.count == 2, parts[0] == Substring(VaultFormat.aiDir) else { return false }
        return AIConversation.noteID(fromFileName: String(parts[1])) != nil
    }

    private func isHandledBySpecialResolver(_ path: String) -> Bool {
        if path == VaultFormat.manifestName || path == ".gitignore" { return true }
        if VaultFormat.isNotePath(path) || VaultFormat.isTemplatePath(path) { return true }
        if isConversationPath(path) { return true }
        if ClipSnapshotStore.noteID(fromRelativePath: path) != nil { return true }
        return false
    }

    private func isSafeVaultRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count < 4096, !path.hasPrefix("/"), !path.contains("\\") else {
            return false
        }
        guard !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return false
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 }) else {
            return false
        }
        let foldLocale = Locale(identifier: "en_US_POSIX")
        let privateNames: Set<String> = [".base", ".trash", ".conflicts", ".agent-history", ".git", ".ds_store"]
        for part in parts {
            let folded = part.folding(options: [.caseInsensitive, .widthInsensitive], locale: foldLocale)
            if privateNames.contains(folded) || part.hasPrefix(".tmp-") { return false }
        }
        let knownRoots = VaultFormat.noteDirs
            + [VaultFormat.aiDir, VaultFormat.templatesDir, VaultFormat.agentDir, ClipAttachments.dirName]
        let root = parts[0]
        let rootFolded = root.folding(options: [.caseInsensitive, .widthInsensitive], locale: foldLocale)
        if let expected = knownRoots.first(where: { $0.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: foldLocale) == rootFolded }) {
            if expected != root || parts.count == 1 { return false }
        }
        return true
    }

    private func safeVaultURL(for path: String) throws -> URL {
        guard isSafeVaultRelativePath(path) else { throw SyncError.unsafePath(path) }
        let root = vaultURL.standardizedFileURL
        let target = root.appendingPathComponent(path).standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard target.path.hasPrefix(rootPath) else { throw SyncError.unsafePath(path) }
        var current = root
        let parts = path.split(separator: "/").map(String.init)
        for (index, part) in parts.enumerated() {
            current = current.appendingPathComponent(part)
            if let values = try? current.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]) {
                if values.isSymbolicLink == true { throw SyncError.unsafePath(path) }
                if index < parts.count - 1, values.isDirectory != true { throw SyncError.unsafePath(path) }
            }
        }
        return target
    }

    private func remoteIndexUpdates(
        git: GitClient,
        branch: String,
        baseRev: String,
        paths: [String]
    ) throws -> [(path: String, mode: String?, sha: String?)] {
        var updates: [(path: String, mode: String?, sha: String?)] = []
        for path in paths {
            let remote = try git.fileEntry(path: path, ref: "origin/\(branch)")
            let base = try git.fileEntry(path: path, ref: baseRev)
            if let remote {
                guard base?.sha != remote.sha else { continue }
                updates.append((path, remote.mode, remote.sha))
            } else if base != nil {
                updates.append((path, nil, nil))
            }
        }
        return updates
    }

    private func archiveBytesIfNeeded(prefix: String, suffix: String, data: Data) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: conflictsURL.path)) ?? []
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(suffix) {
            if let existing = try? Data(contentsOf: conflictsURL.appendingPathComponent(name)), existing == data {
                return true
            }
        }
        return false
    }

    private func archiveFileConflict(path: String, local: Data?, remote: Data?) throws {
        let token = String(VaultFormat.hash(path).prefix(16))
        let prefix = "file-\(token)."
        let stamp = "\(deviceShortId()).\(timestamp())"
        if let remote, !archiveBytesIfNeeded(prefix: prefix, suffix: ".remote", data: remote) {
            try VaultFormat.writeAtomic(remote, to: conflictsURL.appendingPathComponent("\(prefix)\(stamp).remote"))
        }
        if let local, !archiveBytesIfNeeded(prefix: prefix, suffix: ".local", data: local) {
            try VaultFormat.writeAtomic(local, to: conflictsURL.appendingPathComponent("\(prefix)\(stamp).local"))
        }
    }

    private func recordNoteConflict(
        id: String,
        key: String,
        kind: SyncBlocker.Kind,
        local: VaultFormat.Note?,
        remote: VaultFormat.Note?,
        remoteBytes: Data?,
        messages: [String],
        last: VaultConflict? = nil,
        tracker: inout SyncConflictTracker,
        plan: inout SyncRemotePlan
    ) -> Bool {
        let localBytes = local.map { Data(VaultFormat.encode($0).utf8) }
        if tracker.resolved(key: key, local: localBytes, remote: remoteBytes) { return false }
        tracker.record(key: key, local: localBytes, remote: remoteBytes)
        plan.conflicts.append(contentsOf: messages)
        for message in messages {
            plan.blockers.append(SyncBlocker(key: key, kind: kind, reason: message, conflict: last))
        }
        if let last { lastConflicts.append(last) }
        if local != nil || remote != nil {
            archiveConflict(local, remote: remote, id: id)
        }
        return true
    }

    private func applyRemotePlan(_ plan: SyncRemotePlan, git: GitClient) throws {
        let store = AIConversationStore(vaultURL: vaultURL)
        for item in plan.conversationWrites {
            _ = try store.save(item.messages, noteID: item.noteID)
        }
        for action in plan.templateWrites {
            _ = try VaultFormat.writeAtomic(action.data, to: action.url)
        }
        for url in plan.templateDeletions where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        for action in plan.snapshotWrites {
            _ = try VaultFormat.writeAtomic(action.data, to: action.url)
        }
        for url in plan.snapshotDeletions where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        for action in plan.fileWrites {
            let url = try safeVaultURL(for: action.path)
            _ = try VaultFormat.writeAtomic(action.data, to: url)
        }
        for path in plan.fileDeletions {
            let url = try safeVaultURL(for: path)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
        for update in plan.indexUpdates {
            if let mode = update.mode, let sha = update.sha {
                try git.updateIndex(mode: mode, sha: sha, path: update.path)
            } else {
                try git.removeFromIndex([update.path])
            }
        }
        if !plan.staged.isEmpty {
            try git.stage(plan.staged.sorted())
        }
        for note in plan.noteTrash {
            archiveToTrash(note, reason: "remote-deleted")
        }
        if !plan.imports.isEmpty {
            let report = try repo.importVaultNotes(plan.imports)
            if !report.titleConflicts.isEmpty { throw SyncError.titleConflict(report.titleConflicts) }
        }
        for id in plan.noteDeletions {
            try? repo.delete(id: id)
            try? removeFromVault(id: id)
        }
    }

    private func planConversationMerges(
        git: GitClient,
        baseRev: String,
        branch: String,
        changed: [String],
        plan: inout SyncRemotePlan
    ) {
        let store = AIConversationStore(vaultURL: vaultURL)
        for path in changed where isConversationPath(path) {
            guard let name = path.split(separator: "/").last.map(String.init),
                  let noteID = AIConversation.noteID(fromFileName: name)
            else { continue }
            let remoteText = git.fileContent(path: path, ref: "origin/\(branch)") ?? ""
            let baseText = git.fileContent(path: path, ref: baseRev) ?? ""
            let local = store.load(noteID: noteID).messages
            let remote = AIConversation.decode(remoteText).messages
            let base = AIConversation.decode(baseText).messages
            let merged = AIConversation.merge(base: base, local: local, remote: remote)
            guard !merged.isEmpty, merged != local else { continue }
            plan.conversationWrites.append((noteID, merged))
        }
    }

    private func planNotes(
        git: GitClient,
        branch: String,
        baseRev: String,
        changed: [String],
        disabled: Set<String>,
        tracker: inout SyncConflictTracker,
        plan: inout SyncRemotePlan
    ) throws {
        let clipsDir = VaultFormat.noteDir(for: NoteTypes.clipID)
        var localById: [String: VaultFormat.Note] = [:]
        for note in try repo.vaultNotes() { localById[note.id] = note }

        for path in changed {
            guard VaultFormat.isNotePath(path), !disabled.contains(path) else { continue }
            if !settings.syncClips, path.hasPrefix(clipsDir + "/") { continue }
            guard let id = VaultFormat.noteID(fromFileName: (path as NSString).lastPathComponent) else { continue }

            let remoteText = git.fileContent(path: path, ref: "origin/\(branch)")
            let remote = remoteText.flatMap { try? VaultFormat.decode($0) }
            let base = readBase(id).flatMap { try? VaultFormat.decode($0) }
            let local = localById[id]
            let key = "note:\(id)"
            let remoteBytes = remoteText.map { Data($0.utf8) }

            if remoteText != nil, remote == nil {
                let resolved = recordNoteConflict(
                    id: id, key: key, kind: .note, local: local, remote: nil, remoteBytes: remoteBytes,
                    messages: ["《\(local?.title ?? id)》远端笔记无法解析，已保留本机并阻断推送"],
                    tracker: &tracker, plan: &plan
                )
                if !resolved { plan.notes.append("已保留本机冲突解决《\(local?.title ?? id)》") }
                continue
            }

            switch (remote, local) {
            case (nil, nil):
                continue

            case (nil, let local?):
                let localData = Data(VaultFormat.encode(local).utf8)
                if tracker.resolved(key: key, local: localData, remote: nil) {
                    plan.notes.append("保留已解决冲突《\(local.title)》")
                    continue
                }
                if let base, base == local {
                    plan.noteTrash.append(local)
                    plan.noteDeletions.append(id)
                    plan.removed += 1
                } else {
                    _ = recordNoteConflict(
                        id: id, key: key, kind: .deletion, local: local, remote: nil, remoteBytes: nil,
                        messages: ["《\(local.title)》远端已删除，本地有改动，已保留"],
                        tracker: &tracker, plan: &plan
                    )
                }

            case (let remote?, nil):
                let remoteData = remoteBytes
                if tracker.resolved(key: key, local: nil, remote: remoteData) {
                    plan.notes.append("尊重已解决冲突的本地删除《\(remote.title)》")
                    continue
                }
                if base == nil || base! != remote {
                    plan.imports.append(remote)
                    plan.imported += 1
                    plan.notes.append("拉入《\(remote.title)》")
                }

            case (let remote?, let local?):
                if remote.body == local.body {
                    let merge = mergeMetadata(base: base, local: local, remote: remote)
                    if !merge.conflicts.isEmpty {
                        let resolved = recordNoteConflict(
                            id: id, key: key, kind: .metadata, local: local, remote: remote,
                            remoteBytes: remoteBytes,
                            messages: merge.conflicts, tracker: &tracker, plan: &plan
                        )
                        if !resolved { plan.notes.append("保留已解决冲突《\(local.title)》") }
                    } else if merge.note != local {
                        plan.imports.append(merge.note)
                        plan.imported += 1
                    }
                    continue
                }
                if base?.body == local.body {
                    let merge = mergeMetadata(base: base, local: local, remote: remote)
                    if !merge.conflicts.isEmpty {
                        let resolved = recordNoteConflict(
                            id: id, key: key, kind: .metadata, local: local, remote: remote,
                            remoteBytes: remoteBytes,
                            messages: merge.conflicts, tracker: &tracker, plan: &plan
                        )
                        if !resolved { plan.notes.append("保留已解决冲突《\(local.title)》") }
                        continue
                    }
                    var pulled = merge.note
                    pulled.body = remote.body
                    plan.imports.append(pulled)
                    plan.imported += 1
                    plan.notes.append("拉入《\(pulled.title)》")
                    continue
                }
                if base?.body == remote.body {
                    let merge = mergeMetadata(base: base, local: local, remote: remote)
                    if !merge.conflicts.isEmpty {
                        let resolved = recordNoteConflict(
                            id: id, key: key, kind: .metadata, local: local, remote: remote,
                            remoteBytes: remoteBytes,
                            messages: merge.conflicts, tracker: &tracker, plan: &plan
                        )
                        if !resolved { plan.notes.append("保留已解决冲突《\(local.title)》") }
                        continue
                    }
                    if merge.note != local {
                        var kept = merge.note
                        kept.body = local.body
                        plan.imports.append(kept)
                        plan.imported += 1
                        plan.notes.append("合并《\(kept.title)》")
                    }
                    continue
                }
                if local.title != remote.title {
                    let conflict = VaultConflict(
                        noteId: id, title: local.title, base: base?.body ?? "",
                        ours: local.body, theirs: remote.body
                    )
                    let resolved = recordNoteConflict(
                        id: id, key: key, kind: .title, local: local, remote: remote, remoteBytes: remoteBytes,
                        messages: ["《\(local.title)》两边都改了标题，未合并"],
                        last: conflict, tracker: &tracker, plan: &plan
                    )
                    if !resolved { plan.notes.append("保留已解决冲突《\(local.title)》") }
                    continue
                }
                guard let base, let outcome = LineMerge.merge(
                    base: base.body, ours: local.body, theirs: remote.body
                ), outcome.isClean else {
                    let conflict = VaultConflict(
                        noteId: id, title: local.title, base: base?.body ?? "",
                        ours: local.body, theirs: remote.body
                    )
                    let resolved = recordNoteConflict(
                        id: id, key: key, kind: .note, local: local, remote: remote, remoteBytes: remoteBytes,
                        messages: ["《\(local.title)》正文两边都改了，未合并，已留档"],
                        last: conflict, tracker: &tracker, plan: &plan
                    )
                    if !resolved { plan.notes.append("保留已解决冲突《\(local.title)》") }
                    continue
                }
                let merge = mergeMetadata(base: base, local: local, remote: remote)
                if !merge.conflicts.isEmpty {
                    let resolved = recordNoteConflict(
                        id: id, key: key, kind: .metadata, local: local, remote: remote, remoteBytes: remoteBytes,
                        messages: merge.conflicts, tracker: &tracker, plan: &plan
                    )
                    if !resolved { plan.notes.append("保留已解决冲突《\(local.title)》") }
                    continue
                }
                var merged = merge.note
                merged.body = outcome.text
                merged.updatedAt = max(local.updatedAt, remote.updatedAt)
                plan.imports.append(merged)
                plan.imported += 1
                plan.notes.append("合并《\(merged.title)》")
            }
        }

        // 标题被别的 id 占住时不能覆盖。提前按导入顺序检查，冲突时不应用导入、不推送。
        let titleConflicts = try previewImportTitleConflicts(plan.imports)
        if !titleConflicts.isEmpty {
            plan.conflicts.append(contentsOf: titleConflicts)
            plan.blockers += titleConflicts.map {
                SyncBlocker(key: "title", kind: .title, reason: $0, conflict: nil)
            }
        }
    }

    private func previewImportTitleConflicts(_ imports: [VaultFormat.Note]) throws -> [String] {
        var occupied: [String: String] = [:]
        var titleKeysById: [String: String] = [:]
        for note in try repo.vaultNotes() {
            let key = TextNormalizer.key(note.title)
            occupied[key] = note.id
            titleKeysById[note.id] = key
        }
        var conflicts: [String] = []
        for item in imports {
            let key = TextNormalizer.key(item.title)
            if let oldKey = titleKeysById[item.id], oldKey != key, occupied[oldKey] == item.id {
                occupied.removeValue(forKey: oldKey)
            }
            if let occupiedBy = occupied[key], occupiedBy != item.id {
                conflicts.append("《\(item.title)》在库里已属于 \(occupiedBy)，与 \(item.id) 冲突，已跳过")
                continue
            }
            occupied[key] = item.id
            titleKeysById[item.id] = key
        }
        return conflicts
    }

    // MARK: - 模板同步

    /// `templates/*.md` 的 base 快照目录。与笔记的 `.base/<id>.md` 平行，一个文件一份。
    private var baseTemplatesURL: URL {
        baseURL.appendingPathComponent(VaultFormat.templatesDir, isDirectory: true)
    }

    private func baseTemplateURL(_ fileName: String) -> URL {
        baseTemplatesURL.appendingPathComponent(fileName)
    }

    private func readBaseTemplate(_ fileName: String) -> String? {
        try? String(contentsOf: baseTemplateURL(fileName), encoding: .utf8)
    }

    /// 远端改动过的模板做三方合并，结果记入计划；冲突时不写回。
    ///
    /// 规则与笔记一致：
    /// - 一边改（另一边等于 base）：取改的那边。
    /// - 两边改不同段：`LineMerge` 按行合。合不干净就保留本地、留档、报冲突。
    /// - 远端删、本地没改：跟着删；本地改过：保留并报冲突。
    /// - 本地删了、远端没改：尊重本机的删除。
    ///
    /// 不能交给 git：`beginMergeKeepingOurs` 的合并提交树取我方，
    /// 只在远端存在的模板会被下一次推送删掉，两台机器就会来回推翻。
    private func planTemplates(
        git: GitClient,
        branch: String,
        changed: [String],
        tracker: inout SyncConflictTracker,
        plan: inout SyncRemotePlan
    ) {
        for path in changed where VaultFormat.isTemplatePath(path) {
            guard let fileName = path.split(separator: "/").last.map(String.init) else { continue }
            let name = fileName.hasSuffix(".md") ? String(fileName.dropLast(3)) : fileName
            let localURL = templatesURL.appendingPathComponent(fileName)
            let remote = git.fileContent(path: path, ref: "origin/\(branch)")
            let base = readBaseTemplate(fileName)
            let local = try? String(contentsOf: localURL, encoding: .utf8)
            let key = "template:\(fileName)"
            let remoteData = remote.map { Data($0.utf8) }
            let localData = local.map { Data($0.utf8) }

            switch (remote, local) {
            case (nil, nil):
                continue

            case (nil, let local?):
                if base == nil || base == local {
                    plan.templateDeletions.append(localURL)
                    plan.templateCount += 1
                } else {
                    if tracker.resolved(key: key, local: localData, remote: nil) { continue }
                    tracker.record(key: key, local: localData, remote: nil)
                    plan.conflicts.append("模板《\(name)》远端已删除，本地有改动，已保留")
                    plan.blockers.append(SyncBlocker(
                        key: key, kind: .template, reason: "模板《\(name)》远端已删除，本地有改动，已保留", conflict: nil
                    ))
                    archiveTemplateToTrash(fileName, text: local)
                }

            case (let remote?, nil):
                // 没有 base 是远端新建；有 base 且远端没变，说明本机删了它，尊重删除。
                if tracker.resolved(key: key, local: nil, remote: remoteData) { continue }
                if base == nil || base != remote {
                    plan.templateWrites.append((localURL, Data(remote.utf8)))
                    plan.templateCount += 1
                    plan.notes.append("拉入模板《\(name)》")
                }

            case (let remote?, let local?):
                if remote == local || base == remote { continue }
                if base == local {
                    plan.templateWrites.append((localURL, Data(remote.utf8)))
                    plan.templateCount += 1
                    continue
                }
                guard let merged = LineMerge.merge(base: base ?? "", ours: local, theirs: remote),
                      merged.isClean
                else {
                    if tracker.resolved(key: key, local: localData, remote: remoteData) { continue }
                    tracker.record(key: key, local: localData, remote: remoteData)
                    plan.conflicts.append("模板《\(name)》两边都改了，未合并，已留档")
                    plan.blockers.append(SyncBlocker(
                        key: key, kind: .template, reason: "模板《\(name)》两边都改了，未合并，已留档", conflict: nil
                    ))
                    archiveTemplateConflict(fileName, local: local, remote: remote)
                    continue
                }
                plan.templateWrites.append((localURL, Data(merged.text.utf8)))
                plan.templateCount += 1
            }
        }
    }

    // MARK: - 原页快照合并

    /// 原页快照是否跟着本机一起同步：两个开关都要开。
    ///
    /// 关掉任一开关时，本机的快照文件一个字节都不碰（不写、不删、不暂存），
    /// 只在 git 索引里保住远端那一份，免得 `merge -s ours` 把远端最新树上的快照冲掉。
    private var snapshotsSynced: Bool { settings.syncClips && settings.syncClipSnapshots }

    /// 把远端改过的原页快照（`attachments/<id>/original.html`）逐个文件处理。
    ///
    /// 为什么不能不管：合并提交走 `merge -s ours`（树取我方），远端新增/改过的快照如果不在索引里，
    /// 推送的树里就没有它，会把远端最新树上的那份删掉；开着快照同步的设备也永远读不到另一台的快照。
    ///
    /// **开着快照同步**时按字节三方合并（base 取 `merge-base` 那一版，与笔记的 `.base/` 同口径）：
    /// - 本机与远端相同：不动。
    /// - 远端改/新增，本机没改（等于 base、或本机没有且无 base）：把远端字节写回本机并暂存。
    /// - 两边都改（含两边各自新建不同的一份）：保留本机，远端那份写进 `.conflicts/` 并报冲突。
    /// - 远端删、本机没改：跟着删；本机改过：保留本机并报冲突。
    /// - 远端没改：不动本机（本机的改/删由同步开头那次提交带上去）。
    ///
    /// **关掉任一开关**时只在索引里保留远端条目，本机工作区一个字节都不碰。
    ///
    /// 任何一步读/写/留档失败都抛错中止同步（不合并、不推送）；**git 读失败绝不当成「远端删了」**。
    private func planSnapshots(
        git: GitClient,
        branch: String,
        baseRev: String,
        changed: [String],
        disabled: Set<String>,
        tracker: inout SyncConflictTracker,
        plan: inout SyncRemotePlan
    ) throws {
        let snapshotPaths = changed.filter {
            ClipSnapshotStore.noteID(fromRelativePath: $0) != nil && !disabled.contains($0)
        }
        guard !snapshotPaths.isEmpty else { return }
        guard snapshotsSynced else {
            plan.indexUpdates += try remoteIndexUpdates(git: git, branch: branch, baseRev: baseRev, paths: snapshotPaths)
            return
        }

        for path in snapshotPaths {
            guard let noteID = ClipSnapshotStore.noteID(fromRelativePath: path) else { continue }
            let localURL = try safeVaultURL(for: path)
            let local = try readWorkingFile(localURL)
            // `fileData` 只在「该版本里真没有这个文件」时返回 nil，读失败抛错。
            let remote = try git.fileData(path: path, ref: "origin/\(branch)")
            let base = try git.fileData(path: path, ref: baseRev)
            let key = "file:\(path)"
            let localData = local
            let remoteData = remote

            switch (remote, local) {
            case (nil, nil):
                continue

            case (nil, let local?):
                // 远端删了。没有 base 无从判本机改没改：保留本机。
                guard let base else { continue }
                if local == base {
                    // 本机没改：跟着删，删除也要进暂存（合并树里才真的没有它）。
                    plan.snapshotDeletions.append(localURL)
                    plan.staged.insert(path)
                    plan.snapshotCount += 1
                    plan.notes.append("删除原页快照")
                } else {
                    if tracker.resolved(key: key, local: localData, remote: nil) { continue }
                    tracker.record(key: key, local: localData, remote: nil)
                    plan.conflicts.append("《\(noteID)》原页快照远端已删除、本机有改动，已保留本机")
                    plan.blockers.append(SyncBlocker(
                        key: key, kind: .snapshot,
                        reason: "《\(noteID)》原页快照远端已删除、本机有改动，已保留本机", conflict: nil
                    ))
                    try archiveSnapshotConflict(noteID: noteID, remote: nil, local: local)
                }

            case (let remote?, let local?):
                if local == remote { continue }
                if let base, remote == base { continue } // 远端没改：保留本机
                guard let base, local == base else {
                    // 两边都改（含各自新建不同的一份）：保留本机，远端那份留档。
                    if tracker.resolved(key: key, local: localData, remote: remoteData) { continue }
                    tracker.record(key: key, local: localData, remote: remoteData)
                    plan.conflicts.append("《\(noteID)》原页快照两边都改了，保留本机，远端版本已留档")
                    plan.blockers.append(SyncBlocker(
                        key: key, kind: .snapshot,
                        reason: "《\(noteID)》原页快照两边都改了，保留本机，远端版本已留档", conflict: nil
                    ))
                    try archiveSnapshotConflict(noteID: noteID, remote: remote, local: local)
                    continue
                }
                // 本机没改，取远端：写失败会在 apply 阶段抛出并中止同步。
                plan.snapshotWrites.append((localURL, remote))
                plan.staged.insert(path)
                plan.snapshotCount += 1
                plan.notes.append("拉入原页快照")

            case (let remote?, nil):
                // 本机没有：远端新增（无 base），或本机删了而远端改了。
                if let base {
                    if remote != base {
                        // 本机删了、远端改了：尊重本机删除，远端新版本留档并报冲突。
                        if tracker.resolved(key: key, local: nil, remote: remoteData) { continue }
                        tracker.record(key: key, local: nil, remote: remoteData)
                        plan.conflicts.append("《\(noteID)》原页快照远端有改动、本机已删除，已保留本机的删除，远端版本已留档")
                        plan.blockers.append(SyncBlocker(
                            key: key, kind: .snapshot,
                            reason: "《\(noteID)》原页快照远端有改动、本机已删除，已保留本机的删除，远端版本已留档", conflict: nil
                        ))
                        try archiveSnapshotConflict(noteID: noteID, remote: remote, local: nil)
                    }
                    continue
                }
                plan.snapshotWrites.append((localURL, remote))
                plan.staged.insert(path)
                plan.snapshotCount += 1
                plan.notes.append("拉入原页快照")
            }
        }
    }

    /// 处理附件、agent 文件和其他未识别文件：按原始字节和三方 base 保留，绝不交给 git 自动合并。
    private func planGenericFiles(
        git: GitClient,
        branch: String,
        baseRev: String,
        changed: [String],
        disabled: Set<String>,
        tracker: inout SyncConflictTracker,
        plan: inout SyncRemotePlan
    ) throws {
        for path in changed where !disabled.contains(path) && !isHandledBySpecialResolver(path) {
            let localURL = try safeVaultURL(for: path)
            let local = try readWorkingFile(localURL)
            let remote = try git.fileData(path: path, ref: "origin/\(branch)")
            let base = try git.fileData(path: path, ref: baseRev)
            let key = "file:\(path)"
            let localData = local
            let remoteData = remote

            switch (remote, local) {
            case (nil, nil):
                continue

            case (nil, let local?):
                if base == nil { continue }
                if local == base {
                    plan.fileDeletions.append(path)
                } else {
                    if tracker.resolved(key: key, local: localData, remote: nil) { continue }
                    tracker.record(key: key, local: localData, remote: nil)
                    plan.conflicts.append("《\(path)》远端已删除、本机有改动，已保留本机")
                    plan.blockers.append(SyncBlocker(
                        key: key, kind: .attachment, reason: "《\(path)》远端已删除、本机有改动，已保留本机", conflict: nil
                    ))
                    try archiveFileConflict(path: path, local: local, remote: nil)
                }

            case (let remote?, let local?):
                if local == remote { continue }
                if let base, remote == base { continue }
                if let base, local == base {
                    plan.fileWrites.append((path, remote))
                    plan.staged.insert(path)
                    continue
                }
                if tracker.resolved(key: key, local: localData, remote: remoteData) { continue }
                tracker.record(key: key, local: localData, remote: remoteData)
                plan.conflicts.append("《\(path)》两边有不同改动，已保留本机，远端版本已留档")
                plan.blockers.append(SyncBlocker(
                    key: key, kind: .attachment, reason: "《\(path)》两边有不同改动，已保留本机，远端版本已留档", conflict: nil
                ))
                try archiveFileConflict(path: path, local: local, remote: remote)

            case (let remote?, nil):
                if let base {
                    if remote == base { continue }
                    if tracker.resolved(key: key, local: nil, remote: remoteData) { continue }
                    tracker.record(key: key, local: nil, remote: remoteData)
                    plan.conflicts.append("《\(path)》远端有改动、本机已删除，已保留本机的删除")
                    plan.blockers.append(SyncBlocker(
                        key: key, kind: .attachment, reason: "《\(path)》远端有改动、本机已删除，已保留本机的删除", conflict: nil
                    ))
                    try archiveFileConflict(path: path, local: nil, remote: remote)
                    continue
                }
                plan.fileWrites.append((path, remote))
                plan.staged.insert(path)
            }
        }
    }

    /// 读工作区文件的原始字节。不存在返回 nil；存在但读失败抛错（不能当删除）。
    private func readWorkingFile(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    /// 原页快照冲突留档：远端与本机各一份（有的才写），放 `.conflicts/`，不进 git。
    /// 写失败抛错：不能把留档失败吞掉后继续推送，那等于把对面那份丢了。
    private func archiveSnapshotConflict(noteID: String, remote: Data?, local: Data?) throws {
        let prefix = "snapshot-\(noteID)."
        let stem = "\(prefix)\(deviceShortId()).\(timestamp())"
        if let remote, !archiveBytesIfNeeded(prefix: prefix, suffix: ".remote.html", data: remote) {
            try VaultFormat.writeAtomic(
                remote, to: conflictsURL.appendingPathComponent("\(stem).remote.html")
            )
        }
        if let local, !archiveBytesIfNeeded(prefix: prefix, suffix: ".local.html", data: local) {
            try VaultFormat.writeAtomic(
                local, to: conflictsURL.appendingPathComponent("\(stem).local.html")
            )
        }
    }

    /// 模板冲突留档：两边原文各一份，路径能看出是哪一份模板。
    private func archiveTemplateConflict(_ fileName: String, local: String, remote: String) {
        let prefix = "template-\(templateStem(fileName))."
        let stem = "\(prefix)\(deviceShortId()).\(timestamp())"
        let remoteData = Data(remote.utf8)
        let localData = Data(local.utf8)
        if !archiveBytesIfNeeded(prefix: prefix, suffix: ".remote.md", data: remoteData) {
            try? VaultFormat.writeAtomic(
                remoteData, to: conflictsURL.appendingPathComponent("\(stem).remote.md")
            )
        }
        if !archiveBytesIfNeeded(prefix: prefix, suffix: ".local.md", data: localData) {
            try? VaultFormat.writeAtomic(
                localData, to: conflictsURL.appendingPathComponent("\(stem).local.md")
            )
        }
    }

    /// 远端删、本地改过时留下的副本。删错了能从 `.trash/` 找回来。
    private func archiveTemplateToTrash(_ fileName: String, text: String) {
        let url = trashURL.appendingPathComponent("template-\(templateStem(fileName)).remote-deleted.md")
        try? VaultFormat.writeAtomic(Data(text.utf8), to: url)
    }

    private func templateStem(_ fileName: String) -> String {
        fileName.hasSuffix(".md") ? String(fileName.dropLast(3)) : fileName
    }

    /// 元数据三方合并的结果。`conflicts` 非空时调用方要留档（`.conflicts/`）。
    private struct MetadataMerge {
        var note: VaultFormat.Note
        var conflicts: [String]
    }

    /// 元数据合并。规则：
    ///
    /// - `type`：两边不同 → 记冲突、留档，不自动选，保留本机
    /// - `title`：本地没改（== base）而远端改了 → 取远端；两边都改 → 记冲突、留档、保留本机
    /// - `status`：同 title 的三方判定
    /// - `meta`：按键并集；同键值不同时未改的一侧让位，两边都改 → 记冲突、留档、保留本机
    /// - `extra`：scalars / lists / sections / rawSections 全取并集（同键冲突保留本机，标量冲突记档）
    /// - 时间取极值，别名与已忽略提及取并集
    private func mergeMetadata(
        base: VaultFormat.Note?,
        local: VaultFormat.Note,
        remote: VaultFormat.Note
    ) -> MetadataMerge {
        var merged = local
        var conflicts: [String] = []

        merged.createdAt = min(local.createdAt, remote.createdAt)
        merged.updatedAt = max(local.updatedAt, remote.updatedAt)
        // 集合字段用三方合并：本地删掉的别名、标签、忽略项不会被远端复活。
        merged.aliases = Self.mergeSet(base: base?.aliases ?? [], local: local.aliases, remote: remote.aliases)
        merged.dismissed = Self.mergeSet(
            base: base?.dismissed ?? [], local: local.dismissed, remote: remote.dismissed
        )
        merged.tags = Self.mergeSet(base: base?.tags ?? [], local: local.tags, remote: remote.tags)

        if local.type != remote.type {
            conflicts.append(
                "《\(local.title)》type 两边不同（本机 \(local.type) / 远端 \(remote.type)），未自动选择，已留档"
            )
        }

        if local.title != remote.title {
            if base?.title == local.title {
                merged.title = remote.title          // 只有远端改了标题
            } else if base?.title != remote.title {
                conflicts.append(
                    "《\(local.title)》标题两边都改了（本机 \(local.title) / 远端 \(remote.title)），已留档"
                )
            }
        }

        if local.status != remote.status {
            if base?.status == local.status {
                merged.status = remote.status
            } else if base?.status != remote.status {
                conflicts.append(
                    "《\(local.title)》状态两边都改了（本机 \(local.status.rawValue) / 远端 \(remote.status.rawValue)），已留档"
                )
            }
        }

        let meta = mergeStringMap(base: base?.meta ?? [:], local: local.meta, remote: remote.meta)
        merged.meta = meta.map
        if !meta.conflicting.isEmpty {
            conflicts.append(
                "《\(local.title)》类型段 \(meta.conflicting.sorted().joined(separator: "、")) 两边值不同，保留本机值，已留档"
            )
        }

        let baseExtra = base?.extra ?? VaultFormat.FrontmatterExtra()
        var extra = local.extra

        let scalars = mergeStringMap(
            base: baseExtra.scalars, local: local.extra.scalars, remote: remote.extra.scalars
        )
        extra.scalars = scalars.map
        if !scalars.conflicting.isEmpty {
            conflicts.append(
                "《\(local.title)》未知键 \(scalars.conflicting.sorted().joined(separator: "、")) 两边值不同，保留本机值，已留档"
            )
        }

        for (key, values) in remote.extra.lists {
            guard var existing = extra.lists[key] else {
                extra.lists[key] = values
                continue
            }
            var seen = Set(existing)
            for value in values where seen.insert(value).inserted { existing.append(value) }
            extra.lists[key] = existing
        }

        for (key, remotePairs) in remote.extra.sections {
            let section = mergeStringMap(
                base: baseExtra.sections[key] ?? [:],
                local: local.extra.sections[key] ?? [:],
                remote: remotePairs
            )
            extra.sections[key] = section.map
            if !section.conflicting.isEmpty {
                conflicts.append(
                    "《\(local.title)》未知段 \(key) 的 \(section.conflicting.sorted().joined(separator: "、")) 两边值不同，保留本机值，已留档"
                )
            }
        }

        for (key, lines) in remote.extra.rawSections where extra.rawSections[key] == nil {
            extra.rawSections[key] = lines
        }
        merged.extra = extra

        return MetadataMerge(note: merged, conflicts: conflicts)
    }

    /// 集合字段的三方合并：`base + (local − base) + (remote − base)`。
    ///
    /// 本地删掉的项不会被远端复活；一边删一边加时保留新增。输出排序，保证字节稳定。
    static func mergeSet(base: [String], local: [String], remote: [String]) -> [String] {
        let baseSet = Set(base)
        var out = Set(local)
        for item in remote where !out.contains(item) {
            // 只有远端新增（base 里没有）才补回来。远端没改的项不复活本地的删除。
            if !baseSet.contains(item) { out.insert(item) }
        }
        return out.sorted()
    }

    /// 键并集 + 同键值不同的三方判定。未改的一侧让位，两边都改就记下来交给人。
    private func mergeStringMap(
        base: [String: String],
        local: [String: String],
        remote: [String: String]
    ) -> (map: [String: String], conflicting: [String]) {
        var out = local
        var conflicting: [String] = []
        for (key, remoteValue) in remote {
            guard let localValue = out[key] else {
                out[key] = remoteValue
                continue
            }
            if localValue == remoteValue { continue }
            if base[key] == localValue {
                out[key] = remoteValue              // 本地没改过这个键 → 取远端
            } else if base[key] != remoteValue {
                conflicting.append(key)             // 两边都改了 → 保留本机并留档
            }
        }
        return (out, conflicting)
    }

    // MARK: - base 与留档

    private func baseFileURL(_ id: String) -> URL {
        baseURL.appendingPathComponent(VaultFormat.fileName(for: id))
    }

    private func readBase(_ id: String) -> String? {
        try? String(contentsOf: baseFileURL(id), encoding: .utf8)
    }

    /// 同步成功后把当前文件全部记为 base。下次三方合并要用。
    private func writeBaseFiles() throws {
        try prepareDirectories()
        let clipsDir = VaultFormat.noteDir(for: NoteTypes.clipID)
        var live = Set<String>()
        for dir in noteDirURLs {
            // 关闭「同步剪藏」时，本机剪藏文件没参与同步，不能更新也不能删掉它的 base；
            // 否则重新打开后会被误判为「本机没改」而静默覆盖本地编辑。
            if !settings.syncClips, dir.lastPathComponent == clipsDir { continue }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names where name.hasSuffix(".md") {
                let url = dir.appendingPathComponent(name)
                guard let data = try? Data(contentsOf: url) else { continue }
                // 日记的文件名是日期，id 只能从内容里读。
                guard let note = try? VaultFormat.decode(String(decoding: data, as: UTF8.self)) else { continue }
                guard shouldSync(type: note.type) else { continue }
                live.insert(note.id)
                try VaultFormat.writeAtomic(data, to: baseFileURL(note.id))
            }
        }
        let bases = (try? FileManager.default.contentsOfDirectory(atPath: baseURL.path)) ?? []
        for name in bases where name.hasSuffix(".md") {
            guard let id = VaultFormat.id(fromFileName: name), !live.contains(id) else { continue }
            let url = baseFileURL(id)
            if let data = try? Data(contentsOf: url),
               let note = try? VaultFormat.decode(String(decoding: data, as: UTF8.self)),
               !shouldSync(type: note.type) {
                continue
            }
            try? FileManager.default.removeItem(at: url)
        }

        // 模板同样记 base：一份文件一份快照，删掉的把快照也删掉。
        let templates = readTemplateFiles()
        let liveTemplates = Set(templates.map(\.name))
        for entry in templates {
            try VaultFormat.writeAtomic(Data(entry.text.utf8), to: baseTemplateURL(entry.name))
        }
        let baseTemplates = (try? FileManager.default.contentsOfDirectory(atPath: baseTemplatesURL.path)) ?? []
        for name in baseTemplates where !liveTemplates.contains(name) {
            try? FileManager.default.removeItem(at: baseTemplateURL(name))
        }
    }

    private func archiveConflict(_ local: VaultFormat.Note?, remote: VaultFormat.Note?, id: String) {
        let prefix = "\(id)."
        let stamp = timestamp()
        if let remote {
            let data = Data(VaultFormat.encode(remote).utf8)
            if !archiveBytesIfNeeded(prefix: prefix, suffix: ".remote.md", data: data) {
                let remoteURL = conflictsURL.appendingPathComponent(
                    "\(prefix)\(deviceShortId()).\(stamp).remote.md"
                )
                try? VaultFormat.writeAtomic(data, to: remoteURL)
            }
        }
        if let local {
            let data = Data(VaultFormat.encode(local).utf8)
            if !archiveBytesIfNeeded(prefix: prefix, suffix: ".local.md", data: data) {
                let localURL = conflictsURL.appendingPathComponent(
                    "\(prefix)\(deviceShortId()).\(stamp).local.md"
                )
                try? VaultFormat.writeAtomic(data, to: localURL)
            }
        }
    }

    private func archiveToTrash(_ note: VaultFormat.Note, reason: String) {
        let url = trashURL.appendingPathComponent("\(note.id).\(reason).md")
        try? VaultFormat.writeAtomic(Data(VaultFormat.encode(note).utf8), to: url)
    }

    // MARK: - 文案

    private func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f.string(from: Date())
    }

    private func deviceShortId() -> String {
        (try? repo.deviceId()) ?? "unknown"
    }

    private func commitMessage() -> String {
        "sync: \(deviceShortId()) \(timestamp())"
    }
}

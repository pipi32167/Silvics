import Foundation

/// 一篇剪藏尚未确认落库的正文保存（在途或写盘失败待重试）。
///
/// `token` 每起一次新保存递增：旧代次迟到返回时整份作废，既不写库也不改草稿 / 当前笔记。
struct ClipBodySave {
    let token: Int
    /// 最近一次提交保存的正文（图片本地化前）。重开编辑继承它。
    let body: String
    /// true = 正在本地化 / 写盘；false = 写盘失败，保留可恢复草稿等重开或同文重试。
    let isInFlight: Bool
}

/// 剪藏相关的界面状态与动作。独立文件，避免与日记、概念笔记的改动互相踩。
extension AppState {

    // MARK: - 范围

    var isClipScope: Bool { nav.active == .clips }

    /// 当前范围下要显示的剪藏。搜索优先，其次范围。
    var visibleClips: [ClipSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            return (try? repo.clipSummaries(query: q)) ?? []
        }
        guard nav.active == .clips else { return [] }
        switch nav.clipScope {
        case .unread: return clipSummaries.filter { $0.status == .unread }
        case .archived: return clipSummaries.filter { $0.status == .archived }
        case .pending: return clipSummaries.filter { $0.aiState != .done }
        case .tag(let name): return clipSummaries.filter { $0.tags.contains(name) }
        case .all: return clipSummaries
        }
    }

    /// 重新载入剪藏列表、计数与标签。切范围、保存、改状态后调用。
    func refreshClips() {
        clipSummaries = (try? repo.clipSummaries()) ?? []
        clipTags = (try? repo.allTags(types: [NoteTypes.clipID])) ?? []
        let counts = (try? repo.clipCounts()) ?? (unread: 0, total: 0, archived: 0)
        clipUnreadCount = counts.unread
        clipTotalCount = counts.total
        clipArchivedCount = counts.archived

        // 标签被删掉后停在空范围会显示空白，退回「全部剪藏」。
        if case .tag(let name) = nav.clipScope, !clipTags.contains(where: { $0.name == name }) {
            setModuleScope(.clip(.all))
        }
    }

    // MARK: - 读

    /// 打开剪藏；按设置决定是否自动标已读。
    func openClip(id: String) {
        select(id)
    }

    func clipReferenceCount(id: String) -> Int {
        (try? repo.referenceCount(to: id)) ?? 0
    }

    // MARK: - 写

    func setClipStatus(id: String, status: ClipStatus) {
        do {
            let updated = try repo.updateClipStatus(id: id, status: status)
            if current?.id == updated.id { current = updated }
            refreshClips()
        } catch {
            notify("改剪藏状态失败：\(error.localizedDescription)", level: .error)
        }
    }

    func updateClipSummary(id: String, summary: String) {
        do {
            let updated = try repo.updateClipContent(id: id, summary: summary)
            if current?.id == updated.id { current = updated }
            refreshClips()
        } catch {
            notify("保存摘要失败：\(error.localizedDescription)", level: .error)
        }
    }

    func updateClipTags(id: String, tags: [String]) {
        do {
            let updated = try repo.updateClipContent(id: id, tags: tags)
            if current?.id == updated.id { current = updated }
            refreshClips()
        } catch {
            notify("保存标签失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - 正文编辑会话

    /// 开始编辑当前剪藏的正文。只对剪藏生效：普通笔记、日记直接忽略。
    func beginClipBodyEdit() {
        guard let note = current, note.type == NoteTypes.clipID else { return }
        // 已经在编辑这一篇：保留正在键入的草稿，不能拿库里的旧正文冲掉。
        if clipEditingNoteID == note.id { return }
        clipEditingNoteID = note.id
        // 同篇在「完成编辑」等待图片、或写盘失败后重开：继承最新待保存 / 可恢复的草稿，
        // 而不是停在打开那一刻的 `note.body`。
        clipDraftBody = clipBodySaves[note.id]?.body ?? note.body
    }

    /// 结束编辑并保存。没有会话时直接返回（幂等）。
    ///
    /// 保存按记下来的 id 走，不用 `current`：切笔记时 `current` 已经是新那一篇了。
    /// 落库是异步的（要先把正文里的远程图片落到本地），所以这里只起不守；在途状态按
    /// 代次记在 `clipBodySaves`，同一篇重开继承、乱序时只认最新意图。
    func endClipBodyEdit() {
        guard let id = clipEditingNoteID else { return }
        let draft = clipDraftBody
        clipEditingNoteID = nil
        let pending = clipBodySaves[id]
        // 只和库里比：视图快照可能停在打开那一刻，库里才是真相。
        guard let stored = (try? repo.clip(id: id))?.body else {
            // 剪藏已经不在了（删除等）：可恢复状态一并丢掉，不发起写。
            clipBodySaves[id] = nil
            return
        }
        let needsSave: Bool
        if let pending {
            if pending.isInFlight {
                // 在途保存还没回来：草稿与它一致就不重复写；变了（含改回原文、清空）
                // 就发新代次顶掉旧的，不能让旧保存回来盖掉新意图。
                needsSave = draft != pending.body
            } else if draft == pending.body {
                // 上次写盘失败、同文重试；库里若已经是这份正文（外部已写入）就不再写。
                needsSave = draft != stored
                if !needsSave { clipBodySaves[id] = nil }
            } else if draft == stored {
                // 改回库里正文等于放弃失败草稿，不用写。
                clipBodySaves[id] = nil
                needsSave = false
            } else {
                needsSave = true
            }
        } else {
            needsSave = draft != stored
        }
        guard needsSave else { return }
        clipBodySaveCounter += 1
        let token = clipBodySaveCounter
        clipBodySaves[id] = ClipBodySave(token: token, body: draft, isInFlight: true)
        Task { await updateClipBody(id: id, body: draft, token: token) }
    }

    func updateClipBody(id: String, body: String, token: Int) async {
        // 重新保存正文也可能带进来新的远程图片（编辑时粘贴、或旧剪藏）。
        let localized = await ClipAttachments.localize(
            body: body,
            noteID: id,
            vaultURL: repo.vaultURL,
            fetcher: clipImageFetcher
        )
        // 回来先对代次与库：被更新的一次保存顶替、被删掉或笔记已经不在了，结果整份作废。
        guard clipBodySaves[id]?.token == token else { return }
        guard (try? repo.clip(id: id)) != nil else {
            clipBodySaves[id] = nil
            return
        }
        do {
            let updated = try repo.updateClipBody(id: id, body: localized.body)
            // 写盘是同步的；仍复核一次代次。
            guard clipBodySaves[id]?.token == token else { return }
            clipBodySaves[id] = nil
            // 正在编辑同一篇时不改 `current`：`updatedAt` 变化会让编辑器按外部改写
            // 同步正文、清掉撤销栈；草稿也一个字不碰，等这次编辑结束再按新意图落库。
            if clipEditingNoteID != id, current?.id == updated.id {
                current = updated
                lastSavedBody = updated.body
            }
            refreshClips()
            // 本地化可能改写了图片路径长度，按落库后的正文刷新批注定位；
            // 只重算数据，不动当前笔记与别的剪藏编辑草稿（不跨笔记）。
            refreshAnnotationData()
        } catch {
            guard clipBodySaves[id]?.token == token else { return }
            guard (try? repo.clip(id: id)) != nil else {
                // 笔记已经不在了：不保留、不报过期的保存失败。
                clipBodySaves[id] = nil
                return
            }
            // 写盘失败：保留本次输入的原始草稿供重开恢复 / 同文重试；不覆盖正在编辑的新草稿。
            clipBodySaves[id] = ClipBodySave(token: token, body: body, isInFlight: false)
            notify(
                "保存正文失败：\(error.localizedDescription)。草稿已保留，重新进入编辑可以重试。",
                level: .error
            )
        }
    }

    /// 删除剪藏。被引用时返回提示文案，交给界面确认。
    func deleteClip(id: String) {
        // 正在补抓这一篇的任务作废：任务回来发现笔记没了，不许往 attachments/<id>/ 写孤儿快照。
        clipSnapshotRefreshTokens[id] = nil
        clipSnapshotRefreshes[id] = nil
        let refs = clipReferenceCount(id: id)
        do {
            try repo.delete(id: id)
            // 删掉后作废这一篇的在途保存：迟到回调发现代次没了，不再写库 / 报过期的失败。
            clipBodySaves[id] = nil
            // 删的是正在编辑的那一篇（含删掉最后一篇剪藏）：清掉会话与草稿，
            // 否则 `isEditingClipSource` 还会拿残留草稿把批注算成有原文。
            if clipEditingNoteID == id {
                clipEditingNoteID = nil
                clipDraftBody = ""
            }
            // vault 里也要删。导出只写不删，不显式删的话下次同步会把剪藏重新导回来。
            // 用仓库自己的 vault 路径，保证测试注入的临时目录也一致。
            var settings = syncSettings
            settings.vaultPath = repo.vaultURL.path
            try? VaultSync(repo: repo, settings: settings).removeFromVault(id: id)
            if current?.id == id { current = nil }
            if selection == id { selection = nil }
            refreshClips()
            loadAll()
            if let next = visibleClips.first {
                selection = next.id
                loadNote(id: next.id)
            }
            if refs > 0 {
                notify("已删除剪藏，\(refs) 篇笔记的引用变成悬空。", level: .success)
            } else {
                clearStatus()
            }
        } catch {
            notify("删除剪藏失败：\(error.localizedDescription)", level: .error)
        }
    }

    // MARK: - 阅读档位（issue #119）

    /// 阅读档位跟着当前这一篇走：换成另一篇剪藏（或换成没有剪藏）时按设置重新初始化，
    /// 不把上一篇的档位带过去；同一篇重新读库（外部替换）保持用户刚选的档位。
    /// 只由 `AppState.current` 的 didSet 调用。
    func syncClipReadingMode(for note: Note?) {
        let clipID = (note?.type == NoteTypes.clipID) ? note?.id : nil
        guard clipReadingModeNoteID != clipID else { return }
        clipReadingModeNoteID = clipID
        clipReadingMode = clipSettings.defaultReadingMode
    }

    /// 切换当前剪藏的阅读档位（阅读版 / 原版 / Markdown）。只影响这一篇，不改设置。
    func setClipReadingMode(_ mode: ClipReadingMode) {
        clipReadingMode = mode
    }

    /// 用户点三档控件：切档前先收尾。
    ///
    /// 切进原版之前先结束正在编辑的正文会话（`endClipBodyEdit` 会把草稿存下去）：
    /// 原版是只读快照，不是编辑器，留着会话只会让草稿和旧选区悬在那里。
    /// 阅读版 ↔ Markdown 之间保留编辑会话：改的是同一份草稿，不丢键入。
    func enterClipReadingMode(_ mode: ClipReadingMode) {
        guard mode != clipReadingMode else { return }
        if mode == .original, isEditingClipBody { endClipBodyEdit() }
        setClipReadingMode(mode)
    }

    // MARK: - 补抓原版与正文图片（issue #119 / #115）

    /// 某篇剪藏补抓的状态。没有记录时返回空闲。
    func clipSnapshotRefresh(for id: String) -> ClipSnapshotRefresh {
        clipSnapshotRefreshes[id] ?? ClipSnapshotRefresh()
    }

    /// 这篇剪藏磁盘上有没有原页快照。
    func clipHasSnapshot(id: String) -> Bool {
        ClipSnapshotStore.exists(noteID: id, vaultURL: repo.vaultURL)
    }

    /// 补抓原版与正文图片：用剪藏里记的网址重新渲染一次，替换原版快照，并把正文里仍是远程地址的
    /// 图片存到本地（`attachments/<id>/`）后改成本地路径。
    ///
    /// - 正文文字、标题、摘要、阅读状态与批注都不丢：只把远程图片地址换成本地路径，
    ///   写完刷新批注定位；正文没变时不写库、不改 `updatedAt`。
    /// - 正在编辑正文或有未保存的正文保存时不写正文（只更新快照），给出提示供稍后再补抓一次。
    /// - 同一篇进行中重复调用不启动第二次（返回 `false`，状态不变）。
    /// - 失败保留旧快照与旧正文，`clipSnapshotRefreshes[id].failure` 给可读原因。
    /// - 抓取期间笔记被删掉（或这一篇被更新的一次任务顶替）：结果不落盘，新落的附件也清掉。
    /// - 成功：`completedRevision` +1，界面据此重读快照。
    ///
    /// - Returns: 这次调用是否真的启动了一次抓取。
    @discardableResult
    func refreshClipSnapshot(id: String) async -> Bool {
        var state = clipSnapshotRefresh(for: id)
        guard !state.isRunning else { return false }
        guard let note = try? repo.clip(id: id) else {
            state.failure = "这篇剪藏已经不在了"
            clipSnapshotRefreshes[id] = state
            return false
        }
        guard let url = ClipSnapshotTarget.url(for: note) else {
            state.failure = ClipSnapshotTarget.unavailableReason(for: note) ?? "这篇剪藏没有可重抓的网址"
            clipSnapshotRefreshes[id] = state
            return false
        }

        clipSnapshotRefreshCounter += 1
        let token = clipSnapshotRefreshCounter
        clipSnapshotRefreshTokens[id] = token
        state.isRunning = true
        state.failure = nil
        state.warning = nil
        state.localizedImages = 0
        state.skippedImages = 0
        clipSnapshotRefreshes[id] = state

        let settings = clipSettings
        let render = clipWebRender
        var failure: String?
        var warnings: [String] = []
        var html: String?
        do {
            let captured = try await render(url, settings)
            try Task.checkCancellation()
            html = captured.snapshotHTML
            if !captured.missingResources.isEmpty {
                warnings.append("原版快照已更新，但 \(captured.missingResources.count) 个资源没拿到，离线打开时这些地方会留空。")
            }
        } catch is CancellationError {
            failure = "已取消"
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        // 回来后先对代次与库：笔记被删了、或被更新的一次任务顶替，都不许写快照或改正文。
        guard clipSnapshotRefreshTokens[id] == token else { return true }
        let stillExists = (try? repo.clip(id: id)) != nil
        let previous = clipSnapshotRefresh(for: id)
        var after = previous
        after.isRunning = false
        after.warning = nil
        after.localizedImages = 0
        after.skippedImages = 0
        if !stillExists {
            clipSnapshotRefreshTokens[id] = nil
            after.failure = "这篇剪藏已经不在了"
            clipSnapshotRefreshes[id] = after
            return true
        }
        guard failure == nil, let html, !html.isEmpty else {
            after.failure = failure ?? "没有拿到原版快照"
            clipSnapshotRefreshes[id] = after
            return true
        }

        // 先补正文图片、再写快照：
        // - 正文图片的异步下载期间若笔记被删，还没动快照，不会留下孤儿原版；新落的附件也能清掉。
        // - 快照写在前面的活，删笔记时已经覆盖了旧原版，旧快照就找不回来了。
        var localizedCount = 0
        var skippedCount = 0
        if settings.downloadImages {
            if let body = (try? repo.clip(id: id))?.body, ClipAttachments.hasRemoteImages(body) {
                if clipEditingNoteID == id || clipBodySaves[id] != nil {
                    warnings.append("正文正在编辑或有未保存的修改，图片还没写回正文；结束编辑后再补抓一次即可。")
                } else {
                    let outcome = await backfillClipBodyImages(id: id, token: token)
                    switch outcome {
                    case .cancelled:
                        return true
                    case .deleted:
                        after.failure = "这篇剪藏已经不在了"
                        clipSnapshotRefreshes[id] = after
                        return true
                    case .skipped(let reason):
                        warnings.append(reason)
                    case .done(let localized, let skipped, let notes):
                        localizedCount = localized
                        skippedCount = skipped
                        warnings.append(contentsOf: notes)
                    }
                }
            }
        } else if let body = (try? repo.clip(id: id))?.body, ClipAttachments.hasRemoteImages(body) {
            warnings.append("设置里关闭了「下载文章图片」，正文里的远程图片保留原地址；打开后再补抓一次可存到本地。")
        }

        // 图片阶段可能 await 过：落快照前再确认一次代次与笔记还在。
        guard clipSnapshotRefreshTokens[id] == token else { return true }
        guard (try? repo.clip(id: id)) != nil else {
            after.failure = "这篇剪藏已经不在了"
            clipSnapshotRefreshes[id] = after
            return true
        }

        do {
            try ClipSnapshotStore.save(html: html, noteID: id, vaultURL: repo.vaultURL)
        } catch {
            // 单文件原子写：失败时旧快照原样保留。正文里已经落好的图片不回滚（它们本身是对的）。
            after.failure = "原版快照没保存下来：\(error.localizedDescription)"
            clipSnapshotRefreshes[id] = after
            return true
        }

        after.failure = nil
        after.warning = warnings.isEmpty ? nil : warnings.joined(separator: " ")
        after.localizedImages = localizedCount
        after.skippedImages = skippedCount
        after.completedRevision = previous.completedRevision + 1
        clipSnapshotRefreshes[id] = after
        return true
    }

    /// 补抓正文里的远程图片的结果。
    private enum ClipBodyImageBackfillOutcome {
        case done(localized: Int, skipped: Int, notes: [String])
        case skipped(String)
        case deleted
        /// 代次作废（笔记被删 / 被新任务顶替）；调用方不再写状态。
        case cancelled
    }

    /// 把正文里仍是远程地址的图片存到本地并改成本地路径。
    ///
    /// 以「提交时库里的正文」为基线：抓图期间正文被别的入口改过（同步、手动保存）就丢弃本轮结果、
    /// 按最新正文再试一次，避免拿旧正文盖掉用户刚写的内容。最多试两次，仍不稳定就留给用户重试。
    private func backfillClipBodyImages(id: String, token: Int) async -> ClipBodyImageBackfillOutcome {
        for _ in 0..<2 {
            guard clipSnapshotRefreshTokens[id] == token else { return .cancelled }
            guard let baselineNote = try? repo.clip(id: id) else { return .deleted }
            let baseline = baselineNote.body
            guard ClipAttachments.hasRemoteImages(baseline) else {
                return .done(localized: 0, skipped: 0, notes: [])
            }
            if clipEditingNoteID == id || clipBodySaves[id] != nil {
                return .skipped("正文正在编辑或有未保存的修改，图片还没写回正文；结束编辑后再补抓一次即可。")
            }
            let localized = await ClipAttachments.localize(
                body: baseline,
                noteID: id,
                vaultURL: repo.vaultURL,
                fetcher: clipImageFetcher
            )
            guard clipSnapshotRefreshTokens[id] == token else {
                discardClipAttachmentFiles(localized.createdFiles)
                return .cancelled
            }
            guard let currentNote = try? repo.clip(id: id) else {
                discardClipAttachmentFiles(localized.createdFiles)
                return .deleted
            }
            if clipEditingNoteID == id || clipBodySaves[id] != nil {
                // 文件已存好但不写正文；下次补抓（或结束编辑后保存）会直接复用。
                return .skipped("正文正在编辑或有未保存的修改，图片已下载但还没写回正文；结束编辑后再补抓一次即可。")
            }
            if currentNote.body != baseline {
                // 抓图期间正文变了：已下载的附件保持原位（下次直接复用），按最新正文再来一次。
                continue
            }
            let stored = localized.downloaded + localized.reused
            let skipped = localized.skipped.count
            var notes: [String] = []
            if localized.body != baseline {
                do {
                    let updated = try repo.updateClipBody(id: id, body: localized.body)
                    // 写盘是主线程同步完成的；只改机器生成的图片路径，用户文字原样保留。
                    if clipEditingNoteID != id, current?.id == updated.id {
                        current = updated
                        lastSavedBody = updated.body
                    }
                    refreshClips()
                    // 图片地址长度变了，按新正文重算批注定位；批注标点与引文文字没动。
                    refreshAnnotationData()
                } catch {
                    notes.append("原版快照已更新，但正文图片没写回：\(error.localizedDescription)；再补抓一次可重试。")
                    return .done(localized: 0, skipped: skipped, notes: notes)
                }
            }
            if skipped > 0 {
                notes.append("正文有 \(skipped) 张图片没能存到本地，再补抓一次可重试。")
            }
            return .done(localized: stored, skipped: skipped, notes: notes)
        }
        return .skipped("正文刚发生改动，图片还没写回；再补抓一次可重试。")
    }

    /// 任务作废时清掉本次新写的附件文件，不给已删笔记留孤儿图片。
    private func discardClipAttachmentFiles(_ relativePaths: [String]) {
        for relative in relativePaths {
            let file = repo.vaultURL.appendingPathComponent(relative)
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - 设置与模型

    func updateClipSettings(_ settings: ClipSettings) {
        clipSettings = settings.repaired()
        clipSettings.save()
    }

    func resetClipSettings() {
        ClipSettings.clear()
        clipSettings = ClipSettings()
    }

    /// 剪藏整理用的模型。未单独绑定时跟随对话模型。
    func clipProvider() -> (config: ProviderConfig, key: String)? {
        providerService.effective(.clip)
    }

    func clipProviderUnavailableReason() -> String? {
        providerService.unavailableReason(.clip)
    }

    func clipTagCandidates(limit: Int = 80) -> [String] {
        (try? repo.clipTagCandidates(limit: limit)) ?? []
    }

    func clipTitleTaken(_ key: String) -> Bool {
        (try? repo.titleTaken(key, excluding: "")) ?? false
    }

    func existingClip(forURL raw: String) -> ClipSummary? {
        guard let id = try? repo.clipID(forURL: raw) else { return nil }
        return clipSummaries.first { $0.id == id }
    }

    func existingClip(forBody body: String) -> ClipSummary? {
        guard let id = try? repo.clipID(forBodyHash: TextNormalizer.bodyHash(body)) else { return nil }
        return clipSummaries.first { $0.id == id }
    }

    /// 重新整理一篇剪藏的摘要与标签。只改摘要、标签与整理状态，不改标题。
    /// 返回 nil 表示成功；否则是给用户看的原因。
    func retryClipSummary(id: String) async -> String? {
        guard let note = try? repo.clip(id: id) else { return "剪藏不存在" }
        guard let provider = clipProvider() else {
            return clipProviderUnavailableReason() ?? "没有可用的对话模型"
        }
        let settings = clipSettings
        var meta = note.metaFields
        let request = ClipAIRequest(
            sourceTitle: meta[ClipFields.sourceTitle] ?? note.title,
            site: meta[ClipFields.site] ?? "",
            body: note.body,
            existingTags: clipTagCandidates(),
            summaryLimit: settings.summaryLimit,
            tagCount: settings.targetTagCount,
            titleStrategy: .never
        )
        switch await ClipAIService.run(config: provider.config, key: provider.key, request: request) {
        case .failure(let error):
            _ = try? repo.updateClipContent(id: id, aiState: .failed)
            refreshClips()
            return error.message
        case .success(let suggestion):
            let outcome = ClipTagPolicy.apply(
                proposed: suggestion.tags,
                existing: clipTagCandidates(),
                target: settings.targetTagCount
            )
            _ = try? repo.updateClipContent(
                id: id,
                summary: suggestion.summary,
                tags: outcome.tags,
                aiState: .done,
                aiModel: provider.config.chatModel
            )
            if let refreshed = try? repo.clip(id: id) {
                current = refreshed
            }
            refreshClips()
            return nil
        }
    }

    /// 保存新建的剪藏。返回落库后的笔记。
    ///
    /// 两件附带的事，各听一个设置：
    ///
    /// - `downloadImages` 开：正文里的远程图片先下到 `<vault>/attachments/<note-id>/`，正文改成本地路径；
    ///   关：正文一个字节不改（远程地址原样留着），也不会多出本地文件。
    ///   下载失败只影响那一张图：保留原地址，保存照常成功。
    /// - `saveSnapshots` 开且有本次抓来的原页快照：存到 `attachments/<note-id>/original.html`（
    ///   `ClipSnapshotStore` 原子写）。写失败**不**丢已保存的剪藏：给一条可操作警告，旧快照不动。
    ///
    /// 粘贴正文、导入文件与 PDF 没有网页快照，不会伪造一份。
    func saveClip(_ draft: ClipDraft) async throws -> Note {
        var value = draft
        let settings = clipSettings
        let noteID = Note.makeId()

        var localized = ClipAttachments.Result(body: value.body)
        if settings.downloadImages {
            localized = await ClipAttachments.localize(
                body: value.body,
                noteID: noteID,
                vaultURL: repo.vaultURL,
                fetcher: clipImageFetcher
            )
            value.body = localized.body
        }

        let note: Note
        do {
            note = try repo.createClip(value, id: noteID)
        } catch {
            // 落库失败（地址重复、正文为空）时把刚下好的图删掉，别在 vault 里留孤儿目录。
            if localized.downloaded > 0 {
                try? FileManager.default.removeItem(
                    at: ClipAttachments.directory(noteID: noteID, vaultURL: repo.vaultURL)
                )
            }
            throw error
        }

        // 落库之后才写快照：笔记 id 已确定，写失败也只影响附带文件。
        var snapshotFailure: String?
        if settings.saveSnapshots, let html = draft.snapshotHTML, !html.isEmpty {
            do {
                try ClipSnapshotStore.save(html: html, noteID: note.id, vaultURL: repo.vaultURL)
            } catch {
                snapshotFailure = error.localizedDescription
            }
        }

        refreshClips()
        loadAll()
        selection = note.id
        enterModule(.clips, scope: .clip(.unread))
        loadNote(id: note.id)

        var trouble: [String] = []
        if !localized.skipped.isEmpty {
            trouble.append("\(localized.skipped.count) 张图片没能存到本地，正文里仍是原地址。")
        }
        if let snapshotFailure {
            trouble.append("原版快照没保存下来（\(snapshotFailure)）。剪藏正文已经存好；在剪藏资料里点「补抓原版」可以再存一次。")
        }
        if !trouble.isEmpty {
            // 剪藏存下了（成功），但附带的事没做完：带一条警告，别报成纯成功。
            notify("已保存剪藏，" + trouble.joined(separator: " "), level: .warning)
        }
        return note
    }
}

// MARK: - 导出

extension AppState {

    /// 导出当前剪藏到一个 `.md`。文件名取标题。
    func exportClip(id: String, to url: URL) throws {
        guard let note = try repo.clip(id: id) else { return }
        let text = ClipExport.markdown(note)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    /// 导出全部剪藏到一个目录。返回写出的篇数。
    @discardableResult
    func exportAllClips(to directory: URL) throws -> Int {
        let ids = clipSummaries.map(\.id)
        var written = 0
        var used = Set<String>()
        for id in ids {
            guard let note = try repo.clip(id: id) else { continue }
            var name = ClipExport.fileName(for: note)
            var index = 2
            while used.contains(name) {
                name = ClipExport.fileName(for: note, index: index)
                index += 1
            }
            used.insert(name)
            _ = try ClipExport.write(note, to: directory, index: nil)
            written += 1
        }
        return written
    }
}

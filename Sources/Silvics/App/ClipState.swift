import Foundation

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
        clipEditingNoteID = note.id
        clipDraftBody = note.body
    }

    /// 结束编辑并保存。没有会话时直接返回（幂等）。
    ///
    /// 保存按记下来的 id 走，不用 `current`：切笔记时 `current` 已经是新那一篇了。
    /// 落库是异步的（要先把正文里的远程图片落到本地），所以这里只起不守。
    func endClipBodyEdit() {
        guard let id = clipEditingNoteID else { return }
        let draft = clipDraftBody
        clipEditingNoteID = nil
        // 只和库里比：视图快照可能停在打开那一刻，库里才是真相。
        guard let stored = (try? repo.clip(id: id))?.body, draft != stored else { return }
        Task { await updateClipBody(id: id, body: draft) }
    }

    func updateClipBody(id: String, body: String) async {
        do {
            // 重新保存正文也可能带进来新的远程图片（编辑时粘贴、或旧剪藏）。
            let localized = await ClipAttachments.localize(
                body: body,
                noteID: id,
                vaultURL: repo.vaultURL,
                fetcher: clipImageFetcher
            )
            let updated = try repo.updateClipBody(id: id, body: localized.body)
            if current?.id == updated.id {
                current = updated
                lastSavedBody = updated.body
            }
            // 图片落本地会改写路径。正在编辑的还是这一篇就把草稿对齐落库后的正文，
            // 否则草稿永远比库里脏，下次退出又白写一遍库。
            if clipEditingNoteID == id { clipDraftBody = updated.body }
            refreshClips()
        } catch {
            notify("保存正文失败：\(error.localizedDescription)", level: .error)
        }
    }

    /// 删除剪藏。被引用时返回提示文案，交给界面确认。
    func deleteClip(id: String) {
        let refs = clipReferenceCount(id: id)
        do {
            try repo.delete(id: id)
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
    /// 正文里的远程图片先下到 `<vault>/attachments/<note-id>/`，正文改成本地路径。
    /// 下载失败只影响那一张图：保留原地址，保存照常成功。
    func saveClip(_ draft: ClipDraft) async throws -> Note {
        var value = draft
        let noteID = Note.makeId()
        let localized = await ClipAttachments.localize(
            body: value.body,
            noteID: noteID,
            vaultURL: repo.vaultURL,
            fetcher: clipImageFetcher
        )
        value.body = localized.body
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
        refreshClips()
        loadAll()
        selection = note.id
        enterModule(.clips, scope: .clip(.unread))
        loadNote(id: note.id)
        if !localized.skipped.isEmpty {
            // 剪藏存下了（成功），但图片没落本地：带一条警告，别报成纯成功。
            notify("已保存剪藏，\(localized.skipped.count) 张图片没能存到本地，正文里仍是原地址。", level: .warning)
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

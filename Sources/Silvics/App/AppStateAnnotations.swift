import AppKit
import Foundation

/// 「添加批注…」后要求右栏聚焦哪条批注的输入框。token 每次递增，同一条也能再次触发。
struct AnnotationFocusRequest: Equatable {
    var id: String
    var token: Int
}

/// 选区批注写入动作的结果（issue #121）。
///
/// - `saved`：已落库（含重复提交返回已存在那条）。
/// - `rejected`：来源/选区/内容不合规，没有写，草稿保留。
/// - `failed`：写盘或索引失败，没有改库，原文保留可重试。
/// - `conflict`：同一批注在外部被改过，拒绝覆盖，草稿保留。
/// - `notFound`：批注不存在。
enum AnnotationMutationResult: Equatable {
    case saved(Note)
    case rejected(String)
    case failed(String)
    case conflict(String)
    case notFound(String)

    var note: Note? {
        if case .saved(let note) = self { return note }
        return nil
    }

    var errorMessage: String? {
        switch self {
        case .saved: return nil
        case .rejected(let message), .failed(let message), .conflict(let message), .notFound(let message):
            return message
        }
    }

    var isSaved: Bool { note != nil }
}

/// 批注的模块数据、右栏动作与「回到原文」（issue #120 阶段 B）。
///
/// 核心读写都在 `GRDBNoteRepository`（阶段 A），这里只做界面状态：
/// 把批注按范围列出来、算「待重新定位 / 原文已删除」、发跳转与聚焦请求。
@MainActor
extension AppState {

    // MARK: - 刷新与派生数据

    /// 重新读全部批注、批注标签，并按原文正文算出每条批注的定位状态。
    ///
    /// 剪藏「编辑正文」态时，当前这一篇的权威正文是 `clipDraftBody`（空串也算），
    /// 定位不能拿库里尚未更新的旧正文算。
    func refreshAnnotationData() {
        let notes = (try? repo.annotations()) ?? annotationNotes
        annotationNotes = notes
        annotationTags = (try? repo.allTags(types: [NoteTypes.annotationID])) ?? annotationTags
        var bodies: [String: String?] = [:]
        var placements: [String: AnnotationPlacement] = [:]
        for note in notes {
            guard let anchor = note.annotationAnchor else {
                placements[note.id] = .pendingRelocation
                continue
            }
            let storedBody: String?
            if let cached = bodies[anchor.sourceId] {
                storedBody = cached
            } else {
                storedBody = (try? repo.note(id: anchor.sourceId))?.body
                bodies[anchor.sourceId] = storedBody
            }
            let body = isEditingClipSource(anchor.sourceId) ? clipDraftBody : storedBody
            placements[note.id] = anchor.placement(in: body)
        }
        annotationSourceBodies = bodies
        annotationPlacements = placements
    }

    /// 当前是否正在编辑这篇剪藏的正文。
    private func isEditingClipSource(_ sourceId: String) -> Bool {
        isEditingClipBody && clipEditingNoteID == sourceId
    }

    /// 全部批注的列表摘要（与 `summaries` 同一份顺序）。
    var annotationSummaries: [NoteSummary] {
        summaries.filter { $0.type == NoteTypes.annotationID }
    }

    var annotationCount: Int { annotationNotes.count }

    var annotationPendingIds: Set<String> {
        Set(annotationNotes.filter { annotationPlacement(for: $0) == .pendingRelocation }.map(\.id))
    }

    var annotationPendingCount: Int { annotationPendingIds.count }

    var annotationDeletedCount: Int {
        annotationNotes.filter { annotationPlacement(for: $0) == .sourceDeleted }.count
    }

    /// 某篇原文的批注，按原文位置升序（与 `repo.annotations(forSource:)` 同一口径）。
    /// 没有位置（锚点不完整）的排最后；同位置按更新时间、再按 id。
    func annotations(forSource sourceId: String) -> [Note] {
        guard !sourceId.isEmpty else { return [] }
        return annotationNotes
            .filter { $0.annotationAnchor?.sourceId == sourceId }
            .sorted { a, b in
                let left = a.annotationAnchor?.location ?? Int.max
                let right = b.annotationAnchor?.location ?? Int.max
                if left != right { return left < right }
                if a.updatedAt != b.updatedAt { return a.updatedAt < b.updatedAt }
                return a.id < b.id
            }
    }

    /// 编辑器高亮用的锚点。包含纯高亮（正文为空），定位由 `AnnotationHighlights` 算。
    func annotationAnchors(forSource sourceId: String) -> [AnnotationAnchor] {
        annotations(forSource: sourceId).compactMap(\.annotationAnchor)
    }

    /// 一条批注当前的定位状态。剪藏编辑态按最新草稿现算；其余用缓存，缺失时现查。
    func annotationPlacement(for annotation: Note) -> AnnotationPlacement {
        guard let anchor = annotation.annotationAnchor else { return .pendingRelocation }
        if isEditingClipSource(anchor.sourceId) {
            // 草稿每次键入都在变，缓存可能还是旧正文的定位。
            return anchor.placement(in: clipDraftBody)
        }
        if let cached = annotationPlacements[annotation.id] { return cached }
        return anchor.placement(in: annotationSourceBody(forSource: anchor.sourceId))
    }

    /// 原文正文（nil = 原文已删除）。剪藏编辑态返回最新草稿（含空串）。
    func annotationSourceBody(forSource sourceId: String) -> String? {
        if isEditingClipSource(sourceId) { return clipDraftBody }
        if let cached = annotationSourceBodies[sourceId] { return cached }
        return (try? repo.note(id: sourceId))?.body
    }

    /// 批注上缓存的来源标题（原文已删除时仍可显示）。
    func annotationSourceTitle(for annotation: Note) -> String {
        let cached = annotation.annotationAnchor?.sourceTitle
            ?? annotation.metaFields[AnnotationFields.sourceTitle]
            ?? ""
        if !cached.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return cached }
        if let anchor = annotation.annotationAnchor,
           let source = try? repo.note(id: anchor.sourceId) {
            return source.title
        }
        return ""
    }

    // MARK: - 列表模型（全部 / 按来源 / 待重新定位 / 标签 + 搜索）

    /// 批注模块当前范围 / 搜索下的行。搜索时走 `searchHits`，带命中字段文案；
    /// 纯高亮默认不混入搜索结果（与 Core 同一口径）。
    func annotationRows() -> [AnnotationListRow] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            let hits = (try? repo.searchHits(
                q, types: [NoteTypes.annotationID], includingPureHighlights: false
            )) ?? []
            return hits.map { hit in
                if let note = annotationNotes.first(where: { $0.id == hit.id }) {
                    let sourceTitle = hit.sourceTitle ?? annotationSourceTitle(for: note)
                    let quote = hit.quote
                        ?? note.annotationAnchor?.quote
                        ?? note.metaFields[AnnotationFields.quote]
                        ?? ""
                    let contexts = AnnotationBrowse.searchContexts(
                        query: q,
                        matchedFields: hit.matchedFields,
                        body: note.body,
                        quote: quote,
                        sourceTitle: sourceTitle,
                        tags: note.tagNames
                    )
                    return annotationRow(
                        note: note,
                        quote: quote,
                        sourceTitle: sourceTitle,
                        matched: hit.matchedFields,
                        groupedBySource: false,
                        searchContexts: contexts
                    )
                }
                let quote = hit.quote ?? ""
                let sourceTitle = hit.sourceTitle ?? ""
                let contexts = AnnotationBrowse.searchContexts(
                    query: q,
                    matchedFields: hit.matchedFields,
                    body: hit.summary.snippet,
                    quote: quote,
                    sourceTitle: sourceTitle,
                    tags: []
                )
                return annotationRow(
                    id: hit.id,
                    title: hit.summary.title,
                    body: hit.summary.snippet,
                    quote: quote,
                    sourceId: hit.sourceId ?? "",
                    sourceTitle: sourceTitle,
                    location: Int.max,
                    placement: .pendingRelocation,
                    matched: hit.matchedFields,
                    groupedBySource: false,
                    searchContexts: contexts
                )
            }
        }
        let grouped = nav.annotationScope == .bySource
        let notes: [Note]
        switch nav.annotationScope {
        case .all, .bySource:
            notes = annotationNotes
        case .pending:
            notes = annotationNotes.filter { annotationPlacement(for: $0) == .pendingRelocation }
        case .tag(let name):
            let ids = Set(annotationSummaryIds(tagged: name))
            notes = annotationNotes.filter { ids.contains($0.id) }
        }
        let rows = notes.map {
            annotationRow(note: $0, quote: nil, sourceTitle: nil, matched: [], groupedBySource: grouped)
        }
        if grouped {
            // 按来源分组时列表按组铺开；`annotationRows` 也按同一顺序展开，
            // 上下键、可见摘要与屏幕行保持同一路（issue #121）。
            return AnnotationBrowse.sourceGroups(rows).flatMap(\.rows)
        }
        return rows
    }

    /// 「按来源」的分组。只在未搜索时分组；搜索时返回单组扁平结果由列表直接铺。
    func annotationSourceGroups() -> [AnnotationSourceGroup] {
        AnnotationBrowse.sourceGroups(annotationRows())
    }

    /// 批注模块的可见摘要（选中、`visibleCount` 与范围计数共用一份）。
    func visibleAnnotationSummaries() -> [NoteSummary] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            return (try? repo.search(q, types: [NoteTypes.annotationID])) ?? []
        }
        switch nav.annotationScope {
        case .all:
            return annotationSummaries
        case .bySource:
            let order = annotationRows().map(\.id)
            let lookup = Dictionary(uniqueKeysWithValues: annotationSummaries.map { ($0.id, $0) })
            return order.compactMap { lookup[$0] }
        case .pending:
            let ids = annotationPendingIds
            return annotationSummaries.filter { ids.contains($0.id) }
        case .tag(let name):
            let ids = Set(annotationSummaryIds(tagged: name))
            return annotationSummaries.filter { ids.contains($0.id) }
        }
    }

    private func annotationRow(
        note: Note,
        quote: String?,
        sourceTitle: String?,
        matched: [SearchHitField],
        groupedBySource: Bool,
        searchContexts: [AnnotationSearchContext] = []
    ) -> AnnotationListRow {
        let anchor = note.annotationAnchor
        let title = annotationSourceTitle(for: note)
        return annotationRow(
            id: note.id,
            title: note.title,
            body: note.body,
            quote: quote ?? anchor?.quote ?? note.metaFields[AnnotationFields.quote] ?? "",
            sourceId: anchor?.sourceId ?? "",
            sourceTitle: sourceTitle ?? title,
            location: anchor?.location ?? Int.max,
            placement: annotationPlacement(for: note),
            matched: matched,
            groupedBySource: groupedBySource,
            searchContexts: searchContexts
        )
    }

    private func annotationRow(
        id: String,
        title: String,
        body: String,
        quote: String,
        sourceId: String,
        sourceTitle: String,
        location: Int,
        placement: AnnotationPlacement,
        matched: [SearchHitField],
        groupedBySource: Bool,
        searchContexts: [AnnotationSearchContext] = []
    ) -> AnnotationListRow {
        let labels = matched.map(\.label)
        let detail = matched.isEmpty
            ? AnnotationBrowse.detail(
                quote: quote,
                body: body,
                sourceTitle: sourceTitle,
                placement: placement,
                matchedLabels: labels,
                groupedBySource: groupedBySource
            )
            : AnnotationBrowse.searchDetail(
                body: body,
                sourceTitle: sourceTitle,
                placement: placement,
                matchedLabels: labels,
                groupedBySource: groupedBySource
            )
        return AnnotationListRow(
            id: id,
            title: title,
            detail: detail,
            sourceId: sourceId,
            sourceTitle: sourceTitle,
            location: location,
            placement: placement,
            matchedLabels: labels,
            searchContexts: searchContexts
        )
    }

    private func annotationSummaryIds(tagged name: String) -> [String] {
        (try? repo.summaries(tagged: name, types: [NoteTypes.annotationID]))?.map(\.id) ?? []
    }

    // MARK: - 添加与编辑

    /// 当前来源的正文编辑器：只认绑定到该 `sourceId` 且正文一致的 `EditorTextView`。
    ///
    /// 不在多个窗口里猜选区：同文不同来源按 `annotationSourceId` 区分；同一来源同时开着多个
    /// 正文一致的编辑器（或同文多选区）视为歧义，调用方拒绝，不随便取第一个。
    private func annotationEditorTextView(
        matching bodies: [String],
        sourceId: String
    ) -> (textView: NSTextView?, ambiguous: Bool) {
        guard !sourceId.isEmpty else { return (nil, false) }
        var windows: [NSWindow] = []
        func append(_ window: NSWindow?) {
            guard let window, !windows.contains(where: { $0 === window }) else { return }
            windows.append(window)
        }
        append(NSApp.keyWindow)
        append(NSApp.mainWindow)
        for window in NSApp.windows where window.isVisible && window.contentView != nil {
            append(window)
        }
        let expected = Set(bodies)
        guard !expected.isEmpty else { return (nil, false) }
        var matches: [EditorTextView] = []
        for window in windows {
            guard let root = window.contentView else { continue }
            var editors: [EditorTextView] = []
            Self.collectEditorTextViews(in: root, into: &editors)
            for editor in editors where editor.annotationSourceId == sourceId && expected.contains(editor.string) {
                if !matches.contains(where: { $0 === editor }) { matches.append(editor) }
            }
        }
        if matches.count == 1 { return (matches[0], false) }
        return (nil, matches.count > 1)
    }

    private static func collectEditorTextViews(in view: NSView, into out: inout [EditorTextView]) {
        if let editor = view as? EditorTextView { out.append(editor) }
        for sub in view.subviews { collectEditorTextViews(in: sub, into: &out) }
    }

    /// 右栏就地保存批注正文。正文为空即退回纯高亮；不自动改标题。
    ///
    /// 保留给旧调用方：不做外部修改检查。右栏新编辑走带 `expectedBaseBody` 的重载。
    @discardableResult
    func saveAnnotationBody(id: String, body: String) -> Note? {
        applyAnnotationBodyEdit(id: id, body: body, expectedBaseBody: nil).note
    }

    /// 按 ID 保存批注正文（右栏、就地编辑共用）。
    ///
    /// `expectedBaseBody` 非 nil 时做外部修改检查：库里正文已不是起草时的基线就拒绝覆盖。
    /// 成功清掉该批注草稿；失败/冲突保留原草稿且不改库，可用同样文本重试。
    @discardableResult
    func saveAnnotationBody(
        id: String,
        body: String,
        expectedBaseBody: String?
    ) -> AnnotationMutationResult {
        applyAnnotationBodyEdit(id: id, body: body, expectedBaseBody: expectedBaseBody)
    }

    private func applyAnnotationBodyEdit(
        id: String,
        body: String,
        expectedBaseBody: String?
    ) -> AnnotationMutationResult {
        guard let existing = try? repo.annotation(id: id) else {
            let message = "找不到这条批注。"
            notify(message, level: .warning)
            return .notFound(message)
        }
        let key = existingDraftKey(annotation: existing)
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if let expectedBaseBody, trimmed != existing.body, existing.body != expectedBaseBody {
            annotationDrafts.stash(body: body, baseBody: expectedBaseBody, for: key)
            refreshSummariesForAnnotation()
            let message = "这条批注的正文已在外部修改，没有覆盖；草稿已保留，请载入最新正文后再保存。"
            notify(message, level: .warning)
            return .conflict(message)
        }
        guard trimmed != existing.body else {
            annotationDrafts.clear(key)
            return .saved(existing)
        }
        do {
            let saved = try repo.updateAnnotation(id: id, body: trimmed)
            annotationDrafts.clear(key)
            refreshSummariesForAnnotation()
            if current?.id == id { adoptAnnotationBodyEdit(saved) }
            return .saved(saved)
        } catch {
            annotationDrafts.stash(body: body, baseBody: expectedBaseBody ?? existing.body, for: key)
            let message = "保存批注失败：\(error.localizedDescription)"
            notify(message, level: .error)
            return .failed(message)
        }
    }

    // MARK: - 选区批注的创建、草稿与重新关联（issue #121 / R02 R03 R05）

    /// 新选区草稿的键：库 + 来源 + 选区指纹。
    func annotationDraftKey(for anchor: AnnotationAnchor) -> AnnotationDraftKey {
        .newSelection(anchor, library: annotationLibraryKey)
    }

    /// 打开（或重开）就地输入框：不建笔记，只清掉上次成功的提交标记并返回可恢复草稿正文。
    @discardableResult
    func beginAnnotationDraft(for anchor: AnnotationAnchor) -> String {
        annotationDrafts.begin(annotationDraftKey(for: anchor))
    }

    /// 取新选区可恢复草稿（不改变草稿）；取消/成功后为 nil。
    func restoreAnnotationDraft(for anchor: AnnotationAnchor) -> AnnotationDraft? {
        annotationDrafts.draft(for: annotationDraftKey(for: anchor))
    }

    /// 暂存新选区草稿（Esc / 意外收起 / 保存失败）。非空白保留，空白清掉。不建记录。
    @discardableResult
    func stashAnnotationDraft(_ body: String, for anchor: AnnotationAnchor) -> Bool {
        annotationDrafts.stash(body: body, for: annotationDraftKey(for: anchor))
    }

    /// 取消新选区草稿：明确丢弃。
    func clearAnnotationDraft(for anchor: AnnotationAnchor) {
        annotationDrafts.clear(annotationDraftKey(for: anchor))
    }

    /// 取已有批注的可恢复草稿。
    func restoreAnnotationDraft(forAnnotationID id: String) -> AnnotationDraft? {
        guard let existing = try? repo.annotation(id: id) else { return nil }
        return annotationDrafts.draft(for: existingDraftKey(annotation: existing))
    }

    /// 暂存已有批注草稿（右栏编辑）。`baseBody` 用于保存时拦住外部修改。
    @discardableResult
    func stashAnnotationDraft(_ body: String, forAnnotationID id: String, baseBody: String? = nil) -> Bool {
        guard let existing = try? repo.annotation(id: id) else { return false }
        return annotationDrafts.stash(
            body: body,
            baseBody: baseBody,
            for: existingDraftKey(annotation: existing)
        )
    }

    /// 清掉已有批注的本地草稿（成功保存 / 用户载入最新 / 取消）。
    func clearAnnotationDraft(forAnnotationID id: String) {
        guard let existing = try? repo.annotation(id: id) else { return }
        annotationDrafts.clear(existingDraftKey(annotation: existing))
    }

    /// 正式批注：非空正文才保存，标题由首句自动生成；同一输入会话重复提交只建一条。
    ///
    /// 打开与取消走草稿 API，不经过这里；只有明确的保存动作才落库。
    /// 提交标记指向的记录必须仍然存在、正文一致且锚点仍是这个选区，否则视为旧标记。
    @discardableResult
    func createAnnotation(anchor: AnnotationAnchor, body: String) -> AnnotationMutationResult {
        let key = annotationDraftKey(for: anchor)
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let message = "批注内容为空，没有保存。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        let prepared = resolveNewAnnotation(anchor: anchor, key: key, bodyToKeep: body)
        guard let resolved = prepared.anchor else { return prepared.failure! }
        if let submitted = annotationDrafts.submission(for: key, kind: .annotation),
           let existing = try? repo.annotation(id: submitted),
           existing.body == trimmed,
           existing.annotationAnchor?.matchesSelection(of: anchor) == true {
            notify("这条批注已经保存过了，没有重复添加。", level: .info)
            return .saved(existing)
        }
        do {
            let created = try repo.createAnnotation(anchor: resolved, body: trimmed)
            annotationDrafts.clearBodyKeepSubmission(for: key)
            annotationDrafts.recordSubmission(annotationId: created.id, kind: .annotation, for: key)
            refreshSummariesForAnnotation()
            notify("已保存批注。", level: .success)
            return .saved(created)
        } catch {
            annotationDrafts.stash(body: body, for: key)
            let message = "保存批注失败：\(error.localizedDescription)"
            notify(message, level: .error)
            return .failed(message)
        }
    }

    /// 纯高亮：明确的「高亮」动作，立即保存空正文、标题取引文；重复动作只建一条。
    ///
    /// 提交标记必须指向一条仍是纯高亮、且锚点与本次选区一致的记录；记录被补写成批注
    /// 或已重新关联到别处时，旧标记作废，按当前选区正常处理并给出提示。
    @discardableResult
    func createHighlight(anchor: AnnotationAnchor) -> AnnotationMutationResult {
        let key = annotationDraftKey(for: anchor)
        let prepared = resolveNewAnnotation(anchor: anchor, key: key, bodyToKeep: nil)
        guard let resolved = prepared.anchor else { return prepared.failure! }
        if let submitted = annotationDrafts.submission(for: key, kind: .highlight),
           let existing = try? repo.annotation(id: submitted),
           existing.isPureHighlight,
           existing.annotationAnchor?.matchesSelection(of: anchor) == true {
            notify("这段文字已经有高亮了，没有重复添加。", level: .info)
            return .saved(existing)
        }
        if let existing = existingPureHighlight(matching: anchor) {
            annotationDrafts.recordSubmission(annotationId: existing.id, kind: .highlight, for: key)
            notify("这段文字已经有高亮了，没有重复添加。", level: .info)
            return .saved(existing)
        }
        do {
            let created = try repo.createAnnotation(anchor: resolved, body: "")
            annotationDrafts.recordSubmission(annotationId: created.id, kind: .highlight, for: key)
            refreshSummariesForAnnotation()
            notify("已添加高亮。", level: .success)
            return .saved(created)
        } catch {
            let message = "添加高亮失败：\(error.localizedDescription)"
            notify(message, level: .error)
            return .failed(message)
        }
    }

    /// 同一原文里已存在的同选区纯高亮（忽略缓存的来源标题）。
    private func existingPureHighlight(matching anchor: AnnotationAnchor) -> Note? {
        guard !anchor.sourceId.isEmpty, !anchor.quote.isEmpty else { return nil }
        let notes = (try? repo.annotations(forSource: anchor.sourceId)) ?? []
        return notes.first { note in
            note.isPureHighlight && note.annotationAnchor?.matchesSelection(of: anchor) == true
        }
    }

    /// 失锚后把同一条批注重新绑定到原文的新选区（保留同一 ID），歧义/选区失效不写。
    @discardableResult
    func relocateAnnotation(id: String, anchor: AnnotationAnchor) -> AnnotationMutationResult {
        guard let existing = try? repo.annotation(id: id), let oldAnchor = existing.annotationAnchor else {
            let message = "找不到这条批注。"
            notify(message, level: .warning)
            return .notFound(message)
        }
        guard anchor.sourceId == oldAnchor.sourceId else {
            let message = "只能在原来源笔记里重新选择文字，未重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        let editingSource = isEditingClipSource(anchor.sourceId)
        if !editingSource, current?.id == anchor.sourceId, !flushPendingSave() {
            let message = "原文保存失败，暂时不能重新关联，请重试。"
            notify(message, level: .error)
            return .failed(message)
        }
        guard let source = try? repo.note(id: anchor.sourceId) else {
            let message = "原文已删除，批注独立保留，无法重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        let authoritativeBody = editingSource ? clipDraftBody : source.body
        if let issue = AnnotationRelocation.verifyRelocation(anchor: anchor, in: authoritativeBody) {
            notify(issue.message, level: .warning)
            return .rejected(issue.message)
        }
        var resolved = anchor
        resolved.sourceTitle = source.title
        do {
            let saved = try repo.relocateAnnotation(
                id: id, anchor: resolved, sourceBody: authoritativeBody
            )
            refreshSummariesForAnnotation()
            notify("已重新关联批注。", level: .success)
            return .saved(saved)
        } catch {
            let message = "重新关联失败：\(error.localizedDescription)"
            notify(message, level: .error)
            return .failed(message)
        }
    }

    /// 右栏「重新关联」：取当前原文编辑区里选中的新文字，绑定回同一条批注。
    ///
    /// 没有选区/选的是空白/选区有歧义都明确拒绝并保留原锚点；原文已删除时只提示、保留批注。
    @discardableResult
    func relocateAnnotationFromSelection(id: String) -> AnnotationMutationResult {
        guard let existing = try? repo.annotation(id: id), let oldAnchor = existing.annotationAnchor else {
            let message = "找不到这条批注。"
            notify(message, level: .warning)
            return .notFound(message)
        }
        guard let initialSource = try? repo.note(id: oldAnchor.sourceId) else {
            let message = "原文已删除，批注独立保留，无法重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        guard current?.id == initialSource.id else {
            let message = "先回到原文并选中新文字，再重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        // 先落库当前未保存的正文，再按最新来源正文匹配编辑器，避免拿旧正文找不到当前编辑区。
        if !flushPendingSave() {
            let message = "原文保存失败，暂时不能重新关联，请重试。"
            notify(message, level: .error)
            return .failed(message)
        }
        guard let source = try? repo.note(id: oldAnchor.sourceId) else {
            let message = "原文已删除，批注独立保留，无法重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        // 剪藏编辑态只认最新草稿（空串也算），不拿库里的旧正文当编辑器匹配依据。
        let authoritativeBody = isEditingClipSource(source.id) ? clipDraftBody : source.body
        let lookup = annotationEditorTextView(matching: [authoritativeBody], sourceId: source.id)
        guard let textView = lookup.textView else {
            let message = lookup.ambiguous
                ? "原文同时在多个窗口里选中了不同内容，无法确定用哪一处重新关联；请只保留一个原文窗口再试。"
                : "没找到原文编辑区，先选中新文字再重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        let text = textView.string
        let range = textView.selectedRange()
        let full = text as NSString
        guard range.length > 0, NSMaxRange(range) <= full.length else {
            let message = "先在原文里选中一段新文字，再重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        let picked = full.substring(with: range)
        guard !picked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let message = "选中的是空白，不能重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        guard let anchor = AnnotationAnchor.capture(
            in: text,
            range: range,
            sourceId: source.id,
            sourceTitle: source.title
        ) else {
            let message = "这段选区的锚点采不出来，没有重新关联。"
            notify(message, level: .warning)
            return .rejected(message)
        }
        return relocateAnnotation(id: id, anchor: anchor)
    }

    /// 待重新定位时「回到原文」：只打开来源、不发选区跳转，供用户选中新文字后重新关联。
    @discardableResult
    func openAnnotationSourceForRelocation(id: String) -> Bool {
        flushPendingSave()
        guard let annotation = try? repo.annotation(id: id),
              let anchor = annotation.annotationAnchor
        else {
            notify("找不到这条批注。", level: .warning)
            return false
        }
        guard let source = try? repo.note(id: anchor.sourceId) else {
            notify("原文已删除，批注独立保留，无法重新关联。", level: .warning)
            return false
        }
        let module = Self.module(forNoteType: source.type)
        if nav.active != module {
            enterModuleForAnnotation(module)
        }
        if !visibleSummaries().contains(where: { $0.id == source.id }) {
            applyScope(Self.allScope(for: module))
        }
        if current?.id != source.id {
            select(source.id)
        }
        notify("引文在原文里找不到，这条批注待重新定位；请在原文选中新文字后重新关联。", level: .warning)
        return true
    }

    private func existingDraftKey(annotation: Note) -> AnnotationDraftKey {
        .existing(
            annotationId: annotation.id,
            sourceId: annotation.annotationAnchor?.sourceId ?? "",
            library: annotationLibraryKey
        )
    }

    private func resolveNewAnnotation(
        anchor: AnnotationAnchor,
        key: AnnotationDraftKey,
        bodyToKeep: String?
    ) -> (anchor: AnnotationAnchor?, failure: AnnotationMutationResult?) {
        let editingSource = isEditingClipSource(anchor.sourceId)
        // 当前打开的就是来源：先把没落库的正文存下去，按最新正文校验选区。
        // 剪藏「编辑正文」态的正文是 clipDraftBody，不落库、也不强制结束编辑。
        if !editingSource, current?.id == anchor.sourceId, !flushPendingSave() {
            if let bodyToKeep { annotationDrafts.stash(body: bodyToKeep, for: key) }
            let message = "原文保存失败，批注草稿已保留，稍后重试。"
            notify(message, level: .error)
            return (nil, .failed(message))
        }
        guard let source = try? repo.note(id: anchor.sourceId) else {
            if let bodyToKeep { annotationDrafts.stash(body: bodyToKeep, for: key) }
            let message = "来源笔记不存在或已删除，不能添加批注。"
            notify(message, level: .warning)
            return (nil, .rejected(message))
        }
        let authoritativeBody = editingSource ? clipDraftBody : source.body
        if let issue = AnnotationRelocation.verifyNew(anchor: anchor, in: authoritativeBody) {
            if let bodyToKeep { annotationDrafts.stash(body: bodyToKeep, for: key) }
            let message = bodyToKeep == nil ? issue.message : "\(issue.message)草稿已保留。"
            notify(message, level: .warning)
            return (nil, .rejected(message))
        }
        var resolved = anchor
        resolved.sourceTitle = source.title
        return (resolved, nil)
    }

    /// 让右栏某条批注的输入框拿焦点（「添加批注…」之后）。
    func requestAnnotationFocus(_ id: String) {
        annotationFocusSeq += 1
        annotationFocusRequest = AnnotationFocusRequest(id: id, token: annotationFocusSeq)
    }

    /// 聚焦请求已经兑现：只清匹配的那一条，避免换笔记 / 重画列表时又抢一次焦点。
    func consumeAnnotationFocus(id: String, token: Int) {
        guard annotationFocusRequest?.id == id, annotationFocusRequest?.token == token else { return }
        annotationFocusRequest = nil
    }

    // MARK: - 打开、回到原文、转为笔记、删除

    /// 清掉挂起的批注跳转（改点大纲 / 换笔记时不让上一条指令再落到新正文上）。
    func clearAnnotationJump() {
        annotationJump = nil
    }

    /// 独立打开一条批注：切到批注模块并选中它。
    func openAnnotation(id: String) {
        flushPendingSave()
        if nav.active != .annotation {
            enterModuleForAnnotation(.annotation)
        }
        if !visibleSummaries().contains(where: { $0.id == id }) {
            applyScope(.annotation(.all))
        }
        searchQuery = ""
        if current?.id != id { select(id) }
    }

    /// 右栏点引文：正文滚到锚点并选中该范围；锚点失效时只提示，不跳到错误位置。
    @discardableResult
    func jumpToAnnotation(id: String) -> Bool {
        // 当前原文可能刚敲了字还没落库：先存盘，按最新正文算位置。
        flushPendingSave()
        guard let annotation = try? repo.annotation(id: id),
              let anchor = annotation.annotationAnchor
        else {
            notify("找不到这条批注。", level: .warning)
            return false
        }
        guard let source = try? repo.note(id: anchor.sourceId) else {
            notify("原文已删除，无法回到原文。", level: .warning)
            return false
        }
        let authoritativeBody = isEditingClipSource(anchor.sourceId) ? clipDraftBody : source.body
        guard let range = anchor.resolvedRange(in: authoritativeBody) else {
            notify("引文在原文里找不到，这条批注待重新定位。", level: .warning)
            return false
        }
        jump(to: range, in: source, body: authoritativeBody)
        return true
    }

    /// 批注页「回到原文」：打开来源笔记并选中锚点。原文已删除时返回 false 并提示。
    @discardableResult
    func openAnnotationSource(id: String) -> Bool {
        jumpToAnnotation(id: id)
    }

    private func jump(to range: NSRange, in source: Note, body: String) {
        // 原文已经打开（含剪藏「编辑正文」态）时只下发选区跳转，不切模块 / 不重选笔记，
        // 免得 restoreSelectionForActiveModule 里的 select 结束编辑会话、丢掉未保存草稿。
        if current?.id != source.id {
            let module = Self.module(forNoteType: source.type)
            if nav.active != module {
                enterModuleForAnnotation(module)
            }
            if !visibleSummaries().contains(where: { $0.id == source.id }) {
                applyScope(Self.allScope(for: module))
            }
            if current?.id != source.id {
                select(source.id)
            }
        }
        annotationJump = EditorOutlineJump(
            source: body,
            location: range.location,
            length: range.length,
            movesCaret: true
        )
    }

    /// 批注转为普通笔记。标题不合规时保留原件并提示原因（Core 抛 `invalidTitle`）。
    @discardableResult
    func convertAnnotationToNote(id: String) -> Note? {
        convertAnnotationToNoteWithError(id: id).note
    }

    /// 与 `convertAnnotationToNote` 同一条路，另外把失败原因交给调用方（右栏弹错误说明）。
    @discardableResult
    func convertAnnotationToNoteWithError(id: String) -> (note: Note?, error: String?) {
        flushPendingSave()
        do {
            let converted = try repo.convertAnnotationToNote(id: id)
            loadAll()
            if current?.id == id { loadNote(id: id) }
            notify("已转为笔记《\(converted.title)》。", level: .success)
            return (converted, nil)
        } catch {
            notify(error.localizedDescription, level: .error)
            return (nil, error.localizedDescription)
        }
    }

    /// 删除一条批注：只删批注，不动原文。
    func deleteAnnotation(id: String) {
        flushPendingSave()
        do {
            try repo.deleteAnnotation(id: id)
            if selection == id {
                selection = nil
                current = nil
            }
            loadAll(selectFirst: nav.active == .annotation)
            notify("已删除批注。", level: .success)
        } catch {
            notify("删除批注失败：\(error.localizedDescription)", level: .error)
        }
    }
}

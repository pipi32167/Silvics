import Foundation
import GRDB

/// 批注的读写。批注是 `type = annotation` 的普通笔记，落 `annotations/<id>.md`。
///
/// 正文是批注自己的 Markdown，来源与选区锚点在类型段 `annotation:` 里；
/// 原文一个字节都不动。原文改名跟着 `sourceId`，原文删除后批注独立保留。
extension GRDBNoteRepository {

    enum AnnotationError: LocalizedError, Equatable {
        case emptyQuote
        case notFound(String)
        case notAnnotation(String)
        case titleTaken(String)
        case invalidTitle(title: String, reason: String)
        case sourceMissing(String)
        case invalidSelection(String)

        var errorDescription: String? {
            switch self {
            case .emptyQuote:
                return "批注缺少引文，没有保存"
            case .notFound(let id):
                return "找不到批注 \(id)"
            case .notAnnotation(let id):
                return "笔记 \(id) 不是批注"
            case .titleTaken(let title):
                return "已有同名笔记《\(title)》，请先改标题"
            case .invalidTitle(let title, let reason):
                return "标题《\(title)》不能转为笔记：\(reason)"
            case .sourceMissing(let id):
                return "找不到来源笔记 \(id)，无法关联"
            case .invalidSelection(let reason):
                return reason
            }
        }
    }

    // MARK: - 读

    func annotation(id: String) throws -> Note? {
        guard let note = try note(id: id), note.type == NoteTypes.annotationID else { return nil }
        return note
    }

    /// 全部批注，按更新时间倒序。批注模块的「全部」用。
    func annotations() throws -> [Note] {
        try db.reader.read { conn in
            try Note
                .filter(Column("type") == NoteTypes.annotationID)
                .order(Column("updatedAt").desc, Column("id"))
                .fetchAll(conn)
        }
    }

    /// 某篇原文的批注，按原文位置（`annotation.location`）升序。
    /// 没有位置（锚点不完整）的排最后；同位置按更新时间、再按 id，顺序稳定。
    func annotations(forSource sourceId: String) throws -> [Note] {
        guard !sourceId.isEmpty else { return [] }
        return try db.reader.read { conn in
            let notes = try Note.fetchAll(
                conn,
                sql: "SELECT * FROM note WHERE type = ? AND json_extract(meta, '$.sourceId') = ?",
                arguments: [NoteTypes.annotationID, sourceId]
            )
            return notes.sorted { a, b in
                let left = a.annotationAnchor?.location ?? Int.max
                let right = b.annotationAnchor?.location ?? Int.max
                if left != right { return left < right }
                if a.updatedAt != b.updatedAt { return a.updatedAt < b.updatedAt }
                return a.id < b.id
            }
        }
    }

    /// 批注指向的原文。原文已删除时返回 nil（批注独立保留，不级联删）。
    func annotationSource(id: String) throws -> Note? {
        guard let annotation = try annotation(id: id),
              let anchor = annotation.annotationAnchor,
              !anchor.sourceId.isEmpty
        else { return nil }
        return try note(id: anchor.sourceId)
    }

    // MARK: - 写

    /// 新建一条批注。
    ///
    /// 标题不传时走 `AnnotationTitle.finalize`（正文首句 → 重名追加来源标题 → 序号），
    /// 定下就不再随正文编辑变化。`sourceTitle` 为空时从原文当前标题补上。
    /// 正文可以为空（纯高亮，只存引文）。
    @discardableResult
    func createAnnotation(
        anchor: AnnotationAnchor,
        body: String = "",
        title: String? = nil,
        id: String? = nil
    ) throws -> Note {
        guard !anchor.quote.isEmpty else { throw AnnotationError.emptyQuote }
        var resolved = anchor
        if resolved.sourceTitle.isEmpty, !resolved.sourceId.isEmpty,
           let source = try note(id: resolved.sourceId) {
            resolved.sourceTitle = source.title
        }

        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle: String
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = TextNormalizer.key(finalTitle)
            if try titleTaken(key, excluding: id ?? "") {
                throw AnnotationError.titleTaken(finalTitle)
            }
        } else {
            finalTitle = AnnotationTitle.finalize(
                body: trimmedBody,
                quote: resolved.quote,
                source: resolved.sourceTitle,
                isTaken: { [repo = self] key in (try? repo.titleTaken(key, excluding: "")) ?? false }
            )
        }

        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var note = Note(
            id: id ?? Note.makeId(),
            title: finalTitle,
            titleKey: TextNormalizer.key(finalTitle),
            body: trimmedBody,
            status: .seedling,
            createdAt: now,
            updatedAt: now,
            bodyHash: TextNormalizer.bodyHash(trimmedBody),
            type: NoteTypes.annotationID,
            meta: "{}",
            extra: "{}",
            tags: "[]"
        )
        note.setMetaFields(resolved.metaFields)
        return try save(note)
    }

    /// 改批注正文（可同时手改标题）。
    ///
    /// **不自动改标题**：标题创建时定下，正文怎么改都不跟着变，要改得显式传 `title`。
    /// 正文传空串表示退回纯高亮（只留引文）。
    @discardableResult
    func updateAnnotation(id: String, body: String, title: String? = nil) throws -> Note {
        guard var note = try annotation(id: id) else {
            throw AnnotationError.notFound(id)
        }
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        note.body = trimmedBody
        note.bodyHash = TextNormalizer.bodyHash(trimmedBody)
        if let title {
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTitle.isEmpty else {
                throw AnnotationError.invalidTitle(title: title, reason: "标题不能为空")
            }
            note.title = trimmedTitle
        }
        return try save(note)
    }

    /// 失锚后把同一条批注重新绑定到原文的新选区（同一 id）。
    ///
    /// 只按键合并 `annotation:` 段里的锚点字段（保留未来版本写的未知键），正文、标题、
    /// 标签与双链一个字节都不动。选区必须还在原位，且引文能被上下文唯一确定；
    /// 歧义、选区失效或原文已删直接抛错，不静默错挂。
    ///
    /// `sourceBody` 是调用方手里的最新来源正文（例如剪藏「编辑正文」态还没落库的草稿；
    /// 空串也算有效草稿）。不传时按库里的来源正文校验。仓库这一层同样按这份正文复验，
    /// 不只依赖调用方前置检查。
    @discardableResult
    func relocateAnnotation(
        id: String,
        anchor: AnnotationAnchor,
        sourceBody: String? = nil
    ) throws -> Note {
        guard var existing = try annotation(id: id) else {
            throw AnnotationError.notFound(id)
        }
        guard !anchor.quote.isEmpty else { throw AnnotationError.emptyQuote }
        guard let source = try note(id: anchor.sourceId) else {
            throw AnnotationError.sourceMissing(anchor.sourceId)
        }
        let authoritativeBody = sourceBody ?? source.body
        if let issue = AnnotationRelocation.verifyRelocation(anchor: anchor, in: authoritativeBody) {
            throw AnnotationError.invalidSelection(issue.message)
        }
        var resolved = anchor
        resolved.sourceTitle = source.title
        var changes: [String: String?] = [:]
        for (key, value) in resolved.metaFields {
            changes[key] = value
        }
        existing.mergeMetaFields(changes)
        return try save(existing)
    }

    /// 删除一条批注：先删库，再删 vault 文件。
    ///
    /// 文件删除走 `VaultSync.removeFromVault(id:)`，与普通笔记的删除同一条路径：
    /// 逐个类型目录找同名文件删掉，并清掉 `.base` 快照。
    func deleteAnnotation(id: String) throws {
        guard let existing = try note(id: id) else {
            throw AnnotationError.notFound(id)
        }
        guard existing.type == NoteTypes.annotationID else {
            throw AnnotationError.notAnnotation(id)
        }
        try delete(id: id)
        var settings = SyncSettings()
        settings.vaultPath = vaultURL.path
        try? VaultSync(repo: self, settings: settings).removeFromVault(id: id)
    }

    // MARK: - 批注转笔记

    /// 批注转为普通笔记。
    ///
    /// 保留 id、正文、双链、标签（标签在正文里，跟着正文走）与出处：`annotation:` 段
    /// 原样留在文件里 —— 类型变成 `note` 后它按未知段保留，round-trip 不丢。
    /// 文件从 `annotations/<id>.md` 移到 `notes/<id>.md`，旧目录那份由保存链路留档进 `.trash/`。
    ///
    /// 规则（与普通笔记的标题校验对齐）：
    /// - 标题必须过 `TextNormalizer.validateTitle`；不合规直接报错，不自动改标题；
    /// - 标题不能被别的 id 占用；
    /// - 转换后按普通笔记进「全部」、进提及、跑提及扫描。
    @discardableResult
    func convertAnnotationToNote(id: String) throws -> Note {
        guard let existing = try note(id: id) else {
            throw AnnotationError.notFound(id)
        }
        guard existing.type == NoteTypes.annotationID else {
            throw AnnotationError.notAnnotation(id)
        }
        if let reason = TextNormalizer.validateTitle(existing.title) {
            throw AnnotationError.invalidTitle(title: existing.title, reason: reason)
        }
        if try titleTaken(TextNormalizer.key(existing.title), excluding: id) {
            throw AnnotationError.titleTaken(existing.title)
        }

        var converted = existing
        converted.type = NoteTypes.noteID
        // 普通笔记没有 `annotation:` 命名空间；不清掉 meta，出处会变成 `note:` 段。
        let fields = converted.metaFields
        if !fields.isEmpty {
            var extra = converted.frontmatterExtra
            extra.sections[AnnotationFields.namespace] = fields
            converted.setFrontmatterExtra(extra)
            converted.setMetaFields([:])
        }
        return try save(converted)
    }

    // MARK: - 原文改名

    /// 原文改名后，把指向它的批注里缓存的 `sourceTitle` 跟着改；`sourceId` 不变。
    ///
    /// 只动 `annotation.sourceTitle` 与这条批注的全文索引，不改 `updatedAt`、不动正文。
    /// 返回被改动的批注 id，调用方负责把文件写回 vault。
    static func refreshAnnotationSourceTitle(
        sourceId: String,
        newTitle: String,
        in conn: Database
    ) throws -> [String] {
        let rows = try Note.fetchAll(
            conn,
            sql: "SELECT * FROM note WHERE type = ? AND json_extract(meta, '$.sourceId') = ?",
            arguments: [NoteTypes.annotationID, sourceId]
        )
        var changed: [String] = []
        for var annotation in rows
        where annotation.metaFields[AnnotationFields.sourceTitle] != newTitle {
            annotation.mergeMetaFields([AnnotationFields.sourceTitle: newTitle])
            try annotation.save(conn)
            try updateFTS(note: annotation, in: conn)
            changed.append(annotation.id)
        }
        return changed
    }
}

import Foundation
import GRDB

/// 笔记仓库。界面只依赖这个协议，P7 换成云端实现时不改界面。
protocol NoteRepository {
    func summaries() throws -> [NoteSummary]
    func note(id: String) throws -> Note?
    func create(title: String) throws -> Note
    func save(_ note: Note) throws -> Note
    func delete(id: String) throws
    func backlinks(to noteId: String) throws -> [Backlink]
    func outgoing(from noteId: String) throws -> [NoteLink]
    func completionItems(query: String, limit: Int) throws -> [CompletionItem]
    func noteExists(titleKey: String) throws -> Bool

    // vault 导出与恢复。备份、同步共用。
    func deviceId() throws -> String
    func vaultNotes() throws -> [VaultFormat.Note]
    @discardableResult
    func importVaultNotes(_ incoming: [VaultFormat.Note]) throws -> VaultImportReport
    func orphanCount() throws -> Int
    func recentTitles(limit: Int) throws -> [String]

    // 提及（L2）
    func mentions(in noteId: String) throws -> [MentionOccurrence]
    func mentionGroups() throws -> [MentionGroup]
    func dismissMention(id: Int64) throws
    func convertMentions(occurrenceIds: [Int64]) throws -> [NoteConversion]
    /// 只算不改，给 diff 预览用。
    func previewMentionConversion(occurrenceIds: [Int64]) throws -> [NoteConversion]
    func restoreBodies(_ bodies: [String: String]) throws

    // 别名与改名
    func aliases(noteId: String) throws -> [String]
    func addAlias(noteId: String, name: String) throws -> String?
    func removeAlias(noteId: String, name: String) throws -> Bool
    func renameImpact(noteId: String, newTitle: String) throws -> [RenameImpact]
    func rename(noteId: String, newTitle: String) throws -> Int

    // 标签与列表
    func allTags(types: [String]) throws -> [TagCount]
    func summaries(tagged name: String, types: [String]) throws -> [NoteSummary]
    func orphans() throws -> [NoteSummary]
    func quickOpen(query: String, limit: Int) throws -> [QuickOpenItem]
    /// 全文搜索（FTS，短查询退回 LIKE）。摘要带命中处的上下文。
    func search(_ query: String, limit: Int, includeJournal: Bool) throws -> [NoteSummary]
}

/// GRDB 实现。
struct GRDBNoteRepository: NoteRepository {
    let db: AppDatabase
    /// vault 目录。保存先写它，库只是索引。
    var vaultURL: URL
    /// 日记是否参与未链接提及扫描。AppState 从设置灌入；保存链路把它带给 `MentionIndex`。
    /// 默认关，与 `NoteTypes.journal.scanMentions` 一致。
    var journalScanMentions: Bool = false

    /// `vaultURL` 不传时取同步设置里的目录（默认 `~/Documents/Silvics Vault`）。
    /// **测试必须传临时目录**，否则会往用户文档目录写东西；测试进程没传时兜底到
    /// `TestEnvironment` 的临时 vault。
    init(db: AppDatabase, vaultURL: URL? = nil) {
        self.db = db
        #if DEBUG
        // 测试进程：没显式传目录时也不能落用户的真实 vault（issue #70）。
        self.vaultURL = vaultURL ?? TestEnvironment.vaultURL() ?? SyncSettings.load().vaultURL
        #else
        self.vaultURL = vaultURL ?? SyncSettings.load().vaultURL
        #endif
    }

    // MARK: - 读

    func summaries() throws -> [NoteSummary] {
        try db.reader.read { conn in
            let notes = try Note
                .order(Note.Columns.updatedAt.desc)
                .fetchAll(conn)

            // 出边计数
            var outgoing: [String: Int] = [:]
            let outRows = try Row.fetchAll(conn, sql: "SELECT fromId, COUNT(*) AS n FROM link GROUP BY fromId")
            for row in outRows { outgoing[row["fromId"]] = row["n"] }

            // 入边计数
            var incoming: [String: Int] = [:]
            let inRows = try Row.fetchAll(conn, sql: """
                SELECT toId, COUNT(*) AS n FROM link WHERE toId IS NOT NULL GROUP BY toId
                """)
            for row in inRows { incoming[row["toId"]] = row["n"] }

            return notes.map { note in
                NoteSummary(
                    id: note.id,
                    title: note.title,
                    status: note.status,
                    backlinkCount: incoming[note.id] ?? 0,
                    outgoingCount: outgoing[note.id] ?? 0,
                    snippet: Self.snippet(of: note.body),
                    updatedAt: note.updatedAt,
                    type: note.type
                )
            }
        }
    }

    func note(id: String) throws -> Note? {
        try db.reader.read { conn in
            try Note.fetchOne(conn, key: id)
        }
    }

    func orphanCount() throws -> Int {
        let types = NoteTypes.all.values.filter(\.countsAsOrphan).map(\.id).sorted()
        return try db.reader.read { conn in
            // 是否算孤儿由描述符决定：日记与剪藏都不算。
            try Int.fetchOne(conn, sql: """
                SELECT COUNT(*) FROM note n
                WHERE n.type IN (\(Self.typePlaceholders(count: types.count)))
                  AND NOT EXISTS (SELECT 1 FROM link l WHERE l.toId = n.id)
                  AND NOT EXISTS (SELECT 1 FROM link l WHERE l.fromId = n.id)
                """, arguments: StatementArguments(types)) ?? 0
        }
    }

    func noteExists(titleKey: String) throws -> Bool {
        try db.reader.read { conn in
            try Bool.fetchOne(conn, sql: "SELECT EXISTS(SELECT 1 FROM note WHERE titleKey = ?)", arguments: [titleKey]) ?? false
        }
    }

    func recentTitles(limit: Int) throws -> [String] {
        try db.reader.read { conn in
            try String.fetchAll(conn, sql: "SELECT title FROM note ORDER BY updatedAt DESC LIMIT ?", arguments: [limit])
        }
    }

    /// 反向链接：谁引用了我。带原文上下文片段。
    func backlinks(to noteId: String) throws -> [Backlink] {
        try db.reader.read { conn in
            let rows = try Row.fetchAll(conn, sql: """
                SELECT l.fromId AS fromId, l.location AS location, l.length AS length,
                       l.status AS status, n.title AS title, n.body AS body
                FROM link l JOIN note n ON n.id = l.fromId
                WHERE l.toId = ?
                ORDER BY n.updatedAt DESC
                """, arguments: [noteId])

            var seen = Set<String>()
            var result: [Backlink] = []
            for row in rows {
                let sourceId: String = row["fromId"]
                guard !seen.contains(sourceId) else { continue }
                seen.insert(sourceId)
                let body: String = row["body"]
                let location: Int = row["location"]
                let length: Int = row["length"]
                result.append(Backlink(
                    sourceId: sourceId,
                    sourceTitle: row["title"],
                    snippet: Self.contextSnippet(in: body, location: location, length: length),
                    isDangling: false
                ))
            }
            return result
        }
    }

    /// 悬空引用：指向的标题还不存在。
    func danglingTargets() throws -> [String] {
        try db.reader.read { conn in
            try String.fetchAll(conn, sql: """
                SELECT DISTINCT rawTarget FROM link WHERE status = 'dangling' ORDER BY rawTarget
                """)
        }
    }

    func outgoing(from noteId: String) throws -> [NoteLink] {
        try db.reader.read { conn in
            try NoteLink
                .filter(NoteLink.Columns.fromId == noteId)
                .order(Column("location"))
                .fetchAll(conn)
        }
    }

    // MARK: - 补全

    func completionItems(query: String, limit: Int = 8) throws -> [CompletionItem] {
        let key = TextNormalizer.key(query)
        return try db.reader.read { conn in
            var items: [CompletionItem] = []

            // 已有完全同名的不给「新建」项。
            let exactExists = try Bool.fetchOne(
                conn, sql: "SELECT EXISTS(SELECT 1 FROM note WHERE titleKey = ?)", arguments: [key]
            ) ?? false
            // 两条新建（笔记 / 待办）各占一格，命中项只能占剩下的位置（issue #92）。
            let createCount = !key.isEmpty && !exactExists ? 2 : 0

            if !key.isEmpty {
                let notes = try Note.fetchAll(conn, sql: """
                    SELECT * FROM note
                    WHERE titleKey LIKE ? ESCAPE '\\'
                    ORDER BY updatedAt DESC
                    LIMIT 40
                    """, arguments: ["%\(Self.likeEscaped(key))%"])

                // 只列能被 `[[ ]]` 指向的类型。日记不在此列，否则选了就是悬空。
                let linkable = notes.filter { $0.noteType.linkable }

                // 排序：概念笔记优先，其次前缀命中，再次被引用次数。
                let counts = try Self.backlinkCounts(conn)
                let sorted = linkable.sorted { a, b in
                    let aClip = a.noteType.id == NoteTypes.clipID
                    let bClip = b.noteType.id == NoteTypes.clipID
                    if aClip != bClip { return !aClip }
                    let aPrefix = a.titleKey.hasPrefix(key)
                    let bPrefix = b.titleKey.hasPrefix(key)
                    if aPrefix != bPrefix { return aPrefix }
                    return (counts[a.id] ?? 0) > (counts[b.id] ?? 0)
                }
                items = sorted.prefix(max(0, limit - createCount)).map {
                    CompletionItem(
                        id: $0.id,
                        title: $0.title,
                        status: $0.status,
                        backlinkCount: counts[$0.id] ?? 0,
                        createKind: nil,
                        type: $0.type
                    )
                }
            }

            if createCount == 2 {
                // 笔记与待办两条并列，固定这个顺序；待办行里由编辑器把待办那条提到前面。
                let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
                items.append(CompletionItem(
                    id: "create:note:\(query)",
                    title: title,
                    status: .seedling,
                    backlinkCount: 0,
                    createKind: .note
                ))
                items.append(CompletionItem(
                    id: "create:task:\(query)",
                    title: title,
                    status: .seedling,
                    backlinkCount: 0,
                    createKind: .task
                ))
            }
            return items
        }
    }

    private static func backlinkCounts(_ conn: Database) throws -> [String: Int] {
        var counts: [String: Int] = [:]
        let rows = try Row.fetchAll(conn, sql: """
            SELECT toId, COUNT(*) AS n FROM link WHERE toId IS NOT NULL GROUP BY toId
            """)
        for row in rows { counts[row["toId"]] = row["n"] }
        return counts
    }

    // MARK: - 写

    func create(title: String) throws -> Note {
        try create(title: title, type: NoteTypes.noteID)
    }

    /// 按指定类型新建。类型只决定 frontmatter 的 `type:` 与落盘目录。
    func create(title: String, type: String) throws -> Note {
        var note = Note.draft(title: title)
        note.type = type
        note = try save(note)
        return note
    }

    /// 保存：先写 vault 文件，再写库并重建该笔记的索引（link / FTS / 提及 / 标签）。
    @discardableResult
    func save(_ note: Note) throws -> Note {
        try saveDetailed(note).note
    }

    /// 与 `save` 相同，但把「有没有真的写文件」也带出来。幂等性要靠它断言。
    @discardableResult
    func saveDetailed(_ note: Note) throws -> NoteWriter.Outcome {
        try NoteWriter.save(note, repo: self)
    }

    /// 只写库与索引。文件已经落盘，这里失败由调用方标 `indexDirty`。
    func writeNoteRow(_ note: Note) throws {
        try db.writer.write { conn in
            try note.save(conn)
            try Self.reindexAll(note: note, in: conn, journalScanMentions: journalScanMentions)
        }
    }

    /// 这个标题键是不是被别的 id 占着。
    func titleTaken(_ titleKey: String, excluding id: String) throws -> Bool {
        try db.reader.read { conn in
            try Bool.fetchOne(
                conn,
                sql: "SELECT EXISTS(SELECT 1 FROM note WHERE titleKey = ? AND id <> ?)",
                arguments: [titleKey, id]
            ) ?? false
        }
    }

    /// `LIKE` 的特殊字符转义。不转义会让 `%` 与 `_` 变成通配符。
    static func likeEscaped(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    /// 正文索引全量重算：引用、引用解析、全文索引、提及。
    static func reindexAll(note: Note, in conn: Database, journalScanMentions: Bool = false) throws {
        try Self.reindex(note: note, in: conn)
        try Self.resolveAllLinks(in: conn)
        try Self.updateFTS(note: note, in: conn)
        let scanner = try MentionIndex.scanner(in: conn)
        try MentionIndex.reindex(note: note, scanner: scanner, in: conn, journalScanMentions: journalScanMentions)
        try TagIndex.reindex(note: note, in: conn)
    }

    func delete(id: String) throws {
        try db.writer.write { conn in
            _ = try Note.deleteOne(conn, key: id)
            try conn.execute(sql: "DELETE FROM note_fts WHERE rowid = (SELECT rowid FROM note WHERE id = ?)", arguments: [id])
            // 删掉的笔记可能被别人引用：旧边要退回悬空，否则界面上仍是实线。
            try Self.resolveAllLinks(in: conn)
        }
    }

    // MARK: - 索引

    /// 在当前库内把「标题或别名」映射到笔记 id。引用解析与提及扫描共用。
    ///
    /// `linkable = false` 的类型（日记）不进表：指向它的 `[[ ]]` 保持悬空。
    static func linkTargets(in db: Database) throws -> [String: String] {
        try linkTargetRecords(in: db).mapValues(\.id)
    }

    /// 与 `linkTargets` 同一张表，多带类型。任务行要知道目标是不是 `type = task`。
    ///
    /// 只有一份查询：两边共用「note 表 + alias 表」的口径，改一处两边同步。
    static func linkTargetRecords(in db: Database) throws -> [String: LinkTargetRecord] {
        var byKey: [String: LinkTargetRecord] = [:]
        var typeById: [String: String] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT id, titleKey, type FROM note") {
            let id: String = row["id"]
            let type: String = row["type"] ?? NoteTypes.noteID
            typeById[id] = type
            guard NoteTypes.descriptor(for: type).linkable else { continue }
            byKey[row["titleKey"]] = LinkTargetRecord(id: id, type: type)
        }
        for row in try Row.fetchAll(db, sql: "SELECT noteId, nameKey FROM alias") {
            let noteId: String = row["noteId"]
            byKey[row["nameKey"]] = LinkTargetRecord(
                id: noteId,
                type: typeById[noteId] ?? NoteTypes.noteID
            )
        }
        return byKey
    }

    /// 从正文重解析引用边。正文是唯一真相。
    static func reindex(note: Note, in db: Database) throws {
        try db.execute(sql: "DELETE FROM link WHERE fromId = ?", arguments: [note.id])

        // 单向引用：剪藏的正文不解析 `[[ ]]`，不产出边。
        guard note.noteType.emitsLinks else { return }

        let links = WikiScanner.scan(note.body)
        guard !links.isEmpty else { return }

        // 标题键与别名键 → id 查表
        let idByKey = try linkTargets(in: db)

        for link in links {
            let targetKey = TextNormalizer.key(link.target)
            let toId = idByKey[targetKey]
            let nsRange = link.nsRange(in: note.body)
            var row = NoteLink(
                id: nil,
                fromId: note.id,
                toId: toId,
                rawTarget: link.target,
                displayText: link.display ?? link.target,
                anchor: link.anchor,
                location: nsRange.location,
                length: nsRange.length,
                status: toId == nil ? .dangling : .resolved
            )
            try row.insert(db)
        }
    }

    /// 把 link 表的 toId 与 status 按当前标题表重算一遍。
    ///
    /// 必须做的事：先写的 `[[尚未存在的概念]]` 会留成悬空边。
    /// 目标笔记后来建出来时，只有重算才能把边接上。
    /// 标题改名时同理，旧边要退回悬空。
    /// 别名表也要参与解析，否则 `[[别名]]` 在下次全库重算后会被错改成悬空。
    static func resolveAllLinks(in db: Database) throws {
        let idByKey = try linkTargets(in: db)
        for row in try Row.fetchAll(db, sql: "SELECT id, rawTarget, toId, status FROM link") {
            let linkId: Int64 = row["id"]
            let rawTarget: String = row["rawTarget"]
            let existingToId: String? = row["toId"]
            let existingStatus: String = row["status"]

            let resolvedId = idByKey[TextNormalizer.key(rawTarget)]
            let status = resolvedId == nil ? "dangling" : "resolved"

            if existingToId == resolvedId && existingStatus == status { continue }
            try db.execute(
                sql: "UPDATE link SET toId = ?, status = ? WHERE id = ?",
                arguments: [resolvedId, status, linkId]
            )
        }
    }

    /// 全库重建索引。标题改名后调用。
    func rebuildAllIndexes() throws {
        try db.writer.write { conn in
            let notes = try Note.fetchAll(conn)
            try conn.execute(sql: "DELETE FROM link")
            for note in notes {
                try Self.reindex(note: note, in: conn)
            }
            try Self.resolveAllLinks(in: conn)
            try MentionIndex.rebuildAll(in: conn, journalScanMentions: journalScanMentions)
            try TagIndex.rebuildAll(in: conn)
        }
    }

    static func updateFTS(note: Note, in db: Database) throws {
        let rowid = try Int64.fetchOne(db, sql: "SELECT rowid FROM note WHERE id = ?", arguments: [note.id])
        guard let rowid else { return }
        try db.execute(sql: "DELETE FROM note_fts WHERE rowid = ?", arguments: [rowid])
        // 不在正文里但要能搜到的字段：类型段里标为可搜索的键（剪藏摘要、批注引文与来源标题）
        // 与元数据标签（剪藏），补进全文索引，否则按它们搜不到。
        var indexedBody = note.body
        let meta = note.metaFields
        var extras: [String] = []
        for key in note.noteType.searchableMetaFields {
            if let value = meta[key], !value.isEmpty { extras.append(value) }
        }
        if !note.noteType.tagsInBody {
            extras.append(contentsOf: note.tagNames)
        }
        if !extras.isEmpty { indexedBody += "\n" + extras.joined(separator: "\n") }
        try db.execute(
            sql: "INSERT INTO note_fts(rowid, title, body) VALUES (?, ?, ?)",
            arguments: [rowid, note.title, indexedBody]
        )
    }

    // MARK: - 搜索

    /// 按类型集合搜索。每个模块只查自己的类型，不会串。
    func search(_ query: String, types: Set<String>, limit: Int = 50) throws -> [NoteSummary] {
        try searchHits(query, types: types, limit: limit).map(\.summary)
    }

    /// 全文搜索并标出命中字段。标题、正文、批注的引文与来源标题、元数据标签都能命中。
    ///
    /// - 查询少于 3 个字时 trigram 分词器用不了，退回 `LIKE`；`LIKE` 路径覆盖同样的字段
    ///   （标题、正文、`annotation.quote`、`annotation.sourceTitle`、`tags`）。
    /// - 纯高亮（批注正文为空）默认不进搜索结果，`includingPureHighlights: true` 时包含。
    /// - 空查询是取该类型的列表，不排纯高亮，`matchedFields` 为空。
    func searchHits(
        _ query: String,
        types: Set<String>,
        limit: Int = 50,
        includingPureHighlights: Bool = false
    ) throws -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let types = types.sorted()
        guard !types.isEmpty else { return [] }
        guard !q.isEmpty else {
            return try summaries()
                .filter { types.contains($0.type) }
                .map { SearchHit(summary: $0, matchedFields: [], quote: nil, sourceId: nil, sourceTitle: nil) }
        }
        let typeFilter = "AND n.type IN (\(Self.typePlaceholders(count: types.count)))"
        // 正文为空就不进搜索的类型（批注的纯高亮）默认挡掉。规则读描述符，不写类型名。
        let hiddenEmptyTypes = includingPureHighlights
            ? []
            : types.filter { !NoteTypes.descriptor(for: $0).searchableWhenBodyEmpty }
        let emptyBodyFilter = hiddenEmptyTypes.isEmpty
            ? ""
            : "AND NOT (n.type IN (\(Self.typePlaceholders(count: hiddenEmptyTypes.count))) AND trim(n.body) = '')"
        return try db.reader.read { conn in
            // trigram 分词器要求查询串至少 3 个字符；短查询退回 LIKE。
            let rows: [Row]
            if q.count >= 3 {
                var arguments: [any DatabaseValueConvertible] = [Self.ftsQuery(q)]
                arguments.append(contentsOf: types)
                arguments.append(contentsOf: hiddenEmptyTypes)
                arguments.append(limit)
                rows = try Row.fetchAll(conn, sql: """
                    SELECT n.id AS id, n.title AS title, n.status AS status, n.body AS body,
                           n.meta AS meta, n.tags AS tags, n.updatedAt AS updatedAt, n.type AS type
                    FROM note_fts f JOIN note n ON n.rowid = f.rowid
                    WHERE note_fts MATCH ? \(typeFilter) \(emptyBodyFilter)
                    ORDER BY n.updatedAt DESC LIMIT ?
                    """, arguments: StatementArguments(arguments))
            } else {
                let pattern = "%\(Self.likeEscaped(q))%"
                var arguments: [any DatabaseValueConvertible] = [pattern, pattern, pattern, pattern, pattern]
                arguments.append(contentsOf: types)
                arguments.append(contentsOf: hiddenEmptyTypes)
                arguments.append(limit)
                rows = try Row.fetchAll(conn, sql: """
                    SELECT n.id AS id, n.title AS title, n.status AS status, n.body AS body,
                           n.meta AS meta, n.tags AS tags, n.updatedAt AS updatedAt, n.type AS type
                    FROM note n
                    WHERE (n.title LIKE ? ESCAPE '\\'
                        OR n.body LIKE ? ESCAPE '\\'
                        OR n.tags LIKE ? ESCAPE '\\'
                        OR json_extract(n.meta, '$.quote') LIKE ? ESCAPE '\\'
                        OR json_extract(n.meta, '$.sourceTitle') LIKE ? ESCAPE '\\')
                      \(typeFilter) \(emptyBodyFilter)
                    ORDER BY n.updatedAt DESC LIMIT ?
                    """, arguments: StatementArguments(arguments))
            }
            let counts = try Self.backlinkCounts(conn)
            return rows.map { row in
                Self.searchHit(row: row, query: q, backlinkCounts: counts)
            }
        }
    }

    /// 一行搜索结果 → `SearchHit`。命中字段按真实内容判定：
    /// 标题 → 引文 → 来源标题 → 正文（含剪藏摘要与标签）；一个都对不上时归到正文。
    static func searchHit(
        row: Row,
        query: String,
        backlinkCounts counts: [String: Int]
    ) -> SearchHit {
        let id: String = row["id"]
        let title: String = row["title"]
        let body: String = row["body"]
        let meta = Note.metaFields(fromJSON: row["meta"] ?? "{}")
        let quote = meta[AnnotationFields.quote] ?? ""
        let sourceId = meta[AnnotationFields.sourceId] ?? ""
        let sourceTitle = meta[AnnotationFields.sourceTitle] ?? ""

        let titleHit = title.localizedCaseInsensitiveContains(query)
        let bodyHit = body.localizedCaseInsensitiveContains(query)
        let quoteHit = !quote.isEmpty && quote.localizedCaseInsensitiveContains(query)
        let sourceHit = !sourceTitle.isEmpty && sourceTitle.localizedCaseInsensitiveContains(query)
        let tagNames = Self.decodedTags(row["tags"] ?? "[]")
        let tagsHit = !tagNames.isEmpty && tagNames.contains { $0.localizedCaseInsensitiveContains(query) }

        var fields: [SearchHitField] = []
        if titleHit { fields.append(.title) }
        if quoteHit { fields.append(.quote) }
        if sourceHit { fields.append(.sourceTitle) }
        if bodyHit || tagsHit { fields.append(.body) }
        if fields.isEmpty { fields = [.body] }

        // 正文没命中时，摘要取真正命中字段周围的上下文，不能一律从正文开头截。
        var snippetBase = body
        if !bodyHit {
            if quoteHit {
                snippetBase = quote
            } else if sourceHit {
                snippetBase = sourceTitle
            } else if tagsHit {
                snippetBase = tagNames.map { "#\($0)" }.joined(separator: " ")
            } else if body.isEmpty {
                snippetBase = quote
            }
        }
        let snippet = Self.snippet(around: query, in: snippetBase)

        let summary = NoteSummary(
            id: id,
            title: title,
            status: NoteStatus(rawValue: row["status"] ?? "") ?? .seedling,
            backlinkCount: counts[id] ?? 0,
            outgoingCount: 0,
            snippet: snippet,
            updatedAt: row["updatedAt"],
            type: row["type"] ?? NoteTypes.noteID
        )
        return SearchHit(
            summary: summary,
            matchedFields: fields,
            quote: quote.isEmpty ? nil : quote,
            sourceId: sourceId.isEmpty ? nil : sourceId,
            sourceTitle: sourceTitle.isEmpty ? nil : sourceTitle
        )
    }

    /// 旧签名：只分「含不含日记」。等导航改造收尾时删掉。
    func search(_ query: String, limit: Int = 50, includeJournal: Bool = false) throws -> [NoteSummary] {
        try search(query, types: Set(searchTypes(includeJournal: includeJournal)), limit: limit)
    }

    /// 搜索范围对应的类型。主列表类型与批注默认包含；日记可选。
    func searchTypes(includeJournal: Bool) -> [String] {
        NoteTypes.all.values
            .filter {
                $0.inGlobalSearch || (includeJournal && $0.id == NoteTypes.journalID)
            }
            .map(\.id)
            .sorted()
    }

    /// trigram 分词器的 MATCH 串。整体加双引号当短语，避免特殊字符干扰。
    static func ftsQuery(_ raw: String) -> String {
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    // MARK: - 文本工具

    /// 列表用摘要：正文首段，剥掉标记。
    static func snippet(of body: String, limit: Int = 70) -> String {
        cleaned(body, limit: limit)
    }

    /// 标签 JSON 列解码。解析失败返回空数组，不抛错。
    static func decodedTags(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return decoded
    }

    /// 搜索摘要：以命中处为中心取一段。
    ///
    /// 关键词完整保留（长关键词不能被摘要上限切掉）；命中在正文末尾、正文里有 Markdown 记号
    /// 也按命中处取上下文，而不是截正文开头。
    static func snippet(around query: String, in body: String, limit: Int = 90) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return cleaned(body, limit: limit) }
        let ns = body as NSString
        let found = ns.range(of: trimmed, options: [.caseInsensitive])
        guard found.location != NSNotFound else { return cleaned(body, limit: limit) }

        let contextWindow = max(80, limit)
        let rawStart = max(0, found.location - contextWindow)
        let rawEnd = min(ns.length, NSMaxRange(found) + contextWindow)
        let rawPiece = ns.substring(with: NSRange(location: rawStart, length: rawEnd - rawStart))

        // 先在去掉 Markdown 记号的窗口里找；记号把关键词改坏了就退回压空白的原文窗口。
        let cleanedPiece = cleaned(rawPiece, limit: max(rawPiece.count, limit))
        var text = cleanedPiece
        var textNS = text as NSString
        var match = textNS.range(of: trimmed, options: [.caseInsensitive])
        if match.location == NSNotFound {
            text = rawPiece.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            textNS = text as NSString
            match = textNS.range(of: trimmed, options: [.caseInsensitive])
        }
        guard match.location != NSNotFound else { return cleaned(body, limit: limit) }

        let slice = Self.slice(around: match, in: textNS, limit: limit)
        var result = slice.text
        if rawStart > 0 || slice.start > 0 { result = "…" + result }
        if rawEnd < ns.length || slice.end < textNS.length { result += "…" }
        return result
    }

    /// 截取命中词周围的窗口。先把关键词完整放下，再尽量在前后各留一些上下文。
    private static func slice(
        around match: NSRange,
        in ns: NSString,
        limit: Int
    ) -> (text: String, start: Int, end: Int) {
        let matchLength = match.length
        let target = max(limit, matchLength + 2)
        let availableBefore = min(28, match.location)
        let before = min(availableBefore, max(0, target - matchLength - 1))
        let after = max(0, target - before - matchLength)
        let start = match.location - before
        let end = min(ns.length, NSMaxRange(match) + after)
        let text = ns.substring(with: NSRange(location: start, length: end - start))
        return (text, start, end)
    }

    /// 剥掉 Markdown 标记并压缩空白。
    static func cleaned(_ raw: String, limit: Int) -> String {
        var ns = raw as NSString
        for link in WikiScanner.scan(raw).reversed() {
            let range = NSRange(link.range, in: raw)
            guard range.location + range.length <= ns.length else { continue }
            ns = ns.replacingCharacters(in: range, with: link.display ?? link.target) as NSString
        }
        var text = ns as String

        let patterns = [
            #"(?m)^#{1,6}\s+"#,
            #"(?m)^>\s?"#,
            #"(?m)^[-*+]\s+"#,
            #"(?m)^\d+\.\s+"#,
            #"\*\*([^*]+)\*\*"#,
            #"`([^`]+)`"#,
            #"(?m)^---+$"#,
        ]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = re.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }

        return text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .prefix(limit)
            .description
    }

    /// 引用命中处的上下文片段。
    static func contextSnippet(in body: String, location: Int, length: Int, radius: Int = 24) -> String {
        let ns = body as NSString
        guard location >= 0, location + length <= ns.length else { return "" }
        let start = max(0, location - radius)
        let end = min(ns.length, location + length + radius)
        var piece = ns.substring(with: NSRange(location: start, length: end - start))
        piece = piece.replacingOccurrences(of: "\n", with: " ")
        piece = piece.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return (start > 0 ? "…" : "") + piece + (end < ns.length ? "…" : "")
    }
}

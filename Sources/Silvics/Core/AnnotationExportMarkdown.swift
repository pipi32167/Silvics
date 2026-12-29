import Foundation

/// 按来源汇总导出批注为 Markdown（issue #121 / R06）。
enum AnnotationExportError: LocalizedError, Equatable {
    case destinationExists(String)

    var errorDescription: String? {
        switch self {
        case .destinationExists(let path):
            return "目标文件已存在，没有覆盖：\(path)"
        }
    }
}

/// 纯文本格式与写入规则：只读批注笔记，不改库、不改 vault、不动原文。
enum AnnotationExport {
    static let defaultFileName = "批注汇总.md"

    private struct Group {
        var sourceId: String
        var sourceTitle: String
        var sourceDeleted: Bool
        var notes: [Note]
    }

    /// 纯文本汇总：按来源分组，保留纯高亮、长引文、多行正文与已删来源的标记。
    ///
    /// - Parameters:
    ///   - annotations: 全部批注笔记（只取 `type = annotation` 的）。
    ///   - existingSources: 现存原文的 id → 当前标题；缺失且有 `sourceId` 的按「原文已删除」处理。
    static func markdown(annotations: [Note], existingSources: [String: String]) -> String {
        let notes = annotations.filter { $0.type == NoteTypes.annotationID }
        let groups = grouped(notes, existingSources: existingSources)
        guard !groups.isEmpty else { return "# 批注汇总\n\n（还没有批注）\n" }

        var lines: [String] = ["# 批注汇总", ""]
        for group in groups {
            let title = group.sourceTitle.isEmpty ? "未记录来源" : group.sourceTitle
            lines.append("## \(title)\(group.sourceDeleted ? "（原文已删除）" : "")")
            lines.append("")
            for (index, note) in group.notes.enumerated() {
                lines.append("### \(index + 1). \(note.title)")
                lines.append("")
                let quote = note.annotationAnchor?.quote
                    ?? note.metaFields[AnnotationFields.quote]
                    ?? ""
                if !quote.isEmpty {
                    lines.append(contentsOf: blockquote(quote))
                    lines.append("")
                }
                if note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lines.append("（纯高亮，无批注正文）")
                } else {
                    lines.append(note.body)
                }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    /// 写文件。默认拒绝覆盖已有文件；系统保存面板确认过的覆盖由调用方显式传 `overwrite: true`。
    @discardableResult
    static func write(_ markdown: String, to url: URL, overwrite: Bool = false) throws -> URL {
        if !overwrite, FileManager.default.fileExists(atPath: url.path) {
            throw AnnotationExportError.destinationExists(url.path)
        }
        try Data(markdown.utf8).write(to: url, options: .atomic)
        return url
    }

    private static func grouped(_ annotations: [Note], existingSources: [String: String]) -> [Group] {
        let bySource = Dictionary(grouping: annotations) { note in
            note.annotationAnchor?.sourceId ?? ""
        }
        return bySource.map { sourceId, rows in
            let cachedTitle = rows.compactMap { note -> String? in
                let title = note.annotationAnchor?.sourceTitle
                    ?? note.metaFields[AnnotationFields.sourceTitle]
                    ?? ""
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }.first ?? ""
            let existingTitle = existingSources[sourceId]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sourceDeleted = !sourceId.isEmpty && existingTitle == nil
            let title = (existingTitle?.isEmpty == false ? existingTitle! : cachedTitle)
            let sorted = rows.sorted { a, b in
                let left = a.annotationAnchor?.location ?? Int.max
                let right = b.annotationAnchor?.location ?? Int.max
                if left != right { return left < right }
                return a.id < b.id
            }
            return Group(
                sourceId: sourceId,
                sourceTitle: title,
                sourceDeleted: sourceDeleted,
                notes: sorted
            )
        }
        .sorted { a, b in
            let aEmpty = a.sourceTitle.isEmpty
            let bEmpty = b.sourceTitle.isEmpty
            if aEmpty != bEmpty { return !aEmpty }
            let order = a.sourceTitle.localizedStandardCompare(b.sourceTitle)
            if order != .orderedSame { return order == .orderedAscending }
            return a.sourceId < b.sourceId
        }
    }

    private static func blockquote(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.isEmpty ? ">" : "> \(line)"
        }
    }
}

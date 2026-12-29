import Foundation

/// 选区指纹（issue #121）：引文、上下文与 UTF-16 区间。
///
/// 同一篇原文里不同选区各自一份草稿；引文与上下文也进键，改过选区不会误恢复旧草稿。
struct AnnotationSelectionKey: Hashable, Codable, Equatable {
    var quote: String
    var prefix: String
    var suffix: String
    var location: Int
    var length: Int

    init(anchor: AnnotationAnchor) {
        quote = anchor.quote
        prefix = anchor.prefix
        suffix = anchor.suffix
        location = anchor.location
        length = anchor.length
    }
}

/// 草稿归谁：新选区或已有批注。
enum AnnotationDraftTarget: Hashable, Codable, Equatable {
    case selection(AnnotationSelectionKey)
    case annotation(id: String)
}

/// 草稿键：库 + 来源 + 选区/已有批注。三者任一不同都不共用草稿。
struct AnnotationDraftKey: Hashable, Codable, Equatable {
    var library: String
    var sourceId: String
    var target: AnnotationDraftTarget

    /// 新选区草稿：按库、来源与选区（引文、上下文、位置、长度）分键。
    static func newSelection(_ anchor: AnnotationAnchor, library: String) -> AnnotationDraftKey {
        AnnotationDraftKey(
            library: library,
            sourceId: anchor.sourceId,
            target: .selection(AnnotationSelectionKey(anchor: anchor))
        )
    }

    /// 已有批注草稿：按库、来源与批注 id 分键。
    static func existing(annotationId: String, sourceId: String, library: String) -> AnnotationDraftKey {
        AnnotationDraftKey(library: library, sourceId: sourceId, target: .annotation(id: annotationId))
    }
}

/// 一次成功提交的标记类型（issue #121）。只活在本进程，用来挡住重复提交。
enum AnnotationDraftSubmissionKind: String, Codable, Equatable {
    case annotation
    case highlight
}

struct AnnotationDraftSubmission: Equatable {
    var annotationId: String
    var kind: AnnotationDraftSubmissionKind
}

/// 可恢复的本地草稿。正文非空白才保留。
struct AnnotationDraft: Codable, Equatable {
    var body: String
    /// 已有批注起草时库里的正文；外部改过正文时用它拦住覆盖。
    var baseBody: String?
    var updatedAt: Int64

    var isRecoverable: Bool {
        !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 批注草稿的本地暂存（issue #121）。
///
/// 只落在库目录旁边的 `annotation-drafts.json`（磁盘库才有；内存库只在进程里），
/// 不进 vault、不进 sqlite、不随同步走。按库、来源、选区/已有批注分键，跨笔记不串。
struct AnnotationDraftStore {
    private(set) var drafts: [AnnotationDraftKey: AnnotationDraft] = [:]
    private var submissions: [AnnotationDraftKey: AnnotationDraftSubmission] = [:]
    private var fileURL: URL?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        load()
    }

    /// 可恢复草稿（空白不算）。
    func draft(for key: AnnotationDraftKey) -> AnnotationDraft? {
        guard let draft = drafts[key], draft.isRecoverable else { return nil }
        return draft
    }

    /// 同一输入会话里刚成功提交的那一条；kind 不同的动作互不挡。
    func submission(for key: AnnotationDraftKey, kind: AnnotationDraftSubmissionKind) -> String? {
        guard let submission = submissions[key], submission.kind == kind else { return nil }
        return submission.annotationId
    }

    /// 打开新的输入会话：清掉上一次成功的提交标记；正文草稿保留并返回。不建记录。
    @discardableResult
    mutating func begin(_ key: AnnotationDraftKey) -> String {
        submissions.removeValue(forKey: key)
        return draft(for: key)?.body ?? ""
    }

    /// 暂存正文（Esc / 意外收起 / 保存失败）。空白正文按清掉处理。
    @discardableResult
    mutating func stash(body: String, baseBody: String? = nil, for key: AnnotationDraftKey) -> Bool {
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            drafts.removeValue(forKey: key)
            persist()
            return false
        }
        drafts[key] = AnnotationDraft(body: body, baseBody: baseBody, updatedAt: Self.now)
        persist()
        return true
    }

    /// 取消：明确丢弃草稿与提交标记，不建记录。
    mutating func clear(_ key: AnnotationDraftKey) {
        drafts.removeValue(forKey: key)
        submissions.removeValue(forKey: key)
        persist()
    }

    /// 成功清掉可恢复正文，但保留提交标记，挡住同一次提交的第二次点击。
    mutating func clearBodyKeepSubmission(for key: AnnotationDraftKey) {
        drafts.removeValue(forKey: key)
        persist()
    }

    mutating func recordSubmission(
        annotationId: String,
        kind: AnnotationDraftSubmissionKind,
        for key: AnnotationDraftKey
    ) {
        submissions[key] = AnnotationDraftSubmission(annotationId: annotationId, kind: kind)
    }

    // MARK: - 本地落盘（只在库目录旁边）

    private static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private struct StoredEntry: Codable {
        var key: AnnotationDraftKey
        var draft: AnnotationDraft
    }

    private mutating func load() {
        guard let fileURL else { return }
        guard let data = try? Data(contentsOf: fileURL),
              let entries = try? JSONDecoder().decode([StoredEntry].self, from: data)
        else { return }
        for entry in entries where entry.draft.isRecoverable {
            drafts[entry.key] = entry.draft
        }
    }

    private func persist() {
        guard let fileURL else { return }
        let entries = drafts
            .filter { $0.value.isRecoverable }
            .map { StoredEntry(key: $0.key, draft: $0.value) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(entries) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}

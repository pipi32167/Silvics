import Foundation

/// 「其他」的仓库入口：按类型新建、在「笔记」与「其他」之间改类型。
///
/// 两种类型共用 `notes/`，所以移动只改 `type:` 一行，文件路径不变；
/// 标题、正文、标签、别名、链接与引用关系全部留着（保存链路重算索引即可）。
extension GRDBNoteRepository {

    enum NoteTypeChangeError: LocalizedError {
        case notFound(String)
        case unsupported(from: String, to: String)

        var errorDescription: String? {
            switch self {
            case .notFound(let id):
                return "找不到笔记 \(id)"
            case .unsupported(let from, let to):
                return "只有「笔记」与「其他」可以互相移动（\(from) → \(to) 不允许）"
            }
        }
    }

    /// 改一篇笔记的类型。只允许「笔记」与「其他」互转。
    ///
    /// 保存走同一条链路：写回 `notes/<id>.md`（目录不变）、刷新 `updated`、重算索引。
    @discardableResult
    func setNoteType(id: String, to type: String) throws -> Note {
        guard let existing = try note(id: id) else {
            throw NoteTypeChangeError.notFound(id)
        }
        guard NoteTypes.canConvert(from: existing.type, to: type) else {
            throw NoteTypeChangeError.unsupported(from: existing.type, to: type)
        }
        guard existing.type != type else { return existing }
        var updated = existing
        updated.type = type
        return try save(updated)
    }
}

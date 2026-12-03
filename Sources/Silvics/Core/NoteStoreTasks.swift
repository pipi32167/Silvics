import Foundation
import GRDB

/// 任务的读写。任务是 `type = task` 的普通 note，落 `tasks/<id>.md`。
///
/// 状态是任务唯一需要改 frontmatter 的动作，入口只有 `setTaskStatus`：
/// 刷新顶层 `updated`、写文件、重算索引都交给 `NoteWriter.save`。
/// 见 `docs/计划-待办任务双链.md` 第 11 节。
extension GRDBNoteRepository {

    enum TaskError: LocalizedError {
        case notATask(String)

        var errorDescription: String? {
            switch self {
            case .notATask(let id): return "\(id) 不是任务笔记"
            }
        }
    }

    // MARK: - 读

    /// 取一篇任务。目标不是 `type = task` 时返回 nil。
    func task(id: String) throws -> Note? {
        guard let note = try note(id: id), note.type == NoteTypes.taskID else { return nil }
        return note
    }

    /// 全部任务的 `task.status` 原值，按 id 索引。
    ///
    /// 日记列表与任务行判断一次读全，避免每篇日记、每行再查一次库。只取 `id` 与 `meta`，
    /// 不拉整篇正文（任务数量按 500 篇算）。
    /// 没写 `task.status` 的任务不进表（与 `Note.taskStatusRaw` 同口径）。
    static func taskStatuses(in db: Database) throws -> [String: String] {
        var out: [String: String] = [:]
        let rows = try Row.fetchAll(
            db,
            sql: "SELECT id, meta FROM note WHERE type = ?",
            arguments: [NoteTypes.taskID]
        )
        for row in rows {
            let meta: String = row["meta"]
            guard let raw = Note.metaFields(fromJSON: meta)[TaskFields.status], !raw.isEmpty else { continue }
            out[row["id"]] = raw
        }
        return out
    }

    // MARK: - 写

    /// 建任务。正文按传入，frontmatter 只写 `task.status`，`done` / `due` 不写。
    ///
    /// 重名由保存链路拦下（`titleKey` 唯一，报 `NoteWriter.SaveError.titleTaken`）。
    @discardableResult
    func createTask(
        title: String,
        body: String = "",
        status: TaskStatus,
        now: Date = Date()
    ) throws -> Note {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        var note = Note(
            id: Note.makeId(),
            title: cleaned,
            titleKey: TextNormalizer.key(cleaned),
            body: body,
            status: .seedling,
            createdAt: ms,
            updatedAt: ms,
            bodyHash: TextNormalizer.bodyHash(body),
            type: NoteTypes.taskID,
            meta: "{}",
            extra: "{}"
        )
        note.mergeMetaFields([TaskFields.status: status.rawValue])
        return try save(note)
    }

    /// 建一条从正文里长出来的待办：状态「待办」（`todo`）。
    ///
    /// 两个入口共用：悬空任务行的「新建待办」（§6.3）与行内待办「转为待办」（§6.5）。
    /// 正文暂为空：任务模板（`template.for: task`）在第 5 步接进来，到时只改这里。
    @discardableResult
    func createTodoTask(title: String, now: Date = Date()) throws -> Note {
        try createTask(title: title, body: "", status: .todo, now: now)
    }

    /// 改状态。任务的唯一状态入口：界面与编辑器勾选不许另写一条写入路径。
    ///
    /// 三步：读任务（不是任务就抛错）→ 改 `task.status`，进入 `done` / `cancel` 时写
    /// `task.done`、离开时删掉这个键 → `save`（刷新 `updated`、写文件、重算索引）。
    /// 正文一个字都不碰。
    @discardableResult
    func setTaskStatus(id: String, status: TaskStatus, now: Date = Date()) throws -> Note {
        guard var note = try task(id: id) else { throw TaskError.notATask(id) }
        // `done` 必须带 nil 一起放进同一个字典：`changes[TaskFields.done] = nil` 是删键，
        // 那样 `mergeMetaFields` 收不到「删掉 done」这条指令。
        let done: String? = status.isFinished
            ? VaultFormat.timestamp(Int64(now.timeIntervalSince1970 * 1000))
            : nil
        note.mergeMetaFields([TaskFields.status: status.rawValue, TaskFields.done: done])
        return try save(note)
    }
}

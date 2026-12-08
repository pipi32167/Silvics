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

    /// 待办列表的全部任务，一次读完（计划 §12）。
    ///
    /// 只取列表要显示的字段，不拉正文：任务按 500 篇算，一条查询比每行回表快。
    /// 分组与排序交给 `TaskBoard`（纯函数），这里不做判断。
    func taskBoard() throws -> [TaskBoardRow] {
        try db.reader.read { conn in
            try Row.fetchAll(
                conn,
                sql: "SELECT id, title, meta, updatedAt FROM note WHERE type = ?",
                arguments: [NoteTypes.taskID]
            ).map { row in
                let fields = Note.metaFields(fromJSON: row["meta"])
                return TaskBoardRow(
                    id: row["id"],
                    title: row["title"],
                    // 口径与 `Note.taskStatus` 一致：不认识的值与缺失都归「待办」。
                    status: TaskStatus(rawValue: fields[TaskFields.status] ?? "") ?? .todo,
                    due: Self.nonEmpty(fields[TaskFields.due]),
                    done: Self.nonEmpty(fields[TaskFields.done]),
                    updatedAt: row["updatedAt"]
                )
            }
        }
    }

    /// 类型段里的空值等同没写（`task.done` 不允许留空值）。
    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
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

    /// 建任务。正文按传入，frontmatter 写 `task.status`，`due` 给了就一起写，
    /// `done` 不写（新建不可能已经是终态）。
    ///
    /// 重名由保存链路拦下（`titleKey` 唯一，报 `NoteWriter.SaveError.titleTaken`）。
    @discardableResult
    func createTask(
        title: String,
        body: String = "",
        status: TaskStatus,
        due: String? = nil,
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
        note.mergeMetaFields([TaskFields.status: status.rawValue, TaskFields.due: due])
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

    /// 改到期日。`nil` 删掉这个键，不留空值。
    ///
    /// 任务字段的第二个写入入口（第一个是 `setTaskStatus`）：同样走 `save`，刷新 `updated`、
    /// 写文件、重算索引，正文一个字都不碰。
    @discardableResult
    func setTaskDue(id: String, due: String?) throws -> Note {
        guard var note = try task(id: id) else { throw TaskError.notATask(id) }
        // 与 `task.done` 同理：`nil` 要跟着同一个字典进 `mergeMetaFields`，那才是「删掉这个键」。
        note.mergeMetaFields([TaskFields.due: due])
        return try save(note)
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

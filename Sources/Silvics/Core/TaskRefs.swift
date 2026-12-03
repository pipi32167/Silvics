import Foundation
import GRDB

/// 一个可被 `[[ ]]` 指向的目标：笔记 id 与类型。
///
/// 由 `GRDBNoteRepository.linkTargetRecords(in:)` 产出，与 `linkTargets` 同一张表。
struct LinkTargetRecord: Equatable {
    var id: String
    var type: String
}

/// 一行任务行接到任务笔记上的结果。
///
/// 任务行的状态只有一个来源：任务笔记的 `task.status`。原文方括号只在 `checked` 里记一笔。
struct TaskRowRef: Equatable {
    /// 行号，从 0 开始。与 `JournalTodos.Item.lineIndex` 同一口径。
    var lineIndex: Int
    /// 列表标记到文字起点的区间（`- [ ] `），整篇 UTF-16 偏移。
    var markerRange: NSRange
    /// `[[ ]]` 本身在整篇正文里的区间。悬空行的「新建待办」按它定位到链接文字之后（§6.3）。
    var linkRange: NSRange
    /// 原文方括号里的字符。`[x]` 为 true；判断状态不读它。
    var checked: Bool
    /// `[[ ]]` 里的目标标题（不是显示名）。
    var target: String
    /// 目标任务 id。悬空行（`[[还没建出来的标题]]`）为 nil。
    var taskId: String?
    /// 任务状态。悬空行没有状态；`task.status` 不认识的值也给 nil。
    var status: TaskStatus?
    /// 链接后面的备注，只显示，不落盘。
    var trailing: String

    /// 悬空：目标解析不到任务 id。第 3 步的「新建待办」用它。
    var isDangling: Bool { taskId == nil }

    /// 这一行最后一段可见文字的区间（整篇 UTF-16）：有备注取到备注末尾，没有就是 `[[ ]]` 本身。
    ///
    /// 行尾的状态文字按它定位（§6.3：紧跟这一行的文字，间隔 6 pt），所以行尾空白与换行
    /// 都不算「可见文字」——按段落末字符算会把标签推到右边去。备注为空时不能取到段落末尾：
    /// 那段区间只有空白，`lastSegmentFrame` 量出来的右缘会把标签带远。
    func lastTextRange(in body: String) -> NSRange {
        let ns = body as NSString
        let linkEnd = NSMaxRange(linkRange)
        guard !trailing.isEmpty, linkEnd < ns.length else { return linkRange }
        var end = NSMaxRange(ns.paragraphRange(for: NSRange(location: linkEnd, length: 0)))
        while end > linkEnd {
            let ch = ns.character(at: end - 1)
            guard ch == 0x20 || ch == 0x09 || ch == 0x0A || ch == 0x0D else { break }
            end -= 1
        }
        guard end > linkEnd else { return linkRange }
        return NSRange(location: linkRange.location, length: end - linkRange.location)
    }

    /// 未完成。`done` / `cancel` 之外都算；悬空与未知状态也归入未完成
    /// （与 `Note.isOpenTask` 同一口径）。
    var isOpen: Bool { status?.isOpen ?? true }

    /// 算不算进日记的「未完成」数（计划 §7）。悬空行不计入：它还没有任务，也没有状态，
    /// 计进去就是在算一件不存在的事。有任务但没写 `task.status` 的行照旧算未完成。
    var countsAsOpen: Bool { !isDangling && isOpen }

    /// 点复选框要写的新状态（§5、§6.4）：未完成 → `done`，`done` → `todo`，`cancel` 不动。
    ///
    /// 返回 nil 表示「这次点击什么都不做」：悬空行没有任务可写，`cancel` 要先在详情里改状态。
    var checkboxToggleStatus: TaskStatus? {
        guard taskId != nil else { return nil }
        if status == .cancel { return nil }
        return status == .done ? .todo : .done
    }
}

/// 判断任务行需要的两张表，**一次读全**。
///
/// 日记篇数多，任务行判断不能每行查一次库：标题解析表与任务状态表各读一次就够。
struct TaskRowTable: Equatable {
    /// 两张空表：还没有载入任何笔记时用它。
    static let empty = TaskRowTable(targets: [:], statuses: [:])

    /// 标题键（`TextNormalizer.key`）→ 目标笔记。
    var targets: [String: LinkTargetRecord]
    /// 任务 id → `task.status` 原值。没写 `task.status` 的任务不在表里。
    /// 原值可能是不认识的（`doing`），映射交给 `TaskStatus(rawValue:)`。
    var statuses: [String: String]
}

/// 任务行识别第二层：把语法结果接到类型判断上。
///
/// 语法在 `TaskRowScanner`，这里只查「目标是不是任务笔记」，见
/// `docs/计划-待办任务双链.md` §6.2 与 §7：
///
/// - 目标是笔记或剪藏：这一行不是任务行，仍按行内待办处理。
/// - 目标解析不到（悬空）：留着当任务行，供第 3 步的「新建待办」用。
/// - 目标就是任务：任务行，状态取任务笔记。
enum TaskRefs {

    /// 正文里的任务行，按出现顺序。`table` 由调用方一次读好传进来。
    static func rows(in body: String, table: TaskRowTable) -> [TaskRowRef] {
        TaskRowScanner.rows(in: body).compactMap { line -> TaskRowRef? in
            let record = table.targets[TextNormalizer.key(line.link.target)]
            // 目标是笔记或剪藏：这一行不是任务行，仍按行内待办处理。
            if let record, record.type != NoteTypes.taskID { return nil }
            let status = Self.status(of: record, in: table)
            return TaskRowRef(
                lineIndex: line.lineIndex,
                markerRange: line.markerRange,
                linkRange: line.link.nsRange(in: body),
                checked: line.checked,
                target: line.link.target,
                taskId: record?.id,
                status: status,
                trailing: line.trailing
            )
        }
    }

    /// 任务状态。悬空行与没写 `task.status` 的任务都给 nil；不认识的值也不映射。
    private static func status(of record: LinkTargetRecord?, in table: TaskRowTable) -> TaskStatus? {
        guard let id = record?.id, let raw = table.statuses[id] else { return nil }
        return TaskStatus(rawValue: raw)
    }
}

extension GRDBNoteRepository {

    /// 任务行判断用的两张表。一次读全，正文里有多少行都只查这一次库。
    static func taskRowTable(in db: Database) throws -> TaskRowTable {
        TaskRowTable(
            targets: try linkTargetRecords(in: db),
            statuses: try taskStatuses(in: db)
        )
    }

    /// 任务行判断用的两张表。一次读全，正文里有多少行都只查这一次库。
    func taskRowTable() throws -> TaskRowTable {
        try db.reader.read { conn in try Self.taskRowTable(in: conn) }
    }

    /// 正文里的任务行。
    func taskRows(in body: String) throws -> [TaskRowRef] {
        TaskRefs.rows(in: body, table: try taskRowTable())
    }

    /// 只算行号。融合与行内待办统计要跳过这些行，口径与 `taskRows(in:)` 完全一致。
    func taskRowLines(in body: String) throws -> Set<Int> {
        Set(try taskRows(in: body).map(\.lineIndex))
    }
}

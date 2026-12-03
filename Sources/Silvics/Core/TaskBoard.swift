import Foundation

/// 待办列表的一行：任务笔记里列表要显示的那几个字段。
///
/// 一次查库读全（`GRDBNoteRepository.taskBoard()`），分组与排序都在内存里做，
/// 见 `docs/计划-待办任务双链.md` §12。
struct TaskBoardRow: Identifiable, Equatable, Hashable {
    var id: String
    var title: String
    /// 状态。`task.status` 不认识或没写时按 `todo` 算：两种情况的复选框都从空框变勾选，
    /// 行为与「待办」一致（计划 §4 规则 1、§5）。
    var status: TaskStatus
    /// `task.due`，`YYYY-MM-DD`。只显示，不提醒。
    var due: String?
    /// `task.done`，ISO 8601。只有完成与已取消才有。
    var done: String?
    var updatedAt: Int64
}

/// 待办列表的分组与排序。纯函数，不碰库也不碰视图。
enum TaskBoard {

    /// 一组任务。空组不出现，组标题带条数。
    struct Group: Identifiable, Equatable {
        var status: TaskStatus
        var rows: [TaskBoardRow]

        var id: String { status.rawValue }
        /// 组标题用状态中文名（计划 §5）。
        var title: String { status.label }
    }

    /// 分组顺序：状态权重 1–6（计划 §5）。权重就是这张表的下标，不另写数字。
    static let statusOrder: [TaskStatus] = [.backlog, .todo, .workInProgress, .test, .done, .cancel]

    /// 某个范围里的分组。
    ///
    /// - `.open`：只到「测试中」，完成与已取消不出现。
    /// - `.all`：六个状态都算，空组仍不出现。
    /// - `.inline`：行内待办不住在任务表里（`todoOverview()`），没有任务分组。
    static func groups(_ rows: [TaskBoardRow], scope: TaskScope) -> [Group] {
        guard scope != .inline else { return [] }
        return statusOrder.compactMap { status in
            if scope == .open, status.isFinished { return nil }
            let bucket = rows.filter { $0.status == status }
            guard !bucket.isEmpty else { return nil }
            return Group(status: status, rows: ordered(bucket, status: status))
        }
    }

    /// 未完成条数。模块栏的「待办」计数用它，与默认范围对得上。
    static func openCount(_ rows: [TaskBoardRow]) -> Int {
        rows.filter { $0.status.isOpen }.count
    }

    /// 组内顺序（计划 §10.2）。
    ///
    /// - 完成与已取消：按 `task.done` 降序，没有 `done` 的排最后。
    /// - 其余：有到期日的按到期日升序在前，剩下的按 `updated` 降序。
    static func ordered(_ rows: [TaskBoardRow], status: TaskStatus) -> [TaskBoardRow] {
        if status.isFinished {
            return rows.sorted { lhs, rhs in
                switch (lhs.done, rhs.done) {
                case let (left?, right?) where left != right:
                    // `task.done` 一律由 `VaultFormat.timestamp` 写成同一格式，字符串比较即时间先后。
                    return left > right
                case (nil, .some): return false
                case (.some, nil): return true
                default: return lhs.updatedAt > rhs.updatedAt
                }
            }
        }
        return rows.sorted { lhs, rhs in
            switch (lhs.due, rhs.due) {
            case let (left?, right?) where left != right:
                // `YYYY-MM-DD` 定长，字符串比较即日期先后。
                return left < right
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.updatedAt > rhs.updatedAt
            }
        }
    }

    /// 一行的副信息（计划 §10.3）：完成与已取消写完成日，其余写到期日，都没有就空着。
    ///
    /// 放在这里而不是视图里，是为了让 T31 能直接断言取的是 `task.done`。
    static func detail(for row: TaskBoardRow) -> String {
        if row.status.isFinished {
            guard let done = row.done else { return "" }
            return "完成于 \(shortDate(done))"
        }
        guard let due = row.due else { return "" }
        return "到期 \(shortDate(due))"
    }

    /// 日期取后 5 位（`12-06`）。`task.due` 是 `YYYY-MM-DD`，`task.done` 是 ISO 8601，两者前 5 位都是年份与连字符。
    static func shortDate(_ raw: String) -> String {
        guard raw.count >= 10 else { return raw }
        let start = raw.index(raw.startIndex, offsetBy: 5)
        let end = raw.index(raw.startIndex, offsetBy: 10)
        return String(raw[start..<end])
    }
}

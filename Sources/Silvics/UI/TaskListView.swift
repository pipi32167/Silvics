import SwiftUI

/// 待办列表的一行：状态图形 + 标题 + 副信息（计划 §10.3）。
///
/// 排版与 `BrowsingRow` 一致，正文走同一个 `ListRowBody`：16 pt 图标槽、13.5 pt 衬线标题、
/// 11 pt 系统字形次信息、选中行右侧打勾。差别只有图标列换成任务状态图形，
/// 副信息来自 `TaskBoard.detail(for:)`。
struct TaskListRow: View {
    let row: TaskBoardRow
    let isSelected: Bool

    var body: some View {
        ListRowBody(
            symbol: row.status.listSymbol,
            symbolTint: row.status.listTint,
            title: row.title,
            detail: TaskBoard.detail(for: row),
            titleLines: 2,
            isSelected: isSelected
        )
    }
}

extension TaskStatus {
    /// 列表里的状态图形（计划 §5）。
    var listSymbol: String {
        switch self {
        case .backlog: return "circle.dashed"
        case .todo: return "square"
        case .workInProgress: return "circle.lefthalf.filled"
        case .test: return "circle.dotted"
        case .done: return "checkmark.square.fill"
        case .cancel: return "xmark.square"
        }
    }

    /// 图形颜色。只用已有的三个变量，不为状态新增语义色（计划 §5）。
    var listTint: Color {
        switch self {
        case .backlog, .cancel: return Tokens.ink3
        case .todo, .done: return Tokens.ink2
        case .workInProgress, .test: return Tokens.accent
        }
    }
}

import SwiftUI

/// 待办列表的一行：状态 emoji + 标题 + 副信息（计划 §10.3）。
///
/// 排版与 `BrowsingRow` 一致，正文走同一个 `ListRowBody`：16 pt 图标槽、13.5 pt 衬线标题、
/// 11 pt 系统字形次信息、选中行右侧打勾。差别只有图标列换成任务状态 emoji（`TaskStatus.emoji`），
/// 副信息来自 `TaskBoard.detail(for:)`。
struct TaskListRow: View {
    let row: TaskBoardRow
    let isSelected: Bool

    var body: some View {
        ListRowBody(
            glyph: .emoji(row.status.emoji),
            // emoji 自带颜色，`iconTint` 只对 SF Symbol 生效。
            iconTint: Tokens.ink2,
            title: row.title,
            detail: TaskBoard.detail(for: row),
            titleLines: 2,
            isSelected: isSelected
        )
    }
}

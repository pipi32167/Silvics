import SwiftUI

/// 待办列表的一行：状态图形 + 标题 + 副信息（计划 §10.3）。
///
/// 排版与 `BrowsingRow` 一致：16 pt 图标槽、13.5 pt 衬线标题、11 pt 系统字形次信息、
/// 选中行右侧打勾。差别只有图标列换成任务状态图形，副信息来自 `TaskBoard.detail(for:)`。
struct TaskListRow: View {
    let row: TaskBoardRow
    let isSelected: Bool

    private var detail: String { TaskBoard.detail(for: row) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.sm) {
            Image(systemName: row.status.listSymbol)
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(foreground(row.status.listTint))
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(row.title)
                    .font(Tokens.serif(Tokens.TypeScale.listTitle.size, isSelected ? .semibold : .regular))
                    .foregroundStyle(foreground(Tokens.ink))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .layoutPriority(1)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: Tokens.TypeScale.label.size))
                        .foregroundStyle(foreground(Tokens.ink2))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "checkmark")
                .font(.system(size: Tokens.TypeScale.label.size, weight: .semibold))
                .foregroundStyle(.primary)
                .opacity(isSelected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Tokens.Space.xs)
        .frame(minHeight: 34)
        .contentShape(Rectangle())
    }

    private func foreground(_ color: Color) -> AnyShapeStyle {
        // 选中项用系统主要文字色，与现有列表行一致（原生列表高亮时随背景反转）。
        isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(color)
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

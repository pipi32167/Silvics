import SwiftUI

/// 详情工具栏中段显示哪个状态控件（计划 §10.4）。
///
/// 成熟度（幼苗 / 常青）是概念笔记与日记的属性，任务用它没有意义；剪藏用的是阅读状态。
/// 三者互斥，所以按笔记类型选一个，不在视图里各写一遍 `if type == …`。
enum DetailStatusControl: Equatable {
    case maturity
    case clipReading
    case taskStatus

    /// 未注册的类型按普通笔记处理，与 `NoteTypes.descriptor(for:)` 同口径。
    static func forType(_ type: String) -> DetailStatusControl {
        switch type {
        case NoteTypes.clipID: return .clipReading
        case NoteTypes.taskID: return .taskStatus
        default: return .maturity
        }
    }
}

/// 任务状态菜单的一项。六项固定，顺序就是计划 §5 的权重表（`TaskStatus.allCases`）。
struct TaskStatusMenuItem: Identifiable, Equatable {
    let status: TaskStatus
    let isCurrent: Bool

    var id: String { status.rawValue }
    /// 菜单项文案：「emoji + 中文名」，与列表图标槽、正文行尾拿到的是同一份
    /// （`TaskStatus.emoji` / `label`）。
    var title: String { "\(status.emoji) \(status.label)" }
    /// 菜单里的标题。菜单项只有一个图形槽，emoji 占了那一格，选中标记只能跟在文字后面。
    var menuTitle: String { isCurrent ? "\(title) ✓" : title }

    /// 六项。`current` 是不认识的状态（nil）时一项都不选中，用户仍能选回已知的六个值。
    static func items(current: TaskStatus?) -> [TaskStatusMenuItem] {
        TaskStatus.allCases.map { TaskStatusMenuItem(status: $0, isCurrent: $0 == current) }
    }
}

/// 待办详情的状态控件：菜单式六项，每项显示图形与中文名，当前项带勾选标记。
///
/// 写入只走 `AppState.setTaskStatus`，与编辑器里点复选框是同一条路径（计划 §11）。
struct TaskStatusMenu: View {
    @EnvironmentObject private var app: AppState
    let note: Note

    private var current: TaskStatus? { note.taskStatus }
    private var items: [TaskStatusMenuItem] { TaskStatusMenuItem.items(current: current) }

    var body: some View {
        Menu {
            ForEach(items) { item in
                Button {
                    app.setTaskStatus(id: note.id, status: item.status)
                } label: {
                    Text(item.menuTitle)
                }
            }
        } label: {
            Text(labelText)
                .font(.system(size: 11))
                .foregroundStyle(Tokens.ink2)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("改任务状态")
        .accessibilityLabel("状态：\(statusName)")
        .accessibilityIdentifier("task-status-menu")
    }

    /// 不认识的值显示原值（计划 §4 规则 1）：界面不替用户改文件里的字。
    private var statusName: String {
        current?.label ?? note.taskStatusRaw ?? "未知状态"
    }

    /// 控件上显示的文字：`emoji + 中文名`，与列表、正文行尾同一份。
    private var labelText: String {
        guard let current else { return statusName }
        return "\(current.emoji) \(current.label)"
    }
}

/// 待办详情顶部的一行：到期日、完成于、删除（计划 §10.4）。
///
/// 到期写 `task.due`（`YYYY-MM-DD`），可清空，只显示不提醒。
/// 「完成于」只在 `done` / `cancel` 时出现，取 `task.done` 的日期与时刻。
struct TaskDetailBar: View {
    @EnvironmentObject private var app: AppState
    let note: Note

    @State private var isConfirmingDelete = false

    var body: some View {
        HStack(spacing: Tokens.Space.md) {
            TaskDueControl(note: note)

            if let finished = TaskDate.finishedLabel(status: note.taskStatus, done: note.taskDone) {
                Text(finished)
                    .font(.system(size: Tokens.TypeScale.label.size))
                    .foregroundStyle(Tokens.ink2)
                    .accessibilityIdentifier("task-finished-at")
            }

            Spacer(minLength: Tokens.Space.sm)

            Button {
                isConfirmingDelete = true
            } label: {
                Label("删除", systemImage: "trash")
                    .font(.system(size: Tokens.TypeScale.label.size))
                    .foregroundStyle(Tokens.ink3)
            }
            .buttonStyle(.plain)
            .help("删除这篇待办")
            .accessibilityLabel("删除待办")
            .accessibilityIdentifier("task-delete")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, Tokens.Space.sm)
        .alert("删除这篇待办？", isPresented: $isConfirmingDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { app.deleteNote(id: note.id) }
        } message: {
            Text("日记里指向它的 [[\(note.title)]] 会变成悬空引用。这个操作不能撤销。")
        }
    }
}

/// 待办的到期日控件：没有时是「设置到期日」按钮，有了就是日期选择器 + 「清除」。
///
/// 旧窗口的 `TaskDetailBar` 与新版窗口标题下的元数据行共用这一份：两边都写一遍，
/// 「写哪个字段、写到哪一天」早晚会分叉。写入只走 `AppState.setTaskDue`。
struct TaskDueControl: View {
    @EnvironmentObject private var app: AppState
    let note: Note

    private var dueDate: Date? { TaskDate.date(fromDue: note.taskDue) }

    /// 日期选择器只在有到期日时出现，`get` 才有确定的值。
    private var dueBinding: Binding<Date> {
        Binding(
            get: { dueDate ?? Date() },
            set: { app.setTaskDue(id: note.id, due: TaskDate.due(from: $0)) }
        )
    }

    var body: some View {
        HStack(spacing: Tokens.Space.sm) {
            Text("到期")
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(Tokens.ink2)

            if dueDate != nil {
                DatePicker("到期", selection: dueBinding, displayedComponents: .date)
                    .datePickerStyle(.field)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityIdentifier("task-due-picker")
                Button("清除") {
                    app.setTaskDue(id: note.id, due: nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(Tokens.ink2)
                .help("清空到期日")
                .accessibilityIdentifier("task-due-clear")
            } else {
                Button("设置到期日") {
                    app.setTaskDue(id: note.id, due: TaskDate.due(from: Date()))
                }
                .buttonStyle(.plain)
                .font(.system(size: Tokens.TypeScale.label.size))
                .foregroundStyle(Tokens.ink2)
                .accessibilityIdentifier("task-due-set")
            }
        }
    }
}

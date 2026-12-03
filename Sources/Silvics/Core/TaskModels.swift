import Foundation

/// 任务类型段的字段名。真相在 frontmatter 的 `task:` 段，`note.meta` 只是镜像。
///
/// 段里不认识的键（未来版本或外部工具写的）按未知层原样保留，见 `Note.mergeMetaFields`。
enum TaskFields {
    static let status = "status"
    /// 完成时间，ISO 8601。只在 `done` / `cancel` 时存在，离开这两个状态就删掉，不留空值。
    static let done = "done"
    /// 到期日，`YYYY-MM-DD`。只显示，不提醒。
    static let due = "due"

    /// 写进 frontmatter、被识别为已知键的字段。其余键按未知原样保留。
    static let allKeys = [status, done, due]
}

/// 任务状态（`task.status`）。六个值，允许任意跳转，不强制流转顺序。
///
/// 不认识的值（旧文件里的 `doing` 之类）不映射到任何 case：`TaskStatus(rawValue:)`
/// 返回 nil，读的地方按未完成处理，原值留在文件里不改写。
enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case backlog
    case todo
    case workInProgress = "work_in_progress"
    case test
    case done
    case cancel

    /// 界面文案。数据与代码用英文值，只有这里用中文。
    var label: String {
        switch self {
        case .backlog: return "待整理"
        case .todo: return "待办"
        case .workInProgress: return "进行中"
        case .test: return "测试中"
        case .done: return "完成"
        case .cancel: return "已取消"
        }
    }

    /// 任务行行尾的状态文字（计划 §6.3）。只在这四种状态出现：`todo` 由复选框的空框表达、
    /// `done` 由勾选表达，再挂一段字只是重复。
    var rowLabel: String? {
        switch self {
        case .workInProgress, .test, .backlog, .cancel: return label
        case .todo, .done: return nil
        }
    }

    /// 终态：完成与已取消。进入终态写 `task.done`，离开时删掉。
    var isFinished: Bool { self == .done || self == .cancel }

    /// 未完成。四个进行中的状态都算。
    var isOpen: Bool { !isFinished }

    /// 任务行方括号写成的状态命令：`[x]` → `done`，`[ ]` → `todo`。
    ///
    /// 方括号是命令，不是状态（`docs/计划-待办任务双链.md` §6.1）。只在用户编辑正文时
    /// 解释这一条，外部写进来的正文不解释，否则远端旧日记能把状态改回去。
    static func checkboxCommand(checked: Bool) -> TaskStatus {
        checked ? .done : .todo
    }
}

extension Note {
    /// 类型段里非空的键。空值等同没写（`task.done` 不允许留空值）。
    func taskField(_ key: String) -> String? {
        guard let value = metaFields[key], !value.isEmpty else { return nil }
        return value
    }

    /// `task.status` 原值。不认识的值也原样返回：保存时一个字都不改。
    var taskStatusRaw: String? { taskField(TaskFields.status) }

    /// `task.status` 解析结果。不认识的值返回 nil。
    var taskStatus: TaskStatus? { taskStatusRaw.flatMap(TaskStatus.init(rawValue:)) }

    /// 是否未完成。未知状态归入未完成（`docs/计划-待办任务双链.md` §4 规则 1）。
    var isOpenTask: Bool { taskStatus?.isOpen ?? true }

    /// `task.done`，只有 `done` / `cancel` 时存在。
    var taskDone: String? { taskField(TaskFields.done) }

    /// `task.due`，`YYYY-MM-DD`。
    var taskDue: String? { taskField(TaskFields.due) }
}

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

    /// 状态的 emoji。待办列表的图标槽、正文任务行的行尾状态、详情的状态菜单三处共用这一份。
    ///
    /// 用 emoji 不用 SF Symbol：模块图标已经是 emoji（`Navigation`），状态图形要跟着区分六种，
    /// emoji 自带颜色，不必为状态新增语义色（计划 §5）。六个值互不相同，浅色下一眼可分。
    var emoji: String {
        switch self {
        case .backlog: return "⏳"
        case .todo: return "⬜"
        case .workInProgress: return "🔄"
        case .test: return "🧪"
        case .done: return "✅"
        case .cancel: return "❌"
        }
    }

    /// 任务行行尾的状态文字（计划 §6.3）：`emoji + 空格 + 中文名`。
    ///
    /// 只在这四种状态出现：`todo` 由复选框的空框表达、`done` 由勾选表达，再挂一段字只是重复。
    var rowLabel: String? {
        switch self {
        case .workInProgress, .test, .backlog, .cancel: return "\(emoji) \(label)"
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

/// 任务的两个日期字段：`task.due` 是 `YYYY-MM-DD`（只显示，不提醒），
/// `task.done` 是 ISO 8601（由 `VaultFormat.timestamp` 写）。
///
/// 格式转换只在这里做：详情里的日期选择器、列表副信息、「完成于」那一行都读同一份。
enum TaskDate {

    /// 日期 → `task.due` 的写法。
    static func due(from date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// `task.due` → 日期选择器用的值。没写或写坏了都返回 nil（那一格显示「设置到期日」）。
    static func date(fromDue raw: String?, timeZone: TimeZone = .current) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: raw)
    }

    /// 详情顶部的「完成于 12-04 10:20」（计划 §10.4）。
    ///
    /// 只有 `done` / `cancel` 才显示：其它状态底下没有可解释的完成时刻。
    /// 状态是终态但没有 `task.done`（外部写坏、旧文件）时也不显示，不编一个时间出来。
    static func finishedLabel(
        status: TaskStatus?,
        done: String?,
        timeZone: TimeZone = .current
    ) -> String? {
        guard status?.isFinished == true, let done, let date = timestamp(done) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "MM-dd HH:mm"
        return "完成于 \(formatter.string(from: date))"
    }

    /// 解析 `task.done`。带毫秒是正常写法，不带也认（手写的文件）。
    private static func timestamp(_ raw: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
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

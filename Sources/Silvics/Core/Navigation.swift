import Foundation

/// 主窗口的四个内容模块。设置是独立窗口，不在这里。
enum AppModule: String, CaseIterable, Identifiable, Equatable {
    case notes
    case journal
    case clips
    /// 待办。数据与代码叫 task，界面叫「待办」（计划 §10.1）。
    case tasks
    /// 其他：收纳无法归类的内容（issue #116）。数据与代码叫 other，界面叫「其他」。
    case other
    /// 批注：阅读时对原文写的批注（issue #120）。数据与代码叫 annotation，界面叫「批注」。
    case annotation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notes: return "笔记"
        case .journal: return "日记"
        case .clips: return "剪藏"
        case .tasks: return "待办"
        case .other: return "其他"
        case .annotation: return "批注"
        }
    }

    /// 模块图标用 emoji：免费、跨平台、不引第三方图标库。
    var icon: String {
        switch self {
        case .notes: return "📝"
        case .journal: return "📅"
        case .clips: return "🔖"
        case .tasks: return "✅"
        case .other: return "🗂"
        case .annotation: return "💬"
        }
    }

    /// 切换模块的 ⌘ 键。菜单与模块栏都读这一个，不各写一份。
    var shortcutKey: Character {
        switch self {
        case .notes: return "1"
        case .journal: return "2"
        case .clips: return "3"
        case .tasks: return "4"
        case .other: return "5"
        case .annotation: return "6"
        }
    }

    /// 快捷键的显示文本，例如 `⌘1`。
    var shortcutLabel: String { "⌘\(shortcutKey)" }
}

/// 概念笔记的范围。
enum NoteScope: Equatable, Hashable {
    case all
    case orphans
    case tag(String)

    var title: String {
        switch self {
        case .all: return "全部"
        case .orphans: return "孤儿笔记"
        case .tag(let name): return "#\(name)"
        }
    }
}

/// 日记的范围。
///
/// 曾经有第四个 `todos`（「待办总览」）：行内待办现在是待办模块的「行内待办」范围
/// （`TaskScope.inline`），日记这一侧只剩今天 / 全部日记 / 模板（issue #102 第 6 条）。
/// 旧快照里存着的 `journal:todos` 由 `NavigationSettings.Snapshot.apply` 迁走。
enum JournalScope: Equatable, Hashable {
    case today
    case all
    case templates

    var title: String {
        switch self {
        case .today: return "今天"
        case .all: return "全部日记"
        case .templates: return "模板"
        }
    }
}

/// 剪藏的范围。
enum ClipScope: Equatable, Hashable {
    case unread
    case all
    case archived
    /// 正文已存但模型还没整理完（`aiState != done`）。
    case pending
    case tag(String)

    var title: String {
        switch self {
        case .unread: return "未读"
        case .all: return "全部"
        case .archived: return "已归档"
        case .pending: return "待整理"
        case .tag(let name): return "#\(name)"
        }
    }
}

/// 待办的范围（计划 §10.2）。
enum TaskScope: Equatable, Hashable {
    /// 未完成：待整理、待办、进行中、测试中四组。默认范围。
    case open
    /// 全部：六个状态都列，完成与已取消默认折叠。
    case all
    /// 行内待办：日记正文里的 `- [ ] 文字`，数据来自 `GRDBNoteRepository.todoOverview()`。
    case inline

    var title: String {
        switch self {
        case .open: return "未完成"
        case .all: return "全部"
        case .inline: return "行内待办"
        }
    }
}

/// 「其他」的范围：全部、无标签、各标签。标签按 `type = other` 隔离。
enum OtherScope: Equatable, Hashable {
    case all
    case untagged
    case tag(String)

    var title: String {
        switch self {
        case .all: return "全部"
        case .untagged: return "无标签"
        case .tag(let name): return "#\(name)"
        }
    }
}

/// 批注的范围（issue #120）：全部 / 按来源 / 待重新定位 / 标签。
enum AnnotationScope: Equatable, Hashable {
    case all
    case bySource
    case pending
    case tag(String)

    var title: String {
        switch self {
        case .all: return "全部"
        case .bySource: return "按来源"
        case .pending: return "待重新定位"
        case .tag(let name): return "#\(name)"
        }
    }
}

/// 某个模块当前停在哪。六种范围不能互换，跨模块切换要走 `NavigationState.enter`。
enum ModuleScope: Equatable, Hashable {
    case note(NoteScope)
    case journal(JournalScope)
    case clip(ClipScope)
    case task(TaskScope)
    case other(OtherScope)
    case annotation(AnnotationScope)

    var module: AppModule {
        switch self {
        case .note: return .notes
        case .journal: return .journal
        case .clip: return .clips
        case .task: return .tasks
        case .other: return .other
        case .annotation: return .annotation
        }
    }

    var title: String {
        switch self {
        case .note(let scope): return scope.title
        case .journal(let scope): return scope.title
        case .clip(let scope): return scope.title
        case .task(let scope): return scope.title
        case .other(let scope): return scope.title
        case .annotation(let scope): return scope.title
        }
    }
}

/// 一个模块记住的东西：范围、选中条目、搜索词。
struct ModuleMemory<Scope: Equatable>: Equatable {
    var scope: Scope
    var selection: String?
    var query: String = ""
}

/// 导航状态。纯值类型，不碰数据库，可以单测。
///
/// 每个模块各存一份记忆，切走不丢，切回还原。
struct NavigationState: Equatable {
    var active: AppModule = .notes
    var notes = ModuleMemory<NoteScope>(scope: .all)
    var journal = ModuleMemory<JournalScope>(scope: .today)
    var clips = ModuleMemory<ClipScope>(scope: .unread)
    var tasks = ModuleMemory<TaskScope>(scope: .open)
    var other = ModuleMemory<OtherScope>(scope: .all)
    var annotations = ModuleMemory<AnnotationScope>(scope: .all)

    // MARK: - 当前模块的读写口

    var selection: String? {
        switch active {
        case .notes: return notes.selection
        case .journal: return journal.selection
        case .clips: return clips.selection
        case .tasks: return tasks.selection
        case .other: return other.selection
        case .annotation: return annotations.selection
        }
    }

    mutating func setSelection(_ id: String?) {
        switch active {
        case .notes: notes.selection = id
        case .journal: journal.selection = id
        case .clips: clips.selection = id
        case .tasks: tasks.selection = id
        case .other: other.selection = id
        case .annotation: annotations.selection = id
        }
    }

    var query: String {
        switch active {
        case .notes: return notes.query
        case .journal: return journal.query
        case .clips: return clips.query
        case .tasks: return tasks.query
        case .other: return other.query
        case .annotation: return annotations.query
        }
    }

    mutating func setQuery(_ text: String) {
        switch active {
        case .notes: notes.query = text
        case .journal: journal.query = text
        case .clips: clips.query = text
        case .tasks: tasks.query = text
        case .other: other.query = text
        case .annotation: annotations.query = text
        }
    }

    var scope: ModuleScope {
        switch active {
        case .notes: return .note(notes.scope)
        case .journal: return .journal(journal.scope)
        case .clips: return .clip(clips.scope)
        case .tasks: return .task(tasks.scope)
        case .other: return .other(other.scope)
        case .annotation: return .annotation(annotations.scope)
        }
    }

    /// 只改当前模块的范围。范围属于别的模块时直接忽略。
    mutating func setScope(_ scope: ModuleScope) {
        guard scope.module == active else { return }
        switch scope {
        case .note(let value): notes.scope = value
        case .journal(let value): journal.scope = value
        case .clip(let value): clips.scope = value
        case .task(let value): tasks.scope = value
        case .other(let value): other.scope = value
        case .annotation(let value): annotations.scope = value
        }
    }

    // MARK: - 切模块

    /// 只切模块，记住的范围与选中都留着。
    mutating func enter(_ module: AppModule) {
        active = module
    }

    /// 切模块顺带指定范围。范围与模块不匹配时只切模块。
    mutating func enter(_ module: AppModule, scope: ModuleScope) {
        active = module
        guard scope.module == module else { return }
        setScope(scope)
    }

    // MARK: - 快捷读法

    var noteScope: NoteScope { notes.scope }
    var journalScope: JournalScope { journal.scope }
    var clipScope: ClipScope { clips.scope }
    var taskScope: TaskScope { tasks.scope }
    var otherScope: OtherScope { other.scope }
    var annotationScope: AnnotationScope { annotations.scope }
}

// MARK: - 落盘用的字符串

/// 范围落盘用的稳定字符串（`NavigationSettings`）。
///
/// 不存枚举序号：加一个 case 或调一下声明顺序，用户上次停的那一页就会被读成另一种范围。
/// 带参范围写成 `tag:<名字>`，名字原样保留（标签名里可以有 `:`）。认不出来返回 nil，
/// 由调用方退回默认。
extension NoteScope {
    private static let tagPrefix = "tag:"

    var storageValue: String {
        switch self {
        case .all: return "all"
        case .orphans: return "orphans"
        case .tag(let name): return Self.tagPrefix + name
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case "all": self = .all
        case "orphans": self = .orphans
        default:
            guard storageValue.hasPrefix(Self.tagPrefix) else { return nil }
            let name = String(storageValue.dropFirst(Self.tagPrefix.count))
            guard !name.isEmpty else { return nil }
            self = .tag(name)
        }
    }
}

/// 日记范围的稳定字符串。取值语义同 `NoteScope.storageValue`。
extension JournalScope {
    var storageValue: String {
        switch self {
        case .today: return "today"
        case .all: return "all"
        case .templates: return "templates"
        }
    }

    /// 认不出返回 nil。旧版的 `todos` 也在这里认不出：那一栏已经下线，
    /// 旧值由 `NavigationSettings.Snapshot.apply` 换成待办模块的行内待办。
    init?(storageValue: String) {
        switch storageValue {
        case "today": self = .today
        case "all": self = .all
        case "templates": self = .templates
        default: return nil
        }
    }
}

/// 剪藏范围的稳定字符串。取值语义同 `NoteScope.storageValue`。
extension ClipScope {
    private static let tagPrefix = "tag:"

    var storageValue: String {
        switch self {
        case .unread: return "unread"
        case .all: return "all"
        case .archived: return "archived"
        case .pending: return "pending"
        case .tag(let name): return Self.tagPrefix + name
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case "unread": self = .unread
        case "all": self = .all
        case "archived": self = .archived
        case "pending": self = .pending
        default:
            guard storageValue.hasPrefix(Self.tagPrefix) else { return nil }
            let name = String(storageValue.dropFirst(Self.tagPrefix.count))
            guard !name.isEmpty else { return nil }
            self = .tag(name)
        }
    }
}

/// 待办范围的稳定字符串。取值语义同 `NoteScope.storageValue`。
extension TaskScope {
    var storageValue: String {
        switch self {
        case .open: return "open"
        case .all: return "all"
        case .inline: return "inline"
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case "open": self = .open
        case "all": self = .all
        case "inline": self = .inline
        default: return nil
        }
    }
}

/// 「其他」范围的稳定字符串。取值语义同 `NoteScope.storageValue`。
extension OtherScope {
    private static let tagPrefix = "tag:"

    var storageValue: String {
        switch self {
        case .all: return "all"
        case .untagged: return "untagged"
        case .tag(let name): return Self.tagPrefix + name
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case "all": self = .all
        case "untagged": self = .untagged
        default:
            guard storageValue.hasPrefix(Self.tagPrefix) else { return nil }
            let name = String(storageValue.dropFirst(Self.tagPrefix.count))
            guard !name.isEmpty else { return nil }
            self = .tag(name)
        }
    }
}

/// 批注范围的稳定字符串。取值语义同 `NoteScope.storageValue`。
extension AnnotationScope {
    private static let tagPrefix = "tag:"

    var storageValue: String {
        switch self {
        case .all: return "all"
        case .bySource: return "bySource"
        case .pending: return "pending"
        case .tag(let name): return Self.tagPrefix + name
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case "all": self = .all
        case "bySource": self = .bySource
        case "pending": self = .pending
        default:
            guard storageValue.hasPrefix(Self.tagPrefix) else { return nil }
            let name = String(storageValue.dropFirst(Self.tagPrefix.count))
            guard !name.isEmpty else { return nil }
            self = .tag(name)
        }
    }
}

/// 跨模块的范围落盘用的稳定字符串，例如 `note:all`、`note:tag:阅读`、`journal:today`。
///
/// 前缀写模块、后面接该模块自己的范围值，读回来时能顺带校验「这个范围属不属于这个模块」。
extension ModuleScope {
    private static let notePrefix = "note:"
    private static let journalPrefix = "journal:"
    private static let clipPrefix = "clip:"
    private static let taskPrefix = "task:"
    private static let otherPrefix = "other:"
    private static let annotationPrefix = "annotation:"

    var storageValue: String {
        switch self {
        case .note(let scope): return Self.notePrefix + scope.storageValue
        case .journal(let scope): return Self.journalPrefix + scope.storageValue
        case .clip(let scope): return Self.clipPrefix + scope.storageValue
        case .task(let scope): return Self.taskPrefix + scope.storageValue
        case .other(let scope): return Self.otherPrefix + scope.storageValue
        case .annotation(let scope): return Self.annotationPrefix + scope.storageValue
        }
    }

    init?(storageValue: String) {
        func tail(_ prefix: String) -> String? {
            guard storageValue.hasPrefix(prefix) else { return nil }
            return String(storageValue.dropFirst(prefix.count))
        }
        if let value = tail(Self.notePrefix) {
            guard let scope = NoteScope(storageValue: value) else { return nil }
            self = .note(scope)
        } else if let value = tail(Self.journalPrefix) {
            guard let scope = JournalScope(storageValue: value) else { return nil }
            self = .journal(scope)
        } else if let value = tail(Self.clipPrefix) {
            guard let scope = ClipScope(storageValue: value) else { return nil }
            self = .clip(scope)
        } else if let value = tail(Self.taskPrefix) {
            guard let scope = TaskScope(storageValue: value) else { return nil }
            self = .task(scope)
        } else if let value = tail(Self.otherPrefix) {
            guard let scope = OtherScope(storageValue: value) else { return nil }
            self = .other(scope)
        } else if let value = tail(Self.annotationPrefix) {
            guard let scope = AnnotationScope(storageValue: value) else { return nil }
            self = .annotation(scope)
        } else {
            return nil
        }
    }
}

import Foundation

/// 主窗口布局偏好。只存本机，不进 vault。
enum ListPaneSettings {
    private static let key = "silvics.nav.listVisible"

    /// 落盘位置。测试换成独立 suite，避免写真实偏好。
    static var store: UserDefaults = .standard

    /// 列表栏是否展开。默认展开。
    static var isVisible: Bool {
        get { store.object(forKey: key) as? Bool ?? true }
        set { store.set(newValue, forKey: key) }
    }

    private static let navKey = "silvics.nav.collapsed"

    /// 模块导航是否收成一列图标。默认展开。
    static var navCollapsed: Bool {
        get { store.object(forKey: navKey) as? Bool ?? false }
        set { store.set(newValue, forKey: navKey) }
    }

    private static let widthKey = "silvics.nav.listWidth"
    static let defaultWidth: CGFloat = 232

    /// 列表栏宽度。拖过分隔条就记住，下次打开还原。
    static var width: CGFloat {
        get {
            let raw = store.object(forKey: widthKey) as? Double
            return CGFloat(raw.map { min(max($0, 200), 360) } ?? Double(defaultWidth))
        }
        set { store.set(Double(newValue), forKey: widthKey) }
    }
}

/// 主窗口停在哪一页（issue #94 第 3 条）：当前模块、每个模块的范围、选中的条目。
///
/// 退出重开回到原来的页面。只存「页面」，不存「读到哪一行」：滚动位置与插入点归访问历史，
/// 只在本进程有效（`NavigationHistory`）。
enum NavigationSettings {
    /// 测试要拿它写原始字节（残缺、不认识的字符串），所以不设 private。
    static let key = "silvics.nav.lastState"

    /// 落盘位置。测试换成独立 suite，避免写真实偏好。
    static var store: UserDefaults = .standard

    /// 上次停的那一页。没存过或读不出来返回 nil，等于第一次启动。
    static var lastState: Snapshot? {
        get {
            guard let data = store.data(forKey: key) else { return nil }
            return try? JSONDecoder().decode(Snapshot.self, from: data)
        }
        set {
            guard let newValue, let data = try? JSONEncoder().encode(newValue) else {
                store.removeObject(forKey: key)
                return
            }
            store.set(data, forKey: key)
        }
    }

    /// 落盘用的最小结构。
    ///
    /// 不给 `NavigationState` 直接加 `Codable`：它是界面状态，将来加减字段不该牵动存储格式，
    /// 存储也只用得到这几项。
    ///
    /// 搜索词不在里面：重启带一个陈旧的过滤词，看起来像数据丢了。
    struct Snapshot: Codable, Equatable {
        /// 当前模块，`AppModule.rawValue`。
        var active: String
        /// 每个模块记的东西，键是 `AppModule.rawValue`。缺一个就是那个模块回到默认。
        var modules: [String: Memory]

        /// 一个模块记的东西：范围与选中。
        struct Memory: Codable, Equatable {
            /// `ModuleScope.storageValue`，例如 `note:all`、`clip:tag:读书笔记`。
            var scope: String
            /// 选中的条目 id。条目已删的情况由启动时的列表校验接住。
            var selection: String?
        }
    }
}

extension NavigationSettings.Snapshot {
    /// 旧版日记范围「待办总览」的落盘值。
    ///
    /// 那一栏已经下线（issue #102 第 6 条）：它看的就是日记正文里的 `- [ ]` 行，
    /// 现在归待办模块的「行内待办」范围。
    static let legacyJournalTodosScope = "journal:todos"

    /// 这份快照里存着已经下线的「待办总览」范围。
    var hasLegacyJournalTodosScope: Bool {
        modules[AppModule.journal.rawValue]?.scope == Self.legacyJournalTodosScope
    }

    /// 当前界面状态。
    init(_ nav: NavigationState) {
        active = nav.active.rawValue
        modules = [
            AppModule.notes.rawValue: Memory(
                scope: ModuleScope.note(nav.notes.scope).storageValue,
                selection: nav.notes.selection
            ),
            AppModule.journal.rawValue: Memory(
                scope: ModuleScope.journal(nav.journal.scope).storageValue,
                selection: nav.journal.selection
            ),
            AppModule.clips.rawValue: Memory(
                scope: ModuleScope.clip(nav.clips.scope).storageValue,
                selection: nav.clips.selection
            ),
            AppModule.tasks.rawValue: Memory(
                scope: ModuleScope.task(nav.tasks.scope).storageValue,
                selection: nav.tasks.selection
            ),
            AppModule.other.rawValue: Memory(
                scope: ModuleScope.other(nav.other.scope).storageValue,
                selection: nav.other.selection
            ),
            AppModule.annotation.rawValue: Memory(
                scope: ModuleScope.annotation(nav.annotations.scope).storageValue,
                selection: nav.annotations.selection
            ),
        ]
    }

    /// 套到默认状态上。认不出来的值一律退回默认：旧版本写的、手改 plist 的
    /// 都不能让启动崩掉，也不能停在空页面上。
    func apply(to state: inout NavigationState) {
        let fallback = NavigationState()
        state.active = AppModule(rawValue: active) ?? fallback.active
        state.notes = restore(modules[AppModule.notes.rawValue], fallback: fallback.notes) { scope in
            guard case .note(let value) = scope else { return nil }
            return value
        }
        state.journal = restore(modules[AppModule.journal.rawValue], fallback: fallback.journal) { scope in
            guard case .journal(let value) = scope else { return nil }
            return value
        }
        state.clips = restore(modules[AppModule.clips.rawValue], fallback: fallback.clips) { scope in
            guard case .clip(let value) = scope else { return nil }
            return value
        }
        state.tasks = restore(modules[AppModule.tasks.rawValue], fallback: fallback.tasks) { scope in
            guard case .task(let value) = scope else { return nil }
            return value
        }
        state.other = restore(modules[AppModule.other.rawValue], fallback: fallback.other) { scope in
            guard case .other(let value) = scope else { return nil }
            return value
        }
        state.annotations = restore(modules[AppModule.annotation.rawValue], fallback: fallback.annotations) { scope in
            guard case .annotation(let value) = scope else { return nil }
            return value
        }
        // 旧版停在日记的「待办总览」：当时看的就是日记里的行内待办，现在归待办模块的
        // 「行内待办」范围（issue #102 第 6 条）。跟着换过去，别退回「今天」让用户以为数据没了。
        // 只是记着这个范围、但当时停在别的模块时不动当前模块：用户没在看它。
        if hasLegacyJournalTodosScope, state.active == .journal {
            state.active = .tasks
            state.tasks.scope = .inline
        }
    }

    /// 一个模块的记忆。存储缺失、范围认不出、范围跟模块对不上，都退回默认。
    private func restore<Scope: Equatable>(
        _ stored: Memory?,
        fallback: ModuleMemory<Scope>,
        unwrap: (ModuleScope) -> Scope?
    ) -> ModuleMemory<Scope> {
        guard let stored,
              let scope = ModuleScope(storageValue: stored.scope),
              let concrete = unwrap(scope)
        else { return fallback }
        return ModuleMemory(scope: concrete, selection: stored.selection, query: "")
    }
}

import Foundation

/// 访问历史里的一条：去过哪篇、离开时停在哪。
struct NavigationEntry: Equatable {
    var noteID: String
    /// 离开时滚动条的纵向偏移。
    var scrollY: CGFloat
    /// 离开时的插入点（UTF-16 偏移）。
    var caret: Int

    init(noteID: String, scrollY: CGFloat = 0, caret: Int = 0) {
        self.noteID = noteID
        self.scrollY = scrollY
        self.caret = caret
    }
}

/// 编辑区的访问历史。语义与浏览器一致：`entries[index]` 是当前这一篇，
/// `index` 之前是后退栈，之后是前进栈。
///
/// 只活在内存里：重启即清空，不落库、不进 vault。真正的记账点在 `AppState.select`，
/// 这里只管纯状态，不碰 AppKit。
struct NavigationHistory: Equatable {

    /// 最多留多少条。超了丢最老的。
    static let limit = 50

    private(set) var entries: [NavigationEntry] = []
    /// 当前条目在 `entries` 里的位置。空历史时停在 0，配合 `entries.indices.contains` 判空。
    private(set) var index: Int = 0

    var current: NavigationEntry? {
        entries.indices.contains(index) ? entries[index] : nil
    }

    var canGoBack: Bool { index > 0 && entries.indices.contains(index) }

    var canGoForward: Bool { index + 1 < entries.count }

    /// 记一条。与当前条目同笔记不重复记 —— 同一篇反复点没有意义，位置由 `updateCurrent` 跟。
    /// 不同笔记则截断 `index` 之后的前进栈，再追加。
    mutating func record(_ entry: NavigationEntry) {
        if let current, current.noteID == entry.noteID { return }
        if index + 1 < entries.count {
            entries.removeSubrange((index + 1)..<entries.count)
        }
        entries.append(entry)
        index = entries.count - 1
        trimToLimit()
    }

    /// 后退一步。到最早一条返回 nil，且不动状态。
    mutating func goBack() -> NavigationEntry? {
        guard index > 0, entries.indices.contains(index - 1) else { return nil }
        index -= 1
        return entries[index]
    }

    /// 前进一步。到最新一条返回 nil，且不动状态。
    mutating func goForward() -> NavigationEntry? {
        guard index + 1 < entries.count else { return nil }
        index += 1
        return entries[index]
    }

    /// 更新当前条目的位置（编辑器回报滚动与插入点时调）。没有当前条目时什么都不做。
    mutating func updateCurrent(scrollY: CGFloat, caret: Int) {
        guard entries.indices.contains(index) else { return }
        entries[index].scrollY = scrollY
        entries[index].caret = caret
    }

    /// 清掉已经去不了的条目（笔记被删了）。当前条目还在就跟着它落位。
    ///
    /// 不在跳转时顺手清的话，删掉的笔记会一直占着位置：按钮亮着，点了却什么都不发生。
    mutating func prune(where isGone: (String) -> Bool) {
        guard !entries.isEmpty else { return }
        let currentID = current?.noteID
        let kept = entries.filter { !isGone($0.noteID) }
        guard kept.count != entries.count else { return }
        entries = kept
        if let currentID, let position = entries.firstIndex(where: { $0.noteID == currentID }) {
            index = position
        } else {
            // 当前这一篇自己也被删了：index 夹回合法范围，`current` 落到邻近的一条或 nil。
            index = max(0, min(index, entries.count - 1))
        }
    }

    private mutating func trimToLimit() {
        let overflow = entries.count - Self.limit
        guard overflow > 0 else { return }
        entries.removeFirst(overflow)
        index = max(0, index - overflow)
    }
}

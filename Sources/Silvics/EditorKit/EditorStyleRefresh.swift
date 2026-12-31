import Foundation

/// 重排样式时用到的那一组外部输入（issue #94）。
///
/// 这一组值决定引用画实线还是虚线、任务行有没有复选框、字号与行距怎么排。
/// 正文一个字都不改，它们照样会变：新建笔记 / 待办之后 `AppState.loadAll()` 重算
/// `resolvedKeys` 与任务表，而编辑器收到的正文还是同一份。
///
/// 单独成值是为了能一次比完：`updateNSView` 以前逐项比，`syncExternalText` 一短路就整块跳过。
struct EditorStyleSnapshot: Equatable {
    /// 已解析的引用目标键集合（`TextNormalizer.key`）。决定 `[[ ]]` 是实线链接还是灰色虚线。
    var resolvedKeys: Set<String> = []
    /// 当前笔记的未链接提及。点状下划线，`⌘⇧K` 转换。
    var mentions: [MentionDecoration] = []
    /// 外观设置：字号、行距、字体族。
    var appearance = AppearanceSettings()
    /// 字体装完后的重排计数。字体文件不在外观设置里，只比 `appearance` 会漏掉「装完字体」这一次。
    var fontRevision = 0
    /// 任务行判定表（标题 → 目标笔记、任务 id → 状态）。`nil` 表示这一面不认任务行。
    var taskTable: TaskRowTable?
    /// 标题级别上限。概念笔记与日记是 3（S03），剪藏阅读版 / 大纲是 6（issue #115）。
    var maxHeadingLevel: Int = MarkdownStyler.maxHeadingLevel
}

/// 一次 `updateNSView` 里外部正文做了什么。
///
/// 只回答「正文有没有真写进视图」，不回答「样式要不要重排」：两件事以前合在一个 Bool 里，
/// 于是「正文没变」把「解析结果变了」一起吞掉（issue #94）。
enum EditorTextSync: Equatable {
    /// 版本号没变：这一轮没有外部正文要处理。
    case none
    /// 版本号变了但正文一样：没写视图，撤销栈留着（`applyExternalText` 会清空它）。
    case unchanged
    /// 正文写进视图了。`applyExternalText` 已经重排过样式。
    case replaced
    /// 输入法组字中：排进队列，组合结束后再写。
    case deferred

    /// 正文是不是刚被整体替换过 —— 替换自己重排了，这一轮不必再排一遍。
    var wroteText: Bool { self == .replaced }
}

/// 这一轮要不要重排样式（issue #94）。
///
/// 正文没动、只有外部输入变了的那一次最要紧：新建笔记 / 待办之后 `resolvedKeys` 换了，
/// 跳过重排的后果是引用停在灰色虚线，切一篇再切回来才好。
enum EditorStyleRefresh {

    /// - Parameter textSync: 这一轮外部正文做了什么。
    /// - Parameter applied: 上一次重排时记下的外部输入。
    /// - Parameter incoming: 这一轮拿到的外部输入。
    ///
    /// 组字中（`.deferred`）也在这里判：正文还没落下，快照变了也照常交给 `restyle`，
    /// 那边有组合态的闸门，排不动就下一轮再来。
    static func needsRestyle(
        textSync: EditorTextSync,
        applied: EditorStyleSnapshot,
        incoming: EditorStyleSnapshot
    ) -> Bool {
        guard !textSync.wroteText else { return false }
        return applied != incoming
    }
}

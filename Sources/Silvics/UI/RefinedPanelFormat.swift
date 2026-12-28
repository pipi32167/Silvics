import Foundation

/// 精修稿右栏的显示规则（issue #100）。参数进、值出，不碰视图：这几条都能在单测里直接验。
enum RefinedPanelFormat {

    // MARK: - 连接片段

    /// 把索引里的原文片段变成只读文本：去掉可辨认的语法噪声，保留句子与引用。
    ///
    /// 数据源是 `Backlink.snippet` / `MentionOccurrence.snippet`（`contextSnippet`），
    /// 它们是**原文片段的字面**，`[[ ]]`、`## `、`#标签`、`**` 都在里面。面板用两层文字
    /// 讲「谁引用了这一条」：标题是来源，这一行是原文。语法符号在这里是噪声（精修稿
    /// `02-查看连接.png` 的片段里看不到 `[[ ]]` 与 `#写作方法`），句子和引用目标本身要留着。
    ///
    /// 规则：
    /// - `[[目标|显示名]]` → 显示名；`[[目标#小锚点]]` → `目标 › 小锚点`。引用目标要认得出来，
    ///   所以不从片段里删掉，只脱掉方括号。
    /// - `#标签` 整段去掉：标签是索引维度，不是这句话的内容。用 `TagScanner` 判，不自己写规则。
    /// - 行首与行内的 Markdown 标记（`## `、`> `、`- `、`1. `、待办方括号、分隔线、`**`、反引号、
    ///   链接/图片语法）折掉，只留文字。
    /// - 空白合并成单个空格并去首尾空白。片段为空就是空字符串，调用方据此不画那一段。
    static func snippet(_ raw: String) -> String {
        var text = raw
        for link in WikiScanner.scan(text).reversed() {
            let range = NSRange(link.range, in: text)
            let ns = text as NSString
            guard range.location >= 0, range.location + range.length <= ns.length else { continue }
            var replacement = link.display ?? link.target
            if let anchor = link.anchor, !anchor.isEmpty { replacement += " › " + anchor }
            text = ns.replacingCharacters(in: range, with: replacement)
        }
        for hit in TagScanner.scan(text).reversed() {
            let ns = text as NSString
            guard hit.range.location >= 0, hit.range.location + hit.range.length <= ns.length else { continue }
            text = ns.replacingCharacters(in: hit.range, with: " ")
        }
        text = replacing(text, patterns: [
            // `## 标题`：行首与片段中间（`contextSnippet` 会把换行压成空格）都要折。
            (#"(?m)(^|\s)#{1,6}\s+"#, "$1"),
            (#"(?m)^>\s?"#, ""),
            (#"(?m)(^|\s)(?:[-*+]|\d+\.)\s+(?:\[[ xX]\]\s+)?"#, "$1"),
            (#"(?m)^-{3,}$"#, ""),
            (#"\*\*([^*]+)\*\*"#, "$1"),
            (#"__([^_]+)__"#, "$1"),
            (#"`([^`]+)`"#, "$1"),
            (#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"),
            // 片段从 `[[` 中间被截断时会剩下半截方括号：此时已经不是引用，只留文字。
            (#"\[\[|\]\]"#, ""),
        ])
        return text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static func replacing(_ text: String, patterns: [(String, String)]) -> String {
        var result = text
        for (pattern, template) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }

    /// 这一条正文里还没建出来的引用（`outgoing` 里未解析的那几条）。
    ///
    /// 只认这一条自己的出链：`AppState.danglingTargets` 是整库的列表，拿它会把别的笔记
    /// 的悬空引用挂到当前笔记上。同一个标题只列一次（正文里可能引用它好几回）。
    static func danglingLinks(in outgoing: [NoteLink]) -> [NoteLink] {
        var seen = Set<String>()
        return outgoing
            .filter { $0.status != .resolved }
            .filter { seen.insert($0.rawTarget).inserted }
    }

    // MARK: - 侧栏范围计数

    /// 范围行右侧那一格。搜索时数的是命中数：范围总量这时和列表对不上，
    /// 看起来像「搜索坏了」（issue #100 的界面修整）。
    struct ScopeCount: Equatable {
        var value: Int
        /// `篇`（范围总量）或 `条命中`（搜索结果）。
        var suffix: String

        var text: String { "\(value) \(suffix)" }
    }

    /// - Parameters:
    ///   - scopeTotal: 当前范围的总量（「全部」「孤儿笔记」或某个标签的计数）。
    ///   - searchHits: 当前搜索命中几条。
    ///   - isSearching: 搜索框里有没有已提交的词。
    static func scopeCount(scopeTotal: Int, searchHits: Int, isSearching: Bool) -> ScopeCount {
        isSearching
            ? ScopeCount(value: searchHits, suffix: "条命中")
            : ScopeCount(value: scopeTotal, suffix: "篇")
    }

    /// 范围控件的可读说明（悬停与旁白共用）。屏幕上的标签允许省略，这里给全文：
    /// 标签名可以很长，`Text` 会按可用宽截断，读全要靠这条（issue #100）。
    static func scopeDescription(title: String, count: ScopeCount) -> String {
        "筛选范围与标签（当前\(title)，\(count.text)）"
    }

    // MARK: - 日记与剪藏的标题

    /// 正文列的大标题：日记的日期排成「2026 年 12 月 10 日」。
    ///
    /// 日记的标题就是日期（`YYYY-MM-DD`），直接摆上来读起来像文件名字。日期解析不出来
    /// （外部写坏的文件）时原样显示：不替用户改标题，也不编一个日期。
    static func journalTitle(day: String) -> String {
        guard let parts = dayParts(day) else { return day }
        return "\(parts.year) 年 \(parts.month) 月 \(parts.day) 日"
    }

    /// 侧栏日记行：概念稿用「12 月 10 日」，年份交给大标题。
    static func journalSidebarTitle(day: String) -> String {
        guard let parts = dayParts(day) else { return day }
        return "\(parts.month) 月 \(parts.day) 日"
    }

    /// 侧栏日记行的副信息：「周四 · 2 项未完成」。没有未完成项时只留星期。
    static func journalDetail(weekday: String, openTodoCount: Int) -> String {
        openTodoCount > 0 ? "\(weekday) · \(openTodoCount) 项未完成" : weekday
    }

    /// 剪藏标题下的来源行：站点 / 作者 / 发布日期，缺哪一段就不放。
    static func clipSource(site: String, author: String, published: String) -> String {
        [site, author, published]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// 批注右栏的时间标注（`yyyy-MM-dd HH:mm`）。纯函数，测试按固定时间戳验。
    static func annotationTime(_ ms: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    private static func dayParts(_ raw: String) -> (year: Int, month: Int, day: Int)? {
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return (year, month, day)
    }

    // MARK: - 大纲

    /// 大纲页签里点一条标题 → 编辑器跳转参数。
    ///
    /// `source` 带上点这一刻的正文：正文在别处变了，编辑器会按自己的既有判据丢掉这次跳转，
    /// 不会把插入点按旧偏移塞进新正文。
    static func outlineJump(to heading: OutlineHeading, in source: String) -> EditorOutlineJump {
        EditorOutlineJump(source: source, location: heading.range.location, movesCaret: true)
    }
}

/// 右栏四个页签的显示元数据（标题、图标、说明）。选择本身存 `AISettings.PanelTab`。
///
/// 标题与图标留在界面层：`AISettings` 只负责把选择落盘，不认识 SF Symbol。
/// 批注页签（issue #120）排在「大纲」之后、「AI」之前。
enum RefinedPanelTab: String, CaseIterable {
    case links
    case outline
    case annotations
    case ai

    /// 与设置里的页签一一对应。`details` 是旧名，界面上叫「连接」。
    var panel: AISettings.PanelTab {
        switch self {
        case .links: return .details
        case .outline: return .outline
        case .annotations: return .annotations
        case .ai: return .ai
        }
    }

    var title: String {
        switch self {
        case .links: return "连接"
        case .outline: return "大纲"
        case .annotations: return "批注"
        case .ai: return "AI"
        }
    }

    var symbolName: String {
        switch self {
        case .links: return "link"
        case .outline: return "list.bullet.indent"
        case .annotations: return "text.bubble"
        case .ai: return "sparkles"
        }
    }

    var help: String {
        switch self {
        case .links: return "反向链接、未链接提及、引用的笔记与悬空引用"
        case .outline: return "这篇笔记的 Markdown 标题，点一条跳到那一段"
        case .annotations: return "这篇笔记的批注：点引文跳到那段，点正文就地编辑"
        case .ai: return "向 AI 提问"
        }
    }

    /// 页签在各模块下的名字。剪藏的「详情」就是「资料」（来源、摘要、标签与被引用）。
    func title(for module: AppModule) -> String {
        self == .links && module == .clips ? "资料" : title
    }

    /// 页签图标。资料用信息标记，与连接区分开。
    func symbolName(for module: AppModule) -> String {
        self == .links && module == .clips ? "info.circle" : symbolName
    }

    /// 页签说明（悬停与旁白共用）。
    func help(for module: AppModule) -> String {
        self == .links && module == .clips
            ? "来源、摘要、标签、阅读状态与被引用记录"
            : help
    }

    /// 设置里的页签 → 界面页签。旧的 `details`、以及任何未知值都落在「连接」。
    static func tab(for panel: AISettings.PanelTab) -> RefinedPanelTab {
        switch panel {
        case .details: return .links
        case .outline: return .outline
        case .annotations: return .annotations
        case .ai: return .ai
        }
    }
}

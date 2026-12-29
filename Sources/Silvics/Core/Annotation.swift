import Foundation

/// 批注类型段的字段名。真相在 frontmatter 的 `annotation:` 段，`note.meta` 只是镜像。
///
/// 只记来源与选区锚点，不往原文插任何标记。选区位置是 UTF-16 单位，与 `NSRange` 一致。
enum AnnotationFields {
    static let namespace = "annotation"
    static let sourceId = "sourceId"
    static let sourceTitle = "sourceTitle"
    static let quote = "quote"
    static let prefix = "prefix"
    static let suffix = "suffix"
    static let location = "location"
    static let length = "length"

    /// 写进 frontmatter、被识别为已知键的字段。其余键按未知原样保留。
    static let allKeys = [sourceId, sourceTitle, quote, prefix, suffix, location, length]
}

/// 锚点候选（issue #121 / R05）：原文里所有可能出现 `quote` 的位置及上下文评分。
struct AnnotationAnchorCandidate: Equatable {
    var range: NSRange
    /// 与记录下来的 `prefix` / `suffix` 对上的字符数（越大越贴合原处）。
    var contextScore: Int
    /// 候选起点到旧 `location` 的距离。
    var distanceFromRecordedLocation: Int
    /// 候选与旧选区（`location` + `length`）是否重叠。
    var overlapsRecordedSelection: Bool
}

/// 一条批注的锚点：指向哪篇原文（`sourceId`）、选中的引文（`quote`）与上下文。
///
/// 锚点以 `quote` 为主，`location` 只作提示；`prefix` / `suffix` 用来在重复段落里区分
/// 原来那一处。定位与采集都是纯函数，不碰数据库也不碰界面。
struct AnnotationAnchor: Equatable, Sendable {
    var sourceId: String
    var sourceTitle: String
    var quote: String
    /// 引文前的原文（最多 `contextLength` 个 UTF-16 单元）。
    var prefix: String
    /// 引文后的原文（最多 `contextLength` 个 UTF-16 单元）。
    var suffix: String
    /// 选区起点，UTF-16 单位。
    var location: Int
    /// 选区长度，UTF-16 单位。
    var length: Int

    /// 采集上下文时前后各留多少 UTF-16 单元。
    static let contextLength = 32

    init(
        sourceId: String,
        sourceTitle: String,
        quote: String,
        prefix: String,
        suffix: String,
        location: Int,
        length: Int
    ) {
        self.sourceId = sourceId
        self.sourceTitle = sourceTitle
        self.quote = quote
        self.prefix = prefix
        self.suffix = suffix
        self.location = location
        self.length = length
    }

    /// 从类型段还原锚点。缺 `sourceId` 或 `quote` 时不成立，返回 nil。
    init?(metaFields: [String: String]) {
        guard let sourceId = metaFields[AnnotationFields.sourceId], !sourceId.isEmpty,
              let quote = metaFields[AnnotationFields.quote], !quote.isEmpty
        else { return nil }
        self.sourceId = sourceId
        self.sourceTitle = metaFields[AnnotationFields.sourceTitle] ?? ""
        self.quote = quote
        self.prefix = metaFields[AnnotationFields.prefix] ?? ""
        self.suffix = metaFields[AnnotationFields.suffix] ?? ""
        self.location = Int(metaFields[AnnotationFields.location] ?? "") ?? -1
        self.length = Int(metaFields[AnnotationFields.length] ?? "") ?? 0
    }

    /// 写进 frontmatter 的字段。键与值都稳定，同样的锚点必得同样的字节。
    var metaFields: [String: String] {
        [
            AnnotationFields.sourceId: sourceId,
            AnnotationFields.sourceTitle: sourceTitle,
            AnnotationFields.quote: quote,
            AnnotationFields.prefix: prefix,
            AnnotationFields.suffix: suffix,
            AnnotationFields.location: String(location),
            AnnotationFields.length: String(length),
        ]
    }

    // MARK: - 采集

    /// 从原文选区采出锚点。选区越界、为空或引文为空时返回 nil。
    ///
    /// 位置是 UTF-16 单位；上下文按组合字符序列对齐，不会把 emoji 之类的字符劈成两半。
    static func capture(
        in source: String,
        range: NSRange,
        sourceId: String,
        sourceTitle: String
    ) -> AnnotationAnchor? {
        let ns = source as NSString
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= ns.length else { return nil }
        let quote = ns.substring(with: range)
        guard !quote.isEmpty else { return nil }

        let rawStart = max(0, range.location - contextLength)
        let start = rawStart == 0 ? 0 : ns.rangeOfComposedCharacterSequence(at: rawStart).location
        let rawEnd = min(ns.length, NSMaxRange(range) + contextLength)
        var end = rawEnd
        if rawEnd < ns.length {
            let sequence = ns.rangeOfComposedCharacterSequence(at: rawEnd)
            if sequence.location < rawEnd { end = sequence.location }
        }

        let prefix = ns.substring(with: NSRange(location: start, length: range.location - start))
        let suffixLength = max(0, end - NSMaxRange(range))
        let suffix = ns.substring(with: NSRange(location: NSMaxRange(range), length: suffixLength))
        return AnnotationAnchor(
            sourceId: sourceId,
            sourceTitle: sourceTitle,
            quote: quote,
            prefix: prefix,
            suffix: suffix,
            location: range.location,
            length: range.length
        )
    }

    // MARK: - 定位

    /// 两个锚点是否指向同一处原文选区。忽略缓存的来源标题（原文改名后它可能过期）。
    func matchesSelection(of other: AnnotationAnchor) -> Bool {
        sourceId == other.sourceId
            && quote == other.quote
            && prefix == other.prefix
            && suffix == other.suffix
            && location == other.location
            && length == other.length
    }

    /// 当前原文里的全部候选（含重叠出现处），按位置升序。
    ///
    /// 重叠也要枚举：同一段文字里可重叠出现多处时，只找不重叠的那一处会把选区认错。
    func candidates(in source: String) -> [AnnotationAnchorCandidate] {
        let ns = source as NSString
        guard !quote.isEmpty, ns.length > 0 else { return [] }
        let recordedLength = length > 0 ? length : (quote as NSString).length
        let recordedRange = NSRange(location: max(0, location), length: max(0, recordedLength))
        return occurrences(of: quote, in: ns).map { range in
            AnnotationAnchorCandidate(
                range: range,
                contextScore: contextScore(for: range, in: ns),
                distanceFromRecordedLocation: location >= 0 ? abs(range.location - location) : Int.max,
                overlapsRecordedSelection: location >= 0
                    && NSIntersectionRange(range, recordedRange).length > 0
            )
        }
    }

    /// 候选判定（issue #121 / R05）：找不到 → `.unresolved`；能明确定位 → `.resolved`；
    /// 重复引文失去有效上下文、两处同样贴合 → `.ambiguous`，不按旧位置硬挂到另一段。
    ///
    /// 口径：
    /// - 只有一处候选：直接定位（没有歧义，不因上下文变了就失锚）。
    /// - 多处候选且采到过 `prefix` / `suffix`：必须有一处的上下文得分**唯一最高且大于 0**；
    ///   同分（含全 0）报歧义，宁可不画高亮、退回「待重新定位」。
    /// - 多处候选但没有采到任何上下文（旧锚点 `prefix`/`suffix` 都为空）：保持既有确认行为，
    ///   取离旧 `location` 最近的一处，还平手取靠前的一处。
    func resolution(in source: String) -> AnnotationAnchorResolution {
        let candidates = candidates(in: source)
        guard let first = candidates.first else { return .unresolved }
        guard candidates.count > 1 else { return .resolved(first.range) }

        let hasContext = !prefix.isEmpty || !suffix.isEmpty
        guard hasContext else {
            var best = first
            for candidate in candidates.dropFirst() {
                if candidate.distanceFromRecordedLocation < best.distanceFromRecordedLocation
                    || (candidate.distanceFromRecordedLocation == best.distanceFromRecordedLocation
                        && candidate.range.location < best.range.location) {
                    best = candidate
                }
            }
            return .resolved(best.range)
        }

        let scores = candidates.map(\.contextScore).sorted(by: >)
        let bestScore = scores[0]
        let secondScore = scores[1]
        guard bestScore > 0, bestScore > secondScore else {
            return .ambiguous(candidates.map(\.range))
        }
        let winner = candidates.first { $0.contextScore == bestScore } ?? first
        return .resolved(winner.range)
    }

    /// 在当前原文里定位引文，返回 UTF-16 的 `NSRange`。歧义或找不到返回 nil（待重新定位）。
    func resolvedRange(in source: String) -> NSRange? {
        resolution(in: source).range
    }

    /// 全文里所有 `quote` 出现处（允许重叠），按位置升序。
    private func occurrences(of quote: String, in ns: NSString) -> [NSRange] {
        guard !quote.isEmpty, ns.length > 0 else { return [] }
        var result: [NSRange] = []
        var cursor = 0
        while cursor < ns.length {
            let search = NSRange(location: cursor, length: ns.length - cursor)
            let found = ns.range(of: quote, options: [], range: search)
            guard found.location != NSNotFound else { break }
            result.append(found)
            // 允许重叠：相交的引文（例如「甲甲甲」里选后两个「甲」）也要进候选。
            // 从命中起点前进一个组合字符边界，而不是跳过整段引文或跳过两个单元。
            let next = NSMaxRange(ns.rangeOfComposedCharacterSequence(at: found.location))
            guard next > cursor, next < ns.length else { break }
            cursor = next
        }
        return result
    }

    /// 候选位置的上下文得分：`prefix` 与 `suffix` 各能对上多少个组合字符。
    ///
    /// 只比对锚点记录的有限上下文（最多 `prefix` / `suffix` 自身的 UTF-16 长度），
    /// 不把每个候选之前的整篇原文拷成字符串或数组；比对按组合字符序列前进，
    /// 窗口边界不会把 emoji 或组合字符劈成两半。
    private func contextScore(for candidate: NSRange, in ns: NSString) -> Int {
        var score = 0
        if !prefix.isEmpty {
            score += Self.commonSuffixLength(prefix, in: ns, before: candidate.location)
        }
        if !suffix.isEmpty {
            score += Self.commonPrefixLength(suffix, in: ns, from: NSMaxRange(candidate))
        }
        return score
    }

    /// `prefix` 与原文 `..<end` 末尾的公共后缀长度，最多比 `prefix` 的 UTF-16 长度。
    private static func commonSuffixLength(_ prefix: String, in ns: NSString, before end: Int) -> Int {
        let prefixNS = prefix as NSString
        var prefixEnd = prefixNS.length
        var sourceEnd = min(end, ns.length)
        let sourceLimit = max(0, sourceEnd - prefixNS.length)
        var count = 0
        while prefixEnd > 0, sourceEnd > sourceLimit {
            let pSeq = prefixNS.rangeOfComposedCharacterSequence(at: prefixEnd - 1)
            let sSeq = ns.rangeOfComposedCharacterSequence(at: sourceEnd - 1)
            // 两边都从组合字符末尾整块往前比；窗口边界切到一半就停，不拆字符。
            guard NSMaxRange(pSeq) == prefixEnd,
                  NSMaxRange(sSeq) == sourceEnd,
                  sSeq.location >= sourceLimit,
                  pSeq.length == sSeq.length,
                  ns.substring(with: sSeq) == prefixNS.substring(with: pSeq) else { break }
            count += 1
            prefixEnd = pSeq.location
            sourceEnd = sSeq.location
        }
        return count
    }

    /// `suffix` 与原文 `start...` 开头的公共前缀长度，最多比 `suffix` 的 UTF-16 长度。
    private static func commonPrefixLength(_ suffix: String, in ns: NSString, from start: Int) -> Int {
        let suffixNS = suffix as NSString
        var suffixStart = 0
        var sourceStart = max(0, min(start, ns.length))
        let sourceLimit = min(ns.length, sourceStart + suffixNS.length)
        var count = 0
        while suffixStart < suffixNS.length, sourceStart < sourceLimit {
            let pSeq = suffixNS.rangeOfComposedCharacterSequence(at: suffixStart)
            let sSeq = ns.rangeOfComposedCharacterSequence(at: sourceStart)
            guard pSeq.location == suffixStart,
                  sSeq.location == sourceStart,
                  NSMaxRange(pSeq) <= suffixNS.length,
                  NSMaxRange(sSeq) <= sourceLimit,
                  pSeq.length == sSeq.length,
                  ns.substring(with: sSeq) == suffixNS.substring(with: pSeq) else { break }
            count += 1
            suffixStart = NSMaxRange(pSeq)
            sourceStart = NSMaxRange(sSeq)
        }
        return count
    }
}

extension Note {
    /// 这条笔记是批注时的锚点；不是批注或类型段不完整时为 nil。
    var annotationAnchor: AnnotationAnchor? {
        guard type == NoteTypes.annotationID else { return nil }
        return AnnotationAnchor(metaFields: metaFields)
    }

    /// 只有高亮、没写文字的批注（正文为空）。
    var isPureHighlight: Bool {
        type == NoteTypes.annotationID && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 一条批注在界面上的定位状态（issue #120）。
///
/// 纯值：右侧面板与批注模块列表/范围共用，不碰 AppKit。
enum AnnotationPlacement: Equatable, Hashable {
    /// 原文还在，引文在原文里定位到了。
    case located(NSRange)
    /// 原文还在，但引文找不到了（待重新定位）。
    case pendingRelocation
    /// 原文已删除：批注独立保留，显示「原文已删除」。
    case sourceDeleted

    var isPending: Bool { self == .pendingRelocation }
    var isSourceDeleted: Bool { self == .sourceDeleted }

    /// 状态文案；定位成功时为 nil。
    var label: String? {
        switch self {
        case .located: return nil
        case .pendingRelocation: return "待重新定位"
        case .sourceDeleted: return "原文已删除"
        }
    }
}

extension AnnotationAnchor {
    /// 按原文正文（nil = 原文已删除）判这条批注落在哪。
    func placement(in source: String?) -> AnnotationPlacement {
        guard let source else { return .sourceDeleted }
        guard let range = resolvedRange(in: source) else { return .pendingRelocation }
        return .located(range)
    }
}

/// 锚点候选判定（issue #121 / R05）。
///
/// 重复引文、选区重叠、文本已变时，宁可不自动挂到别处（`.ambiguous`），
/// 也不凭旧位置硬凑到另一段。
enum AnnotationAnchorResolution: Equatable {
    case unresolved
    case resolved(NSRange)
    case ambiguous([NSRange])

    var range: NSRange? {
        if case .resolved(let range) = self { return range }
        return nil
    }
}

/// 编辑器高亮用的纯函数（issue #120 / AN16）。
///
/// 组字期间返回空数组：组字是进行中的编辑，正文中间会变而 `restyle` 必须让路（经验教训 13），
/// 按旧字符偏移画的高亮会停在错位置；组字结束后的补排按新正文重算并恢复。
enum AnnotationHighlights {
    /// 当前正文上要画高亮的区间（按起点升序）。
    static func ranges(
        anchors: [AnnotationAnchor],
        in source: String,
        isComposing: Bool
    ) -> [NSRange] {
        guard !isComposing else { return [] }
        return anchors
            .compactMap { $0.resolvedRange(in: source) }
            .sorted { $0.location < $1.location }
    }
}

/// 搜索结果里一个命中字段的上下文片段（issue #121 / R06）。
struct AnnotationSearchContext: Equatable {
    var field: SearchHitField
    /// 含命中关键词的上下文片段（关键词完整保留，不截半个词）。
    var context: String

    var label: String {
        switch field {
        case .title: return "标题"
        case .quote: return "引文"
        case .sourceTitle: return "来源"
        case .body: return "正文"
        }
    }

    var display: String { "\(label)：\(context)" }
}

/// 批注模块的一行（纯值）。`AppState` 组装，列表栏与新版侧栏只渲染。
struct AnnotationListRow: Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String
    var sourceId: String
    var sourceTitle: String
    var location: Int
    var placement: AnnotationPlacement
    /// 搜索命中的字段文案（命中标题 / 命中引文 / 命中来源 / 命中正文）；非搜索为空。
    var matchedLabels: [String]
    /// 搜索时每个命中字段的上下文（非搜索为空）。列表在 `detail` 下方逐行显示。
    var searchContexts: [AnnotationSearchContext] = []
}

/// 「按来源」分组的一组。
struct AnnotationSourceGroup: Identifiable, Equatable {
    var id: String
    var title: String
    var rows: [AnnotationListRow]
}

/// 批注模块列表的纯格式规则：摘要、来源/状态/命中文案、「按来源」分组。
enum AnnotationBrowse {

    /// 正文或引文压成一行摘要。空串返回空串。
    static func snippet(_ text: String, limit: Int = 48) -> String {
        let flat = text
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard flat.count > limit else { return flat }
        return String(flat.prefix(limit)) + "…"
    }

    /// 列表行副信息（一行）：
    /// 命中字段 → 状态 → 摘要（空正文写「纯高亮」）→ 来源（按来源分组时不重复）。
    /// 摘要排在来源前面：254 pt 侧栏里长来源标题会把摘要挤出省略号。
    static func detail(
        quote: String,
        body: String,
        sourceTitle: String,
        placement: AnnotationPlacement,
        matchedLabels: [String],
        groupedBySource: Bool
    ) -> String {
        let snippet = snippet(body.isEmpty ? quote : body)
        var pieces: [String] = []
        if !matchedLabels.isEmpty {
            pieces.append(matchedLabels.joined(separator: " / "))
        }
        if let status = placement.label {
            pieces.append(status)
        }
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pieces.append("纯高亮")
        }
        if !snippet.isEmpty {
            pieces.append(snippet)
        }
        if !groupedBySource, !sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pieces.append("来源：\(sourceTitle)")
        }
        return pieces.joined(separator: " · ")
    }

    /// 搜索时每个命中字段的上下文：来源、引文、正文（含标签）分别给一段含关键词的片段。
    static func searchContexts(
        query: String,
        matchedFields: [SearchHitField],
        body: String,
        quote: String,
        sourceTitle: String,
        tags: [String]
    ) -> [AnnotationSearchContext] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let tagText = tags.map { "#\($0)" }.joined(separator: " ")
        var result: [AnnotationSearchContext] = []
        for field in matchedFields {
            switch field {
            case .title:
                // 标题行本身已经显示命中词，不重复占一行。
                continue
            case .quote:
                guard !quote.isEmpty, quote.localizedCaseInsensitiveContains(q) else { continue }
                result.append(AnnotationSearchContext(
                    field: .quote,
                    context: matchContext(in: quote, query: q)
                ))
            case .sourceTitle:
                guard !sourceTitle.isEmpty, sourceTitle.localizedCaseInsensitiveContains(q) else { continue }
                result.append(AnnotationSearchContext(
                    field: .sourceTitle,
                    context: matchContext(in: sourceTitle, query: q)
                ))
            case .body:
                let text: String
                if body.localizedCaseInsensitiveContains(q) {
                    text = body
                } else if !tagText.isEmpty, tagText.localizedCaseInsensitiveContains(q) {
                    text = tagText
                } else if !quote.isEmpty, quote.localizedCaseInsensitiveContains(q) {
                    text = quote
                } else {
                    text = body.isEmpty ? quote : body
                }
                guard !text.isEmpty else { continue }
                result.append(AnnotationSearchContext(
                    field: .body,
                    context: matchContext(in: text, query: q)
                ))
            }
        }
        return result
    }

    /// 254 pt 列表一行约 16 个汉字：给「正文：」这类字段前缀（含冒号）与省略号留 4 字，
    /// 剩下的宽度先保证关键词整词不掉出单行。
    static let narrowRowCharBudget = 16
    static let contextPrefixChars = 4

    /// 取关键词周围的上下文片段，保证关键词完整出现在结果里，且关键词尽量靠前
    /// （254 pt 列表单行截断后仍能看出命中）。长关键词自动收短前导，避免开头上下文把它挤出可视宽度；
    /// 超长关键词允许在列表里折行或由外层省略号截断。
    static func matchContext(in text: String, query: String, leading: Int = 6, trailing: Int = 24) -> String {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !flat.isEmpty else { return "" }
        guard !q.isEmpty else {
            let maxChars = leading + trailing
            return flat.count > maxChars ? String(flat.prefix(maxChars)) + "…" : flat
        }
        let ns = flat as NSString
        let found = ns.range(of: q, options: [.caseInsensitive])
        guard found.location != NSNotFound else {
            let maxChars = leading + trailing
            return flat.count > maxChars ? String(flat.prefix(maxChars)) + "…" : flat
        }
        let keywordWidth = q.count
        let maxLeading = max(0, narrowRowCharBudget - contextPrefixChars - keywordWidth)
        let effectiveLeading = min(max(0, leading), maxLeading)
        var start = max(0, found.location - effectiveLeading)
        if start > 0 {
            let sequence = ns.rangeOfComposedCharacterSequence(at: start)
            if sequence.location < start { start = sequence.location }
        }
        var end = min(ns.length, NSMaxRange(found) + max(0, trailing))
        if end < ns.length {
            let sequence = ns.rangeOfComposedCharacterSequence(at: end)
            if sequence.location < end { end = max(NSMaxRange(found), sequence.location) }
        }
        var piece = ns.substring(with: NSRange(location: start, length: end - start))
        if start > 0 { piece = "…" + piece }
        if end < ns.length { piece += "…" }
        return piece
    }

    /// 搜索行的副信息：命中字段 → 状态 → 纯高亮标记 → 来源。上下文另由 `searchContexts` 给。
    ///
    /// 命中来源时上下文行已经给出完整的「来源：…」，254 pt 列表里 meta 再放一遍会被截成
    /// 半截重复前缀；这时来源串留给上下文，meta 只留命中字段与状态。
    static func searchDetail(
        body: String,
        sourceTitle: String,
        placement: AnnotationPlacement,
        matchedLabels: [String],
        groupedBySource: Bool
    ) -> String {
        var pieces: [String] = []
        if !matchedLabels.isEmpty {
            pieces.append(matchedLabels.joined(separator: " / "))
        }
        if let status = placement.label {
            pieces.append(status)
        }
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pieces.append("纯高亮")
        }
        let sourceShownInContext = matchedLabels.contains(SearchHitField.sourceTitle.label)
        if !groupedBySource, !sourceShownInContext,
           !sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pieces.append("来源：\(sourceTitle)")
        }
        return pieces.joined(separator: " · ")
    }

    /// 按来源分组：组按来源标题（空标题排最后）、来源 id 排序；组内按原文位置升序。
    static func sourceGroups(_ rows: [AnnotationListRow]) -> [AnnotationSourceGroup] {
        let grouped = Dictionary(grouping: rows, by: \.sourceId)
        return grouped.map { sourceId, rows in
            let title = rows.first?.sourceTitle ?? ""
            let sorted = rows.sorted { a, b in
                if a.location != b.location { return a.location < b.location }
                return a.id < b.id
            }
            return AnnotationSourceGroup(
                id: sourceId,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "未记录来源" : title,
                rows: sorted
            )
        }
        .sorted { a, b in
            let left = a.title == "未记录来源"
            let right = b.title == "未记录来源"
            if left != right { return !left }
            let order = a.title.localizedStandardCompare(b.title)
            if order != .orderedSame { return order == .orderedAscending }
            return a.id < b.id
        }
    }
}

/// 批注标题：从正文首句生成纯文本标题，重名时追加来源标题或序号。
///
/// 标题在创建时定下，之后正文编辑不自动改（用户仍可手改）。批注不套 `validateTitle`，
/// 但标题要能被 `[[ ]]` 引用，所以 `[ ] ( )` 换成全角。
enum AnnotationTitle {

    static let maxLength = 40
    static let fallback = "批注"

    /// 创建时定标题：首句 → 重名追加来源标题 → 仍重名加序号。
    static func finalize(
        body: String,
        quote: String,
        source: String,
        isTaken: (String) -> Bool
    ) -> String {
        let base = fromBody(body, quote: quote)
        return uniquify(base, source: clean(source), isTaken: isTaken)
    }

    /// 正文首句（去 Markdown 标记、压空白、截断）。没有正文时退回引文，再退回「批注」。
    static func fromBody(_ body: String, quote: String) -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let firstLine = trimmed.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
                .first.map(String.init) ?? trimmed
            let sentence = clean(firstSentence(of: stripBlockPrefixes(firstLine)))
            if !sentence.isEmpty { return truncate(sentence) }
            let whole = clean(trimmed)
            if !whole.isEmpty { return truncate(whole) }
        }
        let quoted = clean(quote)
        if !quoted.isEmpty { return truncate(quoted) }
        return fallback
    }

    /// 重名时追加来源标题；还重名追加序号。`isTaken` 只看标题键（大小写与全半角已归一）。
    static func uniquify(_ base: String, source: String, isTaken: (String) -> Bool) -> String {
        if !isTaken(TextNormalizer.key(base)) { return base }
        let candidate = source.isEmpty ? base : "\(base) · \(source)"
        if !isTaken(TextNormalizer.key(candidate)) { return candidate }
        var index = 2
        while index < 100 {
            let next = "\(candidate) (\(index))"
            if !isTaken(TextNormalizer.key(next)) { return next }
            index += 1
        }
        return "\(base) · \(Int(Date().timeIntervalSince1970 * 1000))"
    }

    /// 首句：到第一个句末标点（含换行）。标点不算进标题。
    static func firstSentence(of line: String) -> String {
        let terminators: Set<Character> = ["。", "！", "？", ".", "!", "?", "；", ";"]
        var out = ""
        for ch in line {
            if terminators.contains(ch) { break }
            out.append(ch)
        }
        let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
        // 整行以标点开头（「……」。）时别把整句丢了。
        return trimmed.isEmpty ? line : trimmed
    }

    /// 去掉行首的块级标记：`# 标题`、`> 引用`、`- 列表`、`1. 列表`。
    static func stripBlockPrefixes(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        while let first = text.first, "#>-*+".contains(first) {
            text.removeFirst()
        }
        text = text.trimmingCharacters(in: .whitespaces)
        if let dot = text.firstIndex(of: "."), text[text.startIndex..<dot].allSatisfy(\.isNumber),
           text.index(after: dot) < text.endIndex, text[text.index(after: dot)].isWhitespace {
            text = String(text[text.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    /// 去 Markdown 标记、换掉会破坏 `[[ ]]` 的字符、压空白。不截断。
    static func clean(_ raw: String) -> String {
        var text = stripBlockPrefixes(raw)
        // `[[目标|显示名]]` 取显示名，`[[目标]]` 取目标
        let ns = NSMutableString(string: text)
        for link in WikiScanner.scan(text).reversed() {
            let range = NSRange(link.range, in: text)
            guard NSMaxRange(range) <= ns.length else { continue }
            ns.replaceCharacters(in: range, with: link.display ?? link.target)
        }
        text = ns as String
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: "*", with: "")
        text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        text = text.replacingOccurrences(of: "[", with: "［")
        text = text.replacingOccurrences(of: "]", with: "］")
        text = text.replacingOccurrences(of: "(", with: "（")
        text = text.replacingOccurrences(of: ")", with: "）")
        return text
    }

    /// 截断到 `maxLength` 字以内（省略号算一个字）。超长时留 `maxLength - 1` 字再加 `…`。
    private static func truncate(_ text: String) -> String {
        guard text.count > maxLength else { return text }
        let head = String(text.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces)
        return head + "…"
    }
}

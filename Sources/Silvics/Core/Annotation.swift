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

    /// 在当前原文里定位引文，返回 UTF-16 的 `NSRange`。找不到返回 nil（锚点失效，待重新定位）。
    ///
    /// 顺序：
    /// 1. 旧 `location` 处正好还是 `quote` → 直接用（没动过的重复段落仍落在原来那一处）。
    /// 2. 全文找出所有 `quote` 出现处，按 `prefix` / `suffix` 匹配到的字符数择优；
    ///    分不出高下时取离旧 `location` 最近的一处，还平手取靠前的一处。
    func resolvedRange(in source: String) -> NSRange? {
        guard !quote.isEmpty else { return nil }
        let ns = source as NSString
        guard ns.length > 0 else { return nil }

        if location >= 0, length > 0, location + length <= ns.length,
           ns.substring(with: NSRange(location: location, length: length)) == quote {
            return NSRange(location: location, length: length)
        }

        let candidates = occurrences(of: quote, in: ns)
        guard let first = candidates.first else { return nil }
        guard candidates.count > 1 else { return first }

        var best = first
        var bestScore = contextScore(for: first, in: ns)
        var bestDistance = abs(first.location - location)
        for candidate in candidates.dropFirst() {
            let score = contextScore(for: candidate, in: ns)
            let distance = abs(candidate.location - location)
            if score > bestScore || (score == bestScore && distance < bestDistance) {
                best = candidate
                bestScore = score
                bestDistance = distance
            }
        }
        return best
    }

    /// 全文里所有不重叠的 `quote` 出现处，按位置升序。
    private func occurrences(of quote: String, in ns: NSString) -> [NSRange] {
        var result: [NSRange] = []
        var search = NSRange(location: 0, length: ns.length)
        while search.length > 0 {
            let found = ns.range(of: quote, options: [], range: search)
            guard found.location != NSNotFound else { break }
            result.append(found)
            let next = NSMaxRange(found)
            guard next < ns.length else { break }
            search = NSRange(location: next, length: ns.length - next)
        }
        return result
    }

    /// 候选位置的上下文得分：`prefix` 与 `suffix` 各能对上多少个字符。
    private func contextScore(for candidate: NSRange, in ns: NSString) -> Int {
        var score = 0
        if !prefix.isEmpty {
            let before = ns.substring(with: NSRange(location: 0, length: candidate.location))
            score += Self.commonSuffixLength(prefix, before)
        }
        if !suffix.isEmpty {
            let afterStart = NSMaxRange(candidate)
            let after = ns.substring(with: NSRange(location: afterStart, length: ns.length - afterStart))
            score += Self.commonPrefixLength(suffix, after)
        }
        return score
    }

    private static func commonSuffixLength(_ a: String, _ b: String) -> Int {
        let x = Array(a)
        let y = Array(b)
        var count = 0
        while count < x.count, count < y.count, x[x.count - 1 - count] == y[y.count - 1 - count] {
            count += 1
        }
        return count
    }

    private static func commonPrefixLength(_ a: String, _ b: String) -> Int {
        let x = Array(a)
        let y = Array(b)
        var count = 0
        while count < x.count, count < y.count, x[count] == y[count] {
            count += 1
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

    private static func truncate(_ text: String) -> String {
        guard text.count > maxLength else { return text }
        return String(text.prefix(maxLength)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

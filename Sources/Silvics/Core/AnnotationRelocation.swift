import Foundation

/// 选区校验失败的原因（issue #121）。纯值，不碰库与界面。
enum AnnotationSelectionIssue: Equatable {
    case emptySelection
    case sourceMissing
    case staleSelection
    case ambiguous

    var message: String {
        switch self {
        case .emptySelection:
            return "选中的是空白，不能用于批注。"
        case .sourceMissing:
            return "找不到来源笔记，无法关联这段文字。"
        case .staleSelection:
            return "原文已变化，选区不在原来的位置了，请重新选择文字。"
        case .ambiguous:
            return "选区在原文里对应多处，无法唯一确定；请多选一点上下文再重新关联。"
        }
    }
}

/// 批注选区的纯校验（issue #121）：新建与重新关联共用。
///
/// 新建只要求选区还在原文原位；重新关联额外要求新引文能被上下文唯一确定，
/// 上下文并列最高分时判歧义，绝不静默挑一处挂上去。
enum AnnotationRelocation {

    /// 锚点是否还压在原位上的同一段引文；返回原 UTF-16 区间。
    static func selectionRange(of anchor: AnnotationAnchor, in source: String) -> NSRange? {
        guard anchor.location >= 0, anchor.length > 0 else { return nil }
        let ns = source as NSString
        let range = NSRange(location: anchor.location, length: anchor.length)
        guard NSMaxRange(range) <= ns.length else { return nil }
        guard ns.substring(with: range) == anchor.quote else { return nil }
        return range
    }

    /// 新建批注前校验选区：空白、原文已变都不放行。
    static func verifyNew(anchor: AnnotationAnchor, in source: String) -> AnnotationSelectionIssue? {
        guard !anchor.quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .emptySelection
        }
        guard selectionRange(of: anchor, in: source) != nil else {
            return .staleSelection
        }
        return nil
    }

    /// 重新关联前校验：选区还在原位，且引文 + 上下文能唯一确定这一处。
    static func verifyRelocation(anchor: AnnotationAnchor, in source: String) -> AnnotationSelectionIssue? {
        if let issue = verifyNew(anchor: anchor, in: source) { return issue }
        guard let selected = selectionRange(of: anchor, in: source) else { return .staleSelection }
        let scored = scoredOccurrences(of: anchor, in: source)
        guard let bestScore = scored.map(\.score).max() else { return .staleSelection }
        let best = scored.filter { $0.score == bestScore }
        guard best.count == 1, best[0].range == selected else { return .ambiguous }
        return nil
    }

    /// 全文里 `quote` 的全部不重叠出现处及上下文得分。
    ///
    /// 口径与 `AnnotationAnchor` 的上下文计分一致（同样按 `prefix`/`suffix` 匹配字符数计分），
    /// 并且枚举重叠出现处。当前分支基线的 `AnnotationAnchor` 还没有合并 organize 的
    /// `candidates(in:)` / `resolution(in:)`，这里先保留一份独立实现；集成后由那份唯一口径替换。
    static func scoredOccurrences(
        of anchor: AnnotationAnchor,
        in source: String
    ) -> [(range: NSRange, score: Int)] {
        let ns = source as NSString
        guard !anchor.quote.isEmpty, ns.length > 0 else { return [] }
        var result: [(range: NSRange, score: Int)] = []
        var cursor = 0
        while cursor < ns.length {
            let search = NSRange(location: cursor, length: ns.length - cursor)
            let found = ns.range(of: anchor.quote, options: [], range: search)
            guard found.location != NSNotFound else { break }
            result.append((found, contextScore(anchor: anchor, candidate: found, in: ns)))
            // 允许重叠：相交的引文（例如「甲甲甲」里选后两个「甲」）也要进候选。
            // 从命中起点往后挪一个组合字符边界，而不是跳过整段引文。
            let next = NSMaxRange(ns.rangeOfComposedCharacterSequence(at: found.location))
            guard next > cursor else { break }
            cursor = next
        }
        return result
    }

    private static func contextScore(anchor: AnnotationAnchor, candidate: NSRange, in ns: NSString) -> Int {
        var score = 0
        if !anchor.prefix.isEmpty {
            let before = ns.substring(with: NSRange(location: 0, length: candidate.location))
            score += commonSuffixLength(anchor.prefix, before)
        }
        if !anchor.suffix.isEmpty {
            let afterStart = NSMaxRange(candidate)
            let after = ns.substring(with: NSRange(location: afterStart, length: ns.length - afterStart))
            score += commonPrefixLength(anchor.suffix, after)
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

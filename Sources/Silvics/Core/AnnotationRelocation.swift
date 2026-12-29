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
        guard anchor.resolvedRange(in: source) == selected else { return .ambiguous }
        return nil
    }

    /// 全文里 `quote` 的全部不重叠出现处及上下文得分。
    ///
    /// 口径与 `AnnotationAnchor.resolvedRange` 一致（同样按 `prefix`/`suffix` 匹配字符数计分），
    /// 那边不暴露分数，这里保留一份纯函数给歧义判定用。
    static func scoredOccurrences(
        of anchor: AnnotationAnchor,
        in source: String
    ) -> [(range: NSRange, score: Int)] {
        let ns = source as NSString
        guard !anchor.quote.isEmpty, ns.length > 0 else { return [] }
        var result: [(range: NSRange, score: Int)] = []
        var search = NSRange(location: 0, length: ns.length)
        while search.length > 0 {
            let found = ns.range(of: anchor.quote, options: [], range: search)
            guard found.location != NSNotFound else { break }
            result.append((found, contextScore(anchor: anchor, candidate: found, in: ns)))
            let next = NSMaxRange(found)
            guard next < ns.length else { break }
            search = NSRange(location: next, length: ns.length - next)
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

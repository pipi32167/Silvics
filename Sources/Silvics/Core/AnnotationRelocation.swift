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
    ///
    /// 判定口径唯一来源是 `AnnotationAnchor.candidates(in:)` / `resolution(in:)`：
    /// 重叠出现处也要进候选，多处且上下文并列最高分判歧义，绝不静默挂到另一处。
    static func verifyRelocation(anchor: AnnotationAnchor, in source: String) -> AnnotationSelectionIssue? {
        if let issue = verifyNew(anchor: anchor, in: source) { return issue }
        guard let selected = selectionRange(of: anchor, in: source) else { return .staleSelection }
        switch anchor.resolution(in: source) {
        case .resolved(let range) where range == selected:
            return nil
        case .ambiguous:
            return .ambiguous
        case .resolved, .unresolved:
            // 选区本身能被定位却不是唯一最高分选中它：宁可要求重新选择，不挂到别处。
            return .ambiguous
        }
    }

}

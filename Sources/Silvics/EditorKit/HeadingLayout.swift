import AppKit

/// 标题前缀（`#` 加其后空格）的呈现规则。
///
/// 前缀**永远**压到 ≈ 0 宽（对齐 Typora），标题正文从容器左缘开始，不再被 `##`
/// 顶出一个缩进（issue #8）。早先是「光标段落露源码」，代价是光标一进标题行整行右移 33 pt，
/// 写标题时每行都在横跳。压宽属性由 `Theme.compressedLinePrefix(_:)` 构造（与列表标记同一套），
/// 这里只回答「几级」与「源码模式下长什么样」。
enum HeadingLayout {

    /// 前缀里有几个 `#`。夹在 1–6：概念笔记只认 1–3 级（S03），剪藏源码态可到 6 级（issue #115）。
    static func level(ofMarker marker: String) -> Int {
        let hashes = marker.prefix(while: { $0 == "#" }).count
        return max(1, min(MarkdownStyler.clipMaxHeadingLevel, hashes))
    }

    /// 前缀是否落在光标段落里。只回答几何重叠：当前渲染**不再**据此露源码
    /// （前缀永远压宽，见类型注释），保留给调用点与用例做判定。
    static func isInCaret(_ marker: NSRange, caretParagraph: NSRange?) -> Bool {
        guard let caret = caretParagraph, caret.length > 0 else { return false }
        return marker.location < caret.location + caret.length
            && caret.location < marker.location + marker.length
    }

    /// 源码模式下的前缀：原标题字号 + 语法色，能看能改。
    static func visibleAttributes(forMarker marker: String) -> [NSAttributedString.Key: Any] {
        [
            .font: Theme.headingFont(level: level(ofMarker: marker)),
            .foregroundColor: Theme.syntaxMarkActive,
        ]
    }

}

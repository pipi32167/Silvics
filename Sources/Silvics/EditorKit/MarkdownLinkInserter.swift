import Foundation

/// ⌘K 把选区包成 Markdown 链接的一次编辑（issue #58 R1）。
///
/// 三条分支的落点都在这里算好，`Coordinator` 只负责写回正文与记撤销步。
struct MarkdownLinkEdit: Equatable {
    /// 要替换的区间（原正文坐标）。
    var range: NSRange
    /// 换成什么。
    var replacement: String
    /// 改完之后的选区（新正文坐标）。
    var selection: NSRange
}

/// ⌘K 的三种收尾行为。
enum MarkdownLinkInserter {

    /// 剪贴板里能当链接用的地址：http(s) 绝对地址，且不含空白。
    ///
    /// 「不含空白」是有意的：从网页上整段复制时，剪贴板里往往第一行是网址、
    /// 后面跟着正文。那种整段不是地址，塞进 `()` 会把链接写坏。
    /// 宁可留一对空括号让用户自己粘，也不要写出一条点不开的链接。
    static func webURL(from clipboard: String?) -> String? {
        guard let raw = clipboard else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: { $0.isWhitespace }) else { return nil }
        let lower = trimmed.lowercased()
        let scheme: String
        if lower.hasPrefix("https://") {
            scheme = "https://"
        } else if lower.hasPrefix("http://") {
            scheme = "http://"
        } else {
            return nil
        }
        guard lower.count > scheme.count else { return nil }
        return trimmed
    }

    /// 三种分支：
    /// - 有选区 + 剪贴板是地址 → `[选中文字](地址)`，选区停在文字上；
    /// - 有选区 + 剪贴板不是地址 → `[选中文字]()`，光标停在括号内，接着粘贴就是地址；
    /// - 没选区 → `[](地址)`，光标停在方括号内，接着输入就是标题。
    ///
    /// 返回 `nil` 表示选区越界，调用方不动正文。
    static func edit(selection: NSRange, text: String, clipboard: String?) -> MarkdownLinkEdit? {
        let ns = text as NSString
        guard selection.location >= 0, selection.length >= 0,
              selection.location + selection.length <= ns.length else { return nil }
        let url = webURL(from: clipboard) ?? ""
        let inner = ns.substring(with: selection)
        let innerLength = (inner as NSString).length

        guard innerLength > 0 else {
            // 没选区：`[](...)`，光标落在方括号里。
            return MarkdownLinkEdit(
                range: NSRange(location: selection.location, length: 0),
                replacement: "[](\(url))",
                selection: NSRange(location: selection.location + 1, length: 0)
            )
        }

        // 有选区：`[...](...)`。有地址时选区停在文字上，没有地址时光标进括号。
        let caret = url.isEmpty
            ? NSRange(location: selection.location + innerLength + 3, length: 0)
            : NSRange(location: selection.location + 1, length: innerLength)
        return MarkdownLinkEdit(
            range: selection,
            replacement: "[\(inner)](\(url))",
            selection: caret
        )
    }
}

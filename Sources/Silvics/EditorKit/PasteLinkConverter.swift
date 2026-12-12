import Foundation

/// 粘贴单条网址时自动转成 Markdown 链接（issue #102 第 8 条）。
///
/// 纯函数，不碰 AppKit、不抓网页：
/// - 剪贴板是不是**一条**带有效主机的 http(s) 地址；
/// - 落点能不能转（代码里、已有链接的任何位置都退回原生粘贴）；
/// - 转成什么（有选区用选中文字当标题；无选区留空标题，交给异步补）。
///
/// 转义按 CommonMark 的行内链接规则做：标签里的 `[` `]` `\`、地址里的 `(` `)` `<` `>` `\`
/// 都加反斜杠，解析回来与原文一致。所有区间都是 UTF-16 的 `NSRange`。
enum PasteLinkConverter {

    /// 空标题时异步补标题要用的两个区间（都是**改完之后**的正文坐标）。
    struct EmptyTitle: Equatable {
        /// `[` 与 `]` 之间。补标题就写在这里。
        var titleSlot: NSRange
        /// 整条 `[](地址)`。补之前用它确认这一处没被改过。
        var link: NSRange
    }

    struct Conversion: Equatable {
        var edit: MarkdownLinkEdit
        /// 剪贴板里的地址原文（未转义）。
        var url: String
        /// 只有「没选区」时才非 nil。
        var emptyTitle: EmptyTitle?
    }

    /// 剪贴板 → 可写的地址。`MarkdownLinkInserter.webURL` 先挡掉整段复制与非 http(s)，
    /// 这里再要求真有主机名（`https:///path`、`https://` 都不算）。
    static func webAddress(from clipboard: String?) -> String? {
        guard let raw = MarkdownLinkInserter.webURL(from: clipboard),
              let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        return raw
    }

    /// 判定这次粘贴要不要转。`nil` 表示交回原生粘贴。
    /// - Parameter linkRanges: 正文里已有的链接区间（`MarkdownStyler.analyze` 的
    ///   `markdownLinks + images`，含自动链接与图片说明）。
    static func conversion(
        clipboard: String?,
        text: String,
        selection: NSRange,
        codeBlocks: [NSRange],
        inlineCodes: [NSRange],
        linkRanges: [NSRange]
    ) -> Conversion? {
        guard let url = webAddress(from: clipboard) else { return nil }
        let ns = text as NSString
        guard selection.location >= 0, selection.length >= 0,
              selection.location + selection.length <= ns.length else { return nil }
        guard !intersectsCode(selection, codeBlocks: codeBlocks, inlineCodes: inlineCodes),
              !isInsideLinkDestination(selection, in: ns),
              !intersectsExistingLink(selection, linkRanges: linkRanges) else { return nil }

        let destination = escapeDestination(url)
        guard selection.length > 0 else {
            let replacement = "[](\(destination))"
            let link = NSRange(location: selection.location, length: (replacement as NSString).length)
            return Conversion(
                edit: MarkdownLinkEdit(
                    range: selection,
                    replacement: replacement,
                    selection: NSRange(location: selection.location + 1, length: 0)
                ),
                url: url,
                emptyTitle: EmptyTitle(
                    titleSlot: NSRange(location: selection.location + 1, length: 0),
                    link: link
                )
            )
        }

        let inner = ns.substring(with: selection)
        // 选区本身就是链接 / 自动链接，或者跨行：套进去只会写出坏链接。
        guard !inner.contains(where: { $0.isNewline }), !looksLikeMarkdownLink(inner) else { return nil }
        let replacement = "[\(escapeLabel(inner))](\(destination))"
        return Conversion(
            edit: MarkdownLinkEdit(
                range: selection,
                replacement: replacement,
                selection: NSRange(location: selection.location + (replacement as NSString).length, length: 0)
            ),
            url: url,
            emptyTitle: nil
        )
    }

    // MARK: - 落点

    /// 选区 / 插入点是否落在代码里。代码块按区间包含判，行内代码含两侧反引号。
    ///
    /// 宁可少转：边界上的误判只会退回原生粘贴，不会写出坏链接。
    static func intersectsCode(
        _ selection: NSRange,
        codeBlocks: [NSRange],
        inlineCodes: [NSRange]
    ) -> Bool {
        for range in codeBlocks + inlineCodes {
            if selection.length == 0 {
                if range.location <= selection.location,
                   selection.location < range.location + range.length { return true }
            } else if NSIntersectionRange(selection, range).length > 0 {
                return true
            }
        }
        return false
    }

    /// 选区 / 插入点是否压在已有的链接上（含图片与 `<url>` 自动链接）。
    ///
    /// 用解析出来的链接区间判，不靠 `](` 猜：标签里、`]` 与 `(` 之间、图片说明里
    /// 粘贴都会套出坏链接（`[参[](地址)考](旧地址)`，外层的 `]` 被吃掉后整条失效）。
    ///
    /// 边界按**严格内部**判：紧贴整条链接前后的插入点不算压上 —— 贴出来是两条并列链接，
    /// 与原生粘贴一致。
    static func intersectsExistingLink(_ selection: NSRange, linkRanges: [NSRange]) -> Bool {
        for range in linkRanges where range.length > 0 {
            if selection.length == 0 {
                if range.location < selection.location,
                   selection.location < range.location + range.length { return true }
            } else if NSIntersectionRange(selection, range).length > 0 {
                return true
            }
        }
        return false
    }

    /// 选区 / 插入点是否落在链接（或图片）的地址档 `]( ... )` 里。
    ///
    /// 与 `intersectsExistingLink` 并存的理由：解析器认不出、但结构上确实是地址档的写法
    /// （⌘K 刚造出的 `[]()`、空地址档）靠这条兜住。
    ///
    /// 这一档里粘贴地址是「填进去」，不是「再包一层链接」：用户刚用 ⌘K 造出 `[]()`
    /// 再往括号里粘地址，就该是原生粘贴。
    static func isInsideLinkDestination(_ selection: NSRange, in ns: NSString) -> Bool {
        guard let destination = linkDestinationRange(around: selection.location, in: ns) else { return false }
        if selection.length == 0 {
            return destination.location <= selection.location
                && selection.location <= destination.location + destination.length
        }
        return NSIntersectionRange(selection, destination).length > 0
    }

    /// 光标前面最近一个 `](` 起的那一档地址。反斜杠转义与括号配对都算进去。
    ///
    /// 只在同一行内闭合：块级链接定义（`[ref]: url`）不在这条路上，它也没有 `](`。
    static func linkDestinationRange(around location: Int, in ns: NSString) -> NSRange? {
        guard location > 0, location <= ns.length else { return nil }
        let head = NSRange(location: 0, length: location)
        let open = ns.range(of: "](", options: .backwards, range: head)
        guard open.location != NSNotFound else { return nil }

        var index = open.location + 2
        let start = index
        var depth = 0
        var escaped = false
        while index < ns.length {
            let unit = ns.character(at: index)
            if escaped { escaped = false; index += 1; continue }
            switch unit {
            case 0x5C: escaped = true
            case 0x28: depth += 1
            case 0x29:
                if depth == 0 {
                    guard index >= location else { return nil }
                    return NSRange(location: start, length: index - start)
                }
                depth -= 1
            case 0x0A:
                return nil
            default:
                break
            }
            index += 1
        }
        return nil
    }

    // MARK: - 转义

    /// 标签文本：`[` `]` `\` 加反斜杠。
    static func escapeLabel(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for character in raw {
            switch character {
            case "\\": out += "\\\\"
            case "[": out += "\\["
            case "]": out += "\\]"
            default: out.append(character)
            }
        }
        return out
    }

    /// 地址：`(` `)` `<` `>` `\` 加反斜杠。CommonMark 解析时会把反斜杠去回来。
    static func escapeDestination(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for character in raw {
            switch character {
            case "\\": out += "\\\\"
            case "(", ")", "<", ">": out += "\\\(character)"
            default: out.append(character)
            }
        }
        return out
    }

    /// 网页标题 → 可写进标签的一行文字：空白压成单空格、去首尾、转义。
    static func titleLabel(from raw: String) -> String {
        let collapsed = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return escapeLabel(collapsed)
    }

    /// 选区看着已经是一条 Markdown 链接 / 自动链接？是就不再套一层。
    static func looksLikeMarkdownLink(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">"), trimmed.count > 2 { return true }
        return trimmed.contains("](")
    }
}

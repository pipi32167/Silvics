import Foundation

/// 剪藏快照的纯字符串部分：解析标签、清洗不可信 DOM、封上离线 CSP。
///
/// 与 WebKit 无关，单测直接调。抓取与渲染在 `ClipWebCapture`，资源内联在
/// `ClipSnapshotInliner`。
enum ClipSnapshotHTML {

    // MARK: - 类型

    /// 一个开始标签里的属性。`value` 保留原文（实体不解码），写回时照原样输出。
    struct Attribute: Equatable {
        var name: String
        var value: String?
        var quote: Character?

        var lowercased: String { name.lowercased() }
    }

    /// 一个开始标签（不含结束标签、注释、DOCTYPE）。
    struct Tag: Equatable {
        /// 整个 `<...>` 在原文里的位置。
        var range: NSRange
        var name: String
        var attributes: [Attribute]

        func value(of name: String) -> String? {
            let target = name.lowercased()
            return attributes.first { $0.lowercased == target }?.value
        }
    }

    /// 一个 `<style>` 块。
    struct StyleBlock: Equatable {
        /// 整个 `<style …>…</style>` 的位置。
        var fullRange: NSRange
        var attributes: [Attribute]
        /// CSS 文本的位置（不含标签）。
        var contentRange: NSRange
    }

    // MARK: - 正则

    private static let tagPattern = #"<([a-zA-Z][a-zA-Z0-9:-]*)((?:[^>"']|"[^"]*"|'[^']*')*)>"#
    private static let attributePattern = #"(?is)([a-zA-Z_:][-a-zA-Z0-9_:.]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?"#
    private static let styleBlockPattern = #"(?is)<style\b((?:[^>"']|"[^"]*"|'[^']*')*)>(.*?)</style\s*>"#
    private static let textareaContentPattern = #"(?is)<textarea\b(?:[^>"']|"[^"]*"|'[^']*')*>(.*?)</textarea\s*>"#
    private static let textareaClearPattern = #"(?is)(<textarea\b(?:[^>"']|"[^"]*"|'[^']*')*>).*?(</textarea\s*>)"#

    private static let commentPattern = #"(?s)<!--.*?-->"#
    private static let pairedBannedPattern = #"(?is)<(script|noscript|iframe|object|applet|frameset|portal)\b[^>]*>.*?</\1\s*>"#
    private static let leftoverBannedPattern = #"(?is)</?(script|noscript|iframe|object|embed|applet|frame|frameset|base|portal|param)\b[^>]*>"#

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }

    private static let tagRegex = regex(tagPattern)
    private static let attributeRegex = regex(attributePattern)
    private static let styleBlockRegex = regex(styleBlockPattern)
    private static let textareaRegex = regex(textareaContentPattern)
    private static let textareaClearRegex = regex(textareaClearPattern)

    // MARK: - 正则辅助

    static func substring(_ text: String, _ range: NSRange) -> String {
        (text as NSString).substring(with: range)
    }

    static func fullRange(_ text: String) -> NSRange {
        NSRange(location: 0, length: (text as NSString).length)
    }

    /// 按位置倒序应用替换，避免前面的替换把后面的位置带偏。
    static func apply(_ replacements: [(NSRange, String)], to text: String) -> String {
        guard !replacements.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for (range, value) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            guard range.location != NSNotFound, NSMaxRange(range) <= mutable.length else { continue }
            mutable.replaceCharacters(in: range, with: value)
        }
        return mutable as String
    }

    static func removeMatches(_ pattern: String, in text: String) -> String {
        guard let regex = regex(pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, options: [], range: fullRange(text), withTemplate: "")
    }

    // MARK: - 解析

    static func parseAttributes(_ raw: String) -> [Attribute] {
        guard let regex = attributeRegex, !raw.isEmpty else { return [] }
        let text = raw as NSString
        var out: [Attribute] = []
        for match in regex.matches(in: raw, options: [], range: NSRange(location: 0, length: text.length)) {
            let name = text.substring(with: match.range(at: 1))
            var value: String?
            var quote: Character?
            if match.range(at: 2).location != NSNotFound {
                value = text.substring(with: match.range(at: 2))
                quote = "\""
            } else if match.range(at: 3).location != NSNotFound {
                value = text.substring(with: match.range(at: 3))
                quote = "'"
            } else if match.range(at: 4).location != NSNotFound {
                value = text.substring(with: match.range(at: 4))
            }
            out.append(Attribute(name: name, value: value, quote: quote))
        }
        return out
    }

    /// 扫描开始标签。`protected` 里的区间（`<style>`、`<textarea>` 的文本内容）不扫：
    /// 原文里的 `<` 写进样式或正文不是标签。
    static func tags(in text: String, excluding protected: [NSRange] = []) -> [Tag] {
        guard let regex = tagRegex else { return [] }
        let ns = text as NSString
        var out: [Tag] = []
        for match in regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            let range = match.range
            if protected.contains(where: { NSIntersectionRange($0, range).length > 0 }) { continue }
            let name = ns.substring(with: match.range(at: 1)).lowercased()
            let inner = ns.substring(with: match.range(at: 2))
            out.append(Tag(range: range, name: name, attributes: parseAttributes(inner)))
        }
        return out
    }

    static func styleBlocks(in text: String) -> [StyleBlock] {
        guard let regex = styleBlockRegex else { return [] }
        let ns = text as NSString
        var out: [StyleBlock] = []
        for match in regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            let inner = ns.substring(with: match.range(at: 1))
            out.append(StyleBlock(
                fullRange: match.range,
                attributes: parseAttributes(inner),
                contentRange: match.range(at: 2)
            ))
        }
        return out
    }

    /// `<style>` 与 `<textarea>` 的文本内容区间：它们里面的 `<` 不是标签。
    static func protectedRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        var out: [NSRange] = []
        if let regex = styleBlockRegex {
            for match in regex.matches(in: text, options: [], range: range) {
                out.append(match.range(at: 2))
            }
        }
        if let regex = textareaRegex {
            for match in regex.matches(in: text, options: [], range: range) {
                out.append(match.range(at: 1))
            }
        }
        return out
    }

    // MARK: - 写回

    /// 属性值需要重新加引号。原文里的引号与实体保持原样。
    static func quoted(_ value: String) -> String {
        if value.contains("\"") {
            if !value.contains("'") { return "'\(value)'" }
            return "\"\(value.replacingOccurrences(of: "\"", with: "&quot;"))\""
        }
        return "\"\(value)\""
    }

    static func renderTag(name: String, attributes: [Attribute]) -> String {
        var parts = [name]
        for attribute in attributes {
            if let value = attribute.value {
                parts.append("\(attribute.name)=\(quoted(value))")
            } else {
                parts.append(attribute.name)
            }
        }
        return "<" + parts.joined(separator: " ") + ">"
    }

    static func setAttribute(_ attributes: inout [Attribute], name: String, value: String) {
        let target = name.lowercased()
        if let index = attributes.firstIndex(where: { $0.lowercased == target }) {
            attributes[index].value = value
            attributes[index].quote = "\""
        } else {
            attributes.append(Attribute(name: name, value: value, quote: "\""))
        }
    }

    static func removeAttribute(_ attributes: inout [Attribute], name: String) {
        let target = name.lowercased()
        attributes.removeAll { $0.lowercased == target }
    }

    // MARK: - 危险地址

    /// 解开常见实体与空白，只用来判协议前缀，不拿它写回正文。
    static func decodeForSchemeCheck(_ raw: String) -> String {
        var text = raw
        let entities = [
            "&colon;": ":", "&tab;": " ", "&newline;": " ", "&nbsp;": " ",
            "&#58;": ":", "&#x3a;": ":", "&#X3A;": ":"
        ]
        for (key, value) in entities {
            text = text.replacingOccurrences(of: key, with: value, options: .caseInsensitive)
        }
        // 数字实体：&#NNN; / &#xNN;
        if let regex = try? NSRegularExpression(pattern: #"&#(x?)([0-9a-fA-F]+);"#, options: [.caseInsensitive]) {
            let ns = text as NSString
            var result = ""
            var cursor = 0
            for match in regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                let hex = ns.substring(with: match.range(at: 1)) == "x"
                let digits = ns.substring(with: match.range(at: 2))
                if let code = UInt32(digits, radix: hex ? 16 : 10), let scalar = UnicodeScalar(code) {
                    result.unicodeScalars.append(scalar)
                }
                cursor = NSMaxRange(match.range)
            }
            result += ns.substring(from: cursor)
            text = result
        }
        let scalars = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0) }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// 允许留在快照里的 `data:` 类型：我们自己内联出来的图片、字体、音视频。
    private static let allowedDataPrefixes = [
        "data:image/", "data:font/", "data:application/font", "data:application/x-font",
        "data:application/vnd.ms-fontobject", "data:application/octet-stream",
        "data:audio/", "data:video/"
    ]

    /// 链接、图片地址里可执行或可承载主动内容的协议。
    static func isDangerousURL(_ raw: String) -> Bool {
        let lower = decodeForSchemeCheck(raw).lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") || lower.hasPrefix("livescript:") {
            return true
        }
        if lower.hasPrefix("data:") {
            return !allowedDataPrefixes.contains { lower.hasPrefix($0) }
        }
        return false
    }

    private static func containsDangerousSrcset(_ raw: String) -> Bool {
        for candidate in raw.split(separator: ",") {
            let url = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
                .first.map(String.init) ?? ""
            if !url.isEmpty, isDangerousURL(url) { return true }
        }
        return false
    }

    // MARK: - 清洗

    /// 去掉主动内容（脚本、内嵌框架、对象、事件处理、meta refresh 等）与表单敏感值。
    ///
    /// 只做字符串层面的改写，结果仍是可以继续内联资源的 HTML。
    static func sanitize(_ html: String) -> String {
        var text = html
        text = removeMatches(commentPattern, in: text)
        // 成对禁元素跑两遍：一层套一层时第一遍去掉外层、第二遍收掉残留。
        for _ in 0..<2 { text = removeMatches(pairedBannedPattern, in: text) }
        text = removeMatches(leftoverBannedPattern, in: text)
        text = clearTextareaContent(text)

        let protected = protectedRanges(in: text)
        let list = tags(in: text, excluding: protected)
        var replacements: [(NSRange, String)] = []
        for tag in list {
            if let attributes = sanitize(tag: tag) {
                replacements.append((tag.range, renderTag(name: tag.name, attributes: attributes)))
            } else {
                replacements.append((tag.range, ""))
            }
        }
        return apply(replacements, to: text)
    }

    private static func clearTextareaContent(_ text: String) -> String {
        guard let regex = textareaClearRegex else { return text }
        return regex.stringByReplacingMatches(
            in: text,
            options: [],
            range: fullRange(text),
            withTemplate: "$1$2"
        )
    }

    /// 标量地址属性：出现危险协议就整条丢弃。懒加载地址属性也在内（快照里不能留脚本协议）。
    private static let singleURLAttributes: Set<String> = Set([
        "href", "src", "action", "formaction", "xlink:href", "poster", "background",
        "data", "cite", "longdesc", "usemap", "profile",
    ] + ClipImageSource.lazyAttributes)

    /// 多候选地址属性：任意一个候选是危险协议就整条丢弃。
    private static let srcsetURLAttributes: Set<String> = Set(ClipImageSource.srcsetAttributes)

    /// 原地重写一个标签的属性。返回 `nil` 表示整个标签丢掉。
    ///
    /// `<textarea>` 的文本内容归 `clearTextareaContent` 清；这里只摘属性里的敏感值。
    private static func sanitize(tag: Tag) -> [Attribute]? {
        let attrs = tag.attributes
        // meta http-equiv（refresh / 页面自带 CSP）整条丢掉：快照用自己的 CSP。
        if tag.name == "meta", attrs.contains(where: { $0.lowercased == "http-equiv" }) { return nil }
        // link 只留样式表与图标；preload / preconnect / manifest 等一律丢掉。
        if tag.name == "link" {
            let rel = (attrs.first { $0.lowercased == "rel" }?.value ?? "").lowercased()
            let tokens = rel.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(String.init)
            let keep = tokens.contains("stylesheet") || tokens.contains("icon") || tokens.contains("shortcut")
            if !keep { return nil }
        }
        // 隐藏域常放 CSRF 令牌，整条丢掉。
        if tag.name == "input" {
            let type = (attrs.first { $0.lowercased == "type" }?.value ?? "").lowercased()
            if type.trimmingCharacters(in: .whitespaces) == "hidden" { return nil }
        }

        var out: [Attribute] = []
        for attribute in attrs {
            let name = attribute.lowercased
            if name.hasPrefix("on") { continue }                      // 事件处理
            if name == "srcdoc" { continue }                         // iframe 内联文档
            if name == "ping" || name == "target" { continue }       // 点击外发与弹窗语义
            if name == "autofocus" { continue }
            if tag.name == "form", ["action", "method", "target", "enctype"].contains(name) { continue }
            if tag.name == "input", name == "value" || name == "checked" { continue }
            if tag.name == "option", name == "selected" { continue }
            if ["video", "audio", "source", "track"].contains(tag.name), name == "autoplay" { continue }
            if singleURLAttributes.contains(name),
               let value = attribute.value, isDangerousURL(value) {
                continue
            }
            if srcsetURLAttributes.contains(name),
               let value = attribute.value, containsDangerousSrcset(value) {
                continue
            }
            out.append(attribute)
        }
        return out
    }

    // MARK: - CSS 引用

    private static let cssURLPattern = #"(?is)url\(\s*(?:"([^"]*)"|'([^']*)'|([^)'"\s]*))\s*\)"#
    private static let cssImportPattern = #"(?is)@import\s+(?:url\(\s*(?:"([^"]*)"|'([^']*)'|([^)'"\s]+))\s*\)|"([^"]*)"|'([^']*)')\s*[^;]*;?"#

    private static func target(from match: NSTextCheckingResult, in text: NSString) -> String? {
        for index in 1..<match.numberOfRanges {
            let range = match.range(at: index)
            if range.location != NSNotFound {
                return cleanCSSTarget(text.substring(with: range))
            }
        }
        return nil
    }

    /// `style` 属性里的引号在 HTML 里是转义过的（`&quot;` / `&#39;`），
    /// outerHTML 拼出来的 `url(&quot;…&quot;)` 要先把引号剥回去，否则地址永远解不开。
    static func cleanCSSTarget(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotes = ["&quot;", "&#34;", "&#39;", "&apos;", "\"", "'"]
        var changed = true
        while changed {
            changed = false
            for quote in quotes {
                if value.hasPrefix(quote) {
                    value.removeFirst(quote.count)
                    changed = true
                }
                if value.hasSuffix(quote), value.count >= quote.count {
                    value.removeLast(quote.count)
                    changed = true
                }
            }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func importRanges(in css: String, ns: NSString) -> [NSRange] {
        guard let regex = regex(cssImportPattern) else { return [] }
        return regex.matches(in: css, options: [], range: NSRange(location: 0, length: ns.length)).map { $0.range }
    }

    /// CSS 里 `url(...)` 引用的地址。`@import` 里的地址不算（它们由 `cssImportTargets` 管）。
    static func cssURLTargets(in css: String) -> [String] {
        guard let regex = regex(cssURLPattern) else { return [] }
        let ns = css as NSString
        let imports = importRanges(in: css, ns: ns)
        var out: [String] = []
        for match in regex.matches(in: css, options: [], range: NSRange(location: 0, length: ns.length)) {
            if imports.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { continue }
            guard let value = target(from: match, in: ns), !value.isEmpty else { continue }
            let lower = value.lowercased()
            if lower.hasPrefix("data:") || lower.hasPrefix("#") || lower.hasPrefix("about:") { continue }
            out.append(value)
        }
        return out
    }

    /// CSS 里 `@import` 引用的样式表地址。
    static func cssImportTargets(in css: String) -> [String] {
        guard let regex = regex(cssImportPattern) else { return [] }
        let ns = css as NSString
        var out: [String] = []
        for match in regex.matches(in: css, options: [], range: NSRange(location: 0, length: ns.length)) {
            guard let value = target(from: match, in: ns), !value.isEmpty else { continue }
            let lower = value.lowercased()
            if lower.hasPrefix("data:") || lower.hasPrefix("about:") { continue }
            out.append(value)
        }
        return out
    }

    /// 把 CSS 里的 `url(...)` 交给 `transform` 改写；返回 `nil` 表示保留原文。
    static func replaceCSSURLs(_ css: String, _ transform: (String) -> String?) -> String {
        guard let regex = regex(cssURLPattern) else { return css }
        let ns = css as NSString
        let imports = importRanges(in: css, ns: ns)
        var replacements: [(NSRange, String)] = []
        for match in regex.matches(in: css, options: [], range: NSRange(location: 0, length: ns.length)) {
            if imports.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) { continue }
            guard let value = target(from: match, in: ns), !value.isEmpty, let replacement = transform(value) else { continue }
            replacements.append((match.range, replacement))
        }
        return apply(replacements, to: css)
    }

    /// 把 CSS 里的 `@import` 语句交给 `transform` 改写（返回空串表示删掉）。
    static func replaceCSSImports(_ css: String, _ transform: (String) -> String) -> String {
        guard let regex = regex(cssImportPattern) else { return css }
        let ns = css as NSString
        var replacements: [(NSRange, String)] = []
        for match in regex.matches(in: css, options: [], range: NSRange(location: 0, length: ns.length)) {
            guard let value = target(from: match, in: ns), !value.isEmpty else { continue }
            replacements.append((match.range, transform(value)))
        }
        return apply(replacements, to: css)
    }

    // MARK: - 封口

    /// 单文件离线快照的 CSP：外网、脚本、表单提交全禁，只放行内联样式与 data: 资源。
    static let contentSecurityPolicy = [
        "default-src 'none'",
        "img-src data:",
        "media-src data:",
        "font-src data:",
        "style-src 'unsafe-inline'",
        "base-uri 'none'",
        "form-action 'none'",
        "frame-src 'none'"
    ].joined(separator: "; ")

    private static let headOpenPattern = #"(?is)<head\b[^>]*>"#
    private static let htmlOpenPattern = #"(?is)<html\b[^>]*>"#

    /// 在文档最前面塞 charset、CSP 与 no-referrer。
    static func seal(_ html: String) -> String {
        let meta = "<meta charset=\"utf-8\">"
            + "<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy)\">"
            + "<meta name=\"referrer\" content=\"no-referrer\">"
        if let regex = regex(headOpenPattern),
           let match = regex.firstMatch(in: html, options: [], range: fullRange(html)) {
            let mutable = NSMutableString(string: html)
            mutable.insert(meta, at: NSMaxRange(match.range))
            return mutable as String
        }
        if let regex = regex(htmlOpenPattern),
           let match = regex.firstMatch(in: html, options: [], range: fullRange(html)) {
            let mutable = NSMutableString(string: html)
            mutable.insert("<head>\(meta)</head>", at: NSMaxRange(match.range))
            return mutable as String
        }
        return "<!DOCTYPE html><html><head>\(meta)</head><body>\(html)</body></html>"
    }
}

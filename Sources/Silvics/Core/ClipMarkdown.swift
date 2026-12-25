import Foundation

/// issue #119：HTML 正文转 Markdown 的纯工具（不联网、不读文件）。
///
/// 只在这里做三件事：URL 解析与协议过滤、Markdown 文本转义、代码/表格的语法包装。
/// 树遍历在 `ClipExtractor` 里做，避免把 HTMLTree 暴露出去。
enum ClipMarkdown {

    // MARK: - URL

    /// 链接目标：只保留 http(s)/mailto/tel；相对地址只在有 http(s) 最终 URL 时解析。
    /// 没有 baseURL（例如本地 HTML 文件导入）时相对地址一律返回 nil，绝不解析成 file://。
    static func linkDestination(_ raw: String, baseURL: URL?) -> String? {
        resolved(raw, baseURL: baseURL, allowedSchemes: ["http", "https", "mailto", "tel"])
    }

    /// 图片地址：只接受 http(s)（含由最终 URL 解析出来的相对地址）。
    static func imageDestination(_ raw: String, baseURL: URL?) -> String? {
        resolved(raw, baseURL: baseURL, allowedSchemes: ["http", "https"])
    }

    private static func resolved(_ raw: String, baseURL: URL?, allowedSchemes: Set<String>) -> String? {
        // 浏览器会忽略 URL 属性里的 tab/换行；前后空白也去掉。
        let value = raw
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\t", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        if value.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { return nil }

        if let range = schemeRange(in: value) {
            let scheme = value[range].lowercased()
            guard allowedSchemes.contains(scheme) else { return nil }
            guard let url = URL(string: value) else { return nil }
            if scheme == "http" || scheme == "https" {
                guard let host = url.host, !host.isEmpty else { return nil }
            }
            return url.absoluteString
        }

        guard let base = baseURL,
              let baseScheme = base.scheme?.lowercased(),
              baseScheme == "http" || baseScheme == "https",
              let baseHost = base.host, !baseHost.isEmpty,
              let url = URL(string: value, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return nil }
        return url.absoluteString
    }

    private static func schemeRange(in value: String) -> Range<String.Index>? {
        guard let colon = value.firstIndex(of: ":") else { return nil }
        let prefix = value[..<colon]
        guard let first = prefix.first, first.isASCII, first.isLetter else { return nil }
        for ch in prefix {
            guard ch.isASCII, ch.isLetter || ch.isNumber || ch == "+" || ch == "-" || ch == "." else { return nil }
        }
        return prefix.startIndex..<colon
    }

    /// Markdown 的链接/图片目标不能带会截断 `(...)` 的字符；转成百分号编码，
    /// 既保留原 URL 语义，也让 `ClipAttachments.imagePattern` 仍能匹配到远程图片。
    static func destination(_ url: String) -> String {
        var out = ""
        out.reserveCapacity(url.count)
        for scalar in url.unicodeScalars {
            switch scalar {
            case " ": out += "%20"
            case "(": out += "%28"
            case ")": out += "%29"
            case "<": out += "%3C"
            case ">": out += "%3E"
            case "\"": out += "%22"
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    // MARK: - 文本转义

    /// 行内文本转义：让网页里的字面量 `*`、`[`、`]`、`<` 等不被 Markdown 吃掉。
    /// 已解码的实体文本里若再有 `&lt;` 这种字面串，把 `&` 转义一次，避免渲染时二次解码。
    static func escapeInline(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        let chars = Array(raw)
        var out = ""
        out.reserveCapacity(raw.count + 8)
        for (index, ch) in chars.enumerated() {
            switch ch {
            case "\\", "*", "_", "`", "[", "]", "<":
                out.append("\\")
                out.append(ch)
            case "&":
                if index + 1 < chars.count {
                    let next = chars[index + 1]
                    if next == "#" || (next.isASCII && (next.isLetter || next.isNumber)) {
                        out.append("\\")
                    }
                }
                out.append(ch)
            default:
                out.append(ch)
            }
        }
        return out
    }

    /// 段落首字符若会被读成块级语法（标题、引用、列表、分隔线），补一个反斜杠。
    static func escapeBlockStart(_ line: String) -> String {
        guard let first = line.first else { return line }
        if ["#", ">", "-", "+", "="].contains(first) {
            return "\\" + line
        }
        if first.isASCII, first.isNumber {
            let prefix = line.prefix { $0.isASCII && $0.isNumber }
            if prefix.count <= 9, prefix.count < line.count {
                let next = line[line.index(line.startIndex, offsetBy: prefix.count)]
                if next == "." || next == ")" {
                    let after = line.index(after: line.index(line.startIndex, offsetBy: prefix.count))
                    if after == line.endIndex || line[after] == " " || line[after] == "\t" {
                        return String(prefix) + "\\" + String(line[after...])
                    }
                }
            }
        }
        return line
    }

    /// 压掉所有空白（含换行）并去掉首尾空白。用于标题、表格单元格等单行位置。
    static func collapseWhitespace(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        var pendingSpace = false
        var started = false
        for scalar in raw.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if started { pendingSpace = true }
            } else {
                if pendingSpace {
                    out.append(" ")
                    pendingSpace = false
                }
                out.unicodeScalars.append(scalar)
                started = true
            }
        }
        return out
    }

    /// 文本节点里的空白压成单个空格，但保留首尾那一个空格 —— 行内标签之间靠它区分有没有空格。
    static func normalizeTextNode(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        var out = ""
        out.reserveCapacity(raw.count)
        var pendingSpace = false
        for scalar in raw.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                pendingSpace = true
            } else {
                if pendingSpace {
                    out.append(" ")
                    pendingSpace = false
                }
                out.unicodeScalars.append(scalar)
            }
        }
        if pendingSpace { out.append(" ") }
        return out
    }

    /// 表格单元格里不该出现换行：压成空格；竖线转义，避免多分一列。
    static func tableCell(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
    }

    // MARK: - 代码

    /// 行内代码：选足够长的反引号围栏，内容里有反引号也能正确闭合。
    static func codeSpan(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        guard !normalized.isEmpty else { return "``" }
        var maxRun = 0
        var run = 0
        for ch in normalized {
            if ch == "`" {
                run += 1
                maxRun = max(maxRun, run)
            } else {
                run = 0
            }
        }
        let fence = String(repeating: "`", count: max(1, maxRun + 1))
        var body = normalized
        if body.hasPrefix("`") || body.hasSuffix("`") {
            body = " " + body + " "
        }
        return fence + body + fence
    }

    /// 只保留常见语言标记字符，防止 class 里的杂字进入围栏信息串。
    static func sanitizeLanguage(_ raw: String?) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "" }
        var out = ""
        for ch in raw {
            if ch.isASCII, ch.isLetter || ch.isNumber || "+#._-".contains(ch) {
                out.append(ch)
            } else {
                break
            }
        }
        return out
    }

    /// 围栏代码块：语言放开头，内容里的反引号不会截断围栏；缩进与空行原样保留。
    static func fencedCode(_ content: String, language: String?) -> String {
        var maxRun = 0
        var run = 0
        for ch in content {
            if ch == "`" {
                run += 1
                maxRun = max(maxRun, run)
            } else {
                run = 0
            }
        }
        let marker = String(repeating: "`", count: max(3, maxRun + 1))
        let info = sanitizeLanguage(language)
        let opening = info.isEmpty ? marker : marker + info
        let body = content.hasSuffix("\n") ? content : content + "\n"
        return opening + "\n" + body + marker
    }
}

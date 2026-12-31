import Foundation

/// HTML → 纯文本。自己写，不引第三方解析库。
///
/// 目标不是像素级还原网页，而是拿到「文章正文」：能读、能搜索、能交给模型。
/// 顺序：解码 → 去噪（结构 + 类名 + 链接密度）→ 选正文容器 → 块级转换 → 收尾。
///
/// 只靠正则删不干净：导航、作者卡、分享条、相关阅读、评论区往往在同一个
/// `<article>` 里。这里用一个最小 HTML 树，先剪枝再渲染。
enum ClipExtractor {

    struct Article: Equatable {
        var title: String = ""
        var site: String = ""
        var author: String = ""
        var published: String = ""
        var body: String = ""
        var quality: ClipContentQuality = .normal
    }

    /// 正文短于这个字数时提示可能被登录墙挡住。
    static let minBodyLength = 200

    // MARK: - 解码

    /// 按响应头或 `<meta charset>` 猜编码。顺序 UTF-8 → GB18030 → Latin-1。
    static func decode(_ data: Data, contentType: String? = nil) -> String {
        if let text = String(data: data, encoding: .utf8), !text.isEmpty {
            return text
        }
        // GB18030 覆盖 GBK 与 GB2312，中文站点常用。
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        if let text = String(data: data, encoding: gb18030), !text.isEmpty {
            return text
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - 抽取

    /// 页面里 `<script type="application/ld+json">` 给出的稿件元信息。
    struct JSONLDMetadata: Equatable {
        var title: String = ""
        var author: String = ""
        var published: String = ""
        var site: String = ""
        var articleBody: String = ""
    }

    static func extract(html rawInput: String, baseURL: URL? = nil) -> Article {
        (try? extractStrict(html: rawInput, baseURL: baseURL)) ?? Article()
    }

    /// 带站点分派与错误的抽取。`ClipIngest` 用它把登录墙 / 目标缺失映射成用户可读的错误。
    static func extractStrict(html rawInput: String, baseURL: URL? = nil) throws -> Article {
        let raw = strippingHiddenContentStyle(in: rawInput)
        switch ClipSiteExtractor.route(url: baseURL, rawHTML: raw) {
        case .generic:
            return extractGeneric(html: raw, baseURL: baseURL)
        case .xStatus(let id):
            return try ClipSiteExtractor.extractXStatus(html: raw, baseURL: baseURL, statusID: id)
        case .xArticle(let id):
            return try ClipSiteExtractor.extractXArticle(html: raw, baseURL: baseURL, articleID: id)
        case .wechat:
            return try ClipSiteExtractor.extractWeChat(html: raw, baseURL: baseURL)
        case .zhihuColumn(let id):
            return try ClipSiteExtractor.extractZhihuColumn(html: raw, baseURL: baseURL, articleID: id)
        case .zhihuAnswer(let id):
            return try ClipSiteExtractor.extractZhihuAnswer(html: raw, baseURL: baseURL, answerID: id)
        }
    }

    private static func extractGeneric(html raw: String, baseURL: URL?) -> Article {
        let wechat = isWeChatPage(raw)
        let structured = jsonLD(in: raw)

        var article = Article()
        article.title = pageTitle(in: raw, jsonLD: structured) ?? ""

        var site = metaContent(in: raw, key: "og:site_name")
            ?? metaContent(in: raw, key: "application-name") ?? ""
        if wechat, site.isEmpty || site == "微信公众平台",
           let nickname = wechatNickname(in: raw) {
            site = nickname
        }
        if site.isEmpty { site = structured.site }
        article.site = site

        var author = metaContent(in: raw, key: "article:author")
            ?? metaContent(in: raw, key: "og:article:author")
            ?? metaContent(in: raw, key: "author") ?? ""
        if wechat, author.isEmpty, let scriptAuthor = wechatAuthor(in: raw) {
            author = scriptAuthor
        }
        if author.isEmpty { author = structured.author }
        article.author = author

        var published = metaContent(in: raw, key: "article:published_time") ?? ""
        if wechat, published.isEmpty, let seconds = wechatPublishedSeconds(in: raw) {
            published = beijingDate(fromUnixSeconds: seconds) ?? ""
        }
        if published.isEmpty { published = structured.published }
        article.published = published

        let root = HTMLTree.parse(raw)
        HTMLTree.prune(root)
        let container = HTMLTree.chooseContainer(root)
        var body = postProcess(
            HTMLMarkdown.render(container, baseURL: baseURL),
            title: article.title,
            wechat: wechat
        )
        var quality: ClipContentQuality = .normal
        // JS 渲染的页面（如澎湃）静态 HTML 里没有正文，只剩页脚与许可证。
        // 判定标准不是长度，而是「有没有像正文的段落」；没有就退回摘要。
        if !looksLikeArticleBody(body),
           let description = metaContent(in: raw, key: "description")
            ?? metaContent(in: raw, key: "og:description"),
           looksLikeArticleBody(description) || description.count >= 40 {
            body = description
            quality = .summaryOnly
        }
        // JSON-LD 的 articleBody 只在现正文为空、不像正文或明显偏短时兜底。
        let structuredBody = normalizeWhitespace(decodeEntities(structured.articleBody))
        if !structuredBody.isEmpty {
            let useStructured: Bool
            if body.isEmpty {
                useStructured = true
            } else if !looksLikeArticleBody(body) {
                useStructured = structuredBody.count >= 200 && structuredBody.count > body.count
            } else {
                useStructured = structuredBody.count >= 200 && body.count < structuredBody.count / 2
            }
            if useStructured {
                body = structuredBody
                quality = .normal
            }
        }
        if quality == .normal {
            let folded = ClipSiteExtractor.hasTruncationControl(in: container)
                || ClipSiteExtractor.hasTruncationLine(in: body)
            if folded { quality = .suspectedTruncation }
        }
        article.body = dedupeRepeatedParagraphs(body)
        article.quality = quality
        return article
    }

    /// 只有正文的简化入口。兼容原有调用：不传 `baseURL` 时相对地址不解析。
    static func text(fromHTML raw: String, baseURL: URL? = nil) -> String {
        extract(html: raw, baseURL: baseURL).body
    }

    /// 只取网页标题：`og:title` 优先，其次 `<title>`。
    ///
    /// 与 `extract` 里的标题同一条规则，没有「正文像不像文章」的兜底 ——
    /// 粘贴链接补标题只要标题（issue #102 第 8 条），为它跑一遍正文抽取不值得。
    static func pageTitle(in raw: String) -> String? {
        pageTitle(in: raw, jsonLD: jsonLD(in: raw))
    }

    private static func pageTitle(in raw: String, jsonLD: JSONLDMetadata) -> String? {
        let structuredTitle = jsonLD.title.isEmpty ? nil : jsonLD.title
        let title = metaContent(in: raw, key: "og:title")
            ?? structuredTitle
            ?? firstMatch(in: raw, pattern: "(?is)<title[^>]*>(.*?)</title>").map(cleanText)
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return nil }
        return title
    }

    // MARK: - 收尾清理

    /// 行级收尾：去「[编辑]」、去社交/版权行、截掉相关阅读段、压空行。
    ///
    /// 输入已经是解码过的 Markdown。代码围栏与表格行先换成占位符：它们的内容
    /// （代码缩进、空行、表格竖线）不能被逐行清理碰到，最后原样换回来。
    static func postProcess(_ raw: String, title: String = "", wechat: Bool = false) -> String {
        let text = raw.replacingOccurrences(of: "\u{00a0}", with: " ")
        var protectedLines: [String: String] = [:]
        var lines = markdownLines(text, protected: &protectedLines)

        // 只剩标点、分隔符或纯数字的行没有信息（投票数、点赞数常单独成行）。
        lines = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if ["-", "·", "|", "—", "–", "+1", "＋1"].contains(trimmed) { return false }
            if trimmed.range(of: #"^[-•]?\s*[+＋]?\d+(\.\d+)?万?$"#, options: .regularExpression) != nil { return false }
            // 网易等站点的编辑署名：`杨秋子_NX4687`。
            if trimmed.range(of: #"^[^\s]+_N[A-Z0-9]{3,}$"#, options: .regularExpression) != nil { return false }
            // 发布时间：`2026-11-24 09:33:15`、`2026年11月24日 09:33 来源：…`。
            if trimmed.range(of: #"^\d{4}-\d{2}-\d{2}[ T]\d{1,2}:\d{2}(:\d{2})?$"#, options: .regularExpression) != nil { return false }
            if trimmed.range(of: #"^\d{4}年\d{1,2}月\d{1,2}日.*来源"#, options: .regularExpression) != nil { return false }
            if trimmed.range(of: #"^\d{2}:\d{2}(:\d{2})?$"#, options: .regularExpression) != nil { return false }
            // 面包屑：「国内新闻>正文」这类短行。
            if trimmed.contains(">"), trimmed.count < 40, !trimmed.hasPrefix(">"), !trimmed.hasPrefix("#") {
                return false
            }
            return true
        }

        // 微信模板噪声行：只在微信页面启用，避免误删普通站点的正文句子。
        if wechat {
            lines = lines.filter { !isWeChatNoiseLine($0) }
        }

        // 站点框架的固定行：频道名、正文标签、客户端引导。
        let uiLines: Set<String> = [
            "新闻中心", "正文", "首页", "查看更多", "更多", "反馈", "打开APP", "下载APP",
            "客户端", "相关新闻", "热点推荐", "返回顶部", "大字体", "小字体", "换一批",
        ]
        lines = lines.filter { line in
            let bare = line.trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#> -*\t"))
            return !uiLines.contains(bare)
        }

        // 制作人员、来源、编辑署名：短行里出现这些前缀就删。
        // 账号名常与「发布于…官方账号」重复：这里只记住名字，等标题去重后再删，
        // 否则正文开头的重复标题会顶在账号名前面，判断不到。
        var leadingAccountName: String?
        if let first = lines.firstIndex(where: { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }) {
            let name = lines[first].trimmingCharacters(in: .whitespaces)
            if name.count <= 20 {
                let window = lines[first...].prefix(4)
                if window.dropFirst().contains(where: { $0.contains("发布于") && $0.contains(name) }) {
                    leadingAccountName = name
                }
            }
        }

        let bylinePrefixes = [
            "策划：", "统筹：", "执笔：", "审校：", "视觉：", "出品：", "监制：",
            "编辑：", "责编：", "责任编辑：", "本文来源：", "来源：", "作者：",
            "记者：", "校对：", "原标题：", "Notice:", "问AI", "【编辑", "（编辑",
        ]
        lines = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("|") || trimmed.hasPrefix("｜") { return false }
            if trimmed.contains("发布于"), trimmed.contains("官方账号"), trimmed.count < 60 { return false }
            guard trimmed.count < 60 else { return true }
            return !bylinePrefixes.contains { trimmed.hasPrefix($0) }
        }

        // 站点自带的分享、关注、版权、推荐语。只在短行里删，避免误伤正文句子。
        let noisePhrases = [
            "微信扫码", "扫码分享", "分享到微博", "点击下方", "复制链接", "分享收藏",
            "责任编辑", "本文责编", "实习生", "校对：", "下载少数派", "关注 少数派",
            "公众号", "官方店铺", "位派友", "已充电", "利益相关声明", "Matrix 首页推荐",
            "文章代表作者个人观点", "未经授权", "转载请注明", "点击关注", "订阅我们",
            "Matrix 是少数派的写作社区", "上一页", "下一页", "上一篇", "下一篇",
            "上一节", "下一节", "返回顶部", "特别声明：", "免责声明：", "版权声明：",
            "增值电信业务经营许可证", "互联网新闻信息服务许可证", "信息网络传播视听节目许可证",
            "© 2014-", "上海东方报业", "ICP备", "公网安备",
        ]
        // 明确的站点声明/推广语，长短都删；其余噪声只删短行，避免误伤正文。
        let strongNoisePhrases = [
            "Matrix 是少数派的写作社区", "文章代表作者个人观点", "利益相关声明：",
            "微信扫码分享", "点击下方按钮可复制链接", "分享收藏举报",
        ]
        lines = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return true }
            if strongNoisePhrases.contains(where: { trimmed.contains($0) }) { return false }
            guard trimmed.count < 80 else { return true }
            return !noisePhrases.contains { trimmed.contains($0) }
        }

        // 正文里重复一遍标题时删掉第一处（站点常见 h1 + 正文标题两份）。
        if !title.isEmpty {
            let normalizedTitle = title
                .components(separatedBy: " - ").first?
                .trimmingCharacters(in: .whitespaces) ?? title
            if let firstHeading = lines.firstIndex(where: {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix("#")
            }) {
                let bare = lines[firstHeading]
                    .trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "# \t"))
                if bare == normalizedTitle || normalizedTitle.hasPrefix(bare) && bare.count >= 8 {
                    lines.remove(at: firstHeading)
                }
            }
        }

        // 正文开头可能还有标题行；在前三个非空行里找账号名，找到就删。
        if let name = leadingAccountName {
            let candidates = lines.indices
                .filter { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
                .prefix(3)
            if let hit = candidates.first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == name }) {
                lines.remove(at: hit)
            }
        }

        // 开头是站点推荐语、编者按或声明时，跳到下一个标题，别把推广段落当正文。
        let leadNoise = ["Matrix 首页推荐", "编者按", "编辑按", "利益相关声明", "特别声明", "推荐语", "写在前面"]
        if let firstIndex = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let firstLine = lines[firstIndex].trimmingCharacters(in: .whitespaces)
            let bare = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "#> -*\t"))
            if leadNoise.contains(where: { bare == $0 || bare.hasPrefix($0) }),
               let nextHeading = lines[(firstIndex + 1)...].firstIndex(where: {
                   $0.trimmingCharacters(in: .whitespaces).hasPrefix("#")
               }) {
                lines = Array(lines[nextHeading...])
            }
        }

        // 相关阅读 / 评论区之后的内容不是文章正文。
        let stopHeadings = [
            "相关阅读", "推荐阅读", "延伸阅读", "相关文章", "热门评论", "评论区",
            "猜你喜欢", "你可能还喜欢", "更多阅读", "本文标签", "版权声明",
            "免责声明", "特别声明", "本文来自", "往期推荐",
        ]
        let stopPrefixes = [
            "更多精彩内容请进入", "【编辑", "（编辑", "专题：", "国内新闻精选",
            "TA的文章", "相关专题", "热门推荐",
        ]
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let bare = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "#> -*\t"))
            if stopPrefixes.contains(where: { bare.hasPrefix($0) }) {
                lines = Array(lines[0..<index])
                break
            }
            guard trimmed.hasPrefix("#") || bare.count <= 12 else { continue }
            if stopHeadings.contains(where: { bare == $0 || bare.hasPrefix($0 + " ") || bare.hasPrefix($0 + "：") }) {
                lines = Array(lines[0..<index])
                break
            }
        }

        // 微信文末的作者简介、期刊简介与版权推广段：按固定开头截断，别留着当头尾噪声。
        if wechat, let cut = weChatTailCutIndex(in: lines) {
            lines = Array(lines[0..<cut])
        }

        // 末尾连续的无标点短行，多是站点标签或导航（维基的「概念 / 学习软件 / 践行和研究者」）。
        // 短行之间夹着空行也算连续。
        var end = lines.count
        while end > 0, lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        var start = end
        var navCount = 0
        var cursor = end - 1
        while cursor >= 0 {
            let trimmed = lines[cursor].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { cursor -= 1; continue }
            if isTrailingNavLine(lines[cursor]) {
                navCount += 1
                start = cursor
                cursor -= 1
                continue
            }
            break
        }
        if navCount >= 2 { lines.removeSubrange(start..<end) }

        var out: [String] = []
        var blankRun = 0
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                blankRun += 1
                if blankRun > 1 { continue }
            } else {
                blankRun = 0
            }
            out.append(line)
        }
        var result = dedupeRepeatedParagraphs(
            out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        )
        for (token, original) in protectedLines {
            result = result.replacingOccurrences(of: token, with: original)
        }
        return result
    }

    /// 把渲染后的 Markdown 拆行；围栏代码块（含引用/列表里的）与表格行先换成唯一占位符。
    /// 其余行只压行内空白，保留行首缩进（嵌套列表靠它）。
    private static func markdownLines(_ text: String, protected: inout [String: String]) -> [String] {
        let rawLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var inFence = false
        var fenceMarker = ""
        var out: [String] = []
        out.reserveCapacity(rawLines.count)

        for line in rawLines {
            let structure = structuralMarkdownLine(line)
            var protect = false
            if inFence {
                protect = true
                if structure == fenceMarker { inFence = false }
            } else if structure.hasPrefix("```") {
                protect = true
                fenceMarker = String(structure.prefix(while: { $0 == "`" }))
                inFence = true
            } else if structure.hasPrefix("|") {
                protect = true
            }

            if protect {
                let token = "\u{E000}" + UUID().uuidString + "\u{E001}"
                protected[token] = line
                out.append(token)
                continue
            }

            let leading = line.prefix { $0 == " " || $0 == "\t" }
            let rest = line.dropFirst(leading.count)
            let body = rest.split(whereSeparator: { $0 == " " || $0 == "\t" })
                .joined(separator: " ")
                .replacingOccurrences(of: "[编辑]", with: "")
            if body.isEmpty {
                out.append("")
            } else {
                out.append(String(leading) + body)
            }
        }
        return out
    }

    /// 去掉行首空白与引用前缀 `>`，用来识别围栏/表格。只在结构识别时用，不参与内容输出。
    private static func structuralMarkdownLine(_ line: String) -> String {
        var rest = Substring(line)
        func stripSpaces() {
            while let ch = rest.first, ch == " " || ch == "\t" { rest = rest.dropFirst() }
        }
        stripSpaces()
        while rest.first == ">" {
            rest = rest.dropFirst()
            stripSpaces()
        }
        return String(rest)
    }

    /// 微信模板 UI 行：长句只删明确的固定模板，短词只认整行，避免误删正文里的「去阅读」。
    private static func isWeChatNoiseLine(_ raw: String) -> Bool {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return false }
        if line.hasPrefix("在小说阅读器读本章") { return true }
        if line == "去阅读" { return true }
        if line.hasPrefix("微信扫一扫") { return true }
        if line.hasPrefix("点击文末阅读原文") { return true }
        if line.hasPrefix("点击识别二维码") { return true }
        return false
    }

    /// 微信文末推广段的截断点：命中固定前缀后，后面全是公众号 / 期刊模板内容。
    private static func weChatTailCutIndex(in lines: [String]) -> Int? {
        let prefixes = [
            "作者简介：", "作者简介:", "文章来源：", "文章来源:",
            "本文由施普林格", "© ", "©", "自然合作｜", "Nature Portfolio出版包括",
            "《科技导报》创刊于", "免责声明：", "版权声明：",
        ]
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if prefixes.contains(where: { line.hasPrefix($0) }) { return index }
            // 《自然》技术特写是 Nature 的推广栏目：只有同段紧跟期刊简介时才把它当截断点。
            if line == "自然技术特写" {
                let following = lines[(index + 1)...]
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .prefix(2)
                if following.contains(where: {
                    $0.contains("技术特写") && ($0.hasPrefix("《自然》") || $0.hasPrefix("2026年"))
                }) {
                    return index
                }
            }
        }
        return nil
    }

    /// 响应式双布局会把同一串连续段落再放一遍。只删「连续 ≥2 个不同段落、总字数 ≥ 40」
    /// 的重复串：单段复述、短列表不动。
    static func dedupeRepeatedParagraphs(_ body: String) -> String {
        guard body.contains("\n\n") else { return body }
        var paragraphs = body.components(separatedBy: "\n\n")
        while true {
            guard paragraphs.count >= 4 else { break }
            var seen: [ParagraphPairKey: [Int]] = [:]
            var removed = false
            var j = 0
            while j + 1 < paragraphs.count {
                let key = ParagraphPairKey(first: paragraphs[j], second: paragraphs[j + 1])
                if var starts = seen[key] {
                    var matched = false
                    for i in starts.reversed() {
                        let maxLength = min(j - i, paragraphs.count - j)
                        var length = 0
                        while length < maxLength, paragraphs[i + length] == paragraphs[j + length] {
                            length += 1
                        }
                        let unit = paragraphs[i..<(i + length)]
                        let hasDistinctParagraphs = unit.contains(where: { $0 != paragraphs[i] })
                        if length >= 2, hasDistinctParagraphs,
                           unit.joined(separator: "\n\n").count >= 40 {
                            paragraphs.removeSubrange(j..<(j + length))
                            matched = true
                            removed = true
                            break
                        }
                    }
                    if matched { break }
                    starts.append(j)
                    seen[key] = starts
                } else {
                    seen[key] = [j]
                }
                j += 1
            }
            if !removed { break }
        }
        return paragraphs.joined(separator: "\n\n")
    }

    private struct ParagraphPairKey: Hashable {
        let first: String
        let second: String
    }

    /// 末尾导航行的判定：短、无句末标点、不是列表/标题/引用/表格/图片。
    private static func isTrailingNavLine(_ raw: String) -> Bool {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, line.count <= 12 else { return false }
        if line.hasPrefix("#") || line.hasPrefix("-") || line.hasPrefix(">") || line.hasPrefix("|") { return false }
        if line.hasPrefix("![") || line.hasPrefix("[") || line.hasPrefix("```") { return false }
        if line.hasPrefix("http") { return false }
        if line.range(of: #"^\d+[.)]\s"#, options: .regularExpression) != nil { return false }
        let terminal = CharacterSet(charactersIn: "。！？.!?：:；;，,")
        if line.unicodeScalars.last.map({ terminal.contains($0) }) ?? false { return false }
        return true
    }

    /// 正文是否像文章：按总字数判断（阈值 100），短行列表、表格、代码也算正文。
    /// 旧实现只数单行 ≥40 字的行，会把结构化短行正文误判成页脚而让 description 覆盖。
    static func looksLikeArticleBody(_ text: String) -> Bool {
        let bodyChars = text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined()
            .count
        return bodyChars >= 100
    }

    // MARK: - 元信息

    static func metaContent(in html: String, key: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: key)
        // property/content 两种顺序都要认
        let patterns = [
            "(?is)<meta[^>]*property=[\"']\(escaped)[\"'][^>]*content=[\"']([^\"']*)[\"']",
            "(?is)<meta[^>]*content=[\"']([^\"']*)[\"'][^>]*property=[\"']\(escaped)[\"']",
            "(?is)<meta[^>]*name=[\"']\(escaped)[\"'][^>]*content=[\"']([^\"']*)[\"']",
            "(?is)<meta[^>]*content=[\"']([^\"']*)[\"'][^>]*name=[\"']\(escaped)[\"']",
        ]
        for pattern in patterns {
            if let value = firstMatch(in: html, pattern: pattern) {
                let cleaned = decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        return nil
    }

    // MARK: - 微信公众号

    /// 微信公众号页面：`og:site_name` 固定为微信公众平台，或正文容器是 `js_content`。
    static func isWeChatPage(_ raw: String) -> Bool {
        if metaContent(in: raw, key: "og:site_name") == "微信公众平台" { return true }
        return raw.range(
            of: #"id\s*=\s*["']js_content["']"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// `js_content` 默认只有 `visibility: hidden; opacity: 0`，靠页面 JS 才显示。
    /// 只去掉这两类声明，其余 style 原样保留；不处理的话尊重 hidden 的抽取器会整篇失败。
    static func strippingHiddenContentStyle(in html: String) -> String {
        let pattern = #"(?is)<[a-zA-Z][^>]*\bid\s*=\s*["']js_content["'][^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return html }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return html }
        let out = NSMutableString(string: html)
        for match in matches.reversed() {
            let tag = ns.substring(with: match.range)
            let cleaned = cleaningHiddenDeclarations(inTag: tag)
            if cleaned != tag { out.replaceCharacters(in: match.range, with: cleaned) }
        }
        return out as String
    }

    private static func cleaningHiddenDeclarations(inTag tag: String) -> String {
        let pattern = #"(?is)(\bstyle\s*=\s*)(["'])(.*?)\2"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return tag }
        let ns = tag as NSString
        let matches = regex.matches(in: tag, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return tag }
        let out = NSMutableString(string: tag)
        for match in matches.reversed() {
            guard match.numberOfRanges >= 4, let valueRange = Range(match.range(at: 3), in: tag) else { continue }
            let styleValue = String(tag[valueRange])
            let kept = styleValue.split(separator: ";", omittingEmptySubsequences: true).compactMap { declaration -> String? in
                let text = declaration.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                let parts = text.split(separator: ":", maxSplits: 1).map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                }
                if parts.count == 2 {
                    if parts[0] == "visibility", parts[1] == "hidden" || parts[1] == "collapse" { return nil }
                    if parts[0] == "opacity", let value = Double(parts[1]), value == 0 { return nil }
                }
                return text
            }.joined(separator: "; ")
            out.replaceCharacters(in: match.range(at: 3), with: kept)
        }
        return out as String
    }

    /// 公众号真实名字写在 `var nickname = htmlDecode("...")`，`og:site_name` 是「微信公众平台」。
    static func wechatNickname(in raw: String) -> String? {
        wechatScriptString(in: raw, variable: "nickname")
    }

    /// 作者兜底：多数页还有 meta，脚本里的 `var author = "..."` 只在 meta 缺失时用。
    static func wechatAuthor(in raw: String) -> String? {
        wechatScriptString(in: raw, variable: "author")
    }

    private static func wechatScriptString(in raw: String, variable: String) -> String? {
        let name = NSRegularExpression.escapedPattern(for: variable)
        let pattern = #"(?is)\bvar\s+"# + name + #"\s*=\s*(?:htmlDecode\s*\(\s*)?["']([^"']*)["']"#
        guard let value = firstMatch(in: raw, pattern: pattern) else { return nil }
        let cleaned = decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 发布日期只在 `var ct = "1773223465"`（Unix 秒）。按东八区转 `yyyy-MM-dd`。
    static func wechatPublishedSeconds(in raw: String) -> TimeInterval? {
        guard let value = firstMatch(in: raw, pattern: #"(?is)\bvar\s+ct\s*=\s*["']?(\d{9,12})["']?"#) else { return nil }
        return TimeInterval(value)
    }

    static func beijingDate(fromUnixSeconds seconds: TimeInterval) -> String? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    // MARK: - JSON-LD

    private static let jsonLDArticleTypes: Set<String> = [
        "article", "newsarticle", "blogposting", "scholarlyarticle", "report",
    ]

    /// 读所有 `<script type="application/ld+json">`，提取稿件的标题 / 作者 / 日期 / 站点 / 正文。
    /// 任一脚本 JSON 解析失败都静默忽略，不影响主流程。
    static func jsonLD(in html: String) -> JSONLDMetadata {
        var out = JSONLDMetadata()
        let pattern = #"(?is)<script\b[^>]*\btype\s*=\s*["']?\s*application/ld\+json\s*["']?[^>]*>(.*?)</script\s*>"#
        for block in matches(html, pattern: pattern) {
            guard let data = block.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) else { continue }
            var objects: [[String: Any]] = []
            collectJSONLDObjects(root, into: &objects)
            for object in objects where isJSONLDArticleType(object["@type"]) {
                mergeJSONLD(object, into: &out)
            }
        }
        return out
    }

    private static func collectJSONLDObjects(_ value: Any, into objects: inout [[String: Any]]) {
        if let array = value as? [Any] {
            for item in array { collectJSONLDObjects(item, into: &objects) }
            return
        }
        guard let object = value as? [String: Any] else { return }
        objects.append(object)
        if let graph = object["@graph"] {
            collectJSONLDObjects(graph, into: &objects)
        }
        // Nature 等站点把稿子放在 WebPage.mainEntity 里，一并展开。
        if let main = object["mainEntity"] {
            collectJSONLDObjects(main, into: &objects)
        }
    }

    private static func isJSONLDArticleType(_ value: Any?) -> Bool {
        if let text = value as? String {
            return jsonLDArticleTypes.contains(text.lowercased())
        }
        if let array = value as? [Any] {
            return array.contains { item in
                guard let text = item as? String else { return false }
                return jsonLDArticleTypes.contains(text.lowercased())
            }
        }
        return false
    }

    private static func mergeJSONLD(_ object: [String: Any], into out: inout JSONLDMetadata) {
        if out.title.isEmpty {
            out.title = jsonLDString(object["headline"]) ?? jsonLDString(object["name"]) ?? ""
        }
        if out.author.isEmpty {
            out.author = jsonLDAuthor(object["author"])
        }
        if out.published.isEmpty, let rawDate = jsonLDString(object["datePublished"]) {
            out.published = isoDatePrefix(rawDate) ?? ""
        }
        if out.site.isEmpty {
            out.site = jsonLDPublisherName(object["publisher"])
        }
        if out.articleBody.isEmpty, let body = object["articleBody"] as? String {
            out.articleBody = body
        }
    }

    private static func jsonLDString(_ value: Any?) -> String? {
        if let text = value as? String {
            let cleaned = decodeEntities(text)
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: " ")
            return cleaned.isEmpty ? nil : cleaned
        }
        if let array = value as? [Any] {
            for item in array {
                if let text = jsonLDString(item) { return text }
            }
        }
        return nil
    }

    private static func jsonLDAuthor(_ value: Any?) -> String {
        if let text = value as? String { return jsonLDString(text) ?? "" }
        guard let array = value as? [Any] else {
            if let object = value as? [String: Any], let name = jsonLDString(object["name"]) {
                return name
            }
            return ""
        }
        var people: [String] = []
        var others: [String] = []
        for item in array {
            if let text = item as? String {
                if let cleaned = jsonLDString(text) { people.append(cleaned) }
                continue
            }
            guard let object = item as? [String: Any],
                  let name = jsonLDString(object["name"]) else { continue }
            if isJSONLDOrganization(object["@type"]) {
                others.append(name)
            } else {
                people.append(name)
            }
        }
        let preferred = people.isEmpty ? others : people
        return preferred.joined(separator: "、")
    }

    private static func isJSONLDOrganization(_ value: Any?) -> Bool {
        if let text = value as? String { return text.lowercased() == "organization" }
        if let array = value as? [Any] {
            return array.contains { ($0 as? String)?.lowercased() == "organization" }
        }
        return false
    }

    private static func jsonLDPublisherName(_ value: Any?) -> String {
        if let object = value as? [String: Any] {
            return jsonLDString(object["name"]) ?? ""
        }
        if let array = value as? [Any] {
            for item in array {
                let name = jsonLDPublisherName(item)
                if !name.isEmpty { return name }
            }
        }
        if let text = value as? String {
            return jsonLDString(text) ?? ""
        }
        return ""
    }

    /// ISO 时间串只取前 10 位，必须是 `yyyy-MM-dd`。
    static func isoDatePrefix(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        let prefix = String(trimmed.prefix(10))
        guard prefix.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        return prefix
    }

    // MARK: - 文本工具

    static func cleanText(_ raw: String) -> String {
        normalizeWhitespace(decodeEntities(replace(raw, pattern: "(?is)<[^>]+>", with: "")))
    }

    static func normalizeWhitespace(_ raw: String) -> String {
        var lines: [String] = []
        for line in raw.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                .joined(separator: " ")
            lines.append(trimmed)
        }
        var out: [String] = []
        var blankRun = 0
        for line in lines {
            if line.isEmpty {
                blankRun += 1
                if blankRun > 1 { continue }
            } else {
                blankRun = 0
            }
            out.append(line)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ raw: String) -> String {
        guard raw.contains("&") else { return raw }
        var text = raw
        text = replace(text, pattern: "&#x([0-9A-Fa-f]+);") { hex in
            guard let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        text = replace(text, pattern: "&#([0-9]+);") { digits in
            guard let value = UInt32(digits), let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
            "nbsp": " ", "mdash": "—", "ndash": "–", "hellip": "…",
            "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’",
            "middot": "·", "times": "×", "copy": "©", "reg": "®",
            "deg": "°", "plusmn": "±", "euro": "€", "pound": "£",
            "divide": "÷", "minus": "−", "lowast": "∗", "prime": "′",
            "Prime": "″", "sum": "∑", "prod": "∏", "int": "∫",
            "radic": "√", "infin": "∞", "asymp": "≈", "equiv": "≡",
            "ne": "≠", "le": "≤", "ge": "≥", "there4": "∴",
            "rarr": "→", "larr": "←", "uarr": "↑", "darr": "↓", "harr": "↔",
            "rArr": "⇒", "lArr": "⇐", "hArr": "⇔",
            "part": "∂", "nabla": "∇", "isin": "∈", "notin": "∉",
            "forall": "∀", "exists": "∃", "empty": "∅", "perp": "⊥", "angle": "∠",
            "and": "∧", "or": "∨", "cap": "∩", "cup": "∪",
            "sub": "⊂", "sup": "⊃", "sube": "⊆", "supe": "⊇",
            "prop": "∝", "sim": "∼", "cong": "≅",
            "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
            "epsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ",
            "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ",
            "nu": "ν", "xi": "ξ", "omicron": "ο", "pi": "π",
            "rho": "ρ", "sigma": "σ", "tau": "τ", "upsilon": "υ",
            "phi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
            "Alpha": "Α", "Beta": "Β", "Gamma": "Γ", "Delta": "Δ",
            "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π",
            "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        ]
        return replace(text, pattern: "&([A-Za-z][A-Za-z0-9]+);") { name in
            named[name] ?? named[name.lowercased()]
        }
    }

    // MARK: - 正则包装

    private static func matches(_ text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        matches(text, pattern: pattern).first
    }

    private static func replace(_ text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    /// 把捕获组交给闭包决定替换成什么。返回 nil 表示保持原样。
    private static func replace(
        _ text: String,
        pattern: String,
        transform: (String) -> String?
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var out = text
        // 从后往前替换，避免偏移失效
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard match.numberOfRanges > 1, let r = Range(match.range(at: 1), in: text) else { continue }
            guard let replacement = transform(String(text[r])) else { continue }
            if let swiftRange = Range(match.range, in: out) {
                out.replaceSubrange(swiftRange, with: replacement)
            }
        }
        return out
    }
}

// MARK: - 最小 HTML 树

/// 只做「够剪枝」的解析：标签、属性、文本、层级。
/// 不实现命名空间、CDATA、模板语法；解析不了的内容按文本或丢弃处理。
enum HTMLTree {

    final class Node {
        enum Kind {
            case element(name: String, attrs: [String: String])
            case text(String)
        }

        var kind: Kind
        var children: [Node] = []
        weak var parent: Node?

        init(_ kind: Kind) { self.kind = kind }

        var name: String? {
            if case .element(let name, _) = kind { return name }
            return nil
        }

        var isElement: Bool { name != nil }

        var attrs: [String: String] {
            if case .element(_, let attrs) = kind { return attrs }
            return [:]
        }

        /// class + id，统一小写。剪枝只看这一个串。
        var signature: String {
            ((attrs["class"] ?? "") + " " + (attrs["id"] ?? "")).lowercased()
        }

        func append(_ child: Node) {
            child.parent = self
            children.append(child)
        }

        /// 原始文本（未解实体）。用于 `<pre>` 与剪枝评估。
        func textContent() -> String {
            switch kind {
            case .text(let text):
                return text
            case .element:
                return children.map { $0.textContent() }.joined()
            }
        }

        var textLength: Int { textContent().count }

        /// 后代里的链接数与链接文字长度。链接农场靠它识别。
        func anchorStats() -> (links: Int, anchorText: Int) {
            var links = 0
            var anchorText = 0
            func walk(_ node: Node) {
                if node.name == "a" {
                    links += 1
                    anchorText += node.textLength
                }
                for child in node.children { walk(child) }
            }
            walk(self)
            return (links, anchorText)
        }

        func paragraphCount() -> Int {
            var count = 0
            func walk(_ node: Node) {
                if node.name == "p", node.textLength > 20 { count += 1 }
                for child in node.children { walk(child) }
            }
            walk(self)
            return count
        }
    }

    // MARK: 解析

    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input",
        "link", "meta", "param", "source", "track", "wbr",
    ]

    /// 这些标签的内容对正文没有价值，解析时整段跳过。
    private static let skipContentTags: Set<String> = [
        "script", "style", "noscript", "iframe", "svg", "template", "form",
        "textarea", "select", "canvas", "audio", "video",
    ]

    static func parse(_ html: String) -> Node {
        let root = Node(.element(name: "#root", attrs: [:]))
        var stack: [Node] = [root]
        let bytes = Array(html.utf8)
        var index = 0
        var textStart = 0

        func flushText(upTo end: Int) {
            guard end > textStart else { return }
            let text = String(decoding: bytes[textStart..<end], as: UTF8.self)
            if !text.isEmpty { stack[stack.count - 1].append(Node(.text(text))) }
        }

        while index < bytes.count {
            guard bytes[index] == 0x3C else { index += 1; continue }
            flushText(upTo: index)

            // 注释
            if index + 3 < bytes.count,
               bytes[index + 1] == 0x21, bytes[index + 2] == 0x2D, bytes[index + 3] == 0x2D {
                if let end = find(bytes, pattern: [0x2D, 0x2D, 0x3E], from: index + 4) {
                    index = end + 3
                } else {
                    index = bytes.count
                }
                textStart = index
                continue
            }

            // doctype / 处理指令
            if index + 1 < bytes.count, bytes[index + 1] == 0x21 || bytes[index + 1] == 0x3F {
                if let end = find(bytes, pattern: [0x3E], from: index + 2) {
                    index = end + 1
                } else {
                    index = bytes.count
                }
                textStart = index
                continue
            }

            // 结束标签
            if index + 2 < bytes.count, bytes[index + 1] == 0x2F {
                var cursor = index + 2
                let name = readName(bytes, &cursor).lowercased()
                if let end = find(bytes, pattern: [0x3E], from: cursor) {
                    index = end + 1
                } else {
                    index = bytes.count
                }
                if !name.isEmpty, let position = stack.lastIndex(where: { $0.name == name }) {
                    stack.removeSubrange(position..<stack.count)
                }
                textStart = index
                continue
            }

            // 开始标签
            var cursor = index + 1
            let name = readName(bytes, &cursor).lowercased()
            guard !name.isEmpty else {
                index += 1
                textStart = index
                continue
            }

            var attrs: [String: String] = [:]
            var selfClosing = false
            while cursor < bytes.count {
                skipSpaces(bytes, &cursor)
                guard cursor < bytes.count else { break }
                if bytes[cursor] == 0x3E { cursor += 1; break }
                if bytes[cursor] == 0x2F { selfClosing = true; cursor += 1; continue }

                let keyStart = cursor
                while cursor < bytes.count,
                      !isSpace(bytes[cursor]),
                      bytes[cursor] != 0x3D,
                      bytes[cursor] != 0x3E,
                      bytes[cursor] != 0x2F {
                    cursor += 1
                }
                let key = String(decoding: bytes[keyStart..<cursor], as: UTF8.self).lowercased()
                skipSpaces(bytes, &cursor)

                var value = ""
                if cursor < bytes.count, bytes[cursor] == 0x3D {
                    cursor += 1
                    skipSpaces(bytes, &cursor)
                    if cursor < bytes.count, bytes[cursor] == 0x22 || bytes[cursor] == 0x27 {
                        let quote = bytes[cursor]
                        cursor += 1
                        let valueStart = cursor
                        while cursor < bytes.count, bytes[cursor] != quote { cursor += 1 }
                        value = String(decoding: bytes[valueStart..<min(cursor, bytes.count)], as: UTF8.self)
                        if cursor < bytes.count { cursor += 1 }
                    } else {
                        let valueStart = cursor
                        while cursor < bytes.count, !isSpace(bytes[cursor]), bytes[cursor] != 0x3E {
                            cursor += 1
                        }
                        value = String(decoding: bytes[valueStart..<cursor], as: UTF8.self)
                    }
                }
                if !key.isEmpty { attrs[key] = value }
            }

            index = cursor

            // 脚本、样式等整段跳过，不建节点。
            if skipContentTags.contains(name) {
                if let close = findClosing(bytes, name: name, from: index),
                   let end = find(bytes, pattern: [0x3E], from: close) {
                    index = end + 1
                } else {
                    index = bytes.count
                }
                textStart = index
                continue
            }

            let node = Node(.element(name: name, attrs: attrs))
            stack[stack.count - 1].append(node)
            if !selfClosing && !voidTags.contains(name) {
                stack.append(node)
            }
            textStart = index
        }

        flushText(upTo: bytes.count)
        return root
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func skipSpaces(_ bytes: [UInt8], _ index: inout Int) {
        while index < bytes.count, isSpace(bytes[index]) { index += 1 }
    }

    private static func readName(_ bytes: [UInt8], _ index: inout Int) -> String {
        let start = index
        while index < bytes.count {
            let byte = bytes[index]
            let isNameByte = (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
                || (0x30...0x39).contains(byte) || byte == 0x2D || byte == 0x5F || byte == 0x3A
            if !isNameByte { break }
            index += 1
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private static func find(_ bytes: [UInt8], pattern: [UInt8], from start: Int) -> Int? {
        guard !pattern.isEmpty, start <= bytes.count - pattern.count else { return nil }
        var index = start
        while index <= bytes.count - pattern.count {
            if bytes[index] == pattern[0] {
                var matched = true
                for offset in 1..<pattern.count where bytes[index + offset] != pattern[offset] {
                    matched = false
                    break
                }
                if matched { return index }
            }
            index += 1
        }
        return nil
    }

    /// 找 `</name`（大小写不敏感），返回 `<` 的位置。
    private static func findClosing(_ bytes: [UInt8], name: String, from start: Int) -> Int? {
        let target = Array(name.utf8)
        var index = start
        while index + target.count + 1 < bytes.count {
            if bytes[index] == 0x3C, bytes[index + 1] == 0x2F {
                var matched = true
                for offset in 0..<target.count {
                    let byte = bytes[index + 2 + offset]
                    let lower = (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
                    if lower != target[offset] { matched = false; break }
                }
                if matched { return index }
            }
            index += 1
        }
        return nil
    }

    // MARK: 剪枝

    private static let dropTags: Set<String> = [
        "script", "style", "noscript", "iframe", "svg", "form", "nav", "header",
        "footer", "aside", "dialog", "button", "input", "select", "textarea",
        "canvas", "video", "audio", "source", "track", "object", "embed",
        "head", "title", "meta", "link", "base",
    ]

    /// 类名/id 里出现这些词，基本是站点框架而不是文章。
    ///
    /// 单字 `ad` 只在这张 token 表里精确匹配，不进 `noisePhrases` 子串匹配，
    /// 否则 `header` / `readmore` / `shadow` 会被误删。
    private static let noiseTokens: Set<String> = [
        "nav", "navbar", "menu", "menubar", "header", "footer", "sidebar", "aside",
        "comment", "comments", "related", "recommend", "recommendation", "recommendations",
        "share", "sharing", "social", "subscribe", "newsletter", "promo", "promotion",
        "advert", "advertisement", "ads", "ad", "sponsor", "sponsored", "banner",
        "breadcrumb", "breadcrumbs", "pagination", "pager", "toolbar", "modal", "popup",
        "cookie", "cookies", "consent", "copyright", "editsection", "directory",
        "catalog", "toc", "sticky", "qrcode", "download", "login", "signup",
    ]

    private static let noisePhrases = [
        "backtotop", "readmore", "relatedposts", "postcomments", "articlefooter",
        "articleheader", "articletoolbar", "sitesearch", "userbar", "topbar",
        "sharebar", "authorcard", "authorinfo", "commentlist", "promobox",
        "footernav",
    ]

    private static let contentHints = [
        "articlebody", "articlecontent", "articlemaincontent", "postcontent",
        "entrycontent", "markdownbody", "richmedia", "mwparseroutput",
        "contentbody", "storybody", "storycontent", "articletext", "postbody",
        "blogcontent", "detailcontent", "contentmain", "maincontent", "prose",
        "richtext", "textcontent", "articlecontainer", "articlewrapper", "contentarticle",
    ]

    /// 只剪真正不占位的隐藏块：`hidden` 属性与 `display: none`。
    ///
    /// 不按 `visibility: hidden` / `opacity: 0` 剪：很多站点（AOS 等滚动动画）
    /// 把正常正文包在这类容器里等 JS 显示，全局剪掉会把整篇正文误删。
    /// 微信 `js_content` 的 visibility/opacity 已由预处理去掉，不依赖这里。
    private static func isHidden(_ node: Node) -> Bool {
        if node.attrs["hidden"] != nil { return true }
        let style = node.attrs["style"] ?? ""
        guard !style.isEmpty else { return false }
        for declaration in style.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
            guard parts.count == 2 else { continue }
            if parts[0] == "display", parts[1].replacingOccurrences(of: " ", with: "") == "none" {
                return true
            }
        }
        return false
    }

    /// 结构性根节点不按类名剪：`<html>` / `<body>` 的 class 里常有一长串
    /// 「in-header」「sticky」之类的特性开关，按词匹配会把整页误删。
    private static let protectedTags: Set<String> = ["html", "body", "#root", "main", "article"]

    static func prune(_ node: Node) {
        var kept: [Node] = []
        for child in node.children {
            guard child.isElement else {
                kept.append(child)
                continue
            }
            let name = child.name ?? ""
            if dropTags.contains(name) { continue }

            let isProtected = protectedTags.contains(name)
            if !isProtected, isHidden(child) { continue }
            // 超大容器多半是正文本身，不按类名误杀；真正的框架块通常不大。
            if !isProtected, child.textLength < 3000, isNoiseSignature(child.signature) { continue }

            prune(child)

            if !isProtected, isLinkFarm(child) { continue }
            if child.textLength == 0, !["br", "img", "hr"].contains(name), !containsVisualLeaf(child) {
                continue
            }
            kept.append(child)
        }
        node.children = kept
    }

    /// 只含图片/换行/分隔线的块没有文字，但排版不能丢，剪枝时要留下。
    private static func containsVisualLeaf(_ node: Node) -> Bool {
        if ["img", "br", "hr"].contains(node.name ?? "") { return true }
        return node.children.contains { containsVisualLeaf($0) }
    }

    private static func isNoiseSignature(_ signature: String) -> Bool {
        guard !signature.isEmpty else { return false }
        let tokens = signature.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if tokens.contains(where: { noiseTokens.contains($0) }) { return true }
        let compact = signature.filter { $0.isLetter || $0.isNumber }
        return noisePhrases.contains { compact.contains($0) }
    }

    private static func isContentSignature(_ signature: String) -> Bool {
        guard !signature.isEmpty else { return false }
        let compact = signature.filter { $0.isLetter || $0.isNumber }
        return contentHints.contains { compact.contains($0) }
    }

    /// 链接农场：链接多、链接文字占比高、整体又不长。tag 云、相关推荐列表都命不中正文。
    private static func isLinkFarm(_ node: Node) -> Bool {
        let name = node.name ?? ""
        guard ["div", "section", "ul", "ol", "table", "p", "li"].contains(name) else { return false }
        let stats = node.anchorStats()
        let length = node.textLength
        guard stats.links >= 3, length > 0 else { return false }
        if name == "p" || name == "li" {
            return stats.links >= 3 && stats.anchorText * 10 >= length * 8 && length < 400
        }
        if stats.links >= 10, length < 2000, stats.anchorText * 10 >= length * 6 { return true }
        return stats.anchorText * 10 >= length * 6 && length < 1200
    }

    static func chooseContainer(_ root: Node) -> Node {
        var all: [Node] = []
        func collect(_ node: Node) {
            if node.isElement { all.append(node) }
            for child in node.children { collect(child) }
        }
        collect(root)

        func score(_ node: Node) -> Int {
            node.textLength + node.paragraphCount() * 80
        }

        let hinted = all.filter { isContentSignature($0.signature) && $0.textLength >= 100 }
        if let best = hinted.max(by: { score($0) < score($1) }) { return best }

        let structural = all.filter { ["article", "main", "body"].contains($0.name ?? "") }
        if let best = structural.max(by: { score($0) < score($1) }), score(best) >= 100 { return best }

        let blocks = all.filter { ["div", "section", "td"].contains($0.name ?? "") }
        if let best = blocks.max(by: { score($0) < score($1) }), score(best) >= 200 { return best }

        return root
    }
}

// MARK: - HTML → Markdown

/// 把剪枝后的正文容器渲染成 Markdown。纯遍历，不联网、不改树。
///
/// 重点：保留标题层级、强调/高亮/行内代码、嵌套列表、引用、表格、链接、图片（懒加载、
/// srcset、图注）、围栏语言与代码缩进；图片/链接只接受白名单协议，相对地址基于最终 URL。
enum HTMLMarkdown {

    private static let blockNames: Set<String> = [
        "p", "div", "section", "article", "main", "figure", "figcaption",
        "table", "thead", "tbody", "tfoot", "tr", "td", "th", "caption",
        "ul", "ol", "li", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6",
        "hr", "dl", "dt", "dd", "center", "details", "summary", "body", "html", "#root",
    ]

    private static let lazyImageAttributes = [
        "data-src", "data-original", "data-lazy-src", "data-actualsrc",
        "data-original-src", "data-url", "data-echo", "data-lazy", "data-src-large",
    ]

    static func render(_ root: HTMLTree.Node, baseURL: URL?) -> String {
        renderBlocks(root, baseURL: baseURL).joined(separator: "\n\n")
    }

    /// 单独渲染一张图，供站点抽取器把帖子附件补在正文后面。
    static func imageMarkdown(_ node: HTMLTree.Node, baseURL: URL?) -> String {
        renderImage(node, baseURL: baseURL)
    }

    /// 保留换行的文本渲染：X 的长帖正文在单个 `whitespace-pre-wrap` div 里，
    /// 普通渲染会把换行压成空格，整篇变成一行。
    static func renderPreWrap(_ root: HTMLTree.Node, baseURL: URL?) -> String {
        normalizePreWrap(preWrapInline(root, baseURL: baseURL))
    }

    private static func preWrapInline(_ node: HTMLTree.Node, baseURL: URL?) -> String {
        var out = ""
        for child in node.children {
            switch child.kind {
            case .text(let raw):
                out += preWrapText(raw)
            case .element(let name, _):
                switch name {
                case "br":
                    out += "\n"
                case "img":
                    out += renderImage(child, baseURL: baseURL)
                case "a":
                    out += renderLink(child, baseURL: baseURL)
                case "strong", "b":
                    out += wrapDelimited(preWrapInline(child, baseURL: baseURL), "**")
                case "em", "i":
                    out += wrapDelimited(preWrapInline(child, baseURL: baseURL), "*")
                case "mark":
                    out += wrapDelimited(preWrapInline(child, baseURL: baseURL), "==")
                case "del", "s", "strike":
                    out += wrapDelimited(preWrapInline(child, baseURL: baseURL), "~~")
                case "code":
                    let raw = ClipExtractor.decodeEntities(child.textContent())
                    out += ClipMarkdown.codeSpan(ClipMarkdown.collapseWhitespace(raw))
                default:
                    if isBlock(name) {
                        let inner = preWrapInline(child, baseURL: baseURL)
                        if !inner.isEmpty {
                            if !out.isEmpty, !out.hasSuffix("\n") { out += "\n" }
                            out += inner
                            if !out.hasSuffix("\n") { out += "\n" }
                        }
                    } else {
                        out += preWrapInline(child, baseURL: baseURL)
                    }
                }
            }
        }
        return out
    }

    private static func preWrapText(_ raw: String) -> String {
        let decoded = ClipExtractor.decodeEntities(raw)
        var out = ""
        var pendingSpace = false
        for scalar in decoded.unicodeScalars {
            if scalar == "\n" {
                if pendingSpace { out.append(" "); pendingSpace = false }
                out.append("\n")
            } else if scalar == "\r" {
                continue
            } else if scalar == "\t" || scalar == " " || scalar == "\u{00a0}" {
                pendingSpace = true
            } else {
                if pendingSpace { out.append(" "); pendingSpace = false }
                out.unicodeScalars.append(scalar)
            }
        }
        if pendingSpace { out.append(" ") }
        return ClipMarkdown.escapeInline(out)
    }

    private static func normalizePreWrap(_ raw: String) -> String {
        let text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = text.components(separatedBy: "\n").map { line -> String in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
        }
        lines = lines.map { line in
            guard !line.isEmpty else { return line }
            if line.hasPrefix("![") || line.hasPrefix("[") || line.hasPrefix("**") ||
                line.hasPrefix("*") || line.hasPrefix("==") || line.hasPrefix("`") {
                return line
            }
            return ClipMarkdown.escapeBlockStart(line)
        }
        var out: [String] = []
        var blankRun = 0
        for line in lines {
            if line.isEmpty {
                blankRun += 1
                if blankRun > 1 { continue }
            } else {
                blankRun = 0
            }
            out.append(line)
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 块级

    private static func isBlock(_ name: String) -> Bool {
        blockNames.contains(name)
    }

    private static func renderBlocks(_ root: HTMLTree.Node, baseURL: URL?) -> [String] {
        var blocks: [String] = []
        var inline = ""

        func flush() {
            let cleaned = finishParagraph(inline)
            if !cleaned.isEmpty { blocks.append(cleaned) }
            inline = ""
        }

        for child in root.children {
            switch child.kind {
            case .text(let raw):
                inline += textPiece(raw)
            case .element(let name, _):
                if isBlock(name) {
                    flush()
                    blocks.append(contentsOf: renderBlock(child, baseURL: baseURL))
                } else {
                    inline += renderInline(child, baseURL: baseURL)
                }
            }
        }
        flush()
        return blocks
    }

    private static func renderBlock(_ node: HTMLTree.Node, baseURL: URL?) -> [String] {
        guard let name = node.name else { return [] }
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            let level = Int(name.dropFirst()) ?? 1
            let text = ClipMarkdown.collapseWhitespace(renderInlineChildren(node, baseURL: baseURL))
            guard !text.isEmpty else { return [] }
            return [String(repeating: "#", count: level) + " " + ClipMarkdown.escapeBlockStart(text)]

        case "blockquote":
            let inner = renderBlocks(node, baseURL: baseURL).joined(separator: "\n\n")
            guard !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            let quoted = inner.components(separatedBy: "\n").map { line in
                line.isEmpty ? ">" : "> " + line
            }.joined(separator: "\n")
            return [quoted]

        case "pre":
            return renderCodeBlock(node)

        case "ul", "ol":
            let list = renderList(node, baseURL: baseURL)
            return list.isEmpty ? [] : [list]

        case "table":
            return renderTable(node, baseURL: baseURL)

        case "hr":
            return ["---"]

        case "p":
            return renderBlocks(node, baseURL: baseURL)

        default:
            return renderBlocks(node, baseURL: baseURL)
        }
    }

    private static func finishParagraph(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var cleaned = raw.replacingOccurrences(of: "\u{00a0}", with: " ")
        // `<br>` 变成换行。逐行去掉首尾空格，保留句内空白（已由 textPiece 归一）。
        let lines = cleaned.components(separatedBy: "\n").map { line in
            collapseSpaces(line.trimmingCharacters(in: .whitespaces))
        }
        cleaned = lines.joined(separator: "\n")
        while cleaned.hasPrefix("\n") { cleaned.removeFirst() }
        while cleaned.hasSuffix("\n") { cleaned.removeLast() }
        guard !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        let escaped = cleaned.components(separatedBy: "\n").map { line -> String in
            guard !line.isEmpty else { return line }
            // 图片/链接/代码行已经自带 Markdown 语法，不再加转义。
            if line.hasPrefix("![") || line.hasPrefix("[") || line.hasPrefix("**") ||
                line.hasPrefix("*") || line.hasPrefix("==") || line.hasPrefix("`") {
                return line
            }
            return ClipMarkdown.escapeBlockStart(line)
        }.joined(separator: "\n")
        return escaped
    }

    private static func collapseSpaces(_ raw: String) -> String {
        guard raw.contains("  ") else { return raw }
        var out = ""
        var previousSpace = false
        for ch in raw {
            if ch == " " {
                if previousSpace { continue }
                previousSpace = true
            } else {
                previousSpace = false
            }
            out.append(ch)
        }
        return out
    }

    // MARK: 列表

    private static func renderList(_ node: HTMLTree.Node, baseURL: URL?) -> String {
        let ordered = node.name == "ol"
        var index = 1
        if ordered, let raw = attr(node, "start"), let start = Int(raw) { index = start }

        var items: [String] = []
        for child in node.children {
            guard child.isElement else { continue }
            if child.name == "li" {
                let marker: String
                if ordered {
                    if let raw = attr(child, "value"), let value = Int(raw) { index = value }
                    marker = "\(index). "
                    index += 1
                } else {
                    marker = "- "
                }
                let content = renderListItemContent(child, baseURL: baseURL)
                guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let indent = String(repeating: " ", count: marker.count)
                let lines = content.components(separatedBy: "\n")
                var rendered: [String] = []
                for (offset, line) in lines.enumerated() {
                    if offset == 0 {
                        rendered.append(marker + line)
                    } else if line.isEmpty {
                        rendered.append("")
                    } else {
                        rendered.append(indent + line)
                    }
                }
                items.append(rendered.joined(separator: "\n"))
            } else if let name = child.name, isBlock(name) {
                let blocks = renderBlock(child, baseURL: baseURL)
                if !blocks.isEmpty { items.append(blocks.joined(separator: "\n\n")) }
            }
        }
        return items.joined(separator: "\n")
    }

    private static func renderListItemContent(_ li: HTMLTree.Node, baseURL: URL?) -> String {
        var parts: [(text: String, isList: Bool)] = []
        var inline = ""

        func flush() {
            let cleaned = finishParagraph(inline)
            if !cleaned.isEmpty { parts.append((cleaned, false)) }
            inline = ""
        }

        for child in li.children {
            switch child.kind {
            case .text(let raw):
                inline += textPiece(raw)
            case .element(let name, _):
                if name == "ul" || name == "ol" {
                    flush()
                    let list = renderList(child, baseURL: baseURL)
                    if !list.isEmpty { parts.append((list, true)) }
                } else if isBlock(name) {
                    flush()
                    for block in renderBlock(child, baseURL: baseURL) {
                        parts.append((block, false))
                    }
                } else {
                    inline += renderInline(child, baseURL: baseURL)
                }
            }
        }
        flush()
        guard !parts.isEmpty else { return "" }
        var out = parts[0].text
        for index in 1..<parts.count {
            let previous = parts[index - 1]
            let current = parts[index]
            let separator = (previous.isList || current.isList) ? "\n" : "\n\n"
            out += separator + current.text
        }
        return out
    }

    // MARK: 代码

    private static func renderCodeBlock(_ node: HTMLTree.Node) -> [String] {
        let codeChild = node.children.first { $0.name == "code" }
        let rawText = (codeChild ?? node).textContent()
        var content = ClipExtractor.decodeEntities(rawText)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        // 浏览器会忽略 `<pre>` 开始标签后的第一个换行。
        if content.hasPrefix("\n") { content.removeFirst() }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let language = languageHint(node) ?? codeChild.flatMap(languageHint)
        return [ClipMarkdown.fencedCode(content, language: language)]
    }

    private static func languageHint(_ node: HTMLTree.Node) -> String? {
        if let lang = languageFromAttributes(node) { return lang }
        if node.name == "pre", let code = node.children.first(where: { $0.name == "code" }),
           let lang = languageFromAttributes(code) {
            return lang
        }
        return nil
    }

    private static func languageFromAttributes(_ node: HTMLTree.Node) -> String? {
        for key in ["data-lang", "data-language", "data-code-language"] {
            if let value = attr(node, key), !value.isEmpty { return value }
        }
        if let raw = attr(node, "class") {
            let lowered = raw.lowercased()
            if let range = lowered.range(of: "brush:") {
                let tail = lowered[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                if let token = tail.split(whereSeparator: { $0 == " " || $0 == ";" }).first {
                    return String(token)
                }
            }
            for token in lowered.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }) {
                let value = String(token)
                for prefix in ["language-", "lang-", "highlight-source-"] {
                    if value.hasPrefix(prefix), value.count > prefix.count {
                        return String(value.dropFirst(prefix.count))
                    }
                }
            }
        }
        return nil
    }

    // MARK: 表格

    private static func renderTable(_ node: HTMLTree.Node, baseURL: URL?) -> [String] {
        var blocks: [String] = []
        if let caption = firstDescendant(in: node, named: "caption") {
            let text = ClipMarkdown.collapseWhitespace(inlineFlat(caption, baseURL: baseURL))
            if !text.isEmpty { blocks.append(text) }
        }

        var rows: [(cells: [HTMLTree.Node], isHeader: Bool)] = []
        func collect(_ current: HTMLTree.Node, inHead: Bool) {
            for child in current.children {
                guard child.isElement, let name = child.name else { continue }
                if name == "table" { continue }
                if name == "tr" {
                    let cells = child.children.filter { $0.name == "td" || $0.name == "th" }
                    guard !cells.isEmpty else { continue }
                    let hasTH = cells.contains { $0.name == "th" }
                    rows.append((cells: cells, isHeader: inHead || hasTH))
                } else {
                    collect(child, inHead: inHead || name == "thead")
                }
            }
        }
        collect(node, inHead: false)
        guard !rows.isEmpty else { return blocks }

        let headerIndex = rows.firstIndex(where: { $0.isHeader }) ?? 0
        let headerRow = rows[headerIndex]
        let bodyRows = rows.enumerated().filter { $0.offset != headerIndex }.map { $0.element }
        let columnCount = max(headerRow.cells.count, bodyRows.map { $0.cells.count }.max() ?? 0)
        guard columnCount > 0 else { return blocks }

        func cellText(_ cell: HTMLTree.Node) -> String {
            let text = ClipMarkdown.collapseWhitespace(inlineFlat(cell, baseURL: baseURL))
            return ClipMarkdown.tableCell(text)
        }

        let headerCells = (0..<columnCount).map { index in
            index < headerRow.cells.count ? cellText(headerRow.cells[index]) : ""
        }
        let separators = (0..<columnCount).map { index -> String in
            guard index < headerRow.cells.count else { return "---" }
            return separatorCell(headerRow.cells[index])
        }
        var lines = ["| " + headerCells.joined(separator: " | ") + " |"]
        lines.append("| " + separators.joined(separator: " | ") + " |")
        for row in bodyRows {
            let cells = (0..<columnCount).map { index in
                index < row.cells.count ? cellText(row.cells[index]) : ""
            }
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        blocks.append(lines.joined(separator: "\n"))
        return blocks
    }

    private static func separatorCell(_ cell: HTMLTree.Node) -> String {
        switch alignment(of: cell) {
        case "center": return ":---:"
        case "right": return "---:"
        case "left": return ":---"
        default: return "---"
        }
    }

    private static func alignment(of cell: HTMLTree.Node) -> String? {
        if let raw = attr(cell, "align") {
            let value = raw.lowercased()
            if ["left", "center", "right"].contains(value) { return value }
        }
        if let raw = attr(cell, "style") {
            let style = raw.lowercased().replacingOccurrences(of: " ", with: "")
            if style.contains("text-align:center") { return "center" }
            if style.contains("text-align:right") { return "right" }
            if style.contains("text-align:left") { return "left" }
        }
        return nil
    }

    private static func firstDescendant(in root: HTMLTree.Node, named target: String) -> HTMLTree.Node? {
        for child in root.children {
            if child.name == target { return child }
            if child.name == "table" { continue }
            if let found = firstDescendant(in: child, named: target) { return found }
        }
        return nil
    }

    /// 表格单元格要压成单行：块级子节点也摊平成行内文本。
    private static func inlineFlat(_ node: HTMLTree.Node, baseURL: URL?) -> String {
        var out = ""
        for child in node.children {
            switch child.kind {
            case .text(let raw):
                out += textPiece(raw)
            case .element(let name, _):
                if isBlock(name) {
                    out += " " + renderBlock(child, baseURL: baseURL).joined(separator: " ") + " "
                } else {
                    out += renderInline(child, baseURL: baseURL)
                }
            }
        }
        return out
    }

    // MARK: 行内

    private static func textPiece(_ raw: String) -> String {
        let decoded = ClipExtractor.decodeEntities(raw)
        let spaced = ClipMarkdown.normalizeTextNode(decoded)
        return ClipMarkdown.escapeInline(spaced)
    }

    private static func renderInlineChildren(_ node: HTMLTree.Node, baseURL: URL?) -> String {
        var out = ""
        for child in node.children {
            switch child.kind {
            case .text(let raw):
                out += textPiece(raw)
            case .element:
                if let name = child.name, isBlock(name) {
                    out += renderBlock(child, baseURL: baseURL).joined(separator: " ")
                } else {
                    out += renderInline(child, baseURL: baseURL)
                }
            }
        }
        return out
    }

    private static func renderInline(_ node: HTMLTree.Node, baseURL: URL?) -> String {
        guard let name = node.name else { return "" }
        switch name {
        case "br":
            return "\n"
        case "strong", "b":
            return wrapDelimited(renderInlineChildren(node, baseURL: baseURL), "**")
        case "em", "i":
            return wrapDelimited(renderInlineChildren(node, baseURL: baseURL), "*")
        case "mark":
            return wrapDelimited(renderInlineChildren(node, baseURL: baseURL), "==")
        case "del", "s", "strike":
            return wrapDelimited(renderInlineChildren(node, baseURL: baseURL), "~~")
        case "code":
            let raw = ClipExtractor.decodeEntities(node.textContent())
            let normalized = ClipMarkdown.collapseWhitespace(raw)
            return ClipMarkdown.codeSpan(normalized)
        case "a":
            return renderLink(node, baseURL: baseURL)
        case "img":
            return renderImage(node, baseURL: baseURL)
        case "source":
            return ""
        default:
            return renderInlineChildren(node, baseURL: baseURL)
        }
    }

    private static func wrapDelimited(_ content: String, _ delimiter: String) -> String {
        guard !content.isEmpty else { return "" }
        var core = content
        var leading = ""
        var trailing = ""
        while core.first == " " {
            leading.append(" ")
            core.removeFirst()
        }
        while core.last == " " {
            trailing.insert(" ", at: trailing.startIndex)
            core.removeLast()
        }
        guard !core.isEmpty else { return leading + trailing }
        return leading + delimiter + core + delimiter + trailing
    }

    private static func splitOuterSpaces(_ raw: String) -> (leading: String, core: String, trailing: String) {
        var core = raw
        var leading = ""
        var trailing = ""
        while core.first == " " {
            leading.append(" ")
            core.removeFirst()
        }
        while core.last == " " {
            trailing.insert(" ", at: trailing.startIndex)
            core.removeLast()
        }
        return (leading, core, trailing)
    }

    private static func markdownTitle(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "" }
        let text = ClipMarkdown.collapseWhitespace(raw)
        guard !text.isEmpty else { return "" }
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return " \"\(escaped)\""
    }

    private static func renderLink(_ node: HTMLTree.Node, baseURL: URL?) -> String {
        let label = renderInlineChildren(node, baseURL: baseURL)
        let href = attr(node, "href") ?? ""
        guard let resolved = ClipMarkdown.linkDestination(href, baseURL: baseURL) else {
            return label
        }
        let (leading, core, trailing) = splitOuterSpaces(label)
        guard !core.isEmpty else { return leading + trailing }
        let title = markdownTitle(attr(node, "title"))
        return leading + "[" + core + "](" + ClipMarkdown.destination(resolved) + title + ")" + trailing
    }

    private static func renderImage(_ node: HTMLTree.Node, baseURL: URL?) -> String {
        let altRaw = ClipMarkdown.collapseWhitespace(attr(node, "alt") ?? "")
        for candidate in imageCandidates(node) {
            if let resolved = ClipMarkdown.imageDestination(candidate, baseURL: baseURL) {
                let title = markdownTitle(attr(node, "title"))
                return "![\(ClipMarkdown.escapeInline(altRaw))](\(ClipMarkdown.destination(resolved))\(title))"
            }
        }
        // 没有可用地址时保留 alt 文字，别把内容整段丢掉；危险协议本身不会进入正文。
        return altRaw.isEmpty ? "" : ClipMarkdown.escapeInline(altRaw)
    }

    private static func imageCandidates(_ node: HTMLTree.Node) -> [String] {
        var candidates: [String] = []
        for key in lazyImageAttributes {
            if let value = attr(node, key), !value.isEmpty { candidates.append(value) }
        }
        for key in ["srcset", "data-srcset"] {
            if let raw = attr(node, key), let best = bestSrcset(raw) { candidates.append(best) }
        }
        if let src = attr(node, "src"), !src.isEmpty { candidates.append(src) }
        if let parent = node.parent, parent.name == "picture" {
            for child in parent.children where child.name == "source" {
                for key in ["srcset", "data-srcset"] {
                    if let raw = attr(child, key), let best = bestSrcset(raw) { candidates.append(best) }
                }
            }
        }
        return candidates
    }

    private static func bestSrcset(_ raw: String) -> String? {
        let parts = raw.split(separator: ",")
        var bestURL: String?
        var bestWeight = -Double.infinity
        for part in parts {
            let pieces = part.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
            guard let first = pieces.first, !first.isEmpty else { continue }
            let url = String(first)
            var weight = 0.0
            if pieces.count > 1 {
                let descriptor = String(pieces[1]).lowercased()
                if descriptor.hasSuffix("w"), let value = Double(descriptor.dropLast()) {
                    weight = value
                } else if descriptor.hasSuffix("x"), let value = Double(descriptor.dropLast()) {
                    weight = value * 1000
                }
            }
            if bestURL == nil || weight > bestWeight {
                bestURL = url
                bestWeight = weight
            }
        }
        return bestURL
    }

    // MARK: 属性

    private static func attr(_ node: HTMLTree.Node, _ key: String) -> String? {
        guard let raw = node.attrs[key] else { return nil }
        return ClipExtractor.decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

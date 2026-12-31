import Foundation

/// 站点路由：按域名 + 路径分派，未知站点走通用抽取。
enum ClipSiteRoute: Equatable {
    case generic
    case xStatus(id: String)
    case xArticle(id: String)
    case wechat
    case zhihuColumn(id: String)
    case zhihuAnswer(id: String)
}

/// 站点抽取失败的原因，带本地化文案。
enum ClipExtractionError: LocalizedError, Equatable {
    case loginRequired(site: String)
    case blocked(site: String)
    case targetNotFound(site: String)
    case contentUnavailable(site: String)

    var errorDescription: String? {
        switch self {
        case .loginRequired(let site):
            return "\(site) 页面需要登录才能查看。请在浏览器打开原文，复制正文后选择「改用粘贴补充」"
        case .blocked(let site):
            return "\(site) 页面被拦截或需要完成验证，没能取到正文"
        case .targetNotFound(let site):
            return "页面里没找到指定的\(site)内容，可能已删除或需要登录"
        case .contentUnavailable(let site):
            return "没能从\(site)页面取到正文，可能页面不完整或需要登录"
        }
    }
}

/// X / 微信公众号 / 知乎的纯 Swift 抽取。
///
/// 只依赖 `ClipExtractor` 的 HTML 树与 Markdown 渲染；不联网、不引第三方库。
/// 目标帖子 / 回答 / 专栏按 URL 里的字符串 ID 匹配，找不到就抛出错误，绝不拿同页其它内容替代。
enum ClipSiteExtractor {

    // MARK: - 路由

    static func route(url: URL?, rawHTML: String) -> ClipSiteRoute {
        if let url, let matched = route(url: url) { return matched }
        // 本地导入或既有测试不传 URL，保留按页面特征识别微信的口径。
        if ClipExtractor.isWeChatPage(rawHTML) { return .wechat }
        return .generic
    }

    static func route(url: URL) -> ClipSiteRoute? {
        let host = (url.host ?? "").lowercased()
        let path = url.path
        if ClipURL.isXHost(host) {
            if let id = ClipURL.xStatusID(fromPath: path) { return .xStatus(id: id) }
            if let id = ClipURL.pathID(after: "article", in: path) { return .xArticle(id: id) }
            return nil
        }
        if host == "mp.weixin.qq.com" || host.hasSuffix(".mp.weixin.qq.com") {
            return .wechat
        }
        if host == "zhihu.com" || host.hasSuffix(".zhihu.com") {
            if let id = ClipURL.pathID(after: "p", in: path) { return .zhihuColumn(id: id) }
            if let id = ClipURL.pathID(after: "answer", in: path) { return .zhihuAnswer(id: id) }
        }
        return nil
    }

    // MARK: - X / Twitter

    static func extractXStatus(html raw: String, baseURL: URL?, statusID: String) throws -> ClipExtractor.Article {
        let root = HTMLTree.parse(raw)
        let structured = ClipExtractor.jsonLD(in: raw)
        let articles = xArticleNodes(in: root)

        var target: HTMLTree.Node?
        var bestScore = -1
        for article in articles {
            guard xTimeLinkStatusIDs(in: article).contains(statusID) else { continue }
            let score = xBodyTextLength(in: article)
            if score > bestScore {
                bestScore = score
                target = article
            }
        }
        guard let target else {
            if xLoginWall(raw) { throw ClipExtractionError.loginRequired(site: "X") }
            if containsAny(raw, xBlockedPhrases) { throw ClipExtractionError.blocked(site: "X") }
            throw ClipExtractionError.targetNotFound(site: "X 帖子")
        }

        var body = cleanSiteBody(xBody(in: target, baseURL: baseURL))
        for image in xImageMarkdowns(in: target, baseURL: baseURL) {
            if body.contains(image) { continue }
            if !body.isEmpty, !body.hasSuffix("\n") { body += "\n\n" }
            body += image
        }
        guard !body.isEmpty else {
            if xLoginWall(raw) { throw ClipExtractionError.loginRequired(site: "X") }
            throw ClipExtractionError.contentUnavailable(site: "X")
        }

        var article = ClipExtractor.Article()
        article.title = ClipExtractor.pageTitle(in: raw) ?? ""
        article.site = ClipExtractor.metaContent(in: raw, key: "og:site_name") ?? "X"
        article.author = xAuthor(in: target, raw: raw, structured: structured)
        article.published = xPublished(in: target, raw: raw, structured: structured)
        article.body = body
        let truncated = hasTruncationControl(in: target) || hasTruncationLine(in: body)
        article.quality = siteQuality(body: body, truncated: truncated)
        return article
    }

    static func extractXArticle(html raw: String, baseURL: URL?, articleID: String) throws -> ClipExtractor.Article {
        let root = HTMLTree.parse(raw)
        let structured = ClipExtractor.jsonLD(in: raw)
        let candidates = allDescendants(root).filter { node in
            if isXArticleNode(node) { return true }
            let testid = (attr(node, "data-testid") ?? "").lowercased()
            return testid.contains("article") || testid.contains("longform") || testid.contains("note")
        }
        let top = topmost(candidates)
        guard let container = top.max(by: { $0.textLength < $1.textLength }) else {
            if xLoginWall(raw) { throw ClipExtractionError.loginRequired(site: "X") }
            if containsAny(raw, xBlockedPhrases) { throw ClipExtractionError.blocked(site: "X") }
            throw ClipExtractionError.contentUnavailable(site: "X")
        }
        replaceXEmojiImages(in: container)
        let truncated = hasTruncationControl(in: container)
        let body = cleanSiteBody(HTMLMarkdown.renderPreWrap(container, baseURL: baseURL))
        guard !body.isEmpty else {
            if xLoginWall(raw) { throw ClipExtractionError.loginRequired(site: "X") }
            throw ClipExtractionError.contentUnavailable(site: "X")
        }
        var article = ClipExtractor.Article()
        article.title = ClipExtractor.pageTitle(in: raw) ?? ""
        article.site = ClipExtractor.metaContent(in: raw, key: "og:site_name") ?? "X"
        article.author = xAuthor(in: container, raw: raw, structured: structured)
        article.published = xPublished(in: container, raw: raw, structured: structured)
        article.body = body
        article.quality = siteQuality(body: body, truncated: truncated || hasTruncationLine(in: body))
        return article
    }

    private static func xArticleNodes(in root: HTMLTree.Node) -> [HTMLTree.Node] {
        var seen = Set<ObjectIdentifier>()
        var out: [HTMLTree.Node] = []
        for node in allDescendants(root) where isXArticleNode(node) {
            let key = ObjectIdentifier(node)
            if seen.insert(key).inserted { out.append(node) }
        }
        return out
    }

    private static func isXArticleNode(_ node: HTMLTree.Node) -> Bool {
        if name(node) == "article" { return true }
        if (attr(node, "role") ?? "").lowercased() == "article" { return true }
        if (attr(node, "data-testid") ?? "").lowercased() == "tweet" { return true }
        return false
    }

    /// 目标 article 的判定：里面有一个祖先链接指向目标 status ID，且链接下带 `time`。
    private static func xTimeLinkStatusIDs(in article: HTMLTree.Node) -> [String] {
        var ids: [String] = []
        for node in allDescendants(article) where name(node) == "a" {
            guard let href = attr(node, "href"),
                  let id = ClipURL.xStatusID(fromHref: href)
            else { continue }
            guard allDescendants(node).contains(where: { name($0) == "time" }) else { continue }
            if hasAncestor(node, before: article, where: isXQuoteLike) { continue }
            ids.append(id)
        }
        return ids
    }

    private static func isXQuoteLike(_ node: HTMLTree.Node) -> Bool {
        if (attr(node, "role") ?? "").lowercased() == "link" { return true }
        let testid = (attr(node, "data-testid") ?? "").lowercased()
        if testid.contains("quote") || testid == "card.wrapper" { return true }
        return node.signature.contains("quote")
    }

    private static func xIsExcluded(_ node: HTMLTree.Node, in article: HTMLTree.Node) -> Bool {
        var current: HTMLTree.Node? = node
        while let item = current, item !== article {
            let tag = name(item)
            if tag == "button" || tag == "form" { return true }
            let role = (attr(item, "role") ?? "").lowercased()
            if role == "button" || role == "group" || role == "link" { return true }
            let testid = (attr(item, "data-testid") ?? "").lowercased()
            if testid == "user-name" || testid.contains("quote") || testid == "card.wrapper" { return true }
            if item.signature.contains("quote") { return true }
            current = item.parent
        }
        return false
    }

    private static func xTweetTextNodes(in article: HTMLTree.Node) -> [HTMLTree.Node] {
        allDescendants(article).filter {
            (attr($0, "data-testid") ?? "") == "tweetText" && !xIsExcluded($0, in: article)
        }
    }

    private static func xPreWrapNodes(in article: HTMLTree.Node) -> [HTMLTree.Node] {
        let nodes = allDescendants(article).filter { node in
            guard name(node) == "div" else { return false }
            let dir = (attr(node, "dir") ?? "").lowercased()
            let lang = attr(node, "lang") ?? ""
            let cls = (attr(node, "class") ?? "").lowercased()
            guard dir == "auto", !lang.isEmpty, cls.contains("whitespace-pre-wrap") else { return false }
            return !xIsExcluded(node, in: article)
        }
        return topmost(nodes)
    }

    private static func xBodyTextLength(in article: HTMLTree.Node) -> Int {
        if let tweet = xTweetTextNodes(in: article).first {
            return cleanText(tweet).count
        }
        let prewrap = xPreWrapNodes(in: article)
        if !prewrap.isEmpty {
            return prewrap.reduce(0) { $0 + cleanText($1).count }
        }
        return 0
    }

    private static func xBody(in article: HTMLTree.Node, baseURL: URL?) -> String {
        replaceXEmojiImages(in: article)
        if let tweet = xTweetTextNodes(in: article).first {
            return HTMLMarkdown.renderPreWrap(tweet, baseURL: baseURL)
        }
        let prewrap = xPreWrapNodes(in: article)
        if !prewrap.isEmpty {
            return prewrap.map { HTMLMarkdown.renderPreWrap($0, baseURL: baseURL) }.joined(separator: "\n\n")
        }
        let hints = allDescendants(article).filter { node in
            let testid = (attr(node, "data-testid") ?? "").lowercased()
            guard testid.contains("article") || testid.contains("longform") || testid.contains("note") else {
                return false
            }
            return !xIsExcluded(node, in: article)
        }
        if let container = topmost(hints).max(by: { $0.textLength < $1.textLength }) {
            return HTMLMarkdown.renderPreWrap(container, baseURL: baseURL)
        }
        let paragraphs = allDescendants(article).filter { name($0) == "p" && !xIsExcluded($0, in: article) }
        if !paragraphs.isEmpty {
            return paragraphs.map { HTMLMarkdown.renderPreWrap($0, baseURL: baseURL) }.joined(separator: "\n\n")
        }
        let blocks = allDescendants(article).filter { node in
            guard ["div", "section", "span"].contains(name(node)) else { return false }
            guard !xIsExcluded(node, in: article), !containsXChrome(node) else { return false }
            return cleanText(node).count >= 20
        }
        if let block = topmost(blocks).max(by: { cleanText($0).count < cleanText($1).count }) {
            return HTMLMarkdown.renderPreWrap(block, baseURL: baseURL)
        }
        return ""
    }

    private static func containsXChrome(_ node: HTMLTree.Node) -> Bool {
        let testid = (attr(node, "data-testid") ?? "").lowercased()
        if testid == "user-name" || testid.contains("quote") { return true }
        let role = (attr(node, "role") ?? "").lowercased()
        if role == "group" || role == "link" { return true }
        for descendant in allDescendants(node) {
            if name(descendant) == "time" { return true }
            let childTestid = (attr(descendant, "data-testid") ?? "").lowercased()
            if childTestid == "user-name" || childTestid.contains("quote") { return true }
            if (attr(descendant, "role") ?? "").lowercased() == "group" { return true }
        }
        return false
    }

    /// X 的表情图片换成 alt 文本；否则正文会多出一堆 `![😂](abs.twimg.com/emoji/...)`。
    private static func replaceXEmojiImages(in node: HTMLTree.Node) {
        for child in node.children {
            if name(child) == "img" {
                let src = (attr(child, "src") ?? attr(child, "data-src") ?? "").lowercased()
                if src.contains("/emoji/") || src.contains("abs.twimg.com/emoji") {
                    let alt = attr(child, "alt") ?? ""
                    child.kind = .text(alt)
                    child.children = []
                    continue
                }
            }
            replaceXEmojiImages(in: child)
        }
    }

    private static func xImageMarkdowns(in article: HTMLTree.Node, baseURL: URL?) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for node in allDescendants(article) where name(node) == "img" {
            if xIsExcluded(node, in: article) { continue }
            if hasAncestor(node, before: article, where: isXQuoteLike) { continue }
            let src = (attr(node, "src") ?? attr(node, "data-src") ?? "").lowercased()
            if src.contains("profile_images") || src.contains("/emoji/") || src.contains("abs.twimg.com/emoji") {
                continue
            }
            let markdown = HTMLMarkdown.imageMarkdown(node, baseURL: baseURL)
            guard markdown.hasPrefix("![") else { continue }
            if seen.insert(markdown).inserted { out.append(markdown) }
        }
        return out
    }

    private static func xAuthor(
        in article: HTMLTree.Node,
        raw: String,
        structured: ClipExtractor.JSONLDMetadata
    ) -> String {
        let userNames = allDescendants(article).filter {
            (attr($0, "data-testid") ?? "").lowercased() == "user-name"
                && !hasAncestor($0, before: article, where: isXQuoteLike)
        }
        if let userName = userNames.first {
            let anchors = allDescendants(userName).filter { name($0) == "a" }
            for anchor in anchors {
                let href = attr(anchor, "href") ?? ""
                if ClipURL.xStatusID(fromHref: href) != nil { continue }
                let text = cleanText(anchor)
                if text.isEmpty || text.hasPrefix("@") { continue }
                return text
            }
            for anchor in anchors {
                let text = cleanText(anchor)
                if text.hasPrefix("@") { return text }
            }
        }
        for key in ["article:author", "og:article:author", "author", "twitter:creator"] {
            if let value = ClipExtractor.metaContent(in: raw, key: key), !value.isEmpty {
                return normalizedXAuthor(value)
            }
        }
        if !structured.author.isEmpty { return normalizedXAuthor(structured.author) }
        if let title = ClipExtractor.pageTitle(in: raw), let parsed = xAuthorFromTitle(title) {
            return parsed
        }
        return ""
    }

    private static func normalizedXAuthor(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        if let url = URL(string: value), let host = url.host?.lowercased(), ClipURL.isXHost(host) {
            if let handle = url.path.split(separator: "/").first.map(String.init), !handle.isEmpty {
                return handle.hasPrefix("@") ? handle : "@" + handle
            }
        }
        return value
    }

    private static func xAuthorFromTitle(_ title: String) -> String? {
        let pattern = #"^(.+?)\s*(?:\(@[A-Za-z0-9_]+\))?\s+on\s+(?:X|Twitter)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = title as NSString
        guard let match = regex.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        var value = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = value.range(of: " (@") {
            value = String(value[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value.isEmpty ? nil : value
    }

    private static func xPublished(
        in article: HTMLTree.Node,
        raw: String,
        structured: ClipExtractor.JSONLDMetadata
    ) -> String {
        let times = allDescendants(article).filter {
            name($0) == "time" && !hasAncestor($0, before: article, where: isXQuoteLike)
        }
        var editedFallback: String?
        for time in times {
            let text = cleanText(time)
            let datetime = attr(time, "datetime") ?? ""
            guard let date = normalizedDate(datetime) ?? dateInText(text) else { continue }
            if isEditedMarker(text) {
                if editedFallback == nil { editedFallback = date }
            } else {
                return date
            }
        }
        if let editedFallback { return editedFallback }
        for key in ["article:published_time", "og:article:published_time", "og:updated_time", "article:modified_time"] {
            if let value = ClipExtractor.metaContent(in: raw, key: key),
               let date = normalizedDate(value) ?? dateInText(value) {
                return date
            }
        }
        if !structured.published.isEmpty {
            return normalizedDate(structured.published) ?? structured.published
        }
        return ""
    }

    private static func isEditedMarker(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("编辑") || lower.contains("edited")
    }

    private static let xBlockedPhrases = [
        "this post is unavailable", "something went wrong", "rate limit",
        "这条帖子无法查看", "访问受限", "该帖子已被删除",
    ]

    private static func xLoginWall(_ raw: String) -> Bool {
        containsAny(raw, [
            "sign in to x", "log in to x", "登录后查看", "请登录", "登录 x",
            "/login", "signin", "join x today",
        ])
    }

    // MARK: - 微信公众号

    private static let wechatBlockedPhrases = [
        "环境异常", "完成验证", "访问过于频繁", "该内容已被发布者删除",
        "此内容因违规无法查看", "该内容已被删除", "链接已过期", "参数错误",
    ]

    static func extractWeChat(html raw: String, baseURL: URL?) throws -> ClipExtractor.Article {
        let structured = ClipExtractor.jsonLD(in: raw)
        var article = ClipExtractor.Article()
        article.title = ClipExtractor.pageTitle(in: raw) ?? ""

        var site = ClipExtractor.metaContent(in: raw, key: "og:site_name")
            ?? ClipExtractor.metaContent(in: raw, key: "application-name") ?? ""
        if site.isEmpty || site == "微信公众平台", let nickname = ClipExtractor.wechatNickname(in: raw) {
            site = nickname
        }
        if site.isEmpty { site = structured.site }
        article.site = site

        var author = ClipExtractor.metaContent(in: raw, key: "article:author")
            ?? ClipExtractor.metaContent(in: raw, key: "og:article:author")
            ?? ClipExtractor.metaContent(in: raw, key: "author") ?? ""
        if author.isEmpty, let scriptAuthor = ClipExtractor.wechatAuthor(in: raw) {
            author = scriptAuthor
        }
        if author.isEmpty { author = structured.author }
        article.author = author

        var published = ClipExtractor.metaContent(in: raw, key: "article:published_time") ?? ""
        if published.isEmpty, let seconds = ClipExtractor.wechatPublishedSeconds(in: raw) {
            published = ClipExtractor.beijingDate(fromUnixSeconds: seconds) ?? ""
        }
        if published.isEmpty { published = structured.published }
        article.published = published

        let root = HTMLTree.parse(raw)
        guard let content = allDescendants(root).first(where: {
            (attr($0, "id") ?? "").lowercased() == "js_content"
        }) else {
            if containsAny(raw, wechatBlockedPhrases) { throw ClipExtractionError.blocked(site: "微信") }
            if containsAny(raw, ["登录后查看", "请在微信客户端打开", "微信扫一扫登录"]) {
                throw ClipExtractionError.loginRequired(site: "微信")
            }
            throw ClipExtractionError.contentUnavailable(site: "微信")
        }

        let rawContent = cleanText(content)
        if rawContent.count < 200, containsAny(rawContent, wechatBlockedPhrases) {
            throw ClipExtractionError.blocked(site: "微信")
        }
        let truncated = hasTruncationControl(in: content)
        HTMLTree.prune(content)
        var body = ClipExtractor.postProcess(
            HTMLMarkdown.render(content, baseURL: baseURL),
            title: article.title,
            wechat: true
        )
        body = ClipExtractor.dedupeRepeatedParagraphs(body)
        guard !body.isEmpty else {
            if containsAny(rawContent, wechatBlockedPhrases) {
                throw ClipExtractionError.blocked(site: "微信")
            }
            throw ClipExtractionError.contentUnavailable(site: "微信")
        }
        article.body = body
        article.quality = siteQuality(body: body, truncated: truncated || hasTruncationLine(in: body))
        return article
    }

    // MARK: - 知乎

    static func extractZhihuAnswer(html raw: String, baseURL: URL?, answerID: String) throws -> ClipExtractor.Article {
        let root = HTMLTree.parse(raw)
        let structured = ClipExtractor.jsonLD(in: raw)
        guard let container = findZhihuContainer(root: root, id: answerID, kind: "answer") else {
            let hasOther = zhihuHasAnyContainer(root: root, kind: "answer")
            if hasOther { throw ClipExtractionError.targetNotFound(site: "知乎回答") }
            if hasZhihuLoginMarker(raw) { throw ClipExtractionError.loginRequired(site: "知乎") }
            if hasZhihuBlockedMarker(raw) { throw ClipExtractionError.blocked(site: "知乎") }
            throw ClipExtractionError.targetNotFound(site: "知乎回答")
        }
        guard let contentNode = zhihuContentNode(in: container) else {
            if hasZhihuLoginMarker(raw) || hasZhihuLoginMarker(cleanText(container)) {
                throw ClipExtractionError.loginRequired(site: "知乎")
            }
            throw ClipExtractionError.contentUnavailable(site: "知乎")
        }
        let rawContent = cleanText(contentNode)
        if rawContent.count < 100, hasZhihuLoginMarker(rawContent) {
            throw ClipExtractionError.loginRequired(site: "知乎")
        }
        if rawContent.count < 100, hasZhihuBlockedMarker(rawContent) {
            throw ClipExtractionError.blocked(site: "知乎")
        }
        let folded = zhihuIsFolded(container: container, content: contentNode)
        let article = makeZhihuArticle(
            container: container,
            content: contentNode,
            raw: raw,
            structured: structured,
            folded: folded,
            baseURL: baseURL
        )
        return try finishZhihuArticle(article)
    }

    static func extractZhihuColumn(html raw: String, baseURL: URL?, articleID: String) throws -> ClipExtractor.Article {
        let root = HTMLTree.parse(raw)
        let structured = ClipExtractor.jsonLD(in: raw)
        var container = findZhihuContainer(root: root, id: articleID, kind: "article")
        if container == nil {
            let hasOther = zhihuHasAnyContainer(root: root, kind: "article")
            let canonical = canonicalURLString(in: raw) ?? ""
            let canonicalMatches = canonical.contains("/p/\(articleID)") || canonical.contains("/article/\(articleID)")
            if !hasOther || canonicalMatches {
                let mains = allDescendants(root).filter { zhihuIsArticleMain($0) }
                let top = topmost(mains)
                if top.count == 1 {
                    container = top[0]
                } else if let main = top.max(by: { $0.textLength < $1.textLength }) {
                    container = main
                }
            }
        }
        guard let container else {
            if hasZhihuLoginMarker(raw) { throw ClipExtractionError.loginRequired(site: "知乎") }
            if hasZhihuBlockedMarker(raw) { throw ClipExtractionError.blocked(site: "知乎") }
            throw ClipExtractionError.targetNotFound(site: "知乎文章")
        }
        let contentNode = zhihuContentNode(in: container) ?? container
        let rolledBack = cleanText(contentNode)
        if rolledBack.count < 100, hasZhihuLoginMarker(rolledBack) {
            throw ClipExtractionError.loginRequired(site: "知乎")
        }
        if rolledBack.count < 100, hasZhihuBlockedMarker(rolledBack) {
            throw ClipExtractionError.blocked(site: "知乎")
        }
        let folded = zhihuIsFolded(container: container, content: contentNode)
        let article = makeZhihuArticle(
            container: container,
            content: contentNode,
            raw: raw,
            structured: structured,
            folded: folded,
            baseURL: baseURL
        )
        return try finishZhihuArticle(article)
    }

    private static func makeZhihuArticle(
        container: HTMLTree.Node,
        content: HTMLTree.Node,
        raw: String,
        structured: ClipExtractor.JSONLDMetadata,
        folded: Bool,
        baseURL: URL?
    ) -> ClipExtractor.Article {
        var article = ClipExtractor.Article()
        article.title = cleanZhihuTitle(ClipExtractor.pageTitle(in: raw) ?? "")
        article.site = ClipExtractor.metaContent(in: raw, key: "og:site_name") ?? "知乎"
        article.author = zhihuAuthor(in: container, raw: raw, structured: structured)
        article.published = zhihuPublished(in: container, raw: raw, structured: structured)
        let truncated = folded || hasTruncationControl(in: container)
        HTMLTree.prune(content)
        var body = cleanSiteBody(HTMLMarkdown.render(content, baseURL: baseURL))
        if body.isEmpty {
            let fallback = cleanText(content)
            if !fallback.isEmpty { body = fallback }
        }
        article.body = body
        article.quality = siteQuality(body: body, truncated: truncated || hasTruncationLine(in: body))
        return article
    }

    private static func finishZhihuArticle(_ article: ClipExtractor.Article) throws -> ClipExtractor.Article {
        guard !article.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClipExtractionError.contentUnavailable(site: "知乎")
        }
        return article
    }

    private static func findZhihuContainer(root: HTMLTree.Node, id: String, kind: String) -> HTMLTree.Node? {
        var matches: [HTMLTree.Node] = []
        for node in allDescendants(root) where zhihuNodeMatchesID(node, id: id, kind: kind) {
            matches.append(node)
        }
        if matches.isEmpty {
            for node in allDescendants(root) where name(node) == "meta" {
                let itemprop = (attr(node, "itemprop") ?? "").lowercased()
                guard itemprop == "identifier", attr(node, "content") == id else { continue }
                var current = node.parent
                var depth = 0
                while let parent = current, depth < 4 {
                    if ["div", "article", "section"].contains(name(parent)), parent.textLength > 20 {
                        matches.append(parent)
                        break
                    }
                    current = parent.parent
                    depth += 1
                }
            }
        }
        return matches.max { $0.textLength < $1.textLength }
    }

    private static func zhihuHasAnyContainer(root: HTMLTree.Node, kind: String) -> Bool {
        for node in allDescendants(root) {
            let nodeID = (attr(node, "id") ?? "").lowercased()
            if kind == "answer" {
                if nodeID.hasPrefix("answer-") || nodeID.hasPrefix("answer_") { return true }
                if (attr(node, "name") ?? "").lowercased() == "answer" { return true }
            } else {
                if nodeID.hasPrefix("article-") || nodeID.hasPrefix("article_")
                    || nodeID.hasPrefix("post-") || nodeID.hasPrefix("post_") { return true }
                if (attr(node, "name") ?? "").lowercased() == "article" { return true }
            }
            for key in ["data-zop", "data-za-extra-module"] {
                if let raw = attr(node, key), jsonHasType(raw, type: kind) { return true }
            }
        }
        return false
    }

    private static func zhihuNodeMatchesID(_ node: HTMLTree.Node, id: String, kind: String) -> Bool {
        let nodeID = (attr(node, "id") ?? "").lowercased()
        let idLower = id.lowercased()
        if kind == "answer" {
            if nodeID == "answer-\(idLower)" || nodeID == "answer_\(idLower)" { return true }
            if attr(node, "data-answer-id") == id { return true }
        } else {
            if nodeID == "article-\(idLower)" || nodeID == "article_\(idLower)"
                || nodeID == "post-\(idLower)" || nodeID == "post_\(idLower)" { return true }
            if attr(node, "data-article-id") == id || attr(node, "data-post-id") == id { return true }
        }
        if attr(node, "data-id") == id || attr(node, "data-item-id") == id { return true }
        for key in ["data-zop", "data-za-extra-module", "data-za-detail-view-id", "data-za-module"] {
            if let value = attr(node, key), jsonMatches(value, id: id, type: kind) { return true }
        }
        return false
    }

    private static func jsonMatches(_ raw: String, id: String, type: String) -> Bool {
        let text = ClipExtractor.decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if text == id { return true }
        if let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) {
            return jsonObjectMatches(object, id: id, type: type)
        }
        let escaped = NSRegularExpression.escapedPattern(for: id)
        let pattern = "\"(?:answerId|articleId|itemId|postId|id)\"\\s*:\\s*\"?\(escaped)\"?(?=[,}\\]\\s])"
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func jsonHasType(_ raw: String, type: String) -> Bool {
        let text = ClipExtractor.decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else { return false }
        return jsonObjectHasType(object, type: type)
    }

    private static func jsonObjectHasType(_ value: Any, type: String) -> Bool {
        if let dict = value as? [String: Any] {
            if let rawType = dict["type"] as? String, rawType.lowercased().contains(type) { return true }
            for (_, child) in dict where jsonObjectHasType(child, type: type) { return true }
        } else if let array = value as? [Any] {
            for child in array where jsonObjectHasType(child, type: type) { return true }
        }
        return false
    }

    private static func jsonObjectMatches(_ value: Any, id: String, type: String) -> Bool {
        if let dict = value as? [String: Any] {
            if let rawType = dict["type"] as? String, !rawType.lowercased().contains(type) {
                // 这个对象是别的类型，但仍可能包着目标卡片，继续递归。
            } else {
                let keys: [String]
                if type == "answer" {
                    keys = ["answerId", "itemId", "id"]
                } else {
                    keys = ["articleId", "itemId", "postId", "id"]
                }
                for key in keys {
                    for (dictKey, dictValue) in dict where dictKey.lowercased() == key.lowercased() {
                        if jsonValueString(dictValue) == id { return true }
                    }
                }
            }
            for (_, child) in dict where jsonObjectMatches(child, id: id, type: type) { return true }
        } else if let array = value as? [Any] {
            for child in array where jsonObjectMatches(child, id: id, type: type) { return true }
        }
        return false
    }

    private static func jsonValueString(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func jsonStringValue(_ raw: String, key: String) -> String? {
        let text = ClipExtractor.decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for (dictKey, value) in object where dictKey.lowercased() == key.lowercased() {
            if let string = value as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func zhihuContentNode(in container: HTMLTree.Node) -> HTMLTree.Node? {
        var candidates: [HTMLTree.Node] = []
        if zhihuIsContentNode(container) { candidates.append(container) }
        for node in allDescendants(container) where zhihuIsContentNode(node) {
            if zhihuHasChromeAncestor(node, before: container) { continue }
            candidates.append(node)
        }
        guard !candidates.isEmpty else { return nil }
        let ztext = candidates.filter { tokens($0).contains("ztext") }
        let pool = ztext.isEmpty ? candidates : ztext
        return pool.max { $0.textLength < $1.textLength }
    }

    private static func zhihuIsContentNode(_ node: HTMLTree.Node) -> Bool {
        let toks = Set(tokens(node))
        if toks.contains("richtext") || toks.contains("ztext") { return true }
        let itemprop = (attr(node, "itemprop") ?? "").lowercased()
        return itemprop == "text" || itemprop == "articlebody"
    }

    private static func zhihuHasChromeAncestor(_ node: HTMLTree.Node, before stop: HTMLTree.Node) -> Bool {
        var current: HTMLTree.Node? = node
        while let item = current, item !== stop {
            let toks = Set(tokens(item))
            let chrome: Set<String> = [
                "comment", "comments", "recommend", "recommendation", "recommendationlist",
                "related", "actions", "footer", "reward", "share", "authorinfo",
                "contentitem-actions",
            ]
            if !toks.isDisjoint(with: chrome) { return true }
            if item.signature.contains("contentitem-actions") { return true }
            current = item.parent
        }
        return false
    }

    private static func zhihuIsFolded(container: HTMLTree.Node, content: HTMLTree.Node) -> Bool {
        if hasTruncationControl(in: container) { return true }
        let signature = container.signature + " " + content.signature
        if signature.contains("is-collapsed") || signature.contains("richcontent--collapse")
            || signature.contains("folded") || signature.contains("fold") {
            return true
        }
        return false
    }

    private static func zhihuAuthor(
        in container: HTMLTree.Node,
        raw: String,
        structured: ClipExtractor.JSONLDMetadata
    ) -> String {
        if let zop = attr(container, "data-zop"), let name = jsonStringValue(zop, key: "authorName") {
            return name
        }
        for node in allDescendants(container) {
            if let zop = attr(node, "data-zop"), let name = jsonStringValue(zop, key: "authorName") {
                return name
            }
        }
        let authorNodes = allDescendants(container).filter { node in
            let toks = Set(tokens(node))
            return toks.contains("authorinfo") || toks.contains("authorname")
                || (toks.contains("author") && (toks.contains("name") || toks.contains("info")))
        }
        for node in authorNodes {
            for descendant in [node] + allDescendants(node) where name(descendant) == "meta" {
                if (attr(descendant, "itemprop") ?? "").lowercased() == "name",
                   let content = attr(descendant, "content"), !content.isEmpty {
                    return content
                }
            }
            for descendant in [node] + allDescendants(node) where name(descendant) == "a" {
                let text = cleanText(descendant)
                if !text.isEmpty { return text }
            }
            let text = cleanText(node)
            if !text.isEmpty { return text }
        }
        for key in ["author", "article:author", "og:article:author"] {
            if let value = ClipExtractor.metaContent(in: raw, key: key), !value.isEmpty { return value }
        }
        return structured.author
    }

    private static func zhihuPublished(
        in container: HTMLTree.Node,
        raw: String,
        structured: ClipExtractor.JSONLDMetadata
    ) -> String {
        let nodes = [container] + allDescendants(container)
        for node in nodes where name(node) == "meta" {
            let itemprop = (attr(node, "itemprop") ?? "").lowercased()
            let prop = (attr(node, "property") ?? attr(node, "name") ?? "").lowercased()
            if itemprop == "datepublished" || prop == "article:published_time" || prop == "datepublished" {
                if let content = attr(node, "content"), let date = normalizedDate(content) ?? dateInText(content) {
                    return date
                }
            }
        }
        for node in nodes where name(node) == "time" {
            if let datetime = attr(node, "datetime"), let date = normalizedDate(datetime) ?? dateInText(datetime) {
                return date
            }
        }
        for node in nodes {
            let toks = Set(tokens(node))
            if toks.contains("time") || toks.contains("date")
                || node.signature.contains("contentitem-time") || node.signature.contains("post-time") {
                let text = cleanText(node)
                if text.count <= 60, let date = dateInText(text) { return date }
            }
        }
        for key in ["article:published_time", "og:article:published_time", "og:updated_time"] {
            if let value = ClipExtractor.metaContent(in: raw, key: key),
               let date = normalizedDate(value) ?? dateInText(value) {
                return date
            }
        }
        if let meta = metaItempropContent(in: raw, itemprop: "datePublished"),
           let date = normalizedDate(meta) ?? dateInText(meta) {
            return date
        }
        if !structured.published.isEmpty { return normalizedDate(structured.published) ?? structured.published }
        return ""
    }

    private static func zhihuIsArticleMain(_ node: HTMLTree.Node) -> Bool {
        if name(node) == "article" { return true }
        let sig = node.signature
        return sig.contains("post-main") || sig.contains("postmain")
    }

    private static func cleanZhihuTitle(_ raw: String) -> String {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - 知乎", " -知乎", "_知乎", " | 知乎", "—知乎"] {
            if title.hasSuffix(suffix) {
                title.removeLast(suffix.count)
                break
            }
        }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let zhihuLoginPhrases = [
        "登录后查看", "登录后继续", "登录查看完整", "请先登录", "请登录",
        "立即登录", "扫码登录", "signflow", "sign flow", "loginmodal",
        "安全验证", "完成验证", "验证码", "captcha", "滑动验证",
    ]

    private static let zhihuBlockedPhrases = [
        "该内容已被删除", "内容已删除", "页面不存在", "内容不存在",
        "无法查看", "封禁", "403", "404",
    ]

    private static func hasZhihuLoginMarker(_ raw: String) -> Bool {
        containsAny(raw, zhihuLoginPhrases)
    }

    private static func hasZhihuBlockedMarker(_ raw: String) -> Bool {
        containsAny(raw, zhihuBlockedPhrases)
    }

    private static func canonicalURLString(in html: String) -> String? {
        let patterns = [
            "(?is)<link[^>]*rel=[\"']canonical[\"'][^>]*href=[\"']([^\"']+)[\"']",
            "(?is)<link[^>]*href=[\"']([^\"']+)[\"'][^>]*rel=[\"']canonical[\"']",
        ]
        for pattern in patterns {
            if let value = firstRegexMatch(in: html, pattern: pattern) {
                return ClipExtractor.decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ClipExtractor.metaContent(in: html, key: "og:url")
    }

    private static func metaItempropContent(in html: String, itemprop: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: itemprop)
        let patterns = [
            "(?is)<meta[^>]*itemprop=[\"']\(escaped)[\"'][^>]*content=[\"']([^\"']*)[\"']",
            "(?is)<meta[^>]*content=[\"']([^\"']*)[\"'][^>]*itemprop=[\"']\(escaped)[\"']",
        ]
        for pattern in patterns {
            if let value = firstRegexMatch(in: html, pattern: pattern) {
                let cleaned = ClipExtractor.decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        return nil
    }

    // MARK: - 质量与截断

    private static let truncationPhrases: [String] = [
        "展开阅读全文", "阅读全文", "查看全文", "展开全文", "显示全部", "显示更多",
        "展开更多", "继续阅读", "read more", "show more", "show this thread",
    ]

    static func hasTruncationControl(in node: HTMLTree.Node) -> Bool {
        for descendant in allDescendants(node) {
            let text = cleanText(descendant).lowercased()
            guard !text.isEmpty, text.count <= 20 else { continue }
            if truncationPhrases.contains(where: { text == $0 || text.hasPrefix($0) }) {
                return true
            }
        }
        return false
    }

    static func hasTruncationLine(in body: String) -> Bool {
        let lines = body
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let last = lines.last else { return false }
        let lower = last.lowercased()
        if truncationPhrases.contains(where: { lower == $0 || (lower.hasPrefix($0) && last.count <= 20) }) {
            return true
        }
        return last.count <= 40 && truncationPhrases.contains(where: { lower.contains($0) })
    }

    private static func siteQuality(body: String, truncated: Bool) -> ClipContentQuality {
        if truncated { return .suspectedTruncation }
        return body.trimmingCharacters(in: .whitespacesAndNewlines).count < ClipExtractor.minBodyLength
            ? .verifiedShort
            : .normal
    }

    // MARK: - 通用 DOM / 文本工具

    private static func name(_ node: HTMLTree.Node) -> String {
        node.name?.lowercased() ?? ""
    }

    private static func attr(_ node: HTMLTree.Node, _ key: String) -> String? {
        guard let raw = node.attrs[key] else { return nil }
        return ClipExtractor.decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tokens(_ node: HTMLTree.Node) -> [String] {
        node.signature.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func allDescendants(_ root: HTMLTree.Node) -> [HTMLTree.Node] {
        var out: [HTMLTree.Node] = []
        func walk(_ node: HTMLTree.Node) {
            for child in node.children {
                if child.isElement { out.append(child) }
                walk(child)
            }
        }
        walk(root)
        return out
    }

    private static func topmost(_ nodes: [HTMLTree.Node]) -> [HTMLTree.Node] {
        let identifiers = Set(nodes.map { ObjectIdentifier($0) })
        return nodes.filter { node in
            var current = node.parent
            while let parent = current {
                if identifiers.contains(ObjectIdentifier(parent)) { return false }
                current = parent.parent
            }
            return true
        }
    }

    private static func hasAncestor(
        _ node: HTMLTree.Node,
        before stop: HTMLTree.Node?,
        where predicate: (HTMLTree.Node) -> Bool
    ) -> Bool {
        var current = node.parent
        while let parent = current, parent !== stop {
            if predicate(parent) { return true }
            current = parent.parent
        }
        return false
    }

    private static func cleanText(_ node: HTMLTree.Node) -> String {
        ClipExtractor.normalizeWhitespace(ClipExtractor.decodeEntities(node.textContent()))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanSiteBody(_ raw: String) -> String {
        let text = raw
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = text.components(separatedBy: "\n").map { line in
            line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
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
        while let last = out.last, last.trimmingCharacters(in: .whitespaces).isEmpty { out.removeLast() }
        if let last = out.last {
            let lower = last.trimmingCharacters(in: .whitespaces).lowercased()
            if truncationPhrases.contains(where: { lower == $0 || (lower.hasPrefix($0) && last.count <= 20) }) {
                out.removeLast()
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func containsAny(_ raw: String, _ phrases: [String]) -> Bool {
        let lower = raw.lowercased()
        return phrases.contains { lower.contains($0.lowercased()) }
    }

    private static func normalizedDate(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let prefix = ClipExtractor.isoDatePrefix(trimmed) { return prefix }
        return dateInText(trimmed)
    }

    private static func dateInText(_ raw: String) -> String? {
        let pattern = #"(\d{4})[-年/.](\d{1,2})[-月/.](\d{1,2})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = raw as NSString
        guard let match = regex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 4,
              let year = Int(ns.substring(with: match.range(at: 1))),
              let month = Int(ns.substring(with: match.range(at: 2))),
              let day = Int(ns.substring(with: match.range(at: 3))),
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func firstRegexMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(location: 0, length: (text as NSString).length)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let matched = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[matched])
    }
}

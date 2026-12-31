import Foundation

/// 按网址定位正文的站点：X、知乎、微信公众号文章。
enum ClipSite: String, Equatable, Sendable {
    case x
    case zhihu
    case wechat

    var label: String {
        switch self {
        case .x: return "X"
        case .zhihu: return "知乎"
        case .wechat: return "微信公众号"
        }
    }

    static func site(for url: URL) -> ClipSite? {
        let host = ClipSiteTarget.normalizedHost(url)
        let xHosts: Set<String> = [
            "x.com", "www.x.com", "mobile.x.com",
            "twitter.com", "www.twitter.com", "mobile.twitter.com", "m.twitter.com",
        ]
        if xHosts.contains(host) { return .x }
        if host == "zhihu.com" || host.hasSuffix(".zhihu.com") { return .zhihu }
        if host == "mp.weixin.qq.com" || host.hasSuffix(".mp.weixin.qq.com") { return .wechat }
        return nil
    }
}

/// 一次按网址定位的抓取目标：站点、内容类型与目标 ID。
///
/// 目标 ID 只从用户给的原始网址解析；渲染页与静态页都要用它核对，重定向到登录页、
/// 首页或另一条帖时直接拒绝，不拿页面上别的帖子/回答顶上。
struct ClipSiteTarget: Equatable {
    enum Kind: Equatable {
        case xStatus
        case xArticle
        case zhihuAnswer
        case zhihuQuestion
        case zhihuArticle
        case wechatArticle
    }

    struct WeChatIdentity: Equatable {
        var slug: String?
        var biz: String?
        var mid: String?
        var idx: String?
        var sn: String?

        func matches(_ other: WeChatIdentity?) -> Bool {
            guard let other = other else { return false }
            if let slug = slug, !slug.isEmpty { return other.slug == slug }
            if let sn = sn, !sn.isEmpty {
                if let otherSN = other.sn, !otherSN.isEmpty { return otherSN == sn }
                if let biz = biz, let mid = mid, let idx = idx {
                    return other.biz == biz && other.mid == mid && other.idx == idx
                }
                return false
            }
            if let biz = biz, let mid = mid, let idx = idx {
                return other.biz == biz && other.mid == mid && other.idx == idx
            }
            return false
        }
    }

    var site: ClipSite
    var kind: Kind
    /// X 的 status ID、知乎回答/问题/专栏文章 ID、微信 `s/<slug>` 或 `sn`/`biz-mid-idx` 标识。
    var id: String
    /// 知乎回答对应的问题 ID；其他类型为空。
    var secondaryID: String? = nil
    /// 微信文章的 URL 标识。
    var wechat: WeChatIdentity? = nil
    /// 单测用回环地址模拟真实站点时显式指定；线上解析永远为 nil。
    var allowedHost: String? = nil

    // MARK: - 解析

    static func normalizedHost(_ url: URL) -> String {
        (url.host ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// 从原始网址解析目标。不支持的站点或缺少目标标识返回 nil（走通用抓取）。
    static func parse(_ url: URL) -> ClipSiteTarget? {
        guard let site = ClipSite.site(for: url) else { return nil }
        return parse(url, site: site)
    }

    private static func parse(_ url: URL, site: ClipSite) -> ClipSiteTarget? {
        let segments = url.path.split(separator: "/").map { String($0) }
        switch site {
        case .x:
            if let id = xStatusID(in: segments) {
                return ClipSiteTarget(site: .x, kind: .xStatus, id: id)
            }
            if let id = value(after: "article", in: segments), isDigits(id) {
                return ClipSiteTarget(site: .x, kind: .xArticle, id: id)
            }
            return nil
        case .zhihu:
            if let id = value(after: "p", in: segments), isDigits(id) {
                return ClipSiteTarget(site: .zhihu, kind: .zhihuArticle, id: id)
            }
            if let answerID = value(after: "answer", in: segments), isDigits(answerID) {
                var questionID: String?
                if let question = value(after: "question", in: segments), isDigits(question) {
                    questionID = question
                }
                return ClipSiteTarget(
                    site: .zhihu,
                    kind: .zhihuAnswer,
                    id: answerID,
                    secondaryID: questionID
                )
            }
            if let questionID = value(after: "question", in: segments), isDigits(questionID) {
                return ClipSiteTarget(site: .zhihu, kind: .zhihuQuestion, id: questionID)
            }
            return nil
        case .wechat:
            if let slug = value(after: "s", in: segments), !slug.isEmpty {
                return ClipSiteTarget(
                    site: .wechat,
                    kind: .wechatArticle,
                    id: slug,
                    wechat: WeChatIdentity(slug: slug)
                )
            }
            guard segments.isEmpty || segments == ["s"] else { return nil }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            var query: [String: String] = [:]
            for item in items where query[item.name] == nil {
                query[item.name] = item.value ?? ""
            }
            let biz = query["__biz"].flatMap { $0.isEmpty ? nil : $0 }
            let mid = query["mid"].flatMap { $0.isEmpty ? nil : $0 }
            let idx = query["idx"].flatMap { $0.isEmpty ? nil : $0 }
            let sn = query["sn"].flatMap { $0.isEmpty ? nil : $0 }
            let identity = WeChatIdentity(slug: nil, biz: biz, mid: mid, idx: idx, sn: sn)
            if let sn = sn {
                return ClipSiteTarget(site: .wechat, kind: .wechatArticle, id: sn, wechat: identity)
            }
            if let biz = biz, let mid = mid, let idx = idx {
                return ClipSiteTarget(
                    site: .wechat,
                    kind: .wechatArticle,
                    id: "\(biz)_\(mid)_\(idx)",
                    wechat: identity
                )
            }
            return nil
        }
    }

    private static func xStatusID(in segments: [String]) -> String? {
        for (index, segment) in segments.enumerated() {
            let token = segment.lowercased()
            guard token == "status" || token == "statuses", index + 1 < segments.count else { continue }
            let candidate = segments[index + 1]
            if isDigits(candidate) { return candidate }
        }
        return nil
    }

    private static func value(after key: String, in segments: [String]) -> String? {
        let target = key.lowercased()
        guard let index = segments.firstIndex(where: { $0.lowercased() == target }),
              index + 1 < segments.count else { return nil }
        return segments[index + 1]
    }

    private static func isDigits(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    // MARK: - 重定向与目标核对

    /// 校验跳转后的地址是否仍是同一个目标，并把登录页/验证页/验证码页认出来。
    func urlIssue(for url: URL) -> ClipWebCaptureError? {
        let host = Self.normalizedHost(url)
        var effectiveSite: ClipSite?
        if let detected = ClipSite.site(for: url) {
            effectiveSite = detected
        } else if let allowedHost = allowedHost?.lowercased(), host == allowedHost {
            effectiveSite = site
        }
        if let effective = effectiveSite, effective == site,
           let restricted = ClipSiteCapture.restrictedPathIssue(url, site: site) {
            return restricted
        }
        if !matches(url) {
            return .redirectedAway("跳转到 \(url.host ?? url.absoluteString)")
        }
        return nil
    }

    func matches(_ url: URL) -> Bool {
        guard let other = parseFinalURL(url) else { return false }
        switch kind {
        case .xStatus:
            return other.site == .x && other.kind == .xStatus && other.id == id
        case .xArticle:
            return other.site == .x && other.kind == .xArticle && other.id == id
        case .zhihuAnswer:
            guard other.site == .zhihu, other.kind == .zhihuAnswer, other.id == id else { return false }
            if let expected = secondaryID, let actual = other.secondaryID, expected != actual { return false }
            return true
        case .zhihuQuestion:
            guard other.site == .zhihu else { return false }
            switch other.kind {
            case .zhihuQuestion: return other.id == id
            case .zhihuAnswer: return other.secondaryID == id
            default: return false
            }
        case .zhihuArticle:
            return other.site == .zhihu && other.kind == .zhihuArticle && other.id == id
        case .wechatArticle:
            guard other.site == .wechat, other.kind == .wechatArticle else { return false }
            return wechat?.matches(other.wechat) ?? false
        }
    }

    private func parseFinalURL(_ url: URL) -> ClipSiteTarget? {
        let host = Self.normalizedHost(url)
        let effectiveSite: ClipSite
        if let detected = ClipSite.site(for: url) {
            effectiveSite = detected
        } else if let allowedHost = allowedHost?.lowercased(), host == allowedHost {
            effectiveSite = site
        } else {
            return nil
        }
        return Self.parse(url, site: effectiveSite)
    }

    // MARK: - 脚本配置

    var scriptConfig: [String: String] {
        var config: [String: String] = ["site": site.rawValue, "id": id]
        switch kind {
        case .xStatus:
            config["kind"] = "xStatus"
        case .xArticle:
            config["kind"] = "xArticle"
        case .zhihuAnswer:
            config["kind"] = "zhihuAnswer"
            config["questionId"] = secondaryID ?? ""
        case .zhihuQuestion:
            config["kind"] = "zhihuQuestion"
        case .zhihuArticle:
            config["kind"] = "zhihuArticle"
        case .wechatArticle:
            config["kind"] = "wechatArticle"
        }
        return config
    }
}

/// 站点抓取的判定：URL 分类、静态 HTML 安全校验、候选质量比较、文案与错误映射。
/// 纯函数，不碰 WebKit，单测直接验。
enum ClipSiteCapture {

    /// 站点目标内容最长等待多久（秒）；仍受整体抓取超时预算约束。
    static func targetWaitCap(for site: ClipSite) -> TimeInterval {
        switch site {
        case .x: return 5
        case .zhihu: return 5
        case .wechat: return 4
        }
    }

    /// 识别页面停在登录/验证/验证码/限流路径。
    static func restrictedPathIssue(_ url: URL, site: ClipSite) -> ClipWebCaptureError? {
        let path = url.path.lowercased()
        switch site {
        case .x:
            if path.hasPrefix("/i/flow/login") || path.hasPrefix("/i/flow/signup")
                || path.hasPrefix("/i/flow/single_sign_on") || path == "/login" || path.hasPrefix("/login/")
                || path == "/signup" || path.hasPrefix("/signup/") {
                return .loginRequired("X 页面跳到了登录地址")
            }
            if path.hasPrefix("/account/access") {
                return .accessBlocked("X 提示当前内容访问受限")
            }
        case .zhihu:
            if path.hasPrefix("/signin") || path.hasPrefix("/signup") || path.hasPrefix("/login")
                || path.hasPrefix("/auth/") {
                return .loginRequired("知乎页面跳到了登录地址")
            }
            if path.contains("/unhuman") || path.contains("/captcha") || path.contains("/sec_verify")
                || path.contains("/account/security") {
                return .accessBlocked("知乎要求安全验证")
            }
        case .wechat:
            if path.contains("/mp/wappoc") || path.contains("/mp/verify")
                || path.contains("/mp/captcha") || path.contains("/mp/security")
                || path.contains("/mp/getqr") || path.contains("/mp/wechatcaptcha") {
                return .accessBlocked("微信要求完成验证")
            }
        }
        return nil
    }

    /// 抓取错误归类：受限类错误不再触发静态回退/二次探测。
    static func normalizedRenderError(_ error: ClipWebCaptureError, target: ClipSiteTarget) -> ClipWebCaptureError {
        guard case .http(let code) = error else { return error }
        switch code {
        case 401, 403:
            return .loginRequired("\(target.site.label)返回 \(code)")
        case 429:
            return .accessBlocked("\(target.site.label)请求太频繁（429）")
        case 404, 410:
            return .contentUnavailable("\(target.site.label)返回 \(code)")
        default:
            return error
        }
    }

    static func localizedStaticError(_ error: ClipFetchError, site: ClipSite) -> Error {
        guard case .http(let code) = error else { return error }
        switch code {
        case 401, 403:
            return ClipWebCaptureError.loginRequired("\(site.label)返回 \(code)，可能需要登录")
        case 429:
            return ClipWebCaptureError.accessBlocked("\(site.label)请求太频繁（429）")
        case 404, 410:
            return ClipWebCaptureError.contentUnavailable("\(site.label)返回 \(code)")
        default:
            return error
        }
    }

    static func isRestricted(_ error: ClipWebCaptureError, target: ClipSiteTarget?) -> Bool {
        switch error {
        case .loginRequired, .accessBlocked, .contentUnavailable:
            return true
        case .http(let code):
            guard target != nil else { return false }
            return code == 401 || code == 403 || code == 429
        default:
            return false
        }
    }

    static func error(forWall wall: String) -> ClipWebCaptureError? {
        switch wall {
        case "login":
            return .loginRequired("页面要求登录")
        case "blocked":
            return .accessBlocked("页面要求验证或限制了访问")
        case "unavailable":
            return .contentUnavailable("页面提示内容不可查看")
        default:
            return nil
        }
    }

    // MARK: - 候选质量

    static func needsBetterCandidate(_ quality: ClipContentQuality) -> Bool {
        switch quality {
        case .suspectedTruncation, .summaryOnly: return true
        case .normal, .verifiedShort: return false
        }
    }

    private static func qualityRank(_ quality: ClipContentQuality) -> Int {
        switch quality {
        case .normal, .verifiedShort: return 2
        case .suspectedTruncation: return 1
        case .summaryOnly: return 0
        }
    }

    /// 候选是否更值得保留：先比质量档次，同档只在疑似截断/仅摘要之间比正文字数。
    static func isBetter(_ candidate: ClipIngest.Outcome, than current: ClipIngest.Outcome) -> Bool {
        let candidateRank = qualityRank(candidate.quality)
        let currentRank = qualityRank(current.quality)
        if candidateRank != currentRank { return candidateRank > currentRank }
        if candidateRank >= 2 { return false }
        return candidate.draft.body.count > current.draft.body.count
    }

    static func degradedWarning(for quality: ClipContentQuality) -> String? {
        switch quality {
        case .suspectedTruncation:
            return "抓到的正文可能被折叠或截断，建议先预览核对，必要时粘贴补全。"
        case .summaryOnly:
            return "只拿到了网页摘要，不是完整正文；建议粘贴补全后再保存。"
        case .normal, .verifiedShort:
            return nil
        }
    }

    // MARK: - 目标容器候选 HTML

    /// 把目标容器与页面 head 拼成一份只含目标条目的候选 HTML，交给抽取器做备用候选。
    static func focusedDocument(doctype: String, headHTML: String, targetHTML: String) -> String? {
        let target = ClipSnapshotHTML.sanitize(targetHTML).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        // 目标容器候选只代表这一块内容，不能带着原页的 og:url 让兜底逻辑把错容器认成目标。
        let head = strippingURLMetadata(from: ClipSnapshotHTML.sanitize(headHTML))
        let headPart = head.isEmpty ? "<head></head>" : head
        let docType = doctype.isEmpty ? "<!DOCTYPE html>" : doctype
        return "\(docType)\n<html>\(headPart)<body>\(target)</body></html>"
    }

    private static func strippingURLMetadata(from html: String) -> String {
        var out = html
        let patterns = [
            #"(?is)<meta\b[^>]*\bproperty\s*=\s*["']og:url["'][^>]*>"#,
            #"(?is)<meta\b[^>]*\bname\s*=\s*["']og:url["'][^>]*>"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(out.startIndex..<out.endIndex, in: out)
            out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: "")
        }
        return out
    }

    // MARK: - 静态 HTML 校验

    /// 校验一个页面（静态回退或渲染后的二次兜底）：先看最终地址，再看页面能不能证明拿到目标正文，
    /// 或至少是目标条目的摘要。登录/拦截/错帖/已删除都返回对应的本地化错误。
    static func inspect(html: String, url: URL, target: ClipSiteTarget) -> ClipWebCaptureError? {
        if let issue = target.urlIssue(for: url) { return issue }
        let visible = visibleText(in: html)
        let length = visible.count
        switch target.site {
        case .x:
            if target.kind == .xArticle {
                // X 长文页即使还带着文章容器与正文，只要页面停在登录墙/拦截页也不能当有效文章。
                if let login = xLoginIssue(html: html, visible: visible) { return login }
                if let blocked = xBlockedIssue(visible) { return blocked }
            }
            if hasXStrongContent(html: html, target: target, visibleLength: length) { return nil }
            if let login = xLoginIssue(html: html, visible: visible) { return login }
            if let unavailable = xUnavailableIssue(visible) { return unavailable }
            if let blocked = xBlockedIssue(visible) { return blocked }
            if hasXWeakEvidence(html: html, target: target), !metaDescription(in: html).isEmpty {
                return nil
            }
            return .targetUnavailable("X 页面里没有找到这条帖子/文章的正文")
        case .zhihu:
            if hasZhihuStrongContent(html: html, target: target, visibleLength: length) { return nil }
            if let login = zhihuLoginIssue(html: html, visible: visible) { return login }
            if let blocked = zhihuBlockedIssue(visible) { return blocked }
            if let unavailable = zhihuUnavailableIssue(visible) { return unavailable }
            if zhihuHasEvidence(html: html, target: target), metaDescription(in: html).count >= 40 {
                return nil
            }
            return .targetUnavailable("知乎页面里没有找到目标回答或文章的正文")
        case .wechat:
            let assessment = ClipSiteExtractor.assessWeChatPage(html: html)
            if let issue = assessment.issue {
                switch issue {
                case .blocked:
                    return .accessBlocked("微信要求验证或限制访问")
                case .loginRequired:
                    return .loginRequired("微信页面提示需要登录")
                default:
                    return .contentUnavailable("微信提示这篇文章不可查看")
                }
            }
            if assessment.usableContent { return nil }
            return .targetUnavailable("微信页面里没有找到文章正文")
        }
    }

    // MARK: - 文本与证据工具

    private static func replace(_ text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func containsMatch(_ text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func escaped(_ text: String) -> String {
        NSRegularExpression.escapedPattern(for: text)
    }

    static func visibleText(in html: String) -> String {
        var text = html
        text = replace(text, pattern: #"(?is)<(script|style|noscript|template)\b[^>]*>.*?</\1\s*>"#, with: " ")
        text = replace(text, pattern: #"(?s)<!--.*?-->"#, with: " ")
        text = replace(text, pattern: #"(?is)<[^>]+>"#, with: " ")
        text = ClipExtractor.decodeEntities(text)
        text = replace(text, pattern: #"\s+"#, with: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func metaDescription(in html: String) -> String {
        let og = ClipExtractor.metaContent(in: html, key: "og:description") ?? ""
        let plain = ClipExtractor.metaContent(in: html, key: "description") ?? ""
        return og.count >= plain.count ? og : plain
    }

    // X

    private static func hasXStrongContent(html: String, target: ClipSiteTarget, visibleLength: Int) -> Bool {
        let idPattern = escaped(target.id)
        switch target.kind {
        case .xStatus:
            let linkPattern = #"(?is)<a\b[^>]*\bhref\s*=\s*["'][^"']*/status(?:es)?/"#
                + idPattern + #"(?:[/?"'#]|$)"#
            guard containsMatch(html, pattern: linkPattern) else { return false }
            let lower = html.lowercased()
            let bodySignal = lower.contains("whitespace-pre-wrap")
                || lower.contains("data-testid=\"tweettext\"")
                || lower.contains("data-testid='tweettext'")
            return bodySignal || visibleLength > 400
        case .xArticle:
            guard hasXArticleEvidence(html: html, id: target.id) else { return false }
            let lower = html.lowercased()
            let bodySignal = lower.contains("whitespace-pre-wrap")
                || lower.contains("data-testid=\"tweettext\"")
                || lower.contains("data-testid='tweettext'")
                || lower.contains("data-testid=\"article\"")
                || lower.contains("data-testid='article'")
                || lower.contains("longform")
                || lower.contains("<article")
            return bodySignal || visibleLength > 400
        default:
            return false
        }
    }

    private static func hasXArticleEvidence(html: String, id: String) -> Bool {
        let idPattern = escaped(id)
        let pattern = #"(?i)(?:/article/"# + idPattern + #"(?:[/?"'#&]|$)|(?:articleId|article_id)["']?\s*[:=]\s*["']?"#
            + idPattern + #"(?:\D|$))"#
        return containsMatch(html, pattern: pattern)
    }

    private static func hasXWeakEvidence(html: String, target: ClipSiteTarget) -> Bool {
        let idPattern = escaped(target.id)
        switch target.kind {
        case .xArticle:
            return hasXArticleEvidence(html: html, id: target.id)
        default:
            let pattern = #"(?:/status(?:es)?/|status_id["']?\s*[:=]\s*["']?|rest_id["']?\s*:\s*["']?)"#
                + idPattern + #"(?:\D|$)"#
            return containsMatch(html, pattern: pattern)
        }
    }

    private static func xLoginIssue(html: String, visible: String) -> ClipWebCaptureError? {
        let rawLower = html.lowercased()
        if rawLower.contains("data-testid=\"login\"") || rawLower.contains("data-testid='login'")
            || rawLower.contains("data-testid=\"signup\"") || rawLower.contains("data-testid='signup'") {
            return .loginRequired("X 页面停留在登录界面")
        }
        let lower = visible.lowercased()
        let markers = [
            "sign in to x", "log in to x", "join x today", "不要错过你感兴趣的内容",
            "创建账号", "使用 apple 登录", "手机号、邮箱或用户名",
        ]
        if markers.contains(where: { lower.contains($0) }) {
            return .loginRequired("X 页面提示需要登录")
        }
        return nil
    }

    private static func xUnavailableIssue(_ visible: String) -> ClipWebCaptureError? {
        let lower = visible.lowercased()
        let markers = [
            "this post is unavailable", "this post is not available", "this tweet is unavailable",
            "此帖子不可用", "这条帖子不可用", "account suspended", "账号已被冻结",
            "this account doesn't exist", "该账号不存在",
            "the thing you're looking for doesn't exist", "你正在寻找的页面不存在",
        ]
        if markers.contains(where: { lower.contains($0) }) {
            return .contentUnavailable("X 提示这条帖子不可查看")
        }
        return nil
    }

    private static func xBlockedIssue(_ visible: String) -> ClipWebCaptureError? {
        let lower = visible.lowercased()
        let markers = [
            "rate limit", "too many requests", "请求过于频繁", "请稍后再试",
            "something went wrong. try reloading", "出错了，请重试",
        ]
        if markers.contains(where: { lower.contains($0) }) {
            return .accessBlocked("X 暂时限制了访问")
        }
        return nil
    }

    // 知乎

    private static func hasRichText(_ html: String) -> Bool {
        let lower = html.lowercased()
        return lower.contains("richtext") || lower.contains("richcontent")
    }

    private static func zhihuHasEvidence(html: String, target: ClipSiteTarget) -> Bool {
        let id = escaped(target.id)
        switch target.kind {
        case .zhihuAnswer:
            let patterns = [
                #"/answer/"# + id + #"(?:[/?"'#&]|$)"#,
                #"(?i)\bname\s*=\s*["']"# + id + #"["']"#,
                #"(?i)\bid\s*=\s*["'](?:answer-)?"# + id + #"["']"#,
                #"(?i)(?:itemId|answerId|answer_id)(?:&quot;|["'])?\s*[:=]\s*(?:&quot;|["'])?"# + id + #"(?:\D|$)"#,
                #"(?i)["']id["']\s*:\s*["']?"# + id + #"(?:\D|$)"#,
            ]
            return patterns.contains { containsMatch(html, pattern: $0) }
        case .zhihuQuestion:
            let patterns = [
                #"/question/"# + id + #"(?:[/?"'#&]|$)"#,
                #"(?i)(?:questionId|question_id|itemId)(?:&quot;|["'])?\s*[:=]\s*(?:&quot;|["'])?"# + id + #"(?:\D|$)"#,
                #"(?i)\bid\s*=\s*["'](?:question-|question_)?"# + id + #"["']"#,
                #"(?i)data-(?:question)-id\s*=\s*["']"# + id + #"["']"#,
            ]
            return patterns.contains { containsMatch(html, pattern: $0) }
        case .zhihuArticle:
            let patterns = [
                #"/p/"# + id + #"(?:[/?"'#&]|$)"#,
                #"/article/"# + id + #"(?:[/?"'#&]|$)"#,
                #"(?i)(?:postId|articleId|itemId)(?:&quot;|["'])?\s*[:=]\s*(?:&quot;|["'])?"# + id + #"(?:\D|$)"#,
                #"(?i)\bid\s*=\s*["'](?:article-|article_|post-|post_)?"# + id + #"["']"#,
                #"(?i)data-(?:article|post|item)-id\s*=\s*["']"# + id + #"["']"#,
            ]
            return patterns.contains { containsMatch(html, pattern: $0) }
        default:
            return false
        }
    }

    private static func hasZhihuStrongContent(html: String, target: ClipSiteTarget, visibleLength: Int) -> Bool {
        guard hasRichText(html), visibleLength > 20 else { return false }
        let body = removingHead(html)
        return zhihuHasEvidence(html: body, target: target)
    }

    private static func removingHead(_ html: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?is)<head\b[^>]*>.*?</head\s*>"#) else {
            return html
        }
        let ns = html as NSString
        return regex.stringByReplacingMatches(
            in: html,
            options: [],
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        )
    }

    private static func zhihuLoginIssue(html: String, visible: String) -> ClipWebCaptureError? {
        let lower = visible.lowercased()
        let markers = [
            "登录后查看", "登录知乎", "扫码登录", "密码登录", "立即登录", "请先登录", "登录/注册",
            "sign in to continue",
        ]
        if markers.contains(where: { lower.contains($0) }) {
            return .loginRequired("知乎页面提示需要登录")
        }
        let rawLower = html.lowercased()
        if visible.count < 800 {
            if rawLower.contains("signflow") || rawLower.contains("signin")
                || rawLower.contains("sign-up") || rawLower.contains("login-form") {
                return .loginRequired("知乎页面停留在登录界面")
            }
        }
        return nil
    }

    private static func zhihuBlockedIssue(_ visible: String) -> ClipWebCaptureError? {
        let lower = visible.lowercased()
        let markers = [
            "安全验证", "系统检测到异常", "请求过于频繁", "操作过于频繁", "访问过于频繁",
            "人机验证", "当前网络环境存在风险", "您的请求参数异常", "验证码",
            "verify you are human", "unhuman", "captcha",
        ]
        if markers.contains(where: { lower.contains($0) }) {
            return .accessBlocked("知乎要求安全验证或限制了访问")
        }
        return nil
    }

    private static func zhihuUnavailableIssue(_ visible: String) -> ClipWebCaptureError? {
        let lower = visible.lowercased()
        let markers = [
            "你似乎来到了没有知识存在的荒原", "该问题已关闭", "该回答已被删除", "内容已被删除",
            "问题已被删除", "该内容暂时无法查看", "抱歉，你访问的页面不存在", "页面不存在",
        ]
        if markers.contains(where: { lower.contains($0) }) {
            return .contentUnavailable("知乎提示这条内容不可查看")
        }
        return nil
    }

}

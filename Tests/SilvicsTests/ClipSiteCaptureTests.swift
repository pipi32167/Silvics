import XCTest
@testable import Silvics

/// issue #123：按网址定位 X 长帖、知乎回答与微信公众号文章。
///
/// 分三层：
/// 1. 纯函数：目标 ID 解析、URL 重定向/登录页判定、静态 HTML 安全校验、候选质量比较。
/// 2. 抓取编排（注入桩）：受限不重复探测、静态回退不把登录页/错帖/摘要当成功、更优候选保留。
/// 3. 本机回环 WKWebView 模拟页：按目标 ID 等到动态载入、只在目标容器内展开、取消及时。
@MainActor
final class ClipSiteCaptureTests: XCTestCase {

    private var servers: [LocalHTTPServer] = []

    override func tearDown() {
        for server in servers { server.stop() }
        servers.removeAll()
        super.tearDown()
    }

    // MARK: - 工具

    private func startServer(_ routes: [String: LocalHTTPServer.Route]) async throws -> LocalHTTPServer {
        let server = LocalHTTPServer(routes: routes)
        try await server.start()
        servers.append(server)
        return server
    }

    private func localXArticleTarget(url: String, id: String) -> ClipSiteTarget {
        let parsed = URL(string: url)!
        return ClipSiteTarget(
            site: .x,
            kind: .xArticle,
            id: id,
            allowedHost: parsed.host ?? "127.0.0.1"
        )
    }

    private func localTarget(site: ClipSite, url: String) -> ClipSiteTarget {
        let parsed = URL(string: url)!
        let host = parsed.host ?? "127.0.0.1"
        switch site {
        case .x:
            return ClipSiteTarget(site: .x, kind: .xStatus, id: "123", allowedHost: host)
        case .zhihu:
            return ClipSiteTarget(
                site: .zhihu,
                kind: .zhihuAnswer,
                id: "456",
                secondaryID: "123",
                allowedHost: host
            )
        case .wechat:
            return ClipSiteTarget(
                site: .wechat,
                kind: .wechatArticle,
                id: "abc",
                wechat: ClipSiteTarget.WeChatIdentity(slug: "abc"),
                allowedHost: host
            )
        }
    }

    private func captureLocal(_ url: URL, target: ClipSiteTarget, timeout: Int = 10) async throws -> ClipWebCaptureResult {
        try await ClipWebCapture.capture(
            url: url,
            timeout: timeout,
            downloadImages: false,
            preserveFonts: false,
            fetcher: URLSessionSnapshotFetcher(),
            limits: ClipSnapshotLimits(),
            siteTarget: target
        )
    }

    private func xTargetHTML(id: String, text: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>目标长帖</title></head>
        <body><main><article>
        <a href="https://x.com/noahatwhere/status/\(id)"><time>最后编辑</time></a>
        <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(text)</div>
        </article></main></body></html>
        """
    }

    private func xSummaryHTML(id: String, description: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <title>目标长帖</title>
        <meta property="og:url" content="https://x.com/noahatwhere/status/\(id)">
        <meta property="og:description" content="\(description)">
        </head><body></body></html>
        """
    }

    private func xLoginHTML(id: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <title>Log in to X</title>
        <meta property="og:url" content="https://x.com/noahatwhere/status/\(id)">
        </head><body><main><h1>Sign in to X</h1><p>Log in to see this post.</p></main></body></html>
        """
    }

    private func xWrongPostHTML(otherID: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>别的帖子</title></head>
        <body><main><article>
        <a href="https://x.com/someone/status/\(otherID)"><time>2 小时</time></a>
        <div dir="auto" lang="zh" class="whitespace-pre-wrap">别人的帖子正文，不能拿来替代目标。</div>
        </article></main></body></html>
        """
    }

    private let longText = String(repeating: "这是目标长帖里的正文段落，用来核对抽取是否完整。", count: 12)
    private let summaryText = String(repeating: "这是网页摘要。", count: 40)

    private func draft(_ body: String) -> ClipDraft {
        ClipDraft(body: body)
    }

    private func makeOutcome(_ body: String, quality: ClipContentQuality) -> ClipIngest.Outcome {
        var value = ClipIngest.Outcome(draft: draft(body))
        value.quality = quality
        return value
    }

    // MARK: - 1. 目标解析

    func testTargetParsingCoversSitesAndAliases() {
        let sample = URL(string: "https://x.com/noahatwhere/status/2138227345550901429")!
        let x = ClipSiteTarget.parse(sample)
        XCTAssertEqual(x?.site, .x)
        XCTAssertEqual(x?.kind, .xStatus)
        XCTAssertEqual(x?.id, "2138227345550901429")

        XCTAssertEqual(
            ClipSiteTarget.parse(URL(string: "https://twitter.com/noahatwhere/status/2138227345550901429")!)?.id,
            "2138227345550901429"
        )
        XCTAssertEqual(
            ClipSiteTarget.parse(URL(string: "https://x.com/i/web/status/2138227345550901429")!)?.id,
            "2138227345550901429"
        )
        let xArticle = ClipSiteTarget.parse(URL(string: "https://x.com/i/article/9876543210")!)
        XCTAssertEqual(xArticle?.site, .x)
        XCTAssertEqual(xArticle?.kind, .xArticle)
        XCTAssertEqual(xArticle?.id, "9876543210")
        XCTAssertEqual(
            ClipSiteTarget.parse(URL(string: "https://x.com/someone/article/9876543210")!)?.kind,
            .xArticle
        )

        XCTAssertNil(ClipSiteTarget.parse(URL(string: "https://x.com/status/not-a-number")!))
        XCTAssertNil(ClipSiteTarget.parse(URL(string: "https://x.com/i/article/not-a-number")!))
        XCTAssertNil(ClipSiteTarget.parse(URL(string: "https://x.com/i/flow/login")!))
        XCTAssertNil(ClipSiteTarget.parse(URL(string: "https://example.com/a/status/123")!))
        XCTAssertNil(ClipSiteTarget.parse(URL(string: "https://example.com/article")!))

        let answer = ClipSiteTarget.parse(URL(string: "https://www.zhihu.com/question/123/answer/456")!)
        XCTAssertEqual(answer?.site, .zhihu)
        XCTAssertEqual(answer?.kind, .zhihuAnswer)
        XCTAssertEqual(answer?.id, "456")
        XCTAssertEqual(answer?.secondaryID, "123")

        let bareAnswer = ClipSiteTarget.parse(URL(string: "https://www.zhihu.com/answer/456")!)
        XCTAssertEqual(bareAnswer?.kind, .zhihuAnswer)
        XCTAssertEqual(bareAnswer?.id, "456")
        XCTAssertNil(bareAnswer?.secondaryID)

        let question = ClipSiteTarget.parse(URL(string: "https://www.zhihu.com/question/123")!)
        XCTAssertEqual(question?.kind, .zhihuQuestion)
        XCTAssertEqual(question?.id, "123")

        let article = ClipSiteTarget.parse(URL(string: "https://zhuanlan.zhihu.com/p/789")!)
        XCTAssertEqual(article?.kind, .zhihuArticle)
        XCTAssertEqual(article?.id, "789")

        let wechatSlug = ClipSiteTarget.parse(URL(string: "https://mp.weixin.qq.com/s/AbC_123")!)
        XCTAssertEqual(wechatSlug?.kind, .wechatArticle)
        XCTAssertEqual(wechatSlug?.wechat?.slug, "AbC_123")

        let wechatQuery = ClipSiteTarget.parse(URL(
            string: "https://mp.weixin.qq.com/s?__biz=MzA1&mid=2247&idx=1&sn=deadbeef"
        )!)
        XCTAssertEqual(wechatQuery?.wechat?.biz, "MzA1")
        XCTAssertEqual(wechatQuery?.wechat?.mid, "2247")
        XCTAssertEqual(wechatQuery?.wechat?.idx, "1")
        XCTAssertEqual(wechatQuery?.wechat?.sn, "deadbeef")

        XCTAssertNil(ClipSiteTarget.parse(URL(string: "https://mp.weixin.qq.com/mp/verify?foo=1")!))
        XCTAssertNil(ClipSiteTarget.parse(URL(string: "https://mp.weixin.qq.com/")!))
    }

    func testRedirectAndTargetMatchingRejectLoginLostTargetAndOtherPosts() {
        let xTarget = ClipSiteTarget.parse(URL(string: "https://x.com/noahatwhere/status/2138227345550901429")!)!
        XCTAssertTrue(xTarget.matches(URL(string: "https://twitter.com/noahatwhere/status/2138227345550901429")!))
        XCTAssertTrue(xTarget.matches(URL(string: "https://x.com/i/status/2138227345550901429")!))
        XCTAssertFalse(xTarget.matches(URL(string: "https://x.com/other/status/999999999999999999")!))
        if case .loginRequired = xTarget.urlIssue(for: URL(string: "https://x.com/i/flow/login?redirect=1")!) {
            // 预期
        } else {
            XCTFail("X 登录页应判为需要登录")
        }
        if case .redirectedAway = xTarget.urlIssue(for: URL(string: "https://x.com/home")!) {
            // 预期
        } else {
            XCTFail("跳到首页应判为丢失目标")
        }
        if case .accessBlocked = xTarget.urlIssue(for: URL(string: "https://x.com/account/access")!) {
            // 预期
        } else {
            XCTFail("X 访问受限页应判为拦截")
        }

        let xArticle = ClipSiteTarget.parse(URL(string: "https://x.com/i/article/9876543210")!)!
        XCTAssertTrue(xArticle.matches(URL(string: "https://x.com/i/article/9876543210?t=abc")!))
        XCTAssertTrue(xArticle.matches(URL(string: "https://twitter.com/someone/article/9876543210")!))
        XCTAssertFalse(xArticle.matches(URL(string: "https://x.com/i/article/1111111111")!))
        if case .redirectedAway = xArticle.urlIssue(for: URL(string: "https://x.com/i/article/1111111111")!) {
            // 预期
        } else {
            XCTFail("跳到别的文章应判为丢失目标")
        }
        if case .redirectedAway = xArticle.urlIssue(for: URL(string: "https://x.com/home")!) {
            // 预期
        } else {
            XCTFail("跳到首页应判为丢失目标")
        }

        let zhihuTarget = ClipSiteTarget.parse(URL(string: "https://www.zhihu.com/question/123/answer/456")!)!
        XCTAssertTrue(zhihuTarget.matches(URL(string: "https://www.zhihu.com/question/123/answer/456?utm_source=copy")!))
        XCTAssertFalse(zhihuTarget.matches(URL(string: "https://www.zhihu.com/question/123")!),
                       "回答链接跳成问题页就是丢了目标回答")
        if case .loginRequired = zhihuTarget.urlIssue(for: URL(string: "https://www.zhihu.com/signin?next=/question/123/answer/456")!) {
            // 预期
        } else {
            XCTFail("知乎登录页应判为需要登录")
        }
        if case .accessBlocked = zhihuTarget.urlIssue(for: URL(string: "https://www.zhihu.com/account/unhuman")!) {
            // 预期
        } else {
            XCTFail("知乎安全验证页应判为拦截")
        }

        let wechatTarget = ClipSiteTarget.parse(URL(string: "https://mp.weixin.qq.com/s/AbC_123")!)!
        XCTAssertTrue(wechatTarget.matches(URL(string: "https://mp.weixin.qq.com/s/AbC_123?scene=1")!))
        XCTAssertFalse(wechatTarget.matches(URL(string: "https://mp.weixin.qq.com/s/Other_456")!))
        if case .accessBlocked = wechatTarget.urlIssue(for: URL(string: "https://mp.weixin.qq.com/mp/verify?foo=1")!) {
            // 预期
        } else {
            XCTFail("微信验证页应判为拦截")
        }

        let queryTarget = ClipSiteTarget.parse(URL(
            string: "https://mp.weixin.qq.com/s?__biz=MzA1&mid=2247&idx=1&sn=deadbeef"
        )!)!
        XCTAssertTrue(queryTarget.matches(URL(string: "https://mp.weixin.qq.com/s?__biz=MzA1&mid=2247&idx=1&sn=deadbeef&chksm=1")!))
        XCTAssertFalse(queryTarget.matches(URL(string: "https://mp.weixin.qq.com/s?__biz=MzA1&mid=2247&idx=1&sn=other")!))
    }

    // MARK: - 2. 静态 HTML 校验

    func testInspectAcceptsTargetAndRejectsLoginUnavailableWrongPostAndWrongRedirect() {
        let xTarget = ClipSiteTarget.parse(URL(string: "https://x.com/noahatwhere/status/123")!)!
        let xURL = URL(string: "https://x.com/noahatwhere/status/123")!

        XCTAssertNil(ClipSiteCapture.inspect(
            html: """
            <html><body><main>
            <article><a href="/other/status/999"><time>2h</time></a><div dir="auto" lang="zh" class="whitespace-pre-wrap">别的帖子正文</div></article>
            <article><a href="/noahatwhere/status/123"><time>最后编辑</time></a><div dir="auto" lang="zh" class="whitespace-pre-wrap">目标帖子正文</div></article>
            </main></body></html>
            """,
            url: xURL,
            target: xTarget
        ), "目标帖存在时放行，即使页面里还有别的帖")

        if case .loginRequired = ClipSiteCapture.inspect(html: xLoginHTML(id: "123"), url: xURL, target: xTarget) {
            // 预期
        } else {
            XCTFail("只给登录页应判为需要登录")
        }
        if case .targetUnavailable = ClipSiteCapture.inspect(html: xWrongPostHTML(otherID: "999"), url: xURL, target: xTarget) {
            // 预期
        } else {
            XCTFail("只有别的帖子应判为找不到目标，不能拿别的帖替代")
        }
        if case .contentUnavailable = ClipSiteCapture.inspect(
            html: "<html><body><main><p>This post is unavailable</p></main></body></html>",
            url: xURL,
            target: xTarget
        ) {
            // 预期
        } else {
            XCTFail("已删除提示应判为内容不可用")
        }
        if case .accessBlocked = ClipSiteCapture.inspect(
            html: "<html><body><p>Rate limit exceeded, please try again later.</p></body></html>",
            url: xURL,
            target: xTarget
        ) {
            // 预期
        } else {
            XCTFail("限流页应判为拦截")
        }
        XCTAssertNil(
            ClipSiteCapture.inspect(html: xSummaryHTML(id: "123", description: summaryText), url: xURL, target: xTarget),
            "目标 URL 的 og:description 摘要页可进入抽取，由质量字段标成仅摘要"
        )

        let articleTarget = ClipSiteTarget.parse(URL(string: "https://x.com/i/article/9876543210")!)!
        let articleURL = URL(string: "https://x.com/i/article/9876543210")!
        let articleHTML = """
        <html><head><meta property="og:url" content="https://x.com/i/article/9876543210"><title>X 长文</title></head>
        <body><article data-testid="article"><a href="/i/article/9876543210">分享</a>
        <div dir="auto" lang="zh" class="whitespace-pre-wrap">目标 X 长文的正文。</div></article></body></html>
        """
        XCTAssertNil(ClipSiteCapture.inspect(html: articleHTML, url: articleURL, target: articleTarget))
        let otherArticleHTML = """
        <html><head><meta property="og:url" content="https://x.com/i/article/1111111111"><title>别的长文</title></head>
        <body><article data-testid="article"><a href="/i/article/1111111111">分享</a>
        <div dir="auto" lang="zh" class="whitespace-pre-wrap">别的长文正文，不能顶替目标文章。</div></article></body></html>
        """
        if case .targetUnavailable = ClipSiteCapture.inspect(html: otherArticleHTML, url: articleURL, target: articleTarget) {
            // 预期
        } else {
            XCTFail("只有别的 X 文章应判为找不到目标")
        }
        let articleSummaryHTML = """
        <html><head><meta property="og:url" content="https://x.com/i/article/9876543210">
        <meta property="og:description" content="\(summaryText)"></head><body></body></html>
        """
        XCTAssertNil(ClipSiteCapture.inspect(html: articleSummaryHTML, url: articleURL, target: articleTarget))
        if case .redirectedAway = ClipSiteCapture.inspect(html: xTargetHTML(id: "123", text: longText), url: URL(string: "https://x.com/home")!, target: xTarget) {
            // 预期
        } else {
            XCTFail("最终地址丢了目标 ID 应判为跳转丢失")
        }
    }

    func testInspectZhihuAndWeChatPages() {
        let zhihu = ClipSiteTarget.parse(URL(string: "https://www.zhihu.com/question/123/answer/456")!)!
        let zhihuURL = URL(string: "https://www.zhihu.com/question/123/answer/456")!
        let zhihuAnswerHTML = """
        <html><body><div class="ContentItem AnswerItem" data-zop='{"itemId":456}'>
        <div class="RichText">目标回答的正文，长度足够抽出来作为正文内容。</div>
        </div></body></html>
        """
        XCTAssertNil(ClipSiteCapture.inspect(html: zhihuAnswerHTML, url: zhihuURL, target: zhihu))

        let wrongAnswerHTML = """
        <html><body><div class="ContentItem AnswerItem" data-zop='{"itemId":789}'>
        <div class="RichText">别的回答的正文，不能被当成目标回答保存下来。</div>
        </div></body></html>
        """
        if case .targetUnavailable = ClipSiteCapture.inspect(html: wrongAnswerHTML, url: zhihuURL, target: zhihu) {
            // 预期
        } else {
            XCTFail("只有别的回答应判为找不到目标")
        }
        if case .loginRequired = ClipSiteCapture.inspect(
            html: "<html><body><p>登录后查看</p></body></html>",
            url: zhihuURL,
            target: zhihu
        ) {
            // 预期
        } else {
            XCTFail("知乎登录墙应判为需要登录")
        }
        if case .accessBlocked = ClipSiteCapture.inspect(
            html: "<html><body><p>系统检测到异常，请完成安全验证。</p></body></html>",
            url: zhihuURL,
            target: zhihu
        ) {
            // 预期
        } else {
            XCTFail("知乎安全验证应判为拦截")
        }
        if case .contentUnavailable = ClipSiteCapture.inspect(
            html: "<html><body><p>该回答已被删除</p></body></html>",
            url: zhihuURL,
            target: zhihu
        ) {
            // 预期
        } else {
            XCTFail("知乎已删除回答应判为内容不可用")
        }

        let wechat = ClipSiteTarget.parse(URL(string: "https://mp.weixin.qq.com/s/abc")!)!
        let wechatURL = URL(string: "https://mp.weixin.qq.com/s/abc")!
        XCTAssertNil(ClipSiteCapture.inspect(
            html: #"<html><body><h1 id="activity-name">标题</h1><div id="js_content"><p>微信文章正文。</p></div></body></html>"#,
            url: wechatURL,
            target: wechat
        ))
        if case .contentUnavailable = ClipSiteCapture.inspect(
            html: "<html><body><div class='weui-msg'><h2>该内容已被发布者删除</h2></div></body></html>",
            url: wechatURL,
            target: wechat
        ) {
            // 预期
        } else {
            XCTFail("微信已删除页应判为内容不可用")
        }
        if case .accessBlocked = ClipSiteCapture.inspect(
            html: "<html><body><p>环境异常，完成验证后即可继续访问。</p></body></html>",
            url: wechatURL,
            target: wechat
        ) {
            // 预期
        } else {
            XCTFail("微信环境异常应判为拦截")
        }
        if case .accessBlocked = ClipSiteCapture.inspect(
            html: "<html><body><p>请在微信客户端打开链接</p></body></html>",
            url: wechatURL,
            target: wechat
        ) {
            // 预期
        } else {
            XCTFail("微信客户端限制应判为拦截")
        }
        if case .targetUnavailable = ClipSiteCapture.inspect(
            html: "<html><body><div id='root'></div></body></html>",
            url: wechatURL,
            target: wechat
        ) {
            // 预期
        } else {
            XCTFail("空壳页面应判为找不到正文")
        }
    }

    /// F3：知乎专栏/问题的强内容证据必须包含目标 ID，不能因为整页有 RichText 就放行错容器。
    func testInspectZhihuStrongContentRequiresTargetEvidence() {
        let articleTarget = ClipSiteTarget.parse(URL(string: "https://zhuanlan.zhihu.com/p/789")!)!
        let articleURL = URL(string: "https://zhuanlan.zhihu.com/p/789")!
        let wrongArticle = """
        <html><body><article class="Post-Main" data-zop='{"itemId":999,"type":"article"}'>
        <div class="RichText ztext">这是别的专栏文章正文，长度足够通过可见长度检查。</div>
        </article></body></html>
        """
        if case .targetUnavailable = ClipSiteCapture.inspect(html: wrongArticle, url: articleURL, target: articleTarget) {
            // 预期
        } else {
            XCTFail("只有别的专栏容器时应判为找不到目标")
        }
        let rightArticle = """
        <html><body><article class="Post-Main" data-zop='{"itemId":789,"type":"article"}'>
        <div class="RichText ztext">这是目标专栏文章的正文，带目标 ID 的证据。</div>
        </article></body></html>
        """
        XCTAssertNil(ClipSiteCapture.inspect(html: rightArticle, url: articleURL, target: articleTarget))

        let questionTarget = ClipSiteTarget.parse(URL(string: "https://www.zhihu.com/question/123")!)!
        let questionURL = URL(string: "https://www.zhihu.com/question/123")!
        let wrongQuestion = """
        <html><body><div class="QuestionItem" data-zop='{"questionId":999,"type":"question"}'>
        <div class="RichText ztext">这是别的问题页面里的正文，不含目标问题 ID。</div>
        </div></body></html>
        """
        if case .targetUnavailable = ClipSiteCapture.inspect(html: wrongQuestion, url: questionURL, target: questionTarget) {
            // 预期
        } else {
            XCTFail("只有别的问题内容时应判为找不到目标")
        }
        let rightQuestion = """
        <html><body><div class="QuestionItem" data-zop='{"questionId":123,"type":"question"}'>
        <div class="RichText ztext">这是目标问题的正文，带目标问题 ID 的证据。</div>
        </div></body></html>
        """
        XCTAssertNil(ClipSiteCapture.inspect(html: rightQuestion, url: questionURL, target: questionTarget))
    }

    /// P2-4：知乎强内容证据只认带类型的 ID 字段，裸 `id="789"` / `data-id="789"` 不算。
    func testInspectZhihuStrongContentRejectsBareNumericIDEvidence() {
        let articleTarget = ClipSiteTarget.parse(URL(string: "https://zhuanlan.zhihu.com/p/789")!)!
        let articleURL = URL(string: "https://zhuanlan.zhihu.com/p/789")!
        let bareID = """
        <html><body><div id="789" class="Post-Main"><div class="RichText ztext">只有裸数字 id 的专栏页面，不能当作目标文章证据。</div></div></body></html>
        """
        if case .targetUnavailable = ClipSiteCapture.inspect(html: bareID, url: articleURL, target: articleTarget) {
            // 预期
        } else {
            XCTFail("裸 id 不能当目标专栏文章的证据")
        }
        let typedID = """
        <html><body><div id="article-789" class="Post-Main"><div class="RichText ztext">带类型的 id 是知乎专栏页明确的目标证据。</div></div></body></html>
        """
        XCTAssertNil(
            ClipSiteCapture.inspect(html: typedID, url: articleURL, target: articleTarget),
            "带类型的 id 是合法 DOM 证据，不能一并收紧"
        )

        let questionTarget = ClipSiteTarget.parse(URL(string: "https://www.zhihu.com/question/123")!)!
        let questionURL = URL(string: "https://www.zhihu.com/question/123")!
        let bareQuestion = """
        <html><body><div id="123" class="QuestionItem"><div class="RichText ztext">只有裸数字 id 的问题页，不能当作目标问题证据。</div></div></body></html>
        """
        if case .targetUnavailable = ClipSiteCapture.inspect(html: bareQuestion, url: questionURL, target: questionTarget) {
            // 预期
        } else {
            XCTFail("裸 id 不能当目标问题证据")
        }
    }

    /// P2-2：公开 X 长文页的导航里就有登录入口（`/login`、`data-testid="login"`），不能据此拒掉。
    func testInspectXPublicArticleWithLoginNavigationIsAccepted() {
        let target = ClipSiteTarget.parse(URL(string: "https://x.com/i/article/555000111")!)!
        let url = URL(string: "https://x.com/i/article/555000111")!
        let html = """
        <html><head><meta property="og:url" content="https://x.com/i/article/555000111"><title>公开长文</title></head>
        <body>
          <nav><a href="/login" data-testid="login">Sign in</a><a href="/signup" data-testid="signup">Join X today</a></nav>
          <main><article data-testid="article"><a href="/i/article/555000111">分享</a>
          <div dir="auto" lang="zh" class="whitespace-pre-wrap">目标 X 长文的公开正文，导航里带着登录入口也不该被拒。</div></article></main>
        </body></html>
        """

        XCTAssertNil(
            ClipSiteCapture.inspect(html: html, url: url, target: target),
            "登录入口在导航里，不是登录墙"
        )
    }

    /// F4：微信短技术正文提到错误词不应被 inspect 误拒；带 js_content 的长异常页也不能放过。
    func testInspectWeChatUnifiesNoticeRulesAroundJsContent() {
        let wechat = ClipSiteTarget.parse(URL(string: "https://mp.weixin.qq.com/s/tech-note")!)!
        let wechatURL = URL(string: "https://mp.weixin.qq.com/s/tech-note")!
        let shortTechnical = """
        <html><body><div id="js_content"><p>调用接口返回参数错误时，先检查签名、时间戳与环境配置，再重试请求。</p></div></body></html>
        """
        XCTAssertNil(
            ClipSiteCapture.inspect(html: shortTechnical, url: wechatURL, target: wechat),
            "短技术正文提到参数错误不能被词表误拒"
        )

        let notice = "<p>当前环境异常，完成验证后即可继续访问。</p>"
        let longAbnormal = """
        <html><head><title>微信公众平台</title></head><body><div id="js_content">\(String(repeating: notice, count: 60))</div></body></html>
        """
        if case .accessBlocked = ClipSiteCapture.inspect(html: longAbnormal, url: wechatURL, target: wechat) {
            // 预期
        } else {
            XCTFail("带 js_content 的长验证页应判为拦截")
        }
    }

    // MARK: - 3. 候选质量与目标容器文档

    func testQualityPreferenceKeepsBetterCandidateAndLongerSameRank() {
        let short = makeOutcome("短", quality: .summaryOnly)
        let truncated = makeOutcome("稍长一些的截断正文", quality: .suspectedTruncation)
        let normalShort = makeOutcome("正常短正文", quality: .normal)
        let normalLong = makeOutcome("正常长正文，长度明显更长一些。", quality: .normal)
        let verified = makeOutcome("正常短正文", quality: .verifiedShort)

        XCTAssertTrue(ClipSiteCapture.needsBetterCandidate(.suspectedTruncation))
        XCTAssertTrue(ClipSiteCapture.needsBetterCandidate(.summaryOnly))
        XCTAssertFalse(ClipSiteCapture.needsBetterCandidate(.normal))
        XCTAssertFalse(ClipSiteCapture.needsBetterCandidate(.verifiedShort))

        XCTAssertTrue(ClipSiteCapture.isBetter(truncated, than: short), "截断正文优于仅摘要")
        XCTAssertTrue(ClipSiteCapture.isBetter(normalShort, than: truncated), "正常正文优于截断")
        XCTAssertFalse(ClipSiteCapture.isBetter(short, than: truncated))
        XCTAssertFalse(ClipSiteCapture.isBetter(normalLong, than: normalShort), "都是好结果时不反复替换")
        XCTAssertFalse(ClipSiteCapture.isBetter(normalShort, than: verified), "verifiedShort 与 normal 同档，不替换")
        XCTAssertTrue(
            ClipSiteCapture.isBetter(makeOutcome("更长的截断正文，多了一些字。", quality: .suspectedTruncation), than: truncated),
            "同为疑似截断时保留更长的候选"
        )
        XCTAssertFalse(
            ClipSiteCapture.isBetter(makeOutcome("短", quality: .suspectedTruncation), than: truncated)
        )
    }

    func testFocusedDocumentKeepsHeadAndSanitizesTarget() {
        let head = #"<head><title>目标帖</title><script>alert(1)</script><meta property="og:description" content="摘要"><meta property="og:url" content="https://zhuanlan.zhihu.com/p/789"></head>"#
        let target = #"<article onclick="evil()"><a href="/a/status/123">链接</a><div>正文</div><script>x()</script></article>"#
        let html = ClipSiteCapture.focusedDocument(doctype: "<!DOCTYPE html>", headHTML: head, targetHTML: target)
        let value = try! XCTUnwrap(html)
        XCTAssertTrue(value.contains("<title>目标帖</title>"))
        XCTAssertTrue(value.contains("og:description"))
        XCTAssertTrue(value.contains("正文"))
        XCTAssertTrue(value.contains("/a/status/123"))
        XCTAssertFalse(value.contains("og:url"), "目标容器候选不能保留原页 og:url 让兜底错认目标")
        XCTAssertFalse(value.lowercased().contains("<script"), "候选文档也必须清掉主动内容")
        XCTAssertFalse(value.lowercased().contains("onclick"), "候选文档也必须清掉事件属性")
        XCTAssertNil(ClipSiteCapture.focusedDocument(doctype: "", headHTML: head, targetHTML: "   "))
    }

    // MARK: - 4. 抓取编排桩

    private final class RenderStub {
        var calls: [URL] = []
        var result: Result<ClipWebCaptureResult, Error> = .failure(ClipWebCaptureError.timedOut)

        func render(url: URL, settings: ClipSettings) async throws -> ClipWebCaptureResult {
            calls.append(url)
            return try result.get()
        }
    }

    private final class StaticStub {
        var calls: [String] = []
        var result: Result<ClipPage, ClipFetchError> = .failure(.offline)

        func fetch(raw: String, timeout: Int) async -> Result<ClipPage, ClipFetchError> {
            calls.append(raw)
            return result
        }
    }

    private func captured(
        url: String,
        rendered: String,
        snapshot: String = "<html><body>snap</body></html>",
        focused: String? = nil,
        warnings: [String] = []
    ) -> ClipWebCaptureResult {
        ClipWebCaptureResult(
            renderedHTML: rendered,
            finalURL: URL(string: url)!,
            snapshotHTML: snapshot,
            inlinedResources: 0,
            missingResources: [],
            focusedHTML: focused,
            warnings: warnings
        )
    }

    func testRenderSuccessForXUsesRenderedHTMLWithoutStaticFetch() async throws {
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://x.com/noahatwhere/status/123",
            rendered: xTargetHTML(id: "123", text: longText)
        ))
        let fetch = StaticStub()
        fetch.result = .failure(.offline)

        let outcome = try await ClipPageFetch.load(
            raw: "https://x.com/noahatwhere/status/123",
            settings: ClipSettings(),
            render: render.render,
            fetch: fetch.fetch
        )

        XCTAssertTrue(outcome.rendered)
        XCTAssertTrue(outcome.ingest.draft.body.contains("这是目标长帖里的正文段落"))
        XCTAssertEqual(outcome.snapshotHTML, "<html><body>snap</body></html>")
        XCTAssertTrue(fetch.calls.isEmpty, "渲染成功不再静态抓一次")
    }

    func testRestrictedRenderErrorDoesNotProbeStaticAgain() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.loginRequired("测试登录墙"))
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: raw)!, html: xTargetHTML(id: "123", text: longText)))

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("登录墙应抛错")
        } catch let error as ClipWebCaptureError {
            guard case .loginRequired = error else { return XCTFail("应保留登录错误：\(error)") }
        }
        XCTAssertTrue(fetch.calls.isEmpty, "受限后不再探测静态页面")
    }

    func testHTTP403ForSupportedSiteIsRestrictedAndSkipsStatic() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.http(403))
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: raw)!, html: xTargetHTML(id: "123", text: longText)))

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("403 应抛受限错误")
        } catch let error as ClipWebCaptureError {
            guard case .loginRequired = error else { return XCTFail("应归一成需要登录：\(error)") }
        }
        XCTAssertTrue(fetch.calls.isEmpty)
    }

    func testRedirectLostTargetDoesNotAcceptWrongPostFromStatic() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://x.com/home",
            rendered: "<html><body><p>Home</p></body></html>"
        ))
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: raw)!, html: xWrongPostHTML(otherID: "999")))

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("跳转丢了目标，静态页又只有别的帖子，应抛错")
        } catch let error as ClipWebCaptureError {
            guard case .targetUnavailable = error else { return XCTFail("应判找不到目标：\(error)") }
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
        XCTAssertEqual(fetch.calls.count, 1, "只回退探测一次")
    }

    func testXArticleRenderSuccessKeepsTargetAndRejectsOtherArticleRedirect() async throws {
        let raw = "https://x.com/i/article/9876543210"
        let articleHTML = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>X 长文</title>
        <meta property="og:url" content="https://x.com/i/article/9876543210"></head>
        <body><main><article data-testid="article"><a href="/i/article/9876543210">分享</a>
        <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(longText)</div></article></main></body></html>
        """
        let render = RenderStub()
        render.result = .success(captured(url: raw, rendered: articleHTML))
        let fetch = StaticStub()
        fetch.result = .failure(.offline)

        let outcome = try await ClipPageFetch.load(
            raw: raw,
            settings: ClipSettings(),
            render: render.render,
            fetch: fetch.fetch
        )
        XCTAssertTrue(outcome.rendered)
        XCTAssertTrue(outcome.ingest.draft.body.contains("这是目标长帖里的正文段落"))
        XCTAssertTrue(fetch.calls.isEmpty)

        // 渲染跳到了别的文章，静态页又只有别的文章：不能保存别的文章顶替。
        let wrongTargetRender = RenderStub()
        wrongTargetRender.result = .success(captured(
            url: "https://x.com/i/article/9876543210",
            rendered: articleHTML.replacingOccurrences(of: "9876543210", with: "1111111111")
        ))
        let wrongFetch = StaticStub()
        wrongFetch.result = .success(ClipPage(
            url: URL(string: raw)!,
            html: """
            <html><head><meta property="og:url" content="https://x.com/i/article/1111111111"></head>
            <body><article data-testid="article"><a href="/i/article/1111111111">分享</a>
            <div dir="auto" lang="zh" class="whitespace-pre-wrap">别的长文正文，不能顶替目标文章。</div></article></body></html>
            """
        ))
        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: wrongTargetRender.render,
                fetch: wrongFetch.fetch
            )
            XCTFail("只有别的 X 文章应抛错")
        } catch let error as ClipWebCaptureError {
            guard case .targetUnavailable = error else { return XCTFail("应判找不到目标文章：\(error)") }
        }
    }

    func testRedirectedXArticleWithBadFinalURLFallsBackOnlyToValidatedTarget() async throws {
        let raw = "https://x.com/i/article/9876543210"
        let targetHTML = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>X 长文</title>
        <meta property="og:url" content="https://x.com/i/article/9876543210"></head>
        <body><article data-testid="article"><a href="/i/article/9876543210">分享</a>
        <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(longText)</div></article></body></html>
        """
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://x.com/home",
            rendered: "<html><body><p>Home</p></body></html>"
        ))
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: raw)!, html: targetHTML))

        let outcome = try await ClipPageFetch.load(
            raw: raw,
            settings: ClipSettings(),
            render: render.render,
            fetch: fetch.fetch
        )
        XCTAssertFalse(outcome.rendered, "正文来自静态页，不能宣称来自错误的渲染页")
        XCTAssertNil(outcome.snapshotHTML)
        XCTAssertTrue(outcome.ingest.draft.body.contains("这是目标长帖里的正文段落"))
        XCTAssertEqual(fetch.calls.count, 1)
    }

    func testStaticLoginPageIsRejectedInsteadOfSavedAsBody() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.timedOut)
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: raw)!, html: xLoginHTML(id: "123")))

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("静态回退拿到登录页不能当成功")
        } catch let error as ClipWebCaptureError {
            guard case .loginRequired = error else { return XCTFail("应报需要登录：\(error)") }
        }
        XCTAssertEqual(fetch.calls.count, 1)
    }

    func testStaticSummaryForXIsRejectedAsLocalizedError() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.timedOut)
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(
            url: URL(string: raw)!,
            html: xSummaryHTML(id: "123", description: summaryText)
        ))

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("只有 og:description 的 X 静态页拿不到目标正文，应抛本地化错误")
        } catch let error as LocalizedError {
            let message = error.errorDescription ?? ""
            XCTAssertFalse(message.isEmpty)
            XCTAssertTrue(
                message.contains("没找到") || message.contains("正文") || message.contains("登录"),
                "错误文案要说明没拿到目标正文：\(message)"
            )
        }
        XCTAssertEqual(fetch.calls.count, 1)
    }

    func testFocusedCandidateReplacesSummaryAndKeepsSnapshot() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .success(captured(
            url: raw,
            rendered: xSummaryHTML(id: "123", description: summaryText),
            snapshot: "<html><body>snap</body></html>",
            focused: xTargetHTML(id: "123", text: longText)
        ))
        let fetch = StaticStub()
        fetch.result = .failure(.offline)

        let outcome = try await ClipPageFetch.load(
            raw: raw,
            settings: ClipSettings(),
            render: render.render,
            fetch: fetch.fetch
        )

        XCTAssertTrue(outcome.rendered, "用了同一份渲染的目标容器候选")
        XCTAssertEqual(outcome.snapshotHTML, "<html><body>snap</body></html>", "原版快照仍来自这次渲染")
        XCTAssertTrue(outcome.ingest.draft.body.contains("这是目标长帖里的正文段落"))
        XCTAssertTrue(outcome.warnings.contains { $0.contains("正文容器") }, "候选替换要可观察：\(outcome.warnings)")
        XCTAssertTrue(fetch.calls.isEmpty, "同页目标容器已足够时不再抓静态页")
    }

    func testValidatedStaticCandidateReplacesSummaryWhileKeepingHigherQuality() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .success(captured(
            url: raw,
            rendered: xSummaryHTML(id: "123", description: summaryText)
        ))
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: raw)!, html: xTargetHTML(id: "123", text: longText)))

        let outcome = try await ClipPageFetch.load(
            raw: raw,
            settings: ClipSettings(),
            render: render.render,
            fetch: fetch.fetch
        )

        XCTAssertFalse(outcome.rendered, "正文改用静态页面后不再宣称与渲染快照同源")
        XCTAssertNil(outcome.snapshotHTML)
        XCTAssertTrue(outcome.ingest.draft.body.contains("这是目标长帖里的正文段落"))
        XCTAssertTrue(outcome.warnings.contains { $0.contains("静态 HTML") }, "回退要可观察：\(outcome.warnings)")
        XCTAssertEqual(fetch.calls.count, 1)
    }

    func testStaticHTTP403ForSupportedSiteBecomesLocalizedRestriction() async throws {
        let raw = "https://www.zhihu.com/question/123/answer/456"
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.timedOut)
        let fetch = StaticStub()
        fetch.result = .failure(.http(403))

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("静态 403 应抛受限错误")
        } catch let error as ClipWebCaptureError {
            guard case .loginRequired = error else { return XCTFail("应归一成需要登录：\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("403"))
        }
        XCTAssertEqual(fetch.calls.count, 1)
    }

    func testStaticDeletedWeChatPageIsRejected() async throws {
        let raw = "https://mp.weixin.qq.com/s/abc"
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.timedOut)
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(
            url: URL(string: raw)!,
            html: "<html><body><div class='weui-msg'><h2>该内容已被发布者删除</h2></div></body></html>"
        ))

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("已删除的微信页不能当成功")
        } catch let error as ClipWebCaptureError {
            guard case .contentUnavailable = error else { return XCTFail("应报内容不可用：\(error)") }
        }
        XCTAssertEqual(fetch.calls.count, 1)
    }

    private final class CancellingStaticStub {
        var calls: [String] = []

        func fetch(raw: String, timeout: Int) async -> Result<ClipPage, ClipFetchError> {
            calls.append(raw)
            do {
                try await Task.sleep(nanoseconds: 10_000_000_000)
            } catch {
                return .failure(.offline)
            }
            return .failure(.offline)
        }
    }

    func testCancelledRenderNeverFallsBackToStaticProbe() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.cancelled)
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: raw)!, html: xTargetHTML(id: "123", text: longText)))

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("取消应抛 CancellationError")
        } catch is CancellationError {
            // 预期
        } catch {
            XCTFail("意外错误：\(error)")
        }
        XCTAssertTrue(fetch.calls.isEmpty, "取消后不能再探测静态页")
    }

    func testCancellationDuringStaticFallbackIsPropagated() async throws {
        let raw = "https://x.com/noahatwhere/status/123"
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.timedOut)
        let fetch = CancellingStaticStub()
        let task = Task { @MainActor in
            try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        let cancelAt = Date()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("取消应抛 CancellationError")
        } catch is CancellationError {
            // 预期
        } catch {
            XCTFail("取消应传成 CancellationError，实际：\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(cancelAt), 3, "取消要及时传到静态回退并退出")
        XCTAssertEqual(fetch.calls.count, 1, "取消后不再重试静态抓取")
    }

    // MARK: - 5. 本机回环 WKWebView 模拟页

    func testXCaptureWaitsForTargetArticleByStatusIDAndExpandsInsideTargetOnly() async throws {
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>X 长帖</title></head>
        <body><main id="timeline">
        <article><a href="/other/status/111"><time>2 小时</time></a><div dir="auto" lang="zh" class="whitespace-pre-wrap">干扰帖一：别的帖子正文，不是目标。</div></article>
        <article><a href="/other/status/222"><time>3 小时</time></a><div dir="auto" lang="zh" class="whitespace-pre-wrap">干扰帖二：别的帖子正文，不是目标。</div></article>
        </main>
        <script>
        setTimeout(function () {
          var main = document.getElementById('timeline');
          var article = document.createElement('article');
          article.id = 'target-article';
          article.innerHTML = '<a href="/noahatwhere/status/123"><time>最后编辑</time></a>' +
            '<div id="body1" dir="auto" lang="zh" class="whitespace-pre-wrap">在知乎上看到这篇长帖，第一段正文。</div>' +
            '<button id="more" data-testid="tweet-text-show-more-link">显示更多</button>';
          main.appendChild(article);
          document.getElementById('more').addEventListener('click', function () {
            var p = document.createElement('div');
            p.setAttribute('dir', 'auto');
            p.setAttribute('lang', 'zh');
            p.className = 'whitespace-pre-wrap';
            p.textContent = '展开后的结尾段落，数学界最常见的工作模式。';
            article.appendChild(p);
            this.remove();
          });
        }, 220);
        </script></body></html>
        """
        let server = try await startServer(["/noahatwhere/status/123": .html(page)])
        let target = localTarget(site: .x, url: server.url("/noahatwhere/status/123").absoluteString)

        let result = try await captureLocal(server.url("/noahatwhere/status/123"), target: target, timeout: 10)

        XCTAssertEqual(result.finalURL, server.url("/noahatwhere/status/123"))
        XCTAssertTrue(result.renderedHTML.contains("第一段正文"))
        XCTAssertTrue(result.renderedHTML.contains("展开后的结尾段落"), "点开了目标帖的显示更多")
        XCTAssertTrue(result.renderedHTML.contains("干扰帖一"), "整页渲染仍保留页面其他内容")
        let focused = try XCTUnwrap(result.focusedHTML, "应生成目标容器候选")
        XCTAssertTrue(focused.contains("第一段正文"))
        XCTAssertTrue(focused.contains("展开后的结尾段落"))
        XCTAssertFalse(focused.contains("干扰帖一"), "目标容器候选只含目标帖")
        XCTAssertTrue(result.snapshotHTML.contains("展开后的结尾段落"), "快照也拿到展开后的正文")
    }

    func testZhihuCaptureSelectsTargetAnswerByIDAndExpandsInsideIt() async throws {
        let decoy = String(repeating: "这是干扰回答的正文，内容很长，绝不能被当成目标回答。", count: 20)
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>知乎问题</title></head><body>
        <div class="List-item"><div class="ContentItem AnswerItem" data-zop='{"itemId":789}'>
        <div class="RichText">\(decoy)</div>
        <button class="ContentItem-expandButton">阅读全文</button>
        </div></div>
        <div class="List-item"><div class="ContentItem AnswerItem" data-zop='{"itemId":456}' id="answer-456">
        <div class="RichText" id="target-body">目标回答开头，先折叠了一部分。</div>
        <button class="ContentItem-expandButton" id="zh-expand">阅读全文</button>
        <button id="zh-login">登录</button>
        </div></div>
        <script>
        document.getElementById('zh-expand').addEventListener('click', function () {
          document.getElementById('target-body').textContent += '展开后的知乎回答结尾。';
          this.remove();
        });
        document.getElementById('zh-login').addEventListener('click', function () {
          var p = document.createElement('p');
          p.textContent = 'LOGIN_CLICKED';
          document.body.appendChild(p);
        });
        </script></body></html>
        """
        let server = try await startServer(["/question/123/answer/456": .html(page)])
        let target = localTarget(site: .zhihu, url: server.url("/question/123/answer/456").absoluteString)

        let result = try await captureLocal(server.url("/question/123/answer/456"), target: target, timeout: 10)

        XCTAssertFalse(result.renderedHTML.contains("LOGIN_CLICKED"), "不能点登录按钮")
        let focused = try XCTUnwrap(result.focusedHTML)
        XCTAssertTrue(focused.contains("目标回答开头"))
        XCTAssertTrue(focused.contains("展开后的知乎回答结尾"), "只在目标回答容器内展开")
        XCTAssertFalse(focused.contains("这是干扰回答的正文"), "不能拿别的回答替代目标")
    }

    func testWeChatCaptureExpandsInsideArticleWithoutClickingPromoOrFollow() async throws {
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>微信文章</title></head><body>
        <div id="js_article">
        <h1 id="activity-name">测试微信文章</h1>
        <a id="js_name" href="javascript:void(0)">测试公众号</a>
        <a id="promo-link" href="/promo">展开全文</a>
        <button id="follow-btn">关注</button>
        <div id="js_content"><p id="wc-body">微信正文开头。</p></div>
        <a id="js_expand" href="javascript:void(0)">展开全文</a>
        </div>
        <script>
        document.getElementById('promo-link').addEventListener('click', function (e) {
          e.preventDefault();
          var p = document.createElement('p'); p.textContent = 'PROMO_CLICKED'; document.body.appendChild(p);
        });
        document.getElementById('follow-btn').addEventListener('click', function () {
          var p = document.createElement('p'); p.textContent = 'FOLLOW_CLICKED'; document.body.appendChild(p);
        });
        document.getElementById('js_expand').addEventListener('click', function (e) {
          e.preventDefault();
          var p = document.createElement('p'); p.textContent = '展开后的微信正文。';
          document.getElementById('js_content').appendChild(p);
          this.remove();
        });
        </script></body></html>
        """
        let server = try await startServer([
            "/s/abc": .html(page),
            "/promo": .html("<html><body><p>不该打开</p></body></html>")
        ])
        let target = localTarget(site: .wechat, url: server.url("/s/abc").absoluteString)

        let result = try await captureLocal(server.url("/s/abc"), target: target, timeout: 10)

        XCTAssertEqual(result.finalURL, server.url("/s/abc"), "不能点开外链")
        XCTAssertFalse(server.requests.contains("/promo"), "外链展开按钮不能被当成展开按钮点击")
        XCTAssertFalse(result.renderedHTML.contains("PROMO_CLICKED"), "推广链接没被点")
        XCTAssertFalse(result.renderedHTML.contains("FOLLOW_CLICKED"), "关注按钮没被点")
        XCTAssertTrue(result.renderedHTML.contains("展开后的微信正文"), "点开了正文展开全文")
        let focused = try XCTUnwrap(result.focusedHTML)
        XCTAssertTrue(focused.contains("测试微信文章"))
        XCTAssertTrue(focused.contains("展开后的微信正文"))
    }

    /// F1：登录墙仍带正文时，端到端抓取应报需要登录，不能保存成正常文章。
    func testXArticleLoginWallWithBodyFailsAsLoginRequired() async throws {
        let raw = "https://x.com/i/article/555000111"
        let body = String(repeating: "登录墙旁边仍保留的长文正文段落，不能当成有效文章保存。", count: 10)
        let loginHTML = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>Sign in to X</title>
        <meta property="og:url" content="https://x.com/i/article/555000111"></head>
        <body><main><article data-testid="article"><a href="/i/article/555000111">分享</a>
        <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(body)</div></article>
        <div data-testid="login">Sign in to X to see this article</div></main></body></html>
        """
        let render = RenderStub()
        render.result = .success(captured(url: raw, rendered: loginHTML))
        let fetch = StaticStub()
        fetch.result = .failure(.offline)

        do {
            _ = try await ClipPageFetch.load(
                raw: raw,
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("登录墙带正文也应抛错")
        } catch let error as LocalizedError {
            let message = error.errorDescription ?? ""
            XCTAssertTrue(message.contains("登录"), "应报需要登录：\(message)")
        }
    }

    /// F3：知乎专栏 focused 容器要按目标 ID 选，不能被更长的其他专栏容器顶掉。
    func testZhihuCaptureSelectsTargetArticleByIDOverLongerOtherArticle() async throws {
        let decoyText = String(repeating: "别的专栏文章正文，故意比目标长，不能被选成 focused 容器。", count: 18)
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>知乎专栏</title></head><body><main>
        <article class="Post-Main" data-zop='{"itemId":111,"type":"article"}' id="decoy">
          <a href="/p/111">分享</a>
          <div class="RichText ztext">\(decoyText)</div>
        </article>
        <article class="Post-Main" data-zop='{"itemId":987,"type":"article"}' id="target">
          <a href="/p/987">分享</a>
          <div class="RichText ztext">目标专栏文章正文开头，这是第一段内容。</div>
        </article>
        </main></body></html>
        """
        let server = try await startServer(["/p/987": .html(page)])
        let parsed = server.url("/p/987")
        let target = ClipSiteTarget(
            site: .zhihu,
            kind: .zhihuArticle,
            id: "987",
            allowedHost: parsed.host ?? "127.0.0.1"
        )

        let result = try await captureLocal(parsed, target: target, timeout: 10)
        let focused = try XCTUnwrap(result.focusedHTML)
        XCTAssertTrue(focused.contains("目标专栏文章正文开头"), focused)
        XCTAssertFalse(focused.contains("别的专栏文章正文"), "focused 不能换成别的专栏文章")
    }

    /// F3：知乎问题 focused 容器同样要核对目标问题 ID，排除只带别的 ID 的更长容器。
    func testZhihuCaptureSelectsTargetQuestionByIDOverLongerOtherQuestion() async throws {
        let decoyText = String(repeating: "别的问题页面正文，故意比目标长，不能被选成 focused 容器。", count: 18)
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>知乎问题</title></head><body><main>
        <div class="QuestionItem" data-zop='{"questionId":999,"type":"question"}' id="decoy">
          <div class="RichText ztext">\(decoyText)</div>
        </div>
        <div class="QuestionItem" data-zop='{"questionId":123,"type":"question"}' id="target">
          <div class="RichText ztext">目标问题正文开头，这是第一段描述，长度足够通过脚本的正文判断阈值。</div>
        </div>
        </main></body></html>
        """
        let server = try await startServer(["/question/123": .html(page)])
        let parsed = server.url("/question/123")
        let target = ClipSiteTarget(
            site: .zhihu,
            kind: .zhihuQuestion,
            id: "123",
            allowedHost: parsed.host ?? "127.0.0.1"
        )

        let result = try await captureLocal(parsed, target: target, timeout: 10)
        let focused = try XCTUnwrap(result.focusedHTML)
        XCTAssertTrue(focused.contains("目标问题正文开头"), focused)
        XCTAssertFalse(focused.contains("别的问题页面正文"), "focused 不能换成别的问题内容")
    }

    func testXArticleCapturePrefersTargetArticleIDOverLargerOtherArticle() async throws {
        let decoyText = String(repeating: "别的 X 长文正文，比目标还长，不能被选中。", count: 15)
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>X 长文</title></head><body><main>
        <article data-testid="article" id="decoy">
          <a href="/someone/article/111">分享</a>
          <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(decoyText)</div>
          <button id="decoy-more">显示更多</button>
        </article>
        <article data-testid="article" id="target">
          <a href="/i/article/987">分享</a>
          <div id="article-body" dir="auto" lang="zh" class="whitespace-pre-wrap">目标 X 长文开头，这是第一段正文内容，后面还有更多内容。</div>
          <button id="target-more">显示更多</button>
        </article>
        </main>
        <script>
        document.getElementById('decoy-more').addEventListener('click', function () {
          var p = document.createElement('p'); p.textContent = 'DECOY_EXPANDED'; document.body.appendChild(p);
        });
        document.getElementById('target-more').addEventListener('click', function () {
          document.getElementById('article-body').textContent += '目标 X 长文展开后的结尾。';
          this.remove();
        });
        </script></body></html>
        """
        let server = try await startServer(["/i/article/987": .html(page)])
        let target = localXArticleTarget(url: server.url("/i/article/987").absoluteString, id: "987")

        let result = try await captureLocal(server.url("/i/article/987"), target: target, timeout: 10)

        XCTAssertEqual(result.finalURL, server.url("/i/article/987"))
        XCTAssertFalse(result.renderedHTML.contains("DECOY_EXPANDED"), "不能点别的文章的展开按钮")
        let focused = try XCTUnwrap(result.focusedHTML)
        XCTAssertTrue(focused.contains("目标 X 长文开头，这是第一段正文内容"))
        XCTAssertTrue(focused.contains("目标 X 长文展开后的结尾"))
        XCTAssertFalse(focused.contains("别的 X 长文正文"), "目标容器候选不能换成别的长文")
    }

    /// P2-4：渲染路径里 `data-testid` 证据要整段命中，`article-9870` 不能顶成目标 `987`。
    func testXArticleCaptureIgnoresTestIDPrefixCollision() async throws {
        let decoyText = String(repeating: "testid 前缀碰撞的长容器正文，故意更长，不能被选成目标长文。", count: 15)
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>X 长文</title></head><body><main>
        <article data-testid="article-9870" id="decoy">
          <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(decoyText)</div>
        </article>
        <article data-testid="article-987" id="target">
          <a href="/i/article/987">分享</a>
          <div dir="auto" lang="zh" class="whitespace-pre-wrap">目标 X 长文开头，第一段正文，长度足够通过脚本的正文阈值。</div>
        </article>
        </main></body></html>
        """
        let server = try await startServer(["/i/article/987": .html(page)])
        let target = localXArticleTarget(url: server.url("/i/article/987").absoluteString, id: "987")

        let result = try await captureLocal(server.url("/i/article/987"), target: target, timeout: 10)
        let focused = try XCTUnwrap(result.focusedHTML)
        XCTAssertTrue(focused.contains("目标 X 长文开头，第一段正文"), focused)
        XCTAssertFalse(focused.contains("testid 前缀碰撞的长容器正文"), "前缀碰撞的 testid 不能当目标证据")
    }

    /// P2-4：渲染路径里知乎实体证据也只信带类型的属性，`data-id` 数值不能顶替目标专栏。
    func testZhihuCaptureIgnoresNumericDataIDOverTargetArticle() async throws {
        let decoyText = String(repeating: "只有 data-id 的专栏容器正文，故意比目标长，不能被选成 focused 容器。", count: 18)
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>知乎专栏</title></head><body><main>
        <article class="Post-Main" data-id="987" id="decoy">
          <div class="RichText ztext">\(decoyText)</div>
        </article>
        <article class="Post-Main" data-zop='{"itemId":987,"type":"article"}' id="target">
          <a href="/p/987">分享</a>
          <div class="RichText ztext">目标专栏文章正文开头，这是第一段内容，长度足够通过脚本的正文阈值。</div>
        </article>
        </main></body></html>
        """
        let server = try await startServer(["/p/987": .html(page)])
        let parsed = server.url("/p/987")
        let target = ClipSiteTarget(
            site: .zhihu,
            kind: .zhihuArticle,
            id: "987",
            allowedHost: parsed.host ?? "127.0.0.1"
        )

        let result = try await captureLocal(parsed, target: target, timeout: 10)
        let focused = try XCTUnwrap(result.focusedHTML)
        XCTAssertTrue(focused.contains("目标专栏文章正文开头"), focused)
        XCTAssertFalse(focused.contains("只有 data-id 的专栏容器正文"), "data-id 不能当目标证据")
    }

    func testSiteLoginAndDeletedWallsFailFastWithLocalizedErrors() async throws {
        let loginPage = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>Log in to X</title></head>
        <body><main><h1>Sign in to X</h1><p>Log in to see this post.</p></main></body></html>
        """
        let deletedPage = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>微信公众平台</title></head>
        <body><div class="weui-msg"><h2>该内容已被发布者删除</h2></div></body></html>
        """
        let server = try await startServer([
            "/noahatwhere/status/123": .html(loginPage),
            "/s/abc": .html(deletedPage)
        ])

        let xTarget = localTarget(site: .x, url: server.url("/noahatwhere/status/123").absoluteString)
        let loginStart = Date()
        do {
            _ = try await captureLocal(server.url("/noahatwhere/status/123"), target: xTarget, timeout: 10)
            XCTFail("登录墙应抛错")
        } catch let error as ClipWebCaptureError {
            guard case .loginRequired = error else { return XCTFail("应报需要登录：\(error)") }
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
        XCTAssertLessThan(Date().timeIntervalSince(loginStart), 4, "登录墙不能傻等到超时")

        let wechatTarget = localTarget(site: .wechat, url: server.url("/s/abc").absoluteString)
        let deletedStart = Date()
        do {
            _ = try await captureLocal(server.url("/s/abc"), target: wechatTarget, timeout: 10)
            XCTFail("已删除页应抛错")
        } catch let error as ClipWebCaptureError {
            guard case .contentUnavailable = error else { return XCTFail("应报内容不可用：\(error)") }
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
        XCTAssertLessThan(Date().timeIntervalSince(deletedStart), 4, "错误页不能傻等到超时")
    }

    func testSiteWaitCancellationStopsQuicklyAndCleansUp() async throws {
        let server = try await startServer([
            "/noahatwhere/status/123": .html("<html><body><main><p>只有干扰内容</p></main></body></html>"),
            "/ok/status/123": .html(xTargetHTML(id: "123", text: longText))
        ])
        let target = localTarget(site: .x, url: server.url("/noahatwhere/status/123").absoluteString)
        let task = Task { @MainActor in
            try await self.captureLocal(server.url("/noahatwhere/status/123"), target: target, timeout: 20)
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        let cancelAt = Date()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("取消应抛错")
        } catch is CancellationError {
            // 预期
        } catch let error as ClipWebCaptureError {
            XCTAssertEqual(error, .cancelled)
        }
        XCTAssertLessThan(Date().timeIntervalSince(cancelAt), 3, "站点等待中取消要立刻退出")

        let afterTarget = localTarget(site: .x, url: server.url("/ok/status/123").absoluteString)
        let after = try await captureLocal(server.url("/ok/status/123"), target: afterTarget, timeout: 10)
        XCTAssertTrue(after.focusedHTML?.contains("这是目标长帖里的正文段落") == true, "取消清理后下一次抓取正常")
    }
}

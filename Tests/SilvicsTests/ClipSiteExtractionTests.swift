import XCTest
@testable import Silvics

/// issue #123：X / 微信公众号 / 知乎的站点抽取、质量标记与 X 地址归一化。
///
/// 只使用基线 0864c25 已存在的接口（`ClipExtractor` / `ClipIngest` / `ClipURL`），
/// 质量字段通过 `Mirror` 读取：在旧版上能编译，并因串帖、串回答或没有质量标记而断言失败。
final class ClipSiteExtractionTests: XCTestCase {

    // MARK: - 工具

    private func ingest(_ html: String, url: String) throws -> ClipIngest.Outcome {
        let page = ClipPage(url: URL(string: url)!, html: html)
        return try ClipIngest.outcome(fromPage: page)
    }

    private func qualityName(of outcome: ClipIngest.Outcome) -> String? {
        guard let value = Mirror(reflecting: outcome)
            .children
            .first(where: { $0.label == "quality" })?.value
        else { return nil }
        return String(describing: value)
    }

    private func errorMessage(_ error: Error) -> String {
        ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func repeated(_ text: String, _ count: Int) -> String {
        (0..<count).map { _ in text }.joined(separator: "\n\n")
    }

    // MARK: - X

    /// 样本帖形态：7 个 article，目标 article 的 time 没有 datetime、文字是「最后编辑」，
    /// 正文是 `div[dir=auto][lang=zh].whitespace-pre-wrap`，没有 `data-testid=tweetText`。
    /// 目标正文 18 段（这里用多段等价样本），含数学字符、链接与图片。
    func testXEditedLongPostPicksTargetArticleAndKeepsParagraphsMathLinksAndImage() throws {
        let targetID = "2138227345550901429"
        let paragraphs = [
            "在知乎上看到一个问题：为什么数学证明常常依赖直觉？",
            "这里有一个不等式：&#x2211;ᵢ₌₁ⁿ aᵢ ≥ √(&#x2211;aᵢ²)，并且 α ≠ β，∫ f(x) dx ≤ ∞。",
            "推导时常用的符号还有 ∂、∇、∈、∀、∃、⇒、⇔，以及 &alpha;、&beta;、&lambda; 这些希腊字母。",
            "详见 <a href=\"https://example.com/math-notes\">这份讲义</a> 与 <a href=\"https://example.com/proof\">证明草稿</a>。",
            "数学界最常见的工作模式。",
        ]
        let targetBodyHTML = paragraphs.joined(separator: "\n\n")
        let replies = (1...6).map { index in
            """
            <article data-testid="tweet" role="article">
              <div data-testid="User-Name">
                <a href="/reply\(index)"><span>回复者\(index)</span></a>
                <a href="/reply\(index)"><span>@reply\(index)</span></a>
                <a href="/reply\(index)/status/90000000000000000\(index)"><time>2026-03-0\(index)</time></a>
              </div>
              <div data-testid="tweetText" lang="zh" dir="auto">这是第 \(index) 条回复，内容不应该混进目标帖子正文。</div>
              <div role="group"><div role="button" data-testid="reply">回复</div><span>转发 喜欢 书签</span></div>
            </article>
            """
        }.joined()

        let html = """
        <html><head>
          <meta property="og:site_name" content="X">
          <meta property="og:title" content="Noah on X: &quot;在知乎上看到一个问题&quot;">
          <meta property="og:description" content="只有三百字的摘要，不能拿来当正文。">
          <title>Noah on X</title>
        </head><body>
          <main>
            <article data-testid="tweet" role="article" aria-labelledby="target-tweet">
              <div data-testid="User-Name">
                <div><a href="/noahatwhere"><div><span>Noah</span></div></a></div>
                <div><a href="/noahatwhere"><span>@noahatwhere</span></a></div>
                <div><a href="/noahatwhere/status/\(targetID)"><time>最后编辑</time></a></div>
              </div>
              <div dir="auto" lang="zh" class="css-146c3p1 r-8akbws whitespace-pre-wrap break-words">\(targetBodyHTML)</div>
              <div role="link" tabindex="0">
                <div data-testid="User-Name"><a href="/quoted"><span>被引用者</span></a></div>
                <div data-testid="tweetText" lang="zh" dir="auto">【引用内容】不应该出现在正文里。</div>
              </div>
              <div data-testid="tweetPhoto"><img src="https://pbs.twimg.com/media/MathFigure.jpg" alt="数学图"></div>
              <div role="group" aria-label="操作">
                <div role="button" data-testid="reply">回复</div>
                <div role="button" data-testid="retweet">转发</div>
                <div role="button" data-testid="like">喜欢</div>
                <div role="button" data-testid="bookmark">书签</div>
              </div>
            </article>
            \(replies)
            <aside>推荐关注 相关帖子</aside>
          </main>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://x.com/noahatwhere/status/\(targetID)?s=20&t=shareToken")
        let draft = outcome.draft
        let body = draft.body

        XCTAssertTrue(body.contains("在知乎上看到一个问题"), body)
        XCTAssertTrue(body.contains("数学界最常见的工作模式。"), body)
        XCTAssertTrue(body.contains("∑ᵢ₌₁ⁿ"), "数学字符与数值实体要保留：\(body)")
        XCTAssertTrue(body.contains("α ≠ β"), "命名实体要保留：\(body)")
        XCTAssertTrue(body.contains("∂、∇、∈、∀、∃、⇒、⇔"), body)
        XCTAssertTrue(body.contains("[这份讲义](https://example.com/math-notes)"), body)
        XCTAssertTrue(body.contains("![数学图](https://pbs.twimg.com/media/MathFigure.jpg)"), body)
        XCTAssertTrue(body.contains("\n\n"), "段落分隔要保留：\(body)")
        XCTAssertFalse(body.contains("引用内容"), "引用帖子不能进正文：\(body)")
        XCTAssertFalse(body.contains("被引用者"), "引用作者不能进正文：\(body)")
        XCTAssertFalse(body.contains("不应该混进目标帖子正文"), "其他回复不能进正文：\(body)")
        XCTAssertFalse(body.contains("最后编辑"), "时间操作区不能进正文：\(body)")
        XCTAssertFalse(body.contains("回复") && body.contains("转发") && body.contains("喜欢"), "操作区不能进正文：\(body)")
        XCTAssertFalse(body.contains("推荐关注"), body)
        XCTAssertEqual(draft.author, "Noah")
        XCTAssertEqual(draft.site, "X")
        XCTAssertNotEqual(draft.title, "只有三百字的摘要，不能拿来当正文。")
        XCTAssertEqual(qualityName(of: outcome), "normal")
    }

    /// 传统 DOM：`data-testid=tweetText` + `time[datetime]`；短帖应标 verifiedShort，不误警。
    func testXShortStandardTweetUsesTweetTextAndDatetimeAndIsVerifiedShort() throws {
        let html = """
        <html><head>
          <meta property="og:site_name" content="X">
          <meta property="og:title" content="Short Author on X: &quot;短帖&quot;">
          <meta property="og:description" content="短帖摘要。">
        </head><body>
          <main>
            <article data-testid="tweet" role="article">
              <div data-testid="User-Name">
                <div><a href="/short_author"><span>Short Author</span></a></div>
                <div><a href="/short_author"><span>@short_author</span></a></div>
                <div><a href="/short_author/status/1111111111111111111"><time datetime="2025-11-02T08:30:00.000Z">2025年11月2日</time></a></div>
              </div>
              <div data-testid="tweetText" lang="zh" dir="auto">短帖只有一句话，<a href="https://example.com/a">带个链接</a>。</div>
              <div role="group"><div role="button" data-testid="reply">回复</div><span>转发 喜欢</span></div>
            </article>
          </main>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://twitter.com/short_author/status/1111111111111111111?s=46")
        XCTAssertEqual(outcome.draft.body, "短帖只有一句话，[带个链接](https://example.com/a)。")
        XCTAssertEqual(outcome.draft.author, "Short Author")
        XCTAssertEqual(outcome.draft.published, "2025-11-02")
        XCTAssertEqual(qualityName(of: outcome), "verifiedShort", "短帖是核验过的短内容，不能当成被墙或截断")
    }

    func testXMissingTargetThrowsAndNeverSubstitutesAnotherPostOrDescription() throws {
        let html = """
        <html><head>
          <meta property="og:description" content="这是一段足够长的描述，旧实现会把它当成正文保存下来，但目标帖子实际不在页面里。">
        </head><body>
          <main>
            <article data-testid="tweet" role="article">
              <div data-testid="User-Name">
                <a href="/other"><span>别的作者</span></a>
                <a href="/other/status/2222222222222222222"><time datetime="2026-01-01T00:00:00Z">2026-01-01</time></a>
              </div>
              <div data-testid="tweetText">别的帖子正文，长度足够让它看起来像文章正文，但绝不能拿来替代目标帖子。</div>
            </article>
          </main>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://x.com/noahatwhere/status/2138227345550901429")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertTrue(message.contains("没找到") || message.contains("登录") || message.contains("正文"), message)
        }
    }

    func testXLoginWallThrowsLocalizedError() throws {
        let html = """
        <html><head><title>Sign in to X</title>
          <meta property="og:description" content="Log in to X to see this post and join the conversation happening right now on X.">
        </head><body>
          <main><form action="/login"><h1>Sign in to X</h1><p>登录后继续查看这条帖子，这里没有帖子正文。</p></form></main>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://x.com/noahatwhere/status/2138227345550901429")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertTrue(message.contains("登录") || message.contains("拦截") || message.contains("正文"), message)
        }
    }

    /// F1：目标长文容器必须按 /article/<id> 证据优先，不能被更长的回复或别的文章容器顶掉。
    func testXArticlePicksTargetContainerOverLongerReplyAndOtherArticle() throws {
        let targetID = "555000111"
        let longReply = repeated("这是更长的回复正文，故意比目标 X 长文还长，绝不能当成目标文章保存。", 18)
        let otherArticle = repeated("这是另一篇 X 长文的正文，带别的文章 ID，也不能顶替目标文章。", 18)
        let targetBody = repeated("目标 X 长文正文段落，包含完整句子与段落结构，应该成为唯一保存的正文。", 6)
        let html = """
        <html><head>
          <meta property="og:url" content="https://x.com/i/article/\(targetID)">
          <meta property="og:site_name" content="X">
          <title>X 长文</title>
        </head><body><main>
          <article data-testid="tweet" role="article">
            <div data-testid="User-Name">
              <a href="/replier"><span>回复者</span></a>
              <a href="/replier/status/900000000000000001"><time>2026-01-01</time></a>
            </div>
            <div data-testid="tweetText" lang="zh" dir="auto">\(longReply)</div>
          </article>
          <article data-testid="article" id="target-article">
            <a href="/i/article/\(targetID)">分享</a>
            <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(targetBody)</div>
          </article>
          <article data-testid="article" id="other-article">
            <a href="/someone/article/888000222">分享</a>
            <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(otherArticle)</div>
          </article>
        </main></body></html>
        """

        let outcome = try ingest(html, url: "https://x.com/i/article/\(targetID)")
        let body = outcome.draft.body
        XCTAssertTrue(body.contains("目标 X 长文正文段落"), body)
        XCTAssertFalse(body.contains("更长的回复正文"), "不能拿更长的回复当目标长文：\(body)")
        XCTAssertFalse(body.contains("另一篇 X 长文的正文"), "不能拿别的文章当目标长文：\(body)")
    }

    /// F1：页面里只有别的文章、没有目标 ID 证据时必须报错，不能把别的文章当目标保存。
    func testXArticleWithoutTargetEvidenceRejectsOtherArticle() throws {
        let otherBody = repeated("这是页面上唯一但 ID 不对的 X 长文正文，URL 指向另一篇时绝不能保存。", 10)
        let html = """
        <html><head>
          <meta property="og:url" content="https://x.com/i/article/888000222">
          <title>别的 X 长文</title>
        </head><body><main>
          <article data-testid="article">
            <a href="/someone/article/888000222">分享</a>
            <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(otherBody)</div>
          </article>
        </main></body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://x.com/i/article/555000111")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertFalse(message.contains("另一篇"), message)
        }
    }

    /// F1：登录墙即使仍带着文章容器与正文，也不能被当成有效 X 长文。
    func testXArticleLoginWallWithBodyThrowsLoginRequired() throws {
        let targetID = "555000111"
        let body = repeated("登录墙旁边仍保留的长文正文段落，不能因为容器里有文字就当成有效文章。", 8)
        let html = """
        <html><head>
          <meta property="og:url" content="https://x.com/i/article/\(targetID)">
          <title>Sign in to X</title>
        </head><body><main>
          <article data-testid="article">
            <a href="/i/article/\(targetID)">分享</a>
            <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(body)</div>
          </article>
          <div data-testid="login">Sign in to X to see this article</div>
        </main></body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://x.com/i/article/\(targetID)")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertTrue(message.contains("登录") || message.contains("拦截"), message)
        }
    }

    /// P2-2：公开 X 长文页带登录导航、`/login` 链接与含登录字段的脚本时，不能误判成登录墙。
    func testXPublicArticleWithLoginNavigationStillExtractsTargetBody() throws {
        let targetID = "555000111"
        let body = repeated("公开长文的正文段落，页面虽然带着登录导航与登录脚本，仍应该把这段长文完整抽出来。", 8)
        let html = """
        <html><head>
          <meta property="og:url" content="https://x.com/i/article/\(targetID)">
          <title>公开长文标题</title>
          <script>window.__INITIAL_STATE__ = {"loginUrl":"/login","signin":"Sign in to X","copy":"Join X today"};</script>
        </head><body>
          <nav><a href="/login" data-testid="login">Sign in</a><a href="/signup" data-testid="signup">Join X today</a></nav>
          <main>
            <article data-testid="article">
              <a href="/i/article/\(targetID)">分享</a>
              <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(body)</div>
            </article>
          </main>
          <footer>© X Corp.</footer>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://x.com/i/article/\(targetID)")
        XCTAssertTrue(outcome.draft.body.contains("公开长文的正文段落"), outcome.draft.body)
    }

    /// P2-2：不在导航里的真登录弹层仍要拒，哪怕同一页还能拿到文章容器与正文。
    func testXArticleLoginSurfaceOutsideNavigationIsStillRejected() throws {
        let targetID = "555000111"
        let body = repeated("登录弹层旁边仍保留的长文正文段落，不能因为容器里有文字就当成有效文章。", 8)
        let html = """
        <html><head>
          <meta property="og:url" content="https://x.com/i/article/\(targetID)">
          <title>X</title>
        </head><body>
          <nav><a href="/login">Sign in</a></nav>
          <main>
            <article data-testid="article">
              <a href="/i/article/\(targetID)">分享</a>
              <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(body)</div>
            </article>
          </main>
          <div role="dialog" data-testid="login"><span>Sign in to X</span><p>登录后查看完整内容。</p></div>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://x.com/i/article/\(targetID)")) { error in
            let message = errorMessage(error)
            XCTAssertTrue(message.contains("登录"), message)
        }
    }

    /// P2-4：`data-testid` 里的目标 ID 必须整段命中，`article-5550001119` 不能当成 `555000111` 的证据。
    func testXArticleTestIDPrefixCollisionIsNotTargetEvidence() throws {
        let targetID = "555000111"
        let decoyBody = repeated("带前缀碰撞 testid 的长容器正文，故意更长，但它没有目标文章 ID，不能被选中。", 10)
        let targetBody = repeated("目标 X 长文正文段落，靠 data-testid 整段命中的目标 ID 选中。", 6)
        let html = """
        <html><head>
          <meta property="og:url" content="https://x.com/i/article/\(targetID)">
          <title>X 长文</title>
        </head><body><main>
          <article data-testid="article-\(targetID)9" id="decoy">
            <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(decoyBody)</div>
          </article>
          <article data-testid="article-\(targetID)" id="target">
            <div dir="auto" lang="zh" class="whitespace-pre-wrap">\(targetBody)</div>
          </article>
        </main></body></html>
        """

        let outcome = try ingest(html, url: "https://x.com/i/article/\(targetID)")
        let body = outcome.draft.body
        XCTAssertTrue(body.contains("目标 X 长文正文段落"), body)
        XCTAssertFalse(body.contains("带前缀碰撞"), "前缀碰撞的容器不能拿到目标 ID 证据：\(body)")
    }

    // MARK: - 微信公众号

    func testWeChatKeepsJsContentImprovementsAndMetadata() throws {
        let html = """
        <html><head>
          <meta property="og:site_name" content="微信公众平台">
          <meta property="og:title" content="公众号文章标题">
        </head><body>
          <div id="js_novel_card" style="display: none;"><div>在小说阅读器读本章</div></div>
          <div id="js_content" style="visibility: hidden; opacity: 0; color: red;">
            <p>第一段正文，长度足够组成一篇真正的文章内容，包含完整句子与细节说明。</p>
            <p>在小说阅读器读本章</p><p>去阅读</p><p>微信扫一扫关注该公众号</p>
            <p>正文第二段，包含数学符号 ∑ 与 ≤，还有一段 <a href="/s/ref">参考链接</a>。</p>
            <p>正文第三段继续补充内容，用来让整篇文章的正文长度稳定超过两百字的短内容阈值，不会被误判成短帖，同时保留数学符号与链接。</p>
            <p>正文第四段继续补充细节与例子，让整篇文章的正文长度稳定超过阈值，并且保留所有段落之间的换行与空行结构。</p>
            <img data-src="https://mmbiz.qpic.cn/mmbiz_png/example/0" alt="插图">
            <p>作者简介：某教授，某大学。</p>
          </div>
          <script>
            var nickname = htmlDecode("科技导报");
            var author = "某作者";
            var ct = "1773160200";
          </script>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://mp.weixin.qq.com/s/abcdef")
        let body = outcome.draft.body
        XCTAssertEqual(outcome.draft.site, "科技导报")
        XCTAssertEqual(outcome.draft.author, "某作者")
        XCTAssertEqual(outcome.draft.published, "2026-03-11")
        XCTAssertTrue(body.contains("第一段正文"))
        XCTAssertTrue(body.contains("数学符号 ∑ 与 ≤"))
        XCTAssertTrue(body.contains("[参考链接](https://mp.weixin.qq.com/s/ref)"), body)
        XCTAssertTrue(body.contains("![插图](https://mmbiz.qpic.cn/mmbiz_png/example/0)"), body)
        XCTAssertFalse(body.contains("在小说阅读器读本章"))
        XCTAssertFalse(body.contains("微信扫一扫"))
        XCTAssertFalse(body.contains("作者简介"))
        XCTAssertEqual(qualityName(of: outcome), "normal")
    }

    func testWeChatWithoutJsContentThrowsInsteadOfSavingDescriptionOrVerificationPage() throws {
        let html = """
        <html><head>
          <meta property="og:site_name" content="微信公众平台">
          <meta property="og:description" content="这是一段足够长的公众号摘要，旧实现会把它误当成正文保存下来。">
        </head><body>
          <div id="js_error_page"><p>环境异常，完成验证后即可继续访问。</p></div>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://mp.weixin.qq.com/s/abcdef")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertTrue(message.contains("拦截") || message.contains("验证") || message.contains("正文") || message.contains("登录"), message)
        }
    }

    /// F4：短技术正文提到「参数错误」等词时不能被词表误拒；js_content 仍是要核验的正文容器。
    func testWeChatShortTechnicalBodyMentioningErrorWordsIsKept() throws {
        let html = """
        <html><head>
          <meta property="og:site_name" content="微信公众平台">
          <meta property="og:title" content="接口排错笔记">
        </head><body>
          <div id="js_content"><p>调用接口返回参数错误时，先检查签名、时间戳与环境配置，再重试请求。</p></div>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://mp.weixin.qq.com/s/tech-note")
        XCTAssertTrue(outcome.draft.body.contains("参数错误"), outcome.draft.body)
        XCTAssertEqual(qualityName(of: outcome), "verifiedShort")
    }

    /// F4：带有 js_content 且正文/页面都够长的异常验证页，不能因为长度阈值就放过。
    func testWeChatLongVerificationPageWithJsContentIsBlocked() throws {
        let notice = "<p>当前环境异常，完成验证后即可继续访问。</p>"
        let html = """
        <html><head>
          <meta property="og:site_name" content="微信公众平台">
          <title>微信公众平台</title>
        </head><body>
          <div id="js_content">\(String(repeating: notice, count: 60))</div>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://mp.weixin.qq.com/s/verify-long")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertTrue(message.contains("拦截") || message.contains("验证"), message)
        }
    }

    /// P2-3：正常公众号文章模板带辅助壳类、脚本里带错误词，不能当成验证页。
    func testWeChatArticleTemplateWithAuxiliaryShellAndScriptErrorWordsIsKept() throws {
        let html = """
        <html><head>
          <meta property="og:site_name" content="微信公众平台">
          <meta property="og:title" content="普通文章">
          <script>window.__ERR__ = {"msg":"当前环境异常，完成验证后即可继续访问","code":"验证码"};</script>
        </head><body>
          <div id="js_template" class="weui-msg" style="display: none;"></div>
          <div id="js_content">
            <p>第一段正常正文，说清楚一个完整的意思，并且长度足以构成一篇真正的文章内容。</p>
            <p>第二段正常正文，继续补充细节与例子，让内容读起来就是一篇普通的文章。</p>
          </div>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://mp.weixin.qq.com/s/normal-article")
        XCTAssertTrue(outcome.draft.body.contains("第一段正常正文"), outcome.draft.body)
        XCTAssertFalse(outcome.draft.body.contains("环境异常"), outcome.draft.body)
    }

    /// P2-3：带可见验证提示的错误壳（`weui-msg`）即使页面还有 `js_content` 容器，也要判为拦截。
    func testWeChatVisibleErrorShellWithJsContentIsRejected() throws {
        let html = """
        <html><head><meta property="og:site_name" content="微信公众平台"></head><body>
          <div class="weui-msg"><p>当前环境异常，完成验证后即可继续访问。</p></div>
          <div id="js_content"><p>这是一段本应展示的文章正文，但页面停在验证提示上。</p></div>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://mp.weixin.qq.com/s/verify-shell")) { error in
            let message = errorMessage(error)
            XCTAssertTrue(message.contains("拦截") || message.contains("验证"), message)
        }
    }

    // MARK: - 知乎单回答

    func testZhihuAnswerMatchesTargetIDAndExcludesOtherAnswersAndRecommendations() throws {
        let targetParagraphs = (1...4).map { index in
            "<p>目标回答第\(index)段，包含足够多的文字来构成一篇完整回答，并且不会被其他回答或推荐内容覆盖。这里继续补充细节与例子，确保正文长度稳定超过短帖阈值。</p>"
        }.joined()
        let html = """
        <html><head>
          <meta property="og:site_name" content="知乎">
          <meta property="og:title" content="如何理解数学证明中的直觉？ - 知乎">
          <meta property="og:description" content="页面摘要只有一小段，不能拿来替代目标回答正文。">
        </head><body>
          <main>
            <div class="List-item">
              <div class="ContentItem AnswerItem" name="answer" id="answer-999"
                   data-zop='{"authorName":"其他作者","itemId":999,"type":"answer"}'>
                <div class="RichText ztext" itemprop="text">
                  <p>\(repeated("其他回答正文不该出现在结果里，这里故意写得更长以诱使旧版抽取器选错回答。", 8))</p>
                </div>
              </div>
            </div>
            <div class="List-item">
              <div class="ContentItem AnswerItem" name="answer" id="answer-456"
                   data-zop='{"authorName":"目标作者","itemId":456,"type":"answer"}'>
                <meta itemprop="datePublished" content="2024-05-06T08:00:00+08:00">
                <div class="AnswerItem-authorInfo"><a class="UserLink-link" href="/people/target">目标作者</a></div>
                <div class="RichContent">
                  <div class="RichContent-inner">
                    <span class="RichText ztext CopyrightRichText-richText" itemprop="text">
                      <h2>先看结论</h2>
                      \(targetParagraphs)
                      <blockquote><p>数学符号：∑、∫、≠、≤ 与 α、β。</p></blockquote>
                      <p>参考 <a href="https://example.com/source">原始讲义</a>。</p>
                    </span>
                  </div>
                  <div class="ContentItem-actions"><button>赞同</button><button>评论</button><button>收藏</button></div>
                </div>
              </div>
            </div>
            <div class="RecommendationList">
              <div class="AnswerItem" data-zop='{"answerId":999,"type":"answer"}'>
                <div class="RichText ztext"><p>推荐回答不该出现。</p></div>
              </div>
            </div>
          </main>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://www.zhihu.com/question/123/answer/456?utm_source=share")
        let body = outcome.draft.body
        XCTAssertTrue(body.contains("目标回答第1段"), body)
        XCTAssertTrue(body.contains("目标回答第4段"), body)
        XCTAssertTrue(body.contains("## 先看结论"), body)
        XCTAssertTrue(body.contains("∑、∫、≠、≤ 与 α、β"), body)
        XCTAssertTrue(body.contains("[原始讲义](https://example.com/source)"), body)
        XCTAssertFalse(body.contains("其他回答正文"), body)
        XCTAssertFalse(body.contains("推荐回答"), body)
        XCTAssertFalse(body.contains("页面摘要只有一小段"), body)
        XCTAssertEqual(outcome.draft.author, "目标作者")
        XCTAssertEqual(outcome.draft.published, "2024-05-06")
        XCTAssertEqual(qualityName(of: outcome), "normal")
    }

    func testZhihuFoldedAnswerMarksSuspectedTruncationAndDoesNotUseSummary() throws {
        let html = """
        <html><head>
          <meta property="og:site_name" content="知乎">
          <meta property="og:title" content="折叠回答 - 知乎">
          <meta name="description" content="这是一段很长的页面摘要，旧实现会把它当成正文保存下来，但真正的内容其实被折叠了。">
        </head><body>
          <div class="ContentItem AnswerItem" name="answer" id="answer-456"
               data-zop='{"authorName":"折叠作者","itemId":456,"type":"answer"}'>
            <div class="RichContent is-collapsed">
              <div class="RichContent-inner">
                <span class="RichText ztext" itemprop="text">
                  <p>这是折叠后的摘要开头，后面被截断了……</p>
                </span>
              </div>
              <button class="ContentItem-more">阅读全文</button>
            </div>
          </div>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://www.zhihu.com/question/123/answer/456")
        let body = outcome.draft.body
        XCTAssertTrue(body.contains("这是折叠后的摘要开头"), body)
        XCTAssertFalse(body.contains("旧实现会把它当成正文保存下来"), body)
        XCTAssertFalse(body.contains("阅读全文"), body)
        XCTAssertEqual(qualityName(of: outcome), "suspectedTruncation")
    }

    func testZhihuLoginWallThrowsLocalizedErrorInsteadOfSummary() throws {
        let html = """
        <html><head>
          <meta property="og:site_name" content="知乎">
          <meta property="og:title" content="登录后查看 - 知乎">
          <meta property="og:description" content="这是一段足够长的知乎摘要，旧实现会把它误判成正文并保存下来。">
        </head><body>
          <div class="Modal signFlowModal">
            <h2>登录后查看完整回答</h2>
            <p>请先登录知乎，继续阅读这篇回答的全部内容。</p>
          </div>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://www.zhihu.com/question/123/answer/456")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertTrue(message.contains("登录"), message)
        }
    }

    // MARK: - 知乎专栏

    func testZhihuColumnSelectsTargetArticleByIDAndExcludesRecommendations() throws {
        let html = """
        <html><head>
          <meta property="og:site_name" content="知乎专栏">
          <meta property="og:title" content="专栏标题">
          <meta name="description" content="专栏摘要不该替代正文。">
        </head><body>
          <main>
            <article class="Post-Main" data-zop='{"itemId":789,"type":"article"}'>
              <h1 class="Post-Title">专栏标题</h1>
              <div class="Post-Author"><span class="AuthorInfo-name">专栏作者</span></div>
              <meta itemprop="datePublished" content="2023-04-05T00:00:00Z">
              <div class="Post-RichTextContainer">
                <div class="RichText ztext Post-RichText">
                  <p>专栏正文第一段，长度足够让整篇文章通过正文阈值，并且保留 Markdown 排版与数学符号 ∑、≤。</p>
                  <h2>小标题</h2>
                  <ul><li>条目一</li><li>条目二</li></ul>
                  <p>专栏正文第二段，引用 <a href="https://example.com/paper">论文</a>，这里继续补充内容以确保长度稳定超过阈值。</p>
                  <p>专栏正文第三段，继续补充足够多的文字与NEQ符号 ≠、求和符号 ∑，确认长文章不会被标成短帖或摘要截断。</p>
                  <p>专栏正文第四段，再补充一大段完整句子与细节说明，确保整篇专栏文章的正文字符数稳定超过两百字的阈值，并保留 Markdown 的段落、标题、列表与链接格式。</p>
                </div>
              </div>
            </article>
            <div class="RecommendationList">
              <article data-zop='{"itemId":999,"type":"article"}'>
                <div class="RichText ztext"><p>推荐文章内容不该出现。</p></div>
              </article>
            </div>
          </main>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://zhuanlan.zhihu.com/p/789?utm_source=share")
        let body = outcome.draft.body
        XCTAssertEqual(outcome.draft.title, "专栏标题")
        XCTAssertEqual(outcome.draft.author, "专栏作者")
        XCTAssertEqual(outcome.draft.published, "2023-04-05")
        XCTAssertTrue(body.contains("专栏正文第一段"), body)
        XCTAssertTrue(body.contains("## 小标题"), body)
        XCTAssertTrue(body.contains("- 条目一"), body)
        XCTAssertTrue(body.contains("[论文](https://example.com/paper)"), body)
        XCTAssertFalse(body.contains("推荐文章内容"), body)
        XCTAssertFalse(body.contains("专栏摘要不该替代正文"), body)
        XCTAssertEqual(qualityName(of: outcome), "normal")
    }

    func testZhihuColumnRejectsDifferentArticleID() throws {
        let html = """
        <html><head>
          <meta property="og:title" content="别的文章">
          <meta property="og:description" content="这是一段足够长的描述，旧实现会把它当成文章正文保存下来。">
        </head><body>
          <article class="Post-Main" data-zop='{"itemId":999,"type":"article"}'>
            <div class="RichText ztext"><p>这是另一篇文章的正文，URL 指向 789 时绝不能拿它替代。</p></div>
          </article>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://zhuanlan.zhihu.com/p/789")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertFalse(message.contains("另一篇文章的正文"), message)
        }
    }

    /// F2：canonical / og:url 匹配必须有完整 ID 边界，/p/12345 不能被当成 /p/1234。
    func testZhihuColumnCanonicalPrefixCollisionRejectsOtherArticle() throws {
        let html = """
        <html><head>
          <meta property="og:url" content="https://zhuanlan.zhihu.com/p/12345">
          <title>后半段不同的另一篇文章</title>
        </head><body>
          <article class="Post-Main" data-zop='{"itemId":12345,"type":"article"}'>
            <div class="RichText ztext"><p>这是 ID 12345 的另一篇文章正文，URL 指向 1234 时绝不能把它当目标保存。</p></div>
          </article>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://zhuanlan.zhihu.com/p/1234")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
        }
    }

    /// F3：focused 容器带着原页 head（og:url 指向目标）时，也不能让只带别的文章 ID 的容器胜出。
    func testZhihuFocusedWrongContainerWithHeadTargetURLIsRejected() throws {
        let html = """
        <html><head>
          <meta property="og:url" content="https://zhuanlan.zhihu.com/p/789">
          <title>目标专栏标题</title>
        </head><body>
          <article class="Post-Main" data-zop='{"itemId":999,"type":"article"}'>
            <div class="RichText ztext"><p>这是另一个专栏容器的正文，不能因为 head 里的 og:url 指向 789 就当成目标保存。</p></div>
          </article>
        </body></html>
        """

        XCTAssertThrowsError(try ingest(html, url: "https://zhuanlan.zhihu.com/p/789")) { error in
            let message = errorMessage(error)
            XCTAssertFalse(message.isEmpty)
            XCTAssertFalse(message.contains("另一个专栏容器"), message)
        }
    }

    // MARK: - 通用页

    func testGenericPageKeepsMarkdownAndJSONLDQuality() throws {
        let html = """
        <html><head><title>通用文章</title></head><body>
          <article class="entry-content">
            <h2>标题</h2>
            <p>正文里有 <strong>重点</strong> 与 <a href="/x">链接</a>，还有数学符号 ∑ 与 ≠。</p>
            <ul><li>甲</li><li>乙</li></ul>
            <pre><code>1 &lt; 2</code></pre>
          </article>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://example.com/article")
        let body = outcome.draft.body
        XCTAssertTrue(body.contains("## 标题"), body)
        XCTAssertTrue(body.contains("**重点**"), body)
        XCTAssertTrue(body.contains("[链接](https://example.com/x)"), body)
        XCTAssertTrue(body.contains("- 甲"), body)
        XCTAssertTrue(body.contains("```") && body.contains("1 < 2"), body)
        XCTAssertTrue(body.contains("∑ 与 ≠"), body)
        XCTAssertEqual(qualityName(of: outcome), "normal")
    }

    func testGenericJSONLDArticleBodyStillFillsEmptyBody() throws {
        let structured = String(repeating: "这是 JSON-LD 里的正文段落，用来在抽取正文偏短时兜底。", count: 10) + " &amp; 结束"
        let object: [String: Any] = ["@type": "NewsArticle", "headline": "JSON-LD 标题", "articleBody": structured]
        let json = String(data: try JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
        let html = """
        <html><head><title>页面标题</title>
          <script type="application/ld+json">\(json)</script>
        </head><body></body></html>
        """

        let outcome = try ingest(html, url: "https://example.com/empty")
        XCTAssertEqual(outcome.draft.body, ClipExtractor.normalizeWhitespace(ClipExtractor.decodeEntities(structured)))
        XCTAssertEqual(qualityName(of: outcome), "normal")
    }

    func testGenericDescriptionFallbackMarksSummaryOnly() throws {
        let summary = "这是站点放在 meta description 里的摘要，长度足够长，旧实现会把它当成正文，但它并不能代表完整文章。"
        let html = """
        <html><head>
          <meta name="description" content="\(summary)">
        </head><body>
          <article class="article-body"><p>© 2014-2026 站点版权</p></article>
        </body></html>
        """

        let outcome = try ingest(html, url: "https://example.com/js")
        XCTAssertEqual(outcome.draft.body, summary)
        XCTAssertEqual(qualityName(of: outcome), "summaryOnly")
    }

    func testGenericFoldedBodyMarksSuspectedTruncationAndShortPageStaysNormal() throws {
        let folded = """
        <html><body><article class="article-body">
          <p>这是折叠后的文章摘要段落，后面还有更多内容没有显示出来……</p>
          <p><a href="/more">阅读全文</a></p>
        </article></body></html>
        """
        let foldedOutcome = try ingest(folded, url: "https://example.com/folded")
        XCTAssertEqual(qualityName(of: foldedOutcome), "suspectedTruncation")

        let short = "<html><body><p>短正文。</p></body></html>"
        let shortOutcome = try ingest(short, url: "https://example.com/short")
        XCTAssertEqual(shortOutcome.draft.body, "短正文。")
        XCTAssertEqual(qualityName(of: shortOutcome), "normal", "普通短页面不是截断")
    }

    // MARK: - X 地址归一化

    func testXNativeAndTwitterHostsAndShareParamsNormalizeToSameURL() {
        let expected = "https://x.com/noahatwhere/status/2138227345550901429"
        XCTAssertEqual(
            ClipURL.normalized("https://x.com/noahatwhere/status/2138227345550901429?s=20&t=shareToken"),
            expected
        )
        XCTAssertEqual(
            ClipURL.normalized("https://twitter.com/noahatwhere/status/2138227345550901429?s=46&t=another"),
            expected
        )
        XCTAssertEqual(
            ClipURL.normalized("https://www.twitter.com/noahatwhere/status/2138227345550901429/"),
            expected
        )
        XCTAssertEqual(
            ClipURL.normalized("https://mobile.twitter.com/noahatwhere/status/2138227345550901429?utm_source=x"),
            expected
        )
        XCTAssertEqual(
            ClipURL.normalized("https://www.x.com/noahatwhere/status/2138227345550901429/?s=20"),
            expected
        )
    }

    func testOtherSitesKeepTheirOwnShareParameters() {
        XCTAssertEqual(
            ClipURL.normalized("https://example.com/post?s=20&t=keep-me"),
            "https://example.com/post?s=20&t=keep-me"
        )
        XCTAssertEqual(
            ClipURL.normalized("https://example.com/post?utm_source=x&id=7"),
            "https://example.com/post?id=7"
        )
    }
}

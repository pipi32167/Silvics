import AppKit
import XCTest
@testable import Silvics

final class ClipExtractorEnhancementTests: XCTestCase {

    // MARK: - 微信页面

    func testWeChatPageStripsHiddenStyleAndReadsScriptMetadata() {
        let html = """
        <html><head>
          <meta property="og:site_name" content="微信公众平台">
          <meta property="og:title" content="微信公众号文章标题">
        </head><body>
          <div id="js_novel_card" style="display: none;">
            <div>在小说阅读器读本章</div>
            <div>去阅读</div>
          </div>
          <div id="js_content" style="visibility: hidden; opacity: 0; color: red;">
            <p>正文第一段，长度足够组成一篇真正的文章内容，包含完整句子与细节说明。</p>
            <p>在小说阅读器读本章</p>
            <p>去阅读</p>
            <p>微信扫一扫关注该公众号</p>
            <p>点击文末阅读原文</p>
            <p>点击识别二维码，咨询</p>
            <p>正文第二段，保留下来。</p>
            <p>作者简介：翦知湣，同济大学海洋地质全国重点实验室，教授。</p>
            <p>《科技导报》创刊于1980年，中国科协学术会刊。</p>
          </div>
          <script>
            var nickname = htmlDecode("科技导报");
            var author = "翦知湣、俞恂等";
            var ct = "1773160200";
          </script>
        </body></html>
        """

        let article = ClipExtractor.extract(html: html)
        XCTAssertEqual(article.title, "微信公众号文章标题")
        XCTAssertEqual(article.site, "科技导报")
        XCTAssertEqual(article.author, "翦知湣、俞恂等")
        XCTAssertEqual(article.published, "2026-03-11", "ct 按东八区转日期：UTC 3/10 16:30 是北京 3/11")
        XCTAssertTrue(article.body.contains("正文第一段"))
        XCTAssertTrue(article.body.contains("正文第二段，保留下来。"))
        for noise in ["在小说阅读器读本章", "去阅读", "微信扫一扫", "点击文末阅读原文", "点击识别二维码", "作者简介", "创刊于1980"] {
            XCTAssertFalse(article.body.contains(noise), "不该保留：\(noise)\n\(article.body)")
        }

        let cleaned = ClipExtractor.strippingHiddenContentStyle(
            in: #"<div id="js_content" style="visibility: hidden; opacity: 0; color: red; padding: 4px;">"#
        )
        XCTAssertTrue(cleaned.contains("color: red"))
        XCTAssertTrue(cleaned.contains("padding: 4px"))
        XCTAssertFalse(cleaned.lowercased().contains("visibility"))
        XCTAssertFalse(cleaned.lowercased().contains("opacity"))
    }

    func testOpacityHiddenElementIsNotPruned() {
        let body = ClipExtractor.text(fromHTML: """
        <html><body><article class="article-body">
          <div style="opacity: 0;"><p>被滚动动画包住的正常正文段，应当被抽出而不是整段误删。</p></div>
          <div style="visibility: hidden; opacity: 0;"><p>另一段带透明度与可见性样式的正文，也不做全局剪枝。</p></div>
        </article></body></html>
        """)
        XCTAssertTrue(body.contains("被滚动动画包住的正常正文段"))
        XCTAssertTrue(body.contains("另一段带透明度与可见性样式的正文"))
    }

    func testWeChatMetaTakesPrecedenceOverScript() {
        let html = """
        <html><head>
          <meta property="og:site_name" content="指定站点">
          <meta name="author" content="李四">
          <meta property="article:published_time" content="2026-01-02">
        </head><body>
          <div id="js_content" style="visibility: hidden; opacity: 0;">
            <p>这是一段足够长的正文，用来确认元信息优先级正确。</p>
          </div>
          <script>
            var nickname = htmlDecode("脚本公众号");
            var author = "脚本作者";
            var ct = "1773160200";
          </script>
        </body></html>
        """

        let article = ClipExtractor.extract(html: html)
        XCTAssertEqual(article.site, "指定站点")
        XCTAssertEqual(article.author, "李四")
        XCTAssertEqual(article.published, "2026-01-02")
    }

    func testWeChatRulesDoNotApplyToNormalSite() {
        let html = """
        <html><head><meta property="og:site_name" content="普通站点"></head>
        <body><article>
          <p>这本书值得去阅读，也值得反复翻看。</p>
          <p>作者简介：这里其实是正文里的普通说明，不是站点模板。</p>
          <p>《科技导报》创刊于1980年，这句在普通站点里可能是正文。</p>
        </article></body></html>
        """

        let body = ClipExtractor.text(fromHTML: html)
        XCTAssertTrue(body.contains("值得去阅读"))
        XCTAssertTrue(body.contains("作者简介"))
        XCTAssertTrue(body.contains("创刊于1980"))
    }

    // MARK: - JSON-LD

    private func jsonLD(_ value: Any, type: String = "application/ld+json", extra: String = "") -> String {
        let data = try! JSONSerialization.data(withJSONObject: value)
        let json = String(data: data, encoding: .utf8)!
        return "<script type=\"\(type)\"\(extra)>\(json)</script>"
    }

    private let longParagraph = """
    第一段真正的正文，包含足够多的文字来让它看起来像文章正文，而不是导航或页脚。这一段还要再长一点，才能通过正文长度判断，并且不会被任何抽取兜底替换掉。第二句话补充细节，确保段落长度稳定超过阈值。
    """

    func testJSONLDSingleObjectSuppliesMetadataAndTitleFallback() {
        let object: [String: Any] = [
            "@context": "https://schema.org",
            "@type": "NewsArticle",
            "headline": "结构化标题 &amp; 副题",
            "author": ["@type": "Person", "name": "张三"],
            "datePublished": "2026-02-03T08:00:00+08:00",
            "publisher": ["@type": "Organization", "name": "示例报"],
        ]
        let html = """
        <html><head><title>页面自带的标题</title>\(jsonLD(object, type: "Application/LD+JSON", extra: " data-test=\"1\""))</head>
        <body><article><p>\(longParagraph)</p></article></body></html>
        """

        let article = ClipExtractor.extract(html: html)
        XCTAssertEqual(article.title, "结构化标题 & 副题")
        XCTAssertEqual(article.author, "张三")
        XCTAssertEqual(article.published, "2026-02-03")
        XCTAssertEqual(article.site, "示例报")
    }

    func testOGTitleStillWinsOverJSONLDTitle() {
        let object: [String: Any] = ["@type": "NewsArticle", "headline": "JSON-LD 标题"]
        let html = """
        <html><head>
          <meta property="og:title" content="og 标题">
          \(jsonLD(object))
        </head><body><article><p>\(longParagraph)</p></article></body></html>
        """
        XCTAssertEqual(ClipExtractor.extract(html: html).title, "og 标题")
    }

    func testJSONLDArrayAndPersonAuthorPreference() {
        let object: [Any] = [
            ["@type": "WebSite", "name": "不应覆盖稿件的站点"],
            [
                "@type": ["NewsArticle", "Article"],
                "headline": "数组里的标题",
                "author": [
                    ["@type": "Organization", "name": "某个机构"],
                    ["@type": "Person", "name": "乙"],
                    ["@type": "Person", "name": "丙"],
                ],
                "datePublished": "2025-12-31",
                "publisher": ["name": "站点社"],
            ],
        ]
        let html = """
        <html><head>\(jsonLD(object))</head>
        <body><article><p>\(longParagraph)</p></article></body></html>
        """

        let article = ClipExtractor.extract(html: html)
        XCTAssertEqual(article.title, "数组里的标题")
        XCTAssertEqual(article.author, "乙、丙", "有 Person 时跳过 Organization")
        XCTAssertEqual(article.published, "2025-12-31")
        XCTAssertEqual(article.site, "站点社")
    }

    func testJSONLDGraphAndStringAuthor() {
        let object: [String: Any] = [
            "@context": "https://schema.org",
            "@graph": [
                ["@type": "WebSite", "name": "图谱站点"],
                [
                    "@type": "BlogPosting",
                    "headline": "图谱里的文章",
                    "author": "字符串作者",
                    "datePublished": "2024-05-06T12:00:00Z",
                    "publisher": ["@type": "Organization", "name": "学术社"],
                ],
            ],
        ]
        let html = """
        <html><head>\(jsonLD(object))</head>
        <body><article><p>\(longParagraph)</p></article></body></html>
        """

        let article = ClipExtractor.extract(html: html)
        XCTAssertEqual(article.title, "图谱里的文章")
        XCTAssertEqual(article.author, "字符串作者")
        XCTAssertEqual(article.published, "2024-05-06")
        XCTAssertEqual(article.site, "学术社")
    }

    func testJSONLDMainEntityArticleIsUnwrapped() {
        let object: [String: Any] = [
            "@type": "WebPage",
            "mainEntity": [
                "@type": "ScholarlyArticle",
                "headline": "mainEntity 标题",
                "author": ["@type": "Person", "name": "论文作者"],
                "datePublished": "2024-04-17T00:00:00Z",
                "publisher": ["name": "Nature Publishing Group UK"],
            ],
        ]
        let html = "<html><head>\(jsonLD(object))</head><body><article><p>\(longParagraph)</p></article></body></html>"
        let article = ClipExtractor.extract(html: html)
        XCTAssertEqual(article.title, "mainEntity 标题")
        XCTAssertEqual(article.author, "论文作者")
        XCTAssertEqual(article.published, "2024-04-17")
        XCTAssertEqual(article.site, "Nature Publishing Group UK")
    }

    func testJSONLDScholarlyArticleAndReportTypesAreRecognized() {
        for type in ["ScholarlyArticle", "Report"] {
            let object: [String: Any] = [
                "@type": type,
                "name": "\(type) 标题",
                "author": ["@type": "Organization", "name": "机构作者"],
                "datePublished": "2023-04-05",
            ]
            let html = "<html><head>\(jsonLD(object))</head><body><article><p>\(longParagraph)</p></article></body></html>"
            let article = ClipExtractor.extract(html: html)
            XCTAssertEqual(article.title, "\(type) 标题")
            XCTAssertEqual(article.author, "机构作者", "没有别的作者时 Organization 可以兜底")
            XCTAssertEqual(article.published, "2023-04-05")
        }
    }

    func testJSONLDArticleBodyIsUsedWhenExtractedBodyIsShort() {
        let structured = String(repeating: "这是 JSON-LD 里的正文段落，用来在抽取正文偏短时兜底。", count: 10) + " &amp; 结束"
        let object: [String: Any] = [
            "@type": "NewsArticle",
            "headline": "兜底标题",
            "articleBody": structured,
        ]
        let html = """
        <html><head><title>页面标题</title>\(jsonLD(object))</head>
        <body><article><p>太短。</p></article></body></html>
        """

        let article = ClipExtractor.extract(html: html)
        let expected = ClipExtractor.normalizeWhitespace(ClipExtractor.decodeEntities(structured))
        XCTAssertEqual(article.body, expected)
        XCTAssertTrue(article.body.contains("& 结束"))
    }

    func testJSONLDShortBodyDoesNotReplaceUnlikableExtractedBody() {
        let structured = String(repeating: "结构化短正文。", count: 8)
        XCTAssertLessThan(structured.count, 200)
        let object: [String: Any] = ["@type": "NewsArticle", "articleBody": structured]
        let existing = (1...6).map { "短段落\($0)内容。" }.joined(separator: "\n\n")
        XCTAssertFalse(ClipExtractor.looksLikeArticleBody(existing))
        let html = """
        <html><head>\(jsonLD(object))</head>
        <body><article><p>\(existing.replacingOccurrences(of: "\n\n", with: "</p><p>"))</p></article></body></html>
        """
        XCTAssertEqual(ClipExtractor.text(fromHTML: html), existing)
    }

    func testJSONLDArticleBodyReplacesObviouslyShortBody() {
        let structured = String(repeating: "这是结构化正文，用来代替明显偏短的抽取正文。", count: 16)
        let object: [String: Any] = ["@type": "NewsArticle", "articleBody": structured]
        let shortExisting = String(
            repeating: "这是一段看起来像正文但明显偏短的内容，长度只有一两百字，和结构化正文一比就短得多了。",
            count: 3
        )
        XCTAssertTrue(ClipExtractor.looksLikeArticleBody(shortExisting))
        let html = """
        <html><head>\(jsonLD(object))</head>
        <body><article><p>\(shortExisting)</p></article></body></html>
        """
        XCTAssertEqual(ClipExtractor.text(fromHTML: html), structured)
    }

    func testJSONLDArticleBodyFillsEmptyExtractedBody() {
        let structured = String(repeating: "抽取不到正文时由 JSON-LD 补上。", count: 20)
        let object: [String: Any] = ["@type": "NewsArticle", "articleBody": structured]
        let html = "<html><head>\(jsonLD(object))</head><body></body></html>"
        XCTAssertEqual(ClipExtractor.text(fromHTML: html), structured)
    }

    func testJSONLDArticleBodyDoesNotReplaceLongEnoughBody() {
        let structured = String(repeating: "短一些的结构化正文。", count: 30)
        let object: [String: Any] = ["@type": "NewsArticle", "articleBody": structured]
        let existing = (1...5).map { "第\($0)段原始正文，内容已经足够长并且完整，包含完整句子与细节说明，不需要用结构化正文来替换这一整段真实抽取出来的文字。" }.joined(separator: "\n\n")
        let html = """
        <html><head>\(jsonLD(object))</head>
        <body><article><p>\(existing.replacingOccurrences(of: "\n\n", with: "</p><p>"))</p></article></body></html>
        """

        let body = ClipExtractor.text(fromHTML: html)
        XCTAssertEqual(body, existing)
    }

    func testMalformedJSONLDIsIgnored() {
        let html = """
        <html><head><title>坏 JSON-LD 不影响主流程</title>
        <script type="application/ld+json">{ not valid json</script>
        </head><body><article><p>\(longParagraph)</p></article></body></html>
        """

        let article = ClipExtractor.extract(html: html)
        XCTAssertEqual(article.title, "坏 JSON-LD 不影响主流程")
        XCTAssertTrue(article.body.contains("第一段真正的正文"))
    }

    // MARK: - 噪点词与正文提示

    func testNoiseBlocksArePrunedAndEntryContentIsChosen() {
        let html = """
        <html><body>
          <div class="entry-content">
            <p>第一段真正的正文，内容足够长，不会被任何噪声规则误删；还要再长一点以超过容器的最小字数门槛，确保容器选择命中正文，而不是页脚或侧栏。</p>
            <div class="comment-list"><p>评论区：这条评论不该进正文，内容较短。</p></div>
            <div class="related-posts"><p>相关推荐：另一篇文章，不该进正文。</p></div>
            <div class="share-bar"><p>分享到微博和朋友圈</p></div>
            <div class="newsletter-box"><p>订阅我们的邮件通讯，每周发送一次。</p></div>
            <p>第二段真正的正文，同样应当完整保留，并且长度也足够，不能被剪掉。</p>
          </div>
        </body></html>
        """

        let body = ClipExtractor.text(fromHTML: html)
        XCTAssertTrue(body.contains("第一段真正的正文"))
        XCTAssertTrue(body.contains("第二段真正的正文"))
        for noise in ["评论区", "相关推荐", "分享到微博", "邮件通讯"] {
            XCTAssertFalse(body.contains(noise), "不该保留：\(noise)\n\(body)")
        }
    }

    func testAddedContentHintsSelectBodyContainer() {
        let sidebar = String(repeating: "侧栏里无关的长文字。", count: 50)
        let article = "这里是正文内容，长度足够被提示词命中，虽然比旁边的容器短，但正文容器应当优先。"
            + String(repeating: "正文继续补充细节，确保长度稳定超过容器提示词的一百字门槛。", count: 3)
        for className in ["prose", "rich-text", "story-content"] {
            let html = """
            <html><body>
              <div class="layout">
                <div class="other-column"><p>\(sidebar)</p></div>
                <div class="\(className)"><p>\(article)</p></div>
              </div>
            </body></html>
            """
            let body = ClipExtractor.text(fromHTML: html)
            XCTAssertEqual(body, article, "\(className) 应被识别为正文容器")
        }
    }

    // MARK: - 重复段落去重

    func testDuplicateConsecutiveParagraphsAreRemoved() {
        let p1 = String(repeating: "响应式双布局重复的第一段文字。", count: 3)
        let p2 = String(repeating: "响应式双布局重复的第二段文字。", count: 3)
        let duplicated = "\(p1)\n\n\(p2)\n\n\(p1)\n\n\(p2)"

        XCTAssertEqual(ClipExtractor.dedupeRepeatedParagraphs(duplicated), "\(p1)\n\n\(p2)")

        let html = "<html><body><article class=\"entry-content\"><p>\(p1)</p><p>\(p2)</p><p>\(p1)</p><p>\(p2)</p></article></body></html>"
        let extracted = ClipExtractor.text(fromHTML: html)
        XCTAssertEqual(extracted.components(separatedBy: p1).count - 1, 1)
        XCTAssertEqual(extracted.components(separatedBy: p2).count - 1, 1)
    }

    func testSingleParagraphRepeatAndShortListAreKept() {
        let p = String(repeating: "单段复述不应该删掉。", count: 6)
        let single = "\(p)\n\n\(p)"
        XCTAssertEqual(ClipExtractor.dedupeRepeatedParagraphs(single), single)

        let shortA = "- 选项一\n- 选项二"
        let shortB = "- 选项三\n- 选项四"
        let shortList = "\(shortA)\n\n\(shortB)\n\n\(shortA)\n\n\(shortB)"
        XCTAssertEqual(ClipExtractor.dedupeRepeatedParagraphs(shortList), shortList)
    }
}

@MainActor
final class ClipPasteNewlineTests: XCTestCase {

    func testDraftFromTextNormalizesLineBreakVariantsAndKeepsBlankLines() throws {
        let source = "第一行\r\n第二行\n\n第三段\u{2028}第四行\u{2029}第五段"
        let draft = try ClipIngest.draft(fromText: source, title: "")
        XCTAssertEqual(draft.body, "第一行\n第二行\n\n第三段\n第四行\n\n第五段")

        let plain = "甲\n乙\n\n丙\n丁"
        XCTAssertEqual(try ClipIngest.draft(fromText: plain).body, plain)
    }

    func testPastedBodySurvivesSaveAndVaultRoundTrip() throws {
        let vault = TempVault("clip-paste-newline")
        let db = try AppDatabase.makeInMemory()
        let repo = vault.repo(db)
        let body = "第一行\n第二行\n\n第三段\n第四行"
        let draft = try ClipIngest.draft(fromText: body, title: "多行粘贴")
        let note = try repo.createClip(draft)

        XCTAssertEqual(note.body, body)
        XCTAssertEqual(try repo.clip(id: note.id)?.body, body)

        let file = vault.url.appendingPathComponent("clips/\(note.id).md")
        let text = try String(contentsOf: file, encoding: .utf8)
        let decoded = try VaultFormat.decode(text)
        XCTAssertEqual(decoded.body, body, "vault 写读后换行保留")
    }

    func testReaderEditorKeepsPastedNewlines() {
        let body = "第一行\n第二行\n\n第三段\n第四行"
        let parent = NoteEditorView(
            initialText: body,
            text: body,
            textRevision: 1,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: false,
            rendersWikiLinks: false,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.string = body
        scrollView.documentView = textView
        window.contentView = scrollView

        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        coordinator.restyle(force: true)
        window.layoutIfNeeded()

        XCTAssertEqual(textView.string, body, "剪藏阅读视图渲染后正文换行保留")
    }
}

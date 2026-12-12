import AppKit
import XCTest
@testable import Silvics

/// issue #102 第 8 条：粘贴单条网址自动转成 Markdown 链接。
///
/// 三块各管一段：
/// - `PasteLinkConverter`（纯函数）：剪贴板是不是单条有效 http(s) 地址、落点能不能转、
///   转成什么（转义 / UTF-16 区间 / 空标题槽）。
/// - `ClipFetchService.fetchPageTitle`：只取 HTML 的标题（og:title → `<title>`），失败一律 nil。
/// - 编辑区链路：真 `paste:` 动作、一步撤销、异步补标题的六道闸（空标题 / 同一步 /
///   同正文 / 同文档 / 不盖手改 / 撤销与外部替换后不追）。
final class PasteLinkConverterTests: XCTestCase {

    private let url = "https://example.com/spaced-repetition"

    private func context(
        _ text: String,
        selection: NSRange,
        codeBlocks: [NSRange] = [],
        inlineCodes: [NSRange] = []
    ) -> PasteLinkConverter.Conversion? {
        let spans = MarkdownStyler.analyze(text)
        return PasteLinkConverter.conversion(
            clipboard: url,
            text: text,
            selection: selection,
            codeBlocks: codeBlocks,
            inlineCodes: inlineCodes,
            linkRanges: spans.markdownLinks + spans.images
        )
    }

    // MARK: - 立即落笔

    func testNoSelectionInsertsEmptyTitleAndPutsCaretInsideBrackets() throws {
        let text = "甲乙丙"
        let conversion = try XCTUnwrap(context(text, selection: NSRange(location: 3, length: 0)))

        XCTAssertEqual(conversion.edit.range, NSRange(location: 3, length: 0))
        XCTAssertEqual(conversion.edit.replacement, "[](\(url))")
        XCTAssertEqual(conversion.edit.selection, NSRange(location: 4, length: 0), "光标停在 `[` 与 `]` 之间")
        XCTAssertEqual(conversion.emptyTitle?.titleSlot, NSRange(location: 4, length: 0))
        XCTAssertEqual(conversion.emptyTitle?.link, NSRange(location: 3, length: (2 + url.utf16.count + 2)))
    }

    func testSelectionUsesSelectedTextAsTitleAndPutsCaretAfterLink() throws {
        let text = "前半段间隔重复后半段"
        let selection = (text as NSString).range(of: "间隔重复")
        let conversion = try XCTUnwrap(context(text, selection: selection))

        XCTAssertEqual(conversion.edit.replacement, "[间隔重复](\(url))")
        let inserted = "[间隔重复](\(url))" as NSString
        XCTAssertEqual(
            conversion.edit.selection,
            NSRange(location: selection.location + inserted.length, length: 0),
            "替换掉选区之后，光标落在整条链接末尾（与原生粘贴一致）"
        )
        XCTAssertNil(conversion.emptyTitle, "有标题就不抓网页标题")
    }

    func testLabelBracketsAndBackslashAreEscaped() throws {
        let text = "看 [甲]\\乙 这段"
        let selection = (text as NSString).range(of: "[甲]\\乙")
        let conversion = try XCTUnwrap(context(text, selection: selection))

        XCTAssertEqual(conversion.edit.replacement, "[\\[甲\\]\\\\乙](\(url))")
    }

    func testDestinationParenthesesAreEscapedAndStylerFindsTheLink() throws {
        let raw = "https://en.wikipedia.org/wiki/Foo_(bar)"
        let conversion = try XCTUnwrap(PasteLinkConverter.conversion(
            clipboard: raw, text: "", selection: NSRange(location: 0, length: 0),
            codeBlocks: [], inlineCodes: [], linkRanges: []
        ))
        XCTAssertEqual(conversion.edit.replacement, "[](https://en.wikipedia.org/wiki/Foo_\\(bar\\))")

        // `[](地址)` 的标签是空的，解析器不把它当外链（要等标题补上）；有空标签换成有标签再看。
        let titled = conversion.edit.replacement.replacingOccurrences(of: "[](", with: "[条目](")
        let links = MarkdownStyler.analyze(titled).externalLinks
        XCTAssertEqual(links.count, 1, "转出来的写法必须被自己的 Markdown 解析认成链接")
        XCTAssertEqual(links.first?.url.absoluteString, raw, "转义只存在于源码里，地址本身不变")
    }

    func testChineseAndEmojiSelectionKeepsUTF16Ranges() throws {
        let text = "😀甲乙丙丁戊"
        let selection = (text as NSString).range(of: "丙丁")
        XCTAssertEqual(selection, NSRange(location: 4, length: 2), "前缀是一个 emoji（UTF-16 两格）")
        let conversion = try XCTUnwrap(context(text, selection: selection))
        XCTAssertEqual(conversion.edit.replacement, "[丙丁](\(url))")
    }

    // MARK: - 不该转的剪贴板

    func testMixedMultilineOrMarkdownClipboardIsNotConverted() {
        let selection = NSRange(location: 0, length: 0)
        for clipboard in [
            "https://example.com/a 标题",
            "https://example.com/a\nhttps://example.com/b",
            "[标题](https://example.com/a)",
            "<https://example.com/a>",
            "example.com/a",
            "   ",
        ] {
            XCTAssertNil(PasteLinkConverter.conversion(
                clipboard: clipboard, text: "", selection: selection,
                codeBlocks: [], inlineCodes: [], linkRanges: []
            ), "不该转：\(clipboard)")
        }
    }

    func testInvalidOrHostlessAddressesAreRejected() {
        let selection = NSRange(location: 0, length: 0)
        for clipboard in ["https://", "https:///path", "http://", "https://exa mple.com"] {
            XCTAssertNil(PasteLinkConverter.conversion(
                clipboard: clipboard, text: "", selection: selection,
                codeBlocks: [], inlineCodes: [], linkRanges: []
            ), "没有有效主机名：\(clipboard)")
        }
        XCTAssertNil(PasteLinkConverter.webAddress(from: "https:///path"))
        XCTAssertEqual(PasteLinkConverter.webAddress(from: "  https://example.com/a "), "https://example.com/a")
        XCTAssertEqual(PasteLinkConverter.webAddress(from: "HTTP://Example.com/a"), "HTTP://Example.com/a")
    }

    // MARK: - 不该转的落点

    func testCaretInsideFencedCodeOrInlineCodeIsNotConverted() {
        let text = "```\nhttps://example.com\n```\n前后 `代码` 文本"
        let ns = text as NSString
        let fenced = ns.range(of: "https://example.com")
        let inline = ns.range(of: "代码")
        let codeBlocks = [NSRange(location: 0, length: 25)]
        let inlineCodes = [NSRange(location: inline.location - 1, length: inline.length + 2)]

        XCTAssertNil(context(text, selection: NSRange(location: fenced.location, length: 0),
                            codeBlocks: codeBlocks, inlineCodes: inlineCodes))
        XCTAssertNil(context(text, selection: NSRange(location: inline.location, length: 0),
                            codeBlocks: codeBlocks, inlineCodes: inlineCodes))
        XCTAssertNil(context(text, selection: inline, codeBlocks: codeBlocks, inlineCodes: inlineCodes),
                     "选区压在行内代码上也不转")
        XCTAssertNotNil(context(text, selection: NSRange(location: ns.length, length: 0),
                                codeBlocks: codeBlocks, inlineCodes: inlineCodes),
                        "代码块外面照转")
    }

    func testCaretInsideExistingLinkDestinationIsNotConverted() {
        let text = "见 [参考](https://example.com/old) 与后文"
        let ns = text as NSString
        let opening = ns.range(of: "https://example.com/old")

        XCTAssertNil(context(text, selection: NSRange(location: opening.location, length: 0)),
                     "地址档里粘贴地址应交给原生粘贴，填进这一档")
        XCTAssertNil(context(text, selection: opening), "选区覆盖地址档也不转")
        XCTAssertNil(context(text, selection: NSRange(location: opening.location, length: 0)),
                     "紧跟在 `](` 之后（空的地址档起点）也不转")

        let afterClose = opening.location + opening.length + 1
        XCTAssertNotNil(context(text, selection: NSRange(location: afterClose, length: 0)),
                        "闭合 `)` 之后已经不在地址档里")
    }

    /// 复查（issue #102 第 8 条）：已有链接的**标签**里粘贴地址会套出坏链接
    /// （`[参[](地址)考](旧地址)`：外层的 `]` 被吃掉，整条失效）。
    /// 标签里、`]` 与 `(` 之间都退回原生粘贴。
    func testCaretOrSelectionInsideExistingLinkLabelIsNotConverted() throws {
        let text = "见 [参考](https://example.com/old) 与后文"
        let ns = text as NSString
        let label = ns.range(of: "参考")
        XCTAssertFalse(MarkdownStyler.analyze(text).markdownLinks.isEmpty, "前提：解析器认得出这条链接")

        XCTAssertNil(context(text, selection: NSRange(location: label.location, length: 0)),
                     "标签里不套第二层链接")
        XCTAssertNil(context(text, selection: label), "选中标签文字也不套")

        let between = ns.range(of: "](").location + 1
        XCTAssertNil(context(text, selection: NSRange(location: between, length: 0)),
                     "`]` 与 `(` 之间也不转，插在那里会把地址档打断")
    }

    /// 图片说明与 `<url>` 自动链接也是链接：区间来自 `markdownLinks + images`。
    func testCaretInsideImageAltOrAutolinkIsNotConverted() {
        let text = "图 ![封面](cover.png) 与 <https://example.com/x> 后"
        let ns = text as NSString
        let alt = ns.range(of: "封面")
        let autolink = ns.range(of: "example.com/x")

        XCTAssertNil(context(text, selection: NSRange(location: alt.location, length: 0)),
                     "图片说明里不套链接")
        XCTAssertNil(context(text, selection: NSRange(location: autolink.location, length: 0)),
                     "自动链接里不套链接")
    }

    /// 边界：紧贴整条链接前 / 后的插入点不算压在链接上，照样转（与原生粘贴一致）。
    func testCaretImmediatelyAfterExistingLinkStillConverts() throws {
        let text = "见 [参考](https://example.com/old)后文"
        let link = try XCTUnwrap(MarkdownStyler.analyze(text).markdownLinks.first)
        let after = NSRange(location: link.location + link.length, length: 0)

        let conversion = try XCTUnwrap(context(text, selection: after))
        XCTAssertEqual(conversion.edit.range, after)
        XCTAssertEqual(conversion.edit.replacement, "[](\(url))")

        let before = NSRange(location: link.location, length: 0)
        XCTAssertNotNil(context(text, selection: before), "紧贴链接之前也照转")
    }

    func testMarkdownLookalikeOrMultilineSelectionIsNotConverted() {
        let text = "[甲](https://example.com/x)"
        let whole = (text as NSString).range(of: text)
        XCTAssertNil(context(text, selection: whole), "选中的本身就是 Markdown 链接，不再套一层")

        let multiline = "甲\n乙"
        XCTAssertNil(context(multiline, selection: (multiline as NSString).range(of: multiline)),
                     "跨行选区当标题会把链接写坏")

        let autolink = "<https://example.com/x>"
        XCTAssertNil(context(autolink, selection: (autolink as NSString).range(of: autolink)))
    }

    func testOutOfBoundsSelectionIsRejected() {
        XCTAssertNil(context("短", selection: NSRange(location: 2, length: 8)))
    }

    func testTitleLabelCollapsesWhitespaceAndEscapesBrackets() {
        XCTAssertEqual(PasteLinkConverter.titleLabel(from: "  示例\n 标题 [一] "), "示例 标题 \\[一\\]")
        XCTAssertEqual(PasteLinkConverter.titleLabel(from: "\n\t "), "")
    }

    func testLinkDestinationRangeIsEscapeAndParenthesisAware() {
        let text = "前 [a](https://example.com/x\\)y) 后"
        let ns = text as NSString
        let inside = ns.range(of: "example").location
        let destination = PasteLinkConverter.linkDestinationRange(around: inside, in: ns)
        XCTAssertEqual(destination, NSRange(location: 6, length: "https://example.com/x\\)y".utf16.count))
    }
}

final class EditorUndoStackAmendTests: XCTestCase {

    func testAmendLastRewritesOnlyTheAfterText() {
        var stack = EditorUndoStack()
        stack.record(EditorUndoStep(
            before: "甲", after: "甲[]()", caretBefore: 1, caretAfter: 2, name: "粘贴链接"
        ))
        stack.amendLast(after: "甲[标题]()", caretAfter: 5)

        XCTAssertEqual(stack.lastUndoStep?.before, "甲", "撤销仍回到粘贴之前")
        XCTAssertEqual(stack.lastUndoStep?.after, "甲[标题]()")
        XCTAssertEqual(stack.lastUndoStep?.caretBefore, 1)
        XCTAssertEqual(stack.lastUndoStep?.caretAfter, 5)
        XCTAssertEqual(stack.lastUndoStep?.name, "粘贴链接")
        XCTAssertEqual(stack.undoCount, 1, "补标题不新增撤销步")
    }

    func testAmendLastIsNoOpWhenNothingChanged() {
        var stack = EditorUndoStack()
        let step = EditorUndoStep(before: "甲", after: "乙", caretBefore: 0, caretAfter: 1, name: "粘贴链接")
        stack.record(step)
        stack.amendLast(after: "乙", caretAfter: 9)
        XCTAssertEqual(stack.lastUndoStep, step)
    }
}

/// 自带响应头的桩（与 `PDFStubURLProtocol` 分开，免得两处互相清状态）。
final class PasteTitleStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var respond: ((URLRequest) -> (Int, [String: String], Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let respond = Self.respond else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        let (status, headers, data) = respond(request)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PasteTitleStubURLProtocol.self]
        return URLSession(configuration: config)
    }
}

final class ClipFetchPageTitleTests: XCTestCase {

    override func tearDown() {
        PasteTitleStubURLProtocol.respond = nil
        super.tearDown()
    }

    private func title(for html: String, contentType: String = "text/html; charset=utf-8") async -> String? {
        PasteTitleStubURLProtocol.respond = { _ in
            (200, ["Content-Type": contentType], Data(html.utf8))
        }
        return await ClipFetchService.fetchPageTitle(
            raw: "https://example.com/a", timeout: 5, session: PasteTitleStubURLProtocol.makeSession()
        )
    }

    func testOGTitleWinsOverTitleTag() async {
        let html = """
        <html><head><title>网页标题</title>
        <meta property="og:title" content="分享标题"></head><body><article><p>正文。</p></article></body></html>
        """
        let fetched = await title(for: html)
        XCTAssertEqual(fetched, "分享标题")
    }

    func testFallsBackToTitleTagAndCleansEntities() async {
        let html = "<html><head><title> 甲 &amp; 乙 </title></head><body><p>正文</p></body></html>"
        let fetched = await title(for: html)
        XCTAssertEqual(fetched, "甲 & 乙")
    }

    func testNoTitleReturnsNil() async {
        let fetched = await title(for: "<html><head></head><body><p>没有标题</p></body></html>")
        XCTAssertNil(fetched)
    }

    func testPDFIsNotTreatedAsHTML() async {
        let pdf = Data("%PDF-1.7 ...".utf8)
        PasteTitleStubURLProtocol.respond = { _ in
            (200, ["Content-Type": "application/pdf"], pdf)
        }
        let fetched = await ClipFetchService.fetchPageTitle(
            raw: "https://example.com/a.pdf", timeout: 5, session: PasteTitleStubURLProtocol.makeSession()
        )
        XCTAssertNil(fetched)
    }

    /// head 里有标题、正文远超 5 MB：边读边判在 head 就停，标题照样拿到。
    /// 旧实现（`data(for:)` 收完再按 `data.count <= maxBytes` 筛）在这份响应上只会得到 nil。
    func testHeadTitleIsFoundEvenWhenThePageExceedsTheCap() async {
        let head = "<html><head><title>大页面</title></head><body>"
        let body = String(repeating: "正", count: 1_800_000) // UTF-8 约 5.4 MB
        PasteTitleStubURLProtocol.respond = { _ in
            (200, ["Content-Type": "text/html; charset=utf-8"], Data((head + body).utf8))
        }
        let fetched = await ClipFetchService.fetchPageTitle(
            raw: "https://example.com/a", timeout: 5, session: PasteTitleStubURLProtocol.makeSession()
        )
        XCTAssertEqual(fetched, "大页面")
    }

    func testHTTPErrorAndOversizeAndTransportFailureAllReturnNil() async {
        PasteTitleStubURLProtocol.respond = { _ in
            (404, ["Content-Type": "text/html"], Data("<html><title>不见了</title></html>".utf8))
        }
        let notFound = await ClipFetchService.fetchPageTitle(
            raw: "https://example.com/a", timeout: 5, session: PasteTitleStubURLProtocol.makeSession()
        )
        XCTAssertNil(notFound)

        PasteTitleStubURLProtocol.respond = { _ in
            (200, ["Content-Type": "text/html"], Data(repeating: 0x41, count: ClipFetchService.maxBytes + 1))
        }
        let oversized = await ClipFetchService.fetchPageTitle(
            raw: "https://example.com/a", timeout: 5, session: PasteTitleStubURLProtocol.makeSession()
        )
        XCTAssertNil(oversized)

        PasteTitleStubURLProtocol.respond = nil
        let failed = await ClipFetchService.fetchPageTitle(
            raw: "https://example.com/a", timeout: 5, session: PasteTitleStubURLProtocol.makeSession()
        )
        XCTAssertNil(failed)
        let hostless = await ClipFetchService.fetchPageTitle(
            raw: "https:///没有主机", timeout: 5, session: PasteTitleStubURLProtocol.makeSession()
        )
        XCTAssertNil(hostless)
    }
}

final class PageTitleReaderTests: XCTestCase {

    private let url = URL(string: "https://example.com/a")!

    private func consume(
        _ reader: inout ClipFetchService.PageTitleReader,
        _ text: String,
        limit: Int = ClipFetchService.maxBytes
    ) -> ClipFetchService.PageTitleReader.Decision {
        reader.consume(Data(text.utf8), contentType: "text/html; charset=utf-8", url: url, limit: limit)
    }

    func testStopsAtHeadEndWithTitle() {
        var reader = ClipFetchService.PageTitleReader()
        XCTAssertEqual(consume(&reader, "<html><head><title>甲</title>"), .keepReading)
        XCTAssertEqual(consume(&reader, "</head><body>正文"), .headEnded(title: "甲"))
    }

    func testHeadEndSplitAcrossChunksIsDetected() {
        var reader = ClipFetchService.PageTitleReader()
        _ = consume(&reader, "<head><title>乙</title></he")
        XCTAssertEqual(consume(&reader, "ad>"), .headEnded(title: "乙"), "`</head>` 落在两块之间也得认出来")
    }

    func testHeadWithoutTitleKeepsReadingForMalformedPages() {
        var reader = ClipFetchService.PageTitleReader()
        XCTAssertEqual(consume(&reader, "<head></head>"), .headEnded(title: nil))
        XCTAssertEqual(consume(&reader, "<body><title>丙</title>"), .keepReading, "head 之后不再重复判停止条件")
        XCTAssertEqual(reader.title(contentType: "text/html", url: url), "丙")
    }

    /// 上限是**读的上限**，不是收完整段再筛：5 MB 上限在第六个 1 MB 块就停。
    func testByteLimitStopsBeforeTheWholeBodyIsRead() {
        var reader = ClipFetchService.PageTitleReader()
        let megabyte = Data(repeating: 0x41, count: 1 << 20)
        var chunks = 0
        var decision = ClipFetchService.PageTitleReader.Decision.keepReading
        while chunks < 100, decision == .keepReading {
            chunks += 1
            decision = reader.consume(
                megabyte, contentType: "text/html", url: url, limit: ClipFetchService.maxBytes
            )
        }
        XCTAssertEqual(decision, .tooLarge)
        XCTAssertEqual(chunks, 6, "5 MB 上限在第六块就停，不会读完 100 MB")
        XCTAssertLessThanOrEqual(reader.data.count, ClipFetchService.maxBytes + megabyte.count,
                                 "上限最多多收最后那一块")
    }

    func testPDFBytesProduceNoTitle() {
        var reader = ClipFetchService.PageTitleReader()
        _ = reader.consume(
            Data("%PDF-1.7 <title>不是网页标题</title>".utf8), contentType: "",
            url: URL(string: "https://example.com/a.pdf")!, limit: ClipFetchService.maxBytes
        )
        XCTAssertNil(reader.title(contentType: "", url: URL(string: "https://example.com/a.pdf")!))
    }
}

@MainActor
final class PasteLinkEditorTests: XCTestCase {

    private let url = "https://example.com/spaced-repetition"

    private func makeEditor(
        _ text: String,
        selection: NSRange
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 320),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 320))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 460, height: 320)
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView
        window.contentView = scrollView
        textView.string = text

        let parent = NoteEditorView(
            initialText: text,
            text: text,
            resolvedKeys: [],
            mentions: [],
            appearance: AppearanceSettings(),
            editable: true,
            rendersWikiLinks: true,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onRequestNewNote: nil,
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        coordinator.restyle(force: true)
        // 默认不抓网页：状态机用 `applyPastedPageTitle` 直接驱动，异步链路另有一条用例。
        coordinator.pageTitle = nil
        coordinator.clipboardText = { [url = self.url] in url }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.setSelectedRange(selection)
        return (textView, window, coordinator)
    }

    /// 走真实的 `paste:` 动作（⌘V 与菜单「粘贴」都落到这一个 selector）。
    @discardableResult
    private func sendPaste(_ textView: EditorTextView) -> Bool {
        NSApp.sendAction(Selector(("paste:")), to: textView, from: nil)
    }

    private func undo(_ textView: EditorTextView) {
        NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: textView, from: nil)
    }

    // MARK: - 立即落笔 + 撤销

    func testPasteActionConvertsEmptyLabelAndUndoesInOneStep() {
        let text = "甲乙丙"
        let (textView, _, _) = makeEditor(text, selection: NSRange(location: 3, length: 0))

        XCTAssertTrue(sendPaste(textView))

        XCTAssertEqual(textView.string, "甲乙丙[](\(url))")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 4, length: 0))

        undo(textView)
        XCTAssertEqual(textView.string, text, "一次 ⌘Z 回到粘贴之前")
        XCTAssertFalse(textView.canUndoAction?() ?? true, "粘贴只占一步")
    }

    func testPasteWithSelectionWrapsSelectedText() {
        let text = "前半段间隔重复后半段"
        let selection = (text as NSString).range(of: "间隔重复")
        let (textView, _, _) = makeEditor(text, selection: selection)

        XCTAssertTrue(sendPaste(textView))
        XCTAssertEqual(textView.string, "前半段[间隔重复](\(url))后半段")
    }

    // MARK: - 异步补标题

    func testPageTitleFillsEmptyLabelAndPastePlusTitleIsOneUndoStep() {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        XCTAssertTrue(sendPaste(textView))

        XCTAssertTrue(coordinator.applyPastedPageTitle("示例页面标题"))
        XCTAssertEqual(textView.string, "甲乙丙[示例页面标题](\(url))")

        undo(textView)
        XCTAssertEqual(textView.string, text, "标题并进粘贴那一步：一次 ⌘Z 连标题一起退")
        XCTAssertFalse(textView.canUndoAction?() ?? true)
    }

    func testLaterTypingKeepsItsOwnUndoStepAfterTitleWasMerged() {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        XCTAssertTrue(sendPaste(textView))
        XCTAssertTrue(coordinator.applyPastedPageTitle("示例页面标题"))

        // 标题合并之后接着打字：这一步必须独立，不能被粘贴那一步吃掉。
        textView.insertText("丁", replacementRange: NSRange(location: 3, length: 0))
        coordinator.commitPendingEdit()
        XCTAssertEqual(textView.string, "甲乙丙丁[示例页面标题](\(url))")

        undo(textView)
        XCTAssertEqual(textView.string, "甲乙丙[示例页面标题](\(url))", "一次 ⌘Z 只退掉刚打的字")
        undo(textView)
        XCTAssertEqual(textView.string, text, "再退一次才回到粘贴之前")
    }

    func testManualEditInLabelBlocksTheLateTitle() {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        XCTAssertTrue(sendPaste(textView))

        // 用户自己在方括号里打了字。
        textView.insertText("手写", replacementRange: NSRange(location: 4, length: 0))
        coordinator.commitPendingEdit()
        XCTAssertEqual(textView.string, "甲乙丙[手写](\(url))")

        XCTAssertFalse(coordinator.applyPastedPageTitle("示例页面标题"), "手改优先，晚到的标题一律丢掉")
        XCTAssertEqual(textView.string, "甲乙丙[手写](\(url))")
    }

    func testTitleIsDroppedAfterUndo() {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        XCTAssertTrue(sendPaste(textView))
        undo(textView)
        XCTAssertEqual(textView.string, text)

        XCTAssertFalse(coordinator.applyPastedPageTitle("示例页面标题"))
        XCTAssertEqual(textView.string, text)
    }

    func testTitleIsDroppedAfterExternalReplace() {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        XCTAssertTrue(sendPaste(textView))

        // 切到另一篇 / 同步合并：外部正文整体替换。
        _ = coordinator.syncExternalText("另一篇的正文", revision: 1)
        XCTAssertEqual(textView.string, "另一篇的正文")

        XCTAssertFalse(coordinator.applyPastedPageTitle("示例页面标题"))
        XCTAssertEqual(textView.string, "另一篇的正文")
    }

    func testTitleIsDroppedWhenTheDocumentVersionChangesEvenWithSameText() {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        XCTAssertTrue(sendPaste(textView))

        // 换笔记：正文碰巧一样，但版本号变了。晚到的标题不属于这一篇。
        coordinator.parent.textRevision += 1
        XCTAssertFalse(coordinator.applyPastedPageTitle("示例页面标题"))
        XCTAssertEqual(textView.string, "甲乙丙[](\(url))")
    }

    func testTitleFillsWhileCaretIsElsewhereAndKeepsCaretOffset() {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        XCTAssertTrue(sendPaste(textView))
        // 用户把光标移到文首（不是编辑，晚到的标题照样该补）。
        textView.setSelectedRange(NSRange(location: 0, length: 0))

        XCTAssertTrue(coordinator.applyPastedPageTitle("示例页面标题"))
        XCTAssertEqual(textView.string, "甲乙丙[示例页面标题](\(url))")
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 0, length: 0), "光标在插入点之前，不动")
    }

    func testMissingTitleLeavesTheLabelBlank() {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        XCTAssertTrue(sendPaste(textView))

        XCTAssertFalse(coordinator.applyPastedPageTitle(""))
        XCTAssertFalse(coordinator.applyPastedPageTitle("   \n "))
        XCTAssertEqual(textView.string, "甲乙丙[](\(url))")
    }

    func testAsyncFetchFillsTheLabel() async {
        let text = "甲乙丙"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 3, length: 0))
        coordinator.pageTitle = { _ in "异步标题" }
        XCTAssertTrue(sendPaste(textView))

        for _ in 0..<300 where textView.string == "甲乙丙[](\(url))" {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(textView.string, "甲乙丙[异步标题](\(url))")
    }

    // MARK: - 落点不该转

    func testCodeContextFallsBackToNativePaste() {
        let text = "```\n甲\n```\n正文"
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: 4, length: 0))
        XCTAssertFalse(coordinator.pasteWebLink(), "围栏代码块里不转，交回原生粘贴")
    }

    /// 复查：解析出来的链接区间得真的接进 `pasteWebLink` —— 否则标签里会套出坏链接。
    func testCaretInsideExistingLinkLabelFallsBackToNativePaste() {
        let text = "见 [参考](https://example.com/old) 与后文"
        let caret = (text as NSString).range(of: "参考").location
        let (textView, _, coordinator) = makeEditor(text, selection: NSRange(location: caret, length: 0))

        XCTAssertFalse(coordinator.pasteWebLink(), "标签里不套第二层链接，交回原生粘贴")
        XCTAssertEqual(textView.string, text, "没转就一个字都不改")
    }
}

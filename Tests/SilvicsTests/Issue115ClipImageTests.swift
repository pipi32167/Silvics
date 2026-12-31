import XCTest
@testable import Silvics

/// 假图片下载器（issue #115 单测用，零外网）。
private final class Issue115ImageFetcher: ClipImageFetching, @unchecked Sendable {
    var responses: [String: ClipImageResponse] = [:]
    private(set) var requested: [String] = []

    func fetchImage(from url: URL, maxBytes: Int) async -> ClipImageResponse {
        requested.append(url.absoluteString)
        return responses[url.absoluteString] ?? .failed("没有配这一条响应")
    }
}

/// 图片下载挂起桩：用来测「补抓途中删笔记」与「重复点击」。
private final class Issue115GatedImageFetcher: ClipImageFetching, @unchecked Sendable {
    let data: Data
    private(set) var entered = false
    private var gate: CheckedContinuation<Void, Never>?

    init(data: Data) {
        self.data = data
    }

    func fetchImage(from url: URL, maxBytes: Int) async -> ClipImageResponse {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            gate = continuation
            entered = true
        }
        return .image(data: data, contentType: "image/png")
    }

    func release() {
        gate?.resume()
        gate = nil
    }
}

/// 网页渲染桩：不建 `WKWebView`、不联网，可挂起与放行。
private final class Issue115RenderStub: @unchecked Sendable {
    var calls: [URL] = []
    var settings: [ClipSettings] = []
    var result: Result<ClipWebCaptureResult, Error> = .failure(ClipWebCaptureError.timedOut)
    var holdsNextCall = false
    private var gate: CheckedContinuation<Void, Never>?

    var isHolding: Bool { gate != nil }

    @MainActor
    func render(url: URL, settings: ClipSettings) async throws -> ClipWebCaptureResult {
        calls.append(url)
        self.settings.append(settings)
        if holdsNextCall {
            holdsNextCall = false
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                gate = continuation
            }
        }
        return try result.get()
    }

    @MainActor
    func release() {
        gate?.resume()
        gate = nil
    }
}

/// issue #115：微信公众号懒加载图片（`data-src` / 占位图）、离线原版快照与已有剪藏补抓。
///
/// 全部零外网：网页与图片下载走桩；只有静态 HTML 字符串与临时 vault。
@MainActor
final class Issue115ClipImageTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!
    private var servers: [LocalHTTPServer] = []

    private let imageURL = "https://mmbiz.qpic.cn/mmbiz_png/issue115/640?wx_fmt=png&from=appmsg#imgIndex=1"
    private let secondURL = "https://mmbiz.qpic.cn/mmbiz_png/issue115/second?wx_fmt=png&from=appmsg"
    private var pngData: Data { Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x01, 0x02]) }

    override func setUpWithError() throws {
        vault = TempVault("issue115-clip-images")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        app = AppState(repo: repo)
    }

    override func tearDown() {
        for server in servers { server.stop() }
        servers.removeAll()
        app = nil
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 工具

    private func startServer(_ routes: [String: LocalHTTPServer.Route]) async throws -> LocalHTTPServer {
        let server = LocalHTTPServer(routes: routes)
        try await server.start()
        servers.append(server)
        return server
    }

    private func waitUntil(
        _ label: String,
        timeout: TimeInterval = 3,
        _ condition: () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("等待超时：\(label)", file: file, line: line)
    }

    private func makeClip(
        title: String = "微信图片补抓测试",
        body: String,
        url: String? = "https://mp.weixin.qq.com/s/issue115-test"
    ) throws -> Note {
        try repo.createClip(ClipDraft(
            url: url ?? "",
            title: title,
            sourceTitle: title,
            site: "BioArt",
            body: body,
            tags: ["剪藏"],
            aiState: .done
        ))
    }

    private func snapshotText(_ id: String) -> String? {
        try? ClipSnapshotStore.load(noteID: id, vaultURL: repo.vaultURL)
    }

    private func captured(
        url: String = "https://mp.weixin.qq.com/s/issue115-test",
        snapshot: String,
        missing: [String] = []
    ) -> ClipWebCaptureResult {
        ClipWebCaptureResult(
            renderedHTML: snapshot,
            finalURL: URL(string: url)!,
            snapshotHTML: snapshot,
            inlinedResources: 0,
            missingResources: missing
        )
    }

    private func localPath(_ url: String, noteID: String, ext: String = "png") -> String {
        "attachments/\(noteID)/\(ClipAttachments.digest(url)).\(ext)"
    }

    // MARK: - 1. 正文抽取：占位图与懒加载

    func testExtractorKeepsWeChatLazyImageWhenSrcIsPlaceholder() {
        // issue #123：微信公众号页必须带 `js_content` 才算拿到正文（缺失按登录/拦截/内容不可用报错）。
        // 这里保留本用例原本要锁的「`src` 只是占位、真实地址在 `data-src`」意图，只把容器补齐成 `js_content`。
        let html = """
        <html><head><title>微信图文</title></head><body><article class="entry-content">
        <div id="js_content">
        <p>正文段落一，足够作为正文容器里的内容。</p>
        <img class="rich_pages wxw-img js_img_placeholder wx_img_placeholder" src="data:image/svg+xml,%3Csvg%3E%3C/svg%3E" data-src="https://mmbiz.qpic.cn/mmbiz_jpg/demo/640?wx_fmt=jpeg&amp;from=appmsg#imgIndex=1" data-type="jpeg" alt="Image">
        <p>正文段落二，图片后面还有文字。</p>
        </div>
        </article></body></html>
        """
        let body = ClipExtractor.text(fromHTML: html, baseURL: URL(string: "https://mp.weixin.qq.com/s/demo"))
        XCTAssertTrue(
            body.contains("![Image](https://mmbiz.qpic.cn/mmbiz_jpg/demo/640?wx_fmt=jpeg&from=appmsg#imgIndex=1)"),
            "微信 data-src 是真实地址，实体要解码、占位 data URI 不能进正文：\(body)"
        )
        XCTAssertFalse(body.contains("data:image"), body)
    }

    func testExtractorSupportsAdditionalLazyAttributesAndLazySrcset() {
        let html = """
        <html><head><title>懒加载变体</title></head><body><article class="entry-content">
        <p><img data-lazyload="https://cdn.example.test/lazyload.jpg" alt="甲"></p>
        <p><img data-lazysrc="https://cdn.example.test/lazysrc.jpg" alt="乙"></p>
        <p><img data-original-url="https://cdn.example.test/original.jpg" alt="丙"></p>
        <p><img data-lazy-srcset="data:image/gif;base64,AAAA 1x, https://cdn.example.test/lazy-2x.jpg 2x" alt="丁"></p>
        </article></body></html>
        """
        let body = ClipExtractor.text(fromHTML: html, baseURL: URL(string: "https://example.test/post"))
        XCTAssertTrue(body.contains("![甲](https://cdn.example.test/lazyload.jpg)"), body)
        XCTAssertTrue(body.contains("![乙](https://cdn.example.test/lazysrc.jpg)"), body)
        XCTAssertTrue(body.contains("![丙](https://cdn.example.test/original.jpg)"), body)
        XCTAssertTrue(body.contains("![丁](https://cdn.example.test/lazy-2x.jpg)"), body)
        XCTAssertFalse(body.contains("data:image"), body)
    }

    func testExtractorSkipsPlaceholderSrcsetCandidateAndUsesNextRealOne() {
        let html = """
        <html><head><title>占位 srcset</title></head><body><article class="entry-content">
        <p><img srcset="data:image/gif;base64,AAAA 2x, https://cdn.example.test/real.jpg 1x" alt="戊"></p>
        </article></body></html>
        """
        let body = ClipExtractor.text(fromHTML: html, baseURL: URL(string: "https://example.test/post"))
        XCTAssertTrue(body.contains("![戊](https://cdn.example.test/real.jpg)"), body)
        XCTAssertFalse(body.contains("data:image"), body)
    }

    // MARK: - 2. 快照清洗：懒加载地址里的危险协议

    func testSanitizeDropsDangerousLazyURLAttributes() {
        let html = """
        <img src="https://example.test/ok.png" data-src="javascript:alert(1)" data-lazyload="java&#115;cript:alert(2)" data-srcset="data:text/html;base64,PHNjcmlwdD4= 1x" data-original="https://example.test/real.png" alt="图">
        """
        let clean = ClipSnapshotHTML.sanitize(html)
        XCTAssertTrue(clean.contains("https://example.test/ok.png"))
        XCTAssertTrue(clean.contains("data-original=\"https://example.test/real.png\""), "安全的懒加载地址要留给内联器")
        XCTAssertFalse(clean.lowercased().contains("script:"), "危险协议的懒加载地址不能留：\(clean)")
        XCTAssertFalse(clean.contains("data:text/html"), "危险协议的 srcset 不能留：\(clean)")
    }

    // MARK: - 3. 离线原版内联：微信占位 src + data-src

    func testInlinerReplacesWeChatPlaceholderWithLazyImageAndStripsPlaceholderClass() async {
        let realURL = "https://cdn.example.test/wechat-real.png"
        let fetcher = ClipSnapshotHTMLTests.StubFetcher([
            realURL: .init(data: pngData, mimeType: "image/png")
        ])
        let html = """
        <html><body><article>
        <p>正文。</p>
        <img class="rich_pages wxw-img js_img_placeholder wx_img_placeholder" src="data:image/svg+xml,%3Csvg%3E%3C/svg%3E" data-src="\(realURL)" data-type="png" style="width:100%">
        </article></body></html>
        """
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://mp.weixin.qq.com/s/demo"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        let expected = "src=\"data:image/png;base64,\(pngData.base64EncodedString())\""
        XCTAssertTrue(result.html.contains(expected), "div 里的微信占位 src 要换成 data-src 的真图：\(result.html)")
        XCTAssertFalse(result.html.contains("data-src="), "真图内联后不再留远程 data-src")
        XCTAssertFalse(result.html.contains("js_img_placeholder"), "已经拿到真图，不能留会把加载环画在图上占位类")
        XCTAssertFalse(result.html.contains("wx_img_placeholder"), "已经拿到真图，不能留微信加载环占位类")
        XCTAssertTrue(result.html.contains("rich_pages wxw-img"), "其它类名保留")
        XCTAssertEqual(result.inlined, 1)
        XCTAssertEqual(result.missing, [])
        XCTAssertEqual(fetcher.requested, [realURL], "只下真实地址，不去下 data: 占位")
    }

    func testInlinerPrefersLazySourceOverHTTPPlaceholder() async {
        let placeholder = "https://cdn.example.test/loading.gif"
        let real = "https://cdn.example.test/real.png"
        let fetcher = ClipSnapshotHTMLTests.StubFetcher([
            placeholder: .init(data: Data("gif-placeholder".utf8), mimeType: "image/gif"),
            real: .init(data: pngData, mimeType: "image/png")
        ])
        let html = "<html><body><img src=\"\(placeholder)\" data-src=\"\(real)\" alt=\"图\"></body></html>"
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertEqual(fetcher.requested, [real], "懒加载属性优先于占位的远程 src")
        XCTAssertTrue(result.html.contains("data:image/png;base64,"), result.html)
        XCTAssertFalse(result.html.contains(placeholder), "占位地址不能留在快照里")
        XCTAssertFalse(result.html.contains("data-src="), result.html)
    }

    func testInlinerDecodesEntitiesInLazyAttributeBeforeFetching() async {
        let decoded = "https://cdn.example.test/pic.png?wx_fmt=png&from=appmsg#imgIndex=1"
        let fetcher = ClipSnapshotHTMLTests.StubFetcher([
            decoded: .init(data: pngData, mimeType: "image/png")
        ])
        let html = """
        <html><body><img src="data:image/svg+xml,%3Csvg%3E%3C/svg%3E" data-src="https://cdn.example.test/pic.png?wx_fmt=png&amp;from=appmsg#imgIndex=1" alt="图"></body></html>
        """
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://mp.weixin.qq.com/s/demo"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertEqual(fetcher.requested, [decoded], "outerHTML 里的 &amp; 要解回 & 再下载")
        XCTAssertTrue(result.html.contains("data:image/png;base64,"), result.html)
        XCTAssertEqual(result.missing, [])
    }

    func testInlinerDegradesLazyImageWhenMissingAndKeepsOriginalAttributes() async {
        let realURL = "https://cdn.example.test/missing.png"
        let fetcher = ClipSnapshotHTMLTests.StubFetcher([:])
        let html = """
        <html><body><img class="rich_pages wxw-img js_img_placeholder" src="data:image/svg+xml,%3Csvg%3E%3C/svg%3E" data-src="\(realURL)" alt="缺图"></body></html>
        """
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertEqual(result.missing, [realURL], "拿不到要记成缺资源，界面提示可重试")
        XCTAssertEqual(result.inlined, 0)
        XCTAssertTrue(result.html.contains("data-src=\"\(realURL)\""), "失败时保留原属性（降级）")
        XCTAssertTrue(result.html.contains("alt=\"缺图\""))
        XCTAssertTrue(fetcher.requested.contains(realURL))
    }

    func testInlinerInlinesPictureSourceLazySrcset() async {
        let hero1x = "https://cdn.example.test/hero.webp"
        let hero2x = "https://cdn.example.test/hero@2x.webp"
        let fallback = "https://cdn.example.test/fallback.png"
        let fetcher = ClipSnapshotHTMLTests.StubFetcher([
            hero1x: .init(data: pngData, mimeType: "image/webp"),
            hero2x: .init(data: pngData, mimeType: "image/webp"),
            fallback: .init(data: pngData, mimeType: "image/png")
        ])
        let html = """
        <html><body><picture>
        <source data-srcset="\(hero1x) 1x, \(hero2x) 2x" type="image/webp">
        <img src="data:image/svg+xml,%3Csvg%3E%3C/svg%3E" data-src="\(fallback)" alt="主图">
        </picture></body></html>
        """
        let result = await ClipSnapshotInliner.inline(
            html: html,
            baseURL: URL(string: "https://example.test/page"),
            downloadImages: true,
            preserveFonts: false,
            fetcher: fetcher
        )
        XCTAssertTrue(fetcher.requested.contains(hero2x), "picture/source 的 data-srcset 也要内联，且取高权重")
        XCTAssertTrue(fetcher.requested.contains(fallback), "img 的 data-src 也要内联")
        XCTAssertFalse(result.html.contains("data-srcset="), result.html)
        XCTAssertFalse(result.html.contains("data-src="), result.html)
        XCTAssertEqual(result.missing, [])
        XCTAssertEqual(result.inlined, 2)
    }

    // MARK: - 4. 附件本地化

    /// 本机回环网页：微信形态的占位 `src` 与 `data-src`，走真实 WKWebView 渲染、序列化、清洗与内联。
    func testCaptureInlinesWeChatStyleLazyPlaceholderIntoOfflineSnapshot() async throws {
        let page = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>微信懒加载</title></head><body><article>
        <h1>微信图文</h1><p>正文段落。</p>
        <img class="rich_pages wxw-img js_img_placeholder wx_img_placeholder" src="data:image/svg+xml,%3Csvg%3E%3C/svg%3E" data-src="/real.png" alt="示意图">
        </article></body></html>
        """
        let server = try await startServer([
            "/lazy": .html(page),
            "/real.png": .bytes(pngData, contentType: "image/png")
        ])

        let outcome = try await ClipWebCapture.capture(
            url: server.url("/lazy"), timeout: 15, downloadImages: true, preserveFonts: false
        )
        let realURL = server.url("/real.png").absoluteString
        XCTAssertTrue(
            outcome.renderedHTML.contains("data-src=\"\(realURL)\""),
            "序列化时懒加载地址也要绝对化：\(outcome.renderedHTML)"
        )
        let extracted = ClipExtractor.extract(html: outcome.renderedHTML, baseURL: outcome.finalURL)
        XCTAssertTrue(extracted.body.contains("![示意图](\(realURL))"), extracted.body)

        XCTAssertTrue(outcome.snapshotHTML.contains("data:image/png;base64,"), "离线快照把 data-src 的内联成 data: 图片")
        XCTAssertFalse(outcome.snapshotHTML.contains("data-src="), "内联成功不再留远程 data-src")
        XCTAssertFalse(outcome.snapshotHTML.contains("js_img_placeholder"), "不留给占位样式继续画加载环")
        XCTAssertFalse(outcome.snapshotHTML.contains("wx_img_placeholder"))
        XCTAssertEqual(outcome.missingResources, [])
    }

    func testLocalizeWeChatLazyImageBodyWithFragmentAndEmptyAlt() async throws {
        let fetcher = Issue115ImageFetcher()
        fetcher.responses[imageURL] = .image(data: pngData, contentType: "image/png")
        let body = "第一段。\n\n![](\(imageURL))\n\n第二段。"
        XCTAssertTrue(ClipAttachments.hasRemoteImages(body))

        let result = await ClipAttachments.localize(
            body: body, noteID: "nIssue115", vaultURL: vault.url, fetcher: fetcher
        )
        let expected = localPath(imageURL, noteID: "nIssue115")
        XCTAssertEqual(result.body, "第一段。\n\n![](\(expected))\n\n第二段。")
        XCTAssertEqual(result.downloaded, 1)
        XCTAssertEqual(result.createdFiles, [expected])
        XCTAssertFalse(ClipAttachments.hasRemoteImages(result.body))
        XCTAssertEqual(
            try Data(contentsOf: vault.url.appendingPathComponent(expected)),
            pngData
        )
    }

    func testLocalizeReusesExistingFileAndReportsNoNewCreatedFiles() async {
        let fetcher = Issue115ImageFetcher()
        fetcher.responses[imageURL] = .image(data: pngData, contentType: "image/png")
        let body = "![](\(imageURL))"

        let first = await ClipAttachments.localize(
            body: body, noteID: "nIssue115Reuse", vaultURL: vault.url, fetcher: fetcher
        )
        let second = await ClipAttachments.localize(
            body: body, noteID: "nIssue115Reuse", vaultURL: vault.url, fetcher: fetcher
        )
        XCTAssertEqual(first.createdFiles.count, 1)
        XCTAssertEqual(second.createdFiles, [], "已存在的文件不算本次新建，删笔记清理时不能误删旧附件")
        XCTAssertEqual(second.reused, 1)
        XCTAssertEqual(second.body, first.body)
        XCTAssertEqual(fetcher.requested, [imageURL], "文件已有就不再下载")
    }

    // MARK: - 5. 已有剪藏手动补抓

    func testRefreshBackfillsBodyImagesAndKeepsUserTextAndAnnotations() async throws {
        let body = "第一段。\n\n![图](\(imageURL))\n\n第二段带批注的文字。"
        let clip = try makeClip(body: body)
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        let range = (body as NSString).range(of: "第二段带批注的文字")
        let anchor = try XCTUnwrap(AnnotationAnchor.capture(
            in: body, range: range, sourceId: clip.id, sourceTitle: clip.title
        ))
        _ = try repo.createAnnotation(anchor: anchor, body: "这条批注不能丢。")

        let render = Issue115RenderStub()
        render.result = .success(captured(snapshot: "<html>新原版</html>"))
        let fetcher = Issue115ImageFetcher()
        fetcher.responses[imageURL] = .image(data: pngData, contentType: "image/png")
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        let started = await app.refreshClipSnapshot(id: clip.id)
        XCTAssertTrue(started)

        let updated = try XCTUnwrap(try repo.clip(id: clip.id))
        let path = localPath(imageURL, noteID: clip.id)
        XCTAssertEqual(
            updated.body,
            "第一段。\n\n![图](\(path))\n\n第二段带批注的文字。",
            "只换机器生成的图片地址，用户文字一字不改"
        )
        XCTAssertEqual(fetcher.requested, [imageURL])
        XCTAssertEqual(try Data(contentsOf: vault.url.appendingPathComponent(path)), pngData)
        XCTAssertEqual(snapshotText(clip.id), "<html>新原版</html>")

        let state = app.clipSnapshotRefresh(for: clip.id)
        XCTAssertEqual(state.completedRevision, 1)
        XCTAssertEqual(state.localizedImages, 1)
        XCTAssertEqual(state.skippedImages, 0)
        XCTAssertNil(state.failure)
        XCTAssertNil(state.warning)

        let annotations = try repo.annotations(forSource: clip.id)
        XCTAssertEqual(annotations.count, 1, "补抓图片不能删批注")
        XCTAssertEqual(annotations.first?.body, "这条批注不能丢。")
        let updatedAnchor = try XCTUnwrap(annotations.first?.annotationAnchor)
        XCTAssertEqual(updatedAnchor.quote, "第二段带批注的文字")
        XCTAssertEqual(
            updatedAnchor.placement(in: updated.body),
            .located((updated.body as NSString).range(of: "第二段带批注的文字")),
            "图片地址变短后批注仍要定位到同一句引文"
        )
    }

    func testFailedRefreshKeepsOldSnapshotAndRemoteBodyThenRetrySucceeds() async throws {
        let body = "正文第一段。\n\n![图](\(imageURL))"
        let clip = try makeClip(body: body)
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        let before = try XCTUnwrap(try repo.clip(id: clip.id))

        let render = Issue115RenderStub()
        render.result = .failure(ClipWebCaptureError.http(403))
        let fetcher = Issue115ImageFetcher()
        fetcher.responses[imageURL] = .image(data: pngData, contentType: "image/png")
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        _ = await app.refreshClipSnapshot(id: clip.id)
        XCTAssertEqual(snapshotText(clip.id), "<html>旧原版</html>", "失败保留旧快照")
        let unchanged = try XCTUnwrap(try repo.clip(id: clip.id))
        XCTAssertEqual(unchanged.body, before.body, "渲染失败不动正文")
        XCTAssertEqual(unchanged.updatedAt, before.updatedAt)
        XCTAssertTrue(fetcher.requested.isEmpty, "渲染失败不去下图片")
        let failedState = app.clipSnapshotRefresh(for: clip.id)
        XCTAssertEqual(failedState.failure, ClipWebCaptureError.http(403).errorDescription)
        XCTAssertEqual(failedState.completedRevision, 0)
        XCTAssertEqual(failedState.localizedImages, 0)
        XCTAssertFalse(failedState.isRunning)

        // 同一点击重试：渲染成功就要把快照和图片都补上。
        render.result = .success(captured(snapshot: "<html>新原版</html>"))
        _ = await app.refreshClipSnapshot(id: clip.id)
        XCTAssertEqual(snapshotText(clip.id), "<html>新原版</html>")
        let retried = try XCTUnwrap(try repo.clip(id: clip.id))
        XCTAssertTrue(retried.body.contains(localPath(imageURL, noteID: clip.id)), retried.body)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).completedRevision, 1)
        XCTAssertNil(app.clipSnapshotRefresh(for: clip.id).failure)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).localizedImages, 1)
    }

    func testRefreshSkipsBodyWriteWhileEditingAndPreservesDraft() async throws {
        let body = "正文第一段。\n\n![图](\(imageURL))\n\n原文第二段。"
        let clip = try makeClip(body: body)
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        app.select(clip.id)
        app.beginClipBodyEdit()
        let draft = body + "\n\n用户正在编辑的新文字。"
        app.clipDraftBody = draft

        let render = Issue115RenderStub()
        render.result = .success(captured(snapshot: "<html>新原版</html>"))
        let fetcher = Issue115ImageFetcher()
        fetcher.responses[imageURL] = .image(data: pngData, contentType: "image/png")
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        _ = await app.refreshClipSnapshot(id: clip.id)
        XCTAssertEqual(snapshotText(clip.id), "<html>新原版</html>", "快照照常更新")
        XCTAssertEqual(try repo.clip(id: clip.id)?.body, body, "编辑中不往库里写正文，草稿不被冲掉")
        XCTAssertEqual(app.clipDraftBody, draft, "编辑中的草稿一字不动")
        XCTAssertTrue(fetcher.requested.isEmpty, "编辑中先不下图，结束编辑后走保存链路")
        let state = app.clipSnapshotRefresh(for: clip.id)
        XCTAssertEqual(state.completedRevision, 1)
        XCTAssertEqual(state.localizedImages, 0)
        XCTAssertTrue(state.warning?.contains("正在编辑") == true, state.warning ?? "")
        XCTAssertEqual(state.warning?.contains("再补抓一次") == true, true)

        // 结束编辑：真实保存链路把草稿存下来并把远程图片落本地，用户新写的文字要保留。
        app.endClipBodyEdit()
        await waitUntil("结束编辑落库") {
            (try? repo.clip(id: clip.id)?.body.contains("用户正在编辑的新文字")) == true
        }
        let saved = try XCTUnwrap(try repo.clip(id: clip.id)?.body)
        XCTAssertTrue(saved.contains("用户正在编辑的新文字。"), saved)
        XCTAssertTrue(saved.contains(localPath(imageURL, noteID: clip.id)), saved)
        XCTAssertFalse(saved.contains(imageURL), saved)
    }

    func testRefreshRespectsDownloadImagesOff() async throws {
        var settings = app.clipSettings
        settings.downloadImages = false
        app.clipSettings = settings

        let body = "正文。\n\n![图](\(imageURL))"
        let clip = try makeClip(body: body)
        let before = try XCTUnwrap(try repo.clip(id: clip.id))
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)

        let render = Issue115RenderStub()
        render.result = .success(captured(snapshot: "<html>新原版</html>"))
        let fetcher = Issue115ImageFetcher()
        fetcher.responses[imageURL] = .image(data: pngData, contentType: "image/png")
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        _ = await app.refreshClipSnapshot(id: clip.id)
        XCTAssertEqual(render.settings.last?.downloadImages, false, "尊重设置传给渲染，快照也不内联图片")
        XCTAssertTrue(fetcher.requested.isEmpty, "关闭下载文章图片时手动补抓也不偷偷下")
        let after = try XCTUnwrap(try repo.clip(id: clip.id))
        XCTAssertEqual(after.body, before.body)
        XCTAssertEqual(after.updatedAt, before.updatedAt)
        XCTAssertEqual(snapshotText(clip.id), "<html>新原版</html>")
        let state = app.clipSnapshotRefresh(for: clip.id)
        XCTAssertEqual(state.completedRevision, 1)
        XCTAssertEqual(state.localizedImages, 0)
        XCTAssertTrue(state.warning?.contains("下载文章图片") == true, state.warning ?? "")
    }

    func testRefreshPartialImageFailureWarnsAndRetryCompletes() async throws {
        let body = "正文。\n\n![一](\(imageURL))\n\n![二](\(secondURL))"
        let clip = try makeClip(body: body)
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)

        let render = Issue115RenderStub()
        render.result = .success(captured(snapshot: "<html>新原版</html>"))
        let fetcher = Issue115ImageFetcher()
        fetcher.responses[imageURL] = .image(data: pngData, contentType: "image/png")
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        _ = await app.refreshClipSnapshot(id: clip.id)
        let partial = try XCTUnwrap(try repo.clip(id: clip.id)?.body)
        XCTAssertTrue(partial.contains(localPath(imageURL, noteID: clip.id)), partial)
        XCTAssertTrue(partial.contains(secondURL), "失败的那张保留远程地址：\(partial)")
        let partialState = app.clipSnapshotRefresh(for: clip.id)
        XCTAssertEqual(partialState.localizedImages, 1)
        XCTAssertEqual(partialState.skippedImages, 1)
        XCTAssertEqual(partialState.completedRevision, 1)
        XCTAssertTrue(partialState.warning?.contains("1 张图片没能存到本地") == true, partialState.warning ?? "")
        XCTAssertTrue(partialState.warning?.contains("再补抓一次") == true, partialState.warning ?? "")

        // 再补抓一次：已本地化的那张复用，失败的那张这次成功。
        fetcher.responses[secondURL] = .image(data: pngData, contentType: "image/png")
        _ = await app.refreshClipSnapshot(id: clip.id)
        let complete = try XCTUnwrap(try repo.clip(id: clip.id)?.body)
        XCTAssertTrue(complete.contains(localPath(imageURL, noteID: clip.id)), complete)
        XCTAssertTrue(complete.contains(localPath(secondURL, noteID: clip.id)), complete)
        XCTAssertFalse(complete.contains(secondURL), complete)
        XCTAssertFalse(complete.contains(imageURL), complete)
        let done = app.clipSnapshotRefresh(for: clip.id)
        XCTAssertEqual(done.completedRevision, 2)
        XCTAssertEqual(done.localizedImages, 1)
        XCTAssertEqual(done.skippedImages, 0)
        XCTAssertNil(done.warning)
    }

    func testRefreshUsesLatestBodyWhenChangedDuringRender() async throws {
        let oldBody = "旧文字。\n\n![旧图](\(imageURL))"
        let newBody = "新文字。\n\n![新图](\(secondURL))"
        let clip = try makeClip(body: oldBody)
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)

        let render = Issue115RenderStub()
        render.result = .success(captured(snapshot: "<html>新原版</html>"))
        render.holdsNextCall = true
        let fetcher = Issue115ImageFetcher()
        fetcher.responses[imageURL] = .image(data: pngData, contentType: "image/png")
        fetcher.responses[secondURL] = .image(data: pngData, contentType: "image/png")
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        let task = Task { await app.refreshClipSnapshot(id: clip.id) }
        await waitUntil("进入渲染") { render.isHolding }
        // 渲染期间正文被别的入口改了（同步 / 手动保存）：新文字不能被旧正文覆盖。
        _ = try repo.updateClipBody(id: clip.id, body: newBody)
        render.release()
        _ = await task.value

        let updated = try XCTUnwrap(try repo.clip(id: clip.id)?.body)
        XCTAssertEqual(
            updated,
            "新文字。\n\n![新图](\(localPath(secondURL, noteID: clip.id)))",
            "按提交时的最新正文补抓，不能拿渲染前的旧正文盖掉用户的新文字"
        )
        XCTAssertEqual(fetcher.requested, [secondURL], "旧正文里的图片地址已经不在正文里，不必下")
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).localizedImages, 1)
        XCTAssertNil(app.clipSnapshotRefresh(for: clip.id).warning)
    }

    func testDeletingDuringBodyImageFetchLeavesNoOrphanImagesOrSnapshot() async throws {
        let body = "正文。\n\n![图](\(imageURL))"
        let clip = try makeClip(body: body)
        let render = Issue115RenderStub()
        render.result = .success(captured(snapshot: "<html>不该落盘</html>"))
        let fetcher = Issue115GatedImageFetcher(data: pngData)
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        let task = Task { await app.refreshClipSnapshot(id: clip.id) }
        await waitUntil("进入图片下载") { fetcher.entered }
        app.deleteClip(id: clip.id)
        XCTAssertNil(try repo.clip(id: clip.id))
        fetcher.release()
        _ = await task.value

        let dir = ClipAttachments.directory(noteID: clip.id, vaultURL: repo.vaultURL)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: dir.appendingPathComponent(ClipSnapshotStore.fileName).path),
            "删掉的笔记不许留下新快照"
        )
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertTrue(files.isEmpty, "本次新落的图片要清掉，不留孤儿：\(files)")
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).completedRevision, 0)
        XCTAssertNil(app.clipSnapshotRefresh(for: clip.id).failure)
    }

    func testDuplicateRefreshDuringImageFetchIsIgnored() async throws {
        let body = "正文。\n\n![图](\(imageURL))"
        let clip = try makeClip(body: body)
        let render = Issue115RenderStub()
        render.result = .success(captured(snapshot: "<html>新原版</html>"))
        let fetcher = Issue115GatedImageFetcher(data: pngData)
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        let first = Task { await app.refreshClipSnapshot(id: clip.id) }
        await waitUntil("进入图片下载") { fetcher.entered }
        let second = await app.refreshClipSnapshot(id: clip.id)
        XCTAssertFalse(second, "图片下载阶段仍算进行中，重复点击不启动第二次")
        XCTAssertEqual(render.calls.count, 1)
        fetcher.release()
        let started = await first.value
        XCTAssertTrue(started)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).completedRevision, 1)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).localizedImages, 1)
    }

    func testRefreshLeavesBodyUntouchedWhenOnlyLocalImages() async throws {
        let path = localPath(imageURL, noteID: "nLocalOnly")
        let body = "正文。\n\n![图](\(path))"
        let clip = try makeClip(body: body)
        let before = try XCTUnwrap(try repo.clip(id: clip.id))
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        let render = Issue115RenderStub()
        render.result = .success(captured(snapshot: "<html>新原版</html>"))
        let fetcher = Issue115ImageFetcher()
        app.clipWebRender = render.render
        app.clipImageFetcher = fetcher

        _ = await app.refreshClipSnapshot(id: clip.id)
        let after = try XCTUnwrap(try repo.clip(id: clip.id))
        XCTAssertEqual(after.body, before.body)
        XCTAssertEqual(after.updatedAt, before.updatedAt, "正文没变不写库、不改 updatedAt")
        XCTAssertTrue(fetcher.requested.isEmpty)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).completedRevision, 1)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).localizedImages, 0)
        XCTAssertNil(app.clipSnapshotRefresh(for: clip.id).warning)
    }

    // MARK: - 6. 状态文案

    func testRefreshStatusTextMentionsLocalizedImagesOnlyWhenPresent() {
        var state = ClipSnapshotRefresh()
        state.completedRevision = 1
        XCTAssertEqual(ClipSnapshotRefreshText.status(state, hasSnapshot: true)?.text, "原版快照已更新。")

        state.localizedImages = 2
        let withImages = ClipSnapshotRefreshText.status(state, hasSnapshot: true)
        XCTAssertEqual(withImages?.text, "原版快照已更新，正文有 2 张图片已存到本地。")
        XCTAssertFalse(withImages?.isWarning ?? true)

        state.warning = "正文有 1 张图片没能存到本地，再补抓一次可重试。"
        let warning = ClipSnapshotRefreshText.status(state, hasSnapshot: true)
        XCTAssertEqual(warning?.text, state.warning)
        XCTAssertTrue(warning?.isWarning ?? false)
    }

    // MARK: - 7. 取证夹具

    func testFixtureSeedsLegacyClipAndBackfillsThroughRealPath() async throws {
        let clip = try XCTUnwrap(ClipImageBackfillFixture.seedForCapture(app))
        let seeded = try XCTUnwrap(try repo.clip(id: clip.id))
        XCTAssertEqual(seeded.body, ClipImageBackfillFixture.body, "夹具初始正文保留远程图片地址")
        let legacy = try XCTUnwrap(snapshotText(clip.id))
        XCTAssertTrue(legacy.contains("data-src="), "旧快照是占位 + 远程 data-src")
        XCTAssertTrue(legacy.contains("js_img_placeholder"))

        let started = await ClipImageBackfillFixture.backfill(app)
        XCTAssertTrue(started)
        let updated = try XCTUnwrap(try repo.clip(id: clip.id))
        XCTAssertFalse(updated.body.contains(ClipImageBackfillFixture.imageURL), "补抓后正文不再留远程图片地址")
        XCTAssertTrue(updated.body.contains("图片下方正文与批注锚点保持不变。"), "用户文字保留")
        let snapshot = try XCTUnwrap(snapshotText(clip.id))
        XCTAssertTrue(snapshot.contains("data:image/png;base64,"), "新快照内联真图")
        XCTAssertFalse(snapshot.contains("data-src="), "新快照不留 lazy 属性")
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).localizedImages, 1)
        XCTAssertNil(app.clipSnapshotRefresh(for: clip.id).warning)
    }
}

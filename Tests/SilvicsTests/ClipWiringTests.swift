import XCTest
@testable import Silvics

/// 剪藏接入层（issue #119）：抓取编排、保存开关、补抓原版、阅读档位与冲突解决路径的排除口径。
///
/// 全部零外网：网页用桩（`ClipPageFetch` 的两个通道注入），资源用假 HTTP，
/// 只有「真实渲染到保存」一条用例打本机回环 `LocalHTTPServer`。
@MainActor
final class ClipWiringTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!

    private let pageHTML = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><title>静态页</title></head>
    <body><article><h1>静态标题</h1><p>静态正文段落，足够长到能被抽取出来作为正文使用。</p></article></body></html>
    """

    override func setUpWithError() throws {
        vault = TempVault("clip-wiring")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        app = AppState(repo: repo)
    }

    override func tearDown() {
        app = nil
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 工具

    /// 等一个条件成立。保存与补抓都是异步任务，不能假设同步完成。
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

    /// 假渲染通道：不建 `WKWebView`、不联网。记调用次数。
    private final class RenderStub {
        var calls: [URL] = []
        var settings: [ClipSettings] = []
        var result: Result<ClipWebCaptureResult, Error> = .failure(ClipWebCaptureError.timedOut)
        /// 置 true 时下次渲染挂起，等 `release()`。用来测「进行中重复点不启动第二次」与「运行中删笔记」。
        var holdsNextCall = false
        private var gate: CheckedContinuation<Void, Never>?
        /// 渲染已经进入挂起。
        var isHolding: Bool { gate != nil }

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

        /// 放行挂起的那一次渲染（没挂起就什么都不做）。
        func release() {
            gate?.resume()
            gate = nil
        }
    }

    /// 假静态抓取通道。记请求过的地址。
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
        snapshot: String,
        missing: [String] = []
    ) -> ClipWebCaptureResult {
        ClipWebCaptureResult(
            renderedHTML: rendered,
            finalURL: URL(string: url)!,
            snapshotHTML: snapshot,
            inlinedResources: 0,
            missingResources: missing
        )
    }

    private func makeClip(
        title: String = "稀疏重复优于集中突击",
        body: String = "剪藏正文。",
        url: String? = "https://example.com/article"
    ) throws -> Note {
        try repo.createClip(ClipDraft(
            url: url ?? "",
            title: title,
            sourceTitle: title,
            site: "少数派",
            body: body,
            tags: ["记忆"],
            aiState: .done
        ))
    }

    private func snapshotText(_ id: String) -> String? {
        try? ClipSnapshotStore.load(noteID: id, vaultURL: repo.vaultURL)
    }

    // MARK: - 1. 抓取编排：渲染优先，失败退静态

    func testRenderedPageUsesRenderedHTMLAndKeepsSnapshot() async throws {
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/final",
            rendered: "<html><body><article><p>渲染后的正文段落，比静态那份更新。</p></article></body></html>",
            snapshot: "<!DOCTYPE html><html><body><p>快照标记</p></body></html>"
        ))
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: "https://example.com/article")!, html: pageHTML))

        let outcome = try await ClipPageFetch.load(
            raw: "https://example.com/article",
            settings: ClipSettings(),
            render: render.render,
            fetch: fetch.fetch
        )

        XCTAssertTrue(outcome.rendered)
        XCTAssertTrue(outcome.ingest.draft.body.contains("渲染后的正文段落"), "正文来自渲染后的 DOM")
        XCTAssertEqual(outcome.snapshotHTML, "<!DOCTYPE html><html><body><p>快照标记</p></body></html>")
        XCTAssertEqual(outcome.ingest.draft.url, "https://example.com/final", "URL 用重定向后的最终地址")
        XCTAssertEqual(render.calls.map(\.absoluteString), ["https://example.com/article"])
        XCTAssertTrue(fetch.calls.isEmpty, "渲染成功就不再静态抓一次")
    }

    func testRenderPassesDownloadImagesAndFontsFromSettings() async throws {
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/a",
            rendered: "<html><body><article><p>正文段落。</p></article></body></html>",
            snapshot: "<html><body>snap</body></html>"
        ))
        var settings = ClipSettings()
        settings.downloadImages = false
        settings.preserveFonts = true
        settings.fetchTimeout = 30

        _ = try await ClipPageFetch.load(
            raw: "https://example.com/a",
            settings: settings,
            render: render.render,
            fetch: StaticStub().fetch
        )

        let passed = try XCTUnwrap(render.settings.first)
        XCTAssertFalse(passed.downloadImages, "下载图片的设置要传到渲染")
        XCTAssertTrue(passed.preserveFonts)
        XCTAssertEqual(passed.fetchTimeout, 30)
    }

    func testRenderFailureFallsBackToStaticAndTellsUserSnapshotIsMissing() async throws {
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.timedOut)
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: "https://example.com/a")!, html: pageHTML))

        let outcome = try await ClipPageFetch.load(
            raw: "https://example.com/a",
            settings: ClipSettings(),
            render: render.render,
            fetch: fetch.fetch
        )

        XCTAssertFalse(outcome.rendered)
        XCTAssertNil(outcome.snapshotHTML, "退静态后没有原版快照")
        XCTAssertTrue(outcome.ingest.draft.body.contains("静态正文段落"), "正文仍来自静态 HTML 抽取")
        XCTAssertEqual(fetch.calls.count, 1, "渲染失败后静态抓一次")
        let warning = try XCTUnwrap(outcome.warnings.first)
        XCTAssertTrue(warning.contains("原版快照"), "要明确告知原版未保存：\(warning)")
        XCTAssertTrue(warning.contains("补抓原版"), "给出下一步：\(warning)")
        XCTAssertTrue(warning.contains(ClipWebCaptureError.timedOut.errorDescription ?? "超时"), "带上原因")
    }

    func testRenderEmptyBodyFallsBackToStaticWithoutClaimingSnapshot() async throws {
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/pdf-like",
            rendered: "<html><body><p>   </p></body></html>",
            snapshot: "<html><body>snap</body></html>"
        ))
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(url: URL(string: "https://example.com/pdf-like")!, html: pageHTML))

        let outcome = try await ClipPageFetch.load(
            raw: "https://example.com/pdf-like",
            settings: ClipSettings(),
            render: render.render,
            fetch: fetch.fetch
        )

        XCTAssertFalse(outcome.rendered)
        XCTAssertNil(outcome.snapshotHTML)
        XCTAssertTrue(outcome.ingest.draft.body.contains("静态正文段落"))
        XCTAssertFalse(outcome.warnings.isEmpty)
    }

    func testMissingResourcesProduceWarningButDoNotBlockSave() async throws {
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/a",
            rendered: "<html><body><article><p>正文段落，带一两张图。</p></article></body></html>",
            snapshot: "<html><body>snap</body></html>",
            missing: ["https://example.com/1.png", "https://example.com/2.png"]
        ))

        let outcome = try await ClipPageFetch.load(
            raw: "https://example.com/a",
            settings: ClipSettings(),
            render: render.render,
            fetch: StaticStub().fetch
        )

        XCTAssertTrue(outcome.rendered)
        XCTAssertEqual(outcome.snapshotHTML, "<html><body>snap</body></html>")
        let warning = try XCTUnwrap(outcome.warnings.first)
        XCTAssertTrue(warning.contains("2 个资源"), "说明缺几个资源：\(warning)")
        XCTAssertTrue(warning.contains("原版快照"), "说明影响的是原版快照：\(warning)")
    }

    func testPDFLinkDoesNotRenderAndHasNoSnapshot() async throws {
        let render = RenderStub()
        let fetch = StaticStub()
        fetch.result = .success(ClipPage(
            url: URL(string: "https://example.com/paper.pdf")!,
            pdf: Data("%PDF-1.4".utf8)
        ))

        do {
            _ = try await ClipPageFetch.load(
                raw: "https://example.com/paper.pdf",
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("假 PDF 没有文字层，应抛错")
        } catch let error as ClipPDFImport.PDFError {
            guard case .unreadable = error else {
                return XCTFail("应报 PDF 打不开，实际 \(error)")
            }
        }

        XCTAssertTrue(render.calls.isEmpty, "直链 PDF 不走浏览器渲染")
        XCTAssertEqual(fetch.calls.count, 1)
    }

    func testStaticFailurePropagatesOriginalError() async throws {
        let render = RenderStub()
        let fetch = StaticStub()
        fetch.result = .failure(.http(403))

        do {
            _ = try await ClipPageFetch.load(
                raw: "https://example.com/a",
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("静态抓取失败要抛错")
        } catch let error as ClipFetchError {
            XCTAssertEqual(error, .http(403), "保留原来的错误文案与类型")
        }
    }

    func testBadSchemeIsRejectedBeforeAnyFetch() async {
        let render = RenderStub()
        let fetch = StaticStub()
        do {
            _ = try await ClipPageFetch.load(
                raw: "file:///etc/hosts",
                settings: ClipSettings(),
                render: render.render,
                fetch: fetch.fetch
            )
            XCTFail("非 http(s) 应被拒")
        } catch let error as ClipFetchError {
            guard case .blockedScheme = error else { return XCTFail("应报 blockedScheme：\(error)") }
        } catch {
            XCTFail("意外错误：\(error)")
        }
        XCTAssertTrue(render.calls.isEmpty)
        XCTAssertTrue(fetch.calls.isEmpty)
    }

    // MARK: - 2. 保存：快照开关、失败保正文、图片开关

    func testSaveWritesSnapshotWhenEnabledAndPassesStorageRoundTrip() async throws {
        var draft = ClipDraft(url: "https://example.com/snap", title: "带原版的剪藏", body: "正文段落。")
        draft.snapshotHTML = "<!DOCTYPE html><html><body><p>原版内容</p></body></html>"

        let note = try await app.saveClip(draft)

        XCTAssertEqual(snapshotText(note.id), draft.snapshotHTML, "快照按最终 note.id 落在 attachments/<id>/original.html")
        XCTAssertEqual(try repo.clip(id: note.id)?.body, "正文段落。", "正文不含快照")
    }

    func testSaveSkipsSnapshotWhenSettingDisabled() async throws {
        var settings = ClipSettings()
        settings.saveSnapshots = false
        let app = AppState(repo: repo, clipSettings: settings)
        var draft = ClipDraft(url: "https://example.com/nosnap", title: "不存原版", body: "正文段落。")
        draft.snapshotHTML = "<!DOCTYPE html><html><body><p>原版</p></body></html>"

        let note = try await app.saveClip(draft)

        XCTAssertNil(snapshotText(note.id), "关掉保存原版快照时不写文件")
        XCTAssertTrue(try repo.clip(id: note.id) != nil, "笔记照常存下")
    }

    func testSaveWithoutSnapshotNeverFabricatesOne() async throws {
        let note = try await app.saveClip(ClipDraft(url: "https://example.com/none", title: "没原版", body: "正文。"))
        XCTAssertNil(snapshotText(note.id), "没有快照就不写，粘贴与文件不伪造网页快照")
    }

    func testSnapshotWriteFailureKeepsNoteAndGivesActionableWarning() async throws {
        // 把 attachments 目录占成一个普通文件：快照的 createDirectory 必然失败。
        let blocker = vault.url.appendingPathComponent(ClipAttachments.dirName)
        try Data("x".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }

        var draft = ClipDraft(url: "https://example.com/blocked", title: "快照落盘失败", body: "正文段落还在。")
        draft.snapshotHTML = "<!DOCTYPE html><html><body><p>原版</p></body></html>"

        let note = try await app.saveClip(draft)

        XCTAssertEqual(try repo.clip(id: note.id)?.body, "正文段落还在。", "正文照常落库")
        XCTAssertNil(snapshotText(note.id))
        let message = try XCTUnwrap(app.statusMessage)
        XCTAssertEqual(app.statusLevel, .warning, "不能报成纯成功")
        XCTAssertTrue(message.contains("已保存剪藏"), message)
        XCTAssertTrue(message.contains("原版快照没保存下来"), message)
        XCTAssertTrue(message.contains("补抓原版"), "给出可操作的下一步：\(message)")
    }

    func testDownloadImagesOffLeavesRemoteImagesInBodyAndNoAttachments() async throws {
        let fetcher = StubImageFetcher()
        let imageURL = "https://example.com/pic.png"
        fetcher.responses[imageURL] = .image(data: Data([0x89, 0x50, 0x4E, 0x47]), contentType: "image/png")
        var settings = ClipSettings()
        settings.downloadImages = false
        let app = AppState(repo: repo, clipSettings: settings)
        app.clipImageFetcher = fetcher

        let body = "开头。\n\n![图](\(imageURL))\n\n结尾。"
        var draft = ClipDraft(url: "https://example.com/img-off", title: "不下载图片", body: body)
        draft.snapshotHTML = "<html><body><img src=\"\(imageURL)\"></body></html>"

        let note = try await app.saveClip(draft)

        XCTAssertEqual(try repo.clip(id: note.id)?.body, body, "正文里的远程图片地址原样保留")
        XCTAssertTrue(fetcher.requested.isEmpty, "关掉下载图片后不发任何图片请求")
        let dir = ClipAttachments.directory(noteID: note.id, vaultURL: repo.vaultURL)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertEqual(left, [ClipSnapshotStore.fileName], "附件目录里只有原版快照，没有图片：\(left)")
        XCTAssertEqual(snapshotText(note.id), draft.snapshotHTML, "快照照常保存")
    }

    func testDownloadImagesOffPassesFalseToRenderSoSnapshotDoesNotInlineImages() async throws {
        var settings = ClipSettings()
        settings.downloadImages = false
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/a",
            rendered: "<html><body><article><p>正文段落。</p></article></body></html>",
            snapshot: "<html><body>snap</body></html>"
        ))

        _ = try await ClipPageFetch.load(
            raw: "https://example.com/a",
            settings: settings,
            render: render.render,
            fetch: StaticStub().fetch
        )

        XCTAssertEqual(render.settings.first?.downloadImages, false, "快照不内联图片")
    }

    func testDownloadImagesOnLocalizesAndWarnsWhenSomeFail() async throws {
        let fetcher = StubImageFetcher()
        let ok = "https://example.com/ok.png"
        let bad = "https://example.com/bad.png"
        fetcher.responses[ok] = .image(data: Data([0x89, 0x50, 0x4E, 0x47]), contentType: "image/png")
        fetcher.responses[bad] = .failed("HTTP 404")
        app.clipImageFetcher = fetcher

        let note = try await app.saveClip(ClipDraft(
            url: "https://example.com/img-on",
            title: "下载图片",
            body: "![一](\(ok))\n![二](\(bad))"
        ))

        let body = try XCTUnwrap(try repo.clip(id: note.id)?.body)
        XCTAssertTrue(body.contains("attachments/\(note.id)/"), "成功的图片落到本地")
        XCTAssertTrue(body.contains(bad), "失败的那张保留原地址")
        XCTAssertEqual(app.statusLevel, .warning)
        XCTAssertTrue(app.statusMessage?.contains("1 张图片没能存到本地") == true, app.statusMessage ?? "")
    }

    func testSaveFailureStillCleansOrphanAttachmentDirectory() async throws {
        let fetcher = StubImageFetcher()
        let imageURL = "https://example.com/pic.png"
        fetcher.responses[imageURL] = .image(data: Data([0x89, 0x50, 0x4E, 0x47]), contentType: "image/png")
        app.clipImageFetcher = fetcher

        // 同一个地址先存一篇：第二次必因地址重复落库失败。
        var first = ClipDraft(url: "https://example.com/dup", title: "先存的那篇", body: "正文。")
        _ = try await app.saveClip(first)
        first.title = "重复地址那篇"
        first.body = "![图](\(imageURL))"

        do {
            _ = try await app.saveClip(first)
            XCTFail("地址重复要失败")
        } catch let error as ClipError {
            guard case .duplicateURL = error else { return XCTFail("应是 duplicateURL：\(error)") }
        }

        let dir = vault.url.appendingPathComponent(ClipAttachments.dirName, isDirectory: true)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertTrue(left.isEmpty, "落库失败要把刚下好的图删掉，不留孤儿目录：\(left)")
    }

    // MARK: - 3. 补抓原版

    func testRefreshReplacesSnapshotOnlyAndLeavesNoteUntouched() async throws {
        let clip = try makeClip(body: "原正文，不能改。")
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        let before = try XCTUnwrap(try repo.clip(id: clip.id))

        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/article",
            rendered: "<html><body>渲染正文不写回去</body></html>",
            snapshot: "<html>新原版</html>"
        ))
        app.clipWebRender = render.render

        let started = await app.refreshClipSnapshot(id: clip.id)
        XCTAssertTrue(started)
        let after = try XCTUnwrap(try repo.clip(id: clip.id))

        XCTAssertEqual(snapshotText(clip.id), "<html>新原版</html>")
        XCTAssertEqual(after.body, before.body, "正文一个字节不改")
        XCTAssertEqual(after.title, before.title)
        XCTAssertEqual(after.metaFields[ClipFields.summary], before.metaFields[ClipFields.summary])
        XCTAssertEqual(after.metaFields[ClipFields.status], before.metaFields[ClipFields.status])
        XCTAssertEqual(after.updatedAt, before.updatedAt, "不改 updatedAt")
        XCTAssertEqual(after.bodyHash, before.bodyHash)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).completedRevision, 1)
        XCTAssertNil(app.clipSnapshotRefresh(for: clip.id).failure)
    }

    func testFailedRefreshKeepsOldSnapshotAndReportsReason() async throws {
        let clip = try makeClip()
        try ClipSnapshotStore.save(html: "<html>旧原版</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        let render = RenderStub()
        render.result = .failure(ClipWebCaptureError.http(403))
        app.clipWebRender = render.render

        _ = await app.refreshClipSnapshot(id: clip.id)

        XCTAssertEqual(snapshotText(clip.id), "<html>旧原版</html>", "失败保留旧快照")
        let state = app.clipSnapshotRefresh(for: clip.id)
        XCTAssertEqual(state.failure, ClipWebCaptureError.http(403).errorDescription)
        XCTAssertFalse(state.isRunning)
        XCTAssertEqual(state.completedRevision, 0, "失败不算完成")
    }

    func testSecondRefreshWhileRunningIsIgnored() async throws {
        let clip = try makeClip()
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/article",
            rendered: "<html><body><p>正文</p></body></html>",
            snapshot: "<html>新原版</html>"
        ))
        render.holdsNextCall = true
        app.clipWebRender = render.render

        // 第一次卡在渲染里（代表「进行中」）。
        let first = Task { await app.refreshClipSnapshot(id: clip.id) }
        await waitUntil("第一次进入渲染") { render.isHolding }

        // 进行中重复点：不启动第二次。
        let second = await app.refreshClipSnapshot(id: clip.id)
        XCTAssertFalse(second, "进行中重复点不启动第二次")
        XCTAssertEqual(render.calls.count, 1, "渲染只跑了一次")
        XCTAssertTrue(app.clipSnapshotRefresh(for: clip.id).isRunning)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).completedRevision, 0)

        render.release()
        let started = await first.value
        XCTAssertTrue(started)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clip.id).completedRevision, 1)
        XCTAssertEqual(snapshotText(clip.id), "<html>新原版</html>")
    }

    func testRefreshResultStaysWithItsNoteWhenSwitching() async throws {
        let clipA = try makeClip(title: "第一篇剪藏", body: "A 正文。", url: "https://example.com/a")
        let clipB = try makeClip(title: "第二篇剪藏", body: "B 正文。", url: "https://example.com/b")
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/a",
            rendered: "<html><body><p>正文</p></body></html>",
            snapshot: "<html>A 新原版</html>"
        ))
        app.clipWebRender = render.render

        _ = await app.refreshClipSnapshot(id: clipA.id)
        // 切到另一篇：状态仍留在 A 名下，不串到 B。
        app.select(clipB.id)
        XCTAssertEqual(app.current?.id, clipB.id)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clipA.id).completedRevision, 1)
        XCTAssertEqual(app.clipSnapshotRefresh(for: clipB.id).completedRevision, 0)
        XCTAssertNil(app.clipSnapshotRefresh(for: clipB.id).failure)
        XCTAssertEqual(snapshotText(clipA.id), "<html>A 新原版</html>")
        XCTAssertNil(snapshotText(clipB.id), "另一篇不长出快照")
    }

    func testDeletingNoteDuringRefreshLeavesNoOrphanSnapshot() async throws {
        let clip = try makeClip()
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/article",
            rendered: "<html><body><p>正文</p></body></html>",
            snapshot: "<html>不该落盘</html>"
        ))
        render.holdsNextCall = true
        app.clipWebRender = render.render

        // 抓到一半删掉笔记，再放行渲染：结果回来发现笔记没了，不许写快照。
        let task = Task { await app.refreshClipSnapshot(id: clip.id) }
        await waitUntil("进入渲染") { render.isHolding }
        app.deleteClip(id: clip.id)
        XCTAssertNil(try repo.clip(id: clip.id))

        render.release()
        _ = await task.value

        XCTAssertNil(snapshotText(clip.id), "删掉的笔记不许留下孤儿快照文件")
        let dir = ClipAttachments.directory(noteID: clip.id, vaultURL: repo.vaultURL)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: dir.appendingPathComponent(ClipSnapshotStore.fileName).path),
            "attachments/<id>/ 下不能有 original.html"
        )
        let left = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertTrue(left.isEmpty, "整个附件目录不该被建出来：\(left)")
        // 删的时候状态已经清掉；任务回来发现代次作废、笔记没了，直接退出，不写第二份、不把状态弄脏。
        let state = app.clipSnapshotRefresh(for: clip.id)
        XCTAssertEqual(state.completedRevision, 0, "作废的任务不算完成")
        XCTAssertFalse(state.isRunning)
        XCTAssertNil(state.failure, "删掉的笔记不该留一条永远不消失的失败提示")
        // 别的剪藏不受影响。
        let other = try makeClip(title: "另一篇剪藏", body: "别的正文。", url: "https://example.com/other")
        XCTAssertNil(app.clipSnapshotRefresh(for: other.id).failure)
        XCTAssertEqual(app.clipSnapshotRefresh(for: other.id).completedRevision, 0)
    }

    func testRefreshUnavailableForMissingURLAndPDFLink() async throws {
        let noURL = try makeClip(title: "粘贴来的", body: "没有网址。", url: nil)
        let pdf = try makeClip(title: "PDF 剪藏", body: "PDF 正文。", url: "https://example.com/paper.pdf")
        let render = RenderStub()
        app.clipWebRender = render.render

        XCTAssertNil(ClipSnapshotTarget.url(for: noURL))
        XCTAssertNil(ClipSnapshotTarget.url(for: pdf))
        XCTAssertTrue(ClipSnapshotTarget.isPDFLink(pdf))
        XCTAssertNotNil(ClipSnapshotTarget.unavailableReason(for: noURL))
        XCTAssertNotNil(ClipSnapshotTarget.unavailableReason(for: pdf))
        XCTAssertNotNil(ClipSnapshotTarget.url(for: try makeClip()))

        let startedNoURL = await app.refreshClipSnapshot(id: noURL.id)
        let startedPDF = await app.refreshClipSnapshot(id: pdf.id)
        XCTAssertFalse(startedNoURL)
        XCTAssertFalse(startedPDF)
        XCTAssertTrue(render.calls.isEmpty, "无网址 / PDF 不发起渲染")
        XCTAssertNil(snapshotText(noURL.id))
        XCTAssertNil(snapshotText(pdf.id))
    }

    func testRefreshStateTextCoversRunningFailureSuccessAndEmpty() {
        var state = ClipSnapshotRefresh()
        XCTAssertEqual(ClipSnapshotRefreshText.status(state, hasSnapshot: false)?.text, "还没有原版快照。")
        XCTAssertEqual(ClipSnapshotRefreshText.status(state, hasSnapshot: true)?.text, "已有原版快照，可重新抓一次。")

        state.isRunning = true
        let running = ClipSnapshotRefreshText.status(state, hasSnapshot: true)
        XCTAssertFalse(running?.isWarning ?? true)
        XCTAssertTrue(running?.text.contains("正在") == true)

        state.isRunning = false
        state.failure = "网页返回 403"
        let failed = ClipSnapshotRefreshText.status(state, hasSnapshot: true)
        XCTAssertTrue(failed?.isWarning ?? false)
        XCTAssertTrue(failed?.text.contains("403") == true)
        XCTAssertTrue(failed?.text.contains("还是旧的那一份") == true)
        let failedWithoutOld = ClipSnapshotRefreshText.status(state, hasSnapshot: false)
        XCTAssertTrue(failedWithoutOld?.text.contains("还没有原版快照") == true)

        state.failure = nil
        state.completedRevision = 1
        let done = ClipSnapshotRefreshText.status(state, hasSnapshot: true)
        XCTAssertEqual(done?.text, "原版快照已更新。")
        XCTAssertFalse(done?.isWarning ?? true)

        state.warning = "有 2 个资源没拿到"
        let degraded = ClipSnapshotRefreshText.status(state, hasSnapshot: true)
        XCTAssertTrue(degraded?.isWarning ?? false)
        XCTAssertEqual(degraded?.text, "有 2 个资源没拿到")
    }

    // MARK: - 4. 设置即时读写与禁用原因

    func testClipSettingsRoundTripThroughAppState() {
        let suite = "clip-wiring-settings-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = ClipSettings.defaults
        ClipSettings.defaults = defaults
        defer {
            ClipSettings.defaults = previous
            defaults.removePersistentDomain(forName: suite)
        }

        var next = app.clipSettings
        next.defaultReadingMode = .markdown
        next.saveSnapshots = false
        next.downloadImages = false
        next.preserveFonts = true
        app.updateClipSettings(next)

        XCTAssertEqual(app.clipSettings.defaultReadingMode, .markdown)
        XCTAssertEqual(ClipSettings.load().defaultReadingMode, .markdown, "改完立刻写 UserDefaults")
        XCTAssertFalse(ClipSettings.load().saveSnapshots)
        XCTAssertFalse(ClipSettings.load().downloadImages)
        XCTAssertTrue(ClipSettings.load().preserveFonts)

        app.resetClipSettings()
        XCTAssertEqual(app.clipSettings, ClipSettings())
        XCTAssertEqual(ClipSettings.load(), ClipSettings(), "恢复默认要清掉存下来的那一份")
    }

    func testClipSettingsChangeAffectsNextFetchImmediately() async throws {
        let render = RenderStub()
        render.result = .success(captured(
            url: "https://example.com/a",
            rendered: "<html><body><article><p>正文段落。</p></article></body></html>",
            snapshot: "<html><body>snap</body></html>"
        ))
        var settings = app.clipSettings
        settings.downloadImages = false
        settings.preserveFonts = true
        app.updateClipSettings(settings)

        _ = try await ClipPageFetch.load(
            raw: "https://example.com/a",
            settings: app.clipSettings,
            render: render.render,
            fetch: StaticStub().fetch
        )
        XCTAssertEqual(render.settings.first?.downloadImages, false)
        XCTAssertEqual(render.settings.first?.preserveFonts, true)
    }

    func testSyncSettingsSnapshotSwitchDefaultsOffAndSurvivesRoundTrip() throws {
        var settings = SyncSettings()
        XCTAssertFalse(settings.syncClipSnapshots, "默认关")
        XCTAssertTrue(settings.syncClips)

        settings.syncClipSnapshots = true
        let data = try JSONEncoder().encode(settings)
        XCTAssertTrue(try JSONDecoder().decode(SyncSettings.self, from: data).syncClipSnapshots)

        // 旧配置没有这个键：按关处理，不动其它字段。
        let old = #"{"syncClips":false,"backgroundSync":false}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SyncSettings.self, from: old)
        XCTAssertFalse(decoded.syncClipSnapshots)
        XCTAssertFalse(decoded.syncClips)
    }

    // MARK: - 5. 冲突解决路径的排除口径

    private func git(_ args: [String], in dir: URL) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_AUTHOR_NAME"] = "测试"
        env["GIT_AUTHOR_EMAIL"] = "t@example.com"
        env["GIT_COMMITTER_NAME"] = "测试"
        env["GIT_COMMITTER_EMAIL"] = "t@example.com"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        if p.terminationStatus != 0 {
            throw NSError(domain: "git", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: out])
        }
        return out
    }

    private func syncSettings(vaultPath: String, syncClips: Bool, syncClipSnapshots: Bool) -> SyncSettings {
        var settings = SyncSettings()
        settings.vaultPath = vaultPath
        settings.syncClips = syncClips
        settings.syncClipSnapshots = syncClipSnapshots
        return settings
    }

    private func initGitVault() throws {
        let v = GitClient(workDir: vault.url, authorName: "测试", authorEmail: "t@example.com")
        try v.run(["init", "-q"])
        // vault 根目录的 .gitignore（与 `VaultFormat.gitignore` 一致）：.base/ 等本地留档不进仓。
        try Data(VaultFormat.gitignore.utf8).write(
            to: vault.url.appendingPathComponent(".gitignore"), options: .atomic
        )
    }

    /// 按 `VaultSync` 的格式写一份待处理笔记冲突，返回与它匹配的 `VaultConflict`。
    /// 「采用结果」现在要先确认待处理冲突，夹具必须先把它布置成真的。
    private func writePendingNoteConflict(noteID: String, ours: String, theirs: String) throws -> VaultConflict {
        let local = try XCTUnwrap(try repo.vaultNotes().first { $0.id == noteID })
        var remote = local
        remote.body = theirs
        let pending: [String: [String: String]] = [
            "note:\(noteID)": [
                "local": Data(VaultFormat.encode(local).utf8).base64EncodedString(),
                "remote": Data(VaultFormat.encode(remote).utf8).base64EncodedString()
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: pending)
        let url = vault.url.appendingPathComponent(VaultFormat.baseDir, isDirectory: true)
            .appendingPathComponent(".pending-conflicts.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return VaultConflict(
            noteId: noteID, title: local.title, base: "base", ours: ours, theirs: theirs
        )
    }

    /// 解决冲突后本机改了剪藏与原页快照：按两个开关看哪些进提交与暂存区。
    @discardableResult
    private func resolveConflictAndCommit(
        syncClips: Bool,
        syncClipSnapshots: Bool
    ) throws -> String {
        app.debugSetSyncSettings(syncSettings(
            vaultPath: vault.url.path, syncClips: syncClips, syncClipSnapshots: syncClipSnapshots
        ))
        try initGitVault()

        let note = try repo.create(title: "被冲突的笔记")
        var ours = try XCTUnwrap(try repo.note(id: note.id))
        ours.body = "ours"
        _ = try repo.save(ours)
        let clip = try makeClip()
        try ClipSnapshotStore.save(html: "<html>快照</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        // 先把初态提交干净，后面只看冲突解决这次动作带来的改动。
        let git = GitClient(workDir: vault.url, authorName: "测试", authorEmail: "t@example.com")
        try git.stageAll()
        try git.commit("init")

        // 解决冲突的同时，本机还改了剪藏与快照（两个开关各管一样）。
        _ = try repo.updateClipStatus(id: clip.id, status: .read)
        try ClipSnapshotStore.save(html: "<html>改过的快照</html>", noteID: clip.id, vaultURL: repo.vaultURL)

        // 冲突只发生在这篇概念笔记的正文上。
        let conflict = try writePendingNoteConflict(noteID: note.id, ours: "ours", theirs: "theirs")
        app.clearStatus()
        XCTAssertNil(app.applyConflictResolution(conflict, body: "合并后的正文。"))
        return clip.id
    }

    func testConflictResolutionAppliedWithBothSwitchesOnCommitsEverything() async throws {
        try resolveConflictAndCommit(syncClips: true, syncClipSnapshots: true)
        let git = GitClient(workDir: vault.url, authorName: "测试", authorEmail: "t@example.com")
        // exportAll 在后台队列里跑：等它把文件写完并提交。
        await waitUntil("后台提交完成") {
            ((try? git.run(["log", "-1", "--oneline"])) ?? "").contains("resolve:")
        }
        let stat = try git.run(["log", "-1", "--stat"])
        XCTAssertTrue(stat.contains("original.html"), "两个开关都开时快照进提交：\(stat)")
        XCTAssertTrue(stat.contains("clips/"), "剪藏也进提交：\(stat)")
        XCTAssertTrue(stat.contains("notes/"), "笔记本身进提交")
    }

    func testConflictResolutionSkipsSnapshotWhenSnapshotSyncOff() async throws {
        try resolveConflictAndCommit(syncClips: true, syncClipSnapshots: false)
        let git = GitClient(workDir: vault.url, authorName: "测试", authorEmail: "t@example.com")
        await waitUntil("后台提交完成") {
            ((try? git.run(["log", "-1", "--oneline"])) ?? "").contains("resolve:")
        }
        let stat = try git.run(["log", "-1", "--stat"])
        XCTAssertFalse(stat.contains("original.html"), "「同步原版快照」关着时快照不进提交：\(stat)")
        XCTAssertTrue(stat.contains("clips/"), "剪藏照常提交")
    }

    func testConflictResolutionSkipsClipsAndAttachmentsWhenClipSyncOff() async throws {
        let clipID = try resolveConflictAndCommit(syncClips: false, syncClipSnapshots: true)
        let git = GitClient(workDir: vault.url, authorName: "测试", authorEmail: "t@example.com")
        await waitUntil("后台提交完成") {
            ((try? git.run(["log", "-1", "--oneline"])) ?? "").contains("resolve:")
        }
        let stat = try git.run(["log", "-1", "--stat"])
        XCTAssertFalse(stat.contains("clips/"), "关掉同步剪藏时不提交剪藏：\(stat)")
        XCTAssertFalse(stat.contains("attachments/"), "剪藏的附件与快照一起排除：\(stat)")
        let status = try git.run(["status", "--porcelain"])
        XCTAssertTrue(status.contains("clips/"), "文件还在本机只是没提交：\(status)")
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: vault.url.appendingPathComponent("attachments/\(clipID)/original.html").path
            ),
            "本机快照留着"
        )
    }

    func testConflictResolutionUnstagesResidualSnapshot() async throws {
        // 先手工把快照塞进暂存区（旧版本或手工 git add 的残留），同步开关都关着。
        app.debugSetSyncSettings(syncSettings(
            vaultPath: vault.url.path, syncClips: true, syncClipSnapshots: false
        ))
        try initGitVault()
        let note = try repo.create(title: "被冲突的笔记")
        var ours = try XCTUnwrap(try repo.note(id: note.id))
        ours.body = "ours"
        _ = try repo.save(ours)
        let clip = try makeClip()
        try ClipSnapshotStore.save(html: "<html>快照</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        let git = GitClient(workDir: vault.url, authorName: "测试", authorEmail: "t@example.com")
        try git.stageAll()
        try git.commit("init")
        try ClipSnapshotStore.save(html: "<html>改过的快照</html>", noteID: clip.id, vaultURL: repo.vaultURL)
        try git.stageAll()
        let stagedBefore = try git.run(["diff", "--cached", "--name-only"])
        XCTAssertTrue(stagedBefore.contains("original.html"), "先把快照塞进暂存区：\(stagedBefore)")

        let conflict = try writePendingNoteConflict(noteID: note.id, ours: "ours", theirs: "theirs")
        app.clearStatus()
        XCTAssertNil(app.applyConflictResolution(conflict, body: "合并后的正文。"))

        await waitUntil("后台提交完成") {
            ((try? git.run(["log", "-1", "--oneline"])) ?? "").contains("resolve:")
        }
        let stat = try git.run(["log", "-1", "--stat"])
        XCTAssertFalse(stat.contains("original.html"), "残留的快照要先撤下来，不跟着这次提交出去：\(stat)")
        XCTAssertEqual(
            try ClipSnapshotStore.load(noteID: clip.id, vaultURL: repo.vaultURL), "<html>改过的快照</html>",
            "撤暂存不删文件"
        )
    }

    // MARK: - 6. 阅读档位（给下一子任务）

    func testReadingModeInitialisesFromSettingsWhenOpeningAClip() throws {
        var settings = ClipSettings()
        settings.defaultReadingMode = .original
        app = AppState(repo: repo, clipSettings: settings)
        let clip = try makeClip()

        app.select(clip.id)
        XCTAssertEqual(app.clipReadingMode, .original, "打开剪藏时按设置初始化")
        XCTAssertEqual(app.clipReadingModeNoteID, clip.id)
    }

    func testSetClipReadingModeOnlyAffectsCurrentClip() throws {
        let clipA = try makeClip(title: "第一篇剪藏", body: "A 正文。", url: "https://example.com/a")
        let clipB = try makeClip(title: "第二篇剪藏", body: "B 正文。", url: "https://example.com/b")

        app.select(clipA.id)
        XCTAssertEqual(app.clipReadingMode, .reader)
        app.setClipReadingMode(.markdown)
        XCTAssertEqual(app.clipReadingMode, .markdown)
        XCTAssertEqual(app.clipSettings.defaultReadingMode, .reader, "临时切换不改设置")

        app.select(clipB.id)
        XCTAssertEqual(app.clipReadingMode, .reader, "换一篇回到设置里的档位，不串篇")
        XCTAssertEqual(app.clipReadingModeNoteID, clipB.id)
    }

    func testReadingModeResetsForNonClipAndSurvivesExternalReload() throws {
        let clip = try makeClip()
        let note = try repo.create(title: "概念笔记")
        app.select(clip.id)
        app.setClipReadingMode(.original)

        // 同一篇重新读库（外部替换）保持用户刚选的档位。
        app.loadNote(id: clip.id)
        XCTAssertEqual(app.clipReadingMode, .original)

        // 换到概念笔记：档位回到设置值，且不属于任何剪藏。
        app.select(note.id)
        XCTAssertEqual(app.clipReadingMode, ClipSettings().defaultReadingMode)
        XCTAssertNil(app.clipReadingModeNoteID)
    }
}


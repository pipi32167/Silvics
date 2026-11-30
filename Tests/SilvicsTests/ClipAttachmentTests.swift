import XCTest
@testable import Silvics

/// 假 HTTP。**单测不许真联网**：所有响应都从这里给。
final class StubImageFetcher: ClipImageFetching {

    var responses: [String: ClipImageResponse] = [:]
    /// 记录真实发出去的请求，用来断言「同一张图只下一次」。
    private(set) var requested: [String] = []
    /// 每张图都加一拍：用来验总预算（默认不拖慢用例）。
    var delay: TimeInterval = 0

    func fetchImage(from url: URL, maxBytes: Int) async -> ClipImageResponse {
        requested.append(url.absoluteString)
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        return responses[url.absoluteString] ?? .failed("假 HTTP 没有配这一条响应")
    }
}

final class ClipAttachmentTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private let noteID = "n1795488810644ab12"
    private let pngURL = "https://www.google.com/s2/favicons?domain=example.com&sz=32"
    private var pngBytes: Data { Data((0..<64).map { UInt8($0 % 251) }) }

    override func setUpWithError() throws {
        vault = TempVault("clip-attachments")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
    }

    override func tearDown() {
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 正常路径

    func testRemoteImageIsDownloadedAndBodyRewritten() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .image(data: pngBytes, contentType: "image/png")
        let body = "第一段。\n\n![image](\(pngURL))\n\n第二段。"

        let result = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )

        let hash = ClipAttachments.digest(pngURL)
        XCTAssertEqual(hash.count, 16, "sha256 前 16 个十六进制字符")
        let expected = "attachments/\(noteID)/\(hash).png"
        XCTAssertEqual(result.downloaded, 1)
        XCTAssertEqual(result.skipped, [])
        XCTAssertEqual(
            result.body,
            "第一段。\n\n![image](\(expected))\n\n第二段。",
            "alt 保留，地址换成本地相对路径"
        )
        XCTAssertFalse(result.body.contains("https://"), "正文里不该再留远程地址")

        let file = vault.url
            .appendingPathComponent("attachments", isDirectory: true)
            .appendingPathComponent(noteID, isDirectory: true)
            .appendingPathComponent("\(hash).png")
        XCTAssertEqual(try Data(contentsOf: file), pngBytes, "落盘的字节要与响应一致")
    }

    func testAltAndTitleSurviveRewrite() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .image(data: pngBytes, contentType: "image/png")
        let body = #"![图示 *斜体*](<\#(pngURL)> "标题")"#

        let result = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )

        let hash = ClipAttachments.digest(pngURL)
        XCTAssertEqual(result.body, #"![图示 *斜体*](attachments/\#(noteID)/\#(hash).png "标题")"#)
    }

    func testBodyWithoutImagesIsUntouchedAndDownloadsNothing() async throws {
        let fetcher = StubImageFetcher()
        let body = "没有图片的正文。\n\n只有 [链接](https://example.com/a)。"

        let result = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )

        XCTAssertEqual(result.body, body)
        XCTAssertEqual(fetcher.requested, [])
    }

    func testNonHTTPImageIsLeftAlone() async throws {
        let fetcher = StubImageFetcher()
        let body = "![a](data:image/png;base64,AAAA)\n![b](attachments/n1/x.png)"

        let result = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )

        XCTAssertEqual(result.body, body)
        XCTAssertEqual(fetcher.requested, [])
    }

    // MARK: - 失败一律保留原地址

    func testNotFoundKeepsRemoteURL() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .failed("HTTP 404")
        let body = "![image](\(pngURL))"

        let result = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )

        XCTAssertEqual(result.body, body)
        XCTAssertEqual(result.downloaded, 0)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(result.skipped[0].contains("404"))
    }

    func testTooLargeIsSkipped() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .tooLarge(20 * 1024 * 1024)
        let body = "![image](\(pngURL))"

        let result = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )

        XCTAssertEqual(result.body, body)
        XCTAssertTrue(result.skipped[0].contains("MB"))
    }

    func testHTMLContentTypeIsNotSavedAsImage() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .notImage(contentType: "text/html")
        let body = "![image](\(pngURL))"

        let result = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )

        XCTAssertEqual(result.body, body)
        XCTAssertTrue(result.skipped[0].contains("text/html"))
        let dir = vault.url.appendingPathComponent("attachments", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertTrue(names.isEmpty, "不是图片就不能落盘")
    }

    // MARK: - 幂等

    func testSameURLTwiceIsDownloadedOnce() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .image(data: pngBytes, contentType: "image/png")
        let body = "![一](\(pngURL))\n![二](\(pngURL))"

        let result = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )

        XCTAssertEqual(fetcher.requested, [pngURL], "同一张图只下一次")
        let hash = ClipAttachments.digest(pngURL)
        let path = "attachments/\(noteID)/\(hash).png"
        XCTAssertEqual(result.body, "![一](\(path))\n![二](\(path))")
        XCTAssertEqual(result.downloaded, 1)
    }

    func testSecondSaveReusesLocalFileWithoutNetwork() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .image(data: pngBytes, contentType: "image/png")
        let body = "![image](\(pngURL))"

        let first = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )
        // 同一篇再保存一次：正文里已经是本地路径，不该再发请求。
        let second = await ClipAttachments.localize(
            body: first.body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )
        XCTAssertEqual(fetcher.requested.count, 1)
        XCTAssertEqual(second.body, first.body)

        // 正文仍是远程地址（例如旧剪藏原样重新保存），但文件已在：直接复用，同样不发请求。
        let third = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )
        XCTAssertEqual(fetcher.requested.count, 1, "文件已存在就不再下载")
        XCTAssertEqual(third.body, first.body)
        XCTAssertEqual(third.reused, 1)
    }

    // MARK: - 预算与上限

    func testSkippedWhenBudgetIsExhausted() async throws {
        let fetcher = StubImageFetcher()
        let urls = (1...3).map { "https://example.com/\($0).png" }
        for url in urls { fetcher.responses[url] = .image(data: pngBytes, contentType: "image/png") }

        // 时钟一次跨过 15 s 预算。
        var clock = Date(timeIntervalSince1970: 0)
        let result = await ClipAttachments.localize(
            body: urls.map { "![x](\($0))" }.joined(separator: "\n"),
            noteID: noteID,
            vaultURL: vault.url,
            fetcher: fetcher,
            now: {
                clock = clock.addingTimeInterval(ClipAttachments.budget + 1)
                return clock
            }
        )

        XCTAssertEqual(result.downloaded, 0)
        XCTAssertEqual(fetcher.requested, [])
        XCTAssertEqual(result.skipped.count, 3)
        XCTAssertTrue(result.skipped[0].contains("预算"))
    }

    func testStopsAfterTwentyImages() async throws {
        let fetcher = StubImageFetcher()
        let urls = (1...(ClipAttachments.maxImages + 1)).map { "https://example.com/\($0).png" }
        for url in urls { fetcher.responses[url] = .image(data: pngBytes, contentType: "image/png") }

        let result = await ClipAttachments.localize(
            body: urls.map { "![x](\($0))" }.joined(separator: "\n"),
            noteID: noteID,
            vaultURL: vault.url,
            fetcher: fetcher
        )

        XCTAssertEqual(result.downloaded, ClipAttachments.maxImages)
        XCTAssertEqual(fetcher.requested.count, ClipAttachments.maxImages)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(result.body.contains("![x](\(urls.last!))"), "超上限的那张保留原地址")
    }

    // MARK: - 扩展名

    func testExtensionComesFromContentTypeThenURLThenPNG() {
        XCTAssertEqual(ClipAttachments.fileExtension(contentType: "image/jpeg", url: URL(string: "https://a/b.png")!), "jpg")
        XCTAssertEqual(ClipAttachments.fileExtension(contentType: "", url: URL(string: "https://a/b.webp")!), "webp")
        XCTAssertEqual(ClipAttachments.fileExtension(contentType: "", url: URL(string: "https://a/b.png?x=1")!), "png")
        XCTAssertEqual(ClipAttachments.fileExtension(contentType: "", url: URL(string: "https://a/b")!), "png")
        XCTAssertEqual(ClipAttachments.fileExtension(contentType: "application/octet-stream", url: URL(string: "https://a/b")!), "png")
    }

    // MARK: - 与 vault 校验的关系

    func testVerifyStillPassesWithAttachmentsInVault() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .image(data: pngBytes, contentType: "image/png")

        let draft = ClipDraft(
            url: "https://example.com/pic",
            title: "带图的剪藏",
            sourceTitle: "带图的剪藏",
            body: "开头。\n\n![image](\(pngURL))\n\n结尾。"
        )
        let localized = await ClipAttachments.localize(
            body: draft.body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )
        var value = draft
        value.body = localized.body
        let note = try repo.createClip(value, id: noteID)
        XCTAssertTrue(note.body.contains("attachments/\(noteID)/"))

        var settings = SyncSettings()
        settings.vaultPath = vault.url.path
        let sync = VaultSync(repo: repo, settings: settings)
        _ = try sync.exportAll()

        let result = try sync.verify()
        XCTAssertTrue(
            result.problems.isEmpty,
            "附件不该让 verify 报漂移（manifest 只收录笔记与会话）：\(result.problems)"
        )
        // 附件不进 manifest。
        let manifestURL = vault.url.appendingPathComponent(VaultFormat.manifestName)
        let manifest = try XCTUnwrap(VaultFormat.decodeManifest(try Data(contentsOf: manifestURL)))
        XCTAssertEqual(manifest.notes.count, 1)
        XCTAssertFalse(manifest.notes.contains { $0.id.contains("attachments") })
    }

    func testVaultFileKeepsRelativeAttachmentPath() async throws {
        let fetcher = StubImageFetcher()
        fetcher.responses[pngURL] = .image(data: pngBytes, contentType: "image/png")
        let body = "![image](\(pngURL))"
        let localized = await ClipAttachments.localize(
            body: body, noteID: noteID, vaultURL: vault.url, fetcher: fetcher
        )
        var draft = ClipDraft(url: "https://example.com/pic", title: "带图的剪藏", body: localized.body)
        draft.sourceTitle = "带图的剪藏"
        _ = try repo.createClip(draft, id: noteID)

        // 落库 + 导出后，vault 文件里写的仍是相对路径：换设备也能指到同一个附件目录。
        let file = vault.url
            .appendingPathComponent(VaultFormat.noteDir(for: NoteTypes.clipID), isDirectory: true)
            .appendingPathComponent(VaultFormat.fileName(for: noteID))
        let text = try String(contentsOf: file, encoding: .utf8)
        let hash = ClipAttachments.digest(pngURL)
        XCTAssertTrue(text.contains("![image](attachments/\(noteID)/\(hash).png)"), text)
    }
}

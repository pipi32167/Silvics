import AppKit
import XCTest
@testable import Silvics

/// 编辑器内联渲染图片（issue #58 收尾剩下的那一项）。
///
/// 做法是「行高预留 + 自绘」：正文一个字符都不动，段落样式按图片高度预留行高，
/// `EditorTextView` 在 `drawBackground(in:)` 里把 `NSImage` 画进该段的矩形。
/// **不用 `NSTextAttachment`**：附件会改写正文（实测 197 → 177 字）。
///
/// 因此这里全部走真的 `EditorTextView`（TextKit 2）与真的 `NoteEditorView.Coordinator`：
/// 行高、绘制矩形、点击命中都是「排版量出来的数」，不靠属性表猜；每个用例都顺带断言正文没被改写。
final class InlineImageRenderTests: XCTestCase {

    // MARK: - 工具

    private var vault: TempVault!

    override func setUp() {
        super.setUp()
        vault = TempVault("inline-image")
    }

    override func tearDown() {
        vault = nil
        super.tearDown()
    }

    /// 造一张纯色 PNG。`size` 同时是像素尺寸与图片的自然尺寸（写出的 PNG 按 72 dpi 读回来一样大）。
    @discardableResult
    private func writePNG(_ size: NSSize, name: String, color: NSColor = .systemBlue) throws -> URL {
        let dir = vault.url.appendingPathComponent("attachments/n-test", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(size.width)),
            pixelsHigh: max(1, Int(size.height)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: url)
        return url
    }

    /// 正文里写相对 vault 的路径（剪藏落盘后的形态）。
    private func relativePath(_ url: URL) -> String {
        let root = vault.url.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }

    private func paragraphStart(_ text: String, line: Int) -> Int {
        let ns = text as NSString
        var offset = 0
        for _ in 0..<line {
            let newline = ns.range(of: "\n", range: NSRange(location: offset, length: ns.length - offset))
            guard newline.location != NSNotFound else { break }
            offset = newline.location + 1
        }
        return offset
    }

    /// 纯几何：只跑 `InlineImageLayout`，不建视图。
    private func paragraphs(
        in text: String,
        maxWidth: CGFloat = 480,
        naturalSizes: [String: NSSize] = [:]
    ) -> [InlineImageParagraph] {
        InlineImageLayout.paragraphs(
            in: text,
            imageSpans: MarkdownStyler.analyze(text).images,
            vaultRoot: vault.url,
            maxWidth: maxWidth,
            naturalSize: { url in naturalSizes[url.lastPathComponent] }
        )
    }

    private func makeEditor(_ text: String, caretLine: Int? = nil) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let frame = NSRect(x: 0, y: 0, width: 560, height: 520)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let scrollView = NSScrollView(frame: frame)
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = frame
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 28, height: 24)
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
            vaultURL: vault.url,
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onCreateNote: { _ in nil },
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        if let caretLine {
            textView.setSelectedRange(
                NSRange(location: paragraphStart(text, line: caretLine), length: 0)
            )
        }
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 某段第一视觉行的 frame（容器坐标）。
    private func firstLineFrame(_ textView: EditorTextView, at location: Int) -> NSRect? {
        guard let manager = textView.textLayoutManager else { return nil }
        let ns = textView.string as NSString
        guard ns.length > 0 else { return nil }
        let clamped = min(max(0, location), ns.length - 1)
        let paragraph = ns.paragraphRange(for: NSRange(location: clamped, length: 0))
        guard let start = manager.location(manager.documentRange.location, offsetBy: paragraph.location),
              let end = manager.location(start, offsetBy: paragraph.length),
              let range = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: range)
        var line: NSRect?
        manager.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
            if line == nil { line = frame }
            return true
        }
        return line
    }

    // MARK: - 1. 识别「独占一段」

    func testImageAloneInParagraphIsDetected() throws {
        let url = try writePNG(NSSize(width: 300, height: 200), name: "wide.png")
        // 前后空行、两侧空格、制表符都算「独占一段」。
        let text = "开头一段。\n\n  ![示意图](\(relativePath(url)))  \n\n结尾一段。"
        let found = paragraphs(in: text, naturalSizes: ["wide.png": NSSize(width: 300, height: 200)])
        XCTAssertEqual(found.count, 1, "独占一段的本地图片要被识别出来")
        let ns = text as NSString
        let image = ns.range(of: "![")
        XCTAssertEqual(found.first?.imageRange.location, image.location)
        XCTAssertEqual(found.first?.fileURL.standardizedFileURL, url.standardizedFileURL)
        // 段落区间与 `paragraphRange(for:)` 一致（含行尾换行）。
        XCTAssertEqual(
            found.first?.paragraphRange,
            ns.paragraphRange(for: NSRange(location: image.location, length: 0))
        )
    }

    func testEachImageOnItsOwnLineIsDetected() throws {
        let a = try writePNG(NSSize(width: 100, height: 80), name: "a.png")
        let b = try writePNG(NSSize(width: 240, height: 120), name: "b.png")
        let text = "![甲](\(relativePath(a)))\n![乙](\(relativePath(b)))"
        let found = paragraphs(in: text, naturalSizes: [
            "a.png": NSSize(width: 100, height: 80),
            "b.png": NSSize(width: 240, height: 120),
        ])
        XCTAssertEqual(found.count, 2, "两张图各占一段，都要认出来")
        XCTAssertLessThan(found[0].paragraphRange.location, found[1].paragraphRange.location)
    }

    /// 同一行里还夹着文字：本批不渲染，仍显示 alt（限制写在 `InlineImageLayout.paragraphs` 的注释里）。
    func testImageSurroundedByTextIsNotDetected() throws {
        let url = try writePNG(NSSize(width: 300, height: 200), name: "inline.png")
        let text = "前言 ![示意图](\(relativePath(url))) 后记"
        XCTAssertTrue(paragraphs(in: text, naturalSizes: ["inline.png": NSSize(width: 300, height: 200)]).isEmpty,
                      "夹在文字中间的图片本批不渲染")
    }

    func testTwoImagesInOneParagraphAreNotDetected() throws {
        let a = try writePNG(NSSize(width: 100, height: 80), name: "c.png")
        let text = "![甲](\(relativePath(a))) ![乙](\(relativePath(a)))"
        XCTAssertTrue(paragraphs(in: text, naturalSizes: ["c.png": NSSize(width: 100, height: 80)]).isEmpty,
                      "一段两张图不是「独占一段」，维持 alt")
    }

    // MARK: - 2. 路径解析

    func testRelativePathResolvesUnderVaultRoot() throws {
        let url = try writePNG(NSSize(width: 40, height: 40), name: "rel.png")
        XCTAssertEqual(
            InlineImageLayout.localFileURL(for: relativePath(url), vaultRoot: vault.url)?.standardizedFileURL,
            url.standardizedFileURL
        )
    }

    func testAbsolutePathInsideVaultIsAccepted() throws {
        let url = try writePNG(NSSize(width: 40, height: 40), name: "abs.png")
        XCTAssertEqual(
            InlineImageLayout.localFileURL(for: url.path, vaultRoot: vault.url)?.standardizedFileURL,
            url.standardizedFileURL,
            "库内绝对路径也认"
        )
        XCTAssertEqual(
            InlineImageLayout.localFileURL(for: fileURLEscaped(url), vaultRoot: vault.url)?.standardizedFileURL,
            url.standardizedFileURL,
            "库内 file:// 也认"
        )
    }

    /// `file://` 形式，路径部分按 URL 规则百分号转义（`file:` 的冒号不能编）。
    private func fileURLEscaped(_ url: URL) -> String {
        "file://" + (url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path)
    }

    func testPercentEncodedPathIsDecoded() throws {
        let url = try writePNG(NSSize(width: 40, height: 40), name: "带 空格.png")
        let encoded = relativePath(url).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        XCTAssertTrue(encoded.contains("%20"), "写进正文的是百分号转义形式：\(encoded)")
        let image = "![带空格](\(encoded))"
        let destination = try XCTUnwrap(InlineImageLayout.destination(in: image))
        XCTAssertEqual(destination, relativePath(url), "正文里的 %20 要解回空格（否则找不到文件）")
        XCTAssertEqual(
            InlineImageLayout.localFileURL(for: destination, vaultRoot: vault.url)?.lastPathComponent,
            "带 空格.png"
        )
    }

    func testPathOutsideVaultIsRejected() throws {
        let outside = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("silvics-outside-\(UUID().uuidString)/x.png")
        try FileManager.default.createDirectory(
            at: outside.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside.deletingLastPathComponent()) }

        XCTAssertNil(InlineImageLayout.localFileURL(for: outside.path, vaultRoot: vault.url),
                     "vault 目录外的绝对路径不画")
        XCTAssertNil(InlineImageLayout.localFileURL(for: "../\(outside.lastPathComponent)", vaultRoot: vault.url),
                     "`../` 爬出 vault 不画")
    }

    func testRemoteURLIsRejected() {
        XCTAssertNil(InlineImageLayout.localFileURL(for: "https://example.com/a.png", vaultRoot: vault.url),
                     "远程地址不联网、不画")
        XCTAssertNil(InlineImageLayout.localFileURL(for: "http://example.com/a.png", vaultRoot: vault.url))
        XCTAssertNil(InlineImageLayout.localFileURL(for: "data:image/png;base64,AAAA", vaultRoot: vault.url))
        XCTAssertNil(InlineImageLayout.localFileURL(for: "attachments/n-test/x.png", vaultRoot: nil),
                     "没有 vault 根就不画")
    }

    func testMissingFileIsRejected() {
        XCTAssertNil(
            InlineImageLayout.localFileURL(for: "attachments/n-test/not-there.png", vaultRoot: vault.url),
            "文件不存在不画"
        )
    }

    func testNonImageExtensionIsRejected() throws {
        let dir = vault.url.appendingPathComponent("attachments/n-test", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("note.md")
        try "不是图片".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertNil(InlineImageLayout.localFileURL(for: "attachments/n-test/note.md", vaultRoot: vault.url))
    }

    func testOversizedFileIsRejected() throws {
        let dir = vault.url.appendingPathComponent("attachments/n-test", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("huge.png")
        try Data(repeating: 0, count: InlineImageLayout.maxFileBytes + 1).write(to: url)
        XCTAssertNil(InlineImageLayout.localFileURL(for: "attachments/n-test/huge.png", vaultRoot: vault.url),
                     "超过 8 MB 的大图不解码，维持 alt")
    }

    // MARK: - 3. 显示尺寸

    func testWideImageIsCappedByWidth() {
        let fitted = InlineImageLayout.fittedSize(
            naturalSize: NSSize(width: 1200, height: 600), maxWidth: 600
        )
        XCTAssertEqual(fitted.width, 600, accuracy: 0.01)
        XCTAssertEqual(fitted.height, 300, accuracy: 0.01, "等比缩放，宽高比不变")
    }

    func testTallImageIsCappedByMaxHeight() {
        let fitted = InlineImageLayout.fittedSize(
            naturalSize: NSSize(width: 600, height: 2400), maxWidth: 600
        )
        XCTAssertEqual(fitted.height, InlineImageLayout.maxHeight, accuracy: 0.01)
        XCTAssertEqual(fitted.width, InlineImageLayout.maxHeight * 600 / 2400, accuracy: 0.01)
    }

    func testSmallImageIsNotUpscaled() {
        let fitted = InlineImageLayout.fittedSize(
            naturalSize: NSSize(width: 120, height: 80), maxWidth: 600
        )
        XCTAssertEqual(fitted.width, 120, accuracy: 0.01)
        XCTAssertEqual(fitted.height, 80, accuracy: 0.01, "小图不放大")
    }

    func testDisplaySizeKeepsAspectRatio() throws {
        let url = try writePNG(NSSize(width: 400, height: 100), name: "ratio.png")
        let text = "![比例](\(relativePath(url)))"
        let found = paragraphs(in: text, maxWidth: 200, naturalSizes: ["ratio.png": NSSize(width: 400, height: 100)])
        let display = try XCTUnwrap(found.first?.displaySize)
        XCTAssertEqual(display.width, 200, accuracy: 0.01)
        XCTAssertEqual(display.height, 50, accuracy: 0.01)
    }

    // MARK: - 4. 预留行高与绘制矩形

    /// 预留行高必须就是排版量出来的行高：两处各写一套就会错位。
    @MainActor
    func testReservedLineHeightMatchesMeasuredLine() throws {
        let url = try writePNG(NSSize(width: 400, height: 160), name: "measure.png")
        let text = "第一段。\n\n![测量](\(relativePath(url)))\n\n最后一段。"
        let (textView, _, _) = makeEditor(text)
        let paragraph = try XCTUnwrap(textView.imageParagraphs.first, "图片段落应进入绘制表")

        let imageLine = try XCTUnwrap(firstLineFrame(textView, at: paragraph.paragraphRange.location))
        XCTAssertEqual(imageLine.height, paragraph.reservedLineHeight, accuracy: 0.5,
                       "排版行高应等于预留行高")
        XCTAssertEqual(paragraph.reservedLineHeight,
                       paragraph.displaySize.height + InlineImageLayout.verticalPadding * 2,
                       accuracy: 0.01)

        let plain = try XCTUnwrap(firstLineFrame(textView, at: 0))
        XCTAssertGreaterThan(imageLine.height, plain.height + 100, "图片那一段明显更高")

        // 绘制矩形落在预留行高里，横向从列左缘 + 内缩开始。
        let rect = InlineImageLayout.imageRect(
            in: imageLine.offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y),
            displaySize: paragraph.displaySize
        )
        XCTAssertEqual(rect.height, paragraph.displaySize.height, accuracy: 0.01)
        XCTAssertEqual(rect.minX, textView.textContainerOrigin.x + imageLine.minX + InlineImageLayout.contentInset,
                       accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(rect.minY, textView.textContainerOrigin.y + imageLine.minY - 0.5)
        XCTAssertLessThanOrEqual(rect.maxY, textView.textContainerOrigin.y + imageLine.maxY + 0.5)
    }

    // MARK: - 5. 光标进段落露源码

    /// 光标进段落：行高回到正文，`![` 与 alt 字号回到正文字号，那一段不再画图。
    @MainActor
    func testCaretInImageParagraphRevealsSourceAndCollapsesReservation() throws {
        let url = try writePNG(NSSize(width: 400, height: 160), name: "caret2.png")
        let text = "第一段。\n\n![光标](\(relativePath(url)))\n\n最后一段。"
        let (textView, _, coordinator) = makeEditor(text)
        let imageParagraph = try XCTUnwrap(textView.imageParagraphs.first)
        let renderedHeight = try XCTUnwrap(firstLineFrame(textView, at: imageParagraph.paragraphRange.location)).height
        XCTAssertGreaterThan(renderedHeight, 100)

        textView.setSelectedRange(NSRange(location: paragraphStart(text, line: 2) + 4, length: 0))
        coordinator.textViewDidChangeSelection(
            Notification(name: NSTextView.didChangeSelectionNotification, object: textView)
        )

        let height = try XCTUnwrap(firstLineFrame(textView, at: paragraphStart(text, line: 2))).height
        XCTAssertLessThan(height, 60, "光标在那一段时不预留行高")
        XCTAssertEqual(height, try XCTUnwrap(firstLineFrame(textView, at: 0)).height, accuracy: 2,
                       "回到正文行高")
        XCTAssertTrue(textView.imageParagraphs.isEmpty, "光标那一段不画图片")

        let storage = try XCTUnwrap(textView.textStorage)
        let font = storage.attribute(.font, at: paragraphStart(text, line: 2), effectiveRange: nil) as? NSFont
        XCTAssertEqual(font?.pointSize ?? 0.1, Theme.bodySize, accuracy: 0.01, "`![` 露回原字号")
        let alt = (text as NSString).range(of: "光标")
        let altFont = storage.attribute(.font, at: alt.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(altFont?.pointSize ?? 0.1, Theme.bodySize, accuracy: 0.01, "alt 也露回原字号")

        XCTAssertEqual(textView.string, text, "正文一个字符都不许动")
    }

    // MARK: - 6. 渲染态：alt 压掉、正文不变

    @MainActor
    func testRenderedImageCollapsesAltAndKeepsBodyIntact() throws {
        let url = try writePNG(NSSize(width: 320, height: 180), name: "rendered.png")
        let text = "第一段。\n\n![渲染](\(relativePath(url)))\n\n最后一段。"
        let (textView, _, _) = makeEditor(text)
        let storage = try XCTUnwrap(textView.textStorage)

        let alt = (text as NSString).range(of: "渲染")
        let altFont = storage.attribute(.font, at: alt.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(altFont?.pointSize ?? 99, 0.1, accuracy: 0.01, "渲染态 alt 压到 0.1 pt")
        let headFont = storage.attribute(.font, at: paragraphStart(text, line: 2), effectiveRange: nil) as? NSFont
        XCTAssertEqual(headFont?.pointSize ?? 99, 0.1, accuracy: 0.01, "`![` 同样压掉")
        XCTAssertEqual(textView.string, text, "渲染态正文与原文逐字相同")
    }

    /// 远程 / 缺失文件维持现状：alt 文字、链接色，且同一篇里的本地图片照常渲染。
    @MainActor
    func testRemoteAndMissingImagesKeepAltWhileLocalImageRenders() throws {
        let url = try writePNG(NSSize(width: 320, height: 180), name: "mixed.png")
        let text = """
        前言。

        ![远程](https://example.com/photo.png)

        ![缺失](attachments/n-test/not-there.png)

        ![本地](\(relativePath(url)))

        结尾。
        """
        let (textView, _, _) = makeEditor(text)
        let storage = try XCTUnwrap(textView.textStorage)

        XCTAssertEqual(textView.imageParagraphs.count, 1, "只有本地那张画成图片")
        XCTAssertEqual(textView.imageParagraphs.first?.fileURL.lastPathComponent, "mixed.png")

        let remoteAlt = (text as NSString).range(of: "远程")
        let remoteFont = storage.attribute(.font, at: remoteAlt.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(remoteFont?.pointSize ?? 0.1, Theme.bodySize, accuracy: 0.01, "远程图片保留 alt 原字号")
        let remoteColor = storage.attribute(.foregroundColor, at: remoteAlt.location, effectiveRange: nil) as? NSColor
        XCTAssertEqual(remoteColor, Theme.linkText, "alt 仍是链接色")

        let missingAlt = (text as NSString).range(of: "缺失")
        let missingFont = storage.attribute(.font, at: missingAlt.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(missingFont?.pointSize ?? 0.1, Theme.bodySize, accuracy: 0.01, "缺失文件保留 alt")

        let localLine = try XCTUnwrap(firstLineFrame(textView, at: (text as NSString).range(of: "![本地]").location))
        XCTAssertGreaterThan(localLine.height, 100, "本地那张按图片预留行高")
        XCTAssertEqual(textView.string, text)
    }

    /// 没有 vault 根（会话气泡、测试里的旧调用点）时一张都不画，行为与改动前一致。
    @MainActor
    func testWithoutVaultRootNothingRenders() throws {
        let url = try writePNG(NSSize(width: 320, height: 180), name: "novault.png")
        let text = "第一段。\n\n![无根](\(relativePath(url)))\n\n最后一段。"
        let found = InlineImageLayout.paragraphs(
            in: text,
            imageSpans: MarkdownStyler.analyze(text).images,
            vaultRoot: nil,
            maxWidth: 480,
            naturalSize: { _ in NSSize(width: 320, height: 180) }
        )
        XCTAssertTrue(found.isEmpty)
    }

    // MARK: - 7. 点击

    /// 点图片区域：插入点落到该段开头（那段文字压到 ≈ 0 宽，直接点不到字符）。
    @MainActor
    func testClickOnImageMovesCaretToParagraphStart() throws {
        let url = try writePNG(NSSize(width: 400, height: 160), name: "click.png")
        let text = "第一段。\n\n![点击](\(relativePath(url)))\n\n最后一段。"
        let (textView, window, _) = makeEditor(text, caretLine: 0)
        let paragraph = try XCTUnwrap(textView.imageParagraphs.first)
        let line = try XCTUnwrap(firstLineFrame(textView, at: paragraph.paragraphRange.location))
        let rect = InlineImageLayout.imageRect(
            in: line.offsetBy(dx: textView.textContainerOrigin.x, dy: textView.textContainerOrigin.y),
            displaySize: paragraph.displaySize
        )
        let point = textView.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ))
        textView.mouseDown(with: event)
        XCTAssertEqual(textView.selectedRange().location, paragraph.paragraphRange.location)
        XCTAssertEqual(textView.string, text, "点图片不改正文")
    }

    // MARK: - 8. 缓存

    func testImageStoreCachesByPathAndSizeAndClears() throws {
        let url = try writePNG(NSSize(width: 200, height: 100), name: "cache.png")
        let store = InlineImageStore()
        let text = "![缓存](\(relativePath(url)))"
        let paragraph = try XCTUnwrap(
            InlineImageLayout.paragraphs(
                in: text,
                imageSpans: MarkdownStyler.analyze(text).images,
                vaultRoot: vault.url,
                maxWidth: 480,
                naturalSize: { store.naturalSize(for: $0) }
            ).first
        )
        let first = try XCTUnwrap(store.image(for: paragraph, scale: 2))
        let second = try XCTUnwrap(store.image(for: paragraph, scale: 2))
        XCTAssertTrue(first === second, "同一路径 + 同一目标尺寸命中缓存")

        store.clear()
        let third = try XCTUnwrap(store.image(for: paragraph, scale: 2))
        XCTAssertFalse(first === third, "清空后重新解码")
        XCTAssertEqual(third.size.width, paragraph.displaySize.width, accuracy: 0.01)
    }

    // MARK: - 10. 全选 / 撤销

    /// ⌘A 与撤销：正文是唯一真相，图片只是属性与自绘，所以这两件事应当自然成立 —— 但仍要实测。
    @MainActor
    func testSelectAllAndUndoKeepBodyIntact() throws {
        let url = try writePNG(NSSize(width: 320, height: 180), name: "select.png")
        let text = "第一段。\n\n![选中](\(relativePath(url)))\n\n最后一段。"
        let (textView, _, _) = makeEditor(text)

        textView.selectAll(nil)
        XCTAssertEqual(
            textView.selectedRange(),
            NSRange(location: 0, length: (text as NSString).length),
            "⌘A 选中的是整篇原文，长度不变"
        )
        XCTAssertEqual(
            (textView.string as NSString).substring(with: textView.selectedRange()),
            text,
            "选中后拿到的就是原文（⌘C 复制纯文本走同一条字符流，不含任何图片替身）"
        )
        XCTAssertEqual(textView.imageParagraphs.count, 1, "全选不该把图片段落挤出去")

        // 在末尾敲一个字再撤销：正文回到原文，图片段落重新参与绘制。
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        textView.insertText("！", replacementRange: textView.selectedRange())
        XCTAssertNotEqual(textView.string, text)
        NSApp.sendAction(#selector(EditorTextView.undo(_:)), to: textView, from: nil)
        XCTAssertEqual(textView.string, text, "撤销回到原文（图片没在撤销栈里留下任何痕迹）")
        XCTAssertEqual(textView.imageParagraphs.count, 1, "撤销后图片段落照旧渲染")
    }

    // MARK: - 7. 像素级：真的画出来了，而且没上下颠倒

    /// 上红下黑的两色 PNG（两色差得越远，抗锯齿与色彩管理越不容易把判定搞糊）。
    private func twoTonePNG(_ size: NSSize) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(calibratedRed: 0.90, green: 0.10, blue: 0.10, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: size.width, height: size.height / 2)).fill()
        NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.10, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    /// 把视图画进一张离屏位图，返回位图与「视图坐标 → 位图像素」的换算系数。
    ///
    /// 位图用的是**非 flipped** 的 `NSGraphicsContext`，所以先把 CTM 竖过来，
    /// 之后视图里 y=0（顶部）对应位图第 0 行；`colorAt` 的 y 也用行号读（0 = 顶行）。
    @MainActor
    private func snapshot(_ view: NSView) throws -> (rep: NSBitmapImageRep, scale: CGFloat) {
        let scale: CGFloat = 2
        let size = view.bounds.size
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(ceil(size.width * scale)),
            pixelsHigh: Int(ceil(size.height * scale)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.translateBy(x: 0, y: CGFloat(rep.pixelsHigh))
        context.cgContext.scaleBy(x: scale, y: -scale)
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()

        if ProcessInfo.processInfo.environment["SILVICS_DUMP_PAINT"] != nil,
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: "/tmp/img-paint.png"))
        }
        return (rep, scale)
    }

    /// 位图某点的 sRGB 分量（`colorAt` 的行号，0 = 顶行）。
    private func rgb(_ rep: NSBitmapImageRep, x: CGFloat, y: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let color = rep.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.sRGB) ?? .white
        return (color.redComponent, color.greenComponent, color.blueComponent)
    }

    /// 画出来且方向对：图片区域是红的在上、黑的在下；区域上方仍是纸面。
    @MainActor
    func testRenderedImageIsPaintedUpright() throws {
        let dir = vault.url.appendingPathComponent("attachments/n-test", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("two-tone.png")
        try twoTonePNG(NSSize(width: 200, height: 120)).write(to: url)

        let text = "第一段。\n\n![双色](\(relativePath(url)))\n\n最后一段。"
        let (textView, window, _) = makeEditor(text)
        textView.layoutSubtreeIfNeeded()

        let paragraph = try XCTUnwrap(textView.imageParagraphs.first, "这一段应被认成图片段落")
        let line = try XCTUnwrap(firstLineFrame(textView, at: paragraph.paragraphRange.location))
        let origin = textView.textContainerOrigin
        let box = InlineImageLayout.imageRect(
            in: line.offsetBy(dx: origin.x, dy: origin.y),
            displaySize: paragraph.displaySize
        )

        let (rep, scale) = try snapshot(textView)
        // 视图坐标 → 位图行号：y=0 是视图顶部，位图第 0 行也是顶部，直接乘倍率。
        let midX = box.midX * scale
        let topY = (box.minY + box.height * 0.25) * scale
        let bottomY = (box.minY + box.height * 0.75) * scale
        let aboveY = max(0, (box.minY - 6) * scale)

        let top = rgb(rep, x: midX, y: topY)
        let bottom = rgb(rep, x: midX, y: bottomY)
        let above = rgb(rep, x: midX, y: aboveY)

        XCTAssertGreaterThan(top.r, 0.6, "图片上半应是红的（画了，且没被圆角裁掉中心）")
        XCTAssertLessThan(top.g, 0.5)
        XCTAssertLessThan(bottom.r, 0.4, "图片下半应是黑的：没上下颠倒")
        XCTAssertLessThan(bottom.g, 0.4)
        XCTAssertGreaterThan(abs(top.r - bottom.r), 0.3, "上下两半颜色应当明显不同")
        XCTAssertGreaterThan(above.r, 0.6, "图片矩形上方是纸面，不该被图片盖住")
        XCTAssertEqual(textView.string, text, "画图的代价不能是改正文")
        _ = window
    }
}

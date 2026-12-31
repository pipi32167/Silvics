import AppKit
import SwiftUI
import XCTest
@testable import Silvics

/// issue #115：剪藏只读交互与文字呈现。
///
/// 覆盖：
/// - 剪藏阅读版 / 大纲支持 1–6 级标题；概念笔记与日记仍是 S03（1–3 级）。
/// - 渲染态隐藏 Markdown 反斜杠转义（`\[1\]` 显示为 `[1]`），源码 / 代码 / 链接 /
///   选区与偏移都不受影响。
/// - 剪藏三档只读：Space 下翻 85%、Shift+Space 上翻 85%，到边界停止；编辑 / 组字 / 按钮 /
///   搜索 / 批注 / AI 焦点不被抢。
@MainActor
final class Issue115ReaderTests: XCTestCase {

    private var vault: TempVault!
    private var db: AppDatabase!
    private var repo: GRDBNoteRepository!
    private var app: AppState!
    private var savedTheme: AppearanceSettings!
    private var windows: [NSWindow] = []

    override func setUpWithError() throws {
        savedTheme = Theme.appearance
        Theme.apply(AppearanceSettings())
        EditorStylePlan.reset()
        vault = TempVault("issue115-reader")
        db = try AppDatabase.makeInMemory()
        repo = vault.repo(db)
        app = AppState(repo: repo, appearance: AppearanceSettings())
        // 固定隔离 appearance，避免读本机真实偏好；断言侧与编辑区同源。
        Theme.apply(app.appearance)
    }

    override func tearDown() {
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        Theme.apply(savedTheme)
        EditorStylePlan.reset()
        app = nil
        repo = nil
        db = nil
        vault = nil
    }

    // MARK: - 夹具

    private let headingBody = """
    ## 二级标题

    正文一段，含 `行内代码`。

    #### 四级标题

    ##### 五级标题

    ###### 六级标题
    """

    private let escapeBody = """
    正文里的脚注编号写作 \\[1\\] 与 \\[2\\]，阅读版显示为方括号 [1]、[2]。

    行内代码 `\\[代码\\]` 原样保留。

    ```swift
    // 代码块里的 \\[1\\] 原样保留
    let marker = "\\[1\\]"
    ```

    \\[1\\] 出自大卫·哈维的《新自由主义简史》，脚注正文。
    """

    private func makeClip(title: String = "剪藏渲染演示", body: String) throws -> Note {
        try repo.createClip(ClipDraft(
            url: "https://example.com/issue-115-\(UUID().uuidString)",
            title: title,
            sourceTitle: title,
            site: "示例站点",
            author: "示例作者",
            published: "2026-12-30",
            body: body,
            summary: "示例摘要",
            tags: ["阅读"],
            status: .unread,
            aiState: .done
        ))
    }

    private func makeLongBody() -> String {
        var lines: [String] = []
        for index in 1...120 {
            lines.append("第 \(index) 段：剪藏正文用来撑出可滚动的长文，每段两行左右，确保一屏装不下。")
        }
        return lines.joined(separator: "\n\n")
    }

    private func pump(_ seconds: TimeInterval = 0.15) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func findEditor(in view: NSView) -> EditorTextView? {
        if let editor = view as? EditorTextView { return editor }
        for sub in view.subviews {
            if let found = findEditor(in: sub) { return found }
        }
        return nil
    }

    private func findScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.documentView is EditorTextView { return scroll }
        for sub in view.subviews {
            if let found = findScroll(in: sub) { return found }
        }
        return nil
    }

    private struct HostedClip {
        let window: NSWindow
        let textView: EditorTextView
        let scroll: NSScrollView
    }

    /// 在屏幕外窗口里挂真实的 `ClipReaderView`（含三档状态与阅读版渲染）。
    private func hostClipReader(
        note: Note,
        mode: ClipReadingMode = .reader,
        width: CGFloat = 640,
        height: CGFloat = 480,
        editing: Bool = false,
        state: AppState? = nil
    ) throws -> HostedClip {
        let target = state ?? app!
        target.select(note.id)
        target.enterClipReadingMode(mode)
        if editing { target.beginClipBodyEdit() }
        let host = ClipReaderHost(app: target, noteId: note.id).environmentObject(target)
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: width, height: height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: host)
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.contentView = hosting
        window.orderFront(nil)
        windows.append(window)
        pump(0.3)
        hosting.layoutSubtreeIfNeeded()
        pump(0.1)
        guard let textView = findEditor(in: hosting),
              let scroll = findScroll(in: hosting) else {
            throw NSError(domain: "Issue115ReaderTests", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "找不到剪藏编辑器"
            ])
        }
        scroll.hasVerticalScroller = false
        if let manager = textView.textLayoutManager {
            manager.ensureLayout(for: manager.documentRange)
        }
        pump(0.1)
        scroll.layoutSubtreeIfNeeded()
        pump(0.1)
        return HostedClip(window: window, textView: textView, scroll: scroll)
    }

    private func isZeroWidthHidden(_ textView: EditorTextView, at index: Int) -> Bool {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return false }
        let kern = storage.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat
        let color = storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
        return (kern ?? 0) < 0 && (color?.alphaComponent ?? 1) < 0.01
    }

    private func isVisible(_ textView: EditorTextView, at index: Int) -> Bool {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return false }
        let kern = storage.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat
        let color = storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
        return (kern ?? 0) >= 0 && (color?.alphaComponent ?? 1) > 0.05
    }

    private func fontSize(_ textView: EditorTextView, at index: Int) -> CGFloat? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return (storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.pointSize
    }

    private func fontName(_ textView: EditorTextView, at index: Int) -> String? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return (storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.fontName
    }

    private func index(of needle: String, in text: String) -> Int {
        let range = (text as NSString).range(of: needle)
        XCTAssertNotEqual(range.location, NSNotFound, "夹具里找不到：\(needle)")
        return range.location
    }

    private func spaceEvent(window: NSWindow, shift: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: shift ? [.shift] : [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ))
    }

    private func sendSpace(_ textView: EditorTextView, window: NSWindow, shift: Bool = false) throws {
        let event = try spaceEvent(window: window, shift: shift)
        window.makeFirstResponder(textView)
        textView.keyDown(with: event)
        pump(0.05)
    }

    private func scrollY(_ scroll: NSScrollView) -> CGFloat {
        scroll.contentView.bounds.origin.y
    }

    // MARK: - 标题：剪藏 1–6 级

    /// 剪藏阅读版：`####` / `#####` / `######` 按标题排字，前缀压宽；正文是标题字号，不是正文字号。
    func testClipReaderRendersLevelFourToSixHeadings() throws {
        let clip = try makeClip(body: headingBody)
        let hosted = try hostClipReader(note: clip, mode: .reader)
        let text = hosted.textView.string

        for level in 4...6 {
            let marker = String(repeating: "#", count: level) + " "
            let markerIndex = index(of: marker, in: text)
            let contentIndex = markerIndex + (marker as NSString).length
            let expected = Theme.headingFont(level: level)
            XCTAssertEqual(
                fontName(hosted.textView, at: contentIndex), expected.fontName,
                "剪藏阅读版 \(level) 级标题正文应用标题字重（\(expected.fontName)）"
            )
            XCTAssertEqual(
                fontSize(hosted.textView, at: contentIndex) ?? 0, expected.pointSize, accuracy: 0.01,
                "剪藏阅读版 \(level) 级标题正文字号"
            )
            XCTAssertTrue(
                isZeroWidthHidden(hosted.textView, at: markerIndex),
                "剪藏阅读版 \(level) 级标题前缀 `#` 应压宽隐藏"
            )
            XCTAssertFalse(
                isZeroWidthHidden(hosted.textView, at: contentIndex),
                "\(level) 级标题正文不能被压宽"
            )
        }
        XCTAssertGreaterThan(
            Theme.headingFont(level: 4).pointSize, Theme.bodyFont.pointSize,
            "夹具前提：四级标题字号应大于正文"
        )
        XCTAssertEqual(hosted.textView.string, headingBody, "正文一个字都不改")
    }

    /// 概念笔记与日记仍是 S03：只认 1–3 级，`####` 当段落。
    func testNotesKeepS03HeadingLimit() {
        let text = "## 二级\n\n#### 四级\n"
        let plan = EditorStylePlan.plan(for: text)
        XCTAssertEqual(plan.spans.headings.map(\.level), [2], "默认计划只收 1–3 级（S03）")
        XCTAssertTrue(
            MarkdownStyler.analyze("#### 深").headings.isEmpty,
            "默认 analyze 仍只认 1–3 级"
        )
        XCTAssertTrue(MarkdownStyler.scan("#### 深").headings.isEmpty, "逐行扫描仍只认 1–3 级")
    }

    // MARK: - 反斜杠转义：渲染态显示 [1]

    /// 阅读版隐藏 `\[` / `\]` 的反斜杠（字符仍在、宽度为 0），显示成 `[1]`；正文不改。
    func testClipReaderHidesEscapedBackslashInReaderMode() throws {
        let clip = try makeClip(body: escapeBody)
        let hosted = try hostClipReader(note: clip, mode: .reader)
        let text = hosted.textView.string
        XCTAssertEqual(text, escapeBody, "正文一字不改（偏移保持不变）")

        // 正文段里的 \[1\] 与 \[2\]：反斜杠藏起来，方括号与数字可见。
        let escaped = try XCTUnwrap(
            (text as NSString).range(of: "\\[1\\]").location != NSNotFound
                ? (text as NSString).range(of: "\\[1\\]") : nil
        )
        XCTAssertTrue(isZeroWidthHidden(hosted.textView, at: escaped.location), "`\\[` 的反斜杠应压宽不可见")
        XCTAssertTrue(isVisible(hosted.textView, at: escaped.location + 1), "`[` 应可见")
        XCTAssertTrue(isVisible(hosted.textView, at: escaped.location + 2), "`1` 应可见")
        XCTAssertTrue(isZeroWidthHidden(hosted.textView, at: escaped.location + 3), "`\\]` 的反斜杠应压宽不可见")

        let second = (text as NSString).range(of: "\\[2\\]")
        XCTAssertNotEqual(second.location, NSNotFound)
        XCTAssertTrue(isZeroWidthHidden(hosted.textView, at: second.location))
        XCTAssertTrue(isVisible(hosted.textView, at: second.location + 1))

        // 段首那条 `\[1\] 出自…`：反斜杠同样藏起来。
        let footnote = (text as NSString).range(of: "\\[1\\] 出自")
        XCTAssertNotEqual(footnote.location, NSNotFound)
        XCTAssertTrue(isZeroWidthHidden(hosted.textView, at: footnote.location), "脚注行首的转义也应隐藏")
        XCTAssertTrue(isVisible(hosted.textView, at: footnote.location + 1))
    }

    /// 行内代码与代码块里的反斜杠是内容，必须原样可见（不能被当成转义藏掉）。
    func testClipReaderKeepsCodeBackslashesVisible() throws {
        let clip = try makeClip(body: escapeBody)
        let hosted = try hostClipReader(note: clip, mode: .reader)
        let text = hosted.textView.string

        let inline = index(of: "`\\[代码\\]`", in: text) + 1
        XCTAssertTrue(isVisible(hosted.textView, at: inline), "行内代码里的反斜杠要可见")
        XCTAssertTrue(isVisible(hosted.textView, at: inline + 4), "行内代码里的 `\\]` 也要可见")

        let block = index(of: "// 代码块里的 \\[1\\]", in: text) + ("// 代码块里的 " as NSString).length
        XCTAssertTrue(isVisible(hosted.textView, at: block), "代码块里的反斜杠要可见")
        let string = index(of: "let marker = \"\\[1\\]\"", in: text) + ("let marker = \"" as NSString).length
        XCTAssertTrue(isVisible(hosted.textView, at: string), "代码块字符串里的反斜杠要可见")
    }

    /// Markdown 档保留源码：反斜杠转义原样显示。
    func testClipReaderMarkdownModeKeepsSourceEscapes() throws {
        let clip = try makeClip(body: escapeBody)
        let hosted = try hostClipReader(note: clip, mode: .markdown)
        let text = hosted.textView.string
        let escaped = index(of: "\\[1\\]", in: text)
        XCTAssertTrue(isVisible(hosted.textView, at: escaped), "Markdown 档要露出源码转义")
        XCTAssertTrue(isVisible(hosted.textView, at: escaped + 3))
        XCTAssertEqual(text, escapeBody)
    }

    // MARK: - 只读翻页：Space / Shift+Space

    /// 阅读版只读：Space 下翻 85% 视口，不是整页；到顶部 / 底部停住。
    func testClipReaderSpacePagesDownEightyFivePercent() throws {
        let body = makeLongBody()
        let clip = try makeClip(body: body)
        let hosted = try hostClipReader(note: clip, mode: .reader)
        let viewport = hosted.scroll.contentView.bounds.height
        XCTAssertGreaterThan(viewport, 100, "夹具前提：有可见视口")
        let maxY = max(0, hosted.textView.frame.height - viewport)
        XCTAssertGreaterThan(maxY, viewport * 2, "夹具前提：长文要能翻好几页")

        XCTAssertEqual(scrollY(hosted.scroll), 0, accuracy: 0.5, "起点在顶部")
        try sendSpace(hosted.textView, window: hosted.window)

        let expected = min(viewport * 0.85, maxY)
        XCTAssertEqual(scrollY(hosted.scroll), expected, accuracy: 1.0, "Space 下翻 85% 视口")

        // 一直按 Space：到边界停住，不越过底。
        for _ in 0..<40 { try sendSpace(hosted.textView, window: hosted.window) }
        XCTAssertEqual(scrollY(hosted.scroll), maxY, accuracy: 1.0, "到底停住")
        try sendSpace(hosted.textView, window: hosted.window)
        XCTAssertEqual(scrollY(hosted.scroll), maxY, accuracy: 1.0, "到底后再按不动")
    }

    /// Shift+Space 上翻 85% 视口；到顶停住。
    func testClipReaderShiftSpacePagesUpAndStopsAtTop() throws {
        let body = makeLongBody()
        let clip = try makeClip(body: body)
        let hosted = try hostClipReader(note: clip, mode: .reader)
        let viewport = hosted.scroll.contentView.bounds.height
        let maxY = max(0, hosted.textView.frame.height - viewport)

        // 先按两次 Space 离开顶部。
        try sendSpace(hosted.textView, window: hosted.window)
        try sendSpace(hosted.textView, window: hosted.window)
        let before = scrollY(hosted.scroll)
        XCTAssertGreaterThan(before, viewport, "夹具前提：已在第二页以后")

        try sendSpace(hosted.textView, window: hosted.window, shift: true)
        XCTAssertEqual(scrollY(hosted.scroll), before - viewport * 0.85, accuracy: 1.0, "Shift+Space 上翻 85%")

        for _ in 0..<40 { try sendSpace(hosted.textView, window: hosted.window, shift: true) }
        XCTAssertEqual(scrollY(hosted.scroll), 0, accuracy: 1.0, "到顶停住")
        XCTAssertLessThanOrEqual(scrollY(hosted.scroll), maxY)
    }

    /// 三档都只读（Markdown 档只读也能翻）；翻页不改正文、不动选区。
    func testClipReaderMarkdownModeSpacePagesAndKeepsSelection() throws {
        let body = makeLongBody()
        let clip = try makeClip(body: body)
        let hosted = try hostClipReader(note: clip, mode: .markdown)
        let viewport = hosted.scroll.contentView.bounds.height
        let selection = NSRange(location: 6, length: 12)
        hosted.textView.setSelectedRange(selection)

        try sendSpace(hosted.textView, window: hosted.window)
        XCTAssertEqual(scrollY(hosted.scroll), viewport * 0.85, accuracy: 1.0, "Markdown 档只读也要能翻页")
        XCTAssertEqual(hosted.textView.selectedRange(), selection, "翻页不动选区")
        XCTAssertEqual(hosted.textView.string, body, "翻页不改正文")
    }

    /// 编辑态：Space 不翻页（让位给输入法 / 正常输入），Shift+Space 也不拦。
    func testClipReaderEditingDoesNotPage() throws {
        let body = makeLongBody()
        let clip = try makeClip(body: body)
        let hosted = try hostClipReader(note: clip, mode: .reader, editing: true)
        XCTAssertTrue(hosted.textView.isEditable, "夹具前提：编辑态可写")
        // 进入编辑态时插入点继承自阅读视图的选区（可能在文末）；先把插入点放到开头，
        // 避免 `makeFirstResponder` 把视图滚到文末，干扰「Space 有没有翻页」的判定。
        hosted.textView.setSelectedRange(NSRange(location: 0, length: 0))
        hosted.window.makeFirstResponder(hosted.textView)
        hosted.scroll.contentView.scroll(to: .zero)
        hosted.scroll.reflectScrolledClipView(hosted.scroll.contentView)
        pump(0.05)
        XCTAssertEqual(scrollY(hosted.scroll), 0, accuracy: 0.5)
        try sendSpace(hosted.textView, window: hosted.window)
        XCTAssertEqual(scrollY(hosted.scroll), 0, accuracy: 1.0, "编辑态 Space 不翻页")
        XCTAssertEqual(
            hosted.textView.string, " " + body,
            "编辑态 Space 在可见插入点真实插入一个空格，不是翻页"
        )
        XCTAssertEqual(app.clipDraftBody, " " + body, "插入的空格进入编辑草稿")
    }

    // MARK: - 三档只读翻页的焦点闸门

    /// 按钮 / 文本输入 / 可编辑正文 / 组字态都不接翻页键；只读剪藏正文才接。
    func testClipReaderPagingFocusGuards() throws {
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: 400, height: 280),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        windows.append(window)
        let button = NSButton(title: "按钮", target: nil, action: nil)
        button.frame = NSRect(x: 20, y: 20, width: 100, height: 28)
        window.contentView?.addSubview(button)
        window.makeFirstResponder(button)
        XCTAssertFalse(ClipReaderPaging.canStartPaging(in: window), "按钮聚焦时 Space 应激活按钮，不翻页")
        let event = try spaceEvent(window: window)
        if let result = ClipReaderPaging.handle(event, in: window, isEditing: false) {
            XCTAssertTrue(result === event, "按钮聚焦时翻页层不消费事件")
        } else {
            XCTFail("按钮聚焦时翻页层不该消费 Space")
        }

        let field = NSSearchField(frame: NSRect(x: 20, y: 60, width: 160, height: 24))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        XCTAssertFalse(ClipReaderPaging.canStartPaging(in: window), "搜索框聚焦时 Space 是输入")

        let editable = EditorTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        editable.isEditable = true
        editable.readOnlyPagingEnabled = true
        window.contentView?.addSubview(editable)
        window.makeFirstResponder(editable)
        XCTAssertFalse(ClipReaderPaging.canStartPaging(in: window), "编辑中的剪藏正文不接管 Space")

        editable.isEditable = false
        window.makeFirstResponder(editable)
        XCTAssertTrue(ClipReaderPaging.canStartPaging(in: window), "只读剪藏正文可以接翻页键")
        editable.readOnlyPagingEnabled = false
        XCTAssertFalse(ClipReaderPaging.canStartPaging(in: window), "开关未开的只读正文（非剪藏）不接管")

        let marked = MarkedTextResponder()
        window.makeFirstResponder(marked)
        XCTAssertFalse(ClipReaderPaging.canStartPaging(in: window), "中文组字期间 Space 选候选，不翻页")
    }

    /// 焦点在列表（不是正文）时 Space 仍翻当前剪藏；隐藏页签里的旧编辑器不抢翻页。
    func testClipReaderPagingWithListFocusAndHiddenEditors() throws {
        let clip = try makeClip(body: makeLongBody())
        let hosted = try hostClipReader(note: clip, mode: .reader)
        let viewport = hosted.scroll.contentView.bounds.height

        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 120, height: 80))
        hosted.window.contentView?.addSubview(table)
        hosted.window.makeFirstResponder(table)
        XCTAssertTrue(ClipReaderPaging.canStartPaging(in: hosted.window), "列表焦点不拦剪藏翻页")
        let event = try spaceEvent(window: hosted.window)
        XCTAssertNil(
            ClipReaderPaging.handle(event, in: hosted.window, isEditing: false),
            "列表选中后按 Space 仍由剪藏翻页层消费"
        )
        XCTAssertEqual(scrollY(hosted.scroll), viewport * 0.85, accuracy: 1.0)

        // 隐藏容器里的只读编辑器不能被 findEditor 当成正文。
        let hiddenWindow = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: 400, height: 280),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        hiddenWindow.isReleasedWhenClosed = false
        windows.append(hiddenWindow)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let hiddenEditor = EditorTextView(usingTextLayoutManager: true)
        hiddenEditor.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        hiddenEditor.readOnlyPagingEnabled = true
        hiddenEditor.isEditable = false
        container.addSubview(hiddenEditor)
        container.isHidden = true
        hiddenWindow.contentView?.addSubview(container)
        XCTAssertNil(
            ClipReaderPaging.readerTextView(in: hiddenWindow),
            "隐藏页签里的只读编辑器不参与翻页"
        )
        container.isHidden = false
        XCTAssertNotNil(ClipReaderPaging.readerTextView(in: hiddenWindow), "可见后才被选中")
    }

    /// Markdown 档本身也认 1–6 级标题（源文仍可读可改）。
    func testClipMarkdownModeRendersLevelFourToSixHeadings() throws {
        let clip = try makeClip(body: headingBody)
        let hosted = try hostClipReader(note: clip, mode: .markdown)
        let text = hosted.textView.string
        for level in 4...6 {
            let marker = String(repeating: "#", count: level) + " "
            let markerIndex = index(of: marker, in: text)
            let contentIndex = markerIndex + (marker as NSString).length
            let expected = Theme.headingFont(level: level)
            XCTAssertEqual(
                fontSize(hosted.textView, at: contentIndex) ?? 0, expected.pointSize, accuracy: 0.01,
                "Markdown 档 \(level) 级标题正文按标题字阶排"
            )
            XCTAssertTrue(isVisible(hosted.textView, at: markerIndex), "Markdown 档保留源码前缀")
        }
    }

    /// 原版补抓文案与资料页「补抓原版」按钮同一口径：会补正文图片，不只更新快照。
    func testClipOriginalHelpMatchesBackfillBehavior() {
        XCTAssertTrue(ClipOriginalCopy.refreshHelp.contains("原版快照"))
        XCTAssertTrue(ClipOriginalCopy.refreshHelp.contains("图片存到本地"))
        XCTAssertFalse(ClipOriginalCopy.refreshHelp.contains("只更新原版快照"))
        XCTAssertTrue(ClipOriginalCopy.missingReason.contains("正文文字不受影响"))
    }

    /// 原版快照：Space 下翻 85%、Shift+Space 上翻到顶停住，且不离开隔离视图。
    func testClipOriginalSnapshotPagesWithKeyboardGuard() async throws {
        let clip = try makeClip(body: "离线原版正文。")
        let longHTML = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>快照翻页测试</title>
        <style>body{margin:0;padding:24px;font-family:-apple-system} p{height:60px}</style></head>
        <body>\(String(repeating: "<p>离线原版段落，用来看翻页是否保留上一页尾部。</p>", count: 80))</body></html>
        """
        try ClipSnapshotStore.save(html: longHTML, noteID: clip.id, vaultURL: vault.url)

        app.select(clip.id)
        app.enterClipReadingMode(.original)
        let host = ClipReaderHost(app: app, noteId: clip.id).environmentObject(app)
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: 640, height: 480),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: host)
        hosting.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        window.contentView = hosting
        window.orderFront(nil)
        windows.append(window)
        try await Task.sleep(nanoseconds: 200_000_000)

        var snapshot: ClipSnapshotWebView?
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
            if let found = findSnapshot(in: hosting), found.title == "快照翻页测试" {
                snapshot = found
                break
            }
        }
        let view = try XCTUnwrap(snapshot, "原版隔离快照视图应加载完成")
        let innerHeightValue = try await view.evaluateJavaScript("window.innerHeight") as? NSNumber
        let innerHeight = try XCTUnwrap(innerHeightValue).doubleValue
        XCTAssertGreaterThan(innerHeight, 100, "夹具前提：有可见视口")
        let initialValue = try await view.evaluateJavaScript("window.scrollY") as? NSNumber
        let initial = try XCTUnwrap(initialValue).doubleValue
        XCTAssertEqual(initial, 0, accuracy: 1.0, "起始在顶部")

        let down = try spaceEvent(window: window)
        let consumed = ClipReaderPaging.handle(down, in: window, isEditing: false)
        XCTAssertNil(consumed, "原版快照只读，Space 由翻页层消费")
        var afterDown = 0.0
        for _ in 0..<20 {
            try await Task.sleep(nanoseconds: 50_000_000)
            afterDown = (try await view.evaluateJavaScript("window.scrollY") as? NSNumber)?.doubleValue ?? 0
            if afterDown > 1 { break }
        }
        XCTAssertEqual(afterDown, innerHeight * 0.85, accuracy: 3.0, "原版 Space 下翻 85% 视口，保留尾部")

        let up = try spaceEvent(window: window, shift: true)
        XCTAssertNil(ClipReaderPaging.handle(up, in: window, isEditing: false))
        var afterUp = afterDown
        for _ in 0..<20 {
            try await Task.sleep(nanoseconds: 50_000_000)
            afterUp = (try await view.evaluateJavaScript("window.scrollY") as? NSNumber)?.doubleValue ?? 0
            if afterUp < afterDown - 1 { break }
        }
        XCTAssertLessThan(afterUp, afterDown, "Shift+Space 向上翻")
        XCTAssertEqual(afterUp, max(0, afterDown - innerHeight * 0.85), accuracy: 3.0)

        // 到顶后再按 Shift+Space 停在 0，不出现负偏移。
        _ = ClipReaderPaging.handle(
            try spaceEvent(window: window, shift: true), in: window, isEditing: false
        )
        for _ in 0..<15 {
            try await Task.sleep(nanoseconds: 50_000_000)
            afterUp = (try await view.evaluateJavaScript("window.scrollY") as? NSNumber)?.doubleValue ?? 0
            if afterUp <= 0.5 { break }
        }
        XCTAssertEqual(afterUp, 0, accuracy: 1.0, "到顶停住")
    }

    // MARK: - 新 / 旧剪藏文件都能渲染

    /// 旧剪藏文件（schema 1、没有 issue #115 新增字段）按原样读回后，也走同一套标题与转义渲染。
    func testLegacyClipFileStillRendersHeadingsAndEscapes() throws {
        let id = "n115legacy"
        let file = vault.url.appendingPathComponent("clips/\(id).md")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let raw = """
        ---
        schema: 1
        id: \(id)
        type: clip
        title: 旧版剪藏
        status: seedling
        created: 2026-12-30T00:00:00.000Z
        updated: 2026-12-30T00:00:00.000Z
        clip:
          clipStatus: unread
        ---
        \(headingBody)

        \(escapeBody)
        """
        try raw.write(to: file, atomically: true, encoding: .utf8)
        let decoded = try VaultFormat.decode(raw)
        _ = try repo.importVaultNotes([decoded])
        let note = try XCTUnwrap(try repo.clip(id: id))
        let hosted = try hostClipReader(note: note, mode: .reader)
        let text = hosted.textView.string
        let four = index(of: "#### 四级标题", in: text) + 5
        let expected = Theme.headingFont(level: 4)
        XCTAssertEqual(fontSize(hosted.textView, at: four) ?? 0, expected.pointSize, accuracy: 0.01)
        let escaped = index(of: "\\[1\\]", in: text)
        XCTAssertTrue(isZeroWidthHidden(hosted.textView, at: escaped))
        XCTAssertEqual(text, note.body, "旧文件正文一张字都不改")
    }

    /// 真实粘贴链路：在新建剪藏「粘贴正文」的 TextEditor 里放进多行纯文本 → \(ingestPaste) → 保存 →
    /// 从 vault 重新打开，换行与空行都保留（不是只测 `ClipIngest` 纯函数）。
    func testPastedPlainTextKeepsNewlinesAndReopens() async throws {
        let original = ProcessInfo.processInfo.environment["SILVICS_CLIP_PASTE"]
        setenv("SILVICS_CLIP_PASTE", "占位", 1)
        NewClipSheet.debugAutosaveAfterPaste = false
        defer {
            NewClipSheet.debugAutosaveAfterPaste = false
            if let original { setenv("SILVICS_CLIP_PASTE", original, 1) } else { unsetenv("SILVICS_CLIP_PASTE") }
        }

        let host = NewClipSheet().environmentObject(app)
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: 700, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: host)
        hosting.frame = NSRect(x: 0, y: 0, width: 700, height: 620)
        window.contentView = hosting
        window.orderFront(nil)
        windows.append(window)
        try await Task.sleep(nanoseconds: 350_000_000)

        let body = "第一行\r\n第二行\n\n第三段：保留空行\n第四行"
        let expected = "第一行\n第二行\n\n第三段：保留空行\n第四行"
        let textView = try XCTUnwrap(findPlainTextView(in: hosting), "粘贴正文输入框应已出现")
        window.makeFirstResponder(textView)
        NewClipSheet.debugAutosaveAfterPaste = true
        textView.setSelectedRange(NSRange(location: 0, length: (textView.string as NSString).length))
        textView.insertText(body, replacementRange: NSRange(location: NSNotFound, length: 0))
        // 真实输入栈在替换文本后会发 didChangeText；从 NSTextView 直接调用时要补这一步，
        // 让 SwiftUI TextEditor 的绑定与 `onChange(of: pastedBody)` 收到新正文。
        textView.didChangeText()
        XCTAssertEqual(textView.string, body, "输入框收到多行纯文本")

        let deadline = Date().addingTimeInterval(6)
        var saved: Note?
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
            if let first = app.clipSummaries.first,
               let candidate = try? repo.clip(id: first.id),
               candidate.body.contains("第一行") {
                saved = candidate
                break
            }
        }
        let note = try XCTUnwrap(saved, "应通过真实 ingestPaste + save 落一篇剪藏；现有剪藏=\(app.clipSummaries.map(\.title))")
        XCTAssertEqual(note.body, expected, "粘贴正文的 CRLF 归一为换行，空行与段落都保留")
        XCTAssertFalse(
            ClipSnapshotStore.exists(noteID: note.id, vaultURL: vault.url),
            "粘贴正文没有网页原版，不伪造快照"
        )

        // 从 vault 文件重新读回（模拟重开 App）。
        let file = vault.url.appendingPathComponent("clips/\(note.id).md")
        let raw = try String(contentsOf: file, encoding: .utf8)
        let decoded = try VaultFormat.decode(raw)
        XCTAssertEqual(decoded.body, expected, "vault 写读后换行保留")
        let reopenedDB = try AppDatabase.makeInMemory()
        let reopenedRepo = vault.repo(reopenedDB)
        _ = try reopenedRepo.importVaultNotes([decoded])
        let reopened = try XCTUnwrap(try reopenedRepo.clip(id: note.id))
        XCTAssertEqual(reopened.body, expected)

        let reopenedApp = AppState(repo: reopenedRepo, appearance: AppearanceSettings())
        let hosted = try hostClipReader(note: reopened, mode: .reader, state: reopenedApp)
        XCTAssertEqual(hosted.textView.string, expected, "重开后阅读视图里换行与空行仍在")
    }

    /// 找 TextEditor 里的正文 NSTextView（排除窗口的字段编辑器与剪藏只读编辑器）。
    private func findPlainTextView(in view: NSView) -> NSTextView? {
        if let scroll = view as? NSScrollView, let text = scroll.documentView as? NSTextView,
           !text.isFieldEditor, !(text is EditorTextView) {
            return text
        }
        for sub in view.subviews {
            if let found = findPlainTextView(in: sub) { return found }
        }
        return nil
    }

    private func findSnapshot(in view: NSView) -> ClipSnapshotWebView? {
        if let snapshot = view as? ClipSnapshotWebView { return snapshot }
        for sub in view.subviews {
            if let found = findSnapshot(in: sub) { return found }
        }
        return nil
    }
}

// MARK: - 宿主视图

@MainActor
private struct ClipReaderHost: View {
    @ObservedObject var app: AppState
    let noteId: String

    var body: some View {
        if let note = app.current, note.id == noteId {
            ClipReaderView(note: note, showsSourceBar: false)
        } else {
            EmptyView()
        }
    }
}

// MARK: - 测试辅助

/// 组字中的第一响应者：只给 `ClipReaderPaging.canStartPaging` 的 `hasMarkedText` 闸门用。
@MainActor
private final class MarkedTextResponder: NSResponder, NSTextInputClient {
    func insertText(_ string: Any, replacementRange: NSRange) {}
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {}
    func unmarkText() {}
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func markedRange() -> NSRange { NSRange(location: 0, length: 1) }
    func hasMarkedText() -> Bool { true }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect { .zero }
    func characterIndex(for point: NSPoint) -> Int { 0 }
}

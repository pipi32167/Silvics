import AppKit
import XCTest
@testable import Silvics

/// issue #61 元素增删改矩阵：对每一类「可能被压宽 / 折叠」的元素，真跑
/// ①放进插入点（`characterIndexForInsertion` 落点与方向键两条路径）②打字 ③退格 ④前向删除，
/// 断言「元素没有被改成半截」「光标没有落在看不见的位置」。
///
/// 三类结论分开写：
/// - 参与折叠前缀吸附的（列表 / 待办 / 引用 / 标题 / 缩进）：插入点归到正文起点、退格整段删（issue #61）；
/// - 不参与的（围栏行、表格行、行内标记、链接、标签、分隔线）：插入点照常能进，
///   它们是「光标落进来就露源码」的那一套（S62 / S65 / S66 / S67），本文件只盯它别被吸附改动；
/// - 现状与文档不符的，用例名里带 `ForNow` / 注释标 `❗待修`，原样钉住，不在本批改。
///
/// 「修复前」的对照由 `Issue61MatrixBeforeTests`（同批临时文件）在旧实现上跑出，
/// 结果见 `/tmp/reports/silvics-61-marks/report.md` 的矩阵表。
final class Issue61ElementMatrixTests: XCTestCase {

    // MARK: - 工具

    @MainActor
    private func makeEditor(
        _ text: String
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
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
            onChange: { _ in },
            completionProvider: { _, _ in [] },
            onCreateNote: { _ in nil },
            onOpenLink: { _ in }
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 字符 `index` 在视图坐标里的点。
    @MainActor
    private func point(forCharacterAt index: Int, in textView: EditorTextView) -> NSPoint {
        let ns = textView.string as NSString
        let clamped = min(max(0, index), max(0, ns.length - 1))
        let screen = textView.firstRect(
            forCharacterRange: NSRange(location: clamped, length: 1), actualRange: nil
        )
        let inWindow = (textView.window?.convertPoint(fromScreen: NSPoint(x: screen.midX, y: screen.midY)))
            ?? NSPoint(x: screen.midX, y: screen.midY)
        return textView.convert(inWindow, from: nil)
    }

    /// 按落点算法点一次（`characterIndexForInsertion` + 写选区，与真鼠标同一条链路）。
    @MainActor
    @discardableResult
    private func click(atCharacter index: Int, in textView: EditorTextView) -> Int {
        let ns = textView.string as NSString
        let raw = textView.characterIndexForInsertion(at: point(forCharacterAt: index, in: textView))
        textView.setSelectedRange(NSRange(location: min(raw, ns.length), length: 0))
        textView.layoutSubtreeIfNeeded()
        return raw
    }

    @MainActor
    private func placeCaret(_ location: Int, in textView: EditorTextView) {
        textView.setSelectedRange(NSRange(
            location: min(location, (textView.string as NSString).length), length: 0
        ))
        textView.layoutSubtreeIfNeeded()
    }

    @MainActor
    private func type(_ text: String, into textView: EditorTextView) {
        for ch in text {
            textView.insertText(String(ch), replacementRange: textView.selectedRange())
        }
        textView.layoutSubtreeIfNeeded()
    }

    @MainActor
    private func pressKey(
        _ characters: String,
        keyCode: UInt16,
        in textView: EditorTextView,
        window: NSWindow,
        modifiers: NSEvent.ModifierFlags = []
    ) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
        textView.keyDown(with: event)
        textView.layoutSubtreeIfNeeded()
    }

    /// 某个字符处的属性摘要：字号、kern、不透明度、段落行高上下限。
    @MainActor
    private func metrics(at index: Int, in textView: EditorTextView) -> (
        font: CGFloat, kern: CGFloat, alpha: CGFloat, lineHeight: (min: CGFloat, max: CGFloat)
    ) {
        let storage = textView.textStorage
        let fallback: (CGFloat, CGFloat, CGFloat, (CGFloat, CGFloat)) = (-1, 0, -1, (-1, -1))
        guard let storage, index >= 0, index < storage.length else { return fallback }
        var font: CGFloat = -1
        var kern: CGFloat = 0
        var alpha: CGFloat = -1
        var height: (CGFloat, CGFloat) = (-1, -1)
        storage.enumerateAttributes(in: NSRange(location: index, length: 1)) { attrs, _, _ in
            font = (attrs[.font] as? NSFont)?.pointSize ?? -1
            kern = attrs[.kern] as? CGFloat ?? 0
            alpha = (attrs[.foregroundColor] as? NSColor)?.alphaComponent ?? -1
            if let style = attrs[.paragraphStyle] as? NSParagraphStyle {
                height = (style.minimumLineHeight, style.maximumLineHeight)
            }
        }
        return (font, kern, alpha, height)
    }

    @MainActor
    private func caretHeight(at index: Int, in textView: EditorTextView) -> CGFloat {
        textView.firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil).height
    }

    // MARK: - 1. 围栏代码行

    /// 围栏行渲染态整行折殁：字号 0.1 pt、全透明、行高 1 pt（S65 的渲染态判据）。
    @MainActor
    func testFenceLineIsCollapsedWhenCaretIsElsewhere() {
        let (textView, _, _) = makeEditor("```swift\nlet a = 1\n```\n\n末尾段落")
        let fence = metrics(at: 0, in: textView)
        XCTAssertLessThan(fence.font, 1, "围栏行渲染态要压宽")
        XCTAssertLessThan(fence.alpha, 0.01, "围栏行渲染态要透明")
        XCTAssertEqual(fence.lineHeight.max, 1, accuracy: 0.01, "围栏行渲染态行高压到 1 pt")
        XCTAssertTrue(CollapsedPrefix.ranges(in: MarkdownStyler.scan(textView.string)).isEmpty,
                      "围栏行不是折叠前缀，不参与插入点吸附")
    }

    /// 插入点进围栏行：两条路径（落点算法、方向键）都要真的进得去，且不被吸附挪走。
    @MainActor
    func testCaretEntersFenceLineByClickAndByArrow() throws {
        let (textView, window, _) = makeEditor("```swift\nlet a = 1\n```\n\n末尾段落")
        click(atCharacter: 0, in: textView)
        let clicked = textView.selectedRange().location
        let clickedParagraph = (textView.string as NSString).paragraphRange(
            for: NSRange(location: clicked, length: 0)
        )
        XCTAssertEqual(clickedParagraph.location, 0, "点在折殁的围栏行上要把插入点放进这一行")

        placeCaret(10, in: textView)   // 内容行行首
        try pressKey("\u{F702}", keyCode: 123, in: textView, window: window)
        XCTAssertEqual(textView.selectedRange().location, 9, "← 从内容行退到围栏行行尾，不许跳过这一行")
    }

    /// 插入点进围栏行后颜色恢复成次级色，但**字号与行高没有恢复**（现状，❗待修）。
    ///
    /// S65 写的是「光标落在该行才恢复原文」。实测：光标动进来的那条路径
    /// （`refreshSyntaxMarksForCaret` → `applyFenceLines`）只补字色，字号仍是 0.1 pt、
    /// 行高仍是 1 pt，插入点框高 1 pt —— 光标落在看不见的位置上。
    /// 整篇重排一次（`restyle`）才会补回 13.5 pt / 正常行高，因为那一趟会重新走 `applyBlocks`。
    ///
    /// 这属于 S65 既有语义（围栏行恢复原文）的缺口，不在折叠前缀这一批里改，按「停下来上报」处理：
    /// 用例钉住现状，修 S65 时这条会一起改。
    @MainActor
    func testFenceLineAtCaretRestoresColorButNotFontSizeForNow() {
        let (textView, _, coordinator) = makeEditor("```swift\nlet a = 1\n```\n\n末尾段落")
        placeCaret(2, in: textView)
        let atCaret = metrics(at: 0, in: textView)
        XCTAssertGreaterThan(atCaret.alpha, 0.1, "光标进来字色要恢复，不能还是全透明")
        XCTAssertLessThan(atCaret.font, 1, "现状：字号没恢复（0.1 pt）。修好后这条要改成 = 正文字号")
        XCTAssertEqual(atCaret.lineHeight.max, 1, accuracy: 0.01, "现状：行高没恢复（1 pt）")
        XCTAssertLessThan(caretHeight(at: 2, in: textView), 1.5, "现状：插入点框只有 1 pt 高")

        coordinator.restyle(force: true)
        let afterRestyle = metrics(at: 0, in: textView)
        XCTAssertEqual(afterRestyle.font, Theme.codeFont.pointSize, accuracy: 0.01,
                       "整篇重排一趟就恢复了：说明缺的只是光标那条路径")
        XCTAssertEqual(afterRestyle.lineHeight.max, 0, accuracy: 0.01, "行高回到正文")
    }

    /// 围栏行里打字：字落在插入点（不吸附），围栏被改写后整段语义跟着变（可见源码编辑）。
    @MainActor
    func testTypingInsideFenceLineLandsAtCaretAndRewritesTheFence() {
        let (textView, _, _) = makeEditor("```swift\nlet a = 1\n```\n\n末尾段落")
        placeCaret(2, in: textView)
        type("x", into: textView)
        XCTAssertEqual(textView.string, "``x`swift\nlet a = 1\n```\n\n末尾段落", "字要落在插入点，不吸附")
        let rewritten = metrics(at: 0, in: textView)
        XCTAssertGreaterThan(rewritten.font, 1, "不再是围栏行，字号回正文")
        XCTAssertGreaterThan(rewritten.alpha, 0.1, "不再是围栏行，字色回正文")
    }

    /// 围栏块里的 `- 甲` 不是列表；打字、退格、前向删除都只动一个字符（S33 / S60）。
    @MainActor
    func testListLookingLineInsideFenceStaysPlainText() {
        let text = "```swift\nlet a = 1\n- 甲\n```\n\n末尾段落"
        let (textView, _, _) = makeEditor(text)
        XCTAssertTrue(MarkdownStyler.listMarkers(in: text).isEmpty, "围栏里的 `- 甲` 不是列表")
        XCTAssertTrue(CollapsedPrefix.ranges(in: MarkdownStyler.scan(text)).isEmpty)

        let bodyStart = (text as NSString).range(of: "- 甲").location
        placeCaret(bodyStart + 2, in: textView)
        type("乙", into: textView)
        XCTAssertEqual(textView.string, "```swift\nlet a = 1\n- 乙甲\n```\n\n末尾段落")
        XCTAssertTrue(MarkdownStyler.listMarkers(in: textView.string).isEmpty, "打完仍不是列表")

        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, text, "退格只删刚打的字，不整段删")
        placeCaret(bodyStart, in: textView)
        textView.deleteForward(nil)
        XCTAssertEqual(textView.string, "```swift\nlet a = 1\n 甲\n```\n\n末尾段落", "前向删除只删一个字符")
    }

    // MARK: - 2. 表格

    private var tableText: String { "| 甲 | 乙 |\n| --- | --- |\n| 丙 | 丁 |\n\n末尾" }

    /// 表头 / 分隔行 / 数据行：点 pipe、点单元格起点都进得去，不被吸附改写。
    @MainActor
    func testTableCaretEntersEveryRowKind() throws {
        let text = tableText
        let ns = text as NSString
        let delimiter = ns.range(of: "| ---").location
        let dataRow = ns.range(of: "| 丙").location
        let (textView, window, _) = makeEditor(text)

        let raw = click(atCharacter: ns.range(of: "|").location, in: textView)
        XCTAssertEqual(textView.selectedRange().location, min(raw, ns.length), "点 pipe 不被吸附挪走")

        click(atCharacter: delimiter, in: textView)
        XCTAssertEqual(ns.paragraphRange(for: NSRange(location: textView.selectedRange().location, length: 0)).location,
                       delimiter, "点分隔行 pipe 要落进分隔行")

        click(atCharacter: dataRow, in: textView)
        XCTAssertEqual(ns.paragraphRange(for: NSRange(location: textView.selectedRange().location, length: 0)).location,
                       dataRow, "点数据行单元格起点要落进数据行")

        placeCaret(delimiter + 1, in: textView)
        try pressKey("\u{F703}", keyCode: 124, in: textView, window: window)
        XCTAssertGreaterThan(textView.selectedRange().location, 0, "→ 在表格里挪得动")
    }

    /// 分隔行渲染态压扁，光标进来恢复：行高回正文、pipe 露出来（S66 / S67）。
    @MainActor
    func testDelimiterRowRevealsPipesWhenCaretEnters() {
        let text = tableText
        let (textView, _, _) = makeEditor(text)
        let delimiter = (text as NSString).range(of: "| ---").location
        let rendered = metrics(at: delimiter, in: textView)
        XCTAssertLessThan(rendered.alpha, 0.01, "分隔行渲染态透明")
        XCTAssertEqual(rendered.lineHeight.max, 1, accuracy: 0.01, "分隔行渲染态压扁")

        placeCaret(delimiter + 1, in: textView)
        let atCaret = metrics(at: delimiter, in: textView)
        XCTAssertGreaterThan(atCaret.alpha, 0.1, "光标进分隔行，pipe 要可见")
        XCTAssertEqual(atCaret.lineHeight.max, 0, accuracy: 0.01, "光标进分隔行，行高回正文")
    }

    /// 数据行打字后表格仍解析得出，列对齐仍由 `TableLayout` 算得出（S67）。
    @MainActor
    func testTypingInDataRowKeepsTableParseable() {
        let text = tableText
        let (textView, _, _) = makeEditor(text)
        let dataRow = (text as NSString).range(of: "| 丙").location
        placeCaret(dataRow + 2, in: textView)
        type("X", into: textView)
        XCTAssertEqual(textView.string, "| 甲 | 乙 |\n| --- | --- |\n| X丙 | 丁 |\n\n末尾")
        let blocks = TableLayout.blocks(in: textView.string)
        XCTAssertEqual(blocks.count, 1, "表格还认得出来")
        XCTAssertEqual(blocks.first?.columnCount, 2)
        XCTAssertEqual(blocks.first?.rows.map(\.cells.count), [2, 2, 2], "列数不变，对齐算得出")

        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, text, "退格只删刚打的字")
    }

    /// 表格行不是折叠前缀：退格 / 前向删除都只删一个字符，不整段删（表结构由用户可见地承担）。
    @MainActor
    func testDeletingInTableRowRemovesOneCharacterOnly() {
        let text = tableText
        let (textView, _, _) = makeEditor(text)
        let dataRow = (text as NSString).range(of: "| 丙").location
        placeCaret(dataRow + 2, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "| 甲 | 乙 |\n| --- | --- |\n|丙 | 丁 |\n\n末尾",
                       "只删掉单元格前的空格，pipe 不动")

        placeCaret(dataRow, in: textView)
        textView.deleteForward(nil)
        XCTAssertEqual(textView.string, "| 甲 | 乙 |\n| --- | --- |\n丙 | 丁 |\n\n末尾",
                       "前向删除只删一个字符（左侧已删掉一个空格），不留半段锚点")
    }

    // MARK: - 3. 行内标记

    /// 光标进段 → 定界符可见（S62）：`**`、`*`、反引号都从 0.1 pt 回到正文 / 等宽字号。
    @MainActor
    func testInlineDelimitersRevealInCaretParagraph() {
        let text = "前文有**加粗**在句中。\n\n末尾"
        let (boldView, _, _) = makeEditor(text)
        let open = ("前文有" as NSString).length
        XCTAssertLessThan(metrics(at: open, in: boldView).font, 1, "渲染态 `**` 压宽")
        placeCaret(open + 1, in: boldView)
        let atCaret = metrics(at: open, in: boldView)
        XCTAssertGreaterThan(atCaret.font, 1, "光标进段，`**` 露出来")
        XCTAssertGreaterThan(atCaret.alpha, 0.1)
        XCTAssertEqual(atCaret.kern, 0, accuracy: 0.01, "露出来就要撤掉负 kern")

        let italic = "前*斜体*后\n\n末尾"
        let (italicView, _, _) = makeEditor(italic)
        placeCaret(2, in: italicView)
        XCTAssertGreaterThan(metrics(at: 1, in: italicView).font, 1, "斜体定界符同样露出来")

        let code = "前`代码`后\n\n末尾"
        let (codeView, _, _) = makeEditor(code)
        placeCaret(2, in: codeView)
        XCTAssertEqual(metrics(at: 1, in: codeView).font, Theme.codeFont.pointSize, accuracy: 0.01,
                       "行内代码定界符按等宽字号露出")
    }

    /// 行内标记不参与吸附：插入点能落进 `**` 里面，打字就是在标记中间插字（S62 的语义，原样记录）。
    @MainActor
    func testTypingBetweenInlineDelimitersRewritesTheSpan() {
        let text = "前文有**加粗**在句中。\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        let open = ("前文有" as NSString).length
        placeCaret(open + 1, in: textView)
        XCTAssertEqual(textView.selectedRange().location, open + 1, "插入点必须能落进 `**` 内部")

        type("乙", into: textView)
        XCTAssertEqual(textView.string, "前文有*乙*加粗**在句中。\n\n末尾",
                       "在开定界符中间插字：粗体失配、变成斜体。标记是可见源码，用户能自己改回来")
        let spans = EditorStylePlan.plan(for: textView.string).spans
        XCTAssertTrue(spans.strongs.isEmpty, "原来的粗体已经不成立")
        XCTAssertFalse(spans.emphases.isEmpty, "新出现的斜体是 `*乙*`")
    }

    /// 定界符边界退格：删掉的是正文里那一个可见字符，不啃定界符、不留半截（S62）。
    @MainActor
    func testBackspaceAtInlineDelimiterBoundaryDeletesOneVisibleCharacter() {
        let text = "前文有**加粗**在句中。\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        let open = ("前文有" as NSString).length
        placeCaret(open, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "前文**加粗**在句中。\n\n末尾", "退格删的是「有」，标记一个字符不动")

        let code = "前`代码`后\n\n末尾"
        let (codeView, _, _) = makeEditor(code)
        placeCaret(2, in: codeView)
        codeView.deleteForward(nil)
        XCTAssertEqual(codeView.string, "前`码`后\n\n末尾", "前向删除在代码段内只删一个字符（原样记录）")
    }

    // MARK: - 4. 链接 / wiki / 图片

    /// 普通链接：光标进段露源码，端点定界符 `[` 与 `](url)` 一起露。
    @MainActor
    func testMarkdownLinkRevealsDelimitersInCaretParagraph() {
        let text = "[文字](https://example.com)\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        let url = (text as NSString).range(of: "https").location
        XCTAssertLessThan(metrics(at: 0, in: textView).font, 1, "渲染态 `[` 压宽")
        XCTAssertLessThan(metrics(at: url, in: textView).font, 1, "渲染态 URL 压宽")
        placeCaret(2, in: textView)
        XCTAssertGreaterThan(metrics(at: 0, in: textView).font, 1, "光标进段，`[` 露出来")
        XCTAssertGreaterThan(metrics(at: url, in: textView).font, 1, "光标进段，URL 露出来")
    }

    /// 在 `](` 里打字：链接识别立刻失效（原样记录，标记可见、可撤销）。
    @MainActor
    func testTypingInsideLinkDestinationBreaksTheLink() {
        let text = "[文字](https://example.com)\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        let bracket = (text as NSString).range(of: "](").location
        placeCaret(bracket + 1, in: textView)
        type("Q", into: textView)
        XCTAssertEqual(textView.string, "[文字]Q(https://example.com)\n\n末尾")
        let spans = EditorStylePlan.plan(for: textView.string).spans
        XCTAssertTrue(spans.markdownLinks.isEmpty, "结构改坏：不再是链接。标记是可见源码，用户能改回来")
    }

    /// wiki 链接：光标进段露 `[[` `]]`，插入点能落进 `[[` 内部。
    @MainActor
    func testWikiLinkRevealsBracketsAndIsNotSnapped() {
        let text = "[[标题]] 后\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        XCTAssertLessThan(metrics(at: 0, in: textView).font, 1, "渲染态 `[[` 压宽")
        placeCaret(3, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 3, "插入点能落进链接文字里")
        XCTAssertGreaterThan(metrics(at: 0, in: textView).font, 1, "光标进段，`[[` 露出来")

        placeCaret(1, in: textView)
        type("X", into: textView)
        XCTAssertEqual(textView.string, "[X[标题]] 后\n\n末尾")
        XCTAssertTrue(WikiScanner.scan(textView.string).isEmpty, "结构改坏：不再是链接（可见源码编辑，原样记录）")
    }

    /// 别名链接：在显示名里退格只删一个字，目标名保留、结构还在。
    @MainActor
    func testWikiAliasBackspaceKeepsStructure() {
        let text = "[[标题|显示]]\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        placeCaret(4, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "[[标|显示]]\n\n末尾")
        let links = WikiScanner.scan(textView.string)
        XCTAssertEqual(links.count, 1, "结构还在")
        XCTAssertEqual(links.first?.target, "标", "目标名按用户改的走")
        XCTAssertEqual(links.first?.display, "显示", "显示名保留")
    }

    /// 独占一段的图片：光标进段露 `![` 与 `](path)`；改 alt 不影响识别。
    @MainActor
    func testImageParagraphRevealsMarkersAndAltEditingKeepsImage() {
        let text = "![alt](attachments/x.png)\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        XCTAssertLessThan(metrics(at: 0, in: textView).font, 1, "渲染态 `![` 压宽")
        XCTAssertLessThan(metrics(at: 1, in: textView).font, 1)
        placeCaret(3, in: textView)
        XCTAssertGreaterThan(metrics(at: 0, in: textView).font, 1, "光标进段，`![` 露出来")

        type("Q", into: textView)
        XCTAssertEqual(textView.string, "![aQlt](attachments/x.png)\n\n末尾")
        XCTAssertEqual(EditorStylePlan.plan(for: textView.string).spans.images.count, 1,
                       "改 alt 之后仍是图片")
    }

    // MARK: - 5. 标签

    /// `#标签` 既不是标题也不压宽：插入点正常能进，打字 / 退格都只动一个字符。
    @MainActor
    func testTagIsNotCompressedAndCaretEntersNormally() {
        let text = "#标签 后面\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        XCTAssertTrue(CollapsedPrefix.ranges(in: MarkdownStyler.scan(text)).isEmpty, "标签不在折叠前缀里")
        let hash = metrics(at: 0, in: textView)
        XCTAssertEqual(hash.font, Theme.bodyFont.pointSize, accuracy: 0.01, "`#` 不压宽")
        XCTAssertEqual(hash.kern, 0, accuracy: 0.01, "`#` 没有负 kern")
        XCTAssertGreaterThan(hash.alpha, 0.1, "`#` 是可见字符")

        placeCaret(1, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 1, "插入点能落在 `#` 与标签之间")
        type("X", into: textView)
        XCTAssertEqual(textView.string, "#X标签 后面\n\n末尾")
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, text, "退格只删刚打的字")
    }

    // MARK: - 6. 水平分隔线

    /// `---` 在本应用里是普通段落（S29），不渲染成线：插入点能进，删到一半也没有隐形残留。
    @MainActor
    func testHorizontalRuleIsPlainTextAndDeletesCharacterByCharacter() {
        let text = "---\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        XCTAssertTrue(MarkdownStyler.listMarkers(in: text).isEmpty, "`---` 不是列表")
        XCTAssertTrue(CollapsedPrefix.ranges(in: MarkdownStyler.scan(text)).isEmpty)
        XCTAssertEqual(metrics(at: 0, in: textView).font, Theme.bodyFont.pointSize, accuracy: 0.01,
                       "三个减号都按正文画，没有被压宽 / 折殁")

        placeCaret(2, in: textView)
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "--\n\n末尾", "退格删一个减号")
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "-\n\n末尾")
        placeCaret(0, in: textView)
        textView.deleteForward(nil)
        XCTAssertEqual(textView.string, "\n\n末尾", "删光之后不留半截标记")
    }

    // MARK: - 7. 方向键越过前缀

    /// `⌘←` 在正文起点：整段前缀不参与，落到上一行行尾（与 `←` / `⌥←` 同一条规则）。
    @MainActor
    func testCommandArrowLeftAtBodyStartSkipsWholePrefix() throws {
        let text = "上一行\n- [ ] 甲"
        let (textView, window, _) = makeEditor(text)
        placeCaret(10, in: textView)
        try pressKey("\u{F702}", keyCode: 123, in: textView, window: window, modifiers: [.command])
        XCTAssertEqual(textView.selectedRange().location, 3, "⌘← 要越过整段前缀，停在上一行行尾")
    }

    /// Shift+`←` 在正文起点：选区端点不许停在压宽前缀深处，前缀要么整段在选区里、要么整段不在。
    @MainActor
    func testShiftArrowLeftAtBodyStartNeverStopsInsidePrefix() throws {
        let text = "上一行\n- [ ] 甲乙"
        let (textView, window, _) = makeEditor(text)
        let bodyStart = (text as NSString).range(of: "甲").location
        placeCaret(bodyStart, in: textView)
        try pressKey("\u{F702}", keyCode: 123, in: textView, window: window, modifiers: [.shift])
        let selection = textView.selectedRange()
        let prefix = try XCTUnwrap(MarkdownStyler.listMarkers(in: text).first.map(\.markerRange))
        let lower = selection.location
        let upper = selection.location + selection.length
        for endpoint in [lower, upper] {
            XCTAssertFalse(
                endpoint > prefix.location && endpoint < prefix.location + prefix.length,
                "选区端点停进了前缀深处：\(NSStringFromRange(selection))"
            )
        }
        XCTAssertEqual(selection, prefix, "扩出来正好是整段前缀：要么整段包含，要么整段不包含")
    }

    // MARK: - 8. 组合

    /// `- 前缀 **加粗** 尾巴`（S41）：前缀照旧吸附、粗体照旧露定界符，两套互不干扰。
    @MainActor
    func testBoldInsideListPrefixKeepsBothBehaviours() throws {
        let text = "- 前缀 **加粗** 尾巴\n\n末尾"
        let (textView, window, _) = makeEditor(text)
        click(atCharacter: 1, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 2, "点前缀内部归到正文起点")
        XCTAssertEqual(MarkdownStyler.listMarkers(in: textView.string).count, 1, "列表前缀还在")

        let open = (text as NSString).range(of: "**").location
        placeCaret(open + 1, in: textView)
        XCTAssertEqual(textView.selectedRange().location, open + 1, "行内标记照旧能落进去")
        XCTAssertGreaterThan(metrics(at: open, in: textView).font, 1, "光标进段，`**` 露出来")
        try pressKey("\u{F702}", keyCode: 123, in: textView, window: window)
        XCTAssertGreaterThan(metrics(at: open, in: textView).font, 1, "往左挪一格仍在粗体里")
    }

    /// `> - [ ] 甲`：引用里只有 `> ` 是列表前缀，`- [ ] ` 不是列表标记（不压宽、不画复选框）。
    @MainActor
    func testTodoInsideQuoteHasOnlyQuotePrefix() {
        let text = "> - [ ] 甲\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        XCTAssertEqual(CollapsedPrefix.ranges(in: MarkdownStyler.scan(text)), [NSRange(location: 0, length: 2)],
                       "只有 `> ` 参与吸附")
        XCTAssertTrue(MarkdownStyler.listMarkers(in: text).isEmpty, "引用里的 `- [ ] ` 不当列表（现状）")
        XCTAssertEqual(textView.todoCheckboxItems.count, 0, "没有复选框可点")

        placeCaret(6, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 6, "`- [ ] ` 是可见字符，插入点能停在里面")
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "> - [] 甲\n\n末尾", "退格只删一个字符，和普通正文一样")
    }

    /// `  1. 甲`：缩进与序号合起来一段前缀，插入点进不去，退格整段删（issue #61）。
    @MainActor
    func testIndentedOrderedListSnapsAndDeletesWholePrefix() {
        let text = "  1. 甲\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        XCTAssertEqual(CollapsedPrefix.ranges(in: MarkdownStyler.scan(text)), [NSRange(location: 0, length: 5)])
        placeCaret(3, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 5, "点在缩进/序号里归到正文起点")
        textView.deleteBackward(nil)
        XCTAssertEqual(textView.string, "甲\n\n末尾", "整段前缀一起删")
        XCTAssertEqual(textView.selectedRange().location, 0)
    }

    /// 表格单元格里的 `- 甲` 不是列表：不压宽、不吸附，表格照旧认得出来。
    @MainActor
    func testListLookingTextInsideTableCellIsPlainText() {
        let text = "| - 甲 | 乙 |\n| --- | --- |\n| 丙 | 丁 |\n\n末尾"
        let (textView, _, _) = makeEditor(text)
        XCTAssertTrue(MarkdownStyler.listMarkers(in: text).isEmpty, "表格里的 `- 甲` 不是列表")
        XCTAssertTrue(CollapsedPrefix.ranges(in: MarkdownStyler.scan(text)).isEmpty)
        placeCaret(4, in: textView)
        XCTAssertEqual(textView.selectedRange().location, 4, "插入点能停在 `-` 与甲之间")
        type("X", into: textView)
        XCTAssertEqual(textView.string, "| - X甲 | 乙 |\n| --- | --- |\n| 丙 | 丁 |\n\n末尾")
        XCTAssertEqual(TableLayout.blocks(in: textView.string).count, 1, "表格还认得出来")
    }
}

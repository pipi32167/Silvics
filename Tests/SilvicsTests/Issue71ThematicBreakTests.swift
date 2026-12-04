import AppKit
import XCTest
@testable import Silvics

/// issue #71 第 4 条：分隔符（thematic break）渲染。
///
/// 两段断言：
/// 1. 识别（纯函数）：哪些行算分隔线、哪些不算，为什么（规范里的排除项逐条写成用例）。
/// 2. 渲染（真 `NSTextView` + `coordinator.restyle`）：渲染态符号透明、整行 16 pt；
///    光标进这一行露原文；源码模式不折殁；`thematicBreakRanges` 与折殁行一一对应。
final class Issue71ThematicBreakTests: XCTestCase {

    // MARK: - 识别

    private func breaks(_ text: String) -> [MarkdownStyler.ThematicBreak] {
        MarkdownStyler.scan(text).thematicBreaks
    }

    private func assertBreak(
        _ text: String,
        symbol: NSRange,
        line: NSRange? = nil,
        file: StaticString = #filePath,
        line lineNumber: UInt = #line
    ) {
        let found = breaks(text)
        XCTAssertEqual(found.count, 1, "\(text.debugDescription) 应当识别为分隔线", file: file, line: lineNumber)
        guard let only = found.first else { return }
        XCTAssertEqual(only.symbolRange, symbol, "符号区间", file: file, line: lineNumber)
        XCTAssertEqual(
            only.lineRange, line ?? symbol, "整行区间", file: file, line: lineNumber
        )
    }

    private func assertNotBreak(
        _ text: String,
        _ reason: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(breaks(text).isEmpty, "\(text.debugDescription) 不是分隔线：\(reason)", file: file, line: line)
    }

    func testDashesAreThematicBreak() {
        assertBreak("---\n", symbol: NSRange(location: 0, length: 3))
    }

    func testAsterisksAreThematicBreak() {
        assertBreak("***\n", symbol: NSRange(location: 0, length: 3))
    }

    func testUnderscoresAreThematicBreak() {
        assertBreak("___\n", symbol: NSRange(location: 0, length: 3))
    }

    func testSpacedDashesAreThematicBreak() {
        assertBreak("- - -\n", symbol: NSRange(location: 0, length: 5))
    }

    func testSpacedAsterisksAreThematicBreak() {
        assertBreak("* * *\n", symbol: NSRange(location: 0, length: 5))
    }

    /// 行尾空白不算符号，`lineRange` 仍是整行（不含换行）。
    func testTrailingSpacesStayOutOfSymbolRange() {
        assertBreak("---  \n", symbol: NSRange(location: 0, length: 3), line: NSRange(location: 0, length: 5))
    }

    /// 前导 ≤3 空格（CommonMark 的上限）仍算分隔线；行首缩进单独记在 `indent`。
    func testIndentedUpToThreeSpacesIsThematicBreak() {
        assertBreak("  ---\n", symbol: NSRange(location: 2, length: 3), line: NSRange(location: 0, length: 5))
    }

    /// 上一行不是空行的 `-` 型让给 `analyze`（可能是 Setext 下划线），`*` / `_` 型不受限制。
    func testAsterisksAfterTextAreStillThematicBreak() {
        assertBreak("甲\n* * *\n", symbol: NSRange(location: 2, length: 5), line: NSRange(location: 2, length: 5))
    }

    func testTwoDashesAreNotThematicBreak() {
        assertNotBreak("--\n", "符号个数不足 3")
    }

    func testTwoAsterisksAreNotThematicBreak() {
        assertNotBreak("**\n", "符号个数不足 3")
    }

    func testMixedSymbolsAreNotThematicBreak() {
        assertNotBreak("--**\n", "只允许同一种符号")
    }

    func testDashesWithTextAreNotThematicBreak() {
        assertNotBreak("- 甲\n", "带正文")
    }

    func testSetextUnderlineIsNotThematicBreak() {
        // `甲\n---` 是二级标题：上一行不是空行，交给 `analyze` 当下划线。
        let text = "甲\n---\n"
        assertNotBreak(text, "上一行有正文，可能是 Setext 下划线")
        XCTAssertEqual(MarkdownStyler.analyze(text).setextUnderlines.count, 1, "仍按 Setext 下划线处理")
    }

    func testIndentedEmptyListItemIsNotThematicBreak() {
        // `- 乙\n  - ` 是缩进后的空列表项（issue #71 第 1 项改回来的行为）。
        let text = "- 乙\n  - \n"
        assertNotBreak(text, "只有 1 个符号，且是空列表项")
        let scan = MarkdownStyler.scan(text)
        XCTAssertEqual(scan.listMarkers.count, 2, "两行都是列表项")
        XCTAssertEqual(scan.listMarkers.last?.level, 2, "第二条是第 2 级")
    }

    func testFencedDashesAreNotThematicBreak() {
        assertNotBreak("```\n---\n```\n", "围栏内的原文")
    }

    func testUnclosedFenceHidesThematicBreak() {
        assertNotBreak("```\n* * *\n", "围栏没收口，块内原文也不算")
    }

    func testIndentedCodeBlockIsNotThematicBreak() {
        assertNotBreak("    ---\n", "4 空格缩进是缩进代码块")
    }

    /// `- - -` 曾经被 `<列表标记> - -` 吃掉，产生一个列表标记与一个项目符号。
    func testSpacedDashesProduceNoListMarker() {
        let scan = MarkdownStyler.scan("- - -\n")
        XCTAssertEqual(scan.thematicBreaks.count, 1)
        XCTAssertTrue(scan.listMarkers.isEmpty, "分隔线不是列表")
        XCTAssertTrue(scan.todos.isEmpty)
        XCTAssertTrue(scan.headings.isEmpty)
    }

    func testThematicBreakIsInLineScanLines() {
        let scan = MarkdownStyler.scan("甲\n\n---\n\n乙\n")
        XCTAssertEqual(scan.thematicBreaks.count, 1)
        XCTAssertEqual(scan.lines[2].thematicBreak?.symbolRange, NSRange(location: 3, length: 3))
        XCTAssertTrue(scan.lines[0].thematicBreak == nil)
    }

    // MARK: - 渲染

    @MainActor
    private func makeEditor(
        _ text: String,
        width: CGFloat = 520,
        caret: Int? = nil
    ) -> (EditorTextView, NSWindow, NoteEditorView.Coordinator) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
        let textView = EditorTextView(usingTextLayoutManager: true)
        textView.isRichText = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 400)
        textView.textContainer?.widthTracksTextView = true
        textView.baseTextInset = NSSize(width: 28, height: 24)
        textView.textContainerInset = textView.baseTextInset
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
            onOpenLink: { _ in },
            compact: false
        )
        let coordinator = parent.makeCoordinator()
        coordinator.wire(textView: textView)
        coordinator.attach(textView: textView, scrollView: scrollView)
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(max(0, caret ?? length), length), length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    /// 某个区间在文本容器坐标（不含 `textContainerOrigin`）里的纵向范围。
    @MainActor
    private func extent(of range: NSRange, in textView: EditorTextView) -> (top: CGFloat, bottom: CGFloat)? {
        guard let manager = textView.textLayoutManager, let storage = textView.textStorage,
              range.length > 0, range.location + range.length <= storage.length else { return nil }
        let document = manager.documentRange
        guard let start = manager.location(document.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        manager.ensureLayout(for: textRange)
        var top = CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        manager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            top = min(top, frame.minY)
            bottom = max(bottom, frame.maxY)
            return true
        }
        guard bottom > top else { return nil }
        return (top, bottom)
    }

    @MainActor
    private func alpha(at index: Int, in textView: EditorTextView) -> CGFloat? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return (storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor)?.alphaComponent
    }

    @MainActor
    private func paragraphStyle(at index: Int, in textView: EditorTextView) -> NSParagraphStyle? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
    }

    /// 渲染态：符号透明、整行 16 pt 行高、进 `thematicBreakRanges`。
    @MainActor
    func testRenderedThematicBreakHidesSymbols() {
        let text = "甲\n\n---\n\n乙\n"
        let (textView, _, _) = makeEditor(text, caret: 0)
        XCTAssertEqual(textView.thematicBreakRanges, [NSRange(location: 3, length: 3)])

        for offset in 3..<6 {
            XCTAssertEqual(alpha(at: offset, in: textView) ?? -1, 0, accuracy: 0.001, "符号 \(offset) 应当透明")
        }
        let style = paragraphStyle(at: 3, in: textView)
        XCTAssertEqual(style?.minimumLineHeight ?? 0, 16, accuracy: 0.01)
        XCTAssertEqual(style?.maximumLineHeight ?? 0, 16, accuracy: 0.01)
        XCTAssertEqual(style?.paragraphSpacingBefore ?? 0, 10, accuracy: 0.01)
        XCTAssertEqual(style?.paragraphSpacing ?? 0, 10, accuracy: 0.01)
        XCTAssertGreaterThan(alpha(at: 0, in: textView) ?? 0, 0.3, "正文不受影响")
    }

    /// 光标进这一行：露原文（不再是透明），行高回到正文。
    @MainActor
    func testCaretInsideThematicBreakRevealsSymbols() {
        let text = "甲\n\n---\n\n乙\n"
        let (textView, _, coordinator) = makeEditor(text, caret: 4)
        XCTAssertGreaterThan(alpha(at: 3, in: textView) ?? 0, 0.3, "光标行符号要看得见")

        let style = paragraphStyle(at: 3, in: textView)
        XCTAssertNotEqual(style?.minimumLineHeight ?? 0, 16, accuracy: 0.01)
        XCTAssertTrue(textView.thematicBreakRanges.isEmpty, "光标行不折殁")

        // 光标移出去（走 `textViewDidChangeSelection` → `refreshSyntaxMarksForCaret` 那条真链路）要重新折殁。
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        coordinator.restyle(force: true)
        XCTAssertEqual(alpha(at: 3, in: textView) ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(textView.thematicBreakRanges, [NSRange(location: 3, length: 3)])
    }

    /// 真链路：键盘走进 / 走出分隔线行，靠 `textViewDidChangeSelection` 触发整篇重排。
    @MainActor
    func testCaretMovingInAndOutWithoutManualRestyle() {
        let text = "甲\n\n---\n\n乙\n"
        let (textView, _, _) = makeEditor(text, caret: 0)
        XCTAssertEqual(alpha(at: 3, in: textView) ?? -1, 0, accuracy: 0.001, "前置：渲染态符号透明")

        textView.setSelectedRange(NSRange(location: 4, length: 0))
        XCTAssertGreaterThan(alpha(at: 3, in: textView) ?? 0, 0.3, "光标进来露原文（不手动 restyle）")
        XCTAssertTrue(textView.thematicBreakRanges.isEmpty)

        textView.setSelectedRange(NSRange(location: 8, length: 0))
        XCTAssertEqual(alpha(at: 3, in: textView) ?? -1, 0, accuracy: 0.001, "光标出去重新折殁")
        XCTAssertEqual(textView.thematicBreakRanges, [NSRange(location: 3, length: 3)])
    }

    /// 源码模式（⌘/）：什么都不折殁。
    @MainActor
    func testSourceModeKeepsThematicBreakVerbatim() {
        let text = "甲\n\n---\n\n乙\n"
        let (textView, _, coordinator) = makeEditor(text, caret: 0)
        textView.showsSource = true
        coordinator.restyle(force: true)
        XCTAssertTrue(textView.thematicBreakRanges.isEmpty)
        for offset in 3..<6 {
            XCTAssertGreaterThan(alpha(at: offset, in: textView) ?? 0, 0.3, "源码模式符号可见")
        }
        let style = paragraphStyle(at: 3, in: textView)
        XCTAssertNotEqual(style?.minimumLineHeight ?? 0, 16, accuracy: 0.01)
    }

    /// 细线几何：左缘对齐正文列、宽度等于正文列宽、y 在整行纵向中点。
    @MainActor
    func testThematicBreakRuleGeometry() {
        let text = "甲\n\n---\n\n乙\n"
        let (textView, _, _) = makeEditor(text, caret: 0)
        let rects = textView.thematicBreakRuleRects()
        XCTAssertEqual(rects.count, 1)
        guard let rect = rects.first else { return }

        let origin = textView.textContainerOrigin
        let padding = textView.textContainer?.lineFragmentPadding ?? 5
        XCTAssertEqual(rect.minX, origin.x + padding, accuracy: 0.5, "从正文列左缘起画")
        XCTAssertEqual(rect.width, textView.currentLineWidth, accuracy: 0.5, "与正文列等宽，不铺满视图")
        XCTAssertEqual(rect.height, 1, accuracy: 0.01)

        // y 落在这一行的纵向中点（行区间坐标 + 容器原点）。
        guard let extent = extent(of: NSRange(location: 3, length: 3), in: textView) else {
            return XCTFail("分隔线行没排版")
        }
        XCTAssertEqual(rect.midY, origin.y + (extent.top + extent.bottom) / 2, accuracy: 1.5)
    }

    /// 光标行 / 源码模式不画线：∈ `thematicBreakRanges` 之外。
    @MainActor
    func testThematicBreakRuleNotDrawnOnCaretLineOrSourceMode() {
        let text = "甲\n\n---\n\n乙\n"
        let (textView, _, coordinator) = makeEditor(text, caret: 4)
        XCTAssertTrue(textView.thematicBreakRuleRects().isEmpty, "光标行不画线")

        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.showsSource = true
        coordinator.restyle(force: true)
        XCTAssertTrue(textView.thematicBreakRuleRects().isEmpty, "源码模式不画线")
    }

    /// 两条分隔线：各自独立折殁。
    @MainActor
    func testTwoThematicBreaksBothCollapse() {
        let text = "甲\n\n---\n\n乙\n\n***\n\n丙\n"
        let (textView, _, _) = makeEditor(text, caret: 0)
        XCTAssertEqual(
            textView.thematicBreakRanges,
            [NSRange(location: 3, length: 3), NSRange(location: 11, length: 3)]
        )
        XCTAssertEqual(alpha(at: 11, in: textView) ?? -1, 0, accuracy: 0.001)
    }
}

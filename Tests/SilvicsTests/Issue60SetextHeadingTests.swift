import AppKit
import XCTest
@testable import Silvics

/// issue #60 R6（D13 / D14）：Setext 标题的下划线行，以及 `####` 在两条路径上的口径。
///
/// 契约是 S03：只认 1–3 级标题，四个及以上 `#` 当段落。两条路径必须同口径：
/// - `swift-markdown`（`analyze`）报 4 级也要按段落处理，不再给标题字号；
/// - 逐行扫描（`scan`）本来就只认 1–3 级，前缀不压宽。
///
/// Setext 标题（`甲\n---`）的第二行是下划线，不是标题正文：`swift-markdown` 的
/// Heading 区间把两行都包进去，标题字号就写到 `---` 上、还白占一整行。
final class Issue60SetextHeadingTests: XCTestCase {

    // MARK: - 工具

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
        let length = (text as NSString).length
        textView.setSelectedRange(NSRange(location: min(max(0, caret ?? length), length), length: 0))
        coordinator.restyle(force: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        textView.layoutSubtreeIfNeeded()
        return (textView, window, coordinator)
    }

    private func offset(of needle: String, in text: String) -> Int {
        (text as NSString).range(of: needle).location
    }

    @MainActor
    private func font(at index: Int, in textView: EditorTextView) -> NSFont? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.font, at: index, effectiveRange: nil) as? NSFont
    }

    @MainActor
    private func paragraphStyle(at index: Int, in textView: EditorTextView) -> NSParagraphStyle? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
    }

    @MainActor
    private func color(at index: Int, in textView: EditorTextView) -> NSColor? {
        guard let storage = textView.textStorage, index >= 0, index < storage.length else { return nil }
        return storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
    }

    // MARK: - Setext 标题：下划线不进标题区间

    func testSetextHeadingRangeCoversTextLineOnly() {
        let text = "甲标题\n---\n\n尾段"
        let spans = MarkdownStyler.analyze(text)
        XCTAssertEqual(spans.headings.count, 1, "`甲标题` 换行 `---` 是一个二级标题")
        guard let heading = spans.headings.first else { return }
        XCTAssertEqual(heading.level, 2)
        let ns = text as NSString
        print("[R6] Setext 标题区间 = \(heading.range) 原文 = "
              + "\(ns.substring(with: heading.range).debugDescription)")
        XCTAssertEqual(ns.substring(with: heading.range), "甲标题", "标题区间只盖文字行，不含下划线")
    }

    /// 大纲跳转落在文字行上，不是下划线行。
    func testSetextOutlineRangeIsTheTextLine() {
        let text = "甲标题\n---\n\n尾段"
        let spans = MarkdownStyler.analyze(text)
        guard let entry = spans.outline.first else { return XCTFail("Setext 标题要进大纲") }
        XCTAssertEqual(entry.title, "甲标题")
        XCTAssertEqual((text as NSString).substring(with: entry.range), "甲标题")
    }

    /// 渲染态：下划线整行折殁（透明 + 1 pt 行高），文字行仍是标题字号。
    @MainActor
    func testSetextUnderlineCollapsesInRenderedMode() {
        let text = "甲标题\n---\n\n尾段"
        let underline = offset(of: "---", in: text)
        let (textView, window, _) = makeEditor(text, caret: offset(of: "尾段", in: text))
        defer { window.orderOut(nil) }

        print("[R6] 下划线字号 \(font(at: underline, in: textView)?.pointSize ?? -1) pt，"
              + "行高上限 \(paragraphStyle(at: underline, in: textView)?.maximumLineHeight ?? -1) pt，"
              + "alpha \(color(at: underline, in: textView)?.alphaComponent ?? -1)")

        XCTAssertLessThan(font(at: underline, in: textView)?.pointSize ?? 99, 1, "下划线渲染态压到 ≈0 宽")
        XCTAssertEqual(
            paragraphStyle(at: underline, in: textView)?.maximumLineHeight ?? 0, 1, accuracy: 0.01,
            "下划线整行折殁成 1 pt，不再白占一行"
        )
        XCTAssertEqual(
            paragraphStyle(at: underline, in: textView)?.minimumLineHeight ?? 0, 1, accuracy: 0.01
        )
        XCTAssertLessThan(color(at: underline, in: textView)?.alphaComponent ?? 1, 0.01, "下划线看不见")
        // 文字行照旧是标题排版。
        let title = offset(of: "甲标题", in: text)
        XCTAssertEqual(
            font(at: title, in: textView)?.pointSize ?? 0, Theme.headingFont(level: 2).pointSize, accuracy: 0.01,
            "标题文字仍然是二级标题字号（修前下划线也是这个字号，还看得见）"
        )
        XCTAssertEqual(textView.string, text, "只改属性，正文一个字不动")
    }

    /// 光标落到下划线那一行：露回原文（与围栏行同一套「折殁行」规则，S77 / S83）。
    @MainActor
    func testCaretOnSetextUnderlineRevealsSource() {
        let text = "甲标题\n---\n\n尾段"
        let underline = offset(of: "---", in: text)
        let (textView, window, _) = makeEditor(text, caret: underline + 1)
        defer { window.orderOut(nil) }
        XCTAssertGreaterThan(color(at: underline, in: textView)?.alphaComponent ?? 0, 0.1, "光标进来字色要恢复")
        XCTAssertEqual(
            paragraphStyle(at: underline, in: textView)?.maximumLineHeight ?? 99, 0, accuracy: 0.01,
            "光标进来不再压行高（折殁时 maxLineHeight = 1）"
        )
        let caretHeight = textView.firstRect(
            forCharacterRange: NSRange(location: underline + 1, length: 0), actualRange: nil
        ).height
        XCTAssertGreaterThan(caretHeight, 10, "插入点框要有正文那么高：实测 \(caretHeight)")
    }

    /// 删掉文字行：`---` 不再是 Setext 下划线。
    ///
    /// issue #71 之后它按分隔符渲染：符号透明、行高 16 pt、由视图自绘一条细线
    /// （上一行成了空行，正好符合分隔线的成立条件）。所以这里断言的是
    /// 「不再是折殁的 1 pt 下划线」与「按分隔线折殁」，不再断言普通可见正文。
    @MainActor
    func testDeletingSetextTextLineTurnsUnderlineIntoParagraph() {
        let before = "甲标题\n---\n\n尾段"
        let after = "\n---\n\n尾段"
        XCTAssertEqual(MarkdownStyler.analyze(before).headings.count, 1)
        XCTAssertTrue(MarkdownStyler.analyze(after).headings.isEmpty, "没有文字行就不再是 Setext 标题")

        let dash = offset(of: "---", in: after)
        let (textView, window, _) = makeEditor(after, caret: offset(of: "尾段", in: after))
        defer { window.orderOut(nil) }
        print("[R6] 删掉文字行后：字号 \(font(at: dash, in: textView)?.pointSize ?? -1) pt，"
              + "行高上限 \(paragraphStyle(at: dash, in: textView)?.maximumLineHeight ?? -1) pt，"
              + "alpha \(color(at: dash, in: textView)?.alphaComponent ?? -1)")

        XCTAssertEqual(
            font(at: dash, in: textView)?.pointSize ?? 0, Theme.bodyFont.pointSize, accuracy: 0.01,
            "`---` 回到正文字号"
        )
        XCTAssertEqual(paragraphStyle(at: dash, in: textView)?.maximumLineHeight ?? 0, 16, accuracy: 0.01,
                       "不再是 1 pt 下划线，改成 16 pt 的分隔线行高（issue #71）")
        XCTAssertEqual(color(at: dash, in: textView)?.alphaComponent ?? -1, 0, accuracy: 0.01,
                       "符号藏起来，屏幕上只剩视图自绘的细线")
        XCTAssertEqual(textView.thematicBreakRanges, [NSRange(location: 1, length: 3)], "这一行按分隔线折殁")
    }

    // MARK: - `####`：两条路径同口径（S03）

    func testLevelFourHashesAreParagraphInBothPaths() {
        let text = "#### 甲\n\n尾段"
        let spans = MarkdownStyler.analyze(text)
        let scan = MarkdownStyler.scan(text)
        print("[R6] `#### 甲`：swift-markdown 标题 \(spans.headings.map(\.level))，"
              + "逐行扫描标题 \(scan.headings.count)，大纲 \(spans.outline.map(\.level))")

        XCTAssertTrue(spans.headings.isEmpty, "swift-markdown 报 4 级，但 S03 说四级当段落")
        XCTAssertTrue(spans.outline.isEmpty, "四级不进大纲")
        XCTAssertTrue(scan.headings.isEmpty, "逐行扫描不认四级")
        XCTAssertTrue(spans.headingMarkers.isEmpty, "四级的前缀不压宽")
    }

    @MainActor
    func testLevelFourRendersAsBodyParagraph() {
        let text = "#### 甲\n\n尾段"
        let (textView, window, _) = makeEditor(text, caret: offset(of: "尾段", in: text))
        defer { window.orderOut(nil) }
        let hashes = offset(of: "####", in: text)
        print("[R6] `####` 字号 \(font(at: hashes, in: textView)?.pointSize ?? -1) pt，"
              + "kern \(textView.textStorage?.attribute(.kern, at: hashes, effectiveRange: nil) ?? "nil")")
        XCTAssertEqual(
            font(at: hashes, in: textView)?.pointSize ?? 0, Theme.bodyFont.pointSize, accuracy: 0.01,
            "四级标题按正文排（修前是标题字号）"
        )
        XCTAssertGreaterThan(color(at: hashes, in: textView)?.alphaComponent ?? 0, 0.5, "`####` 是可见正文")
        XCTAssertEqual(
            paragraphStyle(at: hashes, in: textView)?.paragraphSpacingBefore ?? 0, 0, accuracy: 0.01,
            "不再带标题段前距"
        )
    }

    /// 1–3 级仍照旧：前缀压宽、文字是标题字号。
    func testLevelsOneToThreeStayHeadings() {
        for level in 1...3 {
            let marker = String(repeating: "#", count: level) + " "
            let text = marker + "甲\n\n尾段"
            let spans = MarkdownStyler.analyze(text)
            XCTAssertEqual(spans.headings.map(\.level), [level], "\(marker) 仍是 \(level) 级标题")
            XCTAssertEqual(MarkdownStyler.scan(text).headings.count, 1, "\(marker) 逐行扫描认得出来")
        }
    }
}
